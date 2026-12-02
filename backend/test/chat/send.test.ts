import assert from "node:assert/strict";
import { beforeEach, describe, it, mock } from "node:test";

import worker from "../../src/index";
import { CHAT_BODY_MAX_CHARS } from "../../src/db/chats";
import { CHAT_REQUEST_MAX_BYTES, chatMessageJSON } from "../../src/routes/chats";
import { normalizeCommentBody } from "../../src/routes/comments";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import {
  ALICE, CLIENT_ID, MESSAGE_ID, VIEWER, assertHiddenRule, blockRule, call, databaseError, env, folded, statement,
  tokenFor,
} from "./support";

const PATH = "/v1/chats/@alice/messages";
const CREATED_AT = "2026-12-01T10:00:00.123Z";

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

/** Answers the rate limit's counter and the send statement, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (/INSERT INTO chat_messages/.test(query.text)) {
      if (s.sendError) throw s.sendError;
      const source = s.source === undefined ? "sent" : s.source;
      const message = source === null
        ? { id: null, body: null, language: null, created_at: null, sender_user_id: null, client_id: null }
        : { id: MESSAGE_ID, body: "hello", language: null, created_at: CREATED_AT, sender_user_id: VIEWER, client_id: CLIENT_ID };
      return [{ peer_id: s.peerId === undefined ? ALICE : s.peerId, mutual: s.mutual ?? true, source, ...message }];
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function writes() {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

function send(payload: unknown, token: string | null, path = PATH): Promise<Response> {
  return call("POST", path, token, typeof payload === "string" ? payload : JSON.stringify(payload));
}

async function viewerToken(): Promise<string> {
  return tokenFor(VIEWER);
}

const ownMessage = {
  id: MESSAGE_ID,
  body: "hello",
  language: null,
  createdAt: CREATED_AT,
  fromViewer: true,
  clientId: CLIENT_ID,
};

describe("POST /v1/chats/:handle/messages: statuses", () => {
  beforeEach(() => resetFakeNeon());

  it("answers a new message with 201 and the message as the viewer's own", async () => {
    script();
    const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
    assert.equal(res.status, 201);
    assert.equal(res.headers.get("cache-control"), "no-store");
    const answer = (await res.json()) as { message: typeof ownMessage };
    assert.deepEqual(answer, { message: ownMessage });
    assert.equal(new Date(answer.message.createdAt).toISOString(), answer.message.createdAt);
    assert.equal(queries.length, 2, "the rate limit's statement and the send");
  });

  it("answers a repeated client id with 200 and the stored message, also after the two stopped following each other", async () => {
    for (const mutual of [true, false]) {
      resetFakeNeon();
      script({ source: "existing", mutual });
      const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
      assert.equal(res.status, 200, `mutual ${mutual}`);
      assert.deepEqual(await res.json(), { message: ownMessage });
      assert.equal(queries.length, 2);
    }
  });

  it("answers 404 profile not found when the handle names nobody the viewer may see", async () => {
    script({ peerId: null, mutual: false, source: null });
    const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
    assert.equal(queries.length, 2);
  });

  it("answers 422 when the handle is the viewer's own", async () => {
    script({ peerId: VIEWER.toUpperCase(), mutual: false, source: null });
    const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
    assert.equal(res.status, 422);
    assert.deepEqual(await res.json(), { error: "cannot message yourself" });
    assert.equal(queries.length, 2);
  });

  it("answers 403 not mutual when the two do not follow each other", async () => {
    script({ mutual: false, source: null });
    const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
    assert.equal(res.status, 403);
    assert.deepEqual(await res.json(), { error: "not mutual" });
    assert.equal(queries.length, 2);
  });

  it("answers 409 try again when the two are mutual but no message came back", async () => {
    script({ mutual: true, source: null });
    const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
    assert.equal(res.status, 409);
    assert.deepEqual(await res.json(), { error: "try again" });
    assert.equal(queries.length, 2);
  });
});

describe("POST /v1/chats/:handle/messages: text", () => {
  beforeEach(() => resetFakeNeon());

  /** The body the send statement was given, or undefined when no statement ran. */
  const storedBody = () => statement(/INSERT INTO chat_messages/)?.values.find((value) => typeof value === "string" && value.length > 40);

  it("counts code points: 999 of Thai is accepted and 1,002 refused", async () => {
    assert.equal(CHAT_BODY_MAX_CHARS, 1000);
    const token = await viewerToken();
    script();
    assert.equal([..."ที่".repeat(333)].length, 999);
    assert.equal((await send({ body: "ที่".repeat(333), clientId: CLIENT_ID }, token)).status, 201);
    assert.equal(storedBody(), "ที่".repeat(333));

    resetFakeNeon();
    script();
    const refused = await send({ body: "ที่".repeat(334), clientId: CLIENT_ID }, token);
    assert.equal(refused.status, 422);
    assert.equal(queries.length, 1, "only the rate limit's statement");
  });

  it("counts an emoji as one: 1,000 are accepted and 1,001 refused", async () => {
    const token = await viewerToken();
    script();
    assert.equal((await send({ body: "😀".repeat(1000), clientId: CLIENT_ID }, token)).status, 201);
    assert.equal(storedBody(), "😀".repeat(1000));

    resetFakeNeon();
    script();
    assert.equal((await send({ body: "😀".repeat(1001), clientId: CLIENT_ID }, token)).status, 422);
    assert.equal(queries.length, 1, "only the rate limit's statement");
  });

  it("refuses a blank, an invisible-only and an unpaired-surrogate body with 422", async () => {
    const token = await viewerToken();
    for (const body of ["", "   \n\t ", "​⠀ㅤ", "a\ud800b", 42, null]) {
      resetFakeNeon();
      script();
      const res = await send({ body, clientId: CLIENT_ID }, token);
      assert.equal(res.status, 422, JSON.stringify(body));
      assert.equal(queries.length, 1, JSON.stringify(body));
    }
  });

  it("stores the 11th line break as a space", async () => {
    script();
    const body = `${Array.from({ length: 12 }, (_, line) => `l${line}`).join("\n")}`;
    assert.equal((await send({ body, clientId: CLIENT_ID }, await viewerToken())).status, 201);
    const sent = statement(/INSERT INTO chat_messages/)?.values.find((value) => typeof value === "string" && value.startsWith("l0"));
    assert.equal(sent, `${Array.from({ length: 11 }, (_, line) => `l${line}`).join("\n")} l11`);
  });

  it("keeps the comments' limit of 500 when no length is given", () => {
    assert.equal(normalizeCommentBody("x".repeat(501)), null);
    assert.equal(normalizeCommentBody("x".repeat(500)), "x".repeat(500));
    assert.equal(normalizeCommentBody("x".repeat(1000), 1000), "x".repeat(1000));
  });
});

