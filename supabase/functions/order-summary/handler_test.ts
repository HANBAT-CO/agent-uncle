import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import JSZip from "jszip";
import { model, summaryHandler } from "./handler.ts";
import {
  emptySourceNote,
  instructions,
  InvalidResult,
  missingValueReason,
  schema,
  validated,
  version,
} from "./contract.ts";
import { visibleCells } from "./workbook.ts";
import { modelInput } from "./inputs.ts";

const fixtures = new URL("../../../test/fixtures/", import.meta.url);
const result = JSON.parse(
  await Deno.readTextFile(new URL("order_summary_response.json", fixtures)),
);
const png = Buffer.from(
  await Deno.readFile(new URL("synthetic-order.png", fixtures)),
);
const book = Buffer.from(
  await Deno.readFile(new URL("synthetic-order.xlsx", fixtures)),
);
const mime =
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
const file = (data: Buffer = png, type = "image/png", id = "b1-1") => ({
  id,
  mime: type,
  data: data.toString("base64"),
});
const packet = { version, files: [file()] };
const request = (body: unknown = packet, token = "test-session") =>
  new Request("https://project.invalid/functions/v1/order-summary", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(token ? { authorization: "Bearer " + token } : {}),
    },
    body: JSON.stringify(body),
  });
const message = (json: unknown = result) => ({
  status: "completed",
  output: [{
    type: "message",
    role: "assistant",
    status: "completed",
    content: [{ type: "output_text", text: JSON.stringify(json) }],
  }],
});
const config = {
  projectUrl: "https://project.invalid",
  publicKey: "test-public",
  openaiKey: "test-secret",
};
const user = {
  id: "11111111-1111-4111-8111-111111111111",
  role: "authenticated",
  is_anonymous: false,
};
function scenario(
  responses: Response[],
  check?: (url: string, init: RequestInit, index: number) => void,
) {
  let calls = 0;
  const handler = summaryHandler(config, (url, init) => {
    const i = calls++;
    check?.(String(url), init!, i);
    return responses[i] ?? Response.json({}, { status: 599 });
  });
  return { handler, count: () => calls };
}
const ok = (value: unknown) => Response.json(value);
Deno.test("인증, 원자적 할당량, 서버 키와 실제 Responses HTTP 계약", async () => {
  const seen: { url: string; init: RequestInit }[] = [];
  const { handler } = scenario(
    [ok(user), ok(true), ok(message())],
    (url, init) => seen.push({ url, init }),
  );
  const response = await handler(request());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), result);
  assert.deepEqual(seen.map((s) => s.url), [
    "https://project.invalid/auth/v1/user",
    "https://project.invalid/rest/v1/rpc/order_summary_take_slot_v1",
    "https://api.openai.com/v1/responses",
  ]);
  for (const s of seen.slice(0, 2)) {
    assert.equal(
      new Headers(s.init.headers).get("authorization"),
      "Bearer test-session",
    );
    assert.equal(new Headers(s.init.headers).get("apikey"), "test-public");
  }
  const upstream = seen[2].init;
  assert.equal(upstream.method, "POST");
  assert.equal(upstream.redirect, "error");
  assert.equal(
    new Headers(upstream.headers).get("authorization"),
    "Bearer test-secret",
  );
  assert.equal(new Headers(upstream.headers).get("apikey"), null);
  assert(!String(upstream.body).includes("test-session"));
  assert(!String(upstream.body).includes(user.id));
  const b = JSON.parse(String(upstream.body));
  assert.equal(b.model, model);
  assert.equal(b.store, false);
  assert.equal(b.instructions, instructions);
  assert.deepEqual(b.text.format, {
    type: "json_schema",
    name: "order_summary_v2",
    strict: true,
    schema,
  });
  const row = b.text.format.schema.properties.rows.items;
  const keys = [
    "source_id",
    "location",
    "market",
    "vendor",
    "address",
    "review",
  ];
  assert.deepEqual(Object.keys(row.properties), keys);
  assert.deepEqual(row.required, keys);
  assert.deepEqual(row.properties.review.items.properties.field.enum, [
    "market",
    "vendor",
    "address",
    "source",
    "overlap",
  ]);
  assert.equal(b.input[0].content[1].type, "input_image");
  assert.match(b.input[0].content[1].image_url, /^data:image\/png;base64,/);
  assert(!b.tools && !b.previous_response_id && !b.messages);
});
Deno.test("미인증, 익명 세션, 잘못된 설정, 분산 제한 및 원본 버전 거부", async () => {
  const unauth = scenario([]);
  assert.equal((await unauth.handler(request(packet, ""))).status, 401);
  assert.equal(unauth.count(), 0);
  for (
    const [responses, status] of [
      [[new Response(null, { status: 401 })], 401],
      [[ok({ ...user, is_anonymous: true })], 401],
      [[ok(user), ok(false)], 429],
      [[ok(user), new Response(null, { status: 500 })], 503],
    ] as [Response[], number][]
  ) {
    const s = scenario(responses);
    assert.equal((await s.handler(request())).status, status);
    assert.equal(s.count(), responses.length);
  }
  const s = scenario([ok(user), ok(true)]);
  assert.equal(
    (await s.handler(request({ ...packet, version: "order-summary.v1" })))
      .status,
    409,
  );
  assert.equal(s.count(), 2);
  const missing = summaryHandler({ ...config, openaiKey: "" }, () => {
    throw Error("must not send");
  });
  assert.equal((await missing(request())).status, 503);
});
Deno.test("거절·불완전·버전·잘못된 응답·잘못된 출처·필수 키 누락·429를 성공 처리하지 않는다", async () => {
  const refused = message();
  refused.output[0].content = [{
    type: "refusal",
    text: "secret provider text",
  }];
  const altered = structuredClone(result);
  delete altered.rows[0].vendor;
  const foreign = structuredClone(result);
  foreign.rows[0].source_id = "not-input";
  for (
    const [res, status, code] of [
      [ok(refused), 422, "refused"],
      [ok({ ...message(), status: "incomplete" }), 502, "incomplete"],
      [ok(message({ ...result, version: "other" })), 502, "version_mismatch"],
      [ok(message(altered)), 502, "invalid_result"],
      [ok(message(foreign)), 502, "invalid_result"],
      [ok({ ...message(), output: [] }), 502, "invalid_result"],
      [new Response("broken"), 502, "invalid_result"],
      [new Response("provider data", { status: 429 }), 429, "rate_limited"],
    ] as [Response, number, string][]
  ) {
    const s = scenario([ok(user), ok(true), res]);
    const reply = await s.handler(request());
    assert.equal(reply.status, status);
    assert.deepEqual(await reply.json(), { error: code });
  }
});
Deno.test("엑셀의 일곱 상세 열은 제목과 값 모두 제외하고 원래 점포 셀 주소를 보낸다", async () => {
  const input = await modelInput([file(book, mime)]);
  const item = input.content[1];
  assert(item.type === "input_text");
  assert.deepEqual(JSON.parse(item.text).cells, [
    ["합성표", "A1", "시장"],
    ["합성표", "B1", "도매처"],
    ["합성표", "C1", "주소"],
    ["합성표", "A2", "합성상가"],
    ["합성표", "B2", "시험상점"],
    ["합성표", "C2", "가상1층"],
  ]);
});

