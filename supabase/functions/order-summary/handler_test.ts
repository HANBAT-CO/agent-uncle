import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import JSZip from "jszip";
import { model, summaryHandler } from "./handler.ts";
import {
  confirmedNoTaskNote,
  inspectSourceOutcomes,
  instructions,
  missingValueReason,
  photoContextInstructions,
  photoContextSchema,
  sparseInvoiceKeys,
  sparsePhotoCoordinates,
  validatedSparsePhotoContext,
  version,
} from "./contract.ts";
import { visibleCells } from "./workbook.ts";
import { modelInput } from "./inputs.ts";

const fixtures = new URL("../../../test/fixtures/", import.meta.url);
const result = JSON.parse(
  await Deno.readTextFile(new URL("order_summary_response.json", fixtures)),
);
// Contract HTTP fixtures use a real registry alias and a fictitious booth.
for (const row of result.rows) {
  row.market = "청평화";
  row.address = "3층 979호";
}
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
    content: [{
      type: "output_text",
      text: JSON.stringify(
        typeof json === "object" && json !== null && "rows" in json
          ? {
            messages: [],
            ...json,
            sources: "sources" in json && Array.isArray(json.sources)
              ? json.sources.map((source) => ({
                layout: "messages" in json && Array.isArray(json.messages) &&
                    json.messages.some((m) => m.source_id === source.id)
                  ? "chat"
                  : "invoice",
                ...source,
              }))
              : undefined,
          }
          : json,
      ),
    }],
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
  assert.equal(b.instructions, instructions + photoContextInstructions);
  assert.deepEqual(b.text.format, {
    type: "json_schema",
    name: "order_summary_photo_context_v1",
    strict: true,
    schema: photoContextSchema,
  });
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
    (await s.handler(request({ ...packet, version: "old" }))).status,
    409,
  );
  assert.equal(s.count(), 2);
  const missing = summaryHandler({ ...config, openaiKey: "" }, () => {
    throw Error("must not send");
  });
  assert.equal((await missing(request())).status, 503);
});
Deno.test("거절·불완전·버전·잘못된 응답·잘못된 출처·null 사유·429를 성공 처리하지 않는다", async () => {
  const refused = message();
  refused.output[0].content = [{
    type: "refusal",
    text: "secret provider text",
  }];
  const altered = structuredClone(result);
  altered.rows[0].quantity = null;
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
Deno.test("표와 이미지 혼합, 원본 순서 보존, 숨긴 셀·파일명·사진 메타데이터 제거", async () => {
  const zip = await JSZip.loadAsync(book);
  const path = "xl/worksheets/sheet1.xml",
    sheet = await zip.file(path)!.async("string");
  zip.file(
    path,
    sheet.replace(
      "<sheetData>",
      '<cols><col min="7" max="7" hidden="1"/></cols><sheetData>',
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
  assert(serialized.includes("합성셔츠"));
  const cellItem = input.content[1];
  assert(cellItem.type === "input_text");
  const { cells } = JSON.parse(cellItem.text) as {
    cells: [string, string, string][];
  };
  assert(!cells.some(([, address]) => address === "G1" || address === "G2"));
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
      [{ quantity: marker }, "schema", "type", "$.rows[].quantity"],
      [
        { quantity: null, review: [] },
        "domain",
        "missing_null_review",
        "$.rows[].quantity",
      ],
      [{ quantity: -1 }, "domain", "number_bounds", "$.rows[].quantity"],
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

Deno.test("숫자 0과 알 수 없는 null은 구분하고, 근거 없이 빈 사진은 완료시키지 않는다", async () => {
  const zero = structuredClone(result);
  zero.rows[0].quantity = 0;
  const unknown = structuredClone(result);
  unknown.rows[0].quantity = null;
  unknown.rows[0].review.push({
    field: "quantity",
    reason: "합성 표에서 수량을 구분할 수 없음",
  });
  for (const value of [zero, unknown]) {
    const s = scenario([ok(user), ok(true), ok(message(value))]);
    const r = await s.handler(request());
    assert.equal(r.status, 200);
    assert.deepEqual(await r.json(), value);
  }
  const empty = {
    ...result,
    rows: [],
    sources: [{
      id: "b1-1",
      notes: ["합성 원본에 행 없음"],
      layout: "invoice",
    }],
  };
  const diagnostics: unknown[] = [];
  const responses = [
    ok(user),
    ok(true),
    ok(message(empty)),
    ok(message(empty)),
  ];
  const handler = summaryHandler(
    config,
    () => responses.shift()!,
    25000,
    (entry) => diagnostics.push(entry),
  );
  const rejected = await handler(request());
  assert.equal(rejected.status, 502);
  assert.equal((await rejected.json()).split_exhausted, true);
  assert.equal(
    (diagnostics[0] as { category: string }).category,
    "source_unverified",
  );
});

Deno.test("공지뿐임을 확인한 사진은 빈 성공이고, 다른 원본의 주문은 그대로 유지한다", async () => {
  const two = {
    version,
    files: [file(png, "image/png", "b1-1"), file(png, "image/png", "b1-2")],
  };
  const emptyChat = {
    ...result,
    sources: [{ id: "b1-1", notes: [], layout: "invoice" }, {
      id: "b1-2",
      notes: [confirmedNoTaskNote],
      layout: "chat",
    }],
    messages: [contextMessage("b1-2", "n1", {
      actor_role: "system",
      kind: "admin",
      lines: [{ id: "l", text: "휴무 안내" }],
      targets: [],
    })],
  };
  const s = scenario([ok(user), ok(true), ok(message(emptyChat))]);
  const r = await s.handler(request(two));
  assert.equal(r.status, 200);
  const body = await r.json();
  assert.deepEqual(body.rows, result.rows);
  assert.deepEqual(body.sources, [
    { id: "b1-1", notes: [] },
    { id: "b1-2", notes: [confirmedNoTaskNote] },
  ]);
});

Deno.test("순수 공지라고 써도 불명확한 동작이 있으면 빈 결과로 완료하지 않는다", async () => {
  for (const missingEvidence of [false, true]) {
    const classified = compactChat("b1-1");
    classified.k = "admin";
    if (missingEvidence) {
      classified.l = [];
      classified.a = [];
    }
    const raw = {
      version,
      sources: [{ id: "b1-1", notes: [confirmedNoTaskNote], layout: "chat" }],
      rows: [],
      messages: [classified],
    };
    let calls = 0;
    const h = summaryHandler(
      config,
      () => {
        calls += 1;
        return calls === 1 ? ok(message(raw)) : tokensCut();
      },
      undefined,
      () => {},
      undefined,
      true,
    );
    const response = await h(request());
    assert.equal(response.status, 502);
    assert.equal(calls, 2);
  }
});

Deno.test("원본에 없을 수 있는 칸의 null 사유가 빠지면 기본 검토 사유를 붙여 돌려준다", async () => {
  for (
    const field of [
      "market",
      "vendor",
      "address",
      "color",
      "size",
      "unit_price",
      "amount",
      "kind",
    ]
  ) {
    const changed = structuredClone(result);
    changed.rows[0][field] = null;
    changed.rows[0].review = changed.rows[0].review.filter((
      r: { field: string },
    ) => r.field !== field);
    const expected = structuredClone(changed);
    if (field === "address") {
      expected.rows[0].market = null;
      expected.rows[0].review.push({
        field: "market",
        reason: "상가 약칭만으로 기존 구역을 특정할 수 없음",
      });
    }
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

Deno.test("모델이 적은 null 사유는 그대로 두고 중복 사유를 만들지 않는다", async () => {
  const s = scenario([ok(user), ok(true), ok(message())]);
  const response = await s.handler(request());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), result);
});

Deno.test("품명·수량 null의 사유 누락은 계속 계약 위반으로 거부한다", async () => {
  for (const field of ["product", "quantity"]) {
    const changed = structuredClone(result);
    changed.rows[0][field] = null;
    const s = scenario([ok(user), ok(true), ok(message(changed))]);
    const response = await s.handler(request());
    assert.equal(response.status, 502, field);
    assert.deepEqual(await response.json(), { error: "invalid_result" });
  }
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
    const responses = [
      ok(user),
      ok(true),
      res,
      ...(path === "max_output_tokens" ? [res.clone()] : []),
    ];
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
    assert.deepEqual(await response.json(), {
      error: code,
      ...(path === "max_output_tokens" ? { split_exhausted: true } : {}),
    });
    assert.deepEqual(diagnostics, [{
      request_id: id,
      status,
      stage: "upstream",
      category,
      path,
    }]);
    assert.ok(!JSON.stringify(diagnostics).includes(marker));
  }
  const authLog: unknown[] = [];
  const quotaLog: unknown[] = [];
  const authFailure = summaryHandler(
    config,
    () => {
      throw new TypeError(marker);
    },
    25000,
    undefined,
    undefined,
    false,
    (event) => authLog.push(event),
  );
  const quotaFailure = summaryHandler(
    config,
    (url) =>
      String(url).endsWith("/user")
        ? ok(user)
        : new Response(marker, { status: 403 }),
    25000,
    undefined,
    undefined,
    false,
    (event) => quotaLog.push(event),
  );
  for (
    const [handler, log, stage, reason] of [
      [authFailure, authLog, "auth", "transport"],
      [quotaFailure, quotaLog, "quota", "denied"],
    ] as const
  ) {
    const response = await handler(request());
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "unavailable" });
    const id = response.headers.get("x-order-summary-request-id")!;
    assert.match(id, /^[a-f0-9-]{36}$/);
    assert.deepEqual(log, [{
      event: "order_summary_unavailable",
      route: "legacy",
      stage,
      reason,
      status: 503,
      request_id: id,
      elapsed_ms: (log[0] as { elapsed_ms: number }).elapsed_ms,
    }]);
    assert.ok((log[0] as { elapsed_ms: number }).elapsed_ms >= 0);
    assert.ok(!JSON.stringify(log).includes(marker));
  }
});

function denseResult(ids: string[], perImage: number) {
  return {
    version,
    sources: ids.map((id) => ({ id, notes: [] })),
    rows: ids.flatMap((id) =>
      Array.from(
        { length: perImage },
        () => ({ ...structuredClone(result.rows[0]), source_id: id }),
      )
    ),
  };
}

Deno.test("직접 분석에서 PNG 9개와 XLSX 1개는 허용하고 11번째 파일은 모델 호출 전에 거절한다", async () => {
  const files = [
    ...Array.from({ length: 9 }, (_, i) => file(png, "image/png", `p${i + 1}`)),
    file(book, mime, "sheet"),
  ];
  const s = scenario([
    ok(user),
    ok(true),
    ok(message(denseResult(files.map((f) => f.id), 1))),
  ]);
  assert.equal((await s.handler(request({ version, files }))).status, 200);
  assert.equal(s.count(), 3);
  const rejected = scenario([ok(user), ok(true)]);
  const over = await rejected.handler(
    request({ version, files: [...files, file(png, "image/png", "extra")] }),
  );
  assert.equal(over.status, 400);
  assert.equal(rejected.count(), 2);
});

function modelIds(init: RequestInit): string[] {
  return JSON.parse(String(init.body)).input[0].content
    .filter((part: { type: string; text?: string }) =>
      part.type === "input_text" && part.text?.startsWith("source_id = ")
    ).map((part: { text: string }) => part.text.slice("source_id = ".length));
}

for (const perImage of [20, 30]) {
  Deno.test(`사진 17장 × ${perImage}행: 한 묶음의 규격 위반을 1회 분할 복구하며 품목을 삭제하지 않는다`, async () => {
    const ids = Array.from({ length: 17 }, (_, i) => "dense-" + (i + 1));
    const groups = [
      ids.slice(0, 4),
      ids.slice(4, 8),
      ids.slice(8, 11),
      ids.slice(11, 14),
      ids.slice(14),
    ];
    const modelCalls: string[][] = [];
    let quotaCalls = 0;
    const handler = summaryHandler(config, (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) return ok(user);
      if (String(url).endsWith("order_summary_take_slot_v1")) {
        quotaCalls++;
        return ok(true);
      }
      const current = modelIds(init);
      modelCalls.push(current);
      const draft = denseResult(current, perImage);
      if (current.join() === groups[1].join()) {
        // Mirrors the reported invalid_result without relying on real photos.
        draft.rows[draft.rows.length - 1].source_id = "foreign-source";
      }
      return ok(message(draft));
    });

    const rows: typeof result.rows = [];
    const sources: typeof result.sources = [];
    for (const group of groups) {
      const reply = await handler(request({
        version,
        files: group.map((id) => file(png, "image/png", id)),
      }));
      assert.equal(reply.status, 200);
      const body = await reply.json();
      rows.push(...body.rows);
      sources.push(...body.sources);
    }
    assert.equal(quotaCalls, 5);
    assert.deepEqual(modelCalls, [
      groups[0],
      groups[1],
      groups[1].slice(0, 2),
      groups[1].slice(2),
      ...groups.slice(2),
    ]);
    assert.equal(rows.length, 17 * perImage);
    assert.deepEqual(sources.map((source: { id: string }) => source.id), ids);
    assert.deepEqual(
      rows.map((row: { source_id: string }) => row.source_id),
      ids.flatMap((id) => Array(perImage).fill(id)),
    );
    // Identical rows within a source are kept for manual review.
    assert.deepEqual(rows[0], rows[1]);
  });
}

Deno.test("분할 후 두 번째 묶음도 틀리면 일부 성공 결과를 노출하지 않는다", async () => {
  const ids = ["one", "two", "three", "four"];
  const calls: string[][] = [];
  const logs: Record<string, unknown>[] = [];
  const handler = summaryHandler(
    config,
    (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) return ok(user);
      if (String(url).endsWith("order_summary_take_slot_v1")) return ok(true);
      const current = modelIds(init);
      calls.push(current);
      const draft = denseResult(current, 3);
      if (current.length === 4 || current[0] === "three") {
        draft.rows[0].source_id = "unexpected";
      }
      return ok(message(draft));
    },
    120_000,
    (event) => logs.push(event),
  );
  const reply = await handler(request({
    version,
    files: ids.map((id) => file(png, "image/png", id)),
  }));
  assert.equal(reply.status, 502);
  assert.deepEqual(await reply.json(), {
    error: "invalid_result",
    split_exhausted: true,
  });
  assert.deepEqual(calls, [ids, ["one", "two"], ["three", "four"]]);
  assert.equal(logs.length, 1);
  assert.equal(logs[0].category, "unknown_source");
  assert(!JSON.stringify(logs).includes("unexpected"));
});

Deno.test("여러 사진에서도 거절·429·공급자 포맷 오류는 자동 재호출하지 않는다", async () => {
  for (
    const [upstream, expected] of [
      [new Response("rate limited", { status: 429 }), 429],
      [new Response("non-json"), 502],
      [
        ok({
          status: "completed",
          output: [{
            type: "message",
            role: "assistant",
            status: "completed",
            content: [{ type: "refusal" }],
          }],
        }),
        422,
      ],
    ] as const
  ) {
    const s = scenario([ok(user), ok(true), upstream]);
    const reply = await s.handler(request({
      version,
      files: [file(png, "image/png", "a"), file(png, "image/png", "b")],
    }));
    assert.equal(reply.status, expected);
    assert.equal(s.count(), 3);
  }
});

Deno.test("사진 경로에서 상가 약칭을 표준화하고 모호한 상가는 보류한다", async () => {
  const src = structuredClone(result);
  const cases = [
    { market: "뉴", address: "1층 024", expected: "누죤", at: "1층 024호" },
    {
      market: "누존",
      address: "지1 209",
      expected: "누죤",
      at: "지하1층 209호",
    },
    {
      market: "스튜디오",
      address: "2-7",
      expected: "스튜디오W",
      at: "2층 7호",
    },
    { market: "디", address: "2층 31", expected: null, at: "2층 31" },
    {
      market: "디 오 뜨",
      address: "B1 J02",
      expected: "디오트",
      at: "지하1층 J02호",
    },
    {
      market: "APM 럭스",
      address: "4-10",
      expected: "APM LUXE",
      at: "4층 10호",
    },
    { market: "aPm", address: "6층 41", expected: "APM", at: "6층 41호" },
    {
      market: "APM PLACE",
      address: "신관 B1 가09",
      expected: "APM PLACE",
      at: "신관 지하1층 가09호",
    },
    {
      market: "청",
      address: "지하 라6",
      expected: "청평화",
      at: "지하 라6호",
    },
    {
      market: "청",
      address: "서울 중구 예시로",
      expected: null,
      at: "서울 중구 예시로",
    },
  ];
  src.rows = cases.map(({ market, address }, i) => ({
    ...structuredClone(result.rows[0]),
    location: "합성 말풍선 행 " + String(i + 1),
    market,
    address,
  }));
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(request());
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(
    body.rows.map((r: Record<string, unknown>) => r.market),
    cases.map((c) => c.expected),
  );
  assert.deepEqual(
    body.rows.map((r: Record<string, unknown>) => r.address),
    cases.map((c) => c.at),
  );
  assert(
    body.rows[3].review.some((r: Record<string, unknown>) =>
      r.field === "market"
    ),
  );
  assert.deepEqual(
    body.rows.map((r: Record<string, unknown>) => r.quantity),
    cases.map(() => 2),
  );
});

Deno.test("정상 사진 2건의 같은 주소도 요청별로 보존하고 엑셀은 별칭을 바꾸지 않는다", async () => {
  const src = structuredClone(result);
  src.sources = [{ id: "b1-1", notes: [] }, { id: "b1-2", notes: [] }];
  const sample = {
    ...src.rows[0],
    market: "디오뜨",
    address: "B1 J02",
    product: null,
    quantity: null,
    kind: null,
  };
  src.rows = [
    {
      ...sample,
      source_id: "b1-1",
      review: [{ field: "product", reason: "명시 안 됨" }, {
        field: "quantity",
        reason: "명시 안 됨",
      }, { field: "kind", reason: "대납 및 픽업" }],
    },
    {
      ...sample,
      source_id: "b1-2",
      kind: "cancel",
      review: [{ field: "product", reason: "명시 안 됨" }, {
        field: "quantity",
        reason: "명시 안 됨",
      }],
    },
  ];
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(
    request({ version, files: [file(), file(book, mime, "b1-2")] }),
  );
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(
    body.rows.map((
      r: Record<string, unknown>,
    ) => [r.source_id, r.market, r.address, r.kind, r.quantity]),
    [
      ["b1-1", "디오트", "지하1층 J02호", null, null],
      ["b1-2", "디오뜨", "B1 J02", "cancel", null],
    ],
  );
  assert(
    body.rows[0].review.some((r: Record<string, unknown>) =>
      r.reason === "대납 및 픽업"
    ),
  );
});

Deno.test("비정형 채팅: 여러 주소, 이어지는 날짜, 미확정 층과 복합 업무 보존", async () => {
  const src = structuredClone(result);
  const sample = {
    ...result.rows[0],
    product: null,
    quantity: null,
    unit_price: null,
    amount: null,
    color: null,
    size: null,
  };
  const cases = [
    {
      market: null,
      address: "제1—042호",
      kind: null,
      why: "대납",
      floor: "1층 042호",
      marketOut: "제일평화",
      date: "10월 08일 18:11",
    },
    {
      market: null,
      address: "제B—079호",
      kind: null,
      why: "픽업",
      floor: "지하 079호",
      marketOut: "제일평화",
      date: "10월 09일 18:22",
    },
    {
      market: "제일평화",
      address: "312호",
      kind: null,
      why: "픽업",
      floor: "312호",
      marketOut: "제일평화",
      date: "10월 09일 18:22",
    },
    {
      market: "청",
      address: "청5가—23호",
      kind: null,
      why: "대납 및 픽업",
      floor: "5층 가-23호",
      marketOut: "청평화",
      date: "10월 10일 18:33",
    },
    {
      market: "남평",
      address: "남평3—018호",
      kind: null,
      why: "대납 및 픽업",
      floor: "3층 018호",
      marketOut: "남평화",
      date: "10월 10일 18:33",
    },
    {
      market: "청평화",
      address: "5층 가-23호",
      kind: "change",
      why: "입고 일정 변경",
      floor: "5층 가-23호",
      marketOut: "청평화",
      date: "10월 10일 18:52",
    },
    {
      market: "제일평화",
      address: "제1—042호",
      kind: "change",
      why: "추가 요청",
      floor: "1층 042호",
      marketOut: "제일평화",
      date: "10월 11일 18:33",
    },
    {
      market: "남평",
      address: "청5가—23호",
      kind: null,
      why: "재주문 확인 필요",
      floor: "청5가—23호",
      marketOut: null,
      date: "10월 11일 18:55",
    },
    {
      market: "청평화",
      address: "5223호",
      kind: null,
      why: "픽업 및 반품",
      floor: "5223호",
      marketOut: "청평화",
      date: "10월 11일 19:03",
    },
  ];
  src.rows = cases.map(({ market, address, kind, why, date }, i) => ({
    ...sample,
    market,
    address,
    kind,
    location: date + " 가상 행 " + (i + 1),
    review: [{ field: "kind", reason: why }, {
      field: "product",
      reason: "표기 없음",
    }, { field: "quantity", reason: "표기 없음" }],
  }));
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(request());
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(
    body.rows.map((
      r: Record<string, unknown>,
    ) => [r.market, r.address, r.quantity, r.kind]),
    cases.map((c) => [c.marketOut, c.floor, null, c.kind]),
  );
  assert.deepEqual(
    body.rows.map((r: Record<string, unknown>) =>
      (r.location as string).split(" 가상")[0]
    ),
    cases.map((c) => c.date),
  );
  assert(
    body.rows[7].review.some((r: Record<string, unknown>) =>
      r.field === "market"
    ),
  );
});

Deno.test("분할 재처리 양쪽은 같은 제한 시간 안에 시작하고 결과는 입력 순서대로 합친다", async () => {
  const ids = ["one", "two", "three", "four"];
  const calls: string[][] = [];
  let releaseLeft!: () => void;
  const rightStarted = new Promise<void>((resolve) => {
    releaseLeft = resolve;
  });
  const handler = summaryHandler(
    config,
    async (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) return ok(user);
      if (String(url).endsWith("order_summary_take_slot_v1")) return ok(true);
      const current = modelIds(init);
      calls.push(current);
      const draft = denseResult(current, 25);
      if (current.length === 4) {
        draft.rows[0].source_id = "unexpected";
      } else if (current[0] === "one") {
        // A serial split never starts the right group, so this would abort.
        const signal = init.signal!;
        await new Promise<void>((resolve, reject) => {
          const abort = () => reject(signal.reason);
          signal.addEventListener("abort", abort, { once: true });
          void rightStarted.then(() => {
            signal.removeEventListener("abort", abort);
            resolve();
          });
        });
      } else {
        releaseLeft();
      }
      return ok(message(draft));
    },
    25_000,
    () => {},
  );
  const reply = await handler(request({
    version,
    files: ids.map((id) => file(png, "image/png", id)),
  }));
  assert.equal(reply.status, 200);
  const body = await reply.json();
  assert.deepEqual(calls, [ids, ids.slice(0, 2), ids.slice(2)]);
  assert.deepEqual(
    body.rows.map((row: { source_id: string }) => row.source_id),
    ids.flatMap((id) => Array(25).fill(id)),
  );
});

Deno.test("합성 요청: 수신자 머리말 제거, 복합 주소 분리, 축약 주소 복원, 동일 주소의 별도 요청 보존", async () => {
  const src = structuredClone(result);
  const sample = {
    ...result.rows[0],
    market: "가상갤러리",
    vendor: null,
    kind: null,
    product: null,
    quantity: null,
    unit_price: null,
    amount: null,
    color: null,
    size: null,
    review: [{ field: "kind", reason: "대납" }, {
      field: "source",
      reason: "소매처: 가상갤러리",
    }, {
      field: "product",
      reason: "표기 없음",
    }, { field: "quantity", reason: "표기 없음" }],
  };
  src.rows = [
    {
      ...sample,
      address: "APM 럭스 4-10 예시점 대납 + 제평 2-7 가상점 픽업",
      location: "10월 1일 09:20 말풍선",
    },
    { ...sample, address: "청 지하라6", location: "10월 1일 09:21 말풍선" },
    {
      ...sample,
      address: "벨포스트1층109호",
      location: "10월 2일 09:20 말풍선",
    },
    {
      ...sample,
      address: "벨포스트 1층 109호",
      location: "10월 3일 09:20 말풍선",
    },
    { ...sample, address: null, location: "10월 3일 09:40 말풍선" },
  ];
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(request());
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(
    body.rows.map((
      r: Record<string, unknown>,
    ) => [r.market, r.address, r.vendor, r.amount]),
    [
      ["APM LUXE", "4층 10호", "예시점", null],
      ["제일평화", "2층 7호", "가상점", null],
      ["청평화", "지하 라6호", null, null],
      ["벨포스트", "1층 109호", null, null],
      ["벨포스트", "1층 109호", null, null],
      [null, null, null, null],
    ],
  );
  assert.equal(
    body.rows[0].review.find((r: Record<string, unknown>) => r.field === "kind")
      .reason,
    "대납",
  );
  assert.equal(
    body.rows[1].review.find((r: Record<string, unknown>) => r.field === "kind")
      .reason,
    "픽업",
  );
  assert.notEqual(body.rows[3].location, body.rows[4].location);
  assert(
    body.rows.every((row: { review: { field: string; reason: string }[] }) =>
      row.review.some(({ field, reason }) =>
        field === "source" && reason === "소매처: 가상갤러리"
      )
    ),
  );
});

Deno.test("장문 목록의 25개 주소와 독립적인 소매처 역할을 보존한다", async () => {
  const src = structuredClone(result);
  const blank = {
    ...src.rows[0],
    kind: null,
    color: null,
    size: null,
    product: null,
    quantity: null,
    unit_price: null,
    amount: null,
    vendor: null,
    review: [
      { field: "source", reason: "소매처: 디오트" },
      { field: "product", reason: "표기 없음" },
      { field: "quantity", reason: "표기 없음" },
    ],
  };
  const markets = ["APM", "디오트", "벨포스트", "제평", "청"];
  const symbols = ["F", "A", "J", "B"];
  const entries = Array.from({ length: 25 }, (_, i) => {
    const n = (i * 7 + 11) % 27;
    return markets[n % markets.length] + " " + (n % 5 + 1) + "-" +
      symbols[n % 4] + "-" + String(n + 1).padStart(2, "0");
  });
  src.rows = [
    { ...blank, market: "디오트", address: entries.join(" / ") },
    {
      ...blank,
      market: "APM",
      address: "4층 f-20 / 3층 e-8",
      review: [
        ...blank.review.filter((entry: { field: string }) =>
          entry.field !== "source"
        ),
        { field: "source", reason: "소매처: 모노라인" },
      ],
    },
    { ...blank, market: "디오트", address: "2층 F-07" },
  ];
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(request());
  assert.equal(response.status, 200);
  const { rows } = await response.json();
  assert.equal(rows.length, 28);
  assert.equal(
    rows.slice(0, 25).filter((r: { market: string }) => r.market === "디오트")
      .length,
    entries.filter((value) => value.startsWith("디오트")).length,
  );
  assert.deepEqual(
    rows.slice(25).map((
      r: { market: string; address: string },
    ) => [r.market, r.address]),
    [["APM", "4층 F-20호"], ["APM", "3층 E-8호"], [null, "2층 F-07"]],
  );
  assert(
    rows.slice(0, 27).every((
      r: {
        amount: unknown;
        quantity: unknown;
        vendor: unknown;
        review: { reason: string }[];
      },
    ) =>
      r.amount === null && r.quantity === null && r.vendor === null &&
      r.review.some((entry) => entry.reason === "주소별 업무 확인 필요")
    ),
  );
});

Deno.test("상가 배열과 호실 배열은 결합하지 않고 원본을 한 번 재판독한다", async () => {
  const src = structuredClone(result);
  src.rows = [{
    ...src.rows[0],
    market: "APM / 디오트",
    address: "b1 f1 / 3-39 / 4-i-01 / 4-A-05",
  }];
  const repaired = structuredClone(result);
  repaired.rows = [
    {
      ...result.rows[0],
      market: "디오트",
      address: "3층 39호",
      location: "합성 1번 주소",
    },
    {
      ...result.rows[0],
      market: null,
      address: "4층 A-05호",
      location: "합성 2번 주소",
    },
    {
      ...result.rows[0],
      market: "APM",
      address: "지하1층 F1호",
      location: "합성 3번 주소",
    },
    {
      ...result.rows[0],
      market: null,
      address: "4층 I-01호",
      location: "합성 4번 주소",
    },
  ];
  let attempts = 0;
  const handler = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) return Promise.resolve(ok(user));
    if (String(url).includes("/rest/v1/rpc/")) return Promise.resolve(ok(true));
    const payload = JSON.parse(String(init?.body));
    if (attempts++ === 0) {
      assert(!payload.instructions.includes("## 주소 재판독"));
      return Promise.resolve(ok(message(src)));
    }
    assert(payload.instructions.includes("## 주소 재판독"));
    assert(!JSON.stringify(payload).includes("APM / 디오트"));
    return Promise.resolve(ok(message(repaired)));
  });
  const response = await handler(request());
  assert.equal(response.status, 200);
  assert.equal(attempts, 2);
  const body = await response.json();
  assert.deepEqual(body.rows.map((r: { market: string }) => r.market), [
    "디오트",
    null,
    "APM",
    null,
  ]);
  const fewer = scenario([
    ok(user),
    ok(true),
    ok(message(src)),
    ok(message({ ...repaired, rows: repaired.rows.slice(0, 2) })),
  ]);
  const truncated = await fewer.handler(request());
  assert.equal(truncated.status, 502);
  assert(!("rows" in await truncated.json()));
  const wrongBooth = structuredClone(repaired);
  wrongBooth.rows[0].address = "3층 45호";
  const withWrongBooth = scenario([
    ok(user),
    ok(true),
    ok(message(src)),
    ok(message(wrongBooth)),
  ]);
  const wrong = await withWrongBooth.handler(request());
  assert.equal(wrong.status, 502);
  assert(!("rows" in await wrong.json()));
  const again = scenario([
    ok(user),
    ok(true),
    ok(message(src)),
    ok(message(src)),
  ]);
  const failed = await again.handler(request());
  assert.equal(failed.status, 502);
  const error = await failed.json();
  assert.equal(error.split_exhausted, true);
  assert(!("rows" in error));
});

