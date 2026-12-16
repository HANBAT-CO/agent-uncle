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
export type AvailabilityEvent = {
  event: "order_summary_unavailable";
  route: Route;
  stage: Stage;
  reason: Reason;
  request_id: string;
  elapsed_ms: number;
  status: 503;
};
export type AvailabilityReporter = (event: AvailabilityEvent) => void;
export const reportAvailability: AvailabilityReporter = (event) =>
  console.warn(JSON.stringify(event));
export const dependencyReason = (status: number): Reason =>
  status === 401 || status === 403 ? "denied" : "upstream";

export function logUnavailable(
  response: Response,
  start: number,
  route: Route,
  stage: Stage,
  reason: Reason,
  report: AvailabilityReporter,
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
    });
  } catch {
    // Observability must not change availability or response behavior.
  }
  response.headers.set("x-order-summary-request-id", request_id);
  return response;
}
