export const version = "order-summary.v2";
export class SummaryError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    readonly source?: string,
  ) {
    super(code);
  }
}

export function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

const base = new URL("./contract/v2/", import.meta.url);
export const instructions = await Deno.readTextFile(
  new URL("extraction.md", base),
);
export const schema = JSON.parse(
  await Deno.readTextFile(new URL("result.schema.json", base)),
);

interface Shape {
  type: string | string[];
  enum?: unknown[];
  properties?: Record<string, Shape>;
  required?: string[];
  items?: Shape;
  additionalProperties?: boolean;
}
// Paths use contract keys and [] only. Never include model-supplied keys or values.
export class InvalidResult extends SummaryError {
  constructor(
    readonly stage: "response" | "schema" | "domain",
    readonly category: string,
    readonly path: string,
  ) {
    super(502, "invalid_result");
  }
}
function validateShape(node: Shape, value: unknown, path: string): void {
  const fail = (category: string): never => {
    throw new InvalidResult("schema", category, path);
  };
  if (
    Object.keys(node).some((k) =>
      ![
        "type",
        "enum",
        "properties",
        "required",
        "items",
        "additionalProperties",
      ].includes(k)
    )
  ) fail("unsupported_keyword");
  const kind = value === null
    ? "null"
    : Array.isArray(value)
    ? "array"
    : Number.isSafeInteger(value)
    ? "integer"
    : typeof value;
  const types = Array.isArray(node.type) ? node.type : [node.type];
  if (!types.includes(kind)) fail("type");
  if (node.enum && !node.enum.includes(value)) fail("enum");
  if (typeof value === "string" && (!value.trim() || value.length > 4000)) {
    fail("string_bounds");
  }
  if (Array.isArray(value)) {
    if (value.length > 1000) fail("array_bounds");
    for (const item of value) validateShape(node.items!, item, path + "[]");
  } else if (record(value)) {
    const properties = node.properties!;
    if (Object.keys(value).some((key) => !Object.hasOwn(properties, key))) {
      fail("unexpected_property");
    }
    for (const key of node.required!) {
      if (!Object.hasOwn(value, key)) {
        throw new InvalidResult("schema", "missing_property", path + "." + key);
      }
    }
    for (const [key, property] of Object.entries(properties)) {
      if (Object.hasOwn(value, key)) {
        validateShape(property, value[key], path + "." + key);
      }
    }
  }
}
type Row = Record<string, unknown> & {
  source_id: string;
  review: { field: string; reason: string }[];
};
// 단순 누락은 모델이 반복해 설명할 필요가 없다. 모호한 내용에 대한 개별 사유는 보존한다.
export const missingValueReason = "원본에서 확인되지 않음";
export const emptySourceNote = "읽을 수 있는 도매처 정보를 찾지 못함";
const vendorFields = ["market", "vendor", "address"] as const;
export function validated(value: unknown, ids: string[]) {
  if (!record(value)) throw new InvalidResult("schema", "type", "$");
  validateShape(schema, value, "$");
  const sources = value.sources as { id: string; notes: string[] }[];
  const rows = value.rows as Row[];
  if (sources.length !== ids.length) {
    throw new InvalidResult("domain", "source_count", "$.sources");
  }
  if (sources.some((s, i) => s.id !== ids[i])) {
    throw new InvalidResult("domain", "source_order_or_id", "$.sources[].id");
  }
  for (const row of rows) {
    if (!ids.includes(row.source_id)) {
      throw new InvalidResult("domain", "unknown_source", "$.rows[].source_id");
    }
    if (vendorFields.every((field) => row[field] === null)) {
      throw new InvalidResult("domain", "empty_vendor_row", "$.rows[]");
    }
    for (const field of vendorFields) {
      if (row[field] === null && !row.review.some((r) => r.field === field)) {
        row.review.push({ field, reason: missingValueReason });
      }
    }
  }
  // 한 원본에 도매처가 없어도 나머지 원본의 결과는 유지한다.
  for (const source of sources) {
    if (!source.notes.length && !rows.some((r) => r.source_id === source.id)) {
      source.notes.push(emptySourceNote);
    }
  }
  return value;
}

export async function readLimited(
  body: ReadableStream<Uint8Array> | null,
  max: number,
  signal?: AbortSignal,
) {
  signal?.throwIfAborted();
  if (!body) throw new SummaryError(400, "input");
  const reader = body.getReader(), parts: Uint8Array[] = [];
  const cancel = () => {
    void reader.cancel().catch(() => {});
  };
  signal?.addEventListener("abort", cancel, { once: true });
  let size = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      signal?.throwIfAborted();
      if (done) break;
      size += value.length;
      if (size > max) {
        await reader.cancel();
        throw new SummaryError(413, "too_large");
      }
      parts.push(value);
    }
  } finally {
    signal?.removeEventListener("abort", cancel);
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const part of parts) {
    bytes.set(part, offset);
    offset += part.length;
  }
  return bytes;
}
