import { summaryHandler } from "./handler.ts";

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

Deno.serve(summaryHandler({
  projectUrl: Deno.env.get("SUPABASE_URL") ?? "",
  publicKey: publicKey(),
  openaiKey: Deno.env.get("OPENAI_API_KEY") ?? "",
}));