Deno.test("상품이 없는 대납·픽업·반품·교환·취소·추가도 주소별로 분리한다", async () => {
  const src = structuredClone(result);
  const actions = ["대납", "픽업", "반품", "교환", "취소", "추가 요청"];
  src.rows = [{
    ...result.rows[0],
    market: null,
    vendor: null,
    kind: null,
    color: null,
    size: null,
    product: null,
    quantity: null,
    unit_price: null,
    amount: null,
    address: actions.map((action, i) =>
      "제평 4-" + (i + 1) + " 합성점 " + action
    ).join(" / "),
    review: [
      { field: "product", reason: "표기 없음" },
      { field: "quantity", reason: "표기 없음" },
    ],
  }];
  const { handler } = scenario([ok(user), ok(true), ok(message(src))]);
  const response = await handler(request());
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.deepEqual(body.rows.map((r: { kind: unknown }) => r.kind), [
    null,
    null,
    "return",
    "change",
    "cancel",
    "change",
  ]);
  assert.deepEqual(
    body.rows.map((r: { review: { field: string; reason: string }[] }) =>
      r.review.find((r) => r.field === "kind")?.reason
    ),
    actions,
  );
});

Deno.test("로컬 OCR 후보는 원본별로 고립되고, 근거 있는 누락은 제한된 재판독에서 검토 행만 추가한다", async () => {
  const photo = (id: string, booths: string[]) => ({
    ...file(),
    id,
    ocr: booths.map((address, i) => ({
      address,
      line: i + 1,
      x: 430,
      y: 170 + i * 29,
    })),
  });
  const second = "right";
  const first = "left";
  const original = [first, second];
  const upstreamResult = (ids: string[], map: Record<string, string[]>) => ({
    version,
    sources: ids.map((id) => ({ id, notes: [] })),
    rows: ids.flatMap((id) =>
      map[id].map((address, index) => ({
        ...result.rows[0],
        source_id: id,
        address,
        location: "합성 행 " + index,
      }))
    ),
  });
  let calls = 0;
  const h = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) return Promise.resolve(ok(user));
    if (String(url).includes("/rest/v1/rpc/")) return Promise.resolve(ok(true));
    const body = JSON.parse(String(init?.body));
    const inputs = body.input[0].content;
    if (++calls === 1) {
      assert.match(inputs[0].text, /source_id = left[\s\S]*03호/u);
      assert.doesNotMatch(inputs[0].text, /04호/u);
      assert.match(inputs[2].text, /source_id = right/u);
      return Promise.resolve(ok(message(upstreamResult(original, {
        [first]: ["1층 01호", "1층 02호"],
        [second]: ["1층 03호", "1층 04호"],
      }))));
    }
    assert.equal(inputs.length, 2, "다른 이미지의 재전송은 없어야 한다");
    assert.match(inputs[0].text, /source_id = left/u);
    assert.match(body.instructions, /주소 후보 추가 대조/u);
    return Promise.resolve(ok(message(upstreamResult([first], {
      [first]: ["1층 01호", "1층 02호", "1층 03호"],
    }))));
  });
  const response = await h(request({
    version,
    files: [
      photo(first, ["1-01", "1-02", "1-03"]),
      photo(second, ["1-04", "1-99"]),
    ],
  }));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(calls, 2);
  assert.deepEqual(body.rows.map((r: { source_id: string }) => r.source_id), [
    first,
    first,
    first,
    second,
    second,
  ]);
  const recovered = body.rows[2];
  assert.equal(recovered.kind, null);
  assert.equal(recovered.quantity, null);
  assert.equal(recovered.amount, null);
  assert(
    recovered.review.some(({ reason }: { reason: string }) =>
      reason === "주소별 업무 확인 필요"
    ),
  );
});

