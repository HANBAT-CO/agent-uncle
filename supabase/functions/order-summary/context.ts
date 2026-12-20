import {
  isCatalogAlias,
  isCatalogPhotoMarket,
  photoBoothEvidence,
  reviewRetailMarket,
  splitCompactPhotoAddress,
} from "./dongdaemun.ts";

const id = { type: "string" };
const str = { type: ["string", "null"] };
const num = { type: ["integer", "null"] };
const obj = (properties: Record<string, unknown>) => ({
  type: "object",
  properties,
  required: Object.keys(properties),
  additionalProperties: false,
});
const array = (items: unknown) => ({ type: "array", items });
const choice = (...values: string[]) => ({ type: "string", enum: values });
const actionNames = [
  "order",
  "add",
  "modify",
  "cancel",
  "reschedule",
  "advance_payment",
  "pickup",
  "return",
  "exchange",
  "pending",
  "sample",
  "visit",
  "unclear",
] as const;
const target = obj({
  id,
  line: id,
  market_line: str,
  market_alias: str,
  booth: str,
  wholesaler: str,
  intent: choice(...actionNames),
  intent_line: str,
  effect: choice("instruction", "reported", "ambiguous"),
  prior_source: str,
  prior_message: str,
  prior_event: str,
  product: str,
  color: str,
  size: str,
  qty: num,
  price: num,
  amount: num,
});
export const photoMessagesShape = array(obj({
  id,
  source_id: id,
  time: str,
  retailer: str,
  retailer_line: str,
  actor_role: choice("retailer", "wholesaler", "operator", "system", "unknown"),
  kind: choice("work", "admin", "unknown"),
  lines: array(obj({ id, text: id })),
  targets: array(target),
}));

type Event = {
  id: string;
  line: string;
  market_line: string | null;
  market_alias: string | null;
  booth: string | null;
  wholesaler: string | null;
  intent: typeof actionNames[number];
  intent_line: string | null;
  effect: "instruction" | "reported" | "ambiguous";
  prior_source: string | null;
  prior_message: string | null;
  prior_event: string | null;
  product: string | null;
  color: string | null;
  size: string | null;
  qty: number | null;
  price: number | null;
  amount: number | null;
};
type Message = {
  id: string;
  source_id: string;
  time: string | null;
  retailer: string | null;
  retailer_line: string | null;
  actor_role: string;
  kind: string;
  lines: { id: string; text: string }[];
  targets: Event[];
};
type PublicRow = Record<string, unknown> & {
  source_id: string;
  review: { field: string; reason: string }[];
};
const fold = (text: string) =>
  text.normalize("NFKC").toLowerCase().replace(/\s+/gu, "");
const hasLiteral = (line: string | undefined, name: string | null) =>
  !!line && !!name && fold(name).length > 0 && fold(line).includes(fold(name));
const safeName = (value: string | null) =>
  value && /^[\p{L}][\p{L}\p{N} .&()_-]{1,39}$/u.test(value.trim())
    ? value.trim()
    : null;

// 명칭의 일부가 일치해도 지우지 않는다. 문장 전체가 인사·요청인 경우만 제외한다.
const greeting =
  /^(?:안녕하세요|고맙습니다|감사합니다|감사드립니다|감사해요|고마워요|수고하세요|고생하세요|좋은(?:하루|밤)(?:되세요)?|(?:오늘)?(?:이렇게)?(?:잘)?부탁(?:드립니다|드릴게요|드려요|합니다)?|픽업|수거|방문|대납)+[.!~♡♥]*$/u;

export function isOrderProse(value: string) {
  return greeting.test(fold(value));
}

function trimClosing(value: string) {
  const parts = value.trim().split(/\s+/u);
  const first = parts.findIndex((_, i) =>
    isOrderProse(parts.slice(i).join(""))
  );
  return first === -1
    ? value
    : parts.slice(0, first).join(" ").replace(/[,，]$/u, "");
}

