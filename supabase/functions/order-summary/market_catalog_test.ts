import assert from "node:assert/strict";
import {
  orderMarketAliases,
  orderReviewAliases,
  resolveOrderMarket,
  retailMarkets,
} from "./market_catalog.ts";
import {
  normalizePhotoShopAddress,
  resolvePhotoMarket,
  splitCompactPhotoAddress,
} from "./dongdaemun.ts";
import { validatedPhotoContext, version } from "./contract.ts";

Deno.test("모든 상가 표기가 하나의 주소와 연결되고 모호한 별칭은 보류된다", () => {
  assert.equal(Object.keys(orderMarketAliases).length, 37);
  for (const [market, names] of Object.entries(orderMarketAliases)) {
    for (const name of [market, ...names]) {
      assert.equal(resolvePhotoMarket(name, "2층 K07"), market, name);
      assert.equal(resolvePhotoMarket(name, null), null);
      assert.equal(resolvePhotoMarket(name, "11."), null);
      const pair = splitCompactPhotoAddress(name + " 2층 K07");
      assert.equal(pair?.address, "2층 K07호", name);
      assert.equal(pair?.token, name);
    }
  }
  for (const key of Object.keys(orderReviewAliases)) {
    assert.equal(resolvePhotoMarket(key, "2층 K07"), null);
    assert.equal(splitCompactPhotoAddress(key + " 2층 K07"), null);
  }
  for (const key of ["청", "뉴", "아", "제", "광"]) {
    assert.equal(resolveOrderMarket(key, false), null);
    assert.equal(resolvePhotoMarket(key, "307호"), null);
  }
});

Deno.test("약칭·건물명·붙여 쓴 층수에서도 건물과 호수는 독립적으로 해석한다", () => {
  for (
    const [alias, market] of [
      ["뉴", "누죤"],
      ["뉴존", "누죤"],
      ["동원", "동원프라자"],
      ["두타", "두타몰"],
      ["ＡｐＭ", "APM"],
      ["apM 럭스", "APM LUXE"],
      ["나인플러스", "APM LUXE"],
      ["에이피엠 플레이스", "APM PLACE"],
      ["헬로apM", "헬로에이피엠"],
      ["NPH(남평화)", "남평화"],
      ["청 평 화 시 장", "청평화"],
    ]
  ) {
    assert.equal(resolvePhotoMarket(alias, "3F D09"), market);
  }
  assert.equal(normalizePhotoShopAddress("3F D09"), "3층 D09호");
  assert.equal(normalizePhotoShopAddress("B1F F09"), "지하1층 F09호");
  assert.equal(normalizePhotoShopAddress("3F09"), "3층 F09호");
  assert.equal(normalizePhotoShopAddress("3층 F09"), "3층 F09호");
  assert.equal(resolvePhotoMarket("뉴상품", "2층 가48"), null);
  assert.equal(resolvePhotoMarket("청님", "2층 D09"), null);
  assert.equal(resolvePhotoMarket("APM\nLUXE", "2층 D09"), null);
});

type Row = {
  market: string | null;
  address: string | null;
  vendor: string | null;
  review: { field: string; reason: string }[];
};

function chat(
  text: string,
  details: Record<string, unknown> = {},
  headers: string[] = [],
): Row {
  const line = "last";
  const message = {
    id: "m",
    source_id: "chat",
    time: null,
    retailer: null,
    retailer_line: null,
    actor_role: "retailer",
    kind: "work",
    lines: [
      ...headers.map((text, i) => ({ id: "h" + i, text })),
      { id: line, text },
    ],
    targets: [{
      id: "e",
      line,
      market_line: line,
      market_alias: "뉴",
      booth: "2층 K07",
      wholesaler: null,
      intent: "visit",
      intent_line: line,
      effect: "instruction",
      prior_source: null,
      prior_message: null,
      prior_event: null,
      product: null,
      color: null,
      size: null,
      qty: null,
      price: null,
      amount: null,
      ...details,
    }],
  };
  const result = validatedPhotoContext(
    {
      version,
      sources: [{ id: "chat", layout: "chat", notes: [] }],
      messages: [message],
      rows: [],
    },
    ["chat"],
    new Set(["chat"]),
  );
  const rows = result.rows as Row[];
  assert.equal(rows.length, 1);
  assert(!("messages" in result));
  return rows[0];
}

