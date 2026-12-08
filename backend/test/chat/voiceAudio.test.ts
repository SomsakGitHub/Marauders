import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, it, mock } from "node:test";

import worker, { type Env } from "../../src/index";
import { FakeBucket } from "../fakes/bucket";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { BOB, MESSAGE_ID, VIEWER, assertHiddenRule, blockRule, databaseError, folded, m4a, statement, tokenFor, voiceEnv } from "./support";

// GET /v1/chats/{handle}/messages/{messageId}/audio: the audio of a voice message, for the two people of its conversation
// and nobody else. The fake driver runs no SQL, so who may read is proven here by the text and the values of the one
// lookup statement and by what the route does with each answer it can give; the SQL itself is proven on a real PostgreSQL
// in the Rollout's PGlite step. The fake bucket keeps the bytes in memory.

/** The object a voice message is stored under; no answer, header or log line may ever hold it. */
const KEY = "chat-audio/0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d.m4a";
const PATH = `/v1/chats/@alice/messages/${MESSAGE_ID}/audio`;
/** What is stored under `KEY`, and what a participant must be sent back, byte for byte. */
const AUDIO = m4a(3000);
/** The one line the route logs when the bucket throws. */
const GET_FAILED_LINE = "chats audio get failed";

type Script = {
  /** What the lookup answers: the key, a visible person with no such voice message (a null key), or no visible person (no row). */
  lookup?: "ok" | "no_message" | "no_person";
  /** The lookup statement throws. */
  lookupError?: Error;
  rateCount?: number;
};

/** Answers the rate limit's counter and the lookup, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (/audio_key/.test(query.text)) {
      if (s.lookupError) throw s.lookupError;
      switch (s.lookup ?? "ok") {
        case "ok": return [{ audio_key: KEY }];
        case "no_message": return [{ audio_key: null }];
        case "no_person": return [];
      }
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function lookups(): Query[] {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

/** A request refused before anything is read: no statement ran but the rate limit's counter, and the bucket was not touched. */
function assertNothingRead(bucket: FakeBucket, label: string): void {
  assert.deepEqual(lookups(), [], `${label}: a statement besides the rate limit's ran`);
  assert.deepEqual(bucket.calls, [], `${label}: the bucket was touched`);
}

/**
 * The fake bucket with two additions this file needs. It keeps every argument list `get` was given: R2 honors a `range` or a
 * condition in them and the fake does not, so a route that forwarded the client's `Range` would otherwise go unseen. And it
 * answers `head`, the call the public media route makes before it serves anything, so a route that got that far shows in
 * `calls` instead of as a missing method.
 */
class AudioBucket extends FakeBucket {
  getArguments: unknown[][] = [];

  override async get(key: string, ...options: unknown[]) {
    this.getArguments.push([key, ...options]);
    return super.get(key);
  }

  async head(key: string): Promise<{ size: number; etag: string; httpMetadata: { contentType: string } } | null> {
    this.calls.push({ op: "head", arg: key });
    const stored = this.objects.get(key);
    return stored === undefined ? null : { size: stored.length, etag: "fake", httpMetadata: { contentType: "audio/mp4" } };
  }
}

/** A bucket that holds the audio of the voice message the lookup names. */
function bucketWithAudio(): AudioBucket {
  const bucket = new AudioBucket();
  bucket.objects.set(KEY, AUDIO);
  return bucket;
}

/**
 * One request through the real router with `bucket` bound as the R2 bucket (`callVoice` of support.ts is a POST). A test sets
 * the method, or takes a binding out of the environment, through `options`. No answer is ever 403: the route would tell a
 * person who may not read a message that it exists, so every response of every test in this file is checked for it here.
 */
async function callAudio(
  path: string,
  token: string | null,
  bucket: FakeBucket,
  headers: Record<string, string> = {},
  options: { method?: string; env?: Partial<Record<keyof Env, unknown>> } = {},
): Promise<Response> {
  const response = await worker.fetch(new Request(`https://api.test${path}`, {
    method: options.method ?? "GET",
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
  }), { ...voiceEnv(bucket), ...options.env } as Env);
  assert.notEqual(response.status, 403, `${path} answered 403, which says the message exists`);
  return response;
}

async function viewerToken(): Promise<string> {
  return tokenFor(VIEWER);
}

// Every line the Worker writes to the console is kept for the test instead of reaching the output, and none may hold the
// key of an audio object: the rule holds for every test in this file, whatever it is about.
const logged: string[] = [];
const levels = ["log", "info", "warn", "error", "debug"] as const;
const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<(typeof levels)[number], typeof console.log>;

