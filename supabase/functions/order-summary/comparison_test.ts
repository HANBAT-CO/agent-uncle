import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { compareRows, compareSyntheticOrderModels } from "./comparison.ts";
import {
  instructions,
  photoContextInstructions,
  photoContextSchema,
  version,
} from "./contract.ts";
import { model, summaryHandler, terraComparisonModel } from "./handler.ts";

const rows = [
  {
    source_id: "synthetic-clear",
    product: "합성셔츠",
    color: "파랑",
    size: "중간",
    quantity: 2 as number | null,
    unit_price: 1000 as number | null,
    kind: "order",
  },
  ...Array.from({ length: 26 }, (_, j) => {
    const i = j + 1;
    return {
      source_id: "synthetic-dense",
      product: "합성품목-" + String(i).padStart(2, "0"),
      color: i % 2 === 0 ? "파랑" : "회색",
      size: i % 3 === 0 ? "큼" : "중간",
      quantity: i === 11 ? null : i % 5 + 1,
      unit_price: i === 9 ? null : 700 + i * 50,
      kind: i === 13 ? "cancel" : "order",
    };
  }),
];
const report = (outputRows: typeof rows) =>
  Response.json({
    status: "completed",
    output: [{
      type: "message",
      role: "assistant",
      phase: "final_answer",
      status: "completed",
      content: [{
        type: "output_text",
        text: JSON.stringify({
          version,
          messages: [],
          sources: ["synthetic-clear", "synthetic-dense"].map((id) => ({
            id,
            notes: [],
            layout: "invoice",
          })),
          rows: outputRows.map((row, i) => ({
            ...row,
            location: "사진 줄 " + (i + 1),
            market: "합성상가",
            vendor: "시험상점",
            address: "가상1층",
            amount: null,
            review: row.quantity === null
              ? [{ field: "quantity", reason: "원본에 수량이 보이지 않음" }]
              : [],
          })),
        }),
      }],
    }],
  });

Deno.test("격리된 두 모델은 동일 합성 이미지와 엄격 스키마를 사용하고 실제 API를 호출하지 않는다", async () => {
  const bodies: { input: unknown }[] = [];
  const outcomes = await compareSyntheticOrderModels((profile, init) => {
    const body = JSON.parse(String(init.body));
    bodies.push(body);
    assert.equal(body.model, profile);
    assert.equal(body.store, false);
    assert.equal(body.max_output_tokens, 12000);
    assert.equal(body.instructions, instructions + photoContextInstructions);
    assert.equal(body.tools, undefined);
    assert.equal(body.temperature, undefined);
    assert.deepEqual(body.text.format, {
      type: "json_schema",
      name: "order_summary_photo_context_v1",
      strict: true,
      schema: photoContextSchema,
    });
    assert.deepEqual(
      body.input[0].content.map((item: { type: string }) => item.type),
      [
        "input_text",
        "input_image",
        "input_text",
        "input_image",
      ],
    );
    assert(
      body.input[0].content.filter((part: { type: string }) =>
        part.type === "input_image"
      ).every((part: { detail: string; image_url: string }) =>
        part.detail === "high" &&
        part.image_url.startsWith("data:image/png;base64,")
      ),
    );
    assert.deepEqual(
      body.reasoning,
      profile === terraComparisonModel ? { effort: "low" } : undefined,
    );
    const syntheticOutput = structuredClone(rows);
    if (profile === model) {
      syntheticOutput.pop();
      syntheticOutput[0].quantity = 99;
      syntheticOutput[1].unit_price = 0;
    }
    return report(syntheticOutput);
  });
  assert.deepEqual(bodies[0].input, bodies[1].input);
  assert.deepEqual(
    outcomes.map((entry) => [entry.profile, entry.status, entry.providerCalls]),
    [
      [model, 200, 1],
      [terraComparisonModel, 200, 1],
    ],
  );
  assert.deepEqual(outcomes[0].score, {
    expected: 27,
    observed: 26,
    missing: 1,
    unexpected: 0,
    quantityExact: 25,
    unitPriceExact: 25,
    jointExact: 24,
    quantityMismatch: 1,
    unitPriceMismatch: 1,
    jointMismatch: 2,
  });
  assert.equal(outcomes[1].score?.jointExact, 27);
});

Deno.test("같은 품목 여러 줄과 0/미확정이 섞여도 삭제·교환을 놓치지 않는다", () => {
  const a = { ...rows[0], quantity: 1, unit_price: 0 };
  const b = { ...a, quantity: 2, unit_price: null };
  const c = { ...b, quantity: a.quantity };
  const d = { ...a, quantity: b.quantity };
  const score = compareRows([a, b], [c, d, { ...d }]);
  assert.equal(score.missing, 0);
  assert.equal(score.unexpected, 1);
  assert.equal(score.quantityExact, 2);
  assert.equal(score.unitPriceExact, 2);
  assert.equal(score.jointExact, 0);
  assert.equal(score.jointMismatch, 2);
  assert.equal(compareRows([a, a], [a]).missing, 1);
});

Deno.test("운영 요청의 모델 필드·헤더는 선택권이 없고 기본 모델은 고정된다", async () => {
  const bytes = await Deno.readFile(
    new URL("../../../test/fixtures/synthetic-order.png", import.meta.url),
  );
  const files = [{
    id: "synthetic-clear",
    mime: "image/png",
    data: Buffer.from(bytes).toString("base64"),
  }];
  let upstreamCalls = 0;
  const config = {
    projectUrl: "https://comparison.invalid",
    publicKey: "fixture",
    openaiKey: "fixture",
  };
  const handler = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) {
      return Response.json({
        id: "11111111-1111-4111-8111-111111111111",
        role: "authenticated",
        is_anonymous: false,
      });
    }
    if (String(url).endsWith("order_summary_take_slot_v1")) {
      return Response.json(true);
    }
    upstreamCalls++;
    const body = JSON.parse(String(init.body));
    assert.equal(body.model, model);
    assert.equal(body.reasoning, undefined);
    return Response.json({}, { status: 429 });
  });
  const request = (body: Record<string, unknown>) =>
    new Request(
      "https://comparison.invalid/functions/v1/order-summary?model=gpt-6.1-terra",
      {
        method: "POST",
        headers: {
          authorization: "Bearer fixture",
          "content-type": "application/json",
          "x-order-summary-model": terraComparisonModel,
        },
        body: JSON.stringify(body),
      },
    );
  assert.equal(
    (await handler(request({ version, files, model: terraComparisonModel })))
      .status,
    400,
  );
  assert.equal(upstreamCalls, 0);
  assert.equal((await handler(request({ version, files }))).status, 429);
  assert.equal(upstreamCalls, 1);
  assert.throws(
    () =>
      summaryHandler(
        config,
        undefined,
        undefined,
        undefined,
        "arbitrary" as typeof model,
      ),
    /Unsupported order summary model/,
  );
});

Deno.test("계약상 틀린 모델 결과는 누락 0건으로 점수를 부여하지 않는다", async () => {
  const outcomes = await compareSyntheticOrderModels((profile) =>
    profile === model
      ? report(structuredClone(rows))
      : Response.json({ status: "completed", output: [] })
  );
  assert.equal(outcomes[0].score?.jointExact, 27);
  assert.equal(outcomes[1].score, null);
  assert.equal(outcomes[1].status, 502);
});
