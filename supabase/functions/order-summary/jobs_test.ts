import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { version } from "./contract.ts";
import { orderJobsRouter } from "./jobs.ts";
import { summaryHandler } from "./handler.ts";

const photo = Buffer.from(
  await Deno.readFile(
    new URL(
      "../../../test/fixtures/synthetic-order.png",
      import.meta.url,
    ),
  ),
).toString("base64");
const document = async () =>
  JSON.parse(
    await Deno.readTextFile(
      new URL(
        "../../../test/fixtures/order_summary_response.json",
        import.meta.url,
      ),
    ),
  );
const id = "11111111-1111-4111-8111-111111111111";
const actor = "22222222-2222-4222-8222-222222222222";
const leaseId = "33333333-3333-4333-8333-333333333333";
const key = "44444444-4444-4444-8444-444444444444";
const workerKey = "test-worker-fixture-prefix-0123456789";
const config = {
  enabled: true,
  projectUrl: "https://test.invalid",
  publicKey: "stub",
  serviceKey: "fixture-service",
  workerKey,
};
const req = (packet: unknown, extra: Record<string, string> = {}) =>
  new Request("https://test.invalid/functions/v1/order-summary", {
    method: "POST",
    headers: {
      "authorization": "Bearer fixture-user",
      "content-type": "application/json",
      "x-order-summary-job": "1",
      ...extra,
    },
    body: JSON.stringify(packet),
  });