Deno.test("점포 표에서 개인 열은 숨기고 제목과 같은 상호 및 비정형 위치를 보존한다", async () => {
  const zip = await JSZip.loadAsync(book);
  const path = "xl/worksheets/sheet1.xml";
  const sheet = await zip.file(path)!.async("string");
  const cells = [
    ["뉴", "수량", "지하1층 306"],
    ["시장", "연락처", "도매처", "계좌 번호", "주소", "메모"],
    ["뉴", "PRIVATE_PHONE", "상품명", "PRIVATE_ACCOUNT", "3층 D09", "정문"],
    [
      "디오트",
      "PRIVATE_PHONE",
      "드루와",
      "PRIVATE_ACCOUNT",
      "1층 가48",
      "후문",
    ],
  ].map((row, i) =>
    '<row r="' + (i + 1) + '">' +
    row.map((s, j) =>
      '<c r="' + String.fromCharCode(65 + j) + (i + 1) +
      '" t="inlineStr"><is><t>' + s + "</t></is></c>"
    ).join("") + "</row>"
  ).join("");
  zip.file(
    path,
    sheet.replace(
      /<sheetData>.*<\/sheetData>/s,
      "<sheetData>" + cells + "</sheetData>",
    ),
  );
  const filtered = await visibleCells(
    await zip.generateAsync({ type: "nodebuffer" }),
  );
  assert.deepEqual(filtered.map(([, ref, value]) => [ref, value]), [
    ["A1", "뉴"],
    ["B1", "수량"],
    ["C1", "지하1층 306"],
    ["A2", "시장"],
    ["C2", "도매처"],
    ["E2", "주소"],
    ["F2", "메모"],
    ["A3", "뉴"],
    ["C3", "상품명"],
    ["E3", "3층 D09"],
    ["F3", "정문"],
    ["A4", "디오트"],
    ["C4", "드루와"],
    ["E4", "1층 가48"],
    ["F4", "후문"],
  ]);
});

