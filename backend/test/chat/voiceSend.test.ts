import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, it, mock } from "node:test";

import worker, { type Env } from "../../src/index";
import { readBoundedBytes, readBoundedText, RequestTooLarge } from "../../src/requestBody";
import {
  CHAT_VOICE_BODY_MAX_CHARS, CHAT_VOICE_FILE_MAX_BYTES, CHAT_VOICE_MAX_MS, CHAT_VOICE_REQUEST_MAX_BYTES,
} from "../../src/routes/chatVoice";
import { FakeBucket, type FakePutOptions } from "../fakes/bucket";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import {
  ALICE, CLIENT_ID, MESSAGE_ID, VIEWER, callVoice, databaseError, folded, m4a, statement, tokenFor, voiceEnv, voiceForm,
} from "./support";

// POST /v1/chats/{handle}/voice: the audio goes to R2 first, then ONE statement decides whether a message is stored, and the
// new object is deleted whenever it was not. The fake driver runs no SQL and the fake bucket keeps the bytes in memory, so
// what is proven here is the order of the calls, what each one was given and what the route answers; the SQL itself is
// proven by its text in voiceReads.test.ts and on a real PostgreSQL in the Rollout's PGlite step.

const PATH = "/v1/chats/@alice/voice";
const CREATED_AT = "2026-12-01T10:00:00.123Z";
/** The transcript `voiceForm` sends by default, and what the scripted statement answers as the stored one. */
const TRANSCRIPT = voiceForm().get("body") as string;
/** The one line the route logs when it keeps an object because it cannot tell whether the message was stored. */
const KEPT_LINE = "chats voice send outcome unknown, audio kept";
/** The spec's limits, written out here so a change to the Worker's constants has to change a test too. */
const REQUEST_CAP = 1.25 * 1024 * 1024;
const FILE_MAX = 1_000_000;

/** What happened, in order: the bucket's put and delete, the rate limit's counter and the send statement. */
const journal: string[] = [];

class JournalBucket extends FakeBucket {
  override async put(key: string, value: string | Uint8Array, options?: FakePutOptions): Promise<void> {
    journal.push("r2:put");
    return super.put(key, value, options);
  }

  override async delete(keys: string | string[]): Promise<void> {
    journal.push("r2:delete");
    return super.delete(keys);
  }
}

const newBucket = () => new JournalBucket();

type Script = {
  /** The account the handle names, with no block either way; null for none. */
  peerId?: string | null;
  /** Whether the two follow each other. */
  mutual?: boolean;
  /** Where the answered message came from: a stored one with the same client id, the new one, or none. */
  source?: "existing" | "sent" | null;
  sendError?: Error;
  rateCount?: number;
};

/** Answers the rate limit's counter and the send statement, told apart by their SQL text, and journals both. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) {
      journal.push("sql:rate");
      return [{ count: s.rateCount ?? 1 }];
    }
    if (/INSERT INTO chat_messages/.test(query.text)) {
      journal.push("sql:send");
      if (s.sendError) throw s.sendError;
      const source = s.source === undefined ? "sent" : s.source;
      const message = source === null
        ? { id: null, body: null, language: null, created_at: null, sender_user_id: null, client_id: null, audio_duration_ms: null }
        : { id: MESSAGE_ID, body: TRANSCRIPT, language: "th", created_at: CREATED_AT, sender_user_id: VIEWER, client_id: CLIENT_ID, audio_duration_ms: 12000 };
      return [{ peer_id: s.peerId === undefined ? ALICE : s.peerId, mutual: s.mutual ?? true, source, ...message }];
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function writes(): Query[] {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

/** The keys the bucket was asked to put, in order. */
function putKeys(bucket: FakeBucket): string[] {
  return bucket.calls.flatMap((call) => (call.op === "put" ? [(call.arg as { key: string }).key] : []));
}

/** The keys the bucket was asked to delete, in order. */
function deletedKeys(bucket: FakeBucket): unknown[] {
  return bucket.calls.flatMap((call) => (call.op === "delete" ? [call.arg] : []));
}

/** What the send statement was bound to store, read at the places of its `INSERT ... SELECT` list (the n-th `?` is `values[n]`). */
function stored(query: Query | undefined): { body: unknown; language: unknown; clientId: unknown; audioKey: unknown; durationMs: unknown } {
  assert.ok(query, "no send statement ran");
  const text = folded(query.text);
  const list = /INSERT INTO chat_messages \([^)]*\) SELECT c\.id, (.*?) FROM convo c/.exec(text);
  assert.ok(list, "the send statement has no INSERT INTO chat_messages ... SELECT list");
  assert.equal((list[1].match(/\?/g) ?? []).length, 6, "the list holds the sender, the body, the language, the client id, the key and the length");
  const first = (text.slice(0, list.index).match(/\?/g) ?? []).length;
  const [, body, language, clientId, audioKey, durationMs] = query.values.slice(first, first + 6);
  return { body, language, clientId, audioKey, durationMs };
}

/** A refusal stores nothing: the bucket was not touched and the only statement is the rate limit's counter. */
function assertNothingStored(bucket: FakeBucket, label: string): void {
  assert.deepEqual(bucket.calls, [], `${label}: the bucket was touched`);
  assert.deepEqual(queries.map((query) => /rate_limit_counters/.test(query.text)), [true], `${label}: a statement besides the rate limit's ran`);
}

