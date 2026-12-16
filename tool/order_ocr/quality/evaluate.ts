// No network: inject separately authored semantic observations into the
// actual Edge parser. The independent gold file is never passed to the handler.
import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { summaryHandler } from "../../../supabase/functions/order-summary/handler.ts";
import { confirmedNoTaskNote } from "../../../supabase/functions/order-summary/contract.ts";
type Operation = {
  id: string;
  raw: string;
  market: string;
  booth: string;
  shop: string | null;
  intent: string;
  reference?: [string, string, string];
  unprovenMarket?: boolean;
  oldLine?: string;
};
type Bubble = {
  source: string;
  id: string;
  when?: string;
  header?: string;
  operations?: Operation[];
  admin?: string;
};
type Case = {
  name: string;
  sources: string[];
  messages: Bubble[];
  state?: "confirmed-empty" | "review";
};
const fromFile = async (name: string) =>
  JSON.parse(await Deno.readTextFile(new URL(name, import.meta.url)));
const { cases } = await fromFile("./annotations.json") as { cases: Case[] };
const gold = await fromFile("./gold.json") as Record<
  string,
  string[][] | string
>;
const image = Buffer.from(
  await Deno.readFile(
    new URL("../../../test/fixtures/synthetic-order.png", import.meta.url),
  ),
).toString("base64");
const config = {
  openaiKey: "synthetic",
  projectUrl: "https://offline.invalid",
  publicKey: "synthetic",
};
const operator = {
  "id": "11111111-1111-4111-8111-111111111111",
  "role": "authenticated",
};
const version = "order-summary.v1";
const labels: Record<string, string> = {
  "픽업": "pickup",
  "추가 요청": "add",
  "반품": "return",
  "샘플": "sample",
  "취소": "cancel",
  "입고 일정 변경": "reschedule",
  "기존 요청 변경": "modify",
};
let exact = 0, expectedCount = 0, extra = 0, missed = 0, flags = 0;
let securedFollowUps = 0;
const reports = [];
for (const task of cases) {
  const doc = {
    version,
    sources: task.sources.map((id) => ({
      id,
      layout: task.state === "review" ? "unknown" : "chat",
      notes: task.state === "confirmed-empty" ? [confirmedNoTaskNote] : [],
    })),
    rows: [],
    messages: task.messages.map((bubble) => ({
      source_id: bubble.source,
      id: bubble.id,
      time: bubble.when ?? null,
      actor_role: bubble.admin ? "system" : "retailer",
      kind: bubble.admin ? "admin" : "work",
      retailer: bubble.header ?? null,
      retailer_line: bubble.header ? "h" : null,
      lines: bubble.admin ? [{ id: "n", text: bubble.admin }] : [
        { id: "h", text: bubble.header },
        ...bubble.operations!.flatMap((op) => [
          { id: "l" + op.id, text: op.raw },
          ...(op.oldLine ? [{ id: "o" + op.id, text: op.oldLine }] : []),
        ]),
      ],
      targets: (bubble.operations ?? []).map((op) => ({
        id: op.id,
        line: "l" + op.id,
        market_line: op.unprovenMarket ? "h" : "l" + op.id,
        market_alias: op.market,
        booth: op.booth,
        wholesaler: op.shop,
        intent: op.intent,
        intent_line: (op.oldLine ? "o" : "l") + op.id,
        effect: "instruction",
        prior_source: op.reference?.[0] ?? null,
        prior_message: op.reference?.[1] ?? null,
        prior_event: op.reference?.[2] ?? null,
        product: null,
        color: null,
        size: null,
        qty: null,
        price: null,
        amount: null,
      })),
    })),
  };
  let provider = 0;
  const h = summaryHandler(
    config,
    (url) => {
      if (String(url).endsWith("/auth/v1/user")) return Response.json(operator);
      if (String(url).endsWith("take_slot_v1")) return Response.json(true);
      assert.equal(url, "https://api.openai.com/v1/responses");
      provider += 1;
      // For the unknown fixture, compact response has no messages/rows so the same
      // document is legal for both attempts. No truncated content is hidden here.
      return Response.json({
        status: "completed",
        output: [{
          type: "message",
          role: "assistant",
          status: "completed",
          content: [{ type: "output_text", text: JSON.stringify(doc) }],
        }],
      });
    },
    undefined,
    () => {},
  );
  const response = await h(
    new Request("https://offline.invalid", {
      method: "POST",
      headers: {
        authorization: "Bearer fixture",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        version,
        files: task.sources.map((id) => ({
          id,
          mime: "image/png",
          data: image,
        })),
      }),
    }),
  );
  const body = await response.json();
  const expected = gold[task.name];
  if (typeof expected === "string") {
    const actual = response.status === 502 && !Object.hasOwn(body, "rows")
      ? "review"
      : response.ok && body.rows.length === 0 &&
          body.sources.every((s: { notes: string[] }) =>
            s.notes.includes(confirmedNoTaskNote)
          )
      ? "confirmed-empty"
      : "different";
    if (actual === expected) flags += 1;
    reports.push({
      case: task.name,
      expected,
      actual,
      provider_mocks: provider,
    });
    continue;
  }
  assert.equal(response.status, 200);
  const actual = body.rows.map((row: Record<string, unknown>) => {
    const review = row.review as { field: string; reason: string }[];
    const remark = review.find(({ reason }) => Object.hasOwn(labels, reason));
    const reference = review.find(({ reason }) =>
      reason.startsWith("이전 요청 근거: ")
    );
    if (
      row.source_id === "s1" && row.kind === "order" &&
      review.some(({ reason }) => reason === "후속 요청 확인 필요")
    ) {
      securedFollowUps++;
    }
    return [
      row.source_id,
      review.find(({ reason }) => reason.startsWith("소매처: "))?.reason.slice(
        5,
      ) ?? null,
      row.market,
      row.address,
      row.vendor,
      remark ? labels[remark.reason] : row.kind,
      reference
        ? reference.reason.slice("이전 요청 근거: ".length)
        : review.some(({ reason }) => reason === "변경 대상 원본 확인 필요")
        ? "review"
        : null,
    ];
  });
  const remaining = expected.map((value) => JSON.stringify(value));
  let hits = 0;
  for (const row of actual) {
    const key = JSON.stringify(row);
    const at = remaining.indexOf(key);
    if (at === -1) {
      extra++;
      reports.push({ case: task.name, extra: row });
    } else {
      hits++;
      remaining.splice(at, 1);
    }
  }
  exact += hits;
  expectedCount += expected.length;
  missed += remaining.length;
  reports.push({
    case: task.name,
    hits,
    expected: expected.length,
    missed: remaining.map((v) => JSON.parse(v)),
  });
}
console.log(
  JSON.stringify(
    {
      mode: "offline_injected_annotated_evidence_not_OCR",
      exact,
      expectedCount,
      extra,
      missed,
      flags,
      securedFollowUps,
      reports,
    },
    null,
    2,
  ),
);
assert.equal(exact, expectedCount);
assert.equal(extra + missed, 0);
assert.equal(flags, 2);
assert.equal(securedFollowUps, 1);