Deno.test("표와 이미지 혼합, 원본 순서 보존, 숨긴 셀·파일명·사진 메타데이터 제거", async () => {
  const zip = await JSZip.loadAsync(book);
  const path = "xl/worksheets/sheet1.xml",
    sheet = await zip.file(path)!.async("string");
  zip.file(
    path,
    sheet.replace(
      "<sheetData>",
      '<cols><col min="3" max="3" hidden="1"/></cols><sheetData>',
    ).replace(
      "</sheetData>",
      '<row r="3" hidden="1"><c r="A3" t="inlineStr"><is><t>HIDDEN_VALUE</t></is></c></row></sheetData>',
    ),
  );
  const encoded = await zip.generateAsync({ type: "nodebuffer" });
  assert((await visibleCells(encoded)).length > 0);
  const note = Buffer.from("SyntheticComment\0DROP_THIS_METADATA");
  const chunk = Buffer.alloc(12 + note.length);
  chunk.writeUInt32BE(note.length);
  chunk.write("tEXt", 4);
  note.copy(chunk, 8);
  const annotated = Buffer.concat([
    png.subarray(0, 33),
    chunk,
    png.subarray(33),
  ]);
  const input = await modelInput([
    file(encoded, mime, "a"),
    file(annotated, "image/png", "b"),
  ]);
  assert.deepEqual(input.ids, ["a", "b"]);
  assert.equal(input.content.length, 4);
  const serialized = JSON.stringify(input.content);
  assert(!serialized.includes("HIDDEN_VALUE"));
  assert(serialized.includes("시험상점"));
  const cellItem = input.content[1];
  assert(cellItem.type === "input_text");
  const { cells } = JSON.parse(cellItem.text) as {
    cells: [string, string, string][];
  };
  assert(!cells.some(([, address]) => address === "C1" || address === "C2"));
  const img = input.content[3];
  assert(img.type === "input_image");
  assert(!Buffer.from(img.image_url.split(",")[1], "base64").includes(note));
  await assert.rejects(() => modelInput([file(book, "image/png")]));
  await assert.rejects(() => modelInput([file(png, mime)]));
  await assert.rejects(() => modelInput([file(), file()]));
  await assert.rejects(() => modelInput([{ ...file(), name: "private" }]));
  await assert.rejects(() => modelInput(Array(21).fill(file())));
});
Deno.test("시간 제한은 외부 응답 원문 없이 종료한다", async () => {
  const handler = summaryHandler(
    config,
    (_url, opts) =>
      new Promise((_resolve, reject) => {
        opts!.signal!.addEventListener("abort", () => reject(Error("test")), {
          once: true,
        });
      }),
    15,
  );
  const r = await handler(request());
  assert.equal(r.status, 504);
  assert.deepEqual(await r.json(), { error: "timeout" });
});
Deno.test("허용한 메서드, 버전, 크기와 MIME을 호출 전에 검증한다", async () => {
  const noCalls = scenario([]);
  assert.equal(
    (await noCalls.handler(
      new Request("https://project.invalid", { method: "OPTIONS" }),
    )).status,
    204,
  );
  assert.equal(
    (await noCalls.handler(new Request("https://project.invalid"))).status,
    405,
  );
  assert.equal(noCalls.count(), 0);
  for (
    const [headers, status] of [[{ "content-length": "999999999" }, 413], [{
      "content-type": "text/plain",
    }, 415]] as [Record<string, string>, number][]
  ) {
    const s = scenario([ok(user)]), req = request();
    for (const [k, v] of Object.entries(headers)) req.headers.set(k, v);
    assert.equal((await s.handler(req)).status, status);
    assert.equal(s.count(), 1);
  }
  const bad = scenario([ok(user), ok(true)]);
  assert.equal(
    (await bad.handler(request({ version, files: [file(book, "image/png")] })))
      .status,
    422,
  );
  assert.equal(bad.count(), 2);
});