Deno.test("직접 근거가 다른 상가나 중간에 바뀐 상가 머리말은 보류한다", () => {
  const line = "뉴 2층 K07 드루와";
  assert.equal(chat(line, { market_alias: "누죤" }).market, "누죤");
  assert.equal(chat(line, { market_alias: "디오트" }).market, null);
  assert.equal(
    chat("디 2층 K07 드루와", { market_alias: "디오트" }).market,
    null,
  );
  const header = { market_line: "h0" };
  assert.equal(chat("2층 K07", header, ["뉴"]).market, "누죤");
  assert.equal(chat("2층 K07", header, ["뉴", "[디오트]"]).market, null);
  assert.equal(chat("동원 2층 K07", header, ["뉴"]).market, null);
  assert.equal(
    chat("팀204 2층 K07", { market_alias: "팀204" }).market,
    "팀204",
  );
});

Deno.test("주소 뒤의 누락 상호는 검토 후보로만 복구한다", () => {
  for (const name of ["드루와", "삼촌이네", "에서온"]) {
    const found = chat("뉴 2층 K07호 " + name + " 감사합니다!");
    assert.equal(found.vendor, name);
    assert(found.review.some(({ field }) => field === "vendor"));
    const explicit = chat("뉴 2층 K07 " + name + " 감사합니다", {
      wholesaler: name + " 감사합니다",
    });
    assert.equal(explicit.vendor, name);
  }
  const greeting = chat("뉴 2층 K07 드루와 감사합니다", {
    wholesaler: "감사합니다",
  });
  assert.equal(greeting.vendor, "드루와");
  assert.equal(chat("뉴 2층 K07 니트", { product: "니트" }).vendor, null);
  assert.equal(chat("뉴 2층 K07 11.").vendor, null);
});

Deno.test("요청·조사·인사와 상가 자체를 상호로 오인하지 않는다", () => {
  for (
    const [text, candidate] of [
      ["뉴 2층 K07에서 픽업", "에서"],
      ["뉴 2층 K07으로 수거 가주세요", "으로"],
      ["뉴 2층 K07 감사합니다", "감사합니다"],
      ["뉴 2층 K07 감사합니다", "감사"],
      ["뉴 2층 K07 오늘 이렇게 부탁드릴게요 감사합니다!", "오늘"],
      [
        "뉴 2층 K07 오늘 이렇게 부탁드릴게요 감사합니다!",
        "오늘 이렇게 부탁드릴게요",
      ],
      ["뉴 2층 K07 픽업 부탁드립니다", "픽업 부탁드립니다"],
      ["뉴 2층 K07 삼촌", null],
      ["뉴 2층 K07 에서 픽업", null],
    ]
  ) {
    assert.equal(chat(text!, { wholesaler: candidate }).vendor, null);
  }
  assert.equal(
    chat("디오트 2층 K07", {
      market_alias: "디오트",
      wholesaler: "디오트",
    }).vendor,
    null,
  );
  assert.equal(
    chat("디오트 2층 K07 디오트", {
      market_alias: "디오트",
      wholesaler: "디오트",
    }).vendor,
    "디오트",
  );
});

Deno.test("소매 시설 7곳은 주소 근거를 읽어도 시장 검토 대상이다", () => {
  assert.equal(retailMarkets.length, 7);
  for (const market of retailMarkets) {
    const row = chat(market + " 2층 K07", { market_alias: market });
    assert.equal(row.market, market);
    assert(row.review.some(({ field }) => field === "market"));
  }
});

Deno.test("표 캡처의 별칭을 정리하고 원본 통합문서의 셀은 유지한다", () => {
  const row = {
    location: "표 2행",
    market: "두타",
    vendor: "감사합니다",
    address: "3F D09",
    product: null,
    color: null,
    size: null,
    quantity: null,
    unit_price: null,
    amount: null,
    kind: null,
    review: ["product", "quantity", "kind"].map((field) => ({
      field,
      reason: "원본에서 확인되지 않음",
    })),
  };
  const result = validatedPhotoContext(
    {
      version,
      sources: [
        { id: "photo", layout: "invoice", notes: [] },
        { id: "xlsx", layout: "workbook", notes: [] },
      ],
      messages: [],
      rows: ["photo", "xlsx"].map((source_id) => ({
        ...structuredClone(row),
        source_id,
      })),
    },
    ["photo", "xlsx"],
    new Set(["photo"]),
  );
  const [photo, workbook] = result.rows as Row[];
  assert.equal(photo.market, "두타몰");
  assert.equal(photo.vendor, null);
  assert.equal(photo.address, "3층 D09호");
  assert(photo.review.some(({ field }) => field === "market"));
  assert.equal(workbook.market, row.market);
  assert.equal(workbook.vendor, row.vendor);
  assert.equal(workbook.address, row.address);
});
