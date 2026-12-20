// 서버의 상가 사전과 같은 항목을 Dart 상수로 내보낸다. 실행 방법은 README 참고.
import {
  orderMarketAliases,
  orderMarketKey,
  orderReviewAliases,
  retailMarkets,
} from "../../supabase/functions/order-summary/market_catalog.ts";

for (const key of Object.keys(orderReviewAliases)) {
  if (key !== orderMarketKey(key)) {
    throw new Error("검토용 별칭은 정규화한 키로 입력하세요. " + key);
  }
}
const output = new URL(
  "../../lib/features/order_summary/market_catalog_data.dart",
  import.meta.url,
);
const quoted = (s: string) => JSON.stringify(s).replaceAll("$", "\\$");
function dartMap(name: string, map: Record<string, readonly string[]>) {
  const entries = Object.entries(map).map(([key, names]) =>
    "  " + quoted(key) + ": [" + names.map(quoted).join(", ") + "],"
  );
  return "const " + name + " = <String, List<String>>{\n" + entries.join("\n") +
    "\n};\n";
}
const source = [
  "// tool/order_ocr/sync_market_catalog.ts에서 생성. market_catalog.ts에서 수정하세요.",
  "// dart format off",
  dartMap("orderMarketAliases", orderMarketAliases),
  dartMap("orderReviewAliases", orderReviewAliases),
  "const retailMarkets = <String>{\n" +
  retailMarkets.map((name) => "  " + quoted(name) + ",").join("\n") + "\n};\n",
].join("\n");

if (Deno.args.includes("--check")) {
  if (await Deno.readTextFile(output) !== source) {
    throw new Error(
      "상가 사전이 달라졌습니다. sync_market_catalog.ts를 실행하세요.",
    );
  }
} else {
  await Deno.writeTextFile(output, source);
}
