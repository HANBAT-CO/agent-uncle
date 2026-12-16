import {
  type AvailabilityReporter,
  type DependencyDiagnostic,
  dependencyReason,
  describeDependency,
  logUnavailable,
  type Reason,
  reportAvailability,
  type Stage,
} from "./availability.ts";
import {
  readLimited,
  record,
  reviewedSourceRows,
  type SourceOutcome,
  SummaryError,
  validated,
  version,
} from "./contract.ts";
import { batchLimit, modelInput, newFileLimit } from "./inputs.ts";
import { readStagedPacket, stagedUpload } from "./intake.ts";

type Send = (
  url: string | URL,
  init: RequestInit,
) => Response | Promise<Response>;
type Runner = (request: Request) => Response | Promise<Response>;
type WorkerDenial = {
  event: "order_summary_worker_auth_rejected";
  reason:
    | "expired"
    | "signature_mismatch"
    | "missing_or_malformed"
    | "not_configured";
  age_bucket?: "46_to_180" | "outside_diagnostic_window";
};
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const headers = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers":
    "authorization, apikey, content-type, x-client-info, x-order-summary-job",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-expose-headers":
    "x-order-summary-jobs, x-order-summary-ocr, x-order-summary-source-progress, server-timing, x-order-summary-request-id",
  "cache-control": "no-store",
  "content-type": "application/json; charset=utf-8",
};
const reply = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers });
const decode = async (
  req: Request | Response,
  max: number,
  signal: AbortSignal,
) =>
  JSON.parse(
    new TextDecoder("utf-8", { fatal: true }).decode(
      await readLimited(req.body, max, signal),
    ),
  );
const scopeLimit = Math.ceil(batchLimit / 3) * 4 + 100_000;
class RpcDependencyError extends SummaryError {
  constructor(
    readonly reason: Reason,
    readonly diagnostic?: DependencyDiagnostic,
  ) {
    super(503, "unavailable");
  }
}
const sourceKey = /^[\w-]{1,64}$/u;

async function checkedGroups(groups: unknown) {
  if (!Array.isArray(groups) || groups.length < 1 || groups.length > 5) {
    throw new SummaryError(400, "input");
  }
  // Reject the entire start request before decoding or staging any part.
  let count = 0;
  for (const group of groups) {
    if (!Array.isArray(group) || !group.length || group.length > 4) {
      throw new SummaryError(400, "input");
    }
    count += group.length;
  }
  if (count > newFileLimit) throw new SummaryError(400, "input");
  const pending: { id: string; mime: string; data: string }[][] = [];
  const sources: string[] = [];
  let bytes = 0;
  for (const raw of groups) {
    const group = [];
    for (const file of raw) {
      if (
        !record(file) || typeof file.id !== "string" ||
        typeof file.mime !== "string" ||
        typeof file.data !== "string" || Object.keys(file).length !== 3 ||
        !sourceKey.test(file.id) || sources.includes(file.id)
      ) throw new SummaryError(400, "input");
      bytes += file.data.length / 4 * 3 -
        (file.data.endsWith("==") ? 2 : file.data.endsWith("=") ? 1 : 0);
      if (bytes > batchLimit) throw new SummaryError(413, "too_large");
      sources.push(file.id);
      group.push({ id: file.id, mime: file.mime, data: file.data });
    }
    // Validate bytes/workbook/pixels using the production limits before accepting.
    // Derived OCR and filenames are deliberately not accepted on this route.
    await modelInput(group);
    pending.push(group);
  }
  return { groups: pending, sources };
}
function reviewedCheckpoints(raw: unknown, ids: string[]): SourceOutcome[] {
  if (
    !Array.isArray(raw) || raw.length !== ids.length ||
    raw.some((item, i) => !record(item) || item.id !== ids[i])
  ) {
    throw new SummaryError(502, "invalid_result");
  }
  return raw.map((item, i) => {
    if (item.status === "review" || item.status === "failed") {
      return { id: ids[i], status: item.status };
    }
    if (item.status !== "confirmed") {
      throw new SummaryError(502, "invalid_result");
    }
    return {
      id: ids[i],
      status: "confirmed",
      result: reviewedSourceRows(validated(item.result, [ids[i]])),
    };
  });
}
function checkpointSelections(raw: unknown, ids: string[]): SourceOutcome[] {
  const result = validated(raw, ids);
  const sources = result.sources as Record<string, unknown>[];
  const rows = result.rows as Record<string, unknown>[];
  return reviewedCheckpoints(
    ids.map((id, i) => ({
      id,
      status: "confirmed",
      result: {
        version,
        sources: [sources[i]],
        rows: rows.filter((row) => row.source_id === id),
      },
    })),
    ids,
  );
}

