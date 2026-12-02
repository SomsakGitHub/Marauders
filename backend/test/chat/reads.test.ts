import assert from "node:assert/strict";
import { beforeEach, describe, it, mock } from "node:test";

import worker from "../../src/index";
import { CHAT_INBOX_LIMIT, CHAT_PAGE_DEFAULT, CHAT_PAGE_MAX } from "../../src/db/chats";
import { CHAT_REQUEST_MAX_BYTES } from "../../src/routes/chats";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import {
  ALICE, CLIENT_ID, MESSAGE_ID, VIEWER, assertHiddenRule, blockRule, call, databaseError, env, folded, statement, tokenFor,
} from "./support";

const CREATED_AT = "2026-12-01T10:00:00.123Z";
const OLDER_AT = "2026-12-01T09:00:00.000Z";
const OTHER_ID = "d0000000-0000-4000-8000-0000000000d2";
const CURSOR = "e0000000-0000-4000-8000-0000000000e1";

type MessageColumns = {
  id: string | null; body: string | null; language: string | null; created_at: string | null; sender_user_id: string | null; client_id: string | null;
};
const NO_MESSAGE: MessageColumns = { id: null, body: null, language: null, created_at: null, sender_user_id: null, client_id: null };

const fromAlice = (id: string, createdAt = CREATED_AT): MessageColumns => ({
  id, body: "hola", language: "es", created_at: createdAt, sender_user_id: ALICE, client_id: "f0000000-0000-4000-8000-0000000000f1",
});
const fromViewer = (id: string, createdAt = CREATED_AT): MessageColumns => ({
  id, body: "hello", language: null, created_at: createdAt, sender_user_id: VIEWER, client_id: CLIENT_ID,
});

type Script = {
  rateCount?: number;
  inbox?: Record<string, unknown>[];
  unread?: number;
  messages?: Record<string, unknown>[];
  read?: { has_peer: boolean; marked: boolean };
  error?: Error;
};

const isInbox = (text: string) => /avatar_url/.test(text);
const isUnread = (text: string) => /AS unread_count/.test(text) && !isInbox(text);
const isMessages = (text: string) => /can_send/.test(text);
const isRead = (text: string) => /UPDATE chat_conversations/.test(text);

/** Answers the rate limit's counter and the four read statements, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (s.error) throw s.error;
    if (isInbox(query.text)) return s.inbox ?? [{ unread_count: 0, handle: null, avatar_url: null, unread: null, ...NO_MESSAGE }];
    if (isUnread(query.text)) return [{ unread_count: s.unread ?? 0 }];
    if (isMessages(query.text)) return s.messages ?? [{ peer_id: ALICE, can_send: true, ...NO_MESSAGE }];
    if (isRead(query.text)) return [s.read ?? { has_peer: true, marked: true }];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function reads(): Query[] {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

/** The one statement besides the rate limit's, after asserting it is the only one. */
function onlyRead(): Query {
  assert.equal(reads().length, 1, "one statement besides the rate limit's");
  assert.equal(queries.length, 2);
  return reads()[0];
}

async function viewerToken(): Promise<string> {
  return tokenFor(VIEWER);
}

describe("GET /v1/chats: the inbox", () => {
  beforeEach(() => resetFakeNeon());

  it("answers the conversations in the statement's order and the unread count of all of them", async () => {
    script({
      inbox: [
        { unread_count: 73, handle: "@alice", avatar_url: "https://img.test/a.jpg", unread: true, ...fromAlice(MESSAGE_ID) },
        { unread_count: 73, handle: "@bob", avatar_url: null, unread: false, ...fromViewer(OTHER_ID, OLDER_AT), sender_user_id: VIEWER.toUpperCase() },
      ],
    });
    const res = await call("GET", "/v1/chats", await viewerToken());
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), {
      items: [
        {
          handle: "@alice", avatarURL: "https://img.test/a.jpg", unread: true,
          lastMessage: { id: MESSAGE_ID, body: "hola", language: "es", createdAt: CREATED_AT, fromViewer: false },
        },
        {
          handle: "@bob", avatarURL: null, unread: false,
          lastMessage: { id: OTHER_ID, body: "hello", language: null, createdAt: OLDER_AT, fromViewer: true },
        },
      ],
      unreadCount: 73,
    });
    onlyRead();
  });

  it("answers no items and an unread count of 0 when the viewer has no conversation", async () => {
    script();
    const res = await call("GET", "/v1/chats", await viewerToken());
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { items: [], unreadCount: 0 });
    onlyRead();
  });

  it("reads newest first, at most 50, counts unread before the cut and hides a blocked person", async () => {
    assert.equal(CHAT_INBOX_LIMIT, 50);
    script();
    assert.equal((await call("GET", "/v1/chats", await viewerToken())).status, 200);
    const query = onlyRead();
    const text = folded(query.text);
    assert.ok(query.values.includes(50), "the values hold 50");
    assert.ok(query.values.includes(VIEWER));
    assert.match(text, /ORDER BY \w+\.last_message_at DESC/);
    assert.match(text, /last_sender_user_id <> \?::uuid/);
    // The count reads every visible conversation, not the page of 50.
    assert.match(text, /count\(\*\) FROM visible WHERE unread/);
    assert.match(text, blockRule("u.id"));
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
  });
});