const image = (id: string) => ({ id, mime: "image/png", data: photo });
async function worker(key: string, elapsed = 0) {
  const tick = String(Math.floor(Date.now() / 1000) - elapsed);
  const encoder = new TextEncoder();
  const secret = await crypto.subtle.importKey(
    "raw",
    encoder.encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = new Uint8Array(
    await crypto.subtle.sign(
      "HMAC",
      secret,
      encoder.encode("order-summary-worker/v1:" + tick),
    ),
  );
  return new Request(
    "https://test.invalid/functions/v1/order-summary?worker=1",
    {
      method: "POST",
      headers: {
        "x-order-summary-tick": tick,
        "x-order-summary-worker": Array.from(
          mac,
          (b) => b.toString(16).padStart(2, "0"),
        ).join(""),
      },
    },
  );
}

Deno.test("기능 광고, 기존 동기 경로 유지, 인증 검증 및 동일 키의 순서 보존", async () => {
  let legacyCalls = 0, workerCalls = 0, rpcCalls = 0;
  const h = orderJobsRouter(config, () => {
    legacyCalls++;
    return Response.json({ legacy: true });
  }, () => {
    workerCalls++;
    throw Error("A user must never process jobs");
  }, (url, options) => {
    if (String(url).endsWith("/auth/v1/user")) {
      assert.equal(
        new Headers(options.headers).get("authorization"),
        "Bearer fixture-user",
      );
      return Response.json({
        id: actor,
        role: "authenticated",
        is_anonymous: false,
      });
    }
    assert(String(url).endsWith("order_summary_job_user_v1"));
    rpcCalls++;
    const args = JSON.parse(String(options.body));
    assert.equal(args.actor, actor);
    assert.equal(args.operation, "start");
    assert.equal(args.client_key, key);
    assert.match(args.payload_digest, /^[0-9a-f]{64}$/);
    assert.deepEqual(args.sources, ["p1", "p2"]);
    assert.deepEqual(args.groups, [[image("p1")], [image("p2")]]);
    return Response.json({
      id,
      state: "queued",
      completed: 0,
      total: 2,
      source_ids: ["p1", "p2"],
      retryable: false,
      packet: "do-not-return",
    });
  });
  const preflight = await h(
    new Request("https://test.invalid", { method: "OPTIONS" }),
  );
  assert.equal(preflight.headers.get("x-order-summary-jobs"), "1");
  const old = await h(new Request("https://test.invalid", { method: "POST" }));
  assert.equal((await old.json()).legacy, true);
  const response = await h(
    req({ job_op: "start", key, groups: [[image("p1")], [image("p2")]] }),
  );
  assert.equal(response.status, 202);
  assert(!("packet" in await response.json()));
  assert.equal(
    (await h(
      req({ job_op: "start", key, groups: [[image("p1")], [image("p1")]] }),
    )).status,
    400,
  );
  assert.equal(
    (await h(
      req({ job_op: "start", key, groups: [[{ ...image("p1"), ocr: [] }]] }),
    )).status,
    400,
  );
  assert.equal(
    (await h(req({ job_op: "start", key, groups: [[image("p1")]], actor })))
      .status,
    400,
  );
  assert.equal((await h(await worker("bad-key"))).status, 401);
  assert.equal(workerCalls, 0);
  assert.equal(rpcCalls, 1);
  assert.equal(legacyCalls, 1);
});

Deno.test("protected tick processes the existing context extractor and persists before acknowledging", async () => {
  let providerCalls = 0, finish = 0;
  const group = [image("p1")];
  const fake = await document();
  fake.sources[0].id = "p1";
  fake.sources[0].layout = "invoice";
  fake.messages = [];
  fake.rows = fake.rows.map((r: Record<string, unknown>) => ({
    ...r,
    source_id: "p1",
    market: null,
  }));
  const claimed = summaryHandler(
    { ...config, openaiKey: "fixture" },
    (url, opts) => {
      assert.equal(url, "https://api.openai.com/v1/responses");
      const body = JSON.parse(String(opts.body));
      assert.equal(body.text.format.name, "order_summary_photo_compact_v1");
      providerCalls++;
      return Response.json({
        status: "completed",
        output: [{
          type: "message",
          role: "assistant",
          status: "completed",
          content: [{ type: "output_text", text: JSON.stringify(fake) }],
        }],
      });
    },
    undefined,
    () => {},
    undefined,
    true,
  );
  const h = orderJobsRouter(
    config,
    () => {
      throw Error("legacy unused");
    },
    claimed,
    (url, opts) => {
      if (String(url).endsWith("claim_v1")) {
        return Response.json({
          job: id,
          ordinal: 1,
          lease: leaseId,
          packet: group,
        });
      }
      const body = JSON.parse(String(opts.body));
      assert(String(url).endsWith("finish_v1"));
      assert.equal(body.job_id, id);
      assert.equal(body.lease_id, leaseId);
      assert.equal(body.output.sources[0].id, "p1");
      assert.equal(body.output.rows.length, 3);
      finish++;
      return Response.json(true);
    },
  );
  const response = await h(await worker(workerKey));
  assert.deepEqual(await response.json(), { state: "saved" });
  assert.equal(providerCalls, 1);
  assert.equal(finish, 1);
});

Deno.test("unknown or wrong cohort does not publish partial rows or rerun the worker", async () => {
  let providerCalls = 0, jobCalls = 0;
  const h = orderJobsRouter(config, () => Response.json({}), () => {
    providerCalls++;
    return Response.json({
      version,
      sources: [{ id: "wrong", notes: ["none"] }],
      rows: [],
    });
  }, (url, opts) => {
    if (String(url).endsWith("/auth/v1/user")) {
      return Response.json({
        id: actor,
        role: "authenticated",
        is_anonymous: false,
      });
    }
    if (String(url).endsWith("claim_v1")) {
      return Response.json({
        job: id,
        ordinal: 1,
        lease: leaseId,
        packet: [image("p1")],
      });
    }
    if (String(url).endsWith("finish_v1")) {
      assert.equal(JSON.parse(String(opts.body)).output, null);
      return Response.json(true);
    }
    jobCalls++;
    return Response.json({
      id,
      state: jobCalls === 1 ? "needs_review" : "complete",
      completed: jobCalls === 1 ? 9 : 12,
      total: 12,
      source_ids: Array.from({ length: 12 }, (_, i) => "p" + i),
      retryable: jobCalls === 1,
      parts: [{
        version,
        sources: [{ id: "wrong", notes: ["none"] }],
        rows: [],
      }],
    });
  });
  assert.deepEqual(await (await h(await worker(workerKey))).json(), {
    state: "needs_review",
  });
  assert.equal(providerCalls, 1);
  const partial = await (await h(req({ job_op: "latest" }))).json();
  assert.equal(partial.completed, 9);
  assert(!("parts" in partial) && !("result" in partial));
  const malformed = await (await h(req({ job_op: "status", id }))).json();
  assert.equal(malformed.state, "needs_review");
  assert.equal(malformed.retryable, false);
  assert(!("result" in malformed));
  assert.equal(providerCalls, 1);
});

Deno.test("flag-off schedule proof is authenticated, expires, and cannot claim work", async () => {
  let downstream = 0;
  const deny = () => {
    downstream++;
    throw Error("must not call downstream");
  };
  const h = orderJobsRouter({ ...config, enabled: false }, deny, deny, deny);
  assert.equal((await h(await worker(workerKey, 60))).status, 401);
  assert.equal((await h(await worker("bad-key"))).status, 401);
  assert.deepEqual(await (await h(await worker(workerKey))).json(), {
    state: "ready_no_intake",
  });
  const health = await h(
    new Request("https://test.invalid", { method: "OPTIONS" }),
  );
  assert.equal(health.headers.get("x-order-summary-jobs"), null);
  assert.equal(downstream, 0);
});

Deno.test("503 identifies durable auth, intake and status without exposing dependency bodies", async () => {
  const marker = "sensitive fixture marker";
  for (
    const [stage, packet] of [
      ["auth", { job_op: "latest" }],
      ["intake", { job_op: "start", key, groups: [[image("p1")]] }],
      ["status", { job_op: "status", id }],
    ] as const
  ) {
    const log: unknown[] = [];
    const notUsed = () => {
      throw Error("must not handle this route");
    };
    const h = orderJobsRouter(config, notUsed, notUsed, (url) => {
      if (String(url).endsWith("/auth/v1/user") && stage !== "auth") {
        return Response.json({ id: actor, role: "authenticated" });
      }
      return Response.json({
        code: stage === "intake" ? "PGRST003" : marker,
        message: marker,
      }, { status: stage === "intake" ? 504 : 500 });
    }, (event) => log.push(event));
    const response = await h(req(packet));
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "unavailable" });
    const idHeader = response.headers.get("x-order-summary-request-id")!;
    assert.match(idHeader, /^[a-f0-9-]{36}$/);
    const elapsed_ms = (log[0] as { elapsed_ms: number }).elapsed_ms;
    assert.ok(elapsed_ms >= 0);
    assert.deepEqual(log, [{
      event: "order_summary_unavailable",
      route: "durable",
      stage,
      reason: stage === "intake" ? "timeout" : "upstream",
      status: 503,
      http_status: stage === "intake" ? 504 : 500,
      ...(stage === "intake" ? { dependency_code: "PGRST003" } : {}),
      request_id: idHeader,
      elapsed_ms,
    }]);
  }
});