function withCleanScene(): void {
  beforeEach(() => {
    resetFakeNeon();
    logged.length = 0;
    for (const level of levels) console[level] = (...args: unknown[]) => void logged.push(args.map(String).join(" "));
  });
  afterEach(() => {
    for (const level of levels) console[level] = realConsole[level];
    for (const line of logged) assert.ok(!line.includes("chat-audio"), `a log line holds the audio key: ${line}`);
  });
}

describe("GET /v1/chats/:handle/messages/:messageId/audio: the audio of a participant", () => {
  withCleanScene();

  it("a participant gets the bytes and the four headers", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "audio/mp4");
    assert.equal(res.headers.get("content-length"), String(AUDIO.byteLength));
    assert.equal(res.headers.get("cache-control"), "private, no-store");
    assert.equal(res.headers.get("x-content-type-options"), "nosniff");
    // Exactly those four: the router adds its CORS headers to every answer, and nothing else is there.
    assert.deepEqual(
      [...res.headers.keys()].filter((name) => !name.startsWith("access-control-")).sort(),
      ["cache-control", "content-length", "content-type", "x-content-type-options"],
    );
    for (const [name, value] of res.headers) assert.ok(!value.includes("chat-audio"), `${name} holds the key: ${value}`);
    assert.deepEqual(new Uint8Array(await res.arrayBuffer()), AUDIO);
    // The statement answered the key, and the bucket was asked for it once, for the whole object: no head, no list, no range.
    assert.deepEqual(bucket.calls, [{ op: "get", arg: KEY }]);
    assert.deepEqual(bucket.getArguments, [[KEY]]);
    assert.equal(queries.length, 2, "the rate limit's counter and the lookup");
    assert.equal(statement(/rate_limit_counters/)?.values[0], `chat-read:${VIEWER}`);
  });

  it("answers the person of the handle in any spelling and the message id in lower case", async () => {
    for (const handle of ["@alice", "@Alice", "%40ALICE", "alice"]) {
      resetFakeNeon();
      script();
      const res = await callAudio(`/v1/chats/${handle}/messages/${MESSAGE_ID.toUpperCase()}/audio`, await viewerToken(), bucketWithAudio());
      assert.equal(res.status, 200, handle);
      const [query] = lookups();
      assert.equal(query.values[0], "@alice", handle);
      assert.equal(query.values.at(-1), MESSAGE_ID, `${handle}: the statement casts the id, so it is given in lower case`);
    }
  });

  it("reads as the person of the session, whoever that is: the statement and the counter carry that id", async () => {
    for (const person of [VIEWER, BOB]) {
      resetFakeNeon();
      script();
      assert.equal((await callAudio(PATH, await tokenFor(person), bucketWithAudio())).status, 200, person);
      assert.deepEqual(lookups()[0].values, ["@alice", person, person, person, person, MESSAGE_ID], person);
      assert.equal(statement(/rate_limit_counters/)?.values[0], `chat-read:${person}`, person);
    }
  });

  it("Range: bytes=0-9 still answers 200 with the whole length", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket, { Range: "bytes=0-9" });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-length"), String(AUDIO.byteLength));
    assert.equal(res.headers.get("content-range"), null);
    assert.equal(res.headers.get("accept-ranges"), null);
    assert.deepEqual(new Uint8Array(await res.arrayBuffer()), AUDIO);
    assert.deepEqual(bucket.getArguments, [[KEY]], "the range was not passed on to the bucket");
  });

  it("HEAD is not routed: 405, and nothing runs", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket, {}, { method: "HEAD" });
    assert.equal(res.status, 405);
    assert.deepEqual(await res.json(), { error: "method not allowed" });
    assert.deepEqual(queries, [], "not even the rate limit's counter ran");
    assert.deepEqual(bucket.calls, []);
  });
});

