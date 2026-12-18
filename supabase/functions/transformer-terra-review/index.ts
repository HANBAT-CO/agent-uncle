import { terraReviewHandler } from "./handler.ts";

const get = (key: string) => Deno.env.get(key) ?? "";
Deno.serve(terraReviewHandler({
  enabled: get("TRANSFORMER_TERRA_REVIEW_ENABLED") === "true",
  projectUrl: get("SUPABASE_URL"),
  publicKey: get("SUPABASE_ANON_KEY"),
  serviceKey: get("SUPABASE_SERVICE_ROLE_KEY"),
  openaiKey: get("TRANSFORMER_TERRA_REVIEW_OPENAI_KEY"),
  operatorId: get("TRANSFORMER_TERRA_REVIEW_OPERATOR_ID"),
  runId: get("TRANSFORMER_TERRA_REVIEW_RUN_ID"),
  receiptKey: get("TRANSFORMER_TERRA_REVIEW_RECEIPT_KEY"),
}));
