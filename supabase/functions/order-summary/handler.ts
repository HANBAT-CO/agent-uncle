import {
  type AvailabilityReporter,
  dependencyReason,
  logUnavailable,
  type Reason,
  reportAvailability,
  type Stage,
} from "./availability.ts";
import { photoBoothEvidence } from "./dongdaemun.ts";
import { batchLimit, modelInput } from "./inputs.ts";
import {
  compactPhotoContextSchema,
  compactPhotoInstructions,
  inspectSourceOutcomes,
  instructions,
  InvalidResult,
  PartialSources,
  photoContextInstructions,
  photoContextSchema,
  readLimited,
  record,
  reviewedSourceRows,
  schema,
  sparsePhotoContextSchema,
  sparsePhotoInstructions,
  SummaryError,
  validated,
  validatedCompactPhotoContext,
  validatedPhotoContext,
  validatedSparsePhotoContext,
  version,
} from "./contract.ts";

type Config = { projectUrl: string; publicKey: string; openaiKey: string };
export const model = "gpt-5.4-mini-2026-03-17";
export const terraComparisonModel = "gpt-6.1-terra";
export type OrderSummaryModel = typeof model | typeof terraComparisonModel;
// 사진 여러 장과 긴 구조화 출력은 25초를 넘겨 504가 났다 (2026-12-04 운영).
// Supabase Edge 요청 유휴 한도 150초 안에서 오류 응답을 보낼 여유를 남긴다.
export const defaultDeadlineMs = 120_000;
const headers = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "POST, OPTIONS",
  "access-control-allow-headers":
    "authorization, apikey, content-type, x-client-info",
  "access-control-expose-headers": "server-timing, x-order-summary-request-id",
  "cache-control": "no-store",
  "content-type": "application/json; charset=utf-8",
};
function reply(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers });
}
async function jsonOf(r: Response, max: number, signal?: AbortSignal) {
  return JSON.parse(
    new TextDecoder("utf-8", { fatal: true }).decode(
      await readLimited(r.body, max, signal),
    ),
  );
}

function finalOutputText(output: unknown): string {
  if (!Array.isArray(output)) {
    throw new InvalidResult("response", "output_array", "$.output");
  }
  let final: string | undefined;
  for (const item of output) {
    if (record(item) && item.type === "reasoning") continue;
    if (
      !record(item) || item.type !== "message" || item.role !== "assistant" ||
      !Array.isArray(item.content)
    ) {
      throw new InvalidResult("response", "message_shape", "$.output[]");
    }
    if (item.content.some((p: unknown) => record(p) && p.type === "refusal")) {
      throw new SummaryError(422, "refused");
    }
    if (item.status === "incomplete" || item.status === "in_progress") {
      throw new UpstreamFailure(
        502,
        "incomplete",
        "incomplete",
        "message_" + item.status,
      );
    }
    if (item.status !== "completed") {
      throw new InvalidResult(
        "response",
        "message_status",
        "$.output[].status",
      );
    }
    if (final !== undefined) {
      throw new InvalidResult("response", "ambiguous_final", "$.output");
    }
    if (item.phase === "commentary") {
      if (
        !item.content.length ||
        !item.content.every((p: unknown) =>
          record(p) && p.type === "output_text" && typeof p.text === "string"
        )
      ) {
        throw new InvalidResult(
          "response",
          "content_shape",
          "$.output[].content",
        );
      }
      continue;
    }
    if (item.phase != null && item.phase !== "final_answer") {
      throw new InvalidResult("response", "unknown_phase", "$.output[].phase");
    }
    const [part] = item.content;
    if (
      item.content.length !== 1 || !record(part) ||
      part.type !== "output_text" || typeof part.text !== "string"
    ) {
      throw new InvalidResult(
        "response",
        "content_shape",
        "$.output[].content",
      );
    }
    final = part.text;
  }
  if (final === undefined) {
    throw new InvalidResult("response", "missing_final", "$.output");
  }
  return final;
}

// 진단 로그에는 계약 키·OpenAI 오류 코드처럼 고정된 식별자만 남긴다.
// 원본 파일, 모델 출력 본문, 사용자 정보는 기록하지 않는다.
const label = (value: unknown) =>
  typeof value === "string" && /^[\w.-]{1,64}$/.test(value) ? value : "unknown";
