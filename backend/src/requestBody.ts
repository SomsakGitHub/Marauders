/** A request body over the size a route accepts; the route answers 413. */
export class RequestTooLarge extends Error {}

/** The request body as text; throws `RequestTooLarge` as soon as Content-Length, or the bytes read so far, pass `maxBytes`. */
export async function readBoundedText(request: Request, maxBytes: number): Promise<string> {
  if (Number(request.headers.get("content-length")) > maxBytes) throw new RequestTooLarge();
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > maxBytes) { await reader.cancel().catch(() => {}); throw new RequestTooLarge(); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  // Decoded once, like request.json(): a character split across two chunks survives, a BOM is dropped.
  return new TextDecoder().decode(bytes);
}