Deno.test("신규 작업은 모든 묶음 합계 10개까지 허용하고 11개는 저장 전에 거절한다", async () => {
  const files = Array.from({ length: 11 }, (_, i) => image(`p${i + 1}`));
  for (const stagedIntake of [true, false]) {
    let starts = 0;
    const reject = () => {
      throw Error("unexpected model call");
    };
    const h = orderJobsRouter(
      { ...config, stagedIntake },
      reject,
      reject,
      (url, init) => {
        if (String(url).endsWith("/auth/v1/user")) {
          return Response.json({ id: actor, role: "authenticated" });
        }
        starts++;
        const body = JSON.parse(String(init.body));
        assert.deepEqual(
          body.sources,
          files.slice(0, 10).map((f) => f.id),
        );
        const snapshot = {
          id,
          state: "queued",
          total: 10,
          completed: 0,
          source_ids: body.sources,
        };
        return Response.json(stagedIntake ? { snapshot } : snapshot);
      },
    );
    const start = (count: number) =>
      h(req({
        job_op: "start",
        key,
        groups: [files.slice(0, 4), files.slice(4, 8), files.slice(8, count)],
      }));
    assert.equal((await start(11)).status, 400);
    assert.equal(starts, 0);
    assert.equal((await start(10)).status, 202);
    assert.equal(starts, 1);
  }
});

Deno.test("기접수 11~20개는 최신·지정 조회와 재시도에서 출처를 모두 보존한다", async () => {
  const reject = () => {
    throw Error("unexpected model call");
  };
  for (let total = 11; total <= 20; total++) {
    const source_ids = Array.from({ length: total }, (_, i) => `p${i + 1}`);
    const ops: string[] = [];
    const h = orderJobsRouter(config, reject, reject, (url, init) => {
      if (String(url).endsWith("/auth/v1/user")) {
        return Response.json({ id: actor, role: "authenticated" });
      }
      const body = JSON.parse(String(init.body));
      ops.push(body.operation);
      assert.deepEqual(body, {
        actor,
        operation: body.operation,
        ...(body.operation === "latest" ? {} : { job_id: id }),
      });
      return Response.json({
        id,
        state: body.operation === "retry" ? "queued" : "needs_review",
        completed: total - 1,
        total,
        source_ids,
        retryable: true,
      });
    });
    for (const job_op of ["latest", "status", "retry"]) {
      const response = await h(
        req(job_op === "latest" ? { job_op } : { job_op, id }),
      );
      assert.equal(response.status, 200);
      assert.deepEqual((await response.json()).source_ids, source_ids);
    }
    assert.deepEqual(ops, ["latest", "status", "retry"]);
  }
});

