import { readLimited, record } from "./contract.ts";

export type Route = "legacy" | "durable" | "worker";
export type Stage =
  | "config"
  | "auth"
  | "quota"
  | "intake"
  | "status"
  | "claim"
  | "finish"
  | "unhandled";
export type Reason = "timeout" | "denied" | "upstream" | "server" | "transport";
export type DependencyCode =
  | "57014" // cancelled / potential statement timeout
  | "55P03" // lock unavailable
  | "42501" // permission denied
  | "53300" // connection limit
  | "54000" // program limit
  | "PGRST000"
  | "PGRST001"
  | "PGRST002"
  | "PGRST003"
  | "PGRST202";
const codes = new Set<DependencyCode>([
  "57014",
  "55P03",
  "42501",
  "53300",
  "54000",
  "PGRST000",
  "PGRST001",
  "PGRST002",
  "PGRST003",
  "PGRST202",
]);
export type DependencyDiagnostic = {
  http_status: number;
  dependency_code?: DependencyCode;
};
export type AvailabilityEvent = {
  event: "order_summary_unavailable";
  route: Route;
  stage: Stage;
  reason: Reason;
  request_id: string;
  elapsed_ms: number;
  status: 503;
} & Partial<DependencyDiagnostic>;
export type AvailabilityReporter = (event: AvailabilityEvent) => void;
export const reportAvailability: AvailabilityReporter = (event) =>
  console.warn(JSON.stringify(event));
export const dependencyReason = (status: number): Reason =>
  status === 401 || status === 403
    ? "denied"
    : status === 408 || status === 504
    ? "timeout"
    : "upstream";

export async function describeDependency(
  response: Response,
): Promise<DependencyDiagnostic> {
  const diagnostic: DependencyDiagnostic = { http_status: response.status };
  if (
    response.headers.get("content-type")?.split(";")[0] !== "application/json"
  ) {
    return diagnostic;
  }
  try {
    // Bound both stream time and bytes; never record arbitrary upstream values.
    const bytes = await readLimited(
      response.body,
      4096,
      AbortSignal.timeout(200),
    );
    const value: unknown = JSON.parse(new TextDecoder().decode(bytes));
    if (
      record(value) && typeof value.code === "string" &&
      codes.has(value.code as DependencyCode)
    ) {
      diagnostic.dependency_code = value.code as DependencyCode;
    }
  } catch { /* Status remains useful when no safe code is available. */ }
  return diagnostic;
}

export function logUnavailable(
  response: Response,
  start: number,
  route: Route,
  stage: Stage,
  reason: Reason,
  report: AvailabilityReporter,
  dependency?: DependencyDiagnostic,
) {
  const request_id = crypto.randomUUID();
  try {
    report({
      event: "order_summary_unavailable",
      request_id,
      route,
      stage,
      reason,
      elapsed_ms: Math.max(0, Math.round(performance.now() - start)),
      status: 503,
      ...dependency,
    });
  } catch {
    // Observability must not change availability or response behavior.
  }
  response.headers.set("x-order-summary-request-id", request_id);
  return response;
}
