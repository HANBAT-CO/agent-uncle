import { Buffer } from "node:buffer";
import { record, SummaryError } from "./contract.ts";
import { photoBoothEvidence } from "./dongdaemun.ts";
import { visibleCells } from "./workbook.ts";

export const newFileLimit = 10;
export const batchLimit = 20 * 1024 * 1024;
// Flutter의 String.length와 같은 UTF-16 단위. 디코딩 전에도 크기를 제한한다.
export const maxOrderTextLength = 20_000;
const textMime = "text/plain";
const xlsx =
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
type Item = { type: "input_text"; text: string } | {
  type: "input_image";
  image_url: string;
  detail: "high";
};
const invalid = () => {
  throw Error("invalid image");
};
function dimensions(w: number, h: number) {
  if (!w || !h || w * h > 40_000_000) invalid();
}
// Remove camera EXIF, thumbnails, textual PNG metadata and trailing content.
function imagePixels(b: Buffer, mime: string) {
  const pieces: Buffer[] = [];
  if (mime === "image/png") {
    if (b.subarray(0, 8).toString("hex") !== "89504e470d0a1a0a") {
      return invalid();
    }
    pieces.push(b.subarray(0, 8));
    let offset = 8, data = false;
    while (offset + 12 <= b.length) {
      const size = b.readUInt32BE(offset),
        tag = b.toString("ascii", offset + 4, offset + 8),
        end = offset + 12 + size;
      if (end > b.length || (offset === 8 && (tag !== "IHDR" || size !== 13))) {
        return invalid();
      }
      if (tag === "IHDR") {
        if (offset !== 8) return invalid();
        dimensions(b.readUInt32BE(offset + 8), b.readUInt32BE(offset + 12));
      }
      if (tag === "acTL") return invalid();
      if (["IHDR", "PLTE", "IDAT", "tRNS", "IEND"].includes(tag)) {
        pieces.push(b.subarray(offset, end));
      } else if (tag[0] === tag[0].toUpperCase()) return invalid();
      if (tag === "IDAT" && size) data = true;
      if (tag === "IEND") {
        return size === 0 && data && end === b.length
          ? Buffer.concat(pieces)
          : invalid();
      }
      offset = end;
    }
    return invalid();
  }
  if (mime !== "image/jpeg" || b.length < 4 || b.readUInt16BE(0) !== 0xffd8) {
    return invalid();
  }
  pieces.push(b.subarray(0, 2));
  let at = 2, frame = false, scan = false;
  while (at + 1 < b.length) {
    const start = at;
    if (b[at++] !== 255) return invalid();
    while (b[at] === 255) at++;
    const marker = b[at++];
    if (marker === 0xd9) {
      if (!frame || !scan || at !== b.length) return invalid();
      pieces.push(b.subarray(start, at));
      return Buffer.concat(pieces);
    }
    if (at + 2 > b.length) return invalid();
    const len = b.readUInt16BE(at), end = at + len;
    if (len < 2 || end > b.length) return invalid();
    if ([0xc0, 0xc1, 0xc2].includes(marker)) {
      if (len < 8) return invalid();
      dimensions(b.readUInt16BE(at + 3), b.readUInt16BE(at + 5));
      frame = true;
    }
    if (!(marker >= 0xe0 && marker <= 0xef) && marker !== 0xfe) {
      pieces.push(b.subarray(start, end));
    }
    at = end;
    if (marker === 0xda) {
      scan = true;
      while (at < b.length) {
        if (b[at] !== 255) {
          at++;
          continue;
        }
        const markerAt = at;
        while (b[at] === 255) at++;
        const next = b[at];
        if (next === 0 || (next >= 0xd0 && next <= 0xd7)) {
          at++;
          continue;
        }
        at = markerAt;
        break;
      }
      pieces.push(b.subarray(end, at));
    }
  }
  return invalid();
}