Deno.test("추측 OCR·엑셀 메타·손실 재판독은 원본 결과를 바꾸지 않는다", async () => {
  const photo = {
    ...file(),
    ocr: [
      { address: "1-01", line: 1, x: 440, y: 170 },
      { address: "1-02", line: 2, x: 440, y: 220 },
      { address: "1-03", line: 3, x: 440, y: 270 },
      { address: "합성 민감문구", line: 4, x: 440, y: 320 },
    ],
  };
  const tab = {
    ...file(book, mime, "sheet"),
    ocr: [
      { address: "2-55", line: 1, x: 440, y: 170 },
    ],
  };
  const original = structuredClone(result);
  original.sources.push({ id: "sheet", notes: ["합성 빈 시트"] });
  original.rows = ["1층 01호", "1층 02호"].map((address) => ({
    ...result.rows[0],
    address,
  }));
  const fewer = structuredClone(result);
  fewer.rows = [{ ...result.rows[0], address: "1층 03호" }];
  let calls = 0;
  const h = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) return Promise.resolve(ok(user));
    if (String(url).includes("/rest/v1/rpc/")) return Promise.resolve(ok(true));
    const payload = String(init?.body);
    assert.doesNotMatch(payload, /합성 민감문구|2층 55호/u);
    return Promise.resolve(ok(message(++calls === 1 ? original : fewer)));
  });
  const response = await h(request({ version, files: [photo, tab] }));
  assert.equal(response.status, 200);
  const body = await response.json();
  assert.equal(calls, 2);
  assert.deepEqual(body.rows.map((row: { address: string }) => row.address), [
    "1층 01호",
    "1층 02호",
  ]);
  assert.ok(
    body.sources[0].notes.includes("사진의 일부 주소는 원본 대조가 필요함"),
  );
});