const audioFile = (bytes: Uint8Array, name = "voice.m4a", type = "audio/mp4") => new File([bytes], name, { type });

async function viewerToken(): Promise<string> {
  return tokenFor(VIEWER);
}

// Every line the Worker writes to the console is kept for the test instead of reaching the output, and none may hold the
// key of an audio object or what a person said: the rule holds for every test in this file, whatever it is about.
const logged: string[] = [];
const levels = ["log", "info", "warn", "error", "debug"] as const;
const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<(typeof levels)[number], typeof console.log>;

function withCleanScene(): void {
  beforeEach(() => {
    resetFakeNeon();
    journal.length = 0;
    logged.length = 0;
    for (const level of levels) console[level] = (...args: unknown[]) => void logged.push(args.map(String).join(" "));
  });
  afterEach(() => {
    for (const level of levels) console[level] = realConsole[level];
    for (const line of logged) {
      assert.ok(!line.includes("chat-audio"), `a log line holds the audio key: ${line}`);
      assert.ok(!line.includes(TRANSCRIPT), `a log line holds the transcript: ${line}`);
    }
  });
}

const ownVoiceMessage = {
  id: MESSAGE_ID,
  body: TRANSCRIPT,
  language: "th",
  createdAt: CREATED_AT,
  fromViewer: true,
  clientId: CLIENT_ID,
  voice: { durationMs: 12000 },
};

type Refusal = {
  name: string;
  status: number;
  /** The exact text of `error`; a row leaves it out when the spec leaves the wording free. */
  error?: string;
  path?: string;
  form?: () => FormData;
  /** A body that is not a form, with the headers it comes with. */
  raw?: string;
  headers?: Record<string, string>;
};

/** A form with one field taken out. */
function without(field: string, form: FormData = voiceForm()): FormData {
  form.delete(field);
  return form;
}

const refusals: Refusal[] = [
  { name: "a handle that is reserved", path: "/v1/chats/@me/voice", status: 400, error: "invalid handle" },
  { name: "a handle that does not decode", path: "/v1/chats/%E0/voice", status: 400, error: "invalid handle" },
  {
    name: "a body that is not multipart", raw: JSON.stringify({ clientId: CLIENT_ID }), headers: { "content-type": "application/json" },
    status: 400, error: "expected multipart form data",
  },
  {
    name: "a multipart body that does not parse", raw: "not a form", headers: { "content-type": "multipart/form-data; boundary=x" },
    status: 400, error: "invalid multipart body",
  },
  {
    name: "a multipart type with no boundary", raw: "x", headers: { "content-type": "multipart/form-data" },
    status: 400, error: "invalid multipart body",
  },
  { name: "no file", form: () => voiceForm({ file: null }), status: 400 },
  { name: "a file field that is plain text", form: () => { const form = voiceForm({ file: null }); form.set("file", "ftypM4A"); return form; }, status: 400 },
  { name: "an empty file", form: () => voiceForm({ file: audioFile(new Uint8Array(0)) }), status: 422 },
  { name: "a file of 1,000,001 bytes", form: () => voiceForm({ file: audioFile(m4a(FILE_MAX + 1)) }), status: 422 },
  { name: "audio/mpeg named x.mp3", form: () => voiceForm({ file: audioFile(m4a(), "x.mp3", "audio/mpeg") }), status: 422 },
  { name: "no type and no .m4a name", form: () => voiceForm({ file: audioFile(m4a(), "voice", "") }), status: 422 },
  {
    name: "the right type with no ftyp in bytes 4 to 7",
    form: () => voiceForm({ file: audioFile(Uint8Array.from(m4a(), (byte, at) => (at === 4 ? "x".charCodeAt(0) : byte))) }), status: 422,
  },
  { name: "the right type and an ftyp that starts at byte 0", form: () => voiceForm({ file: audioFile(m4a().subarray(4)) }), status: 422 },
  { name: "the right type and fewer than 8 bytes", form: () => voiceForm({ file: audioFile(Uint8Array.of(0, 0, 0, 8, 0x66, 0x74, 0x79)) }), status: 422 },
  { name: "durationMs that is not a number", form: () => voiceForm({ durationMs: "abc" }), status: 400 },
  { name: "durationMs with a fraction", form: () => voiceForm({ durationMs: "12.5" }), status: 400 },
  { name: "durationMs that is empty", form: () => voiceForm({ durationMs: "" }), status: 400 },
  { name: "durationMs with an exponent", form: () => voiceForm({ durationMs: "1e3" }), status: 400 },
  { name: "durationMs in hex", form: () => voiceForm({ durationMs: "0x10" }), status: 400 },
  { name: "durationMs with a plus sign", form: () => voiceForm({ durationMs: "+5" }), status: 400 },
  { name: "durationMs with spaces", form: () => voiceForm({ durationMs: " 5 " }), status: 400 },
  { name: "durationMs that is not a safe integer", form: () => voiceForm({ durationMs: "99999999999999999999" }), status: 400 },
  { name: "durationMs that is missing", form: () => without("durationMs"), status: 400 },
  { name: "durationMs 0", form: () => voiceForm({ durationMs: "0" }), status: 422 },
  { name: "durationMs -5", form: () => voiceForm({ durationMs: "-5" }), status: 422 },
  { name: "durationMs 60001", form: () => voiceForm({ durationMs: "60001" }), status: 422 },
  { name: "a clientId that is not a UUID", form: () => voiceForm({ clientId: "abc" }), status: 400 },
  { name: "a clientId that is empty", form: () => voiceForm({ clientId: "" }), status: 400 },
  { name: "a clientId with a character too many", form: () => voiceForm({ clientId: `${CLIENT_ID}x` }), status: 400 },
  { name: "a clientId that is missing", form: () => without("clientId"), status: 400 },
  { name: "a body of 3,001 characters", form: () => voiceForm({ body: "x".repeat(3001) }), status: 422 },
  { name: "a body of 3,001 emoji", form: () => voiceForm({ body: "😀".repeat(3001) }), status: 422 },
  { name: "a body of nothing a reader can see", form: () => voiceForm({ body: "​" }), status: 422 },
  { name: "a body that is a file", form: () => { const form = voiceForm(); form.set("body", new File(["x"], "body.txt")); return form; }, status: 400 },
];