Deno.test("중간 commentary와 reasoning 뒤의 유일한 최종 JSON을 검증한다", async () => {
  const final = { ...message().output[0], phase: "final_answer" };
  const commentary = {
    ...final,
    phase: "commentary",
    content: [{ type: "output_text", text: "합성 중간 설명" }],
  };
  const upstream = {
    status: "completed",
    output: [commentary, { type: "reasoning" }, final],
  };
  const s = scenario([ok(user), ok(true), ok(upstream)]);
  const reply = await s.handler(request());
  assert.equal(reply.status, 200);
  assert.deepEqual(await reply.json(), result);
  assert.equal(s.count(), 3);
});

Deno.test("중간 설명만 있거나 최종 답이 모호하면 실패하며 거절·미완료 응답은 격리한다", async () => {
  const final = { ...message().output[0], phase: "final_answer" };
  const commentary = { ...final, phase: "commentary" };
  const refused = {
    ...commentary,
    content: [{ type: "refusal", refusal: "SYNTHETIC_PRIVATE" }],
  };
  for (
    const [items, code] of [
      [[commentary], "invalid_result"],
      [[final, final], "invalid_result"],
      [[final, commentary], "invalid_result"],
      [[{ ...final, phase: "unknown" }], "invalid_result"],
      [[commentary, { ...final, status: "incomplete" }], "incomplete"],
      [[refused, final], "refused"],
      [[commentary, {
        ...final,
        content: [{ type: "output_text", text: "{" }],
      }], "invalid_result"],
      [[commentary, {
        ...final,
        content: [...final.content, ...final.content],
      }], "invalid_result"],
    ] as [unknown[], string][]
  ) {
    const s = scenario([
      ok(user),
      ok(true),
      ok({ status: "completed", output: items }),
    ]);
    const reply = await s.handler(request());
    assert.equal(reply.status, code === "refused" ? 422 : 502);
    assert.deepEqual(await reply.json(), { error: code });
    assert.equal(s.count(), 3);
  }
});

Deno.test("진단은 규격 경로·원인·상태·생성한 ID만 기록하며 사용자 값과 임의 키를 담지 않는다", async () => {
  const marker = "PRIVATE_SYNTHETIC_FIELD";
  for (
    const [patch, stage, category, path] of [
      [{ [marker]: marker }, "schema", "unexpected_property", "$.rows[]"],
      [{ vendor: 0 }, "schema", "type", "$.rows[].vendor"],
      [
        { market: null, vendor: null, address: null },
        "domain",
        "empty_vendor_row",
        "$.rows[]",
      ],
      [
        { review: [{ field: marker, reason: marker }] },
        "schema",
        "enum",
        "$.rows[].review[].field",
      ],
      [{ source_id: marker }, "domain", "unknown_source", "$.rows[].source_id"],
    ] as [Record<string, unknown>, string, string, string][]
  ) {
    const changed = structuredClone(result);
    Object.assign(changed.rows[0], patch);
    const responses = [ok(user), ok(true), ok(message(changed))];
    const diagnostics: unknown[] = [];
    const handler = summaryHandler(
      config,
      () => responses.shift()!,
      25000,
      (e) => diagnostics.push(e),
    );
    const response = await handler(request());
    const id = response.headers.get("x-order-summary-request-id");
    assert.match(id ?? "", /^[a-f0-9-]{36}$/);
    assert.deepEqual(diagnostics, [{
      request_id: id,
      status: 502,
      stage,
      category,
      path,
    }]);
    assert.deepEqual(await response.json(), { error: "invalid_result" });
    assert.equal(responses.length, 0);
  }
});