Deno.test("10 photos: 8 staged, retry only missing fragments and replay lost publication acknowledgement", async () => {
  const uploadId = "77777777-7777-4777-8777-777777777777";
  const photo = Buffer.concat([
    Buffer.from("ffd8ffc00008080001000100ffda0002", "hex"),
    Buffer.alloc(900000, 97),
    Buffer.from("ffd9", "hex"),
  ]).toString("base64");
  const groups = Array.from(
    { length: 4 },
    (_, i) =>
      Array.from({ length: i < 2 ? 3 : 2 }, (_, j) => ({
        id: `p${i * 3 + j + 1}`,
        mime: "image/jpeg",
        data: photo,
      })),
  );
  const packet = { job_op: "start", key, groups };
  assert.ok(JSON.stringify(packet).length > 11_970_000);
  const expected = groups.map((g) => JSON.stringify(g));
  const source_ids = groups.flat().map((f) => f.id);
  const fragments = (count: number) =>
    expected.slice(0, count).reduce(
      (total, g) => total + Math.ceil(g.length / 524288),
      0,
    );
  const saved = new Map<string, string>();
  const snapshot = { id, state: "queued", completed: 0, total: 10, source_ids };
  let blocked = true;
  let lostAck = true;
  let published = false;
  let publishCalls = 0;
  let active = 0;
  let maxActive = 0;
  const h = orderJobsRouter({ ...config, stagedIntake: true }, () => {
    throw Error("legacy route");
  }, () => {
    throw Error("intake cannot call model");
  }, async (url, init) => {
    const name = String(url).split("/").pop();
    const args = init.body ? JSON.parse(String(init.body)) : {};
    if (name === "user") {
      return Response.json({ id: actor, role: "authenticated" });
    }
    if (name === "order_summary_job_begin_upload_v1") {
      assert.equal(args.client_key, key);
      assert.deepEqual(args.sources, source_ids);
      assert.deepEqual(args.sizes, expected.map((g) => g.length));
      return Response.json(
        published ? { snapshot } : {
          upload_id: uploadId,
          uploaded: [...saved.keys()].map((part) =>
            part.split(":").map(Number)
          ),
        },
      );
    }
    if (name === "order_summary_job_put_chunk_v1") {
      const { grp, seq, chunk } = args;
      assert.equal(args.upload, uploadId);
      assert.ok(chunk.length <= 524288);
      const part = `${grp}:${seq}`;
      assert.equal(
        chunk,
        expected[grp - 1].slice((seq - 1) * 524288, seq * 524288),
      );
      assert.ok(!saved.has(part), "acknowledged fragment was resent");
      active += 1;
      maxActive = Math.max(maxActive, active);
      await new Promise((done) => setTimeout(done, 1));
      active -= 1;
      if (blocked && grp === 4) {
        return Response.json({ code: "57014" }, { status: 503 });
      }
      saved.set(part, chunk);
      return Response.json({ saved: true });
    }
    assert.equal(name, "order_summary_job_publish_upload_v1");
    publishCalls += 1;
    assert.equal(saved.size, fragments(4));
    published = true;
    if (lostAck) {
      lostAck = false;
      throw Error("lost acknowledgement after commit");
    }
    return Response.json(snapshot);
  }, () => {});
  assert.equal((await h(req(packet))).status, 503);
  assert.equal(saved.size, fragments(3));
  assert.equal(publishCalls, 0);
  blocked = false;
  assert.equal((await h(req(packet))).status, 503);
  assert.equal(saved.size, fragments(4));
  const response = await h(req(packet));
  assert.equal(response.status, 202);
  assert.deepEqual(await response.json(), { ...snapshot, retryable: false });
  assert.equal(publishCalls, 1);
  assert.equal(maxActive, 3);
});

Deno.test("worker reconstructs only the exact staged group through the same lease", async () => {
  const imageGroup = [image("p1"), image("p2")];
  const payload = JSON.stringify(imageGroup);
  const middle = Math.floor(payload.length / 2);
  const pieces = [payload.slice(0, middle), payload.slice(middle)];
  const reads: number[] = [];
  let claims = 0;
  let runs = 0;
  const h = orderJobsRouter({ ...config, stagedIntake: true }, () => {
    throw Error("wrong route");
  }, async (request) => {
    runs += 1;
    assert.deepEqual(await request.json(), { version, files: imageGroup });
    return Response.json({}); // Test exact transport, not fixture extraction.
  }, (url, init) => {
    const name = String(url).split("/").pop();
    if (name === "order_summary_job_claim_v1") {
      claims += 1;
      return Response.json(
        claims === 1
          ? {
            job: id,
            lease: leaseId,
            ordinal: 2,
            packet: { staged: true, fragments: 2 },
          }
          : null,
      );
    }
    if (name === "order_summary_job_cleanup_uploads_v1") {
      return Response.json(true);
    }
    const packet = JSON.parse(String(init.body));
    if (name === "order_summary_job_read_chunk_v1") {
      assert.equal(packet.job_id, id);
      assert.equal(packet.seq, 2);
      assert.equal(packet.lease_id, leaseId);
      reads.push(packet.fragment);
      return Response.json(pieces[packet.fragment - 1]);
    }
    assert.equal(name, "order_summary_job_finish_v1");
    return Response.json(true);
  });
  assert.deepEqual(await (await h(await worker(workerKey))).json(), {
    state: "needs_review",
  });
  assert.deepEqual(await (await h(await worker(workerKey))).json(), {
    state: "idle",
  });
  assert.deepEqual(reads, [1, 2]);
  assert.equal(runs, 1);
});

