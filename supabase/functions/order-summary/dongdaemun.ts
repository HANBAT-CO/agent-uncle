import {
  orderMarketAliases,
  orderMarketKey,
  orderReviewAliases,
  resolveOrderMarket,
  retailMarkets,
} from "./market_catalog.ts";

export const marketVocabulary = Object.entries(orderMarketAliases)
  .map(([canonical, names]) =>
    names.length ? canonical + " = " + names.join(", ") : canonical
  ).join("\n");

// 전체 주소 형태에만 적용한다. 하이픈이 없어 한 덩이로 붙은 숫자는 분리하지 않는다.
const shopAddress =
  /^(?:(?<building>신관|본관|[A-Z]동)\s*)?(?:(?<basement>B|지하|지)\s*(?<below>[0-9]+)(?![0-9])\s*(?:층|F(?=\s))?|(?<floor>[0-9]+)(?![0-9])\s*(?:층|F(?=\s))?)\s*[- ]?\s*(?:(?<annex>신관|본관)\s*)?(?<unit>[A-Z가-힣]?\s*-?\s*[0-9]+)\s*호?$/iu;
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
  if (typeof address !== "string") return null;
  const hasBooth = !!parsedAddress(address);
  if (!hasBooth && !/^[A-Z가-힣]?[0-9]{1,5}호$/iu.test(address.trim())) {
    return null;
  }
  return resolveOrderMarket(market, hasBooth);
}

export function reviewRetailMarket(
  market: unknown,
  review: { field: string; reason: string }[],
) {
  if (
    retailMarkets.some((name) => name === market) &&
    !review.some((issue) => issue.field === "market")
  ) {
    review.push({ field: "market", reason: "소매 시설 방문 대상 확인 필요" });
  }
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
    if (!resolveOrderMarket(token, true)) continue;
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
  return !!resolveOrderMarket(value, true) ||
    Object.hasOwn(orderReviewAliases, orderMarketKey(value));
}

/** Canonical market for context envelopes: catalogue only, verified booth. */
export function isCatalogPhotoMarket(market: string, address: string) {
  return parsedAddress(address) ? resolveOrderMarket(market, true) : null;
}
