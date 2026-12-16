import {
  hasListingSeparator,
  marketVocabulary,
  normalizePhotoShopAddress,
  photoBoothEvidence,
  resolvePhotoMarket,
  splitCompactPhotoAddress,
  splitExplicitPhotoOperations,
  splitPhotoStalls,
} from "./dongdaemun.ts";

export const version = "order-summary.v1";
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

const base = new URL("./contract/v1/", import.meta.url);
export const instructions = (await Deno.readTextFile(
  new URL("extraction.md", base),
)) + "\n\n## 동대문 상가 기준 표기 (왼쪽만 반환)\n" + marketVocabulary;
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
    readonly grouped?: { sourceId: string; minRows: number; booths: string[] },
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
// 시장·도매처·주소·옵션·가격·구분은 원본에 원래 없는 경우가 흔하다. 모델이
// 사유만 빠뜨렸다고 요청 전체를 버리지 않고 원본 대조가 필요하다는 표시를 붙인다.
// 품명·수량은 주문의 핵심 값이므로 사유 누락을 계속 계약 위반으로 본다.
export const missingValueReason = "원본에서 확인되지 않음";
export const emptySourceNote = "읽을 수 있는 주문 품목을 찾지 못함";
const optionalFields = new Set([
  "market",
  "vendor",
  "address",
  "color",
  "size",
  "unit_price",
  "amount",
  "kind",
]);
export function validated(
  value: unknown,
  ids: string[],
  photoIds: ReadonlySet<string> = new Set(),
) {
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
  // Fix only a mechanically separable malformed operational row. Preserve the
  // source location and never split/copy a commercial product or price.
  const expanded = rows.flatMap((row) => {
    if (photoIds.has(row.source_id)) {
      // v1 compatibility: typed source context in existing source review slot.
      // Only validated business labels; never preserve sender names or body text.
      row.review = row.review.filter(({ field, reason }) =>
        field !== "source" || !reason.startsWith("소매처: ") ||
        /^소매처: [\p{L}][\p{L}\p{N} .&()-]{1,27}$/u.test(reason)
      );
    }
    if (!photoIds.has(row.source_id)) return [row];
    const retailer = row.review.find(({ field, reason }) =>
      field === "source" && reason.startsWith("소매처: ")
    )?.reason.slice("소매처: ".length);
    // An identical string may be a real market in an independent address,
    // but not when it occurs solely in a retailer header.
    if (
      typeof row.market === "string" && retailer &&
      row.market.normalize("NFKC").replace(/\s+/gu, "").toLowerCase() ===
        retailer.normalize("NFKC").replace(/\s+/gu, "").toLowerCase()
    ) {
      row.market = null;
    }
    const split = (row.address != null && hasListingSeparator(row.address)) ||
      hasListingSeparator(row.market);
    const noPooledMerchandise = [
      row.product,
      row.color,
      row.size,
      row.quantity,
      row.unit_price,
      row.amount,
    ].every((field) => field === null);
    if (noPooledMerchandise) {
      for (const raw of [row.address, row.vendor, row.market]) {
        if (typeof raw !== "string") continue;
        const operations = splitExplicitPhotoOperations(raw);
        if (operations) {
          return operations.map(({ market, address, vendor, action }, i) => ({
            ...row,
            market,
            address,
            vendor,
            location: row.location + " · 항목 " + (i + 1),
            kind: action === "반품"
              ? "return"
              : action === "취소"
              ? "cancel"
              : action === "교환" || action === "추가 요청"
              ? "change"
              : null,
            review: [
              ...row.review.filter(({ field }) =>
                !["market", "address", "vendor", "kind"].includes(field)
              ),
              { field: "kind", reason: action },
            ],
          }));
        }
      }
      // The booths are recoverable, but a pooled action/vendor is not: retain
      // only verified address pairs and require review of individual intent.
      if (typeof row.address === "string" && hasListingSeparator(row.address)) {
        const stalls = splitPhotoStalls(row.address, row.market);
        if (stalls) {
          return stalls.map(({ market, address }, i) => ({
            ...row,
            market,
            address,
            vendor: null,
            kind: null,
            location: row.location + " · 항목 " + (i + 1),
            review: [
              ...row.review.filter(({ field }) =>
                !["market", "address", "vendor", "kind"].includes(field)
              ),
              { field: "kind", reason: "주소별 업무 확인 필요" },
            ],
          }));
        }
      }
    }
    if (split) {
      const boothCount = typeof row.address === "string"
        ? row.address.normalize("NFKC").split(/\s*[\/;+\n]\s*/u).filter(Boolean)
          .length
        : 0;
      throw new InvalidResult("domain", "grouped_stalls", "$.rows[].address", {
        sourceId: row.source_id,
        booths: typeof row.address === "string"
          ? photoBoothEvidence(row.address)
          : [],
        minRows: rows.filter((entry) =>
          entry.source_id === row.source_id
        ).length +
          Math.max(boothCount - 1, 0),
      });
    }
    return [row];
  });
  if (expanded.length > 1000) {
    throw new InvalidResult("schema", "array_bounds", "$.rows");
  }
  value.rows = expanded;
  for (const row of expanded) {
    if (!ids.includes(row.source_id)) {
      throw new InvalidResult("domain", "unknown_source", "$.rows[].source_id");
    }
    if (photoIds.has(row.source_id)) {
      const hadMarket = typeof row.market === "string";
      // Some model rows put an entire compact address into the market field.
      if (row.address === null && typeof row.market === "string") {
        const compact = splitCompactPhotoAddress(row.market);
        if (compact) {
          row.market = resolvePhotoMarket(compact.token, compact.address);
          row.address = compact.address;
          row.review = row.review.filter(({ field }) =>
            !["market", "address"].includes(field)
          );
        }
      }
      if (typeof row.address === "string") {
        const compact = splitCompactPhotoAddress(row.address);
        if (compact) {
          const fromAddress = resolvePhotoMarket(
            compact.token,
            compact.address,
          );
          const fromMarket = typeof row.market === "string"
            ? resolvePhotoMarket(row.market, compact.address)
            : null;
          if (!fromMarket || fromMarket === fromAddress) {
            row.market = fromAddress;
            row.address = compact.address;
            if (fromAddress) {
              row.review = row.review.filter((r) => r.field !== "market");
            }
          } else {
            row.market = null;
            row.review.push({
              field: "market",
              reason: "상가 칸과 주소의 상가가 일치하지 않음",
            });
          }
        }
      }
      if (typeof row.market === "string") {
        row.market = resolvePhotoMarket(row.market, row.address);
      }
      if (row.market !== null && typeof row.address === "string") {
        row.address = normalizePhotoShopAddress(row.address);
      }
      if (
        hadMarket && row.market === null &&
        !row.review.some((r) => r.field === "market")
      ) {
        row.review.push({
          field: "market",
          reason: "상가 약칭만으로 기존 구역을 특정할 수 없음",
        });
      }
    }
    // validateShape above rejects unknown keys before any key can enter a diagnostic.
    for (const [key, v] of Object.entries(row)) {
      if (v === null && !row.review.some((r) => r.field === key)) {
        if (optionalFields.has(key)) {
          row.review.push({ field: key, reason: missingValueReason });
          continue;
        }
        throw new InvalidResult(
          "domain",
          "missing_null_review",
          "$.rows[]." + key,
        );
      }
      if (typeof v === "number" && (v < 0 || v > 1e12)) {
        throw new InvalidResult("domain", "number_bounds", "$.rows[]." + key);
      }
    }
  }
  // 품목을 못 찾은 원본에 메모가 없다고 다른 원본의 결과까지 버리지 않는다.
  for (const source of sources) {
    if (
      !source.notes.length && !expanded.some((r) => r.source_id === source.id)
    ) {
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
