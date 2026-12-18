import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { Buffer } from "node:buffer";
import { receiptHeader, terraReviewHandler } from "./handler.ts";

const fixtures = new URL("../../../test/fixtures/", import.meta.url);
const png = Buffer.from(
  await Deno.readFile(new URL("synthetic-order.png", fixtures)),
);
const summary = JSON.parse(
  await Deno.readTextFile(new URL("order_summary_response.json", fixtures)),
);
const photo = { id: "b1-1", mime: "image/png", data: png.toString("base64") };
const payload = { version: "order-summary.v2", files: [photo] };
const key = "3".repeat(64);
const now = 1_800_000_000;
const config = {
  enabled: true,
  projectUrl: "https://staging.invalid",
  publicKey: "test-public",
  openaiKey: "no-real-key",
  operatorId: "11111111-1111-4111-8111-111111111111",
  receiptKey: key,
  runId: "22222222-2222-4222-8222-222222222222",
  serviceKey: "test-server-only",
};
const digest = createHash("sha256").update(png).digest("hex");
const receipt = (n: number, patch = {}) => {
  const data = {
    v: 1,
    nonce: "88888888-8888-4888-8888-" + String(n).padStart(12, "0"),
    expires: now + 100,
    sha256: [digest],
    ...patch,
  };
  const encoded = Buffer.from(JSON.stringify(data)).toString("base64url");
  return encoded + "." +
    createHmac("sha256", key).update(encoded).digest("hex");
};
const request = (proof: string, body: unknown = payload) =>
  new Request(
    "https://staging.invalid/functions/v1/transformer-terra-review",
    {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: "Bearer fixture-session",
        [receiptHeader]: proof,
      },
      body: JSON.stringify(body),
    },
  );
const completed = () =>
  Response.json({
    status: "completed",
    output: [{
      type: "message",
      role: "assistant",
      status: "completed",
      content: [{ type: "output_text", text: JSON.stringify(summary) }],
    }],
  });
function scenario(
  setup = { providerStatus: 200, operator: config.operatorId },
) {
  const seen: string[] = [];
  const spent = new Set<string>();
  const handler = terraReviewHandler(config, (input, init) => {
    const url = String(input);
    seen.push(url);
    if (url.endsWith("/auth/v1/user")) {
      assert.equal(
        new Headers(init.headers).get("authorization"),
        "Bearer fixture-session",
      );
      return Response.json({ id: setup.operator, role: "authenticated" });
    }
    if (url.endsWith("/terra_review_consume_v1")) {
      assert.equal(
        new Headers(init.headers).get("authorization"),
        "Bearer " + config.serviceKey,
      );
      const { p_run, p_nonce } = JSON.parse(String(init.body));
      assert.equal(p_run, config.runId);
      if (spent.has(p_nonce) || spent.size >= 2) return Response.json(false);
      spent.add(p_nonce);
      return Response.json(true);
    }
    assert.equal(url, "https://api.openai.com/v1/responses");
    assert.equal(
      new Headers(init.headers).get("authorization"),
      "Bearer " + config.openaiKey,
    );
    const b = JSON.parse(String(init.body));
    assert.equal(b.model, "gpt-6.1-terra");
    assert.deepEqual(b.reasoning, { effort: "low" });
    assert.equal(b.store, false);
    assert.equal(b.text.format.name, "order_summary_v2");
    assert.deepEqual(b.text.format.schema.properties.rows.items.required, [
      "source_id",
      "location",
      "market",
      "vendor",
      "address",
      "review",
    ]);
    assert.equal(
      b.input[0].content[1].image_url,
      "data:image/png;base64," + photo.data,
    );
    assert(!String(init.body).includes("fixture-session"));
    assert(!String(init.body).includes(config.receiptKey));
    return setup.providerStatus === 200
      ? completed()
      : Response.json({}, { status: setup.providerStatus });
  }, () => now);
  return {
    handler,
    seen,
    providerCalls: () =>
      seen.filter((url) => url.endsWith("/v1/responses")).length,
  };
}
Deno.test("signed ordered input, operator and local receipt are required", async () => {
  const disabled = terraReviewHandler({ ...config, enabled: false }, () => {
    throw new Error("disabled must not contact services");
  });
  assert.equal((await disabled(request(receipt(1)))).status, 503);
  const other = scenario({ providerStatus: 200, operator: config.runId });
  assert.equal((await other.handler(request(receipt(1)))).status, 403);
  const test = scenario();
  for (
    const proof of [
      "",
      receipt(1, { expires: now - 1 }),
      receipt(1).replace(/.$/, "x"),
      receipt(1, { sha256: ["0".repeat(64)] }),
    ]
  ) {
    assert.equal((await test.handler(request(proof))).status, 403);
  }
  assert.equal(
    (await test.handler(request(receipt(1), { ...payload, model: "other" })))
      .status,
    400,
  );
  assert.equal(test.providerCalls(), 0);
  assert(!test.seen.some((url) => url.endsWith("_consume_v1")));
});

Deno.test("max two paid calls, no replay or implicit repair; read-only result", async () => {
  const test = scenario();
  const out = await test.handler(request(receipt(1)));
  assert.equal(out.status, 200);
  assert.deepEqual(await out.json(), {
    version: "transformer-terra-review.v1",
    review_only: true,
    summary,
  });
  assert.equal((await test.handler(request(receipt(1)))).status, 429);
  assert.equal((await test.handler(request(receipt(2)))).status, 200);
  assert.equal((await test.handler(request(receipt(3)))).status, 429);
  assert.equal(test.providerCalls(), 2);

  const failure = scenario({
    providerStatus: 502,
    operator: config.operatorId,
  });
  assert.equal((await failure.handler(request(receipt(1)))).status, 502);
  assert.equal(failure.providerCalls(), 1);
  assert.equal((await failure.handler(request(receipt(1)))).status, 429);
  assert.equal(failure.providerCalls(), 1);
});
