import { describe, expect, it } from "vitest";
import { decodeGzipPreview, makeBodyPayload } from "./payload";

const limit = 1024 * 1024;
const headers = [{ name: "Content-Encoding", value: "gzip" }];

async function gzip(text: string) {
  const stream = new Blob([text]).stream().pipeThrough(new CompressionStream("gzip"));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  return btoa(String.fromCharCode(...bytes));
}

async function preview(body: string) {
  const input = { body, encoding: "base64", headers };
  return makeBodyPayload({ ...input, preview: await decodeGzipPreview(body) })!;
}

describe("gzip request preview", () => {
  it("shows a complete body at the limit", async () => {
    const text = "a".repeat(limit);
    const payload = await preview(await gzip(text));
    expect(payload.displayText.length).toBe(limit);
    expect(payload.displayText).toBe(text);
    expect(payload.previewNotice).toBeUndefined();
  });

  it("ends an oversized preview at a complete character and keeps the captured bytes", async () => {
    const prefix = "a".repeat(limit - 1);
    const body = await gzip(prefix + "😀");
    const payload = await preview(body);
    expect(payload.displayText.length).toBe(prefix.length);
    expect(payload.displayText).toBe(prefix);
    expect(payload.previewNotice).toBe("Gzip preview truncated at 1 MiB");
    expect(payload.rawText).toBe(body);
  });

  it("uses the original capture for invalid gzip", async () => {
    const body = (await gzip("example")).slice(0, -4);
    const payload = await preview(body);
    expect(payload.displayText).toBe(body);
    expect(payload.previewNotice).toBeUndefined();
  });
});