describe("GET /v1/chats/:handle/messages/:messageId/audio: who may not read it", () => {
  withCleanScene();

  it("no visible person is 404 profile not found and the bucket is not touched", async () => {
    // A handle that names no account and a block in either direction look the same here: the statement answers no row.
    script({ lookup: "no_person" });
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket);
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
    assert.equal(lookups().length, 1);
    assert.deepEqual(bucket.calls, [], "the object exists, and it was not read");
  });

  it("a visible person with no such voice message is 404 message not found and the bucket is not touched", async () => {
    // Another conversation's message, a text message, a message that does not exist and a stranger asking through the pair's
    // handle all answer a null key, so they cannot be told apart.
    script({ lookup: "no_message" });
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket);
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "message not found" });
    assert.equal(lookups().length, 1);
    assert.deepEqual(bucket.calls, [], "the object exists, and it was not read");
  });

  it("a message whose object is gone is 404 message not found, after one get", async () => {
    script();
    const bucket = new FakeBucket();
    const res = await callAudio(PATH, await viewerToken(), bucket);
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "message not found" });
    assert.deepEqual(bucket.calls, [{ op: "get", arg: KEY }]);
  });

  it("the statement keeps the hidden rule and the pair scope", async () => {
    script();
    assert.equal((await callAudio(PATH, await viewerToken(), bucketWithAudio())).status, 200);
    const [query, ...others] = lookups();
    assert.deepEqual(others, [], "one statement besides the rate limit's");
    const text = folded(query.text);
    // The handle, the viewer in each direction of the block test and in LEAST and in GREATEST, then the message id.
    assert.deepEqual(query.values, ["@alice", VIEWER, VIEWER, VIEWER, VIEWER, MESSAGE_ID]);
    // A block in either direction hides the person, with the viewer bound inside the NOT EXISTS.
    assert.match(text, blockRule("u.id"));
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
    // The pair's conversation comes from the viewer and that person alone, so a stranger, or a message of another pair, finds nothing.
    assert.match(text, /JOIN chat_conversations c ON c\.user_low = LEAST\(\?::uuid, p\.id\) AND c\.user_high = GREATEST\(\?::uuid, p\.id\)/);
    assert.match(text, /m\.conversation_id = c\.id/);
    assert.match(text, /m\.id = \?::uuid/);
    // A text message has no key, so it finds nothing either.
    assert.match(text, /audio_key IS NOT NULL/);
    // An unfollow changes nothing: the history stays readable after one, and so does its audio.
    assert.doesNotMatch(text, /user_follows/);
    // A visible person with no such message is a row with a null key, no visible person is no row: both joins are LEFT joins
    // that hold every condition on the message, and nothing filters after them.
    assert.equal(text.slice(text.indexOf("SELECT m.audio_key")).trim(), [
      "SELECT m.audio_key FROM peer p",
      "LEFT JOIN chat_conversations c ON c.user_low = LEAST(?::uuid, p.id) AND c.user_high = GREATEST(?::uuid, p.id)",
      "LEFT JOIN chat_messages m ON m.conversation_id = c.id AND m.id = ?::uuid AND m.audio_key IS NOT NULL",
    ].join(" "));
  });
});

describe("GET /v1/chats/:handle/messages/:messageId/audio: what is refused before anything is read", () => {
  withCleanScene();

  const refusals: { name: string; path: string; error: string }[] = [
    { name: "a handle that is reserved", path: `/v1/chats/@me/messages/${MESSAGE_ID}/audio`, error: "invalid handle" },
    { name: "a handle that does not decode", path: `/v1/chats/%E0/messages/${MESSAGE_ID}/audio`, error: "invalid handle" },
    { name: "a message id that is not a UUID", path: "/v1/chats/@alice/messages/abc/audio", error: "invalid message id" },
    { name: "a message id with a character too many", path: `/v1/chats/@alice/messages/${MESSAGE_ID}0/audio`, error: "invalid message id" },
    { name: "a message id with a character missing", path: `/v1/chats/@alice/messages/${MESSAGE_ID.slice(1)}/audio`, error: "invalid message id" },
    { name: "the nil UUID", path: "/v1/chats/@alice/messages/00000000-0000-0000-0000-000000000000/audio", error: "invalid message id" },
    { name: "a message id that is SQL", path: "/v1/chats/@alice/messages/1%27%20OR%20true/audio", error: "invalid message id" },
    { name: "a message id that does not decode", path: "/v1/chats/@alice/messages/%E0/audio", error: "invalid message id" },
  ];

  for (const row of refusals) {
    it(`refuses ${row.name} with 400 and reads nothing`, async () => {
      script();
      const bucket = bucketWithAudio();
      const res = await callAudio(row.path, await viewerToken(), bucket);
      assert.equal(res.status, 400);
      assert.deepEqual(await res.json(), { error: row.error });
      assertNothingRead(bucket, row.name);
    });
  }

  it("routes the exact path only: one that merely starts or ends like it is 404 not found, and nothing runs", async () => {
    for (const path of [`${PATH}/`, `${PATH}/extra`, `${PATH}.m4a`, `/v1/chats/@alice/messages/${MESSAGE_ID}/audio/messages/${MESSAGE_ID}/audio`]) {
      resetFakeNeon();
      script();
      const bucket = bucketWithAudio();
      const res = await callAudio(path, await viewerToken(), bucket);
      assert.equal(res.status, 404, path);
      assert.deepEqual(await res.json(), { error: "not found" }, path);
      assert.deepEqual(queries, [], path);
      assert.deepEqual(bucket.calls, [], path);
    }
  });

  it("no token is 401 and nothing else runs", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, null, bucket);
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "authentication required" });
    assert.deepEqual(queries, [], "not even the rate limit's counter ran");
    assert.deepEqual(bucket.calls, []);
  });

  it("a token that is not ours is 401 and nothing else runs", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, "not.a.token", bucket);
    assert.equal(res.status, 401);
    assert.deepEqual(queries, []);
    assert.deepEqual(bucket.calls, []);
  });

  it("counts a reader's requests in the one 60-second window of 120 the chat reads share, and answers 429 past it", async () => {
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-01T10:07:20.000Z") });
    try {
      const bucket = bucketWithAudio();
      script({ rateCount: 121 });
      const res = await callAudio(PATH, await viewerToken(), bucket);
      assert.equal(res.status, 429);
      assert.equal(res.headers.get("retry-after"), "40");
      const counter = statement(/rate_limit_counters/);
      assert.equal(counter?.values[0], `chat-read:${VIEWER}`);
      // A 60-second window: it starts on the minute.
      assert.equal(counter?.values[1], "2026-12-01T10:07:00.000Z");
      assertNothingRead(bucket, "a limited request");

      resetFakeNeon();
      script({ rateCount: 120 });
      assert.equal((await callAudio(PATH, await viewerToken(), bucketWithAudio())).status, 200, "the 120th is served");
    } finally {
      mock.timers.reset();
    }
  });

  it("answers 503 and runs nothing when the database is not configured", async () => {
    script();
    const bucket = bucketWithAudio();
    const res = await callAudio(PATH, await viewerToken(), bucket, {}, { env: { DATABASE_URL: "" } });
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "service configuration incomplete" });
    assert.deepEqual(queries, []);
    assert.deepEqual(bucket.calls, []);
  });

  it("answers 503 and reads no row when there is no bucket", async () => {
    script();
    const res = await callAudio(PATH, await viewerToken(), bucketWithAudio(), {}, { env: { VIDEOS: undefined } });
    assert.equal(res.status, 503);
    assert.deepEqual(await res.json(), { error: "storage is not configured" });
    assert.deepEqual(lookups(), [], "only the rate limit's counter ran");
  });
});