// 확인된 한 주소 뒤 단독으로 보이는 이름만 복구한다. 원문 그대로 검토 표시한다.
// 주소·상품·구분을 새로 만들거나 다른 행에서 이름을 가져오지 않는다.
function visibleVendorCandidate(event: Event, tail: string): string | null {
  if (
    (event.wholesaler && !isOrderProse(event.wholesaler)) ||
    event.product || event.color || event.size ||
    event.qty !== null || event.amount !== null || event.price !== null
  ) return null;
  const match = /^\s+([가-힣A-Za-z]{2,16})(?:[,，]?\s+(.+))?$/u.exec(tail);
  if (!match || (match[2] && !isOrderProse(match[2]))) return null;
  const name = match[1];
  if (
    isOrderProse(name) || isCatalogAlias(name) ||
    /^(?:에서|으로|부터|까지|오늘|내일|지금|없음|미정|완료|상호미상|사장님|삼촌|주문|요청|확인|부탁|미송|장끼|픽업|방문|수거|계좌|연락|배송|결제|감사)$|(?:주세요|입니다|해요|하세요|드려요|드릴게요|합니다|할게요)$/u
      .test(name)
  ) return null;
  return name;
}

function photoVendor(event: Event, line: string, tail?: string) {
  if (!event.wholesaler || event.wholesaler.length > line.length) return null;
  const name = safeName(trimClosing(event.wholesaler));
  // 모델이 '감사합니다'에서 '감사'만 떼어 낼 수도 있다. 원문에서도 인사를 먼저 분리한다.
  if (!name || !hasLiteral(trimClosing(tail ?? line), name)) {
    return null;
  }
  // 조사와 상호를 구분한다. '에서온'처럼 단어에 포함된 경우를 보존한다.
  if (
    tail && /^(?:에서|으로|부터|까지)$/u.test(name) &&
    /^(?:에서|으로|부터|까지)\s*(?:픽업|수거|방문|대납|부탁|찾아|들러|챙겨|받아|전달|보내|다녀|가\s*주세요)/u
      .test(tail.trim())
  ) return null;
  return name;
}
// Keep the v1 wire range the installed Flutter client accepts. A full
// supported business label is preserved; never truncate it into a new name.
export function businessLabel(raw: string | null | undefined) {
  const name = raw?.normalize("NFKC").trim().replace(/[ \u00a0]+/gu, " ");
  if (
    !name || name.length < 2 || name.length > 28 ||
    !/^[\p{L}][\p{L}\p{N} .&()_-]*$/u.test(name) ||
    /^(?:채팅|단체|공지|사입|픽업|주문|요청|정산|접수)(?:\s*(?:방|대화방|채팅방|안내|문의))?$/u
      .test(name)
  ) {
    return null;
  }
  return name;
}

type VisibleLine = { text: string; i: number };
function retailerHeading(message: Message, lines: Map<string, VisibleLine>) {
  const explicitIds = new Set<string>();
  const workLines = new Set(
    message.targets.flatMap((event) =>
      [event.line, event.intent_line].filter((
        id,
      ): id is string => !!id)
    ),
  );
  const before = Math.min(
    ...message.targets.map((event) => lines.get(event.line)?.i ?? Infinity),
  );
  const visible = [...lines].filter(([id, line]) =>
    !workLines.has(id) && line.i < before
  );
  const labelPattern =
    /^\s*(?:소매\s*처|소매\s*업체|요청\s*업체|고객\s*사)\s*[:：]\s*(.+?)\s*$/u;
  const explicit = new Map<string, string>();
  for (const [id, line] of visible) {
    const match = labelPattern.exec(line.text);
    const name = businessLabel(match?.[1]);
    if (!name || photoBoothEvidence(name).length) continue;
    explicitIds.add(id);
    explicit.set(fold(name), name);
  }
  const supplied = businessLabel(message.retailer);
  const selected = visible.find(([id]) => id === message.retailer_line);
  const chosenHeader = selected?.[1].text;
  const observed = businessLabel(
    chosenHeader && (labelPattern.exec(chosenHeader)?.[1] ??
      chosenHeader.trim().replace(/^\[([^\[\]]+)\]$/u, "$1")),
  );
  if (selected && observed) explicitIds.add(selected[0]);
  if (explicit.size > 1) return { name: null, headerIds: explicitIds };
  if (explicit.size === 1) {
    const [name] = explicit.values();
    if (
      (supplied && fold(supplied) !== fold(name)) ||
      (observed && fold(observed) !== fold(name))
    ) {
      return { name: null, headerIds: explicitIds };
    }
    return { name, headerIds: explicitIds };
  }
  if (!selected || !observed || photoBoothEvidence(observed).length) {
    return { name: null, headerIds: explicitIds };
  }
  if (supplied && fold(observed) === fold(supplied)) {
    return { name: observed, headerIds: explicitIds };
  }
  // A role-tagged heading line is independently available even if the model
  // omitted the duplicate value. Never inherit a bare first line or catalogue
  // label, reuse another bubble, or override a conflicting model candidate.
  const evidencedHeading = !message.retailer &&
    ["retailer", "operator"].includes(message.actor_role) &&
    !isCatalogAlias(observed);
  return { name: evidencedHeading ? observed : null, headerIds: explicitIds };
}