Deno.test("OCR 호환 확인은 사진·인증·모델 호출 없이 OPTIONS로 광고한다", async () => {
  let downstream = 0;
  const h = summaryHandler(config, () => {
    downstream++;
    throw new Error("OPTIONS must not call services");
  });
  const response = await h(
    new Request("https://test.invalid", { method: "OPTIONS" }),
  );
  assert.equal(response.status, 204);
  assert.equal(response.headers.get("x-order-summary-ocr"), "1");
  assert.equal(await response.text(), "");
  assert.equal(downstream, 0);
});

const contextTarget = (
  id: string,
  line: string,
  details: Record<string, unknown> = {},
) => ({
  id,
  line,
  market_line: null,
  market_alias: null,
  booth: null,
  wholesaler: null,
  intent: "visit",
  intent_line: line,
  effect: "instruction",
  prior_source: null,
  prior_message: null,
  prior_event: null,
  product: null,
  color: null,
  size: null,
  qty: null,
  price: null,
  amount: null,
  ...details,
});
const contextMessage = (
  source_id: string,
  id: string,
  details: Record<string, unknown> = {},
) => ({
  source_id,
  id,
  time: null,
  retailer: null,
  retailer_line: null,
  actor_role: "retailer",
  kind: "work",
  lines: [],
  targets: [],
  ...details,
});