// Existing jobs (including 11–20 files) retain their original receipt limit.
function publicSnapshot(raw: unknown) {
  if (
    !record(raw) || typeof raw.id !== "string" || !uuid.test(raw.id) ||
    typeof raw.state !== "string" ||
    !["queued", "running", "needs_review", "complete"].includes(raw.state) ||
    !Number.isInteger(raw.completed) || !Number.isInteger(raw.total) ||
    !Array.isArray(raw.source_ids) ||
    raw.source_ids.some((id) =>
      typeof id !== "string" || !sourceKey.test(id)
    ) ||
    raw.total !== raw.source_ids.length ||
    new Set(raw.source_ids).size !== raw.source_ids.length ||
    Number(raw.completed) < 0 || Number(raw.completed) > Number(raw.total) ||
    raw.source_ids.length < 1 || raw.source_ids.length > 20
  ) throw new SummaryError(503, "unavailable");
  const sourceIds = raw.source_ids;
  const acceptedStates = Array.isArray(raw.source_states) &&
      raw.source_states.length === sourceIds.length &&
      raw.source_states.every((item, i) =>
        record(item) && item.id === sourceIds[i] &&
        ["confirmed", "review", "failed", "pending"].includes(
          String(item.state),
        )
      )
    ? raw.source_states.map(({ id, state }) => ({ id, state }))
    : undefined;
  const result = {
    id: raw.id,
    state: raw.state,
    completed: raw.completed,
    total: raw.total,
    source_ids: raw.source_ids,
    retryable: raw.retryable === true,
    ...(acceptedStates ? { source_states: acceptedStates } : {}),
    ...(raw.state === "needs_review" && raw.retryable === false &&
        raw.block_reason === "daily_quota"
      ? {
        block_reason: "daily_quota",
        can_resume_after_reset: raw.can_resume_after_reset === true,
      }
      : {}),
  };
  if (raw.state !== "complete") return result;
  if (
    !Array.isArray(raw.parts) || raw.parts.length < 1 || raw.parts.length > 5 ||
    raw.completed !== raw.total
  ) {
    return { ...result, state: "needs_review", retryable: false };
  }
  const sources = [], rows = [];
  for (const p of raw.parts) {
    if (
      !record(p) || p.version !== version || !Array.isArray(p.sources) ||
      !Array.isArray(p.rows)
    ) {
      return { ...result, state: "needs_review", retryable: false };
    }
    sources.push(...p.sources);
    rows.push(...p.rows);
  }
  try {
    const verified = {
      ...result,
      result: validated({ version, sources, rows }, raw.source_ids),
    };
    if (
      new TextEncoder().encode(JSON.stringify(verified)).length <= 1_950_000
    ) return verified;
  } catch { /* Invalid aggregate is never presented as a final order. */ }
  return { ...result, state: "needs_review", retryable: false };
}