Deno.test("worker auth records bounded rejection reasons without widening the proof window", async () => {
  const seen: unknown[] = [];
  const wrong = () => {
    throw Error("unauthorized request touched dependency");
  };
  const h = orderJobsRouter(
    config,
    wrong,
    wrong,
    wrong,
    () => {},
    (entry) => seen.push(entry),
  );
  for (let i = 0; i < 3; i++) {
    const missing = new Request(
      "https://test.invalid/functions/v1/order-summary?worker=1",
      { method: "POST" },
    );
    assert.equal((await h(missing)).status, 401);
  }
  assert.equal((await h(await worker("wrong-secret-key"))).status, 401);
  assert.equal((await h(await worker(workerKey, 55))).status, 401);
  assert.deepEqual(seen, [
    {
      event: "order_summary_worker_auth_rejected",
      reason: "missing_or_malformed",
    },
    {
      event: "order_summary_worker_auth_rejected",
      reason: "signature_mismatch",
    },
    {
      event: "order_summary_worker_auth_rejected",
      reason: "expired",
      age_bucket: "46_to_180",
    },
  ]);
});

Deno.test("durable unreadable source retains its cohort for review, not saved empty", async () => {
  let persisted = 0, providerMocks = 0;
  const ambiguous = {
    version,
    sources: [{ id: "p1", notes: [], layout: "unknown" }],
    rows: [],
    messages: [],
  };
  const claimed = summaryHandler(
    { ...config, openaiKey: "fixture" },
    () => {
      providerMocks += 1;
      return Response.json({
        status: "completed",
        output: [{
          type: "message",
          role: "assistant",
          status: "completed",
          content: [{ type: "output_text", text: JSON.stringify(ambiguous) }],
        }],
      });
    },
    undefined,
    () => {},
    undefined,
    true,
  );
  const router = orderJobsRouter(
    config,
    () => {
      throw Error("legacy unused");
    },
    claimed,
    (url, opts) => {
      if (String(url).endsWith("claim_v1")) {
        return Response.json({
          job: id,
          ordinal: 1,
          lease: leaseId,
          packet: [image("p1")],
        });
      }
      assert(String(url).endsWith("finish_v1"));
      const output = JSON.parse(String(opts.body));
      assert.equal(output.output, null);
      persisted += 1;
      return Response.json(true);
    },
  );
  const response = await router(await worker(workerKey));
  assert.deepEqual(await response.json(), { state: "needs_review" });
  assert.equal(providerMocks, 2);
  assert.equal(persisted, 1);
});

Deno.test("durable status keeps all 8 evidence-backed retailer markers on v1 wire", async () => {
  const files = [image("p1")];
  const message = {
    i: "m1",
    s: "p1",
    t: null,
    r: null,
    rl: "head",
    ar: "retailer",
    k: "work",
    l: [
      { i: "head", t: "[모래별_코튼]" },
      ...Array.from({ length: 8 }, (_, i) => ({
        i: "l" + i,
        t: `청 3-${141 + i} 합성점 픽업`,
      })),
    ],
    a: Array.from({ length: 8 }, (_, i) => ({
      i: "e" + i,
      l: "l" + i,
      ml: "l" + i,
      ma: "청",
      b: "3-" + (141 + i),
      w: "합성점",
      a: "pickup",
      al: "l" + i,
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
    })),
  };
  const claimed = summaryHandler(
    { ...config, openaiKey: "fixture" },
    () => {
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
              sources: [{ id: "p1", layout: "chat", notes: [] }],
              rows: [],
              messages: [message],
            }),
          }],
        }],
      });
    },
    undefined,
    () => {},
    undefined,
    true,
  );
  let saved: unknown;
  const router = orderJobsRouter(
    config,
    () => {
      throw Error("legacy unused");
    },
    claimed,
    (url, opts) => {
      if (String(url).endsWith("claim_v1")) {
        return Response.json({
          job: id,
          ordinal: 1,
          lease: leaseId,
          packet: files,
        });
      }
      if (String(url).endsWith("/auth/v1/user")) {
        return Response.json({
          id: actor,
          role: "authenticated",
        });
      }
      if (String(url).endsWith("finish_v1")) {
        saved = JSON.parse(String(opts.body)).output;
        return Response.json(true);
      }
      assert(String(url).endsWith("user_v1"));
      return Response.json({
        id,
        state: "complete",
        completed: 1,
        total: 1,
        source_ids: ["p1"],
        parts: [saved],
      });
    },
  );
  assert.deepEqual(await (await router(await worker(workerKey))).json(), {
    state: "saved",
  });
  const output = await (await router(req({ job_op: "status", id }))).json();
  assert.equal(output.result.version, version);
  assert.equal(output.result.rows.length, 8);
  assert.ok(
    output.result.rows.every((
      row: { review: { field: string; reason: string }[] },
    ) =>
      row.review.some(({ field, reason }) =>
        field === "source" && reason === "소매처: 모래별_코튼"
      )
    ),
  );
});