Deno.test("맥락 우선: 한 소매처 8주소, 동일 문자열의 세 역할, 모호한 시장·도매처 억제", async () => {
  const aliases = [
    "청",
    "남평",
    "디오트",
    "벨포스트",
    "제평",
    "APM",
    "근거없는시장",
    "디오트",
  ];
  const lines = aliases.map((market, i) => ({
    id: "l" + (i + 1),
    text: market + " 2-" + (i + 1) + " " + (i === 7 ? "디오트" : "가상상호") +
      " 픽업",
  }));
  const m = contextMessage("b1-1", "m1", {
    retailer: "디오트",
    retailer_line: "head",
    lines: [{ id: "head", text: "디오트" }, ...lines],
    targets: lines.map(({ id }, i) =>
      contextTarget("e" + (i + 1), id, {
        market_line: id,
        market_alias: aliases[i],
        booth: "2-" + (i + 1),
        wholesaler: i === 7 ? "디오트" : i === 6 ? "디오트" : "가상상호",
        intent: "pickup",
        qty: i + 1,
        amount: 0,
      })
    ),
  });
  const payload = { ...structuredClone(result), messages: [m] };
  const h = scenario([ok(user), ok(true), ok(message(payload))]);
  const response = await h.handler(request());
  assert.equal(response.status, 200);
  assert.equal(h.count(), 3, "모델 한 번 호출");
  const output = await response.json();
  assert.equal("messages" in output, false);
  assert.equal(output.rows.length, 8);
  assert.deepEqual(output.rows.map((r: { market: string }) => r.market), [
    "청평화",
    "남평화",
    "디오트",
    "벨포스트",
    "제일평화",
    "APM",
    null,
    "디오트",
  ]);
  assert(
    output.rows.every((
      row: {
        quantity: number | null;
        amount: number | null;
        review: { reason: string }[];
      },
    ) =>
      row.quantity === null && row.amount === null &&
      row.review.some(({ reason }) => reason === "소매처: 디오트")
    ),
  );
  assert.equal(output.rows[6].vendor, null);
  assert.equal(output.rows[7].vendor, "디오트");
  assert(!JSON.stringify(output).includes("가상상호 픽업"));
});

Deno.test("수정 대상 근거: 날짜·사진별 독립 이벤트, 모호한 대상 검토, 관리자 공지 제외", async () => {
  const group = (
    source: string,
    mid: string,
    time: string,
    intent: string,
    prior?: [string, string, string],
  ) =>
    contextMessage(source, mid, {
      time,
      retailer: "가상업무실",
      retailer_line: "h",
      lines: [{ id: "h", text: "가상업무실" }, {
        id: "l",
        text: "제평 3-51 합성점 요청",
      }],
      targets: [contextTarget("a", "l", {
        market_line: "l",
        market_alias: "제평",
        booth: "3-51",
        wholesaler: "합성점",
        intent,
        ...(prior
          ? {
            prior_source: prior[0],
            prior_message: prior[1],
            prior_event: prior[2],
          }
          : {}),
      })],
    });
  const raw = {
    version,
    sources: [{ id: "left", notes: [] }, { id: "right", notes: [] }],
    rows: [],
    messages: [
      group("left", "m1", "2027-01-02 09:00", "order"),
      group("left", "m2", "2027-01-02 09:05", "reschedule", [
        "left",
        "m1",
        "a",
      ]),
      group("right", "m1", "2027-01-03 09:00", "pickup"),
      group("right", "m2", "2027-01-03 09:05", "cancel", [
        "right",
        "unknown",
        "a",
      ]),
      contextMessage("right", "m3", {
        actor_role: "system",
        kind: "admin",
        lines: [{ id: "l", text: "합성 운영 공지" }],
        targets: [contextTarget("bad", "l", { intent: "order" })],
      }),
      contextMessage("right", "m4", {
        lines: [{ id: "l", text: "합성 상태 공유" }],
        targets: [
          contextTarget("reported", "l", {
            intent: "order",
            effect: "reported",
          }),
        ],
      }),
      group("right", "m5", "2027-01-03 09:20", "modify", ["left", "m1", "a"]),
    ],
  };
  const h = scenario([ok(user), ok(true), ok(message(raw))]);
  const response = await h.handler(
    request({
      version,
      files: [file(png, "image/png", "left"), file(png, "image/png", "right")],
    }),
  );
  assert.equal(response.status, 200);
  const out = await response.json();
  assert.deepEqual(
    out.rows.map((
      row: { source_id: string; kind: string },
    ) => [row.source_id, row.kind]),
    [["left", "order"], ["left", "change"], ["right", null], [
      "right",
      "cancel",
    ], ["right", "change"]],
  );
  assert(
    out.rows[1].review.some(({ reason }: { reason: string }) =>
      reason === "이전 요청 근거: left/m1/a"
    ),
  );
  assert(
    out.rows[3].review.some(({ reason }: { reason: string }) =>
      reason === "변경 대상 원본 확인 필요"
    ),
  );
  assert(
    out.rows[0].review.some(({ reason }: { reason: string }) =>
      reason === "후속 요청 확인 필요"
    ),
  );
  assert(
    out.rows[0].review.some(({ reason }: { reason: string }) =>
      reason === "주소별 업무 확인 필요"
    ),
    "구버전 앱 발주도 차단한다",
  );
  assert(
    out.rows[4].review.some(({ reason }: { reason: string }) =>
      reason === "이전 요청 근거: left/m1/a"
    ),
  );
  assert(out.rows[0].location.startsWith("2027-01-02"));
  assert(out.rows[2].location.startsWith("2027-01-03"));
});

for (const count of [12, 17]) {
  Deno.test(`맥락 우선 사진 ${count}장: 세션 묶음과 이미지별 8주소·소매처 유지`, async () => {
    const ids = Array.from({ length: count }, (_, i) => "photo" + i);
    const messages = ids.map((id, i) =>
      contextMessage(id, "m", {
        retailer: "합성브랜드" + i,
        retailer_line: "r",
        lines: [
          { id: "r", text: "합성브랜드" + i },
          ...Array.from(
            { length: 8 },
            (_, j) => ({
              id: "l" + j,
              text: "청 4-" + (j + 1) + " 합성점 대납",
            }),
          ),
        ],
        targets: Array.from({ length: 8 }, (_, j) =>
          contextTarget("a" + j, "l" + j, {
            market_line: "l" + j,
            market_alias: "청",
            booth: "4-" + (j + 1),
            intent: "advance_payment",
          })),
      })
    );
    let calls = 0;
    const h = summaryHandler(config, (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) {
        return Promise.resolve(ok(user));
      }
      if (String(url).includes("/rest/v1/rpc/")) {
        return Promise.resolve(ok(true));
      }
      const payload = JSON.parse(String(init?.body));
      const group = payload.input[0].content.filter((
        { type }: { type: string },
      ) => type === "input_text").map(({ text }: { text: string }) =>
        text.split(" = ")[1]
      );
      calls++;
      return Promise.resolve(
        ok(
          message({
            version,
            sources: group.map((id: string) => ({ id, notes: [] })),
            rows: [],
            messages: messages.filter((m) => group.includes(m.source_id)),
          }),
        ),
      );
    });
    const groups = count === 12 ? [3, 3, 3, 3] : [4, 4, 3, 3, 3];
    let offset = 0;
    const out: {
      source_id: string;
      market: string;
      review: { reason: string }[];
    }[] = [];
    for (const size of groups) {
      const files = ids.slice(offset, offset + size).map((id) =>
        file(png, "image/png", id)
      );
      offset += size;
      const response = await h(request({ version, files }));
      assert.equal(response.status, 200);
      out.push(...(await response.json()).rows);
    }
    assert.equal(calls, groups.length);
    assert.equal(out.length, count * 8);
    for (const [i, id] of ids.entries()) {
      const own = out.filter((r) => r.source_id === id);
      assert.equal(own.length, 8);
      assert(
        own.every((r) =>
          r.market === "청평화" &&
          r.review.some(({ reason }: { reason: string }) =>
            reason === "소매처: 합성브랜드" + i
          )
        ),
      );
    }
  });
}

Deno.test("사진이 채팅인데 말풍선이 누락되면 표 rows로 우회하지 않는다", async () => {
  const chat = structuredClone(result);
  chat.sources[0].layout = "chat";
  chat.messages = [];
  const h = scenario([
    ok(user),
    ok(true),
    ok(message(chat)),
    ok(message(chat)),
  ]);
  const response = await h.handler(request());
  assert.equal(response.status, 502);
  assert(!("rows" in await response.json()));
  const uncertain = structuredClone(chat);
  uncertain.sources[0].layout = "unknown";
  const fallback = await scenario([
    ok(user),
    ok(true),
    ok(message(uncertain)),
    ok(message(uncertain)),
  ])
    .handler(request());
  assert.equal(fallback.status, 502);
  assert(!("rows" in await fallback.json()));
});