const contextId = (key: string) => /^[A-Za-z0-9_-]{1,40}$/.test(key);
const isWhen = (time: string | null) =>
  time && /^(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+)?\d{1,2}:\d{2}$/u.test(time)
    ? time
    : null;
const intents = {
  order: ["order", null],
  add: ["change", "추가 요청"],
  modify: ["change", "기존 요청 변경"],
  cancel: ["cancel", "취소"],
  reschedule: ["change", "입고 일정 변경"],
  advance_payment: [null, "대납"],
  pickup: [null, "픽업"],
  return: ["return", "반품"],
  exchange: ["change", "교환"],
  pending: ["pending", "미송"],
  sample: ["sample", "샘플"],
  visit: [null, "점포 방문"],
  unclear: [null, "주소별 업무 확인 필요"],
} as const;
const escapePattern = (value: string) =>
  value.replace(/[.*+?^${}()|[\]\\]/gu, "\\$&");

export type TargetLineDetail =
  | "missing_locator"
  | "unverified_locator"
  | "no_exact_line"
  | "multiple_exact_lines"
  | "missing_corroboration"
  | "compound_or_old_line";
type TargetLineMatch = { id: string } | { detail: TargetLineDetail };

function rebindTargetEvidence(
  event: Event,
  lines: Map<string, VisibleLine>,
  headerIds: ReadonlySet<string>,
): TargetLineMatch {
  if (!event.booth || !event.market_alias) return { detail: "missing_locator" };
  const booths = photoBoothEvidence(event.booth);
  if (
    booths.length !== 1 ||
    !isCatalogPhotoMarket(event.market_alias, booths[0])
  ) return { detail: "unverified_locator" };
  const pair = new RegExp(
    "^" + escapePattern(fold(event.market_alias) + fold(event.booth)) +
      "(?![0-9A-Za-z])",
    "u",
  );
  const candidates = [...lines].filter(([id, line]) =>
    !headerIds.has(id) && pair.test(fold(line.text))
  );
  if (!candidates.length) return { detail: "no_exact_line" };
  if (candidates.length > 1) return { detail: "multiple_exact_lines" };
  const [id, evidence] = candidates[0];
  if (id !== event.market_line && id !== event.intent_line) {
    return { detail: "missing_corroboration" };
  }
  // Commas in explicitly labelled won amounts are punctuation in one value,
  // not a second stall. Every other separator stays ambiguous. This rewrite
  // is only for the guard; all original evidence and amounts remain intact.
  const withoutMoney = evidence.text.normalize("NFKC").replace(
    /(?:단가|합계|총액|금액|@)\s*[:：]?\s*[0-9]{1,3}(?:,[0-9]{3})+\s*원/gu,
    " 금액 ",
  );
  if (/[\/;+,]|(?:기존|이전)\s*주소|변경\s*전/u.test(withoutMoney)) {
    return { detail: "compound_or_old_line" };
  }
  return { id };
}

const updates = new Set(["modify", "cancel", "reschedule"]);