Deno.test("상호·호수 원문과 검토 사유를 보존하고 미판독 원본에는 메모를 붙인다", async () => {
  const store = structuredClone(result);
  Object.assign(store.rows[0], {
    market: "뉴",
    vendor: "드루와",
    address: "3층 D09",
  });
  const unknown = structuredClone(result);
  unknown.rows[0].address = null;
  unknown.rows[0].review = [{
    field: "address",
    reason: "호수 뒷부분이 잘림",
  }];
  for (
    const value of [store, unknown, {
      ...result,
      rows: [],
      sources: [{ id: "b1-1", notes: ["합성 원본에 행 없음"] }],
    }]
  ) {
    const s = scenario([ok(user), ok(true), ok(message(value))]);
    const r = await s.handler(request());
    assert.equal(r.status, 200);
    assert.deepEqual(await r.json(), value);
  }
  const empty = { ...result, rows: [], sources: [{ id: "b1-1", notes: [] }] };
  const diagnostics: unknown[] = [];
  const responses = [ok(user), ok(true), ok(message(empty))];
  const handler = summaryHandler(
    config,
    () => responses.shift()!,
    25000,
    (e) => diagnostics.push(e),
  );
  const r = await handler(request());
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), {
    ...empty,
    sources: [{ id: "b1-1", notes: [emptySourceNote] }],
  });
  assert.deepEqual(diagnostics, []);
});

Deno.test("여러 원본 중 일부만 비어도 나머지 결과를 버리지 않는다", async () => {
  const two = {
    version,
    files: [file(png, "image/png", "b1-1"), file(png, "image/png", "b1-2")],
  };
  const partial = {
    ...result,
    sources: [{ id: "b1-1", notes: [] }, { id: "b1-2", notes: [] }],
  };
  const s = scenario([ok(user), ok(true), ok(message(partial))]);
  const r = await s.handler(request(two));
  assert.equal(r.status, 200);
  const body = await r.json();
  assert.deepEqual(body.rows, result.rows);
  assert.deepEqual(body.sources, [
    { id: "b1-1", notes: [] },
    { id: "b1-2", notes: [emptySourceNote] },
  ]);
});

Deno.test("원본에 없을 수 있는 칸의 null 사유가 빠지면 기본 검토 사유를 붙여 돌려준다", async () => {
  for (const field of ["market", "vendor", "address"]) {
    const changed = structuredClone(result);
    changed.rows[0][field] = null;
    changed.rows[0].review = changed.rows[0].review.filter((
      r: { field: string },
    ) => r.field !== field);
    const expected = structuredClone(changed);
    expected.rows[0].review.push({ field, reason: missingValueReason });
    const diagnostics: unknown[] = [];
    const responses = [ok(user), ok(true), ok(message(changed))];
    const handler = summaryHandler(
      config,
      () => responses.shift()!,
      25000,
      (e) => diagnostics.push(e),
    );
    const response = await handler(request());
    assert.equal(response.status, 200, field);
    assert.deepEqual(await response.json(), expected);
    assert.deepEqual(diagnostics, []);
  }
});

