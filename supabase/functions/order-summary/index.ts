import { orderJobsRouter } from "./jobs.ts";
import { summaryHandler, terraComparisonModel } from "./handler.ts";

function publicKey(): string {
  const keys = Deno.env.get("SUPABASE_PUBLISHABLE_KEYS");
  if (!keys) return Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  try {
    const value = JSON.parse(keys)?.default;
    return typeof value === "string" && value.startsWith("sb_publishable_")
      ? value
      : "";
  } catch {
    return "";
  }
}

const base = {
  projectUrl: Deno.env.get("SUPABASE_URL") ?? "",
  publicKey: publicKey(),
  openaiKey: Deno.env.get("OPENAI_API_KEY") ?? "",
};
Deno.serve(orderJobsRouter(
  {
    ...base,
    serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    workerKey: Deno.env.get("ORDER_SUMMARY_JOB_WORKER_KEY") ?? "",
    enabled: Deno.env.get("ORDER_SUMMARY_JOBS_ENABLED") === "1",
    stagedIntake: Deno.env.get("ORDER_SUMMARY_STAGED_INTAKE") !== "0",
    stagedCleanup: true,
    sourceCheckpoints: Deno.env.get("ORDER_SUMMARY_SOURCE_CHECKPOINTS") === "1",
    sourceCheckpointSchema: Deno.env.get("ORDER_SUMMARY_SOURCE_SCHEMA") === "1",
  },
  summaryHandler(base, undefined, undefined, undefined, terraComparisonModel),
  summaryHandler(
    base,
    undefined,
    undefined,
    undefined,
    terraComparisonModel,
    true,
  ),
));