Deno.test("same-job retry keeps six of twelve accepted and only claims unfinished cohorts", async () => {
  const all = Array.from({ length: 12 }, (_, i) => "p" + (i + 1));
  const previous = all.slice(0, 6);
  const saved = new Map<number, unknown>([1, 2].map((seq) => [seq, {
    version,
    sources: previous.slice((seq - 1) * 3, seq * 3).map((id) => ({
      id,
      notes: ["fixture existing result"],
    })),
    rows: [],
  }]));
  const old = structuredClone([...saved]);
  const pending: number[] = [];
  const claimedOrdinals: number[] = [];
  const handler = orderJobsRouter(config, () => {
    throw Error("not legacy");
  }, async (request) => {
    const body = await request.json();
    return Response.json({
      version,
      sources: body.files.map(({ id }: { id: string }) => ({
        id,
        notes: ["fixture verified after retry"],
      })),
      rows: [],
    });
  }, (url, options) => {
    const endpoint = String(url).split("/").pop();
    const args = JSON.parse(String(options.body ?? "{}"));
    if (endpoint === "user") {
      return Response.json({ id: actor, role: "authenticated" });
    }
    if (endpoint === "order_summary_job_user_v1") {
      assert.equal(args.job_id, id);
      if (args.operation === "retry") {
        assert.deepEqual(Object.keys(args).sort(), [
          "actor",
          "job_id",
          "operation",
        ]);
        for (const ordinal of [3, 4]) {
          if (!saved.has(ordinal)) pending.push(ordinal);
        }
      } else assert.equal(args.operation, "status");
      return Response.json({
        id,
        completed: saved.size * 3,
        total: 12,
        source_ids: all,
        state: saved.size === 4
          ? "complete"
          : pending.length
          ? "queued"
          : "needs_review",
        retryable: saved.size !== 4,
        ...(saved.size === 4 ? { parts: [...saved.values()] } : {}),
      });
    }
    if (endpoint === "order_summary_job_claim_v1") {
      const ordinal = pending.shift();
      if (!ordinal) return Response.json(null);
      claimedOrdinals.push(ordinal);
      return Response.json({
        job: id,
        ordinal,
        lease: leaseId,
        packet: all.slice((ordinal - 1) * 3, ordinal * 3).map(image),
      });
    }
    assert.equal(endpoint, "order_summary_job_finish_v1");
    assert.equal(args.job_id, id);
    assert.equal(args.lease_id, leaseId);
    assert.ok(args.seq >= 3 && !saved.has(args.seq));
    saved.set(args.seq, args.output);
    return Response.json(true);
  });
  const before = await (await handler(req({ job_op: "status", id }))).json();
  assert.deepEqual([before.state, before.completed, before.total], [
    "needs_review",
    6,
    12,
  ]);
  assert(!("result" in before));
  const resumed = await (await handler(req({ job_op: "retry", id }))).json();
  assert.deepEqual([resumed.state, resumed.completed, resumed.total], [
    "queued",
    6,
    12,
  ]);
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(await (await handler(await worker(workerKey))).json(), {
      state: "saved",
    });
  }
  const finished = await (await handler(req({ job_op: "status", id }))).json();
  assert.deepEqual([finished.state, finished.completed, finished.total], [
    "complete",
    12,
    12,
  ]);
  assert.deepEqual(
    finished.result.sources.map(({ id }: { id: string }) => id),
    all,
  );
  assert.deepEqual(claimedOrdinals, [3, 4]);
  assert.deepEqual([...saved].slice(0, 2), old);
});