class UpstreamFailure extends SummaryError {
  constructor(
    status: number,
    code: string,
    readonly category: string,
    readonly path: string,
  ) {
    super(status, code);
  }
}
async function upstreamError(r: Response, signal: AbortSignal) {
  try {
    const body = await jsonOf(r, 64_000, signal);
    const error = record(body) && record(body.error) ? body.error : {};
    return label(error.type) + "/" + label(error.code);
  } catch {
    return "unknown/unknown";
  }
}

export type ResultDiagnostic = {
  request_id: string;
  status: number;
  stage: InvalidResult["stage"] | "upstream" | "internal";
  category: string;
  path: string;
  evidence_reason?: string;
  evidence_detail?: InvalidResult["evidenceDetail"];
};

export function summaryHandler(
  config: Config,
  send: (
    url: string | URL,
    options: RequestInit,
  ) => Response | Promise<Response> = fetch,
  deadlineMs = defaultDeadlineMs,
  reportInvalid: (entry: ResultDiagnostic) => void = (entry) =>
    console.warn(JSON.stringify(entry)),
  // Server construction only: never select a model from HTTP headers or body.
  serverModel: OrderSummaryModel = model,
  claimedWorker = false,
  report503: AvailabilityReporter = reportAvailability,
) {
  if (serverModel !== model && serverModel !== terraComparisonModel) {
    throw new TypeError("Unsupported order summary model");
  }
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: { ...headers, "x-order-summary-ocr": "1" },
      });
    }
    if (request.method !== "POST") return reply(405, { error: "method" });
    const startedAt = performance.now();
    let failureStage: Stage = "config";
    let failureReason: Reason = "server";
    const unavailable = (response: Response) =>
      logUnavailable(
        response,
        startedAt,
        claimedWorker ? "worker" : "legacy",
        failureStage,
        failureReason,
        report503,
      );
    const stages = {
      auth: 0,
      input: 0,
      model_ttfb: 0,
      model_body: 0,
      check: 0,
    };
    let calls = 0;
    const checkpoint = (phase: keyof typeof stages, start: number) => {
      stages[phase] += performance.now() - start;
    };
    const timed = (response: Response) => {
      const values = Object.entries(stages).map(([name, ms]) =>
        name + ";dur=" + Math.round(ms)
      );
      response.headers.set(
        "server-timing",
        [
          ...values,
          "total;dur=" + Math.round(performance.now() - startedAt),
          'model_calls;desc="' + calls + '"',
        ].join(", "),
      );
      return response;
    };
    const enoughTimeForRepair = () =>
      deadlineMs - (performance.now() - startedAt) >= 20_000;
    const deadline = AbortSignal.timeout(deadlineMs);
    const signal = AbortSignal.any([deadline, request.signal]);
    let splitExhausted = false;
    try {
      const max = Math.ceil(batchLimit / 3) * 4 + 100000;
      const checkRequest = () => {
        if (
          request.headers.get("content-type")?.split(";")[0].trim() !==
            "application/json"
        ) {
          throw new SummaryError(415, "input");
        }
        if (Number(request.headers.get("content-length")) > max) {
          throw new SummaryError(413, "too_large");
        }
      };
      // Only the authenticated server router can construct a claimed worker handler.
      if (!claimedWorker) {
        const token = /^Bearer ([^\s,]{1,8192})$/i.exec(
          request.headers.get("authorization") ?? "",
        )?.[1];
        if (!token) throw new SummaryError(401, "auth");
        if (!config.projectUrl || !config.publicKey || !config.openaiKey) {
          throw new SummaryError(503, "unavailable");
        }
        const authHeaders = {
          apikey: config.publicKey,
          authorization: "Bearer " + token,
        };
        failureStage = "auth";
        failureReason = "transport";
        const auth = await send(new URL("/auth/v1/user", config.projectUrl), {
          headers: authHeaders,
          redirect: "error",
          signal,
        });
        failureReason = dependencyReason(auth.status);
        if (!auth.ok) {
          throw new SummaryError(
            auth.status === 401 || auth.status === 403 ? 401 : 503,
            auth.status === 401 || auth.status === 403 ? "auth" : "unavailable",
          );
        }
        failureReason = "server";
        const user = await jsonOf(auth, 64_000, signal);
        if (
          !record(user) || typeof user.id !== "string" ||
          !/^[0-9a-f-]{36}$/i.test(user.id) ||
          user.role !== "authenticated" || user.is_anonymous === true
        ) throw new SummaryError(401, "auth");

        checkRequest();
        failureStage = "quota";
        failureReason = "transport";
        const quota = await send(
          new URL("/rest/v1/rpc/order_summary_take_slot_v1", config.projectUrl),
          {
            method: "POST",
            headers: { ...authHeaders, "content-type": "application/json" },
            body: "{}",
            redirect: "error",
            signal,
          },
        );
        failureReason = dependencyReason(quota.status);
        if (!quota.ok) throw new SummaryError(503, "unavailable");
        failureReason = "server";
        const allowed = await jsonOf(quota, 64, signal);
        if (allowed === false) throw new SummaryError(429, "rate_limited");
        if (allowed !== true) throw new SummaryError(503, "unavailable");
      } else {
        if (!config.openaiKey) throw new SummaryError(503, "unavailable");
        checkRequest();
      }

      failureStage = "unhandled";
      failureReason = "server";
      checkpoint("auth", startedAt);
      const inputStarted = performance.now();
      let packet: unknown;
      try {
        packet = JSON.parse(
          new TextDecoder("utf-8", { fatal: true }).decode(
            await readLimited(request.body, max, signal),
          ),
        );
      } catch (e) {
        if (e instanceof SummaryError || signal.aborted) throw e;
        throw new SummaryError(400, "input");
      }
      if (!record(packet) || packet.version !== version) {
        throw new SummaryError(409, "version_mismatch");
      }
      const sourceMode = claimedWorker && Array.isArray(packet.source_targets);
      const finalSourcePass = sourceMode && packet.source_retry === true;
      if (
        Object.keys(packet).length !==
          (finalSourcePass ? 4 : sourceMode ? 3 : 2)
      ) {
        throw new SummaryError(400, "input");
      }
      const { ids: allIds, content: modelContent, ocr, textIds } =
        await modelInput(packet.files);
      const selected: unknown[] = sourceMode
        ? packet.source_targets as unknown[]
        : allIds;
      if (
        !selected.length || !selected.every((id): id is string =>
          typeof id === "string"
        ) ||
        allIds.filter((id) => selected.includes(id)).join(":") !==
          selected.join(":")
      ) {
        throw new SummaryError(400, "input");
      }
      const ids = selected;
      const selective = ids.length !== allIds.length;
      checkpoint("input", inputStarted);
      const photoIds = new Set(
        allIds.filter((id, i) =>
          ids.includes(id) && modelContent[i * 2 + 1].type === "input_image"
        ),
      );
      const extract = async (
        ids: string[],
        content: typeof modelContent,
        requestSignal = signal,
        repairGroups = false,
        verifyOcr = false,
        contextFormat: "regular" | "compact" | "sparse" = "regular",
        repairSources: readonly string[] = [],
      ) => {
        requestSignal.throwIfAborted();
        const photoContext = ids.some((id) => photoIds.has(id));
        const modelStarted = performance.now();
        calls++;
        const upstream = await Promise.resolve(
          send("https://api.openai.com/v1/responses", {
            method: "POST",
            redirect: "error",
            signal: requestSignal,
            headers: {
              "content-type": "application/json",
              authorization: "Bearer " + config.openaiKey,
            },
            body: JSON.stringify({
              model: serverModel,
              ...(serverModel === terraComparisonModel
                ? { reasoning: { effort: "low" } }
                : {}),
              store: false,
              instructions: (repairGroups
                ? instructions +
                  "\n\n## 주소 재판독\n원본 이미지를 다시 읽어 각 시장·점포 주소의 직접 근거를 각각 한 행으로 기록한다. 이전 묶음 결과를 사용하지 않는다. 주소마다 근거 위치와 해당 거래만 기록한다. 분리된 상가·호수 목록을 순서로 맞추거나 같은 단가·수량을 복제하지 않는다. 대응이 안 되는 주소의 시장은 null로 두고 합치지 않는다."
                : instructions) +
                (verifyOcr
                  ? "\n\n## 주소 후보 추가 대조\n이 파일의 위치별 로컬 주소 후보를 원본 이미지에서 다시 확인한다. 후보만으로 행을 만들거나 수량을 추정하지 않는다. 원본으로 확인한 주소만 행에 기록한다."
                  : "") +
                (photoContext ? photoContextInstructions : "") +
                (photoContext && contextFormat !== "regular"
                  ? contextFormat === "sparse"
                    ? sparsePhotoInstructions
                    : compactPhotoInstructions
                  : "") +
                (selective
                  ? "\n\n## 검토할 원본만 응답\n" +
                    "출력할 원본 ID는 정확히 " + JSON.stringify(ids) +
                    " 이다. 다른 이미지들은 순서와 후속 요청 확인을 위한 읽기 전용 근거다. 그 이미지의 행·메시지·소매처를 새 원본으로 옮기거나 출력하지 않는다."
                  : "") +
                (repairSources.length
                  ? "\n\n## 실패 원본 집중 재판독\n" +
                    "다시 자세히 볼 원본 ID: " + JSON.stringify(repairSources) +
                    ". 원본 크기대로 화면 전체를 확인한다. 시장·호실·업무 근거 줄의 실제 ID를 같은 사진과 말풍선에서 정확히 연결한다. " +
                    "어떤 사진도 생략하지 않고 원래 묶음과 순서를 유지한다. 다른 사진의 제목이나 표 구조를 복사하지 않는다. " +
                    "가림·흐림으로 확인이 불가능하면 unknown으로 남기고 업무가 없다고 단정하지 않는다."
                  : ""),
              input: [{ role: "user", content }],
              max_output_tokens: 12000,
              text: {
                format: {
                  type: "json_schema",
                  name: photoContext
                    ? contextFormat === "sparse"
                      ? "order_summary_photo_sparse_v1"
                      : contextFormat === "compact"
                      ? "order_summary_photo_compact_v1"
                      : "order_summary_photo_context_v1"
                    : "order_summary_v1",
                  strict: true,
                  schema: photoContext
                    ? contextFormat === "sparse"
                      ? sparsePhotoContextSchema
                      : contextFormat === "compact"
                      ? compactPhotoContextSchema
                      : photoContextSchema
                    : schema,
                },
              },
            }),
          }),
        ).finally(() => checkpoint("model_ttfb", modelStarted));
        const bodyStarted = performance.now();
        if (!upstream.ok) {
          const detail = await upstreamError(upstream, requestSignal);
          const category = "http_" + upstream.status;
          throw upstream.status === 429
            ? new UpstreamFailure(429, "rate_limited", category, detail)
            : new UpstreamFailure(502, "upstream", category, detail);
        }
        let raw;
        try {
          raw = await jsonOf(upstream, 2_000_000, requestSignal);
        } catch {
          throw new InvalidResult("response", "envelope_decode", "$");
        } finally {
          checkpoint("model_body", bodyStarted);
        }
        const checking = performance.now();
        if (
          !record(raw) || raw.status !== "completed" || raw.error ||
          raw.incomplete_details
        ) {
          const reason = record(raw) && record(raw.incomplete_details)
            ? raw.incomplete_details.reason
            : record(raw) && record(raw.error)
            ? raw.error.code
            : record(raw)
            ? raw.status
            : undefined;
          throw new UpstreamFailure(
            502,
            "incomplete",
            "incomplete",
            label(reason),
          );
        }
        const text = finalOutputText(raw.output);
        let result;
        try {
          result = JSON.parse(text);
        } catch {
          throw new InvalidResult(
            "response",
            "invalid_json",
            "$.output[].content[].text",
          );
        }
        if (record(result) && result.version !== version) {
          throw new SummaryError(502, "version_mismatch");
        }
        try {
          const verified = photoContext
            ? contextFormat === "sparse"
              ? validatedSparsePhotoContext(result, ids, photoIds, textIds)
              : contextFormat === "compact"
              ? validatedCompactPhotoContext(result, ids, photoIds, textIds)
              : validatedPhotoContext(result, ids, photoIds, textIds)
            : validated(result, ids, textIds);
          return selective ? reviewedSourceRows(verified) : verified;
        } catch (error) {
          if (
            sourceMode && error instanceof InvalidResult &&
            ((error.stage === "domain" &&
              ["message_evidence", "source_unverified"].includes(
                error.category,
              )) ||
              (contextFormat === "sparse" && error.stage === "schema" &&
                error.category === "string_bounds" &&
                error.path === "$.rows[].r[].r"))
          ) {
            const outcomes = inspectSourceOutcomes(
              result,
              ids,
              photoIds,
              contextFormat,
              textIds,
            );
            if (outcomes?.some((item) => item.status === "confirmed")) {
              throw new PartialSources(outcomes);
            }
          }
          throw error;
        } finally {
          checkpoint("check", checking);
        }
      };

      const truncated = (error: unknown) =>
        error instanceof UpstreamFailure && error.code === "incomplete" &&
        error.path === "max_output_tokens";
      let result;
      try {
        result = await extract(
          ids,
          modelContent,
          signal,
          false,
          false,
          claimedWorker ? "compact" : "regular",
        );
      } catch (error) {
        if (selective || finalSourcePass) throw error;
        // All children remain under the original authenticated request, quota
        // slot and deadline. No recursion or retry for rate limits, refusals,
        // incompatible versions, or failure to decode the provider envelope.
        const repairable = (error instanceof InvalidResult &&
          (error.stage === "domain" ||
            (error.stage === "schema" &&
              error.category !== "unsupported_keyword") ||
            (error.stage === "response" &&
              error.category === "invalid_json"))) ||
          (error instanceof UpstreamFailure && error.code === "incomplete" &&
            error.path === "max_output_tokens");
        if (
          repairable && calls > 0 && !enoughTimeForRepair() && !signal.aborted
        ) {
          splitExhausted = true;
          throw error;
        }
        const maxTokens = truncated(error);
        const evidenceFailure = error instanceof InvalidResult &&
          (error.category === "message_evidence" ||
            error.category === "source_unverified");
        if (
          (evidenceFailure || (maxTokens && ids.length === 1)) &&
          photoIds.size > 0 && !signal.aborted
        ) {
          // Same cohort and original images. Never splice JSON fragments from
          // truncated output or treat an invalid evidence pointer as a row.
          splitExhausted = true;
          result = await extract(
            ids,
            modelContent,
            signal,
            false,
            false,
            claimedWorker ? "sparse" : "compact",
            error instanceof InvalidResult
              ? (error.repairSources ?? []).filter((id) => photoIds.has(id))
              : [],
          );
        } else if (
          error instanceof InvalidResult &&
          error.category === "grouped_stalls" && !signal.aborted
        ) {
          splitExhausted = true;
          result = await extract(ids, modelContent, signal, true);
          if (error.grouped) {
            const { sourceId, minRows, booths } = error.grouped;
            const recovered = (result.rows as Record<string, unknown>[])
              .filter((row) => row.source_id === sourceId);
            const remaining = recovered.flatMap((row) =>
              typeof row.address === "string"
                ? photoBoothEvidence(row.address)
                : []
            );
            const intact = booths.every((booth) => {
              const index = remaining.indexOf(booth);
              if (index < 0) return false;
              remaining.splice(index, 1);
              return true;
            });
            if (recovered.length < minRows || !intact) {
              throw new InvalidResult(
                "domain",
                "group_repair_coverage",
                "$.rows",
              );
            }
          }
        } else {
          if (
            !repairable || ids.length < 2 || ids.length > 4 || signal.aborted
          ) {
            throw error;
          }
          // Signal an attempted, exhausted split so the client does not repeat it.
          splitExhausted = true;
          const middle = Math.ceil(ids.length / 2);
          // Both smaller calls share the original edge deadline. If either
          // fails, abort its sibling and never expose a partial response.
          const siblingAbort = new AbortController();
          const splitSignal = AbortSignal.any([signal, siblingAbort.signal]);
          let left, right;
          const extractChild = async (
            childIds: string[],
            childContent: typeof modelContent,
          ) => {
            try {
              return await extract(
                childIds,
                childContent,
                splitSignal,
                false,
                false,
                claimedWorker ? "sparse" : maxTokens ? "compact" : "regular",
              );
            } catch (failure) {
              if (
                !claimedWorker || !truncated(failure) ||
                childIds.length !== 2 ||
                splitSignal.aborted || !enoughTimeForRepair() || calls > 3
              ) {
                throw failure;
              }
              // At most one of the two children can reserve two extra calls.
              // A separately truncated sibling cannot become partial success.
              const [first, second] = await Promise.all([
                extract(
                  childIds.slice(0, 1),
                  childContent.slice(0, 2),
                  splitSignal,
                  false,
                  false,
                  "sparse",
                ),
                extract(
                  childIds.slice(1, 2),
                  childContent.slice(2),
                  splitSignal,
                  false,
                  false,
                  "sparse",
                ),
              ]);
              return {
                sources: [
                  ...first.sources as unknown[],
                  ...second.sources as unknown[],
                ],
                rows: [...first.rows as unknown[], ...second.rows as unknown[]],
              };
            }
          };
          try {
            [left, right] = await Promise.all([
              extractChild(
                ids.slice(0, middle),
                modelContent.slice(0, middle * 2),
              ),
              extractChild(ids.slice(middle), modelContent.slice(middle * 2)),
            ]);
          } catch (error) {
            siblingAbort.abort();
            throw error;
          }
          result = validated({
            version,
            sources: [
              ...left.sources as unknown[],
              ...right.sources as unknown[],
            ],
            rows: [
              ...left.rows as Record<string, unknown>[],
              ...right.rows as Record<string, unknown>[],
            ].map((row) => {
              // A split cannot confirm a follow-up in the other half. Protect
              // chat re-reads from a new purchase until the original is checked.
              if (
                row.kind === "order" && typeof row.location === "string" &&
                row.location.includes("말풍선 ") &&
                row.location.includes(" · 행 ")
              ) {
                return {
                  ...row,
                  review: [...row.review as unknown[], {
                    field: "kind",
                    reason: "주소별 업무 확인 필요",
                  }],
                };
              }
              return row;
            }),
          }, ids);
        }
      }
      // OCR is a side channel, never the authority. Only distinct positions
      // from this same image corroborated by at least two exact booth matches
      // justify one optional re-read. Keep the initial result if uncertain.
      if (!splitExhausted && ocr.size && !signal.aborted) {
        const rows = result.rows as Record<string, unknown>[];
        const sources = result.sources as { id: string; notes: string[] }[];
        const tokens = (all: Record<string, unknown>[], id: string) =>
          all.filter((row) => row.source_id === id)
            .flatMap((row) =>
              typeof row.address === "string"
                ? photoBoothEvidence(row.address)
                : []
            );
        const suspects = ids.filter((id) => {
          const candidates = new Set(ocr.get(id)?.map((hint) => hint.address));
          const current = new Set(tokens(rows, id));
          const confirmed = [...candidates].filter((token) =>
            current.has(token)
          );
          return confirmed.length >= 2 &&
            confirmed.length * 2 >= candidates.size &&
            confirmed.length < candidates.size;
        });
        if (suspects.length) {
          // Optional short independent budget: don't sink the original
          // successful extraction while waiting for a speculative second read.
          const verify = AbortSignal.any([signal, AbortSignal.timeout(12_000)]);
          let verified: Record<string, unknown>[] = [];
          if (deadlineMs - (performance.now() - startedAt) > 13_000) {
            try {
              const read = await extract(
                suspects,
                suspects.flatMap((id) => {
                  const offset = ids.indexOf(id) * 2;
                  return modelContent.slice(offset, offset + 2);
                }),
                verify,
                false,
                true,
              );
              verified = read.rows as Record<string, unknown>[];
            } catch {
              // Keep original results; uncertainty is reported below.
            }
          }
          const finalRows = ids.flatMap((id) => {
            const original = rows.filter((r) => r.source_id === id);
            if (!suspects.includes(id)) return original;
            const updated = verified.filter((r) => r.source_id === id);
            const before = tokens(original, id);
            const after = tokens(updated, id);
            const candidates = new Set(ocr.get(id)?.map((h) => h.address));
            const count = (values: string[]) =>
              new Set(values.filter((v) => candidates.has(v))).size;
            // A second reading does not override prior structured rows. Add
            // only a new corroborated booth with no commercial data or intent
            // inferred from OCR, and only when every prior booth remains.
            const additions: Record<string, unknown>[] = [];
            if (
              count(after) > count(before) &&
              before.every((v) => after.includes(v))
            ) {
              for (const row of updated) {
                const [candidate] = typeof row.address === "string"
                  ? photoBoothEvidence(row.address)
                  : [];
                if (
                  !candidate || !candidates.has(candidate) ||
                  before.includes(candidate) ||
                  after.filter((value) => value === candidate).length !== 1 ||
                  ocr.get(id)?.filter((hint) => hint.address === candidate)
                      .length !== 1
                ) continue;
                // The two passes agree on a distinct booth, not the new
                // transaction itself. Add a review-only address, never an
                // executable order or new quantity/price.
                const hidden = [
                  "product",
                  "color",
                  "size",
                  "unit_price",
                  "amount",
                  "quantity",
                  "kind",
                ];
                const review =
                  (row.review as { field: string; reason: string }[])
                    .filter(({ field }) => !hidden.includes(field));
                additions.push({
                  ...row,
                  product: null,
                  color: null,
                  size: null,
                  unit_price: null,
                  amount: null,
                  quantity: null,
                  kind: null,
                  review: [
                    ...review,
                    ...hidden.map((field) => ({
                      field,
                      reason: field === "kind"
                        ? "주소별 업무 확인 필요"
                        : "원본에서 확인되지 않음",
                    })),
                  ],
                });
              }
            }
            const accepted = original.length + additions.length <= 1000;
            const combined = accepted ? [...original, ...additions] : original;
            if (count(tokens(combined, id)) < candidates.size) {
              sources.find((s) => s.id === id)?.notes.push(
                "사진의 일부 주소는 원본 대조가 필요함",
              );
            }
            return combined;
          });
          if (finalRows.length <= 1000) result.rows = finalRows;
        }
      }
      signal.throwIfAborted();
      return timed(reply(200, result));
    } catch (e) {
      if (claimedWorker && e instanceof PartialSources && !signal.aborted) {
        return timed(reply(207, { source_checkpoints: e.outcomes }));
      }
      if (signal.aborted) {
        return timed(reply(504, {
          error: "timeout",
          ...(calls > 0 ? { deadline_spent: true } : {}),
          ...(splitExhausted ? { split_exhausted: true } : {}),
        }));
      }
      const diagnosed = (
        status: number,
        body: unknown,
        entry: Omit<ResultDiagnostic, "request_id" | "status">,
      ) => {
        const requestId = crypto.randomUUID();
        reportInvalid({ request_id: requestId, status, ...entry });
        const response = reply(status, body);
        response.headers.set("x-order-summary-request-id", requestId);
        return timed(response);
      };
      if (e instanceof InvalidResult) {
        return diagnosed(e.status, {
          error: e.code,
          ...(splitExhausted ? { split_exhausted: true } : {}),
        }, {
          stage: e.stage,
          category: e.category,
          path: e.path,
          ...(e.evidenceReason ? { evidence_reason: e.evidenceReason } : {}),
          ...(e.evidenceDetail ? { evidence_detail: e.evidenceDetail } : {}),
        });
      }
      if (e instanceof UpstreamFailure) {
        return diagnosed(e.status, {
          error: e.code,
          ...(splitExhausted ? { split_exhausted: true } : {}),
        }, {
          stage: "upstream",
          category: e.category,
          path: e.path,
        });
      }
      if (e instanceof SummaryError) {
        const response = reply(e.status, {
          error: e.code,
          ...(e.source ? { source: e.source } : {}),
        });
        return e.status === 503 ? unavailable(response) : response;
      }
      return timed(unavailable(reply(503, { error: "unavailable" })));
    }
  };
}