describe("POST /v1/chats/:handle/voice: validation matrix", () => {
  withCleanScene();

  for (const row of refusals) {
    it(`refuses ${row.name} with ${row.status} and stores nothing`, async () => {
      const bucket = newBucket();
      script();
      const res = await callVoice(row.path ?? PATH, await viewerToken(), row.raw ?? (row.form ?? voiceForm)(), bucket, row.headers);
      assert.equal(res.status, row.status);
      const answer = (await res.json()) as { error?: unknown };
      assert.equal(typeof answer.error, "string");
      assert.ok((answer.error as string).length > 0);
      if (row.error !== undefined) assert.equal(answer.error, row.error);
      assertNothingStored(bucket, row.name);
    });
  }
});

type Stored = { body: string; language: string | null; durationMs: number; clientId: string };
const defaults: Stored = { body: TRANSCRIPT, language: "th", durationMs: 12000, clientId: CLIENT_ID };

const acceptances: { name: string; form: () => FormData; stores?: Partial<Stored> }[] = [
  { name: "a file of exactly 1,000,000 bytes", form: () => voiceForm({ file: audioFile(m4a(FILE_MAX)) }) },
  { name: "application/octet-stream with a .m4a name", form: () => voiceForm({ file: audioFile(m4a(), "voice.m4a", "application/octet-stream") }) },
  { name: "an upper-case .M4A name", form: () => voiceForm({ file: audioFile(m4a(), "VOICE.M4A", "application/octet-stream") }) },
  { name: "audio/mp4 with no .m4a name", form: () => voiceForm({ file: audioFile(m4a(), "voice", "audio/mp4") }) },
  { name: "durationMs 1", form: () => voiceForm({ durationMs: "1" }), stores: { durationMs: 1 } },
  { name: "durationMs 60000", form: () => voiceForm({ durationMs: "60000" }), stores: { durationMs: 60000 } },
  { name: "a body of exactly 3,000 characters", form: () => voiceForm({ body: "x".repeat(3000) }), stores: { body: "x".repeat(3000) } },
  { name: "a body of exactly 3,000 emoji", form: () => voiceForm({ body: "😀".repeat(3000) }), stores: { body: "😀".repeat(3000) } },
  // A message that is audio only has no text to translate, so it stores no language, whatever language came with it.
  { name: "a body that is absent", form: () => without("body"), stores: { body: "", language: null } },
  { name: "a body of only spaces", form: () => voiceForm({ body: "   " }), stores: { body: "", language: null } },
  { name: "a body that is empty", form: () => voiceForm({ body: "" }), stores: { body: "", language: null } },
  { name: "an audio-only message that arrives with language=th", form: () => voiceForm({ body: "", language: "th" }), stores: { body: "", language: null } },
  { name: "a transcript with language=th", form: () => voiceForm({ body: "hello", language: "th" }), stores: { body: "hello", language: "th" } },
  { name: "a body with spaces around its text", form: () => voiceForm({ body: "  hello  " }), stores: { body: "hello" } },
  { name: "a language the app cannot translate", form: () => voiceForm({ language: "xx" }), stores: { language: null } },
  { name: "a language that is absent", form: () => without("language"), stores: { language: null } },
  { name: "a language with a region", form: () => voiceForm({ language: "th-TH" }), stores: { language: "th" } },
  { name: "an upper-case clientId", form: () => voiceForm({ clientId: CLIENT_ID.toUpperCase() }), stores: { clientId: CLIENT_ID } },
];