describe("GET /v1/chats/unread", () => {
  beforeEach(() => resetFakeNeon());

  it("answers the unread count from one statement that hides a blocked person", async () => {
    script({ unread: 4 });
    const res = await call("GET", "/v1/chats/unread", await viewerToken());
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), { unreadCount: 4 });
    const query = onlyRead();
    assert.ok(isUnread(query.text), "the unread statement, not a handle's");
    const text = folded(query.text);
    assert.match(text, /last_sender_user_id <> \?::uuid/);
    assert.match(text, blockRule("u.id"));
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
  });
});

describe("GET /v1/chats/:handle/messages", () => {
  beforeEach(() => resetFakeNeon());

  const PATH = "/v1/chats/@alice/messages";

  it("answers the rows newest first with fromViewer per row and clientId on the viewer's own rows only", async () => {
    script({
      messages: [
        { peer_id: ALICE, can_send: true, ...fromAlice(MESSAGE_ID) },
        { peer_id: ALICE, can_send: true, ...fromViewer(OTHER_ID, OLDER_AT) },
      ],
    });
    const res = await call("GET", PATH, await viewerToken());
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), {
      items: [
        { id: MESSAGE_ID, body: "hola", language: "es", createdAt: CREATED_AT, fromViewer: false },
        { id: OTHER_ID, body: "hello", language: null, createdAt: OLDER_AT, fromViewer: true, clientId: CLIENT_ID },
      ],
      nextCursor: null,
      canSend: true,
    });
    onlyRead();
  });

  it("asks for limit + 1 rows and gives the last returned id as the cursor when the extra row came back", async () => {
    assert.equal(CHAT_PAGE_DEFAULT, 30);
    assert.equal(CHAT_PAGE_MAX, 50);
    const ids = ["d0000000-0000-4000-8000-000000000001", "d0000000-0000-4000-8000-000000000002", "d0000000-0000-4000-8000-000000000003"];
    script({ messages: ids.map((id) => ({ peer_id: ALICE, can_send: true, ...fromAlice(id) })) });
    const res = await call("GET", `${PATH}?limit=2`, await viewerToken());
    assert.equal(res.status, 200);
    const answer = (await res.json()) as { items: { id: string }[]; nextCursor: string | null };
    assert.deepEqual(answer.items.map((item) => item.id), ids.slice(0, 2));
    assert.equal(answer.nextCursor, ids[1]);
    assert.ok(onlyRead().values.includes(3), "limit + 1");

    resetFakeNeon();
    script({ messages: ids.slice(0, 2).map((id) => ({ peer_id: ALICE, can_send: true, ...fromAlice(id) })) });
    const short = (await (await call("GET", `${PATH}?limit=2`, await viewerToken())).json()) as { nextCursor: string | null };
    assert.equal(short.nextCursor, null);
  });

  it("asks for 31 rows when no limit is given and 51 at the most", async () => {
    const token = await viewerToken();
    // An empty `?limit=` is the default, as no limit is.
    for (const [query, asked] of [["", 31], ["?limit=", 31], ["?limit=50", 51], ["?limit=1", 2]] as const) {
      resetFakeNeon();
      script();
      assert.equal((await call("GET", `${PATH}${query}`, token)).status, 200, query);
      assert.ok(onlyRead().values.includes(asked), `${query}: ${asked}`);
    }
  });

  it("binds before and after, lowercased, and looks the cursor up inside this conversation only", async () => {
    const token = await viewerToken();
    for (const name of ["before", "after"]) {
      resetFakeNeon();
      script();
      assert.equal((await call("GET", `${PATH}?${name}=${CURSOR.toUpperCase()}`, token)).status, 200, name);
      const query = onlyRead();
      assert.ok(query.values.includes(CURSOR), name);
      assert.ok(!query.values.includes(CURSOR.toUpperCase()), name);
      const text = folded(query.text);
      assert.match(text, /cursor_before AS \(SELECT m\.created_at, m\.id FROM chat_messages m JOIN convo c ON m\.conversation_id = c\.id WHERE m\.id = \?::uuid\)/);
      assert.match(text, /cursor_after AS \(SELECT m\.created_at, m\.id FROM chat_messages m JOIN convo c ON m\.conversation_id = c\.id WHERE m\.id = \?::uuid\)/);
      assert.match(text, /\(m\.created_at, m\.id\) < \(SELECT created_at, id FROM cursor_before\)/);
      assert.match(text, /\(m\.created_at, m\.id\) > \(SELECT created_at, id FROM cursor_after\)/);
    }
  });

  it("answers an empty page for a cursor from another conversation", async () => {
    // The statement finds no cursor row inside this conversation, so the comparison is null and no row comes back.
    script({ messages: [{ peer_id: ALICE, can_send: true, ...NO_MESSAGE }] });
    const res = await call("GET", `${PATH}?before=${CURSOR}`, await viewerToken());
    assert.deepEqual(await res.json(), { items: [], nextCursor: null, canSend: true });
  });

  it("answers 400 to before and after together, a bad limit and a cursor that is not a UUID", async () => {
    const token = await viewerToken();
    for (const query of [
      `?before=${CURSOR}&after=${CURSOR}`, "?limit=0", "?limit=51", "?limit=abc", "?limit=-1", "?before=abc", "?after=12", `?before=${CURSOR}x`,
    ]) {
      resetFakeNeon();
      script();
      const res = await call("GET", `${PATH}${query}`, token);
      assert.equal(res.status, 400, query);
      assert.equal(queries.length, 1, `${query}: only the rate limit's statement`);
    }
  });

  it("answers 404 profile not found when the handle names nobody the viewer may see", async () => {
    script({ messages: [{ peer_id: null, can_send: false, ...NO_MESSAGE }] });
    const res = await call("GET", PATH, await viewerToken());
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
    onlyRead();
  });

  it("answers an empty page with canSend when there is no conversation yet", async () => {
    script();
    const res = await call("GET", PATH, await viewerToken());
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { items: [], nextCursor: null, canSend: true });
  });

  it("answers the viewer's own handle with an empty page and canSend false", async () => {
    // The viewer is not hidden from themself, nobody follows themself mutually and no conversation has the pair twice.
    script({ messages: [{ peer_id: VIEWER, can_send: false, ...NO_MESSAGE }] });
    const res = await call("GET", "/v1/chats/@viewer/messages", await viewerToken());
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { items: [], nextCursor: null, canSend: false });
    onlyRead();
  });

  it("still answers the history after an unfollow, with canSend false", async () => {
    script({ messages: [{ peer_id: ALICE, can_send: false, ...fromAlice(MESSAGE_ID) }] });
    const res = await call("GET", PATH, await viewerToken());
    assert.equal(res.status, 200);
    const answer = (await res.json()) as { items: unknown[]; canSend: boolean };
    assert.equal(answer.items.length, 1);
    assert.equal(answer.canSend, false);
  });

  it("is bound to the viewer and the handle, reads follows both ways and hides a blocked person", async () => {
    script();
    assert.equal((await call("GET", "/v1/chats/@Alice/messages", await viewerToken())).status, 200);
    const query = onlyRead();
    assert.ok(query.values.includes("@alice"));
    assert.ok(query.values.includes(VIEWER));
    const text = folded(query.text);
    assert.match(text, /user_follows f\w* WHERE f\w*\.follower_user_id = \?::uuid AND f\w*\.followed_user_id = p\.id/);
    assert.match(text, /user_follows f\w* WHERE f\w*\.follower_user_id = p\.id AND f\w*\.followed_user_id = \?::uuid/);
    assert.match(text, /ORDER BY m\.created_at DESC, m\.id DESC LIMIT \?/);
    assert.match(text, blockRule("u.id"));
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
  });

  it("answers 400 to a handle that does not decode or is reserved", async () => {
    const token = await viewerToken();
    for (const path of ["/v1/chats/%E0/messages", "/v1/chats/@me/messages"]) {
      resetFakeNeon();
      script();
      const res = await call("GET", path, token);
      assert.equal(res.status, 400, path);
      assert.deepEqual(await res.json(), { error: "invalid handle" }, path);
      assert.equal(queries.length, 1, path);
    }
  });
});