describe("GET /v1/chats/:handle/messages/:messageId/audio: when a read fails", () => {
  withCleanScene();

  it("the answer and logs never contain the key: a failing get logs a fixed line and answers 500 without it", async () => {
    script();
    const bucket = bucketWithAudio();
    // The fake's error names the key, as a real storage error can, so a route that logs or answers the error shows it here.
    bucket.failNext("get", 1);
    const res = await callAudio(PATH, await viewerToken(), bucket);
    assert.equal(res.status, 500);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), { error: "failed to load audio" });
    assert.deepEqual(logged, [GET_FAILED_LINE]);
    for (const secret of [KEY, "chat-audio", MESSAGE_ID, "alice", VIEWER]) {
      assert.ok(!text.includes(secret), `the answer holds ${secret}: ${text}`);
      assert.ok(!logged[0].includes(secret), `the log line holds ${secret}: ${logged[0]}`);
    }
    for (const [name, value] of res.headers) assert.ok(!value.includes("chat-audio"), `${name} holds the key: ${value}`);
    // The one try is not repeated, and the next request works again.
    assert.deepEqual(bucket.calls, [{ op: "get", arg: KEY }]);
    resetFakeNeon();
    script();
    assert.equal((await callAudio(PATH, await viewerToken(), bucket)).status, 200);
  });

  it("a failing lookup is 500 failed to load audio with a body free of the error's message, is logged, and reads no object", async () => {
    for (const failure of [databaseError("57014"), new Error("secret-detail")]) {
      resetFakeNeon();
      logged.length = 0;
      script({ lookupError: failure });
      const bucket = bucketWithAudio();
      const res = await callAudio(PATH, await viewerToken(), bucket);
      assert.equal(res.status, 500);
      const text = await res.text();
      assert.deepEqual(JSON.parse(text), { error: "failed to load audio" });
      assert.ok(!text.includes("secret-detail"), text);
      assert.equal(logged.length, 1, "one log line");
      assert.ok(logged[0].includes("secret-detail"), "the log keeps the cause");
      assert.deepEqual(bucket.calls, [], "the object was not read");
    }
  });
});

describe("GET /v1/media/chat-audio/...: the public route does not learn chat audio", () => {
  withCleanScene();

  const spellings: [string, string][] = [
    ["the key as it is", `/v1/media/${KEY}`],
    ["the key with its slash percent-encoded", `/v1/media/${KEY.replace(/\//g, "%2F")}`],
  ];

  for (const method of ["GET", "HEAD"]) {
    for (const [spelling, path] of spellings) {
      it(`${method} with ${spelling} answers 400 invalid media path and touches no bucket`, async () => {
        script();
        // The object exists, so a route that accepted its key would serve it.
        const bucket = bucketWithAudio();
        const res = await callAudio(path, null, bucket, {}, { method });
        assert.equal(res.status, 400);
        assert.equal(await res.text(), "invalid media path");
        assert.deepEqual(bucket.calls, [], "the public route reached the bucket");
        assert.deepEqual(queries, []);
      });
    }
  }
});
