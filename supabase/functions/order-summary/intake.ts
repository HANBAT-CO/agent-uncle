import { record, SummaryError } from "./contract.ts";

const fragmentLimit = 524288;
const windowSize = 3;
type Rpc = (
  name: string,
  body: unknown,
  signal: AbortSignal,
) => Promise<unknown>;
const unavailable = () => new SummaryError(503, "unavailable");

async function windowed<T, U>(items: T[], task: (item: T) => Promise<U>) {
  const result: U[] = [];
  for (let i = 0; i < items.length; i += windowSize) {
    const responses = await Promise.allSettled(
      items.slice(i, i + windowSize).map(task),
    );
    for (const response of responses) {
      if (response.status === "rejected") throw response.reason;
      result.push(response.value);
    }
  }
  return result;
}

export async function stagedUpload(
  rpc: Rpc,
  actor: string,
  key: string,
  digest: string,
  sources: string[],
  groups: unknown[][],
  signal: AbortSignal,
  isId: (id: string) => boolean,
): Promise<unknown> {
  const encoded = groups.map((group) => JSON.stringify(group));
  // The validation gate only permits ASCII ids, MIME values and base64.
  if (encoded.some((group) => /[^\x00-\x7f]/u.test(group))) {
    throw new SummaryError(400, "input");
  }
  const upload = await rpc("begin_upload", {
    actor,
    client_key: key,
    payload_digest: digest,
    sources,
    sizes: encoded.map((group) => group.length),
    file_counts: groups.map((group) => group.length),
  }, signal);
  if (record(upload) && typeof upload.error === "string") return upload;
  if (record(upload) && record(upload.snapshot)) return upload.snapshot;
  if (
    !record(upload) || typeof upload.upload_id !== "string" ||
    !isId(upload.upload_id) || !Array.isArray(upload.uploaded)
  ) throw unavailable();
  const uploadId = upload.upload_id;
  const done = new Set<string>();
  for (const part of upload.uploaded) {
    if (
      !Array.isArray(part) || part.length !== 2 ||
      !part.every((v) => Number.isInteger(v) && v > 0)
    ) throw unavailable();
    done.add(part.join(":"));
  }
  const pending: { grp: number; seq: number; chunk: string }[] = [];
  for (const [g, document] of encoded.entries()) {
    for (let start = 0; start < document.length; start += fragmentLimit) {
      const seq = 1 + start / fragmentLimit;
      if (!done.has(`${g + 1}:${seq}`)) {
        pending.push({
          grp: g + 1,
          seq,
          chunk: document.slice(start, start + fragmentLimit),
        });
      }
    }
  }
  await windowed(pending, async (part) => {
    signal.throwIfAborted();
    const stored = await rpc("put_chunk", {
      actor,
      upload: uploadId,
      ...part,
    }, signal);
    if (!record(stored) || stored.saved !== true) {
      const key = record(stored) && typeof stored.error === "string"
        ? stored.error
        : "";
      if (key === "not_found") throw new SummaryError(404, "not_found");
      if (key === "conflict") throw new SummaryError(409, "conflict");
      throw unavailable();
    }
  });
  return await rpc("publish_upload", { actor, upload: uploadId }, signal);
}

export async function readStagedPacket(
  rpc: Rpc,
  job: string,
  ordinal: number,
  lease: string,
  packet: unknown,
): Promise<unknown[]> {
  if (Array.isArray(packet)) return packet;
  if (
    !record(packet) || packet.staged !== true ||
    !Number.isInteger(packet.fragments) || Number(packet.fragments) < 1 ||
    Number(packet.fragments) > 54
  ) throw unavailable();
  // A lost read acknowledgment cannot re-enqueue or call the model again.
  const signal = AbortSignal.timeout(20_000);
  const fragments = await windowed(
    Array.from({ length: Number(packet.fragments) }, (_, i) => i + 1),
    async (fragment) => {
      const data = await rpc(
        "read_chunk",
        { job_id: job, seq: ordinal, lease_id: lease, fragment },
        signal,
      );
      if (
        typeof data !== "string" || data.length < 1 ||
        data.length > fragmentLimit
      ) throw unavailable();
      return data;
    },
  );
  const parsed: unknown = JSON.parse(fragments.join(""));
  if (!Array.isArray(parsed) || parsed.length < 1 || parsed.length > 4) {
    throw unavailable();
  }
  return parsed;
}