Deno.test("모델 완료 전 한도가 끝나면 직접 재업로드 방지 플래그와 비식별 시간만 반환한다", async () => {
  let providerCalls = 0;
  const handler = summaryHandler(config, (url, init) => {
    if (String(url).endsWith("/auth/v1/user")) return ok(user);
    if (String(url).endsWith("order_summary_take_slot_v1")) return ok(true);
    providerCalls++;
    return new Promise((_resolve, reject) => {
      const signal = init!.signal!;
      signal.addEventListener("abort", () => reject(signal.reason), {
        once: true,
      });
    });
  }, 40);
  const response = await handler(request());
  assert.equal(response.status, 504);
  assert.deepEqual(await response.json(), {
    error: "timeout",
    deadline_spent: true,
  });
  assert.equal(providerCalls, 1);
  const timing = response.headers.get("server-timing") ?? "";
  assert.match(timing, /model_ttfb;dur=\d+/);
  assert.match(timing, /model_calls;desc="1"/);
  assert(!timing.includes("b1-1") && !timing.includes("test-session"));
});

Deno.test("응답 검증에 실패해도 한도 여유가 없으면 모델 분할을 시작하지 않는다", async () => {
  const ids = ["one", "two"];
  const bad = denseResult(ids, 25);
  bad.rows[0].source_id = "wrong";
  let providerCalls = 0;
  const handler = summaryHandler(
    config,
    (url) => {
      if (String(url).endsWith("/auth/v1/user")) return ok(user);
      if (String(url).endsWith("order_summary_take_slot_v1")) return ok(true);
      providerCalls++;
      return ok(message(bad));
    },
    1000,
    () => {},
  );
  const response = await handler(
    request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
  );
  assert.equal(response.status, 502);
  assert.equal(providerCalls, 1);
  assert.equal((await response.json()).split_exhausted, true);
});

Deno.test("런타임 번들 계약과 Flutter가 쓰는 원본 계약이 일치한다", async () => {
  const { extraction, resultSchema } = await import("./contract_assets.ts");
  assert.equal(
    extraction,
    await Deno.readTextFile(
      new URL("./contract/v1/extraction.md", import.meta.url),
    ),
  );
  assert.deepEqual(
    resultSchema,
    JSON.parse(
      await Deno.readTextFile(
        new URL("./contract/v1/result.schema.json", import.meta.url),
      ),
    ),
  );
});

const simpleChat = (source_id: string, label: string) =>
  contextMessage(source_id, "m", {
    retailer: "합성소매",
    retailer_line: "r",
    lines: [{ id: "r", text: "합성소매" }, {
      id: "l",
      text: "청 3-28 합성점 " + label,
    }],
    targets: [
      contextTarget("a", "l", {
        market_line: "l",
        market_alias: "청",
        booth: "3-28",
        intent: "pickup",
      }),
    ],
  });
const sourceList = (ids: string[]) =>
  ids.map((id) => ({ id, notes: [], layout: "chat" }));
const compactChat = (id: string) => ({
  i: "m",
  s: id,
  t: null,
  r: "합성소매",
  rl: "r",
  ar: "retailer",
  k: "work",
  l: [{ i: "r", t: "합성소매" }, { i: "l", t: "청 3-28 합성점 픽업" }],
  a: [{
    i: "a",
    l: "l",
    ml: "l",
    ma: "청",
    b: "3-28",
    w: "합성점",
    a: "pickup",
    al: "l",
    e: "instruction",
    ps: null,
    pm: null,
    pe: null,
    p: null,
    c: null,
    z: null,
    q: null,
    u: null,
    v: null,
  }],
});
const compactResponse = (ids: string[]) => ({
  version,
  sources: sourceList(ids),
  rows: [],
  messages: ids.map(compactChat),
});

Deno.test("증거 사진 순서는 정확한 ID로 복구하고 잘못된 업무 근거 포인터는 발주하지 않는다", async () => {
  const ids = ["left", "right"];
  const broken = simpleChat("left", "합성 주문");
  (broken.targets as Record<string, unknown>[])[0].intent = "order";
  (broken.targets as Record<string, unknown>[])[0].intent_line = "other";
  const h = scenario([
    ok(user),
    ok(true),
    ok(
      message({
        version,
        sources: sourceList(ids),
        rows: [],
        messages: [simpleChat("right", "픽업"), broken],
      }),
    ),
  ]);
  const res = await h.handler(
    request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
  );
  assert.equal(res.status, 200);
  const output = await res.json();
  assert.deepEqual(
    output.rows.map((
      r: { source_id: string; kind: string },
    ) => [r.source_id, r.kind]),
    [["left", null], ["right", null]],
  );
  assert(
    output.rows[0].review.some((r: { reason: string }) =>
      r.reason === "주소별 업무 확인 필요"
    ),
  );
  assert.equal(h.count(), 3);
});

