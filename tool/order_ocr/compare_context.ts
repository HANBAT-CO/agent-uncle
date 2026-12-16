// Before/after routing evaluation. Both provider streams are invented; never
// use these results as an OCR or real-model accuracy measurement.
import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { pathToFileURL } from "node:url";
import { summaryHandler as current } from "../../supabase/functions/order-summary/handler.ts";

const previous = (await import(pathToFileURL(Deno.args[0]).href))
  .summaryHandler as typeof current;
const cfg = {
  projectUrl: "https://mock.invalid",
  openaiKey: "synthetic",
  publicKey: "synthetic",
};
const version = "order-summary.v1";
const photo = Buffer.from(
  await Deno.readFile(
    new URL(
      "../../test/fixtures/synthetic-order.png",
      import.meta.url,
    ),
  ),
).toString("base64");
const ids = ["one", "two"];
const titles = [
  "청",
  "남평",
  "디오트",
  "벨포스트",
  "제평",
  "APM",
  "광희",
  "디오트",
];
const canonical = [
  "청평화",
  "남평화",
  "디오트",
  "벨포스트",
  "제일평화",
  "APM",
  "광희",
  "디오트",
];
const wide = titles.map((market, i) => ({
  source: "one",
  bubble: "main",
  id: "a" + i,
  day: "2027-01-02",
  market,
  canonical: canonical[i],
  booth: "2-" + (10 + i),
  address: "2층 " + (10 + i) + "호",
  retailer: "디오트",
  vendor: i === 7 ? "디오트" : "합성점" + i,
  intent: "pickup",
  ref: "",
}));
const incidents = [
  {
    source: "one",
    bubble: "b2",
    id: "z",
    day: "2027-01-02",
    market: "청",
    canonical: "청평화",
    booth: "2-10",
    address: "2층 10호",
    retailer: "디오트",
    vendor: "합성점0",
    intent: "add",
    ref: "",
  },
  {
    source: "one",
    bubble: "b3",
    id: "z",
    day: "2027-01-02",
    market: "청",
    canonical: "청평화",
    booth: "2-10",
    address: "2층 10호",
    retailer: "디오트",
    vendor: "합성점0",
    intent: "reschedule",
    ref: "one/main/a0",
  },
  {
    source: "two",
    bubble: "b4",
    id: "z",
    day: "2027-01-03",
    market: "청",
    canonical: "청평화",
    booth: "2-10",
    address: "2층 10호",
    retailer: "디오트",
    vendor: "합성점0",
    intent: "cancel",
    ref: "one/main/a0",
  },
  {
    source: "two",
    bubble: "b5",
    id: "z",
    day: "2027-01-03",
    market: "청",
    canonical: "청평화",
    booth: "2-10",
    address: "2층 10호",
    retailer: "디오트",
    vendor: "합성점0",
    intent: "modify",
    ref: "unverified",
  },
  {
    source: "two",
    bubble: "b6",
    id: "z",
    day: "2027-01-03",
    market: "청",
    canonical: "청평화",
    booth: "2-10",
    address: "2층 10호",
    retailer: "디오트",
    vendor: "합성점0",
    intent: "pickup",
    ref: "",
  },
  {
    source: "two",
    bubble: "b7",
    id: "z",
    day: "2027-01-03",
    market: "청",
    canonical: "청평화",
    booth: "3-67",
    address: "3층 67호",
    retailer: "디오트",
    vendor: "합성점6",
    intent: "order",
    ref: "",
  },
];
const gold = [...wide, ...incidents];
const labels: Record<string, string> = {
  pickup: "픽업",
  add: "추가 요청",
  reschedule: "입고 일정 변경",
  cancel: "취소",
  modify: "기존 요청 변경",
};
const sources = ids.map((id) => ({ id, notes: [] }));
const messages = [...new Set(gold.map((x) => x.bubble))].map((bubble) => {
  const group = gold.filter((x) => x.bubble === bubble);
  const first = group[0];
  const lines = [
    { id: "header", text: first.retailer },
    ...group.map((x) => ({
      id: x.id,
      text: x.market + " " + x.booth + " " + x.vendor + " " +
        (labels[x.intent] ?? "합성품 2개 발주"),
    })),
  ];
  const targets = group.map((x) => {
    const [prior_source, prior_message, prior_event] = x.ref === "unverified"
      ? ["one", "wrong", "unknown"]
      : x.ref
      ? x.ref.split("/")
      : [null, null, null];
    return {
      id: x.id,
      line: x.id,
      market_line: x.id,
      market_alias: x.market,
      booth: x.booth,
      wholesaler: x.vendor,
      intent: x.intent,
      intent_line: x.id,
      effect: "instruction",
      prior_source,
      prior_message,
      prior_event,
      product: x.intent === "order" ? "합성품" : null,
      color: null,
      size: null,
      qty: x.intent === "order" ? 2 : null,
      price: null,
      amount: null,
    };
  });
  if (bubble === "main") {
    // Same source line/booth/action, only a duplicate model event id.
    targets.push({ ...targets[2], id: "duplicate" });
  }
  return {
    id: bubble,
    source_id: first.source,
    time: first.day + " 09:00",
    retailer: first.retailer,
    retailer_line: "header",
    actor_role: "retailer",
    kind: "work",
    lines,
    targets,
  };
});

