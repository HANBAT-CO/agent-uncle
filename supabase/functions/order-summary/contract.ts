import { extraction, resultSchema } from "./contract_assets.ts";
import {
  businessLabel,
  isOrderProse,
  photoMessagesShape,
  resolveMessages,
  type TargetLineDetail,
} from "./context.ts";
import {
  hasListingSeparator,
  marketVocabulary,
  normalizePhotoShopAddress,
  photoBoothEvidence,
  resolvePhotoMarket,
  reviewRetailMarket,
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

export const instructions = extraction +
  "\n\n## 동대문 상가 기준 표기\n" +
  "rows.market은 왼쪽 기준명, 대화의 market_alias는 사진에 보이는 원문 그대로 둔다. " +
  "상가를 추측하지 않는다. 도매처 자리의 짧은 이름은 말투만 보고 빼지 않는다. " +
  "주소 뒤 조사와 부탁말이나 인사말을 상호로 넣지 않는다.\n" +
  marketVocabulary;
export const schema = resultSchema;

const legacySource = schema.properties.sources.items;
export const photoContextSchema = {
  ...schema,
  properties: {
    ...schema.properties,
    sources: {
      ...schema.properties.sources,
      items: {
        ...legacySource,
        properties: {
          ...legacySource.properties,
          layout: {
            type: "string",
            enum: ["chat", "invoice", "unknown", "workbook", "text"],
          },
        },
        required: [...legacySource.required, "layout"],
      },
    },
    messages: photoMessagesShape,
  },
  required: [...schema.required, "messages"],
};
// Compact internal Responses format for one bounded recovery pass. The
// serializer changes keys only, not required fields or evidence semantics.
const targetKeys = {
  id: "i",
  line: "l",
  market_line: "ml",
  market_alias: "ma",
  booth: "b",
  wholesaler: "w",
  intent: "a",
  intent_line: "al",
  effect: "e",
  prior_source: "ps",
  prior_message: "pm",
  prior_event: "pe",
  product: "p",
  color: "c",
  size: "z",
  qty: "q",
  price: "u",
  amount: "v",
} as const;
const messageKeys = {
  id: "i",
  source_id: "s",
  time: "t",
  retailer: "r",
  retailer_line: "rl",
  actor_role: "ar",
  kind: "k",
  lines: "l",
  targets: "a",
} as const;
const evidenceKeys = { id: "i", text: "t" } as const;
type Renames = Readonly<Record<string, string>>;
const rewrite = (
  node: Shape,
  keys: Renames,
  children: Record<string, Shape> = {},
): Shape => ({
  ...node,
  properties: Object.fromEntries(
    Object.entries(node.properties ?? {}).map((
      [k, v],
    ) => [keys[k], children[k] ?? v]),
  ),
  required: node.required?.map((k) => keys[k]),
});
const messageForm = photoMessagesShape.items as Shape;
const miniLines = {
  ...messageForm.properties!.lines,
  items: rewrite(messageForm.properties!.lines.items!, evidenceKeys),
};
const miniTargets = {
  ...messageForm.properties!.targets,
  items: rewrite(messageForm.properties!.targets.items!, targetKeys),
};
export const compactPhotoContextSchema = {
  ...photoContextSchema,
  properties: {
    ...photoContextSchema.properties,
    messages: {
      ...photoMessagesShape,
      items: rewrite(messageForm, messageKeys, {
        lines: miniLines,
        targets: miniTargets,
      }),
    },
  },
};
export const compactPhotoInstructions =
  "\n\n## 제한된 재판독: 근거·주소를 그대로 유지하고 짧은 키를 사용함\n" +
  "메시지 키 " + JSON.stringify(messageKeys) + ", 본문 줄 키 " +
  JSON.stringify(evidenceKeys) +
  ", 주소 대상 키 " + JSON.stringify(targetKeys) + ". " +
  "source ID와 각 참조 대상은 실제 값 그대로 유지한다. 짧은 영숫자 근거 ID를 선택해 본문 행/업무 행 참조가 같은 메시지 대상에 정확히 연결되게 한다. 확실한 업무 근거가 없으면 참조를 null로 하고 ambiguous로 남긴다. 소매처·주소·업무 범위를 추정하거나 항목을 건너뛰지 않는다. 최소 인용만 남기고 새로운 자연어 설명을 출력하지 않는다.";
function expandCompressed(raw: Record<string, unknown>) {
  const expand = (entry: Record<string, unknown>, map: Renames) =>
    Object.fromEntries(
      Object.entries(map).map(([name, key]) => [name, entry[key]]),
    );
  return {
    ...raw,
    messages: (raw.messages as Record<string, unknown>[]).map((item) => ({
      ...expand(item, messageKeys),
      lines: (item.l as Record<string, unknown>[]).map((l) =>
        expand(l, evidenceKeys)
      ),
      targets: (item.a as Record<string, unknown>[]).map((a) =>
        expand(a, targetKeys)
      ),
    })),
  };
}
export function validatedCompactPhotoContext(
  raw: unknown,
  ids: string[],
  photoIds: ReadonlySet<string>,
  textIds?: ReadonlySet<string>,
) {
  validateShape(compactPhotoContextSchema as Shape, raw, "$");
  if (!record(raw)) throw new InvalidResult("schema", "type", "$");
  return validatedPhotoContext(expandCompressed(raw), ids, photoIds, textIds);
}

// Dense rereads keep evidence topology, while absent attributes cost no
// output tokens. No model values are invented during expansion.
export const sparsePhotoCoordinates = {
  strings: ["b", "ma", "ml", "al", "w", "p", "c", "z", "ps", "pm", "pe"],
  numbers: ["q", "u", "v"],
} as const;
const sparseTextFields = sparsePhotoCoordinates.strings;
const sparseNumberFields = sparsePhotoCoordinates.numbers;
const member = (properties: Record<string, Shape>): Shape => ({
  type: "object",
  properties,
  required: Object.keys(properties),
  additionalProperties: false,
});
const sparseCore = miniTargets.items!.properties!;
const sparseTarget = member({
  i: sparseCore.i,
  l: sparseCore.l,
  a: sparseCore.a,
  e: sparseCore.e,
  s: { type: "array", items: { type: ["string", "null"] } },
  n: { type: "array", items: { type: ["integer", "null"] } },
});
export const sparseInvoiceKeys = {
  source_id: "s",
  location: "l",
  market: "m",
  vendor: "v",
  address: "a",
  product: "p",
  color: "c",
  size: "z",
  quantity: "q",
  unit_price: "u",
  amount: "t",
  kind: "k",
  review: "r",
};
const sparseReviewKeys = { field: "f", reason: "r" };
const rowForm = schema.properties.rows.items as Shape;
const reviewForm = rowForm.properties!.review;
const sparseRows = {
  ...schema.properties.rows,
  items: rewrite(rowForm, sparseInvoiceKeys, {
    review: {
      ...reviewForm,
      items: rewrite(reviewForm.items!, sparseReviewKeys),
    },
  }),
};
export const sparsePhotoContextSchema = {
  ...compactPhotoContextSchema,
  properties: {
    ...compactPhotoContextSchema.properties,
    rows: sparseRows,
    messages: {
      ...photoMessagesShape,
      items: rewrite(messageForm, messageKeys, {
        lines: miniLines,
        targets: { ...miniTargets, items: sparseTarget },
      }),
    },
  },
};

export const sparsePhotoInstructions = compactPhotoInstructions +
  "\n\n## 밀집 사진: 확인된 값만 짧은 속성 목록으로 옮긴다. " +
  "대상에는 i, l, a, e, s, n만 쓴다. s는 문자열 값, n은 단위가 적힌 정수 값 배열이다. " +
  "s 위치 순서 [" + sparseTextFields.join(", ") + "], n 위치 순서 [" +
  sparseNumberFields.join(", ") + "]. 다른 위치로 값을 옮기지 않는다. " +
  "모르는 중간 위치는 null, 뒤에 연속된 null만 생략한다. 예: 수량만 2개면 n=[2], 단가만 900원이면 n=[null,900]. 확인된 속성이나 주문 대상을 건너뛰지 않는다. " +
  "주소, 상품과 수량 근거는 짧은 줄 그대로, 동일 종속 줄은 참조 재사용. 안내에 업무가 없으면 대상 목록은 빈 배열이다." +
  " 인보이스/표 rows 키 " + JSON.stringify(sparseInvoiceKeys) +
  ", 검토 항목 키 " + JSON.stringify(sparseReviewKeys) +
  ". 인보이스에서도 확인된 모든 행을 기록하고 원래 열과 타입을 바꾸지 않는다.";

function expandSparsePhotoContext(raw: unknown) {
  validateShape(sparsePhotoContextSchema as Shape, raw, "$");
  if (!record(raw)) throw new InvalidResult("schema", "type", "$");
  const expand = (value: Record<string, unknown>) => {
    const strings = value.s as unknown[];
    const numbers = value.n as unknown[];
    if (
      strings.length > sparseTextFields.length ||
      numbers.length > sparseNumberFields.length
    ) {
      throw new InvalidResult(
        "domain",
        "message_evidence",
        "$.messages",
        undefined,
        "invalid_sparse_position",
      );
    }
    const extras = Object.fromEntries([
      ...sparseTextFields.map((key, i) => [key, strings[i] ?? null]),
      ...sparseNumberFields.map((key, i) => [key, numbers[i] ?? null]),
    ]);
    return { ...extras, i: value.i, l: value.l, a: value.a, e: value.e };
  };
  return {
    ...raw,
    rows: (raw.rows as Record<string, unknown>[]).map((row) => ({
      ...Object.fromEntries(
        Object.entries(sparseInvoiceKeys).map((
          [name, key],
        ) => [name, row[key]]),
      ),
      review: (row.r as Record<string, unknown>[]).map((item) => ({
        field: item.f,
        reason: item.r,
      })),
    })),
    messages: (raw.messages as Record<string, unknown>[]).map((message) => ({
      ...message,
      a: (message.a as Record<string, unknown>[]).map(expand),
    })),
  };
}
export function validatedSparsePhotoContext(
  raw: unknown,
  ids: string[],
  photoIds: ReadonlySet<string>,
  textIds?: ReadonlySet<string>,
) {
  return validatedCompactPhotoContext(
    expandSparsePhotoContext(raw),
    ids,
    photoIds,
    textIds,
  );
}

export const confirmedNoTaskNote = "원본 대화 확인: 요청 없음";
type EmptyChatEvidence = {
  source_id: string;
  actor_role: string;
  kind: string;
  lines: { id: string; text: string }[];
  targets: { line: string; effect: string }[];
};
function provesNoRequest(message: EmptyChatEvidence) {
  if (message.actor_role === "unknown" || message.lines.length === 0) {
    return false;
  }
  if (message.kind === "admin") return message.targets.length === 0;
  return message.kind === "work" && message.targets.length > 0 &&
    message.targets.every((target) =>
      target.effect === "reported" &&
      message.lines.some((line) => line.id === target.line)
    );
}
export const photoContextInstructions =
  "\n\n## 사진 대화 우선 (messages 구조)\n" +
  "먼저 각 sources.layout을 실제 화면 구조로 분류한다. 대화 UI는 chat, 표나 인보이스이고 대화 UI가 없는 경우만 invoice로 기존 rows를 쓴다. 확신이 없으면 unknown으로 남겨 임의 행을 만들지 않는다. 스프레드시트는 workbook이다. chat은 업무가 없는 경우에도 보이는 메시지를 admin으로 표시한다. 대화 화면에서는 먼저 보이는 말풍선마다 messages 항목을 만들고 위에서 아래로 순서를 유지한다. 각 메시지에 사진 source_id, 사진 내부 메시지 id, 명시된 시간(가능하면 YYYY-MM-DD HH:mm), 발신자가 하는 역할, 업무 또는 공지 여부, 필요한 최소 본문 줄만 line id와 함께 옮긴다. 발신자 이름·전화·결제 정보·가려진 내용은 옮기지 않는다.\n" +
  "각 업무 요청은 targets에 대상 주소별 하나의 항목으로 기록한다. retailer는 해당 말풍선이나 요청 묶음의 확인 가능한 소매 업체명이다. 직원 이름·개인 닉네임·일반 대화방 이름을 소매처로 만들지 않는다. 역할이 명확한 업체 머리말이나 소매처/고객사로 명시된 별도 제목이 보이면 짧은 근거 줄 전체와 retailer_line을 빠뜨리지 않는다. 이름 칸을 확정하지 못해도 업체 역할이 명시된 근거 줄은 남긴다. 주소 바로 앞의 실제 시장 별칭만 market_alias에 넣고, 같은 말풍선의 직접 줄 또는 명시적 시장 머리말을 market_line에 쓴다. booth는 시장명을 빼고 같은 줄에 실제 적힌 층과 호수를 그대로 기록하고, line은 해당 주소·업무 근거 줄이다. 도매처는 주소 줄에서 실제로 도매처 위치에 쓰인 개별 상호만 넣는다. 업무를 실제 지시하는 근거 줄을 intent_line에 쓰고, effect는 실행 요청(instruction), 이미 발생한 사실·상태(reported), 불명확(ambiguous)을 구별한다. 주소 없는 업무도 구분하며 안내/결제완료/시간 공지를 신규 발주로 만들지 않는다.\n" +
  "변경·취소·일정 변경은 실제로 특정된 이전 evidence ID만 prior_source/prior_message/prior_event에 넣는다. 없는 ID를 만들지 않는다. 주소 변경은 별도 줄에 기존 시장·호실이 명시되면 그 줄을 intent_line에 붙이고, 새 시장·호실은 대상 줄에 보존한다. 날짜 또는 사진이 다른 같은 주소는 별도 요청으로 남긴다. 확인이 안 되면 null. targets와 기존 rows에 같은 대화 행을 중복해서 쓰지 않는다.\n" +
  "사진을 읽을 수 없거나 업무 유무가 확실치 않으면 unknown이다. 빈 결과를 만들기 위해 읽지 못한 사진을 chat/표로 분류하지 않는다. 모든 보이는 메시지를 읽었고 공지 또는 이미 완료된 상태뿐임을 확인했을 때만 sources.notes에 '" +
  confirmedNoTaskNote +
  "'를 넣고 각 메시지의 짧은 공지/상태 근거 한 줄을 남긴다. 일부가 가려졌거나 추출 근거가 없으면 이 문구를 쓰지 않는다. " +
  "OCR 원문 전체를 출력하지 않는다. 모든 업무 대상은 빠짐없이 보존하되 각 evidence 줄에는 주소·상품/수량 인용 또는 요청 판정에 꼭 필요한 한 줄만 남긴다. 동일한 근거 줄은 해당 메시지에 한 번만 기록하고 ID를 재사용한다. 설명·중복 인용·인사/결제 본문은 출력하지 않는다. 근거 ID는 사진 순서와 말풍선 내에서 짧은 영숫자로 지정한다.";
export function validatedPhotoContext(
  value: unknown,
  ids: string[],
  photoIds: ReadonlySet<string>,
  textIds: ReadonlySet<string> = new Set(),
) {
  validateShape(photoContextSchema as Shape, value, "$");
  if (!record(value)) throw new InvalidResult("schema", "type", "$");
  const originalSources = value.sources as {
    id: string;
    notes: string[];
    layout: string;
  }[];
  const photoLayouts = new Map(
    originalSources.filter((s) => photoIds.has(s.id)).map((
      s,
    ) => [s.id, s.layout]),
  );
  if (
    originalSources.some((s) => textIds.has(s.id) !== (s.layout === "text"))
  ) {
    throw new InvalidResult("domain", "text_layout", "$.sources[].layout");
  }
  if (
    [...photoLayouts.values()].some((layout) =>
      layout === "workbook" || layout === "text"
    )
  ) {
    throw new InvalidResult("domain", "photo_layout", "$.sources[].layout");
  }
  const chatIds = new Set(
    [...photoIds].filter((id) => photoLayouts.get(id) === "chat"),
  );
  const resolved = resolveMessages(value.messages as unknown[], chatIds);
  const missingChat = "consumed" in resolved
    ? [...chatIds].find((id) => !resolved.consumed.has(id))
    : undefined;
  if (!("consumed" in resolved) || missingChat) {
    const reason = "issue" in resolved ? resolved.issue : "missing_chat";
    throw new InvalidResult(
      "domain",
      "message_evidence",
      "$.messages",
      undefined,
      reason,
      "issue" in resolved
        ? resolved.source ? [resolved.source] : undefined
        : missingChat
        ? [missingChat]
        : undefined,
      "issue" in resolved ? resolved.detail : undefined,
    );
  }
  const unknownSources = [...photoLayouts].filter(([, layout]) =>
    layout === "unknown"
  )
    .map(([id]) => id);
  if (unknownSources.length) {
    throw new InvalidResult(
      "domain",
      "source_unverified",
      "$.sources[].layout",
      undefined,
      "unknown_layout",
      unknownSources,
    );
  }
  const excluded = resolved.consumed;
  const { messages: _, ...legacy } = value;
  const kept = (legacy.rows as Row[]).filter((r) => !excluded.has(r.source_id));
  // 붙여넣은 주소 역시 상가 별칭과 인사말을 검토한다. 엑셀 원본 셀은 그대로 둔다.
  const addressSourceIds = new Set(
    [...photoIds, ...textIds].filter((id) => !excluded.has(id)),
  );
  const sources = originalSources.map(({ id, notes, layout }) => ({
    id,
    notes: chatIds.has(id) || layout === "invoice"
      ? notes.filter((note) => note !== confirmedNoTaskNote)
      : notes,
  }));
  const old = validated(
    { ...legacy, rows: kept, sources },
    ids,
    addressSourceIds,
  );
  const oldRows = old.rows as Row[];
  const final = ids.flatMap((id) =>
    resolved.consumed.has(id)
      ? resolved.rows.filter((r) => r.source_id === id)
      : oldRows.filter((r) => r.source_id === id)
  );
  const messages = value.messages as EmptyChatEvidence[];
  for (const source of sources) {
    if (!photoIds.has(source.id)) continue;
    if (final.some((row) => row.source_id === source.id)) {
      if (chatIds.has(source.id)) source.notes = [];
      continue;
    }
    const disclosed = originalSources.find((s) => s.id === source.id);
    const visible = messages.filter((message) =>
      message.source_id === source.id
    );
    if (
      disclosed?.layout === "chat" &&
      disclosed.notes.includes(confirmedNoTaskNote) &&
      visible.length > 0 && visible.every(provesNoRequest)
    ) {
      source.notes = [confirmedNoTaskNote];
      continue;
    }
    // Unreadable/unknown input must be reviewed instead of being counted as a
    // successfully processed empty photo. The queue retains source bytes.
    throw new InvalidResult(
      "domain",
      "source_unverified",
      "$.sources[].notes",
      undefined,
      disclosed?.layout === "chat" ? "unproven_no_task" : "no_invoice_rows",
      [source.id],
    );
  }
  return validated({ ...legacy, sources, rows: final }, ids);
}

export type SourceOutcome = {
  id: string;
  status: "confirmed" | "review" | "failed";
  result?: unknown;
};
export class PartialSources extends Error {
  constructor(readonly outcomes: SourceOutcome[]) {
    super("partial sources");
  }
}

// Only after the full structured envelope passes shape and exact source
// identity. We never invent siblings from an envelope with missing evidence.
export function inspectSourceOutcomes(
  value: unknown,
  ids: string[],
  photoIds: ReadonlySet<string>,
  format: "regular" | "compact" | "sparse",
  textIds?: ReadonlySet<string>,
): SourceOutcome[] | null {
  if (!photoIds.size) return null;
  const blocked = new Set<string>();
  if (format === "sparse" && record(value) && Array.isArray(value.rows)) {
    value = {
      ...value,
      rows: value.rows.map((row: unknown) => {
        if (
          !record(row) || typeof row.s !== "string" ||
          !photoIds.has(row.s) || !Array.isArray(row.r)
        ) return row;
        const id = row.s;
        return {
          ...row,
          r: row.r.map((item: unknown) => {
            if (
              !record(item) || typeof item.r !== "string" ||
              (item.r.trim() && item.r.length <= 4000)
            ) return item;
            blocked.add(id);
            // This synthetic text can only satisfy envelope shape so that
            // other sources can be checked; the affected source is withheld.
            return { ...item, r: "원본 확인 필요" };
          }),
        };
      }),
    };
  }
  let expanded: unknown;
  try {
    if (format === "regular") {
      validateShape(photoContextSchema as Shape, value, "$");
      expanded = value;
    } else {
      const compact = format === "sparse"
        ? expandSparsePhotoContext(value)
        : value;
      validateShape(compactPhotoContextSchema as Shape, compact, "$");
      if (!record(compact)) return null;
      expanded = expandCompressed(compact);
    }
  } catch {
    return null;
  }
  if (!record(expanded) || expanded.version !== version) return null;
  const sources = expanded.sources as Record<string, unknown>[];
  const rows = expanded.rows as Record<string, unknown>[];
  const messages = expanded.messages as Record<string, unknown>[];
  if (
    sources.length !== ids.length || sources.some((s, i) => s.id !== ids[i]) ||
    [...rows, ...messages].some((x) =>
      typeof x.source_id !== "string" || !ids.includes(x.source_id)
    )
  ) return null;
  return ids.map((id, i) => {
    if (blocked.has(id)) return { id, status: "review" };
    try {
      const local = validatedPhotoContext(
        structuredClone({
          version,
          sources: [sources[i]],
          rows: rows.filter((r) => r.source_id === id),
          messages: messages.filter((m) => m.source_id === id),
        }),
        [id],
        photoIds.has(id) ? new Set([id]) : new Set(),
        textIds,
      );
      // A different image could be a later change/cancel. This immutable
      // checkpoint is not permission to execute individually validated rows.
      const safe = reviewedSourceRows(local);
      return { id, status: "confirmed", result: safe };
    } catch (error) {
      return {
        id,
        status: error instanceof InvalidResult && error.stage === "domain"
          ? "review"
          : "failed",
      };
    }
  });
}

export function reviewedSourceRows(
  value: ReturnType<typeof validated>,
): ReturnType<typeof validated> {
  return {
    ...value,
    rows: (value.rows as Row[]).map((row) => {
      const flag = "주소별 업무 확인 필요";
      if (
        row.review.some((item) => item.field === "kind" && item.reason === flag)
      ) return row;
      return {
        ...row,
        review: [...row.review, { field: "kind", reason: flag }],
      };
    }),
  };
}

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
    readonly evidenceReason?: string,
    readonly repairSources?: readonly string[],
    readonly evidenceDetail?: TargetLineDetail,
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
  addressSourceIds: ReadonlySet<string> = new Set(),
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
    // 사진·엑셀·텍스트 모두 기존 v1 소매처 표기를 사용한다.
    // 모델이 돌려준 연락처나 대화 본문을 소매처로 저장하지 않는다.
    row.review = row.review.filter(({ field, reason }) =>
      field !== "source" || !reason.startsWith("소매처: ") ||
      businessLabel(reason.slice("소매처: ".length)) !== null
    ).map((issue) =>
      issue.field === "source" && issue.reason.startsWith("소매처: ")
        ? {
          ...issue,
          reason: "소매처: " +
            businessLabel(issue.reason.slice("소매처: ".length)),
        }
        : issue
    );
    if (!addressSourceIds.has(row.source_id)) return [row];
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
    if (addressSourceIds.has(row.source_id)) {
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
      reviewRetailMarket(row.market, row.review);
      if (typeof row.vendor === "string" && isOrderProse(row.vendor)) {
        row.vendor = null;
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