describe("POST /v1/chats/:handle/voice: what is accepted", () => {
  withCleanScene();

  for (const row of acceptances) {
    it(`accepts ${row.name} and hands the statement what it stores`, async () => {
      const bucket = newBucket();
      script();
      const res = await callVoice(PATH, await viewerToken(), row.form(), bucket);
      assert.equal(res.status, 201);
      const sent = stored(statement(/INSERT INTO chat_messages/));
      const expected = { ...defaults, ...row.stores };
      assert.deepEqual(
        { body: sent.body, language: sent.language, durationMs: sent.durationMs, clientId: sent.clientId },
        expected,
      );
      assert.equal(putKeys(bucket).length, 1);
    });
  }

  it("finds the account by its handle whatever the case", async () => {
    const bucket = newBucket();
    script();
    assert.equal((await callVoice("/v1/chats/@Alice/voice", await viewerToken(), voiceForm(), bucket)).status, 201);
    assert.ok(statement(/INSERT INTO chat_messages/)?.values.includes("@alice"));
  });

  it("decodes the handle of the path: %40alice is @alice", async () => {
    const bucket = newBucket();
    script();
    assert.equal((await callVoice("/v1/chats/%40alice/voice", await viewerToken(), voiceForm(), bucket)).status, 201);
    assert.ok(statement(/INSERT INTO chat_messages/)?.values.includes("@alice"));
  });

  it("reads a multipart body written by hand, as the app writes one, under a content type in any case", async () => {
    const boundary = "Boundary-0F5E6A1C";
    // Every byte of the file is below 0x80, so the text below is the file's bytes once it is sent as UTF-8.
    const audio = String.fromCharCode(...m4a(64));
    const part = (disposition: string, headers: string[], value: string) =>
      [`--${boundary}`, `Content-Disposition: form-data; ${disposition}`, ...headers, "", value].join("\r\n");
    const body = [
      part('name="file"; filename="voice.m4a"', ["Content-Type: audio/mp4"], audio),
      part('name="clientId"', [], CLIENT_ID),
      part('name="durationMs"', [], "4500"),
      part('name="body"', [], "hello"),
      `--${boundary}--`,
      "",
    ].join("\r\n");
    const bucket = newBucket();
    script();
    const res = await callVoice(PATH, await viewerToken(), body, bucket, { "content-type": `Multipart/Form-Data; boundary=${boundary}` });
    assert.equal(res.status, 201);
    const sent = stored(statement(/INSERT INTO chat_messages/));
    assert.deepEqual({ body: sent.body, durationMs: sent.durationMs, language: sent.language }, { body: "hello", durationMs: 4500, language: null });
    assert.deepEqual(bucket.objects.get(putKeys(bucket)[0]), m4a(64));
  });
});