type Review = { field: string; reason: string };
type Row = {
  source_id: string;
  location: string;
  market: string | null;
  vendor: string | null;
  address: string | null;
  kind: string | null;
  review: Review[];
};
function legacyRow(x: typeof gold[number], overrides: Partial<Row> = {}) {
  const kind = x.intent === "order"
    ? "order"
    : x.intent === "cancel"
    ? "cancel"
    : ["add", "reschedule", "modify"].includes(x.intent)
    ? "change"
    : null;
  return {
    source_id: x.source,
    location: x.day + " 09:00",
    market: x.market,
    vendor: x.vendor,
    address: x.booth,
    kind,
    product: null,
    color: null,
    size: null,
    quantity: null,
    unit_price: null,
    amount: null,
    review: [
      { field: "product", reason: "미확인" },
      { field: "quantity", reason: "미확인" },
      { field: "source", reason: "소매처: " + x.retailer },
      ...(labels[x.intent]
        ? [{ field: "kind", reason: labels[x.intent] }]
        : []),
    ],
    ...overrides,
  };
}
// Deliberate, named failure patterns observed in legacy *shape*: two targets
// dropped; header substituted as market/vendor; administration promoted to
// sourcing; follow-ups flattened without scoped references. No actual photos.
const legacy = {
  version,
  sources,
  rows: [
    legacyRow(wide[0]),
    legacyRow(wide[1], { market: "합성 갤러리상가", vendor: null }),
    legacyRow(wide[2]),
    legacyRow(wide[3], { vendor: "디오트" }),
    legacyRow(wide[6]),
    legacyRow(wide[7]),
    legacyRow(incidents[0], {
      kind: "order",
      review: [{ field: "product", reason: "미확인" }, {
        field: "quantity",
        reason: "미확인",
      }, { field: "source", reason: "소매처: 디오트" }],
    }),
    legacyRow(incidents[1]),
    legacyRow(incidents[2]),
    legacyRow(incidents[3]),
    legacyRow(incidents[4]),
    legacyRow(incidents[5]),
  ],
};
const structured = {
  version,
  sources: sources.map((s) => ({ ...s, layout: "chat" })),
  rows: [],
  messages,
};
type ResponseBody = { rows: Row[] };
async function run(handler: typeof current, canned: unknown): Promise<Row[]> {
  let modelCalls = 0;
  const h = handler(cfg, (target) => {
    const url = String(target);
    if (url.endsWith("/auth/v1/user")) {
      return Promise.resolve(Response.json({
        id: "11111111-1111-4111-8111-111111111111",
        role: "authenticated",
        is_anonymous: false,
      }));
    }
    if (url.includes("/rest/v1/rpc/")) {
      return Promise.resolve(Response.json(true));
    }
    assert.equal(url, "https://api.openai.com/v1/responses");
    modelCalls++;
    return Promise.resolve(Response.json({
      status: "completed",
      output: [{
        type: "message",
        status: "completed",
        role: "assistant",
        content: [{ type: "output_text", text: JSON.stringify(canned) }],
      }],
    }));
  });
  const response = await h(
    new Request("https://mock.invalid/functions/v1/order-summary", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: "Bearer synthetic",
      },
      body: JSON.stringify({
        version,
        files: ids.map((id) => ({ id, mime: "image/png", data: photo })),
      }),
    }),
  );
  assert.equal(response.status, 200);
  assert.equal(modelCalls, 1);
  return ((await response.json()) as ResponseBody).rows;
}
const followUp = new Set(["reschedule", "cancel", "modify"]);
const byLabel = Object.fromEntries(
  Object.entries(labels).map(([k, v]) => [v, k]),
);
function actual(row: Row) {
  const reason = (prefix: string) =>
    row.review.find((r) => r.reason.startsWith(prefix))?.reason.slice(
      prefix.length,
    );
  const intent =
    row.review.map((r) => r.field === "kind" ? byLabel[r.reason] : null).find(
      Boolean,
    ) ?? row.kind;
  const ref = reason("이전 요청 근거: ") ??
    (row.review.some((r) => r.reason === "변경 대상 원본 확인 필요")
      ? "unverified"
      : "");
  return {
    source: row.source_id,
    day: row.location.slice(0, 10),
    retailer: reason("소매처: ") ?? null,
    canonical: row.market,
    address: row.address,
    vendor: row.vendor,
    intent,
    ref,
  };
}
function tuple(
  row: {
    source: string;
    day: string;
    retailer: string | null;
    canonical: string | null;
    address: string | null;
    vendor: string | null;
    intent: string | null;
    ref: string;
  },
) {
  return JSON.stringify([
    row.source,
    row.day,
    row.retailer,
    row.canonical,
    row.address,
    row.vendor,
    row.intent,
    row.ref,
  ]);
}
function score(rows: Row[]) {
  const wanted = gold.map(tuple);
  let matches = 0;
  for (const row of rows.map(actual)) {
    const i = wanted.indexOf(tuple(row));
    if (i >= 0) {
      wanted.splice(i, 1);
      matches++;
    }
  }
  const wrongFollowUps =
    gold.filter((e) => followUp.has(e.intent)).filter((e) =>
      !rows.map(actual).some((a) =>
        a.source === e.source && a.day === e.day && a.intent === e.intent &&
        a.address === e.address && a.ref === e.ref
      )
    ).length;
  const falseSourcing = rows.filter((r) =>
    r.kind === "order" &&
    !r.review.some(({ reason }) => reason === "후속 요청 확인 필요")
  )
    .map(actual).filter((r) =>
      !gold.some((g) => g.intent === "order" && tuple(r) === tuple(g))
    ).length;
  return {
    expected: gold.length,
    output: rows.length,
    matches,
    missed: gold.length - matches,
    extra: rows.length - matches,
    wrongFollowUps,
    falseSourcing,
    recallPercent: +(100 * matches / gold.length).toFixed(2),
    precisionPercent: +(100 * matches / rows.length).toFixed(2),
  };
}
const before = score(await run(previous, legacy));
const after = score(await run(current, structured));
assert.equal(after.matches, gold.length);
assert.equal(after.wrongFollowUps, 0);
assert.equal(after.falseSourcing, 0);
assert(before.matches < after.matches);
console.log(
  JSON.stringify(
    {
      baseline: "af6600f",
      fixture: "controlled synthetic responses, no live provider",
      before,
      after,
      recallDeltaPp: +(after.recallPercent - before.recallPercent).toFixed(2),
    },
    null,
    2,
  ),
);
