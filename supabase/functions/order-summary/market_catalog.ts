// 주문서의 표시명과 동일 상가 표기. 이 파일만 편집하고 sync_market_catalog.ts를 실행한다.
// 기존 저장된 표시명을 유지한다. 구역 ID·점포·팀 배정 정보는 만들지 않는다.
export const orderMarketAliases = {
  "디오트": ["THE OT", "디오뜨"],
  "청평화": ["청평화시장", "청평화패션몰", "CPH", "CPH(청평화)", "청평", "청"],
  "테크노": ["테크노상가"],
  "서평화상가": ["서평화"],
  "동대문종합시장": [],
  "동화상가": ["동화"],
  "동대문신발상가": ["동대문신발도매상가", "신발상가"],
  "동원프라자": ["DWP", "DWP (동원프라자)", "동원"],
  "누죤": ["누죤패션몰", "누존패션몰", "NUZZON", "뉴", "누존", "뉴존"],
  "스튜디오W": ["더블유(W)상가", "STUDIO W", "스튜디오"],
  "광희": ["광희패션몰", "광희시장", "퀸즈스퀘어", "퀸즈스퀘어(광희)", "광"],
  "DDP패션몰": ["디디피패션몰", "유어스", "U:US"],
  "디자이너클럽": ["디자이너크럽", "DESIGNER CLUB"],
  "상상패션몰": [],
  "아트프라자": ["아트플라자", "아트", "아"],
  "APM": ["에이피엠", "에이피엠패션몰", "APM 본관"],
  "APM LUXE": ["APM 럭스", "APM LUX", "에이피엠럭스", "나인플러스"],
  "APM PLACE": ["APM 플레이스", "에이피엠플레이스"],
  "엘리시움": ["혜양엘리시움"],
  "팀204": ["팀이공사", "TEAM204"],
  "남평화": ["남평화상가", "남평화시장", "NPH", "NPH(남평화)", "남평"],
  "동평화": ["동평화패션타운", "동평화시장", "DPH", "DPH(동평화)", "동평"],
  "제일평화": ["제일평화시장", "제1평화시장", "제평", "재평", "제"],
  "벨포스트": [],
  "맥스타일": ["maxtyle", "흥인·덕운시장"],
  "신평화패션타운": ["신평화상가", "신평화"],
  "통일상가": [],
  "골든타운": [],
  "평화시장": ["동대문평화시장"],
  "두타몰": ["두산타워", "DOOTA", "두타"],
  "동대문밀리오레": ["밀리오레"],
  "헬로에이피엠": ["헬로apM", "hello apM"],
  "굿모닝시티쇼핑몰": ["굿모닝시티"],
  "현대시티아울렛 동대문점": ["현대아울렛 동대문점", "현대시티아울렛"],
  "던던": ["던던 동대문점", "구 롯데피트인"],
  "청계6가 지하쇼핑센터": ["청계6가지하쇼핑", "청계6가 지하도상가"],
  // 기존 캡처 형식과 호환
  "시즌상가": ["시즌상가 (JABA11)"],
} as const;

type Market = keyof typeof orderMarketAliases;

// 장소 식별용으로만 구분한다. 소매처·도매처 판단에 사용하지 않는다.
export const retailMarkets = [
  "두타몰",
  "동대문밀리오레",
  "헬로에이피엠",
  "굿모닝시티쇼핑몰",
  "현대시티아울렛 동대문점",
  "던던",
  "청계6가 지하쇼핑센터",
] as const satisfies readonly Market[];

// 후보가 하나라도 단독 확정할 수 없는 표현은 자동 치환에서 제외한다.
export const orderReviewAliases = {
  "디": ["디오트", "디자이너클럽"],
  "평": [
    "평화시장",
    "청평화",
    "남평화",
    "동평화",
    "제일평화",
    "서평화상가",
    "신평화패션타운",
  ],
  "DDP": ["DDP패션몰"],
  "W": ["스튜디오W"],
  "종합": ["동대문종합시장"],
  "청계": ["청계6가 지하쇼핑센터"],
  "테": ["테크노"],
  "퀸즈": ["광희"],
  "디자이너": ["디자이너클럽"],
  "팀": ["팀204"],
} as const satisfies Record<string, readonly Market[]>;

export const orderMarketKey = (raw: string) =>
  raw.normalize("NFKC").toUpperCase().replace(/\s+/gu, "");

const index = new Map<string, string>();
for (const [canonical, aliases] of Object.entries(orderMarketAliases)) {
  for (const name of [canonical, ...aliases]) {
    const key = orderMarketKey(name);
    if (!key || index.has(key) || Object.hasOwn(orderReviewAliases, key)) {
      throw new Error("상가 별칭이 중복되거나 비어 있습니다. " + name);
    }
    index.set(key, canonical);
  }
}

/** 완전한 상가 표기만 대조한다. 한 글자 약칭은 층·호수 근거가 필요하다. */
export function resolveOrderMarket(raw: string, hasAddress: boolean) {
  if (/[\r\n\u2028\u2029]/u.test(raw)) return null;
  const key = orderMarketKey(raw);
  if (!hasAddress && key.length === 1) return null;
  return index.get(key) ?? null;
}