describe("POST /v1/chats/:handle/messages: input", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 400 to a body that is not JSON or not an object", async () => {
    const token = await viewerToken();
    for (const raw of ["{", "not json", "null", "42", "\"hello\"", "[]"]) {
      resetFakeNeon();
      script();
      assert.equal((await send(raw, token)).status, 400, raw);
      assert.equal(queries.length, 1, raw);
    }
  });

  it("answers 400 when the client id is missing or not a UUID", async () => {
    const token = await viewerToken();
    for (const clientId of [undefined, "", "abc", 7, `${CLIENT_ID}x`]) {
      resetFakeNeon();
      script();
      const res = await send({ body: "hello", clientId }, token);
      assert.equal(res.status, 400, String(clientId));
      assert.equal(queries.length, 1, String(clientId));
    }
  });

  it("lowercases the client id before the statement", async () => {
    script();
    assert.equal((await send({ body: "hello", clientId: CLIENT_ID.toUpperCase() }, await viewerToken())).status, 201);
    const values = statement(/INSERT INTO chat_messages/)?.values ?? [];
    assert.ok(values.includes(CLIENT_ID));
    assert.ok(!values.includes(CLIENT_ID.toUpperCase()));
  });

  it("passes a language the app can translate and null for anything else", async () => {
    const token = await viewerToken();
    const cases: [unknown, string | null][] = [["th", "th"], ["xx", null], [undefined, null]];
    for (const [language, expected] of cases) {
      resetFakeNeon();
      script();
      assert.equal((await send({ body: "hello", clientId: CLIENT_ID, language }, token)).status, 201);
      const values = statement(/INSERT INTO chat_messages/)?.values ?? [];
      assert.ok(values.includes(expected), String(language));
      if (expected === null) assert.ok(!values.includes("xx"));
    }
  });

  it("413s a body over 32 KiB, by its announced length and by the bytes it streams", async () => {
    assert.equal(CHAT_REQUEST_MAX_BYTES, 32 * 1024);
    const token = await viewerToken();
    script();
    const announced = await worker.fetch(new Request(`https://api.test${PATH}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "content-type": "application/json", "content-length": String(32 * 1024 + 1) },
      body: JSON.stringify({ body: "hello", clientId: CLIENT_ID }),
    }), env);
    assert.equal(announced.status, 413);
    assert.equal(writes().length, 0);

    const overhead = JSON.stringify({ body: "hello", clientId: CLIENT_ID, padding: "" }).length;
    const ofSize = (bytes: number) => JSON.stringify({ body: "hello", clientId: CLIENT_ID, padding: "y".repeat(bytes - overhead) });
    assert.equal(ofSize(32 * 1024).length, 32 * 1024);
    resetFakeNeon();
    script();
    assert.equal((await send(ofSize(32 * 1024 + 1), token)).status, 413);
    assert.equal(writes().length, 0, "a refused body stores nothing");
    resetFakeNeon();
    script();
    assert.equal((await send(ofSize(32 * 1024), token)).status, 201, "exactly 32 KiB is read");
  });

  it("finds the account by its handle whatever the case", async () => {
    script();
    assert.equal((await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken(), "/v1/chats/@Alice/messages")).status, 201);
    assert.ok(statement(/INSERT INTO chat_messages/)?.values.includes("@alice"));
  });

  it("answers 400 to a handle that does not decode or is reserved", async () => {
    const token = await viewerToken();
    for (const path of ["/v1/chats/%E0/messages", "/v1/chats/@me/messages"]) {
      resetFakeNeon();
      script();
      const res = await send({ body: "hello", clientId: CLIENT_ID }, token, path);
      assert.equal(res.status, 400, path);
      assert.deepEqual(await res.json(), { error: "invalid handle" }, path);
      assert.equal(queries.length, 1, path);
    }
  });
});

describe("POST /v1/chats/:handle/messages: the statement", () => {
  beforeEach(() => resetFakeNeon());

  async function sentStatement() {
    script();
    assert.equal((await send({ body: "hello there", clientId: CLIENT_ID, language: "th" }, await viewerToken())).status, 201);
    assert.equal(writes().length, 1, "one statement besides the rate limit's");
    return writes()[0];
  }

  it("is bound to the viewer, the handle, the body, the language and the client id", async () => {
    const query = await sentStatement();
    for (const value of [VIEWER, "@alice", "hello there", "th", CLIENT_ID]) {
      assert.ok(query.values.includes(value), value);
    }
  });

  it("orders the pair in SQL, upserts the conversation and never stores a client id twice", async () => {
    const text = folded((await sentStatement()).text);
    assert.match(text, /ON CONFLICT/);
    assert.match(text, /LEAST\(/);
    assert.match(text, /GREATEST\(/);
    assert.match(text, /ON CONFLICT \(user_low, user_high\) DO UPDATE SET last_message_at = now\(\), last_sender_user_id = /);
    assert.match(text, /ON CONFLICT \(conversation_id, sender_user_id, client_id\) DO NOTHING/);
  });

  it("inserts the sender as the conversation's last sender, which the table requires", async () => {
    const text = folded((await sentStatement()).text);
    assert.match(text, /INSERT INTO chat_conversations \(user_low, user_high, last_sender_user_id\)/);
  });

  it("reads user_follows in both directions between the viewer and the peer", async () => {
    const text = folded((await sentStatement()).text);
    assert.match(text, /user_follows f\w* WHERE f\w*\.follower_user_id = \?::uuid AND f\w*\.followed_user_id = p\.id/);
    assert.match(text, /user_follows f\w* WHERE f\w*\.follower_user_id = p\.id AND f\w*\.followed_user_id = \?::uuid/);
  });

  it("hides an account with a block either way, bound to the viewer, and reads no reports", async () => {
    const query = await sentStatement();
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
    // Which column each direction compares: the viewer blocked the account, or the account blocked the viewer.
    assert.match(folded(query.text), blockRule("u.id"));
  });
});

describe("POST /v1/chats/:handle/messages: edges", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 401 without a session and runs nothing", async () => {
    script();
    const res = await send({ body: "hello", clientId: CLIENT_ID }, null);
    assert.equal(res.status, 401);
    assert.equal(queries.length, 0);
  });

  it("counts each sender's messages in 60-second windows and answers 429 past the count", async () => {
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-01T10:07:20.000Z") });
    try {
      script({ rateCount: 31 });
      const res = await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken());
      assert.equal(res.status, 429);
      assert.equal(res.headers.get("retry-after"), "40");
      const counter = statement(/rate_limit_counters/);
      assert.equal(counter?.values[0], `chat-send:${VIEWER}`);
      // A 60-second window: it starts on the minute.
      assert.equal(counter?.values[1], "2026-12-01T10:07:00.000Z");
      assert.equal(writes().length, 0);

      resetFakeNeon();
      script({ rateCount: 30 });
      assert.equal((await send({ body: "hello", clientId: CLIENT_ID }, await viewerToken())).status, 201, "the thirtieth is served");
    } finally {
      mock.timers.reset();
    }
  });

  it("answers 503 and runs nothing when the database is not configured", async () => {
    script();
    const res = await worker.fetch(new Request(`https://api.test${PATH}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${await viewerToken()}`, "content-type": "application/json" },
      body: JSON.stringify({ body: "hello", clientId: CLIENT_ID }),
    }), { ...env, DATABASE_URL: "" });
    assert.equal(res.status, 503);
    assert.equal(queries.length, 0);
  });

  it("maps a broken foreign key to the account that went missing", async () => {
    const token = await viewerToken();
    const cases: [string, number, string][] = [
      ["chat_messages_sender_user_id_fkey", 401, "account not found"],
      ["chat_conversations_user_low_fkey", 404, "profile not found"],
      ["chat_conversations_user_high_fkey", 404, "profile not found"],
    ];
    for (const [constraint, status, error] of cases) {
      resetFakeNeon();
      script({ sendError: databaseError("23503", constraint) });
      const res = await send({ body: "hello", clientId: CLIENT_ID }, token);
      assert.equal(res.status, status, constraint);
      assert.deepEqual(await res.json(), { error }, constraint);
    }
  });

  it("answers 500 to any other database error without the error's message or the message text", async () => {
    const token = await viewerToken();
    for (const failure of [databaseError("23503", "some_other_fkey"), databaseError("57014"), new Error("secret-detail")]) {
      resetFakeNeon();
      script({ sendError: failure });
      const original = console.error;
      const logged: string[] = [];
      console.error = (...args: unknown[]) => {
        logged.push(args.map(String).join(" "));
      };
      let res: Response;
      try {
        res = await send({ body: "private words", clientId: CLIENT_ID }, token);
      } finally {
        console.error = original;
      }
      assert.equal(res.status, 500);
      const text = await res.text();
      assert.ok(!text.includes("secret-detail"), text);
      assert.ok(!text.includes("private words"), text);
      // The failure is logged, and the log never holds what the viewer wrote.
      assert.ok(logged.some((line) => line.startsWith("chats send failed")), logged.join("\n"));
      assert.ok(!logged.join("\n").includes("private words"), logged.join("\n"));
    }
  });
});

describe("chatMessageJSON", () => {
  it("gives the client id only on the viewer's own message", () => {
    const row = { id: MESSAGE_ID, body: "hi", language: "th", created_at: CREATED_AT, sender_user_id: ALICE, client_id: CLIENT_ID };
    assert.deepEqual(chatMessageJSON(row, VIEWER), { id: MESSAGE_ID, body: "hi", language: "th", createdAt: CREATED_AT, fromViewer: false });
    assert.deepEqual(chatMessageJSON({ ...row, sender_user_id: VIEWER.toUpperCase() }, VIEWER), {
      id: MESSAGE_ID, body: "hi", language: "th", createdAt: CREATED_AT, fromViewer: true, clientId: CLIENT_ID,
    });
  });
});