Deno.test("same-job 12-photo checkpoints keep verified siblings and only ask model for unresolved output", async () => {
  for (const persistentlyUnreadable of [false, true]) {
    const all = Array.from({ length: 12 }, (_, i) => "p" + (i + 1));
    const cohort = all.slice(6, 9);
    const earlier = new Map<
      string,
      { version: string; sources: unknown[]; rows: unknown[] }
    >(
      all.filter((id) => !cohort.includes(id)).map((id) => [id, {
        version,
        sources: [{ id, notes: ["fixture prior complete"] }],
        rows: [],
      }]),
    );
    const initial = structuredClone([...earlier]);
    let incompleteState = "running";
    let claimed = 0, calls = 0, progress = earlier.size;
    let due = cohort;
    let retryAllowed = true;
    let lastSourceState = "review";
    const typed = (id: string) => ({
      i: "m1",
      s: id,
      t: null,
      r: "가상소매",
      rl: "h",
      ar: "retailer",
      k: "work",
      l: [{ i: "h", t: "가상소매" }, {
        i: "l",
        t: "청 3-141 가상점 가상상품 2개 발주",
      }],
      a: [{
        i: "r",
        l: "l",
        ml: "l",
        ma: "청",
        b: "3-141",
        w: "가상점",
        a: "order",
        al: "l",
        e: "instruction",
        ps: null,
        pm: null,
        pe: null,
        p: "가상상품",
        c: null,
        z: null,
        q: 2,
        u: null,
        v: null,
      }],
    });
    const extraction = summaryHandler(
      { ...config, openaiKey: "fixture" },
      (_url, opts) => {
        const req = JSON.parse(String(opts.body));
        const photoOrder = req.input[0].content.filter((
          item: { type: string },
        ) => item.type === "input_text")
          .map(({ text }: { text: string }) =>
            text.replace("source_id = ", "")
          );
        assert.deepEqual(photoOrder, cohort);
        calls += 1;
        assert.equal(req.text.format.name, "order_summary_photo_compact_v1");
        if (calls === 2) {
          assert(req.instructions.includes('출력할 원본 ID는 정확히 ["p9"]'));
        }
        const trouble = calls === 1 || persistentlyUnreadable;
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
                sources: due.map((id) => ({
                  id,
                  layout: id === "p9" && trouble ? "unknown" : "chat",
                  notes: [],
                })),
                rows: [],
                messages: due.filter((id) => id !== "p9" || !trouble).map(
                  typed,
                ),
              }),
            }],
          }],
        });
      },
      undefined,
      () => {},
      undefined,
      true,
    );
    const flags = {
      ...config,
      sourceCheckpoints: true,
      sourceCheckpointSchema: true,
    };
    const h = orderJobsRouter(
      flags,
      () => {
        throw Error("not legacy");
      },
      extraction,
      (url, opts) => {
        const path = String(url).split("/").pop();
        const payload = JSON.parse(String(opts.body ?? "{}"));
        if (path === "user") {
          return Response.json({ id: actor, role: "authenticated" });
        }
        if (path === "order_summary_job_claim_sources_v1") {
          claimed += 1;
          return Response.json({
            job: id,
            ordinal: 3,
            lease: leaseId,
            packet: cohort.map(image),
            unresolved: due,
            attempt: claimed,
          });
        }
        if (path === "order_summary_job_finish_sources_v1") {
          assert.deepEqual(
            payload.outcomes.map(({ id }: { id: string }) => id),
            due,
          );
          for (const outcome of payload.outcomes) {
            assert(!earlier.has(outcome.id));
            if (outcome.status === "confirmed") {
              assert(
                outcome.result.rows.every((
                  row: { review: { reason: string }[] },
                ) =>
                  row.review.some(({ reason }) =>
                    reason === "주소별 업무 확인 필요"
                  )
                ),
              );
              earlier.set(outcome.id, outcome.result);
            } else lastSourceState = outcome.status;
          }
          progress = earlier.size;
          incompleteState = progress === 12 ? "complete" : "needs_review";
          retryAllowed = claimed < 2 && progress < 12;
          return Response.json(true);
        }
        assert.equal(path, "order_summary_job_user_sources_v1");
        if (payload.operation === "retry" && retryAllowed) {
          assert.equal(payload.job_id, id);
          due = cohort.filter((id) => !earlier.has(id));
          incompleteState = "queued";
        }
        return Response.json({
          id,
          completed: progress,
          total: 12,
          source_ids: all,
          state: incompleteState,
          retryable: retryAllowed,
          source_states: all.map((id) => ({
            id,
            state: earlier.has(id) ? "confirmed" : lastSourceState,
          })),
          ...(progress === 12
            ? {
              parts: Array.from({ length: 4 }, (_, i) => {
                const documents = all.slice(i * 3, i * 3 + 3).map((key) =>
                  earlier.get(key)!
                );
                return {
                  version,
                  sources: documents.flatMap((d) => d.sources),
                  rows: documents.flatMap((d) => d.rows),
                };
              }),
            }
            : {}),
        });
      },
    );
    assert.deepEqual(await (await h(await worker(workerKey))).json(), {
      state: "needs_review",
    });
    const partial = await (await h(req({ job_op: "status", id }))).json();
    assert.equal(partial.completed, 11);
    assert.equal(partial.source_states[8].state, "review");
    assert(!("result" in partial));
    assert.equal(calls, 1);
    const options = () =>
      new Request("https://test.invalid", { method: "OPTIONS" });
    assert.equal(
      (await h(options())).headers.get("x-order-summary-source-progress"),
      "1",
    );
    // Quick OFF shuts off creation, but an already partially confirmed job
    // still receives only its unresolved output targets.
    flags.sourceCheckpoints = false;
    assert.equal(
      (await h(options())).headers.get("x-order-summary-source-progress"),
      "0",
    );
    await h(req({ job_op: "retry", id }));
    assert.deepEqual(due, ["p9"]);
    assert.deepEqual(await (await h(await worker(workerKey))).json(), {
      state: persistentlyUnreadable ? "needs_review" : "saved",
    });
    const final = await (await h(req({ job_op: "status", id }))).json();
    assert.equal(calls, 2);
    assert.equal(final.retryable, false);
    assert.deepEqual([...earlier].slice(0, 9), initial);
    if (persistentlyUnreadable) {
      assert.equal(final.completed, 11);
      assert.equal(final.source_states[8].state, "failed");
      assert(!("result" in final));
    } else {
      assert.equal(final.completed, 12);
      assert.deepEqual(
        final.result.sources.map(({ id }: { id: string }) => id),
        all,
      );
      assert.equal(final.result.rows.length, 3);
    }
  }
});