export function orderJobsRouter(
  config: {
    projectUrl: string;
    publicKey: string;
    serviceKey: string;
    workerKey: string;
    enabled: boolean;
    stagedIntake?: boolean;
    stagedCleanup?: boolean;
    sourceCheckpoints?: boolean;
    sourceCheckpointSchema?: boolean;
  },
  legacy: Runner,
  claimed: Runner,
  send: Send = fetch,
  report503: AvailabilityReporter = reportAvailability,
  reportWorker: (entry: WorkerDenial) => void = (entry) =>
    console.warn(JSON.stringify(entry)),
) {
  // A public URL can receive unauthorized probes. Each reason logs at most
  // once per minute per isolate; no request detail or signed values are kept.
  const lastDenial = new Map<string, number>();
  const deny = (entry: Omit<WorkerDenial, "event">) => {
    const now = performance.now();
    const bucket = entry.reason + ":" + (entry.age_bucket ?? "");
    if (now - (lastDenial.get(bucket) ?? -Infinity) < 60_000) return;
    lastDenial.set(bucket, now);
    try {
      reportWorker({ event: "order_summary_worker_auth_rejected", ...entry });
    } catch { /* no effect on auth */ }
  };
  const sourceSchema = config.sourceCheckpointSchema ??
    config.sourceCheckpoints ?? false;
  const workerConfigured = !!config.serviceKey && config.workerKey.length >= 32;
  const enabled = config.enabled && workerConfigured;
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          ...headers,
          "x-order-summary-ocr": "1",
          ...(enabled ? { "x-order-summary-jobs": "1" } : {}),
          ...(enabled && sourceSchema
            ? {
              "x-order-summary-source-progress": config.sourceCheckpoints
                ? "1"
                : "0",
            }
            : {}),
        },
      });
    }
    const worker = new URL(request.url).searchParams.get("worker") === "1";
    if (!worker && request.headers.get("x-order-summary-job") !== "1") {
      return await legacy(request);
    }
    const startedAt = performance.now();
    let failureStage: Stage = "config";
    let failureReason: Reason = "server";
    let dependency: DependencyDiagnostic | undefined;
    let activeSignal: AbortSignal | undefined;
    const unavailable = (response: Response) =>
      logUnavailable(
        response,
        startedAt,
        worker ? "worker" : "durable",
        failureStage,
        activeSignal?.aborted ? "timeout" : failureReason,
        report503,
        dependency,
      );
    const rpc = async (name: string, body: unknown, signal: AbortSignal) => {
      signal.throwIfAborted();
      let response: Response;
      try {
        response = await send(
          new URL(
            "/rest/v1/rpc/order_summary_job_" + name + "_v1",
            config.projectUrl,
          ),
          {
            method: "POST",
            headers: {
              "content-type": "application/json",
              apikey: config.serviceKey,
              authorization: "Bearer " + config.serviceKey,
            },
            redirect: "error",
            signal,
            body: JSON.stringify(body),
          },
        );
      } catch {
        throw new RpcDependencyError(signal.aborted ? "timeout" : "transport");
      }
      if (!response.ok) {
        throw new RpcDependencyError(
          dependencyReason(response.status),
          await describeDependency(response),
        );
      }
      try {
        return await decode(
          response,
          name === "read_chunk" ? 1_100_000 : scopeLimit + 2_000_000,
          signal,
        );
      } catch {
        throw new RpcDependencyError(signal.aborted ? "timeout" : "server");
      }
    };
    if (request.method !== "POST") return reply(405, { error: "method" });
    if (!enabled && (!worker || !workerConfigured)) {
      if (worker && !workerConfigured) deny({ reason: "not_configured" });
      const response = reply(503, { error: "unavailable" });
      // Disabled-job probes without a caller must not amplify log volume.
      return !worker &&
          /^Bearer [^\s,]{1,8192}$/u.test(
            request.headers.get("authorization") ?? "",
          )
        ? unavailable(response)
        : response;
    }
    try {
      if (worker) {
        const rejection = await workerProofDenial(
          request.headers.get("x-order-summary-tick") ?? "",
          request.headers.get("x-order-summary-worker") ?? "",
          config.workerKey,
        );
        if (rejection) {
          deny(rejection);
          return reply(401, { error: "auth" });
        }
        if (!enabled) return reply(200, { state: "ready_no_intake" });
        // No client request owns this clock tick. A failed/unknown
        // acknowledgment never silently runs the same model call again.
        failureStage = "claim";
        if (config.stagedCleanup ?? config.stagedIntake) {
          try {
            await rpc("cleanup_uploads", {}, AbortSignal.timeout(4_000));
          } catch {
            /* A cleanup dependency failure must not block existing jobs. */
          }
        }
        const lease = await rpc(
          sourceSchema ? "claim_sources" : "claim",
          {},
          AbortSignal.timeout(8_000),
        );
        if (lease === null) return reply(200, { state: "idle" });
        if (
          !record(lease) || typeof lease.job !== "string" ||
          !uuid.test(lease.job) ||
          typeof lease.lease !== "string" || !uuid.test(lease.lease) ||
          typeof lease.ordinal !== "number" || !Number.isInteger(lease.ordinal)
        ) throw new SummaryError(503, "unavailable");
        let output: unknown = null;
        let outcomes: SourceOutcome[] | null = null;
        let expected: string[] = [];
        let contextual = false;
        try {
          const files = await readStagedPacket(
            rpc,
            lease.job,
            lease.ordinal,
            lease.lease,
            lease.packet,
          );
          const ids = files.map((file) => record(file) ? file.id : undefined);
          if (
            !ids.every((id): id is string =>
              typeof id === "string" && sourceKey.test(id)
            )
          ) {
            throw new SummaryError(503, "unavailable");
          }
          expected = ids;
          if (sourceSchema) {
            if (
              !Array.isArray(lease.unresolved) || !lease.unresolved.length ||
              (lease.attempt !== 1 && lease.attempt !== 2) ||
              ids.filter((id) => (lease.unresolved as unknown[]).includes(id))
                  .join(":") !== lease.unresolved.join(":")
            ) {
              throw new SummaryError(503, "unavailable");
            }
            expected = lease.unresolved as string[];
            contextual = config.sourceCheckpoints === true ||
              expected.length < ids.length;
          }
          const task = await claimed(
            new Request("https://order-summary.internal/task", {
              method: "POST",
              headers: { "content-type": "application/json" },
              body: JSON.stringify({
                version,
                files,
                ...(contextual
                  ? {
                    source_targets: expected,
                    ...(lease.attempt === 2 ? { source_retry: true } : {}),
                  }
                  : {}),
              }),
            }),
          );
          if (task.ok) {
            const candidate = await decode(
              task,
              2_000_000,
              AbortSignal.timeout(4_000),
            );
            if (contextual && task.status === 207) {
              outcomes = reviewedCheckpoints(
                record(candidate) ? candidate.source_checkpoints : null,
                expected,
              );
            } else if (contextual && expected.length < ids.length) {
              outcomes = checkpointSelections(candidate, expected);
            } else {
              output = validated(candidate, ids);
            }
          }
        } catch {
          /* never log payload or auto-replay a claimed provider request */
        }
        failureStage = "finish";
        let checkpointComplete = false;
        if (!output && contextual) {
          outcomes ??= expected.map((id) => ({ id, status: "failed" }));
          checkpointComplete = outcomes.every(({ status }) =>
            status === "confirmed"
          );
        }
        const committed = await (outcomes
          ? rpc("finish_sources", {
            job_id: lease.job,
            seq: lease.ordinal,
            lease_id: lease.lease,
            outcomes,
          }, AbortSignal.timeout(6_000))
          : rpc("finish", {
            job_id: lease.job,
            seq: lease.ordinal,
            lease_id: lease.lease,
            output,
          }, AbortSignal.timeout(6_000)));
        return reply(200, {
          state: committed === true
            ? (output || checkpointComplete ? "saved" : "needs_review")
            : "lease_lost",
        });
      }
      const signal = AbortSignal.any([
        request.signal,
        AbortSignal.timeout(25_000),
      ]);
      const authHeader = request.headers.get("authorization") ?? "";
      if (!/^Bearer [^\s,]{1,8192}$/u.test(authHeader)) {
        return reply(401, { error: "auth" });
      }
      activeSignal = signal;
      failureStage = "auth";
      failureReason = "transport";
      const auth = await send(new URL("/auth/v1/user", config.projectUrl), {
        headers: { apikey: config.publicKey, authorization: authHeader },
        redirect: "error",
        signal,
      });
      if (auth.status === 401 || auth.status === 403) {
        return reply(401, { error: "auth" });
      }
      failureReason = dependencyReason(auth.status);
      if (!auth.ok) {
        dependency = await describeDependency(auth);
        throw new SummaryError(503, "unavailable");
      }
      failureReason = "server";
      const user = await decode(auth, 64_000, signal);
      if (
        !record(user) || typeof user.id !== "string" || !uuid.test(user.id) ||
        user.role !== "authenticated" || user.is_anonymous === true
      ) return reply(401, { error: "auth" });
      if (
        request.headers.get("content-type")?.split(";")[0].trim() !==
          "application/json"
      ) {
        return reply(415, { error: "input" });
      }
      failureStage = "unhandled";
      const packet = await decode(request, scopeLimit, signal).catch(
        (error) => {
          if (error instanceof SummaryError) throw error;
          throw new SummaryError(400, "input");
        },
      );
      if (!record(packet) || typeof packet.job_op !== "string") {
        return reply(400, { error: "input" });
      }
      let raw: unknown;
      failureStage = packet.job_op === "start" ? "intake" : "status";
      if (packet.job_op === "start") {
        if (
          Object.keys(packet).length !== 3 || typeof packet.key !== "string" ||
          !uuid.test(packet.key)
        ) {
          return reply(400, { error: "input" });
        }
        const clean = await checkedGroups(packet.groups);
        const digest = await crypto.subtle.digest(
          "SHA-256",
          new TextEncoder().encode(JSON.stringify(clean.groups)),
        );
        signal.throwIfAborted();
        const digestHex = Array.from(
          new Uint8Array(digest),
          (v) => v.toString(16).padStart(2, "0"),
        ).join("");
        raw = config.stagedIntake
          ? await stagedUpload(
            rpc,
            user.id,
            packet.key,
            digestHex,
            clean.sources,
            clean.groups,
            signal,
            (id) => uuid.test(id),
          )
          : await rpc("user", {
            actor: user.id,
            operation: "start",
            client_key: packet.key,
            payload_digest: digestHex,
            ...clean,
          }, signal);
      } else if (
        packet.job_op === "latest" && Object.keys(packet).length === 1
      ) {
        raw = await rpc(
          sourceSchema ? "user_sources" : "user",
          { actor: user.id, operation: "latest" },
          signal,
        );
      } else if (
        ["status", "retry"].includes(packet.job_op) &&
        Object.keys(packet).length === 2 &&
        typeof packet.id === "string" && uuid.test(packet.id)
      ) {
        raw = await rpc(sourceSchema ? "user_sources" : "user", {
          actor: user.id,
          operation: packet.job_op,
          job_id: packet.id,
        }, signal);
      } else return reply(400, { error: "input" });
      if (record(raw) && typeof raw.error === "string") {
        switch (raw.error) {
          case "auth":
            return reply(401, { error: "auth" });
          case "input":
            return reply(400, { error: "input" });
          case "not_found":
            return reply(404, { error: "not_found" });
          case "busy":
            return reply(409, { error: "busy" });
          case "conflict":
            return reply(409, { error: "conflict" });
        }
        throw new SummaryError(503, "unavailable");
      }
      return reply(packet.job_op === "start" ? 202 : 200, publicSnapshot(raw));
    } catch (error) {
      if (error instanceof RpcDependencyError) {
        failureReason = error.reason;
        dependency = error.diagnostic;
      }
      const response = error instanceof SummaryError
        ? reply(error.status, { error: error.code })
        : reply(503, { error: "unavailable" });
      return response.status === 503 ? unavailable(response) : response;
    }
  };
}