type PhotoHint = { line: number; address: string; x: number; y: number };
function opticalHints(raw: unknown): PhotoHint[] {
  if (!Array.isArray(raw) || raw.length > 32) return [];
  const hints: PhotoHint[] = [];
  for (const value of raw) {
    if (
      !record(value) || Object.keys(value).length !== 4 ||
      typeof value.line !== "number" || !Number.isInteger(value.line) ||
      value.line < 1 || value.line > 32 ||
      typeof value.x !== "number" || !Number.isInteger(value.x) ||
      value.x < 0 || value.x > 1000 ||
      typeof value.y !== "number" || !Number.isInteger(value.y) ||
      value.y < 0 || value.y > 1000 ||
      typeof value.address !== "string" ||
      !/^[B지하층호A-Z가-힣0-9 -]{3,32}$/u.test(value.address) ||
      hints.some(({ line }) => line === value.line)
    ) continue;
    const [address] = photoBoothEvidence(value.address);
    if (!address) continue;
    hints.push({ line: value.line, address, x: value.x, y: value.y });
  }
  return hints;
}
export async function modelInput(files: unknown) {
  if (!Array.isArray(files) || !files.length || files.length > newFileLimit) {
    throw new SummaryError(400, "input");
  }
  const ids: string[] = [], content: Item[] = [];
  const textIds = new Set<string>();
  let total = 0, documentChars = 0;
  const ocr = new Map<string, PhotoHint[]>();
  for (const f of files) {
    if (
      !record(f) || Object.keys(f).some((key) =>
        !["id", "mime", "data", "ocr"].includes(key)
      ) || typeof f.id !== "string" ||
      !/^[\w-]{1,64}$/.test(f.id) || ids.includes(f.id) ||
      typeof f.data !== "string" ||
      typeof f.mime !== "string" ||
      ![xlsx, textMime, "image/jpeg", "image/png"].includes(f.mime) ||
      (f.mime === textMime && "ocr" in f)
    ) {
      throw new SummaryError(400, "input");
    }
    const id = f.id;
    const sizeLimit = f.mime === textMime
      ? maxOrderTextLength * 3
      : 10 * 1024 * 1024;
    if (f.data.length > Math.ceil(sizeLimit / 3) * 4) {
      throw new SummaryError(413, "too_large", id);
    }
    const bytes = Buffer.from(f.data, "base64");
    total += bytes.length;
    if (total > batchLimit || bytes.length > 10 * 1024 * 1024) {
      throw new SummaryError(413, "too_large", id);
    }
    if (!bytes.length || bytes.toString("base64") !== f.data) {
      throw new SummaryError(400, "input", id);
    }
    ids.push(id);
    const hints = f.mime.startsWith("image/") ? opticalHints(f.ocr) : [];
    if (hints.length) {
      ocr.set(id, hints);
    }
    content.push({
      type: "input_text",
      text: "source_id = " + id + (hints.length
        ? "\nlocal_ocr_address_candidates = " + JSON.stringify(hints)
        : ""),
    });
    try {
      if (f.mime === xlsx || f.mime === textMime) {
        let text: string;
        if (f.mime === textMime) {
          const raw = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
          if (raw.length > maxOrderTextLength) {
            throw new SummaryError(413, "too_large", id);
          }
          if (!raw.trim() || /\p{Cc}/u.test(raw.replace(/[\t\r\n]/gu, ""))) {
            throw new SummaryError(422, "input", id);
          }
          // 원문 안의 줄바꿈·따옴표·source_id 표기를 원본 경계와 분리한다.
          textIds.add(id);
          text = JSON.stringify({ order_text: raw });
        } else {
          if (bytes.readUInt32BE(0) !== 0x504b0304) {
            throw Error("workbook");
          }
          text = JSON.stringify({ cells: await visibleCells(bytes) });
        }
        documentChars += text.length;
        if (documentChars > 160000) {
          throw new SummaryError(413, "too_large", id);
        }
        content.push({ type: "input_text", text });
      } else {
        const clean = imagePixels(bytes, f.mime);
        content.push({
          type: "input_image",
          image_url: "data:" + f.mime + ";base64," + clean.toString("base64"),
          detail: "high",
        });
      }
    } catch (e) {
      if (e instanceof SummaryError) {
        throw e;
      }
      throw new SummaryError(422, f.mime === xlsx ? "workbook" : "input", id);
    }
  }
  return { ids, content, ocr, textIds };
}