Deno.test("schema on with checkpoint creation off keeps freshly claimed work on the legacy extractor", async () => {
  const h = orderJobsRouter({
    ...config,
    sourceCheckpoints: false,
    sourceCheckpointSchema: true,
  }, () => {
    throw Error("user handler unused");
  }, async (request) => {
    const input = await request.json();
    assert.deepEqual(Object.keys(input).sort(), ["files", "version"]);
    return Response.json({
      version,
      sources: [{ id: "p1", notes: ["test"] }],
      rows: [],
    });
  }, (url, opts) => {
    if (String(url).endsWith("claim_sources_v1")) {
      return Response.json({
        job: id,
        ordinal: 1,
        lease: leaseId,
        unresolved: ["p1"],
        attempt: 1,
        packet: [image("p1")],
      });
    }
    assert(String(url).endsWith("finish_v1"));
    assert.equal(JSON.parse(String(opts.body)).output.sources[0].id, "p1");
    return Response.json(true);
  });
  assert.deepEqual(await (await h(await worker(workerKey))).json(), {
    state: "saved",
  });
});

Deno.test("daily quota returns terminal legacy-compatible metadata without partial rows", async () => {
  const source_ids = Array.from({ length: 12 }, (_, i) => "p" + (i + 1));
  const notCalled = () => {
    throw Error("status cannot call the model");
  };
  const h = orderJobsRouter(
    { ...config, sourceCheckpointSchema: true },
    notCalled,
    notCalled,
    (url, opts) => {
      if (String(url).endsWith("/auth/v1/user")) {
        return Response.json({
          id: actor,
          role: "authenticated",
        });
      }
      assert(String(url).endsWith("user_sources_v1"));
      const body = JSON.parse(String(opts.body));
      assert.equal(body.job_id, id);
      return Response.json({
        id,
        state: "needs_review",
        completed: 1,
        total: 12,
        source_ids,
        retryable: false,
        block_reason: "daily_quota",
        can_resume_after_reset: false,
        source_states: source_ids.map((id, i) => ({
          id,
          state: i === 0 ? "confirmed" : i < 3 ? "review" : "pending",
        })),
      });
    },
  );
  for (const op of ["status", "retry"]) {
    const response = await h(req({ job_op: op, id }));
    assert.equal(response.status, 200);
    const state = await response.json();
    assert.equal(state.completed, 1);
    assert.equal(state.state, "needs_review");
    assert.equal(state.retryable, false);
    assert.equal(state.block_reason, "daily_quota");
    assert.equal(state.can_resume_after_reset, false);
    assert(!("result" in state));
  }
});