// pg_net briefly stores request headers in a DB queue. Only a short-lived
// proof is sent through pg_net; neither the worker key nor service key is.
async function workerProofDenial(
  tick: string,
  proof: string,
  key: string,
): Promise<Omit<WorkerDenial, "event"> | null> {
  if (!/^\d{10}$/.test(tick) || !/^[0-9a-f]{64}$/.test(proof)) {
    return { reason: "missing_or_malformed" };
  }
  const age = Math.floor(Date.now() / 1000) - Number(tick);
  // Preserve the exact acceptance window. Verify bounded near-expiry
  // signatures only to distinguish a real delayed tick from a random probe.
  if (age > 180 || age < -5) {
    return { reason: "expired", age_bucket: "outside_diagnostic_window" };
  }
  const encoder = new TextEncoder();
  const verifier = await crypto.subtle.importKey(
    "raw",
    encoder.encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const authorized = await crypto.subtle.verify(
    "HMAC",
    verifier,
    Uint8Array.from(proof.match(/../g)!, (pair) => parseInt(pair, 16)),
    encoder.encode("order-summary-worker/v1:" + tick),
  );
  if (!authorized) return { reason: "signature_mismatch" };
  return age > 45 ? { reason: "expired", age_bucket: "46_to_180" } : null;
}