Deno.test("제외된 일곱 항목은 값이 비어 있거나 검토 사유에만 있어도 거부한다", () => {
  for (
    const field of [
      "product",
      "color",
      "size",
      "quantity",
      "unit_price",
      "amount",
      "kind",
    ]
  ) {
    for (
      const patch of [{ [field]: null }, {
        review: [{ field, reason: "미기재" }],
      }]
    ) {
      const changed = structuredClone(result);
      Object.assign(changed.rows[0], patch);
      assert.throws(() => validated(changed, ["b1-1"]), InvalidResult, field);
    }
  }
});

Deno.test("같은 도매처가 여러 원본에 반복되어도 각 행과 겹침 근거를 유지한다", async () => {
  const files = ["b1-1", "b1-2"].map((id) => file(png, "image/png", id));
  const expected = {
    version,
    sources: files.map(({ id }) => ({ id, notes: [] })),
    rows: files.map(({ id }) => ({
      ...result.rows[0],
      source_id: id,
      review: [{ field: "overlap", reason: "같은 화면의 반복 가능성" }],
    })),
  };
  const s = scenario([ok(user), ok(true), ok(message(expected))]);
  const response = await s.handler(request({ version, files }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), expected);
});

Deno.test("기본 제한 시간은 Edge 요청 유휴 한도 150초 안에서 여유 있게 길다", () => {
  const original = AbortSignal.timeout;
  let deadline = 0;
  AbortSignal.timeout = (ms: number) => {
    deadline = ms;
    return original.call(AbortSignal, ms);
  };
  try {
    void summaryHandler(config, () => ok({}))(request(packet, ""));
  } finally {
    AbortSignal.timeout = original;
  }
  assert.ok(deadline >= 90_000 && deadline <= 120_000, String(deadline));
});

Deno.test("OpenAI 오류·미완료·예상 밖 예외는 고정 식별자만 진단 로그에 남긴다", async () => {
  const marker = "PRIVATE_SYNTHETIC_TEXT";
  for (
    const [res, status, code, category, path] of [
      [
        Response.json({
          error: {
            type: "invalid_request_error",
            code: "model_not_found",
            message: marker,
          },
        }, { status: 404 }),
        502,
        "upstream",
        "http_404",
        "invalid_request_error/model_not_found",
      ],
      [
        new Response(marker, { status: 500 }),
        502,
        "upstream",
        "http_500",
        "unknown/unknown",
      ],
      [
        new Response(marker, { status: 429 }),
        429,
        "rate_limited",
        "http_429",
        "unknown/unknown",
      ],
      [
        ok({
          status: "incomplete",
          incomplete_details: { reason: "max_output_tokens" },
          output: [],
        }),
        502,
        "incomplete",
        "incomplete",
        "max_output_tokens",
      ],
      [
        ok({ status: "failed", error: { code: marker + " " }, output: [] }),
        502,
        "incomplete",
        "incomplete",
        "unknown",
      ],
    ] as [Response, number, string, string, string][]
  ) {
    const responses = [ok(user), ok(true), res];
    const diagnostics: unknown[] = [];
    const handler = summaryHandler(
      config,
      () => responses.shift()!,
      25000,
      (e) => diagnostics.push(e),
    );
    const response = await handler(request());
    const id = response.headers.get("x-order-summary-request-id");
    assert.match(id ?? "", /^[a-f0-9-]{36}$/);
    assert.equal(response.status, status);
    assert.deepEqual(await response.json(), { error: code });
    assert.deepEqual(diagnostics, [{
      request_id: id,
      status,
      stage: "upstream",
      category,
      path,
    }]);
    assert.ok(!JSON.stringify(diagnostics).includes(marker));
  }
  const diagnostics: unknown[] = [];
  const handler = summaryHandler(
    config,
    () => {
      throw new TypeError(marker);
    },
    25000,
    (e) => diagnostics.push(e),
  );
  const response = await handler(request());
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "unavailable" });
  assert.equal((diagnostics[0] as { stage: string }).stage, "internal");
  assert.equal((diagnostics[0] as { category: string }).category, "TypeError");
  assert.ok(!JSON.stringify(diagnostics).includes(marker));
});
