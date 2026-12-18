import JSZip from "jszip";
import { SaxesParser } from "saxes";
import { posix } from "node:path";

type Attrs = Record<string, string>;
type Events = {
  open?: (name: string, attrs: Attrs) => void;
  close?: (name: string) => void;
  text?: (s: string) => void;
};
function xml(text: string, events: Events) {
  const parser = new SaxesParser();
  const local = (s: string) => s.split(":").pop()!;
  parser.on("doctype", () => {
    throw Error("unsupported XML");
  });
  parser.on(
    "opentag",
    (tag) => events.open?.(local(tag.name), tag.attributes as Attrs),
  );
  parser.on("closetag", (tag) => events.close?.(local(tag.name)));
  parser.on("text", (s) => events.text?.(s));
  parser.on("cdata", (s) => events.text?.(s));
  parser.write(text).close();
}

export async function visibleCells(bytes: Uint8Array) {
  const zip = await JSZip.loadAsync(bytes);
  if (Object.keys(zip.files).length > 2000) throw Error("workbook");
  let total = 0;
  async function read(path: string) {
    const entry = zip.file(path);
    if (!entry) throw Error("missing sheet");
    const chunks: Uint8Array[] = [];
    let length = 0;
    // JSZip 3.10 exposes the same byte stream on Deno without Node stream shims.
    const object = entry as typeof entry & {
      internalStream(kind: "uint8array"): JSZip.JSZipStreamHelper<Uint8Array>;
    };
    const stream = object.internalStream("uint8array");
    await new Promise<void>((resolve, reject) => {
      stream.on("error", reject);
      stream.on("end", resolve);
      stream.on("data", (chunk: Uint8Array) => {
        length += chunk.length;
        total += chunk.length;
        if (length > 4 * 1024 * 1024 || total > 12 * 1024 * 1024) {
          stream.pause();
          reject(Error("workbook too large"));
          return;
        }
        chunks.push(chunk);
      });
      stream.resume();
    });
    const data = new Uint8Array(length);
    let at = 0;
    for (const chunk of chunks) {
      data.set(chunk, at);
      at += chunk.length;
    }
    const encoding = data[0] === 255 && data[1] === 254
      ? "utf-16le"
      : data[0] === 254 && data[1] === 255
      ? "utf-16be"
      : "utf-8";
    return new TextDecoder(encoding, { fatal: true }).decode(data);
  }
  const relationships = new Map<string, string>();
  xml(await read("xl/_rels/workbook.xml.rels"), {
    open: (name, a) => {
      if (
        name !== "Relationship" || a.TargetMode === "External" ||
        !a.Type?.endsWith("/worksheet")
      ) return;
      const target = posix.normalize(
        a.Target.startsWith("/")
          ? a.Target.slice(1)
          : posix.join("xl", a.Target),
      );
      if (!target.startsWith("xl/worksheets/")) throw Error("sheet path");
      relationships.set(a.Id, target);
    },
  });
  const sheets: { name: string; path: string }[] = [];
  xml(await read("xl/workbook.xml"), {
    open: (name, a) => {
      if (name !== "sheet" || (a.state && a.state !== "visible")) return;
      const key = Object.keys(a).find((k) => k.endsWith(":id"));
      const path = key && relationships.get(a[key]);
      if (path && a.name) sheets.push({ name: a.name, path });
    },
  });
  const shared: string[] = [];
  if (zip.file("xl/sharedStrings.xml")) {
    let current = "", inText = false;
    xml(await read("xl/sharedStrings.xml"), {
      open: (n) => {
        if (n === "si") current = "";
        if (n === "t") inText = true;
      },
      text: (s) => {
        if (inText) current += s;
      },
      close: (n) => {
        if (n === "t") inText = false;
        if (n === "si") shared.push(current);
      },
    });
  }
  const cells: [string, string, string][] = [];
  let chars = 0;
  for (const sheet of sheets) {
    let rowHidden = false,
      cell: Attrs | undefined,
      value = "",
      inText = false,
      formula = false;
    const hiddenColumns: { min: number; max: number }[] = [];
    xml(await read(sheet.path), {
      open: (n, a) => {
        if (n === "row") rowHidden = ["1", "true"].includes(a.hidden);
        if (n === "col" && ["1", "true"].includes(a.hidden)) {
          hiddenColumns.push({ min: Number(a.min), max: Number(a.max) });
        }
        if (n === "c") {
          cell = a;
          value = "";
          formula = false;
        }
        if (
          cell && (n === "v" || (n === "t" && cell.t === "inlineStr"))
        ) inText = true;
        if (cell && n === "f") formula = true;
      },
      text: (s) => {
        if (inText) value += s;
      },
      close: (n) => {
        if (n === "row") rowHidden = false;
        if (n === "t" || n === "v") inText = false;
        if (n !== "c" || !cell) return;
        const { r, t } = cell;
        cell = undefined;
        const pos = /^([A-Z]{1,3})[1-9][0-9]{0,6}$/.exec(r);
        if (!pos) throw Error("bad cell");
        const col = [...pos[1]].reduce(
          (sum, c) => sum * 26 + c.charCodeAt(0) - 64,
          0,
        );
        if (
          rowHidden ||
          hiddenColumns.some((range) => col >= range.min && col <= range.max)
        ) return;
        if (formula) value = "[수식 셀 · 확인 필요]";
        else if (t === "s") {
          if (
            !/^\d+$/.test(value) || shared[Number(value)] === undefined
          ) throw Error("bad shared string");
          value = shared[Number(value)];
        }
        if (!value.trim()) return;
        chars += value.length;
        if (cells.length >= 3000 || chars > 100000) throw Error("cell limit");
        cells.push([sheet.name, r, value]);
      },
    });
  }
  if (!cells.length) throw Error("no visible cells");
  const privateLabel =
    /^(?:연락처|전화번호|휴대폰|이메일|전자우편|계좌번호|예금주|사업자등록번호|담당자명)$/;
  const detailLabel =
    /^(?:상품명|품명|색상|사이즈|수량|단가|금액|구분|거래구분)$/;
  const storeLabel =
    /^(?:시장명?|상가명?|도매처명?|상호명?|거래처명?|주소|도매처주소|위치|층|호수)$/;
  const excludedColumns = new Map<string, Set<string>>();
  const redacted: [string, string, string][] = [];
  let row: [string, string, string][] = [];
  function emit() {
    if (!row.length) return;
    const sheet = row[0][0];
    const column = (address: string) => address.replace(/[0-9]/g, "");
    // 상호 한 개가 ‘수량’처럼 보여도 열 전체를 지우거나 연락처 차단을 해제하지 않는다.
    const labels = row.map((c) => c[2].replace(/\s/g, ""));
    const known = new Set(
      labels.filter((s) =>
        storeLabel.test(s) || detailLabel.test(s) || privateLabel.test(s)
      ),
    );
    if (known.size >= 2) {
      const excluded = excludedColumns.get(sheet) ?? new Set<string>();
      for (const [i, label] of labels.entries()) {
        const col = column(row[i][1]);
        if (privateLabel.test(label) || detailLabel.test(label)) {
          excluded.add(col);
        } else if (storeLabel.test(label)) excluded.delete(col);
      }
      excludedColumns.set(sheet, excluded);
    } else if (labels.some((s) => privateLabel.test(s))) return;
    for (const [sheet, address, raw] of row) {
      if (
        excludedColumns.get(sheet)?.has(column(address)) ||
        /^(?:연락처|계좌번호|전화번호|예금주|이메일)\s*[:：]/.test(raw)
      ) continue;
      const value = raw.replace(
        /[\w.+-]+@[\w.-]+\.[a-z]{2,}/gi,
        "[연락처 생략]",
      )
        .replace(/\b01[016789][ -]?\d{3,4}[ -]?\d{4}\b/g, "[연락처 생략]");
      redacted.push([sheet, address, value]);
    }
  }
  for (const cell of cells) {
    if (
      row.length &&
      (row[0][0] !== cell[0] ||
        row[0][1].replace(/^[A-Z]+/, "") !== cell[1].replace(/^[A-Z]+/, ""))
    ) {
      emit();
      row = [];
    }
    row.push(cell);
  }
  emit();
  if (!redacted.length) throw Error("no order cells");
  return redacted;
}