describe("POST /v1/chats/:handle/voice: the size of the request", () => {
  withCleanScene();

  /** A body of `chunks` pieces of `size` bytes that counts how many were asked for and whether it was cancelled. */
  function countingBody(chunks: number, size: number) {
    const seen = { pulls: 0, cancelled: false };
    const body = new ReadableStream<Uint8Array>({
      pull(controller) {
        seen.pulls += 1;
        controller.enqueue(new Uint8Array(size));
        if (seen.pulls === chunks) controller.close();
      },
      cancel() {
        seen.cancelled = true;
      },
    }, { highWaterMark: 0 });
    return { body, seen };
  }

  function streamed(path: string, headers: Record<string, string>, body: ReadableStream<Uint8Array>, token: string): Request {
    return new Request(`https://api.test${path}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "content-type": "multipart/form-data; boundary=x", ...headers },
      body,
      duplex: "half",
    } as RequestInit);
  }

  it("answers 413 to a Content-Length over 1.25 MB and never reads the body", async () => {
    const bucket = newBucket();
    script();
    const { body, seen } = countingBody(4, 1024);
    const request = streamed(PATH, { "content-length": String(REQUEST_CAP + 1) }, body, await viewerToken());
    const res = await worker.fetch(request, voiceEnv(bucket));
    assert.equal(res.status, 413);
    assert.deepEqual(await res.json(), { error: "request too large" });
    assert.equal(seen.pulls, 0, "the body was read");
    assert.equal(request.bodyUsed, false);
    assertNothingStored(bucket, "413");
  });

  it("answers 413 to a body with no length that streams past 1.25 MB, and stops reading there", async () => {
    const bucket = newBucket();
    script();
    const { body, seen } = countingBody(40, 64 * 1024);
    const res = await worker.fetch(streamed(PATH, {}, body, await viewerToken()), voiceEnv(bucket));
    assert.equal(res.status, 413);
    assert.deepEqual(await res.json(), { error: "request too large" });
    assert.ok(seen.cancelled, "the stream was not cancelled");
    assert.ok(seen.pulls < 40, `the whole body was read (${seen.pulls} pieces)`);
    assertNothingStored(bucket, "413 streamed");
  });

  it("reads a body of exactly 1.25 MB, announced or not, and answers 413 to one byte more", async () => {
    const headers = { "content-type": "multipart/form-data; boundary=x" };
    const token = await viewerToken();
    for (const announced of [false, true]) {
      resetFakeNeon();
      script();
      const exact = await callVoice(PATH, token, "x".repeat(REQUEST_CAP), newBucket(), announced ? { ...headers, "content-length": String(REQUEST_CAP) } : headers);
      assert.equal(exact.status, 400, `exactly the cap is read (announced: ${announced}), and it is not a form`);
      assert.deepEqual(await exact.json(), { error: "invalid multipart body" });

      resetFakeNeon();
      script();
      const bucket = newBucket();
      const over = await callVoice(PATH, token, "x".repeat(REQUEST_CAP + 1), bucket, announced ? { ...headers, "content-length": String(REQUEST_CAP + 1) } : headers);
      assert.equal(over.status, 413, `one byte over (announced: ${announced})`);
      assertNothingStored(bucket, "one byte over");
    }
  });

  it("checks the handle before the size: a bad handle with a body over the cap is 400 and the body is not read", async () => {
    const bucket = newBucket();
    script();
    const { body, seen } = countingBody(4, 1024);
    const res = await worker.fetch(streamed("/v1/chats/@me/voice", { "content-length": String(REQUEST_CAP + 1) }, body, await viewerToken()), voiceEnv(bucket));
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: "invalid handle" });
    assert.equal(seen.pulls, 0);
  });

  it("checks the size before the type: JSON over the cap is 413, not 400", async () => {
    const bucket = newBucket();
    script();
    const res = await callVoice(PATH, await viewerToken(), "y".repeat(REQUEST_CAP + 1), bucket, { "content-type": "application/json" });
    assert.equal(res.status, 413);
    assertNothingStored(bucket, "json over the cap");
  });
});

describe("POST /v1/chats/:handle/voice: a valid request", () => {
  withCleanScene();

  it("a valid request answers 201 with voice: { durationMs: 12000 } and the viewer's clientId", async () => {
    const bucket = newBucket();
    script();
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    assert.equal(res.status, 201);
    assert.equal(res.headers.get("cache-control"), "no-store");
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), { message: ownVoiceMessage });
    assert.equal(queries.length, 2, "the rate limit's statement and the send");
    // The key is in no part of the answer: not the body, not a header.
    const key = putKeys(bucket)[0];
    for (const part of [text, ...[...res.headers].flat()]) {
      assert.ok(!part.includes("chat-audio") && !part.includes(key), part);
    }
    // The object is kept: a message points to it.
    assert.ok(bucket.objects.has(key));
    assert.deepEqual(deletedKeys(bucket), []);
  });

  it("puts the audio before the send statement, under a random key that statement stores", async () => {
    const bucket = newBucket();
    script();
    const audio = m4a(5000);
    audio.fill(7, 12);
    assert.equal((await callVoice(PATH, await viewerToken(), voiceForm({ file: audioFile(audio) }), bucket)).status, 201);
    assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send"]);

    const puts = bucket.calls.filter((call) => call.op === "put");
    assert.equal(puts.length, 1);
    const { key, size, options } = puts[0].arg as { key: string; size: number; options: FakePutOptions };
    assert.match(key, /^chat-audio\/[0-9a-f-]{36}\.m4a$/);
    assert.equal(size, 5000);
    assert.deepEqual(options, { httpMetadata: { contentType: "audio/mp4", cacheControl: "private, no-store" } });
    // What is stored is the file's own bytes, not the multipart body around them.
    assert.deepEqual(bucket.objects.get(key), audio);
    // The statement is given that same key, with the length.
    const sent = stored(statement(/INSERT INTO chat_messages/));
    assert.equal(sent.audioKey, key);
    assert.equal(sent.durationMs, 12000);
  });

  it("puts a different key for every request", async () => {
    const bucket = newBucket();
    script();
    const token = await viewerToken();
    for (let sent = 0; sent < 3; sent++) {
      assert.equal((await callVoice(PATH, token, voiceForm(), bucket)).status, 201);
    }
    const keys = putKeys(bucket);
    assert.equal(keys.length, 3);
    assert.equal(new Set(keys).size, 3);
  });
});

describe("POST /v1/chats/:handle/voice: a message that was not stored", () => {
  withCleanScene();

  it("a replay answers 200 with the stored message and deletes the new object", async () => {
    const bucket = newBucket();
    script({ source: "existing" });
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { message: ownVoiceMessage });
    const key = putKeys(bucket)[0];
    assert.equal(bucket.objects.has(key), false, "the new object is still in the bucket");
    assert.equal(bucket.objects.size, 0);
    assert.deepEqual(deletedKeys(bucket), [key]);
    assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send", "r2:delete"], "the delete follows the statement");
    assert.equal(queries.length, 2);
  });

  it("answers a replay of two people who stopped following each other since", async () => {
    const bucket = newBucket();
    script({ source: "existing", mutual: false });
    assert.equal((await callVoice(PATH, await viewerToken(), voiceForm(), bucket)).status, 200);
    assert.equal(bucket.objects.size, 0);
  });

  const outcomes: { name: string; script: Script; status: number; error: string }[] = [
    { name: "not_found", script: { peerId: null, mutual: false, source: null }, status: 404, error: "profile not found" },
    { name: "self", script: { peerId: VIEWER.toUpperCase(), mutual: false, source: null }, status: 422, error: "cannot message yourself" },
    { name: "not_mutual", script: { mutual: false, source: null }, status: 403, error: "not mutual" },
    { name: "conflict", script: { mutual: true, source: null }, status: 409, error: "try again" },
  ];

  it("every outcome but sent deletes the new object", async () => {
    for (const outcome of outcomes) {
      resetFakeNeon();
      journal.length = 0;
      const bucket = newBucket();
      script(outcome.script);
      const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
      assert.equal(res.status, outcome.status, outcome.name);
      assert.deepEqual(await res.json(), { error: outcome.error }, outcome.name);
      const key = putKeys(bucket)[0];
      assert.equal(bucket.objects.size, 0, `${outcome.name}: the object is still in the bucket`);
      assert.deepEqual(deletedKeys(bucket), [key], outcome.name);
      assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send", "r2:delete"], outcome.name);
    }
  });

  it("a statement Postgres refused (a throw with a SQLSTATE) deletes the object and maps as text does", async () => {
    const cases: [Error, number, string, boolean][] = [
      [databaseError("23503", "chat_messages_sender_user_id_fkey"), 401, "account not found", false],
      [databaseError("23503", "chat_conversations_user_low_fkey"), 404, "profile not found", false],
      [databaseError("23503", "chat_conversations_user_high_fkey"), 404, "profile not found", false],
      [databaseError("23503", "some_other_fkey"), 500, "failed to send message", true],
      [databaseError("57014"), 500, "failed to send message", true],
      [databaseError("XX000"), 500, "failed to send message", true],
    ];
    for (const [failure, status, error, isLogged] of cases) {
      resetFakeNeon();
      journal.length = 0;
      logged.length = 0;
      const bucket = newBucket();
      script({ sendError: failure });
      const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
      const text = await res.text();
      assert.equal(res.status, status, failure.message);
      assert.deepEqual(JSON.parse(text), { error }, failure.message);
      assert.ok(!text.includes("secret-detail"), text);
      assert.equal(bucket.objects.size, 0, `${failure.message}: the object is still in the bucket`);
      assert.deepEqual(deletedKeys(bucket), putKeys(bucket), failure.message);
      assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send", "r2:delete"], failure.message);
      // The text route's own line, for a failure that is not the account going missing.
      assert.equal(logged.some((line) => line.startsWith("chats send failed")), isLogged, failure.message);
      // Postgres answered, so nothing is unknown: the line for an unknown outcome is not logged.
      assert.ok(!logged.includes(KEPT_LINE), `${failure.message}: ${logged.join(" | ")}`);
    }
  });
});

// A throw that carries no SQLSTATE did not come from Postgres refusing the statement: a timeout or a dropped connection can
// come after the statement committed, so the message may exist and the object may be its audio. Deleting it would leave a
// voice message whose audio is gone; keeping it costs at most an object nothing points to.
describe("POST /v1/chats/:handle/voice: a send whose outcome is unknown", () => {
  withCleanScene();

  /** A request whose statement throws `failure`: the answer, and the bucket and key to see what was left. */
  async function sendThatThrows(failure: Error) {
    const bucket = newBucket();
    script({ sendError: failure });
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    return { res, text: await res.text(), bucket, key: putKeys(bucket)[0] };
  }
  type Sent = Awaited<ReturnType<typeof sendThatThrows>>;

  /** The generic 500, the object where it was put, no delete asked for, and only the two lines the route writes for it. */
  function assertKept({ res, text, bucket, key }: Sent, failure: Error, label: string): void {
    assert.equal(res.status, 500, label);
    assert.deepEqual(JSON.parse(text), { error: "failed to send message" }, label);
    assert.ok(!text.includes(failure.message), `${label}: the answer repeats the error`);
    assert.ok(bucket.objects.has(key), `${label}: the object was deleted`);
    assert.deepEqual(deletedKeys(bucket), [], `${label}: a delete was asked for`);
    assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send"], label);
    // This route's one fixed line, and the text route's own line for a failed statement (`chatSendFailure`): nothing else.
    assert.equal(logged.filter((line) => line === KEPT_LINE).length, 1, `${label}: ${logged.join(" | ")}`);
    assert.equal(logged.filter((line) => line.startsWith("chats send failed")).length, 1, `${label}: ${logged.join(" | ")}`);
    assert.equal(logged.length, 2, `${label}: ${logged.join(" | ")}`);
    for (const line of logged) {
      assert.ok(!line.includes(key) && !line.includes("chat-audio/"), `${label}: a log line holds the key: ${line}`);
      assert.ok(!line.includes(TRANSCRIPT), `${label}: a log line holds the transcript: ${line}`);
      assert.ok(!line.toLowerCase().includes("alice"), `${label}: a log line holds the handle: ${line}`);
    }
  }

  /** The generic 500, and the object deleted after the statement, as for every outcome that stored nothing. */
  function assertDeleted({ res, text, bucket, key }: Sent, label: string): void {
    assert.equal(res.status, 500, label);
    assert.deepEqual(JSON.parse(text), { error: "failed to send message" }, label);
    assert.equal(bucket.objects.has(key), false, `${label}: the object was kept`);
    assert.deepEqual(deletedKeys(bucket), [key], label);
    assert.deepEqual(journal, ["sql:rate", "r2:put", "sql:send", "r2:delete"], label);
    assert.ok(!logged.includes(KEPT_LINE), `${label}: ${logged.join(" | ")}`);
  }

  it("a throw without a SQLSTATE keeps the object", async () => {
    const failures: [string, Error][] = [
      ["a plain Error", new Error("boom")],
      ["a TypeError from fetch", new TypeError("fetch failed")],
      ["a Node error with the code EPIPE", Object.assign(new Error("write EPIPE"), { code: "EPIPE" })],
    ];
    for (const [label, failure] of failures) {
      resetFakeNeon();
      journal.length = 0;
      logged.length = 0;
      assertKept(await sendThatThrows(failure), failure, label);
    }
  });

  it("a retry of an upload whose outcome was unknown replays the stored message and deletes only its own object", async () => {
    const bucket = newBucket();
    const token = await viewerToken();
    // The first try: the statement may have committed, and the answer never came.
    script({ sendError: new TypeError("fetch failed") });
    assert.equal((await callVoice(PATH, token, voiceForm(), bucket)).status, 500);
    const [first] = putKeys(bucket);
    assert.ok(bucket.objects.has(first), "the first object was deleted");
    // The retry carries the same clientId, and the statement answers the message the first try stored.
    resetFakeNeon();
    script({ source: "existing" });
    const res = await callVoice(PATH, token, voiceForm(), bucket);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { message: ownVoiceMessage });
    const [, second] = putKeys(bucket);
    assert.notEqual(second, first);
    assert.deepEqual(deletedKeys(bucket), [second]);
    assert.deepEqual([...bucket.objects.keys()], [first], "what is left is the object the stored message names");
  });

  // What counts as a SQLSTATE: five characters of capital letters and digits, at least one a digit, in a string `code`.
  const codeOf = (code: unknown): Error => Object.assign(new Error(`failure ${String(code)}`), { code });

  for (const code of ["XX000", "P0001", "0A000", "57014"]) {
    it(`deletes the object for the SQLSTATE ${code}`, async () => {
      assertDeleted(await sendThatThrows(codeOf(code)), code);
    });
  }

  // A refusal Postgres made about the statement itself: nothing was stored.
  for (const code of ["23514", "42703", "23503", "40001", "40P01"]) {
    it(`deletes the object for the refusal SQLSTATE ${code}`, async () => {
      assertDeleted(await sendThatThrows(codeOf(code)), code);
    });
  }

  // A SQLSTATE that says the connection or the server went away (class 08, class 57P) or that the commit's outcome is not
  // known (40003): the statement may have committed with only its answer lost, so the outcome is unknown, as for a throw
  // with no SQLSTATE.
  for (const code of ["08006", "08P01", "08007", "40003", "57P01"]) {
    it(`keeps the object for the SQLSTATE ${code}, whose outcome is unknown`, async () => {
      const failure = codeOf(code);
      assertKept(await sendThatThrows(failure), failure, code);
    });
  }

  const notSqlStates: [string, unknown][] = [
    ["EBUSY, a Node code with no digit", "EBUSY"],
    ["xx000, in lower case", "xx000"],
    ["5701, four characters", "5701"],
    ["570140, six characters", "570140"],
    ["empty", ""],
    ["57014 as a number", 57014],
  ];
  for (const [label, code] of notSqlStates) {
    it(`keeps the object for a code that is ${label}`, async () => {
      const failure = codeOf(code);
      assertKept(await sendThatThrows(failure), failure, label);
    });
  }
});

describe("POST /v1/chats/:handle/voice: storage", () => {
  withCleanScene();

  it("an R2 put failure answers 500 storage write failed and runs no statement but the rate limit's", async () => {
    const bucket = newBucket();
    script();
    bucket.failNext("put", 1);
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { error: "storage write failed" });
    assert.deepEqual(queries.map((query) => /rate_limit_counters/.test(query.text)), [true]);
    assert.equal(bucket.objects.size, 0);
    assert.deepEqual(deletedKeys(bucket), [], "nothing was written, so nothing is deleted");
    assert.equal(logged.length, 1, "one line says it failed");
    const attempted = putKeys(bucket)[0];
    assert.ok(!logged[0].includes(attempted), logged[0]);
  });

  it("answers 503 and stores nothing when the database is not configured", async () => {
    const bucket = newBucket();
    script();
    const res = await worker.fetch(new Request(`https://api.test${PATH}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${await viewerToken()}` },
      body: voiceForm(),
    }), { ...voiceEnv(bucket), DATABASE_URL: "" } as Env);
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "service configuration incomplete" });
    assert.equal(queries.length, 0);
    assert.deepEqual(bucket.calls, []);
  });

  it("answers 503 and stores nothing when there is no bucket", async () => {
    script();
    const res = await worker.fetch(new Request(`https://api.test${PATH}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${await viewerToken()}` },
      body: voiceForm(),
    }), { ...voiceEnv(newBucket()), VIDEOS: undefined } as unknown as Env);
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "storage is not configured" });
    assert.deepEqual(queries.map((query) => /rate_limit_counters/.test(query.text)), [true]);
  });

  it("a cleanup that fails three times does not change the answer", async () => {
    const bucket = newBucket();
    script({ mutual: true, source: null });
    bucket.failNext("delete", 3);
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    assert.equal(res.status, 409);
    assert.deepEqual(await res.json(), { error: "try again" });
    // Three tries at the same key, then it is left: the object stays.
    const key = putKeys(bucket)[0];
    assert.deepEqual(deletedKeys(bucket), [key, key, key]);
    assert.ok(bucket.objects.has(key));
    // One fixed line says so, and it names neither the object nor what was said.
    assert.equal(logged.length, 1, logged.join("\n"));
    assert.ok(!logged[0].includes(key) && !logged[0].includes("chat-audio") && !logged[0].includes(TRANSCRIPT), logged[0]);
  });

  it("a cleanup that fails after a thrown statement answers as the throw does", async () => {
    const bucket = newBucket();
    script({ sendError: databaseError("57014") });
    bucket.failNext("delete", 3);
    const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { error: "failed to send message" });
    assert.equal(deletedKeys(bucket).length, 3);
    assert.equal(logged.length, 2, "the failed send and the failed cleanup, one line each");
  });

  it("a cleanup that fails twice and then works deletes the object", async () => {
    const bucket = newBucket();
    script({ mutual: true, source: null });
    bucket.failNext("delete", 2);
    assert.equal((await callVoice(PATH, await viewerToken(), voiceForm(), bucket)).status, 409);
    assert.equal(deletedKeys(bucket).length, 3);
    assert.equal(bucket.objects.size, 0);
    assert.deepEqual(logged, []);
  });
});

