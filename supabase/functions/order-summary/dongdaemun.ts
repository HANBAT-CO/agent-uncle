// 기존 시장 표기에 대한 별칭만 정규화한다. 점포나 팀 구역을 생성하지 않는다.
const groups = {
  "누죤": ["뉴", "누존", "뉴존", "누죤패션몰", "누존패션몰", "NUZZON"],
  "청평화": ["청", "CPH", "CPH(청평화)", "청평화시장"],
  "남평화": ["남평", "NPH", "NPH(남평화)", "남평화시장"],
  "동평화": ["동평", "동평화시장"],
  "제일평화": ["제", "제평", "재평", "제일평화시장"],
  "광희": ["광", "광희시장"],
  "아트프라자": ["아", "아트", "아트플라자"],
  "스튜디오W": ["스튜디오", "STUDIO W", "더블유(W)상가"],
  "디오트": ["디오뜨", "THE OT"],
  "디자이너클럽": ["디자이너크럽", "DESIGNER CLUB"],
  "APM": [],
  "APM LUXE": ["APM 럭스", "APM LUX"],
  "APM PLACE": ["APM 플레이스"],
  "벨포스트": [],
  "테크노": ["테크노상가"],
  "동대문신발상가": ["신발상가", "동대문 신발상가"],
} as const;
const key = (text: string) =>
  text.normalize("NFKC").toLowerCase().replace(/\s+/gu, "");
const aliases = new Map<string, string>();
for (const [canonical, variants] of Object.entries(groups)) {
  for (const name of [canonical, ...variants]) {
    aliases.set(key(name), canonical);
  }
}
export const marketVocabulary = Object.entries(groups)
  .map(([canonical, names]) =>
    names.length ? canonical + " = " + names.join(", ") : canonical
  ).join("\n");

// 전체 주소 형태에만 적용한다. 하이픈이 없어 한 덩이로 붙은 숫자는 분리하지 않는다.
const shopAddress =
  /^(?:(?<building>신관|본관|[A-Z]동)\s*)?(?:(?<basement>B|지하|지)\s*(?<below>[0-9]+)(?![0-9])\s*층?|(?<floor>[0-9]+)(?![0-9])\s*층?)\s*[- ]?\s*(?:(?<annex>신관|본관)\s*)?(?<unit>[A-Z가-힣]?\s*-?\s*[0-9]+)\s*호?$/iu;
const normalizedSpaces = (value: string) =>
  value.normalize("NFKC").replace(/[–—−‐‑]/gu, "-").trim();
function parsedAddress(address: string) {
  const text = normalizedSpaces(address);
  const unnumberedBasement =
    /^(?:B|지하)(?:\s*-\s*|\s+|(?<=지하)(?=[가-힣A-Z]))([A-Z가-힣]?\s*-?\s*[0-9]+)\s*호?$/iu
      .exec(text);
  if (unnumberedBasement) {
    return "지하 " + unnumberedBasement[1].toUpperCase().replace(/\s+/gu, "") +
      "호";
  }

  // 가/나/라 등 구역 문자도 층과 호수 사이의 명시적 경계다.
  if (!/[층\s-]|지하|[0-9][A-Z가-힣]/iu.test(text.replace(/호$/u, ""))) {
    return null;
  }
  const parts = shopAddress.exec(text)?.groups;
  if (!parts || (parts.building && parts.annex)) return null;
  const building = parts.building ?? parts.annex;
  const floor = parts.basement
    ? parts.below ? "지하" + parts.below + "층" : "지하"
    : parts.floor + "층";
  const unit = parts.unit.toUpperCase().replace(/\s+/gu, "");
  if (parts.basement && !parts.below && !/(?:지하|B)(?:\s|-)/iu.test(text)) {
    return null;
  }
  return [building?.toUpperCase(), floor, unit + "호"].filter(Boolean).join(
    " ",
  );
}

export function resolvePhotoMarket(market: string, address: unknown) {
  const token = key(market);
  if (["디", "평", "w", "ddp", "테"].includes(token)) return null;
  const canonical = aliases.get(token);
  if (
    !canonical || typeof address !== "string" ||
    (!parsedAddress(address) &&
      !/^[A-Z가-힣]?[0-9]{1,5}호$/iu.test(address.trim()))
  ) return null;
  if (
    token.length === 1 &&
    (typeof address !== "string" || !parsedAddress(address))
  ) return null;
  return canonical;
}

