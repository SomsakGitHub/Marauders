// In-memory stand-in for the parts of an R2 bucket that the Worker code calls, so no test reaches the real bucket.
// It behaves like R2 where the code depends on it: a list is sorted, paged by `pageSize` and continued with a cursor that
// names the last key already returned (so deleting a page does not disturb the next one), and one delete takes at most
// 1,000 keys. The account deletion code only ever looks at keys; the chat audio code also puts and gets the bytes. A test
// makes a call fail with `failNext`.

export const MAX_KEYS_PER_DELETE = 1000;

/** What a test can read back of a `put`'s options: the object's HTTP metadata. */
export type FakePutOptions = { httpMetadata?: { contentType?: string; cacheControl?: string } };

/** UTF-16 code unit order, the order `>` uses in `list`, so the sort and the cursor ("keys after this one") agree. */
function byKey(a: string, b: string): number {
  if (a === b) return 0;
  return a < b ? -1 : 1;
}

function bytesOf(value: string | Uint8Array): Uint8Array {
  return typeof value === "string" ? new TextEncoder().encode(value) : value;
}

export class FakeBucket {
  /** key -> body; a string for the objects a test only needs to exist, the bytes for the ones a route stores. */
  objects = new Map<string, string | Uint8Array>();
  /** How many keys one list call returns. */
  pageSize = 1000;
  /** Every call that reached the bucket, in order, failed ones included. */
  calls: Array<{ op: string; arg: unknown }> = [];

  private failures = { list: 0, delete: 0, put: 0, get: 0 };

  /** The next `times` calls of `op` throw; the call after that works again. */
  failNext(op: "list" | "delete" | "put" | "get", times: number): void {
    this.failures[op] = times;
  }

  async list(
    options: { prefix?: string; cursor?: string } = {},
  ): Promise<{ objects: { key: string }[]; truncated: boolean; cursor?: string }> {
    this.calls.push({ op: "list", arg: options });
    this.throwIfFailing("list");
    const after = options.cursor?.startsWith("after:") ? options.cursor.slice("after:".length) : undefined;
    const keys = [...this.objects.keys()]
      .filter((key) => key.startsWith(options.prefix ?? ""))
      .sort(byKey)
      .filter((key) => after === undefined || key > after);
    const page = keys.slice(0, this.pageSize);
    const truncated = keys.length > page.length;
    return {
      objects: page.map((key) => ({ key })),
      truncated,
      cursor: truncated ? `after:${page[page.length - 1]}` : undefined,
    };
  }

  async delete(keys: string | string[]): Promise<void> {
    this.calls.push({ op: "delete", arg: keys });
    this.throwIfFailing("delete", Array.isArray(keys) ? keys.join(", ") : keys);
    const list = Array.isArray(keys) ? keys : [keys];
    if (list.length > MAX_KEYS_PER_DELETE) {
      throw new Error(`R2 deletes at most ${MAX_KEYS_PER_DELETE} keys in one call, got ${list.length}`);
    }
    for (const key of list) {
      this.objects.delete(key);
    }
  }

  /** Stores a copy of the bytes under `key`. `calls` records the key, the size and the options, never the bytes. */
  async put(key: string, value: string | Uint8Array, options?: FakePutOptions): Promise<void> {
    this.calls.push({ op: "put", arg: { key, size: bytesOf(value).byteLength, options } });
    this.throwIfFailing("put", key);
    this.objects.set(key, typeof value === "string" ? value : value.slice());
  }

  /** The object as R2 answers one: a stream of its bytes and its size, or null when there is none. */
  async get(key: string): Promise<{ body: ReadableStream<Uint8Array>; size: number } | null> {
    this.calls.push({ op: "get", arg: key });
    this.throwIfFailing("get", key);
    const stored = this.objects.get(key);
    if (stored === undefined) return null;
    const bytes = bytesOf(stored).slice();
    const body = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(bytes);
        controller.close();
      },
    });
    return { body, size: bytes.byteLength };
  }

  /** A real storage error can name the key it failed on, so a failure here does too: a route that logs it leaks the key. */
  private throwIfFailing(op: "list" | "delete" | "put" | "get", keys?: string): void {
    if (this.failures[op] > 0) {
      this.failures[op] -= 1;
      throw new Error(`${op} failed (fake)${keys === undefined ? "" : `: ${keys}`}`);
    }
  }
}
