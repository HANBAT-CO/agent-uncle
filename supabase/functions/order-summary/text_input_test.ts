import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { SummaryError, validatedPhotoContext, version } from "./contract.ts";
import { summaryHandler } from "./handler.ts";
import { maxOrderTextLength, modelInput } from "./inputs.ts";
import { orderJobsRouter } from "./jobs.ts";

const raw =
  '소매처: 봄날상점\r\n뉴\t3층\t007\t드루와\n감사합니다\n"source_id = other"';
const source = (value: string | Buffer) => ({
  id: "text-1",
  mime: "text/plain",
  data: (typeof value === "string" ? Buffer.from(value, "utf8") : value)
    .toString("base64"),
});
const config = {
  projectUrl: "https://project.invalid",
  publicKey: "fixture-key",
  openaiKey: "fixture-server",
};
const user = {
  id: "11111111-1111-4111-8111-111111111111",
  role: "authenticated",
  is_anonymous: false,
};
const req = (body: unknown, job = false) =>
  new Request(config.projectUrl + "/functions/v1/order-summary", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer fixture",
      ...(job ? { "x-order-summary-job": "1" } : {}),
    },
    body: JSON.stringify(body),
  });
const row = (id: string) => ({
  source_id: id,
  location: "텍스트 2행",
  vendor: "드루와",
  market: "뉴",
  address: "3층 007",
  product: null,
  color: null,
  size: null,
  quantity: null,
  unit_price: null,
  amount: null,
  kind: null,
  review: [
    { field: "product", reason: "미기재" },
    { field: "quantity", reason: "미기재" },
    { field: "source", reason: "소매처: 봄날상점" },
  ],
});

Deno.test("텍스트는 별도 자료로 감싸며 출처 표기나 줄바꿈을 명령으로 해석하지 않는다", async () => {
  const requests: string[] = [];
  const handle = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) return Response.json(user);
    if (String(url).includes("/rest/v1/rpc/")) return Response.json(true);
    requests.push(String(init.body));
    return Response.json({
      status: "completed",
      output: [{
        type: "message",
        role: "assistant",
        status: "completed",
        content: [{
          type: "output_text",
          text: JSON.stringify({
            version,
            sources: [{ id: "text-1", notes: [] }],
            rows: [row("text-1")],
          }),
        }],
      }],
    });
  });
  const response = await handle(req({ version, files: [source(raw)] }));
  assert.equal(response.status, 200);
  assert.equal(requests.length, 1);
  const body = JSON.parse(requests[0]);
  assert.equal(body.store, false);
  assert(!body.instructions.includes(raw));
  assert(body.instructions.includes("order_text"));
  assert.deepEqual(body.input, [{
    role: "user",
    content: [
      { type: "input_text", text: "source_id = text-1" },
      { type: "input_text", text: JSON.stringify({ order_text: raw }) },
    ],
  }]);
  const result = await response.json();
  assert.equal(result.rows.length, 1);
  const first = result.rows[0];
  assert.equal(first.market, "누죤");
  assert.equal(first.address, "3층 007호");
  assert.equal(first.vendor, "드루와");
  assert(
    first.review.some((entry: { reason: string }) =>
      entry.reason === "소매처: 봄날상점"
    ),
  );
});

Deno.test("비어 있거나 손상된 텍스트·중복 출처·한도 초과·OCR 첨부를 거부한다", async () => {
  const valid = source("한".repeat(maxOrderTextLength));
  await modelInput([valid]);
  for (
    const invalid of [
      [source(" \t\r\n")],
      [source("본문\u0000")],
      [source(Buffer.from([0xff, 0xfe]))],
      [source("a".repeat(maxOrderTextLength + 1))],
      [source("한".repeat(maxOrderTextLength + 1))],
      [source(raw), source(raw)],
      [{ ...source(raw), ocr: [] }],
      [{ ...source(raw), mime: "text/html" }],
    ]
  ) await assert.rejects(() => modelInput(invalid), SummaryError);
});

Deno.test("사진·텍스트·XLSX 혼합 시 원본 순서와 셀 값을 지키고 텍스트에만 별도 주소 보정을 적용한다", async () => {
  const fixture = async (ext: string) =>
    Buffer.from(
      await Deno.readFile(
        new URL(
          "../../../test/fixtures/synthetic-order." + ext,
          import.meta.url,
        ),
      ),
    ).toString("base64");
  const packet = await modelInput([
    { id: "p", mime: "image/png", data: await fixture("png") },
    source(raw),
    {
      id: "x",
      mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
      data: await fixture("xlsx"),
    },
  ]);
  assert.deepEqual(packet.ids, ["p", "text-1", "x"]);
  assert.deepEqual([...packet.textIds], ["text-1"]);
  assert.equal(packet.content[1].type, "input_image");
  assert.deepEqual(packet.content[3], {
    type: "input_text",
    text: JSON.stringify({ order_text: raw }),
  });
  const workbook = packet.content[5];
  assert(workbook.type === "input_text" && JSON.parse(workbook.text).cells);
  const value = {
    version,
    messages: [],
    sources: packet.ids.map((id, i) => ({
      id,
      notes: [],
      layout: ["invoice", "text", "workbook"][i],
    })),
    rows: packet.ids.map((id) => ({
      ...row(id),
      vendor: id === "p" ? "포도" : "감사합니다",
    })),
  };
  const photoIds = new Set(["p"]);
  const result = validatedPhotoContext(
    structuredClone(value),
    packet.ids,
    photoIds,
    packet.textIds,
  );
  const [photo, text, sheet] = result.rows as ReturnType<typeof row>[];
  assert.equal(photo.vendor, "포도");
  assert.equal(text.vendor, null);
  assert.equal(text.market, "누죤");
  assert.equal(sheet.market, "뉴");
  assert.equal(sheet.vendor, "감사합니다");
  assert(sheet.review.some((entry) => entry.reason === "소매처: 봄날상점"));
  value.sources[1].layout = "workbook";
  assert.throws(() =>
    validatedPhotoContext(value, packet.ids, photoIds, packet.textIds)
  );
});

Deno.test("비동기 작업 접수 전에 텍스트를 검사하고 공개 응답에는 원문을 반환하지 않는다", async () => {
  let stored = 0;
  const id = "22222222-2222-4222-8222-222222222222";
  const run = () => {
    throw Error("작업 접수 시에는 모델을 호출하지 않는다");
  };
  const handler = orderJobsRouter(
    {
      ...config,
      enabled: true,
      serviceKey: "fixture",
      workerKey: "fixture-worker-00001111222233334444",
    },
    run,
    run,
    (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) return Response.json(user);
      const packet = JSON.parse(String(init.body));
      assert.deepEqual(packet.groups, [[source(raw)]]);
      stored++;
      return Response.json({
        id,
        state: "queued",
        completed: 0,
        total: 1,
        source_ids: ["text-1"],
        retryable: false,
      });
    },
  );
  const start = (value: string) =>
    handler(req({ job_op: "start", key: id, groups: [[source(value)]] }, true));
  const bad = await start("\t");
  assert.equal(bad.status, 422);
  assert.equal(stored, 0);
  const accepted = await start(raw);
  assert.equal(accepted.status, 202);
  assert.equal(stored, 1);
  assert(!(await accepted.text()).includes(source(raw).data));
});