describe("POST /v1/chats/:handle/read", () => {
  beforeEach(() => resetFakeNeon());

  const PATH = "/v1/chats/@alice/read";

  it("answers 200 read and moves the viewer's own marker forward only", async () => {
    script();
    const res = await call("POST", PATH, await viewerToken(), { throughMessageId: MESSAGE_ID.toUpperCase() });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), { status: "read" });
    const query = onlyRead();
    for (const value of [VIEWER, "@alice", MESSAGE_ID]) assert.ok(query.values.includes(value), value);
    const text = folded(query.text);
    assert.match(text, /low_read_at = CASE WHEN c\.user_low = \?::uuid THEN GREATEST\(c\.low_read_at, t\.created_at\) ELSE c\.low_read_at END/);
    assert.match(text, /high_read_at = CASE WHEN c\.user_high = \?::uuid THEN GREATEST\(c\.high_read_at, t\.created_at\) ELSE c\.high_read_at END/);
    // The message is looked up inside the pair's conversation.
    assert.match(text, /JOIN chat_messages m ON m\.conversation_id = c\.id AND m\.id = \?::uuid/);
    assert.match(text, blockRule("u.id"));
    assertHiddenRule(query, { viewer: VIEWER, reports: "none" });
  });

  it("answers 404 profile not found without a person and message not found for a message outside the conversation", async () => {
    const token = await viewerToken();
    script({ read: { has_peer: false, marked: false } });
    const missing = await call("POST", PATH, token, { throughMessageId: MESSAGE_ID });
    assert.equal(missing.status, 404);
    assert.deepEqual(await missing.json(), { error: "profile not found" });

    resetFakeNeon();
    script({ read: { has_peer: true, marked: false } });
    const elsewhere = await call("POST", PATH, token, { throughMessageId: MESSAGE_ID });
    assert.equal(elsewhere.status, 404);
    assert.deepEqual(await elsewhere.json(), { error: "message not found" });
  });

  it("answers 404 message not found to the viewer's own handle", async () => {
    // The viewer is a person the statement finds, but no conversation of the viewer with themself holds the message.
    script({ read: { has_peer: true, marked: false } });
    const res = await call("POST", "/v1/chats/@viewer/read", await viewerToken(), { throughMessageId: MESSAGE_ID });
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "message not found" });
    onlyRead();
  });

  it("413s a body over 32 KiB, by its announced length and by the bytes it streams, and runs no read", async () => {
    assert.equal(CHAT_REQUEST_MAX_BYTES, 32 * 1024);
    const token = await viewerToken();
    script();
    const announced = await worker.fetch(new Request(`https://api.test${PATH}`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "content-type": "application/json", "content-length": String(32 * 1024 + 1) },
      body: JSON.stringify({ throughMessageId: MESSAGE_ID }),
    }), env);
    assert.equal(announced.status, 413);
    assert.deepEqual(await announced.json(), { error: "request too large" });
    assert.equal(reads().length, 0);

    const overhead = JSON.stringify({ throughMessageId: MESSAGE_ID, padding: "" }).length;
    const ofSize = (bytes: number) => JSON.stringify({ throughMessageId: MESSAGE_ID, padding: "y".repeat(bytes - overhead) });
    assert.equal(ofSize(32 * 1024).length, 32 * 1024);
    resetFakeNeon();
    script();
    assert.equal((await call("POST", PATH, token, ofSize(32 * 1024 + 1))).status, 413);
    assert.equal(reads().length, 0, "a refused body reads nothing");
    resetFakeNeon();
    script();
    assert.equal((await call("POST", PATH, token, ofSize(32 * 1024))).status, 200, "exactly 32 KiB is read");
  });

  it("answers 400 to a missing body, a missing id and an id that is not a UUID", async () => {
    const token = await viewerToken();
    for (const body of [undefined, "", "{", "null", "[]", {}, { throughMessageId: "abc" }, { throughMessageId: 7 }]) {
      resetFakeNeon();
      script();
      const res = await call("POST", PATH, token, body);
      assert.equal(res.status, 400, JSON.stringify(body));
      assert.equal(queries.length, 1, JSON.stringify(body));
    }
  });
});

