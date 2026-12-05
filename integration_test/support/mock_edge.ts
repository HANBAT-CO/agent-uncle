// 기기 통합 테스트 전용. 고정 합성 파일만 허용하며 외부 fetch를 실행하지 않는다.
import { Buffer } from "node:buffer";
import { summaryHandler } from "../../supabase/functions/order-summary/handler.ts";
const base = new URL("../../test/fixtures/", import.meta.url);
const sample = JSON.parse(
  await Deno.readTextFile(new URL("order_summary_response.json", base)),
);
const allowed = new Set(
  await Promise.all(
    ["png", "xlsx"].map(async (ext) =>
      Buffer.from(await Deno.readFile(new URL("synthetic-order." + ext, base)))
        .toString("base64")
    ),
  ),
);
const respond = (value: unknown, status = 200) =>
  Response.json(value, { status });
const handler = summaryHandler({
  projectUrl: "https://synthetic.invalid",
  publicKey: "synthetic-public",
  openaiKey: "synthetic-server",
}, (url, init) => {
  const target = String(url), headers = new Headers(init?.headers);
  if (
    target === "https://synthetic.invalid/auth/v1/user" &&
    headers.get("authorization") === "Bearer synthetic-session"
  ) {
    return respond({
      id: "11111111-1111-4111-8111-111111111111",
      role: "authenticated",
      is_anonymous: false,
    });
  }
  if (
    target ===
      "https://synthetic.invalid/rest/v1/rpc/order_summary_take_slot_v1"
  ) return respond(true);
  if (
    target === "https://api.openai.com/v1/responses" &&
    headers.get("authorization") === "Bearer synthetic-server"
  ) {
    const body = JSON.parse(String(init?.body));
    if (
      body.text.format.strict !== true || !body.instructions ||
      body.store !== false
    ) throw Error("contract");
    return respond({
      status: "completed",
      output: [{
        type: "message",
        role: "assistant",
        status: "completed",
        content: [{ type: "output_text", text: JSON.stringify(sample) }],
      }],
    });
  }
  return respond({}, 401);
});
Deno.serve({ hostname: "127.0.0.1", port: 18766 }, async (req) => {
  if (
    new URL(req.url).pathname !== "/functions/v1/order-summary" ||
    req.method !== "POST"
  ) return respond({}, 404);
  if (Number(req.headers.get("content-length")) > 80000) {
    return respond({}, 413);
  }
  const packet = await req.clone().json();
  if (packet.files?.length !== 1 || !allowed.has(packet.files[0].data)) {
    return respond({}, 403);
  }
  return handler(req);
});
