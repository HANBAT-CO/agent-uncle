// Comparison is deliberately absent from index.ts and from production routes.
// The caller must supply a provider transport; importing this file performs
// no network calls, reads no keys, and accepts no files from HTTP clients.
import { version } from "./contract.ts";
import {
  defaultDeadlineMs,
  model,
  type OrderSummaryModel,
  summaryHandler,
  terraComparisonModel,
} from "./handler.ts";
import { Buffer } from "node:buffer";

const fixtureRoot = new URL("../../../test/fixtures/", import.meta.url);
type ComparableRow = {
  source_id: string;
  product: string | null;
  color: string | null;
  size: string | null;
  quantity: number | null;
  unit_price: number | null;
};

const keyText = (text: string | null) =>
  text === null ? null : text.normalize("NFC").trim().replace(/\s+/g, " ");
const identity = (row: ComparableRow) =>
  JSON.stringify([
    row.source_id,
    keyText(row.product),
    keyText(row.color),
    keyText(row.size),
  ]);

function frequencies(
  rows: ComparableRow[],
  value: (r: ComparableRow) => string,
) {
  const counts = new Map<string, number>();
  for (const row of rows) {
    const k = value(row);
    counts.set(k, (counts.get(k) ?? 0) + 1);
  }
  return counts;
}

function shared(
  expected: ComparableRow[],
  actual: ComparableRow[],
  value: (r: ComparableRow) => string,
) {
  const counts = frequencies(actual, value);
  return [...frequencies(expected, value)].reduce(
    (n, [key, times]) => n + Math.min(times, counts.get(key) ?? 0),
    0,
  );
}

/** Compare multisets, not stable model phrasing of location or output order.
 * Exact pair score catches quantity/price swaps hidden by marginal scores.
 * Null is a value, not zero. No observations are deduplicated.
 */
export function compareRows(
  expected: ComparableRow[],
  actual: ComparableRow[],
) {
  const observedIdentity = shared(expected, actual, identity);
  const byField = (field: "quantity" | "unit_price") =>
    shared(
      expected,
      actual,
      (row) => JSON.stringify([identity(row), row[field]]),
    );
  const quantityExact = byField("quantity");
  const unitPriceExact = byField("unit_price");
  const jointExact = shared(
    expected,
    actual,
    (row) => JSON.stringify([identity(row), row.quantity, row.unit_price]),
  );
  return {
    expected: expected.length,
    observed: actual.length,
    missing: expected.length - observedIdentity,
    unexpected: actual.length - observedIdentity,
    quantityExact,
    unitPriceExact,
    jointExact,
    quantityMismatch: observedIdentity - quantityExact,
    unitPriceMismatch: observedIdentity - unitPriceExact,
    jointMismatch: observedIdentity - jointExact,
  };
}

async function fixedFixtures() {
  const clearId = "synthetic-clear", denseId = "synthetic-dense";
  const sizes = [
    [clearId, "synthetic-order.png"],
    [denseId, "synthetic-dense-order.png"],
  ] as const;
  const files = await Promise.all(sizes.map(async ([id, path]) => ({
    id,
    mime: "image/png",
    data: Buffer.from(await Deno.readFile(new URL(path, fixtureRoot))).toString(
      "base64",
    ),
  })));
  const clear: ComparableRow = {
    source_id: clearId,
    product: "합성셔츠",
    color: "파랑",
    size: "중간",
    quantity: 2,
    unit_price: 1000,
  };
  const dense: ComparableRow[] = Array.from({ length: 26 }, (_, j) => {
    const i = j + 1;
    return {
      source_id: denseId,
      product: "합성품목-" + String(i).padStart(2, "0"),
      color: i % 2 === 0 ? "파랑" : "회색",
      size: i % 3 === 0 ? "큼" : "중간",
      quantity: i === 11 ? null : i % 5 + 1,
      unit_price: i === 9 ? null : 700 + i * 50,
    };
  });
  return { files, expected: [clear, ...dense] };
}

type Provider = (
  model: OrderSummaryModel,
  init: RequestInit,
) => Response | Promise<Response>;

export async function compareSyntheticOrderModels(provider: Provider) {
  const { files, expected } = await fixedFixtures();
  const outcomes = [];
  for (const profile of [model, terraComparisonModel] as const) {
    let providerCalls = 0;
    const handler = summaryHandler(
      {
        projectUrl: "https://comparison.invalid",
        publicKey: "fixture-public",
        openaiKey: "fixture-no-secret",
      },
      (url, init) => {
        switch (String(url)) {
          case "https://comparison.invalid/auth/v1/user":
            return Response.json({
              id: "11111111-1111-4111-8111-111111111111",
              role: "authenticated",
              is_anonymous: false,
            });
          case "https://comparison.invalid/rest/v1/rpc/order_summary_take_slot_v1":
            return Response.json(true);
          case "https://api.openai.com/v1/responses":
            providerCalls++;
            return provider(profile, init);
          default:
            throw new TypeError("Unexpected comparison destination");
        }
      },
      defaultDeadlineMs,
      () => {},
      profile,
    );
    const response = await handler(
      new Request(
        "https://comparison.invalid/functions/v1/order-summary",
        {
          method: "POST",
          headers: {
            "content-type": "application/json",
            authorization: "Bearer fixture-no-session",
          },
          body: JSON.stringify({ version, files }),
        },
      ),
    );
    if (!response.ok) {
      // Invalid/failed output is never scored as zero omissions or success.
      outcomes.push({
        profile,
        providerCalls,
        status: response.status,
        score: null,
      });
      continue;
    }
    const body = await response.json() as { rows: ComparableRow[] };
    outcomes.push({
      profile,
      providerCalls,
      status: response.status,
      score: compareRows(expected, body.rows),
    });
  }
  return outcomes;
}