describe("the chat read routes: edges", () => {
  beforeEach(() => resetFakeNeon());

  const routes: [string, string, unknown?][] = [
    ["GET", "/v1/chats"],
    ["GET", "/v1/chats/unread"],
    ["GET", "/v1/chats/@alice/messages"],
    ["POST", "/v1/chats/@alice/read", { throughMessageId: MESSAGE_ID }],
  ];

  it("answers 401 without a session and runs nothing", async () => {
    for (const [method, path, body] of routes) {
      resetFakeNeon();
      script();
      const res = await call(method, path, null, body);
      assert.equal(res.status, 401, path);
      assert.equal(queries.length, 0, path);
    }
  });

  it("counts each reader's requests in one shared 60-second window of 120 and answers 429 past it", async () => {
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-01T10:07:20.000Z") });
    try {
      for (const [method, path, body] of routes) {
        resetFakeNeon();
        script({ rateCount: 121 });
        const res = await call(method, path, await viewerToken(), body);
        assert.equal(res.status, 429, path);
        assert.equal(res.headers.get("retry-after"), "40", path);
        const counter = statement(/rate_limit_counters/);
        assert.equal(counter?.values[0], `chat-read:${VIEWER}`, path);
        // A 60-second window: it starts on the minute.
        assert.equal(counter?.values[1], "2026-12-01T10:07:00.000Z", path);
        assert.equal(reads().length, 0, path);

        resetFakeNeon();
        script({ rateCount: 120 });
        assert.equal((await call(method, path, await viewerToken(), body)).status, 200, `${path}: the 120th is served`);
      }
    } finally {
      mock.timers.reset();
    }
  });

  it("answers 503 and runs nothing when the database is not configured", async () => {
    const token = await viewerToken();
    for (const [method, path, body] of routes) {
      resetFakeNeon();
      script();
      const headers: Record<string, string> = { Authorization: `Bearer ${token}` };
      if (body !== undefined) headers["content-type"] = "application/json";
      const res = await worker.fetch(new Request(`https://api.test${path}`, {
        method, headers, body: body === undefined ? undefined : JSON.stringify(body),
      }), { ...env, DATABASE_URL: "" });
      assert.equal(res.status, 503, path);
      assert.equal(queries.length, 0, path);
    }
  });

  it("answers 500 to a database error with a body free of the error's message, and logs it", async () => {
    const token = await viewerToken();
    for (const [method, path, body] of routes) {
      for (const failure of [databaseError("57014"), new Error("secret-detail")]) {
        resetFakeNeon();
        script({ error: failure });
        const original = console.error;
        const logged: unknown[][] = [];
        console.error = (...args: unknown[]) => { logged.push(args); };
        let res: Response;
        try {
          res = await call(method, path, token, body);
        } finally {
          console.error = original;
        }
        assert.equal(res.status, 500, path);
        const text = await res.text();
        assert.ok(!text.includes("secret-detail"), `${path}: ${text}`);
        assert.ok(!text.includes("database failure"), `${path}: ${text}`);
        assert.equal(logged.length, 1, `${path}: one log line`);
        assert.ok(logged[0].some((part) => typeof part === "string" && part.includes("secret-detail")), `${path}: the log keeps the cause`);
      }
    }
  });

  it("runs the rate-limit statement plus exactly one on each route", async () => {
    for (const [method, path, body] of routes) {
      resetFakeNeon();
      script();
      assert.equal((await call(method, path, await viewerToken(), body)).status, 200, path);
      assert.equal(queries.length, 2, path);
    }
  });
});