// The model's short, visible-line evidence lives only during resolution. No
// raw conversation, actor name or copied payment instructions are returned.
export function resolveMessages(
  messages: unknown[],
  photoIds: ReadonlySet<string>,
) {
  const consumed = new Set<string>();
  const seen = new Set<string>();
  const prior = new Map<
    string,
    {
      retailer: string | null;
      market: string | null;
      booth: string | null;
      source: string;
      message: string;
      event: string;
      row: PublicRow;
      when: string | null;
    }
  >();
  const rows: PublicRow[] = [];
  const sourceOrder = [...photoIds];
  const sourceRank = new Map(sourceOrder.map((id, index) => [id, index]));
  const invalid = (
    reason:
      | "scope"
      | "message_id"
      | "message_duplicate"
      | "line_shape"
      | "target_id"
      | "target_line"
      | "grouped_booths",
    source?: string,
    detail?: TargetLineDetail,
  ) => ({
    issue: reason,
    source: source && photoIds.has(source) ? source : undefined,
    detail,
  } as const);
  // Reconcile provider ordering across photos to the *request's* established
  // order. Within the same photo, stable sort preserves message chronology.
  for (
    const message of (messages as Message[]).slice().sort((a, b) =>
      (sourceRank.get(a.source_id) ?? Infinity) -
      (sourceRank.get(b.source_id) ?? Infinity)
    )
  ) {
    if (!photoIds.has(message.source_id)) return invalid("scope");
    if (
      !contextId(message.id) || message.lines.length > 100 ||
      message.targets.length > 100
    ) {
      return invalid("message_id", message.source_id);
    }
    const msgKey = message.source_id + ":" + message.id;
    if (seen.has(msgKey)) {
      return invalid("message_duplicate", message.source_id);
    }
    seen.add(msgKey);
    consumed.add(message.source_id);
    const lines = new Map(
      message.lines.map(({ id, text }, i) => [id, { text, i }]),
    );
    if (
      lines.size !== message.lines.length ||
      message.lines.some(({ id, text }) =>
        !contextId(id) || text.length > 300 || /[\r\n]/u.test(text)
      )
    ) return invalid("line_shape", message.source_id);
    if (message.kind !== "work" || message.actor_role === "system") continue;
    const preliminaryHeaders = retailerHeading(message, lines).headerIds;
    const targetKeys = new Set<string>();
    const lineCounts = new Map<string, number>();
    const signatures = new Set<string>();
    const targets = message.targets.map((event) => {
      const rebound = lines.has(event.line)
        ? null
        : rebindTargetEvidence(event, lines, preliminaryHeaders);
      return rebound && "id" in rebound
        ? {
          ...event,
          line: rebound.id,
          market_line: rebound.id,
          rebound: true,
          miss: undefined,
        }
        : { ...event, rebound: false, miss: rebound?.detail };
    });
    const { name: retailer, headerIds } = retailerHeading(
      { ...message, targets },
      lines,
    );
    for (const event of targets) {
      lineCounts.set(event.line, (lineCounts.get(event.line) ?? 0) + 1);
    }
    for (const event of targets) {
      if (!contextId(event.id) || targetKeys.has(event.id)) {
        return invalid("target_id", message.source_id);
      }
      targetKeys.add(event.id);
      const evidence = lines.get(event.line);
      if (!evidence) {
        return invalid("target_line", message.source_id, event.miss);
      }
      const intentEvidence = event.intent_line
        ? lines.get(event.intent_line)
        : null;
      // The visible target survives a bad intent pointer, but intent is review-only.
      // Do not borrow text from another message or generate a new order.
      if (event.effect === "reported") continue;
      const marketLine = event.market_line
        ? lines.get(event.market_line)
        : null;
      const booth = event.booth ? photoBoothEvidence(event.booth) : [];
      if (booth.length > 1) return invalid("grouped_booths", message.source_id);
      const compactLine = fold(evidence.text);
      const boothLiteral = event.booth && fold(event.booth);
      const at = event.booth ? evidence.text.indexOf(event.booth) : -1;
      const prefix = at >= 0 ? evidence.text.slice(0, at).trim() : "";
      const tail = at >= 0
        ? evidence.text.slice(at + event.booth!.length).replace(
          /^호(?=\s|$)/u,
          "",
        )
        : "";
      // '팀204 3층 D09'처럼 이름이 숫자로 끝나더라도 원문 경계를 보존한다.
      const listed = booth.length === 1 && prefix && !/^\d/u.test(tail)
        ? isCatalogPhotoMarket(prefix, booth[0])
        : null;
      const ownBooth = booth.length === 1 && boothLiteral &&
        new RegExp(
          "(?<![0-9])" + escapePattern(boothLiteral) + "(?![0-9])",
          "u",
        )
          .test(compactLine);
      const address = ownBooth || listed ? booth[0] : null;
      const alias = event.market_alias ? fold(event.market_alias) : null;
      // Direct line: alias immediately before the booth, not merely anywhere
      // in the text. Inherited: only a dedicated standalone market header.
      const directMarket = marketLine && marketLine === evidence &&
        alias && boothLiteral && new RegExp(
        "(?:^|[^\\p{L}0-9])" + escapePattern(alias + boothLiteral) +
          "(?![0-9])",
        "u",
      ).test(compactLine);
      const inheritedMarket = marketLine && marketLine.i < evidence.i &&
        !headerIds.has(event.market_line ?? "") &&
        event.market_line !== message.retailer_line && alias &&
        (!prefix || !isCatalogAlias(prefix)) &&
        !message.lines.slice(marketLine.i + 1, evidence.i).some(({ text }) =>
          isCatalogAlias(text.trim().replace(/^\[|\]$|[:：]$/gu, ""))
        ) &&
        [alias, alias + ":", "[" + alias + "]"].includes(fold(marketLine.text));
      const declared = address && event.market_alias
        ? isCatalogPhotoMarket(event.market_alias, address)
        : null;
      // 모델이 '뉴'를 '누죤'으로 바꿔 반환한 경우에도 보이는 주소 바로 앞
      // 표기가 같은 상가일 때만 인정한다. 서로 다른 상가는 보류한다.
      const canonical = listed
        ? ((!marketLine || marketLine === evidence) &&
            (!event.market_alias || listed === declared)
          ? listed
          : null)
        : (directMarket || inheritedMarket)
        ? declared
        : null;
      // Do not lift a retailer header into the wholesaler column. When the
      // same name genuinely appears on a separate target line it may fill both.
      const canReadVendor = !headerIds.has(event.line) &&
        event.line !== message.retailer_line;
      const ownTail = at >= 0 && (listed || !prefix) &&
        lineCounts.get(event.line) === 1;
      const recovered = canReadVendor && canonical && ownTail
        ? visibleVendorCandidate(event, tail)
        : null;
      const vendor = canReadVendor
        ? recovered ??
          photoVendor(event, evidence.text, ownTail ? tail : undefined)
        : null;
      const interpreted = event.effect !== "instruction" || !intentEvidence ||
          event.intent === "order" &&
            (event.rebound ||
              !["retailer", "operator"].includes(message.actor_role))
        ? "unclear"
        : event.intent;
      const [kind, label] = intents[interpreted];
      const review: PublicRow["review"] = [];
      reviewRetailMarket(canonical, review);
      if (recovered) {
        review.push({ field: "vendor", reason: "주소 뒤 도매처명 확인 필요" });
      }
      review.push({
        field: "source",
        reason: retailer ? "소매처: " + retailer : "소매처 원본 근거 확인 필요",
      });
      if (label) review.push({ field: "kind", reason: label });
      const requestedRef =
        !!(event.prior_source || event.prior_message || event.prior_event);
      if (requestedRef || updates.has(event.intent)) {
        const ref = prior.get(
          [event.prior_source, event.prior_message, event.prior_event].join(
            ":",
          ),
        );
        const now = isWhen(message.time);
        const reliableDate = (text: string | null | undefined) =>
          text && /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$/u.test(text);
        // A move is not the same booth. Link it only with a referenced prior
        // event and an independent, exact old market+booth line in this message.
        // A market header, retailer line, or current address cannot be that proof.
        const oldLine = interpreted === "modify" && intentEvidence &&
            intentEvidence !== evidence &&
            !headerIds.has(event.intent_line ?? "") &&
            event.intent_line !== message.retailer_line
          ? /^\s*(?:기존|변경\s*전)(?:\s*[:：]\s*|\s+)(.+)$/u.exec(
            intentEvidence.text,
          )?.[1]
          : undefined;
        const priorAddress = oldLine ? splitCompactPhotoAddress(oldLine) : null;
        const sameLocation = canonical && ref?.market === canonical &&
          address && address === ref.booth;
        const explicitMove = canonical && address && priorAddress &&
          isCatalogPhotoMarket(priorAddress.token, priorAddress.address) ===
            ref?.market &&
          priorAddress.address === ref?.booth;
        const compatible = ref &&
          (!reliableDate(now) || !reliableDate(ref.when) ||
            ref.when! <= now!) &&
          (retailer && ref.retailer && fold(retailer) === fold(ref.retailer)) &&
          (sameLocation || explicitMove);
        if (
          compatible && updates.has(interpreted) &&
          !ref.row.review.some((item) =>
            item.field === "kind" && item.reason === "후속 요청 확인 필요"
          )
        ) {
          // Keep the original request kind for audit; old app versions
          // already recognize the generic review-only gate.
          ref.row.review.push(
            { field: "kind", reason: "후속 요청 확인 필요" },
            { field: "kind", reason: "주소별 업무 확인 필요" },
          );
        }
        review.push(
          compatible
            ? {
              field: "source",
              reason: "이전 요청 근거: " +
                [ref.source, ref.message, ref.event].join("/"),
            }
            : { field: "source", reason: "변경 대상 원본 확인 필요" },
        );
      }
      const product = hasLiteral(evidence.text, event.product)
        ? safeName(event.product)
        : null;
      const color = hasLiteral(evidence.text, event.color)
        ? safeName(event.color)
        : null;
      const size =
        hasLiteral(evidence.text, event.size) && event.size!.length <= 24
          ? event.size
          : null;
      // Per-target amounts and quantities are only admitted from the target's
      // own line. Booth numbers never satisfy a quantity/currency unit.
      const numeric = (value: number | null, unit: string) => {
        if (
          value === null || value < 0 || value > 1e12 ||
          (lineCounts.get(event.line) ?? 0) !== 1
        ) return null;
        const candidate = evidence.text.normalize("NFKC").replace(/,/gu, "");
        return new RegExp(
            "(?<![0-9])" + value + "\\s*" + unit + "(?![0-9])",
            "u",
          )
            .test(candidate)
          ? value
          : null;
      };
      const qty = numeric(event.qty, "(?:개|장|벌|세트)");
      const price = /단가|@/u.test(evidence.text)
        ? numeric(event.price, "원")
        : null;
      const amount = /합계|총액|금액/u.test(evidence.text)
        ? numeric(event.amount, "원")
        : null;
      for (
        const [field, val] of Object.entries({
          market: canonical,
          vendor,
          address,
          product,
          color,
          size,
          quantity: qty,
          unit_price: price,
          amount,
          kind,
        })
      ) {
        if (val === null && !review.some((r) => r.field === field)) {
          review.push({ field, reason: "원본에서 확인되지 않음" });
        }
      }
      // Same apparent output at the identical source line is one event.
      // Separate line/date/bubble remains distinct, even at the same booth.
      const signature = JSON.stringify([
        event.line,
        address,
        canonical,
        vendor,
        interpreted,
        product,
        color,
        size,
        qty,
        price,
        amount,
        event.prior_source,
        event.prior_message,
        event.prior_event,
      ]);
      if (signatures.has(signature)) continue;
      signatures.add(signature);
      const row: PublicRow = {
        source_id: message.source_id,
        location: [
          isWhen(message.time),
          "말풍선 " + message.id,
          "행 " + event.line,
        ].filter(Boolean).join(" · "),
        market: canonical,
        vendor,
        address,
        product,
        color,
        size,
        quantity: qty,
        unit_price: price,
        amount,
        kind,
        review,
      };
      rows.push(row);
      prior.set([message.source_id, message.id, event.id].join(":"), {
        retailer,
        market: canonical,
        booth: address,
        source: message.source_id,
        message: message.id,
        event: event.id,
        row,
        when: isWhen(message.time),
      });
    }
  }
  return { consumed, rows };
}