Deno.test("유실된 주소 근거는 같은 사진 그룹에서 압축된 검증 재판독으로 한 번 복구한다", async () => {
  const ids = ["left", "right"];
  const broken = simpleChat("left", "픽업");
  const target = (broken.targets as Record<string, unknown>[])[0];
  target.line = "missing";
  target.market_line = null;
  target.intent_line = null;
  const full = {
    version,
    sources: sourceList(ids),
    rows: [],
    messages: [broken, simpleChat("right", "픽업")],
  };
  const h = scenario([
    ok(user),
    ok(true),
    ok(message(full)),
    ok(message(compactResponse(ids))),
  ], (_url, opts, n) => {
    if (n === 3) {
      const b = JSON.parse(String(opts.body));
      assert.equal(b.text.format.name, "order_summary_photo_compact_v1");
      assert.deepEqual(modelIds(opts), ids);
      assert(b.instructions.includes("제한된 재판독"));
      assert(b.instructions.includes('다시 자세히 볼 원본 ID: ["left"]'));
    }
  });
  const response = await h.handler(
    request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(
    (await response.json()).rows.map((
      r: { source_id: string; address: string },
    ) => [r.source_id, r.address]),
    [["left", "3층 28호"], ["right", "3층 28호"]],
  );
  assert.equal(h.count(), 4);
});

for (const ids of [["one"], ["one", "two", "three", "four"]]) {
  Deno.test(`출력 잘림 ${ids.length}장: 불완전 JSON 폐기 및 압축 재판독으로 출처별 행 복원`, async () => {
    const modelCalls: string[][] = [];
    const h = summaryHandler(config, (url, opts) => {
      if (String(url).endsWith("/auth/v1/user")) return ok(user);
      if (String(url).endsWith("order_summary_take_slot_v1")) return ok(true);
      const group = modelIds(opts);
      modelCalls.push(group);
      if (modelCalls.length === 1) {
        return ok({
          status: "incomplete",
          incomplete_details: { reason: "max_output_tokens" },
          output: [{
            type: "message",
            role: "assistant",
            content: [{ type: "output_text", text: '{"private":"never read' }],
          }],
        });
      }
      assert.equal(
        JSON.parse(String(opts.body)).text.format.name,
        "order_summary_photo_compact_v1",
      );
      return ok(message(compactResponse(group)));
    });
    const response = await h(
      request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
    );
    assert.equal(response.status, 200);
    const output = await response.json();
    assert.deepEqual(
      output.rows.map((r: { source_id: string }) => r.source_id),
      ids,
    );
    assert.equal(modelCalls.length, ids.length === 1 ? 2 : 3);
    assert(!JSON.stringify(output).includes("never read"));
  });
}

const denseCompactResponse = (ids: string[], rowsPerSource: number) => ({
  version,
  sources: sourceList(ids),
  rows: [],
  messages: ids.map((source) => ({
    ...compactChat(source),
    l: [
      { i: "r", t: "합성소매" },
      ...Array.from({ length: rowsPerSource }, (_, j) => ({
        i: "l" + j,
        t: `청 3-${j + 141} 상품${j + 101} 2개 발주`,
      })),
    ],
    a: Array.from({ length: rowsPerSource }, (_, j) => ({
      ...compactChat(source).a[0],
      i: "a" + j,
      l: "l" + j,
      ml: "l" + j,
      al: "l" + j,
      w: null,
      b: "3-" + (j + 141),
      p: "상품" + (j + 101),
      a: "order",
      q: 2,
    })),
  })),
});
type DenseResponse = ReturnType<typeof denseCompactResponse>;
function trimEnd(values: unknown[]) {
  while (values.length && values[values.length - 1] === null) values.pop();
  return values;
}
const sparseResponse = (compact: DenseResponse) => ({
  ...compact,
  messages: compact.messages.map((m) => ({
    ...m,
    a: m.a.map((target) => ({
      i: target.i,
      l: target.l,
      a: target.a,
      e: target.e,
      s: trimEnd(sparsePhotoCoordinates.strings.map((key) => target[key])),
      n: trimEnd(sparsePhotoCoordinates.numbers.map((key) => target[key])),
    })),
  })),
});
const tokensCut = () =>
  ok({
    status: "incomplete",
    incomplete_details: { reason: "max_output_tokens" },
    output: [{
      type: "message",
      content: [{ type: "output_text", text: '{"partial_sensitive_example":' }],
    }],
  });

Deno.test("worker retries same dense photo with the smaller sparse schema; full evidence and 30 rows survive", async () => {
  const ids = ["one"];
  const original = denseCompactResponse(ids, 30);
  const sparse = sparseResponse(original);
  assert.ok(
    JSON.stringify(sparse).length < 0.80 * JSON.stringify(original).length,
  );
  let attempts = 0;
  const h = summaryHandler(
    config,
    (url, opts) => {
      assert.equal(url, "https://api.openai.com/v1/responses");
      assert.deepEqual(modelIds(opts), ids);
      const format = JSON.parse(String(opts.body));
      assert.equal(format.max_output_tokens, 12000);
      assert.equal(format.text.format.strict, true);
      attempts += 1;
      if (attempts === 1) {
        assert.equal(format.text.format.name, "order_summary_photo_compact_v1");
        return tokensCut();
      }
      assert.equal(format.text.format.name, "order_summary_photo_sparse_v1");
      return ok(message(sparse));
    },
    undefined,
    () => {},
    undefined,
    true,
  );
  const res = await h(
    request({ version, files: [file(png, "image/png", "one")] }),
  );
  assert.equal(res.status, 200);
  const output = await res.json();
  assert.equal(attempts, 2);
  assert.equal(output.rows.length, 30);
  for (const [idx, row] of output.rows.entries()) {
    assert.equal(row.source_id, "one");
    assert.equal(row.address, `3층 ${141 + idx}호`);
    assert.equal(row.product, `상품${101 + idx}`);
    assert.equal(row.quantity, 2);
    assert.equal(row.kind, "order");
    assert.equal(row.unit_price, null);
  }
  assert(!JSON.stringify(output).includes("partial_sensitive_example"));
});

Deno.test("out-of-range sparse attributes and a persistently truncated dense photo fail closed", async () => {
  for (const duplicate of [true, false]) {
    let calls = 0;
    const ids = ["one"];
    const fixture = sparseResponse(denseCompactResponse(ids, 2));
    fixture.messages[0].a[0].n.push(null, null, 999);
    const h = summaryHandler(
      config,
      () => {
        calls += 1;
        return calls === 2 && duplicate ? ok(message(fixture)) : tokensCut();
      },
      undefined,
      () => {},
      undefined,
      true,
    );
    const res = await h(
      request({ version, files: [file(png, "image/png", "one")] }),
    );
    assert.equal(res.status, 502);
    assert.equal(calls, 2);
    assert.equal((await res.json()).split_exhausted, true);
  }
});

Deno.test("durable 12/17 synthetic photos: only affected two-photo cohorts reduce again; no partially accepted order", async () => {
  for (const count of [12, 17]) {
    const ids = Array.from({ length: count }, (_, i) => "photo-" + (i + 1));
    const seen: string[] = [];
    for (let i = 0; i < count; i += 4) {
      const plan = ids.slice(i, i + 4);
      const attempts: string[][] = [];
      let split = false;
      const h = summaryHandler(
        config,
        (_url, opt) => {
          const cohort = modelIds(opt);
          const format = JSON.parse(String(opt.body)).text.format.name;
          attempts.push(cohort);
          if (
            cohort.length === 4 ||
            (cohort.length === 2 && cohort[0] === plan[0])
          ) {
            split = true;
            return tokensCut();
          }
          return ok(message(
            format === "order_summary_photo_sparse_v1"
              ? sparseResponse(denseCompactResponse(cohort, 20))
              : denseCompactResponse(cohort, 20),
          ));
        },
        undefined,
        () => {},
        undefined,
        true,
      );
      const response = await h(
        request({
          version,
          files: plan.map((id) => file(png, "image/png", id)),
        }),
      );
      assert.equal(response.status, 200);
      const output = await response.json();
      assert.deepEqual(output.sources.map((s: { id: string }) => s.id), plan);
      assert.equal(output.rows.length, 20 * plan.length);
      assert.equal(attempts.length, split ? 5 : 1);
      assert.deepEqual([
        ...new Set(output.rows.map((r: { source_id: string }) => r.source_id)),
      ], plan);
      assert.ok(
        output.rows.every((row: { review: { reason: string }[] }) =>
          row.review.some((item) => item.reason === "주소별 업무 확인 필요") ===
            split
        ),
      );
      seen.push(...output.sources.map((s: { id: string }) => s.id));
    }
    assert.deepEqual(seen, ids);
  }
});

Deno.test("worker dense invoices also use short rows without weakening null-evidence rules", async () => {
  for (const valid of [true, false]) {
    let attempts = 0;
    const fixture = JSON.parse(JSON.stringify(result)) as typeof result;
    fixture.sources = [{ id: "b1-1", notes: [], layout: "invoice" }];
    fixture.rows = fixture.rows.map((row: Record<string, unknown>) => ({
      ...row,
      market: "청평화",
      source_id: "b1-1",
    }));
    if (!valid) {
      fixture.rows[0].product = null;
      fixture.rows[0].review = fixture.rows[0].review.filter((
        r: { field: string },
      ) => r.field !== "product");
    }
    const packed = {
      ...fixture,
      messages: [],
      rows: fixture.rows.map((row: Record<string, unknown>) => ({
        ...Object.fromEntries(
          Object.entries(sparseInvoiceKeys).map((
            [key, short],
          ) => [short, row[key]]),
        ),
        r: (row.review as { field: string; reason: string }[]).map((
          { field, reason },
        ) => ({ f: field, r: reason })),
      })),
    };
    const h = summaryHandler(
      config,
      (_url, opts) => {
        attempts += 1;
        if (attempts === 1) return tokensCut();
        assert.equal(
          JSON.parse(String(opts.body)).text.format.name,
          "order_summary_photo_sparse_v1",
        );
        return ok(message(packed));
      },
      undefined,
      () => {},
      undefined,
      true,
    );
    const got = await h(request());
    assert.equal(got.status, valid ? 200 : 502);
    if (valid) assert.equal((await got.json()).rows.length, result.rows.length);
    assert.equal(attempts, 2);
  }
});

Deno.test("소매처 값이 유실돼도 같은 요청의 확인된 업체 머리말만 복구한다", async () => {
  const ids = ["one", "two"];
  const scoped = (
    source: string,
    id: string,
    lines: { id: string; text: string }[],
    fields: Record<string, unknown> = {},
    size = 1,
  ) =>
    contextMessage(source, id, {
      ...fields,
      lines: [
        ...lines,
        ...Array.from({ length: size }, (_, i) => ({
          id: "l" + i,
          text: `청 3-${(i + 101)} 가게${i + 10} 픽업`,
        })),
      ],
      targets: Array.from({ length: size }, (_, i) =>
        contextTarget("t" + i, "l" + i, {
          market_line: "l" + i,
          market_alias: "청",
          booth: "3-" + (i + 101),
          wholesaler: "가게" + (i + 10),
          intent: "pickup",
        })),
    });
  const data = {
    version,
    sources: sourceList(ids),
    rows: [],
    messages: [
      scoped("one", "named", [{ id: "h", text: "[모래별_코튼]" }], {
        retailer_line: "h",
      }, 8),
      scoped("one", "labeled", [{ id: "h", text: "고객사： 은빛실 Ａ＆Ｂ" }]),
      scoped("one", "bare", [{ id: "h", text: "아무 근거 없는 제목" }]),
      scoped("one", "generic", [{ id: "h", text: "사입 채팅방" }], {
        retailer_line: "h",
      }),
      scoped("two", "market", [{ id: "h", text: "디오트" }], {
        retailer_line: "h",
      }),
      scoped("two", "conflict", [{ id: "h", text: "소매처: 봄브랜드" }, {
        id: "n",
        text: "고객사: 겨울브랜드",
      }]),
      scoped("two", "wrong_role", [{ id: "h", text: "합성 발신인" }], {
        actor_role: "wholesaler",
        retailer_line: "h",
      }),
      scoped("two", "known", [{ id: "h", text: "주문팀오후" }], {
        retailer: "주문팀오후",
        retailer_line: "h",
      }),
    ],
  };
  const response = await scenario([ok(user), ok(true), ok(message(data))])
    .handler(
      request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
    );
  assert.equal(response.status, 200);
  const body = await response.json();
  const labels =
    (body.rows as { review: { field: string; reason: string }[] }[]).map((
      row,
    ) =>
      row.review.find(({ field, reason }) =>
        field === "source" && reason.startsWith("소매처")
      )
    );
  assert.deepEqual(labels.map((entry) => entry?.reason), [
    ...Array(8).fill("소매처: 모래별_코튼"),
    "소매처: 은빛실 A&B",
    ...Array(5).fill("소매처 원본 근거 확인 필요"),
    "소매처: 주문팀오후",
  ]);
  assert.equal(body.rows[0].market, "청평화");
  assert.equal(body.rows[0].vendor, "가게10");
});

Deno.test("끊긴 대상 참조는 같은 말풍선의 유일한 시장·호실로만 복구하고 발주하지 않는다", async () => {
  const source = "anchor";
  const chat = simpleChat(source, "합성상품 2개 발주");
  const event = chat.targets[0];
  Object.assign(event, {
    line: "bad_id",
    intent: "order",
    qty: 2,
    product: "합성상품",
    wholesaler: "합성점",
  });
  const raw = {
    version,
    sources: sourceList([source]),
    rows: [],
    messages: [chat],
  };
  const h = scenario([ok(user), ok(true), ok(message(raw))]);
  const response = await h.handler(
    request({ version, files: [file(png, "image/png", source)] }),
  );
  assert.equal(response.status, 200);
  assert.equal(h.count(), 3);
  const row = (await response.json()).rows[0];
  assert.equal(row.market, "청평화");
  assert.equal(row.address, "3층 28호");
  assert.equal(row.vendor, "합성점");
  assert.equal(row.product, "합성상품");
  assert.equal(row.quantity, 2);
  assert.equal(row.kind, null);
  assert.match(row.location, /행 l$/u);
  assert.ok(
    row.review.some(({ reason }: { reason: string }) =>
      reason === "주소별 업무 확인 필요"
    ),
  );
});

Deno.test("같은 주소가 반복되거나 다른 말풍선에만 있으면 끊긴 대상 참조를 추정하지 않는다", async () => {
  for (const uniqueButOutside of [false, true]) {
    const source = "source";
    const original = simpleChat(source, "픽업");
    const broken = simpleChat(source, "픽업");
    broken.id = "b2";
    (broken.targets as Record<string, unknown>[])[0].line = "dangling";
    const lines = broken.lines as { id: string; text: string }[];
    if (uniqueButOutside) {
      lines[1] = { id: "l", text: "청 3-280 합성점 픽업" }; // Exact prefix collision.
    } else {
      lines.push({ id: "duplicate", text: "청 3-28 평행점 픽업" });
    }
    const photos = [file(png, "image/png", source)];
    const failsAgain = {
      ...compactResponse([source]),
      messages: [compactChat(source)],
    };
    Object.assign(failsAgain.messages[0].a[0], {
      l: "still_missing",
      ml: null,
      al: null,
    });
    const h = scenario([
      ok(user),
      ok(true),
      ok(message({
        version,
        sources: sourceList([source]),
        rows: [],
        messages: [original, broken],
      })),
      ok(message(failsAgain)),
    ]);
    const result = await h.handler(request({ version, files: photos }));
    assert.equal(result.status, 502);
    assert(!("rows" in await result.json()));
    assert.equal(h.count(), 4);
  }
});

Deno.test("확인되지 않은 사진만 재판독 지시의 중점으로 잡고 전체 원래 묶음을 검증한다", async () => {
  for (const staysUnknown of [false, true]) {
    const ids = ["kept", "question"];
    const unknown = {
      version,
      sources: [
        { id: "kept", layout: "chat", notes: [] },
        { id: "question", layout: "unknown", notes: [] },
      ],
      rows: [],
      messages: [simpleChat("kept", "픽업")],
    };
    const recovered = compactResponse(ids);
    if (staysUnknown) {
      recovered.sources[1].layout = "unknown";
      recovered.messages.pop();
    }
    const h = scenario([
      ok(user),
      ok(true),
      ok(message(unknown)),
      ok(message(recovered)),
    ], (_url, opts, step) => {
      if (step === 3) {
        const upstream = JSON.parse(String(opts.body));
        assert.deepEqual(modelIds(opts), ids);
        assert(
          upstream.instructions.includes(
            '다시 자세히 볼 원본 ID: ["question"]',
          ),
        );
        assert(!upstream.instructions.includes('원본 ID: ["kept"'));
        assert(upstream.instructions.includes("unknown으로 남기고"));
      }
    });
    const response = await h.handler(
      request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
    );
    const body = await response.json();
    assert.equal(response.status, staysUnknown ? 502 : 200);
    if (staysUnknown) assert(!("rows" in body));
    else {assert.deepEqual(
        body.rows.map((r: { source_id: string }) => r.source_id),
        ids,
      );}
    assert.equal(h.count(), 4);
  }
});

Deno.test("단가의 천 단위 쉼표는 주소 두 건이 아니다: 근거를 복구하고 발주는 검토로 둔다", async () => {
  const source = "fixture-money";
  const chat = simpleChat(source, "합성상품 2개 발주 단가 12,000원");
  Object.assign(chat.targets[0], {
    line: "broken",
    intent: "order",
    product: "합성상품",
    qty: 2,
    price: 12000,
  });
  const h = scenario([
    ok(user),
    ok(true),
    ok(message({
      version,
      sources: sourceList([source]),
      rows: [],
      messages: [chat],
    })),
  ]);
  const result = await h.handler(
    request({ version, files: [file(png, "image/png", source)] }),
  );
  assert.equal(result.status, 200);
  const row = (await result.json()).rows[0];
  assert.equal(row.source_id, source);
  assert.equal(row.address, "3층 28호");
  assert.equal(row.quantity, 2);
  assert.equal(row.unit_price, 12000);
  assert.equal(row.kind, null);
  assert.equal(h.count(), 3);
});

Deno.test("정상·불명확·복수 주소 혼합 묶음은 일부를 최종으로 내보내지 않고 안전한 사유를 남긴다", async () => {
  const ids = ["good_photo", "compound_photo", "unknown_photo"];
  const ambiguous = "청 3-28 합성점 픽업, 남평 4-12 별도합성점";
  const first = simpleChat(ids[1], "픽업");
  Object.assign(first.targets[0], { line: "synthetic_broken_pointer" });
  (first.lines as { id: string; text: string }[])[1].text = ambiguous;
  const packed = compactChat(ids[1]);
  packed.a[0].l = "synthetic_broken_pointer";
  packed.l[1].t = ambiguous;
  const sources = sourceList(ids);
  sources[2].layout = "unknown";
  const results = [
    ok(user),
    ok(true),
    ok(
      message({
        version,
        sources,
        rows: [],
        messages: [simpleChat(ids[0], "픽업"), first],
      }),
    ),
    ok(
      message({
        version,
        sources,
        rows: [],
        messages: [compactChat(ids[0]), packed],
      }),
    ),
  ];
  let calls = 0;
  const logs: unknown[] = [];
  const h = summaryHandler(
    config,
    (_url, opts) => {
      const i = calls++;
      if (i === 3) {
        assert.deepEqual(modelIds(opts), ids);
        assert(
          JSON.parse(String(opts.body)).instructions.includes(
            '다시 자세히 볼 원본 ID: ["compound_photo"]',
          ),
        );
      }
      return results[i];
    },
    undefined,
    (event) => logs.push(event),
  );
  const res = await h(
    request({ version, files: ids.map((id) => file(png, "image/png", id)) }),
  );
  assert.equal(res.status, 502);
  assert(!("rows" in await res.json()));
  assert.equal(calls, 4);
  const [entry] = logs as {
    evidence_reason: string;
    evidence_detail: string;
  }[];
  assert.equal(entry.evidence_reason, "target_line");
  assert.equal(entry.evidence_detail, "compound_or_old_line");
  const rendered = JSON.stringify(logs);
  assert(!rendered.includes("synthetic_broken_pointer"));
  assert(!rendered.includes("compound_photo"));
  assert(!rendered.includes(ambiguous));
});

Deno.test("malformed sparse invoice rationale withholds its photo but not proven siblings", () => {
  const ids = ["a1", "a2", "a3"];
  const photoIds = new Set(ids);
  const source = result.rows[0];
  const make = (id: string, reason: string) => ({
    ...Object.fromEntries(
      Object.entries(sparseInvoiceKeys).map(
        ([key, short]) => [short, key === "source_id" ? id : source[key]],
      ),
    ),
    r: [
      ...source.review.map((
        { field, reason }: { field: string; reason: string },
      ) => ({ f: field, r: reason })),
      { f: "product", r: reason },
    ],
  });
  for (const bad of ["   ", "private wording".repeat(400)]) {
    const fixture = {
      version,
      sources: ids.map((id) => ({ id, layout: "invoice", notes: [] })),
      rows: [
        make("a1", "옵션 확인 필요"),
        make("a2", bad),
        make("a3", "상품 확인 필요"),
      ],
      messages: [],
    };
    assert.throws(
      () => validatedSparsePhotoContext(fixture, ids, photoIds),
      { category: "string_bounds", path: "$.rows[].r[].r" },
    );
    const outcome = inspectSourceOutcomes(fixture, ids, photoIds, "sparse");
    assert.deepEqual(outcome?.map(({ id, status }) => ({ id, status })), [
      { id: "a1", status: "confirmed" },
      { id: "a2", status: "review" },
      { id: "a3", status: "confirmed" },
    ]);
    assert.equal(outcome?.[1].result, undefined);
    for (const index of [0, 2]) {
      const published = outcome?.[index].result as typeof result;
      assert.deepEqual(
        published.rows.map((
          row: typeof source,
        ) => [row.source_id, row.product, row.market, row.address, row.amount]),
        [[
          ids[index],
          source.product,
          source.market,
          source.address,
          source.amount,
        ]],
      );
      assert.ok(
        published.rows[0].review.some((item: { reason: string }) =>
          item.reason === "주소별 업무 확인 필요"
        ),
      );
    }
    assert.equal(JSON.stringify(outcome).includes("private wording"), false);
    for (const key of ["l", "p", "t"]) {
      const invalid = structuredClone(fixture);
      (invalid.rows[0] as Record<string, unknown>)[key] = "x".repeat(4001);
      assert.equal(
        inspectSourceOutcomes(invalid, ids, photoIds, "sparse"),
        null,
      );
    }
    const invalid = structuredClone(fixture);
    (invalid.sources[1].notes as string[]) = ["x".repeat(4001)];
    assert.equal(inspectSourceOutcomes(invalid, ids, photoIds, "sparse"), null);
  }
});
