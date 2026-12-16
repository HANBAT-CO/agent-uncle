// Run from repo root after changing source contract assets:
// deno run --allow-read=supabase/functions/order-summary/contract/v1 --allow-write=supabase/functions/order-summary/contract_assets.ts tool/order_ocr/sync_contract_assets.ts
const base = new URL(
  "../../supabase/functions/order-summary/",
  import.meta.url,
);
const extraction = await Deno.readTextFile(
  new URL("contract/v1/extraction.md", base),
);
const schema = JSON.parse(
  await Deno.readTextFile(new URL("contract/v1/result.schema.json", base)),
);
await Deno.writeTextFile(
  new URL("contract_assets.ts", base),
  "// Generated from contract/v1/extraction.md and result.schema.json.\n" +
    "// Keep bundled Edge startup independent of filesystem/static asset mounts.\n" +
    "export const extraction = " + JSON.stringify(extraction) + ";\n" +
    "export const resultSchema = " + JSON.stringify(schema, null, 2) + ";\n",
);