describe("POST /v1/chats/:handle/voice: who may send, and how often", () => {
  withCleanScene();

  it("answers 401 without a session and runs nothing", async () => {
    const bucket = newBucket();
    script();
    const res = await callVoice(PATH, null, voiceForm(), bucket);
    assert.equal(res.status, 401);
    assert.equal(queries.length, 0);
    assert.deepEqual(bucket.calls, []);
  });

  it("the rate limit counts each sender's voice messages in 60-second windows and answers 429 past 10", async () => {
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-01T10:07:20.000Z") });
    try {
      const bucket = newBucket();
      script({ rateCount: 11 });
      const res = await callVoice(PATH, await viewerToken(), voiceForm(), bucket);
      assert.equal(res.status, 429);
      assert.equal(res.headers.get("retry-after"), "40");
      const counter = statement(/rate_limit_counters/);
      assert.equal(counter?.values[0], `chat-voice-send:${VIEWER}`);
      // A 60-second window: it starts on the minute.
      assert.equal(counter?.values[1], "2026-12-01T10:07:00.000Z");
      assert.equal(writes().length, 0);
      assert.deepEqual(bucket.calls, [], "a limited request is not stored");

      resetFakeNeon();
      script({ rateCount: 10 });
      assert.equal((await callVoice(PATH, await viewerToken(), voiceForm(), newBucket())).status, 201, "the tenth is served");
    } finally {
      mock.timers.reset();
    }
  });
});