export function normalizePhotoShopAddress(address: string) {
  return parsedAddress(address) ?? address;
}

// 모델이 시장과 주소를 한 필드에 담은 경우에도 확실한 두 조각만 분리한다.
export function splitCompactPhotoAddress(address: string) {
  const text = normalizedSpaces(address);
  for (let i = text.length - 1; i > 0; i--) {
    const token = text.slice(0, i).trim();
    const rest = text.slice(i).trim();
    if (!aliases.has(key(token))) continue;
    const normalized = parsedAddress(rest);
    if (normalized) return { token, address: normalized };
  }
  return null;
}

// Recover only complete independent operational clauses; never copy a row's
// quantity, price or product across stalls or infer a missing action.
export function splitExplicitPhotoOperations(value: string) {
  const chunks = normalizedSpaces(value).split(/\s*(?:[+＋;；/]|\r?\n)\s*/u);
  if (chunks.length < 2 || chunks.length > 100) return null;
  const parsed = chunks.map((chunk) => {
    const clause =
      /^(.*?)\s+(대납 및 픽업|픽업 및 반품|대납|픽업|점포 방문|반품|교환|취소|추가 요청)$/u
        .exec(chunk);
    if (!clause) return null;
    const listing = clause[1];
    for (let i = listing.length; i > 0; i--) {
      if (i < listing.length && !/\s/u.test(listing[i])) continue;
      const stall = splitCompactPhotoAddress(listing.slice(0, i).trim());
      if (!stall) continue;
      const vendor = listing.slice(i).trim();
      if (vendor && !/^[\p{L}][\p{L}\p{N} .&()/-]{0,39}$/u.test(vendor)) {
        return null;
      }
      return {
        market: resolvePhotoMarket(stall.token, stall.address),
        address: stall.address,
        vendor: vendor || null,
        action: clause[2],
      };
    }
    return null;
  });
  return parsed.every((clause) => clause !== null) ? parsed : null;
}

export function hasListingSeparator(text: unknown): text is string {
  return typeof text === "string" && /[\/;+\n]/u.test(normalizedSpaces(text));
}

export function splitPhotoStalls(value: string, market: unknown) {
  const pieces = normalizedSpaces(value).split(/\s*[\/;+\n]\s*/u);
  if (pieces.length < 2 || pieces.length > 100 || pieces.some((p) => !p)) {
    return null;
  }
  const pairs = pieces.map((piece) => {
    const explicit = splitCompactPhotoAddress(piece);
    if (explicit) {
      return {
        market: resolvePhotoMarket(explicit.token, explicit.address),
        address: explicit.address,
      };
    }
    const address = parsedAddress(piece);
    return address ? { market: null, address } : null;
  });
  if (!pairs.every((p) => p !== null)) return null;
  if (pairs.every((p) => p.market !== null)) return pairs;
  // Establish one enclosing market only, never zip a detached market array
  // or inherit a sequence containing switches.
  if (hasListingSeparator(market)) return null;
  const header = typeof market === "string"
    ? resolvePhotoMarket(market, pairs[0].address)
    : null;
  const initial = pairs[0].market ?? header;
  if (
    !initial || (header && header !== initial) ||
    pairs.some((p) => p.market && p.market !== initial)
  ) return null;
  return pairs.map((p) => ({ ...p, market: initial }));
}

/// Normalized location tokens are evidence, not market pairings.
export function photoBoothEvidence(value: string): string[] {
  return normalizedSpaces(value).split(/\s*[\/;+\n]\s*/u).flatMap((piece) => {
    const address = splitCompactPhotoAddress(piece)?.address ??
      parsedAddress(piece);
    return address ? [address] : [];
  });
}

export function isCatalogAlias(value: string) {
  return aliases.has(key(value));
}

/** Canonical market for context envelopes: catalogue only, verified booth. */
export function isCatalogPhotoMarket(market: string, address: string) {
  return parsedAddress(address) ? aliases.get(key(market)) ?? null : null;
}
