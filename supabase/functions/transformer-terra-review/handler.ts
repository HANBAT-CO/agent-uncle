import { Buffer } from "node:buffer";
import { record, SummaryError } from "../order-summary/contract.ts";
import { summaryHandler } from "../order-summary/handler.ts";

export const receiptHeader = "x-transformer-review-receipt";
const utf8 = new TextEncoder();
const hex64 = /^[0-9a-f]{64}$/;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const hex = (bytes: Uint8Array) =>
  [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");

type Config = {
  enabled: boolean;
  projectUrl: string;
  publicKey: string;
  openaiKey: string;
  operatorId: string;
  receiptKey: string;
  runId: string;
  serviceKey: string;
};
type Send = (
  url: string | URL,
  init: RequestInit,
) => Promise<Response> | Response;

async function verifyReceipt(
  wire: string,
  files: unknown,
  key: string,
  now: number,
) {
  if (!Array.isArray(files) || files.length < 1 || files.length > 2) {
    throw new SummaryError(400, "review_photo_limit");
  }
  const parts = /^([A-Za-z0-9_-]{1,768})\.([0-9a-f]{64})$/.exec(wire);
  const invalid = () => new SummaryError(403, "review_receipt");
  if (!parts) throw invalid();
  const [, encoded, signature] = parts;
  const signingKey = await crypto.subtle.importKey(
    "raw",
    utf8.encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  const match = await crypto.subtle.verify(
    "HMAC",
    signingKey,
    Uint8Array.from(Buffer.from(signature, "hex")),
    utf8.encode(encoded),
  );
  if (!match) throw invalid();
  let receipt: unknown;
  try {
    receipt = JSON.parse(Buffer.from(encoded, "base64url").toString("utf8"));
  } catch {
    throw invalid();
  }
  if (
    !record(receipt) || Object.keys(receipt).length !== 4 || receipt.v !== 1 ||
    typeof receipt.nonce !== "string" || !uuid.test(receipt.nonce) ||
    typeof receipt.expires !== "number" ||
    !Number.isSafeInteger(receipt.expires) || receipt.expires < now ||
    receipt.expires > now + 300 || !Array.isArray(receipt.sha256) ||
    receipt.sha256.length !== files.length
  ) throw invalid();

  for (const [i, file] of files.entries()) {
    if (
      !record(file) || typeof file.data !== "string" ||
      (file.mime !== "image/png" && file.mime !== "image/jpeg")
    ) throw invalid();
    const hash = hex(
      new Uint8Array(
        await crypto.subtle.digest(
          "SHA-256",
          Uint8Array.from(Buffer.from(file.data, "base64")),
        ),
      ),
    );
    if (receipt.sha256[i] !== hash) throw invalid();
  }
  return receipt.nonce;
}

export function terraReviewHandler(
  config: Config,
  send: Send = fetch,
  now = () => Math.floor(Date.now() / 1000),
) {
  if (
    !config.enabled || !uuid.test(config.operatorId) ||
    !uuid.test(config.runId) ||
    !hex64.test(config.receiptKey) || !config.serviceKey ||
    !config.projectUrl || !config.publicKey || !config.openaiKey
  ) {
    return (_request: Request) =>
      Response.json({ error: "review_disabled" }, {
        status: 503,
        headers: { "cache-control": "no-store" },
      });
  }
  return summaryHandler(config, send, undefined, () => {}, {
    operatorId: config.operatorId,
    async beforeProvider(request, files, signal) {
      const nonce = await verifyReceipt(
        request.headers.get(receiptHeader) ?? "",
        files,
        config.receiptKey,
        now(),
      );
      const locked = await send(
        new URL("/rest/v1/rpc/terra_review_consume_v1", config.projectUrl),
        {
          method: "POST",
          headers: {
            apikey: config.serviceKey,
            authorization: "Bearer " + config.serviceKey,
            "content-type": "application/json",
          },
          body: JSON.stringify({ p_run: config.runId, p_nonce: nonce }),
          redirect: "error",
          signal,
        },
      );
      if (!locked.ok) throw new SummaryError(503, "review_budget_unavailable");
      const result = await locked.text();
      if (result.trim() === "false") {
        throw new SummaryError(429, "review_budget_exhausted");
      }
      if (result.trim() !== "true") {
        throw new SummaryError(503, "review_budget_unavailable");
      }
    },
  });
}