describe("the voice route's limits", () => {
  it("are the spec's values", () => {
    assert.equal(CHAT_VOICE_REQUEST_MAX_BYTES, REQUEST_CAP);
    assert.equal(CHAT_VOICE_FILE_MAX_BYTES, FILE_MAX);
    assert.equal(CHAT_VOICE_MAX_MS, 60_000);
    assert.equal(CHAT_VOICE_BODY_MAX_CHARS, 3000);
  });
});

describe("readBoundedBytes", () => {
  const post = (body?: ReadableStream<Uint8Array>, headers: Record<string, string> = {}) =>
    new Request("https://api.test/x", { method: "POST", headers, body, duplex: "half" } as RequestInit);

  /** A body that is sent in the given pieces, as a network sends it. */
  const inPieces = (...pieces: Uint8Array[]) => new ReadableStream<Uint8Array>({
    start(controller) {
      for (const piece of pieces) controller.enqueue(piece);
      controller.close();
    },
  });

  it("returns the bytes of a body that is exactly the bound, in order, across pieces", async () => {
    const bytes = await readBoundedBytes(post(inPieces(Uint8Array.of(1, 2, 3), Uint8Array.of(4), Uint8Array.of(5, 6))), 6);
    assert.deepEqual([...bytes], [1, 2, 3, 4, 5, 6]);
  });

  it("returns no bytes for a request with no body", async () => {
    const bytes = await readBoundedBytes(new Request("https://api.test/x", { method: "POST" }), 6);
    assert.equal(bytes.byteLength, 0);
  });

  it("throws RequestTooLarge for a Content-Length over the bound, without reading the body", async () => {
    let pulls = 0;
    const body = new ReadableStream<Uint8Array>({ pull() { pulls += 1; } }, { highWaterMark: 0 });
    await assert.rejects(readBoundedBytes(post(body, { "content-length": "7" }), 6), RequestTooLarge);
    assert.equal(pulls, 0);
  });

  it("throws RequestTooLarge as soon as the bytes read pass the bound, and cancels the body", async () => {
    let cancelled = false;
    let pulls = 0;
    const body = new ReadableStream<Uint8Array>({
      pull(controller) {
        pulls += 1;
        controller.enqueue(new Uint8Array(4));
      },
      cancel() {
        cancelled = true;
      },
    }, { highWaterMark: 0 });
    await assert.rejects(readBoundedBytes(post(body), 6), RequestTooLarge);
    assert.ok(cancelled);
    assert.equal(pulls, 2, "the second piece passes the bound and nothing more is read");
  });

  it("readBoundedText still decodes once: a character split across two pieces survives and a BOM is dropped", async () => {
    // U+FEFF then "สวัสดี", cut in the middle of the first Thai character (three bytes each).
    const encoded = new TextEncoder().encode("﻿สวัสดี");
    const text = await readBoundedText(post(inPieces(encoded.subarray(0, 5), encoded.subarray(5))), 100);
    assert.equal(text, "สวัสดี");
    await assert.rejects(readBoundedText(post(inPieces(encoded)), 5), RequestTooLarge);
  });
});
