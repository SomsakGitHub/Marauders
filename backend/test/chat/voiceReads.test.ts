import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import {
  countUnreadChats, findChatAudio, listChatInbox, listChatMessages, markChatRead, sendChatMessage, type ChatMessageRow,
} from "../../src/db/chats";
import { chatMessageJSON } from "../../src/routes/chats";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import { ALICE, BOB, CLIENT_ID, MESSAGE_ID, VIEWER, assertHiddenRule, blockRule, call, folded, tokenFor } from "./support";

// What the chat statements and the message JSON do for a voice message. The fake driver runs no SQL, so a statement is
// proven by its text and its values here and on a real PostgreSQL in the Rollout's PGlite step.

const DATABASE_URL = "postgres://fake.invalid/test";
const CREATED_AT = "2026-12-01T10:00:00.123Z";
const OLDER_AT = "2026-12-01T09:00:00.000Z";
const OTHER_ID = "d0000000-0000-4000-8000-0000000000d2";
const THIRD_ID = "d0000000-0000-4000-8000-0000000000d3";
const THEIR_CLIENT_ID = "f0000000-0000-4000-8000-0000000000f1";
/** The object a voice message is stored under; nothing the app is sent may ever hold it. */
const AUDIO_KEY = "chat-audio/0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d.m4a";

type MessageColumns = {
  id: string; body: string; language: string | null; created_at: string; sender_user_id: string; client_id: string;
  audio_duration_ms: number | null;
  /** No statement selects it; a test sets it to prove the mappers leave it out even if one did. */
  audio_key?: string;
};

/** A stored text message from Alice, as the statements answer it; a test overrides what it needs. */
const message = (fields: Partial<MessageColumns> = {}): MessageColumns => ({
  id: MESSAGE_ID, body: "see you at nine", language: "en", created_at: CREATED_AT, sender_user_id: ALICE, client_id: THEIR_CLIENT_ID,
  audio_duration_ms: null, ...fields,
});

/** Answers the rate limit's counter and the one read the route runs, told apart by its SQL text. */
function answer(read: RegExp, rows: Record<string, unknown>[]): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: 1 }];
    if (read.test(query.text)) return rows;
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** The one statement a call ran, its whitespace folded; the fake driver answers it with no row. */
async function sqlOf(run: () => Promise<unknown>): Promise<string> {
  resetFakeNeon();
  await run();
  assert.equal(queries.length, 1, "one statement per call");
  return folded(queries[0].text);
}

describe("chatMessageJSON: voice", () => {
  it("a text row has no voice key", () => {
    // A row from a fake that predates the column (hence the cast), and a row the database answers with no length: the same
    // JSON as before.
    const text = { id: MESSAGE_ID, body: "hi", language: "th", created_at: CREATED_AT, sender_user_id: ALICE, client_id: CLIENT_ID };
    for (const row of [text, { ...text, audio_duration_ms: null }] as ChatMessageRow[]) {
      assert.deepEqual(chatMessageJSON(row, VIEWER), { id: MESSAGE_ID, body: "hi", language: "th", createdAt: CREATED_AT, fromViewer: false });
      assert.deepEqual(chatMessageJSON({ ...row, sender_user_id: VIEWER }, VIEWER), {
        id: MESSAGE_ID, body: "hi", language: "th", createdAt: CREATED_AT, fromViewer: true, clientId: CLIENT_ID,
      });
    }
  });

  it("a voice row answers voice: { durationMs: 12000 }", () => {
    const row = message({ audio_duration_ms: 12000 });
    assert.deepEqual(chatMessageJSON(row, VIEWER), {
      id: MESSAGE_ID, body: "see you at nine", language: "en", createdAt: CREATED_AT, fromViewer: false, voice: { durationMs: 12000 },
    });
    // The viewer's own voice message keeps its clientId, as a text message does.
    assert.deepEqual(chatMessageJSON({ ...row, sender_user_id: VIEWER, client_id: CLIENT_ID }, VIEWER), {
      id: MESSAGE_ID, body: "see you at nine", language: "en", createdAt: CREATED_AT, fromViewer: true, clientId: CLIENT_ID,
      voice: { durationMs: 12000 },
    });
  });

  it("an audio-only row answers body \"\"", () => {
    const json = chatMessageJSON(message({ body: "", language: null, audio_duration_ms: 12000 }), VIEWER);
    assert.equal(json.body, "");
    assert.deepEqual(json.voice, { durationMs: 12000 });
    assert.equal((JSON.parse(JSON.stringify(json)) as { body: unknown }).body, "");
  });

  it("the key never leaves", () => {
    const row = message({ audio_duration_ms: 12000, audio_key: AUDIO_KEY });
    const serialized = JSON.stringify(chatMessageJSON(row, VIEWER)) + JSON.stringify(chatMessageJSON({ ...row, sender_user_id: VIEWER }, VIEWER));
    for (const needle of ["chat-audio", "audio_key", "audioKey", ".m4a"]) assert.ok(!serialized.includes(needle), needle);
  });
});

describe("GET /v1/chats: the inbox with voice", () => {
  beforeEach(() => resetFakeNeon());

  it("the inbox's last message of a voice message carries voice and the transcript in body, and no clientId", async () => {
    answer(/avatar_url/, [
      // The viewer's own voice message with a transcript: the one row that holds a clientId the inbox must leave out.
      {
        unread_count: 1, handle: "@alice", avatar_url: null, unread: false,
        ...message({ sender_user_id: VIEWER, client_id: CLIENT_ID, audio_duration_ms: 12000, audio_key: AUDIO_KEY }),
      },
      // Audio only, from the other person.
      { unread_count: 1, handle: "@bob", avatar_url: null, unread: true, ...message({ id: OTHER_ID, sender_user_id: BOB, body: "", language: null, audio_duration_ms: 4500 }) },
      // A text message: no voice key at all.
      { unread_count: 1, handle: "@carol", avatar_url: null, unread: false, ...message({ id: THIRD_ID, body: "hola", language: "es", created_at: OLDER_AT }) },
    ]);
    const res = await call("GET", "/v1/chats", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), {
      items: [
        {
          handle: "@alice", avatarURL: null, unread: false,
          lastMessage: { id: MESSAGE_ID, body: "see you at nine", language: "en", createdAt: CREATED_AT, fromViewer: true, voice: { durationMs: 12000 } },
        },
        {
          handle: "@bob", avatarURL: null, unread: true,
          lastMessage: { id: OTHER_ID, body: "", language: null, createdAt: CREATED_AT, fromViewer: false, voice: { durationMs: 4500 } },
        },
        {
          handle: "@carol", avatarURL: null, unread: false,
          lastMessage: { id: THIRD_ID, body: "hola", language: "es", createdAt: OLDER_AT, fromViewer: false },
        },
      ],
      unreadCount: 1,
    });
    assert.ok(!text.includes("clientId") && !text.includes("chat-audio"), text);
  });

  it("the inbox statement selects the length of the last message, out of the lateral subquery and in the outer list", async () => {
    // A scripted answer cannot show the column is selected: if the SQL forgot it, a voice message would read as an empty text.
    const text = await sqlOf(() => listChatInbox(DATABASE_URL, VIEWER));
    for (const part of [
      "x.client_id, x.audio_duration_ms FROM chat_messages x WHERE x.conversation_id = p.id",
      "m.client_id, m.audio_duration_ms FROM (SELECT 1) one",
    ]) assert.ok(text.includes(part), `the statement lacks: ${part}`);
  });
});

describe("GET /v1/chats/:handle/messages: a page with voice", () => {
  beforeEach(() => resetFakeNeon());

  it("answers voice on a voice row and none on a text row, and never the key", async () => {
    answer(/can_send/, [
      { peer_id: ALICE, can_send: true, ...message({ body: "", language: null, audio_duration_ms: 12000, audio_key: AUDIO_KEY }) },
      { peer_id: ALICE, can_send: true, ...message({ id: OTHER_ID, sender_user_id: VIEWER, client_id: CLIENT_ID, body: "hello", language: null, created_at: OLDER_AT }) },
    ]);
    const res = await call("GET", "/v1/chats/@alice/messages", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), {
      items: [
        { id: MESSAGE_ID, body: "", language: null, createdAt: CREATED_AT, fromViewer: false, voice: { durationMs: 12000 } },
        { id: OTHER_ID, body: "hello", language: null, createdAt: OLDER_AT, fromViewer: true, clientId: CLIENT_ID },
      ],
      nextCursor: null,
      canSend: true,
    });
    assert.ok(!text.includes("chat-audio") && !text.includes("audio_key"), text);
  });

  it("the page statement selects the length, out of the page CTE and in the outer list", async () => {
    const text = await sqlOf(() => listChatMessages(DATABASE_URL, { viewerId: VIEWER, handle: "@alice", limit: 30, before: null, after: null }));
    for (const part of [
      "m.client_id, m.audio_duration_ms FROM chat_messages m JOIN convo c ON m.conversation_id = c.id",
      "r.client_id, r.audio_duration_ms FROM (SELECT (SELECT id FROM peer) AS peer_id",
    ]) assert.ok(text.includes(part), `the statement lacks: ${part}`);
  });
});

describe("sendChatMessage: the voice columns", () => {
  beforeEach(() => resetFakeNeon());

  const input = { viewerId: VIEWER, handle: "@alice", body: "see you at nine", language: "en", clientId: CLIENT_ID };
  /** The one row the send statement answers: the peer, mutual, where the message came from and its columns. */
  const answered = (fields: Partial<MessageColumns> = {}, source: "sent" | "existing" = "sent") => ({
    peer_id: ALICE, mutual: true, source, ...message({ sender_user_id: VIEWER, client_id: CLIENT_ID, ...fields }),
  });

  /** The values at the places the statement casts to text (the key) and to integer (the length), found through its SQL. */
  function voiceValues(query: { text: string; values: unknown[] }): { key: unknown; length: unknown } {
    const placeholders = [...folded(query.text).matchAll(/\?(::\w+)?/g)];
    const at = (cast: string) => placeholders.findIndex((placeholder) => placeholder[1] === cast);
    assert.equal(placeholders.length, query.values.length, "one value per placeholder");
    assert.equal(placeholders.filter((placeholder) => placeholder[1] === "::text").length, 1, "one placeholder cast to text");
    assert.equal(placeholders.filter((placeholder) => placeholder[1] === "::integer").length, 1, "one placeholder cast to integer");
    return { key: query.values[at("::text")], length: query.values[at("::integer")] };
  }

  it("the send statement writes the voice columns", async () => {
    respondWith(() => [answered({ audio_duration_ms: 12000 })]);
    await sendChatMessage(DATABASE_URL, { ...input, voice: { audioKey: AUDIO_KEY, durationMs: 12000 } });
    assert.equal(queries.length, 1);
    const voice = queries[0];
    const text = folded(voice.text);
    // The two columns are named, in this order, and bound with casts: an untyped parameter in an INSERT ... SELECT list is text.
    assert.match(text, /INSERT INTO chat_messages \(conversation_id, sender_user_id, body, language, client_id, audio_key, audio_duration_ms\)/);
    assert.match(text, /\?::text, \?::integer FROM convo c/);
    assert.deepEqual(voiceValues(voice), { key: AUDIO_KEY, length: 12000 });
    assert.ok(voice.values.includes(AUDIO_KEY) && voice.values.includes(12000));

    // Without voice, whether it is left out or null, the same two places are null and nothing else moves.
    for (const withoutVoice of [input, { ...input, voice: null }]) {
      resetFakeNeon();
      respondWith(() => [answered()]);
      await sendChatMessage(DATABASE_URL, withoutVoice);
      assert.equal(queries.length, 1);
      assert.equal(queries[0].text, voice.text);
      assert.deepEqual(voiceValues(queries[0]), { key: null, length: null });
      assert.deepEqual(queries[0].values.filter((value) => value !== null), voice.values.filter((value) => value !== AUDIO_KEY && value !== 12000));
    }
  });

  it("selects the length in both the replay and the sent branch", async () => {
    respondWith(() => [answered({ audio_duration_ms: 12000 })]);
    await sendChatMessage(DATABASE_URL, { ...input, voice: { audioKey: AUDIO_KEY, durationMs: 12000 } });
    const text = folded(queries[0].text);
    for (const part of [
      "m.client_id, m.audio_duration_ms FROM peer p",
      "RETURNING id, body, language, created_at, sender_user_id, client_id, audio_duration_ms)",
      "'existing' AS source, id, body, language, created_at, sender_user_id, client_id, audio_duration_ms FROM existing",
      "'sent' AS source, id, body, language, created_at, sender_user_id, client_id, audio_duration_ms FROM sent",
      "r.client_id, r.audio_duration_ms FROM (SELECT",
    ]) assert.ok(text.includes(part), `the statement lacks: ${part}`);
  });

  it("answers the length of the stored message, new or repeated, and never the key", async () => {
    for (const source of ["sent", "existing"] as const) {
      resetFakeNeon();
      respondWith(() => [answered({ audio_duration_ms: 12000, audio_key: AUDIO_KEY }, source)]);
      const outcome = await sendChatMessage(DATABASE_URL, { ...input, voice: { audioKey: AUDIO_KEY, durationMs: 12000 } });
      assert.ok(outcome.status === "sent" || outcome.status === "replayed", source);
      assert.equal(outcome.status, source === "sent" ? "sent" : "replayed");
      assert.equal(outcome.message.audio_duration_ms, 12000, source);
      assert.ok(!JSON.stringify(outcome).includes("chat-audio"), source);
    }
    resetFakeNeon();
    respondWith(() => [answered({ audio_duration_ms: null })]);
    const text = await sendChatMessage(DATABASE_URL, input);
    assert.ok(text.status === "sent");
    assert.equal(text.message.audio_duration_ms, null);
  });
});

describe("the chat statements and audio_key", () => {
  beforeEach(() => resetFakeNeon());

  it("no statement but the send's insert and the audio lookup names audio_key", async () => {
    const reads = {
      inbox: await sqlOf(() => listChatInbox(DATABASE_URL, VIEWER)),
      unread: await sqlOf(() => countUnreadChats(DATABASE_URL, VIEWER)),
      page: await sqlOf(() => listChatMessages(DATABASE_URL, { viewerId: VIEWER, handle: "@alice", limit: 30, before: null, after: null })),
      read: await sqlOf(() => markChatRead(DATABASE_URL, { viewerId: VIEWER, handle: "@alice", throughMessageId: MESSAGE_ID })),
    };
    for (const [name, text] of Object.entries(reads)) assert.doesNotMatch(text, /audio_key/, `the ${name} statement names audio_key`);

    // The send names it once, in the column list of its insert: no SELECT, no RETURNING, no replay branch reads it.
    const send = await sqlOf(() => sendChatMessage(DATABASE_URL, { viewerId: VIEWER, handle: "@alice", body: "hi", language: null, clientId: CLIENT_ID }));
    const columns = /INSERT INTO chat_messages \(([^)]*)\)/.exec(send);
    assert.ok(columns, "the send statement has no INSERT INTO chat_messages (...) column list");
    assert.match(columns[1], /\baudio_key\b/);
    assert.doesNotMatch(send.replace(columns[0], ""), /audio_key/);

    // The lookup is the one statement that reads it back.
    const lookup = await sqlOf(() => findChatAudio(DATABASE_URL, { viewerId: VIEWER, handle: "@alice", messageId: MESSAGE_ID }));
    assert.match(lookup, /\baudio_key\b/);
  });
});

describe("findChatAudio", () => {
  beforeEach(() => resetFakeNeon());

  const input = { viewerId: VIEWER, handle: "@alice", messageId: MESSAGE_ID };

  it("findChatAudio is scoped to the pair", async () => {
    respondWith(() => [{ audio_key: AUDIO_KEY }]);
    assert.deepEqual(await findChatAudio(DATABASE_URL, input), { status: "ok", audioKey: AUDIO_KEY });
    assert.equal(queries.length, 1, "one statement");
    const query = queries[0];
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
  });

  it("answers ok with the key, no_person with no row and no_message with a null key", async () => {
    const cases: [Record<string, unknown>[], unknown][] = [
      [[{ audio_key: AUDIO_KEY }], { status: "ok", audioKey: AUDIO_KEY }],
      [[], { status: "no_person" }],
      [[{ audio_key: null }], { status: "no_message" }],
    ];
    for (const [rows, expected] of cases) {
      resetFakeNeon();
      respondWith(() => rows);
      assert.deepEqual(await findChatAudio(DATABASE_URL, input), expected, JSON.stringify(rows));
      assert.equal(queries.length, 1, "one statement");
    }
  });

  it("tells no_person from no_message in its one statement", async () => {
    respondWith(() => []);
    await findChatAudio(DATABASE_URL, input);
    // Everything after the `peer` CTE, exactly. It answers the key and nothing else. The visible person drives the statement and
    // both joins are LEFT joins that hold every condition on the message, with no WHERE after them: a person with no matching
    // voice message is one row with a null key, and no visible person is no row at all.
    const text = folded(queries[0].text);
    assert.equal(text.slice(text.indexOf("SELECT m.audio_key")).trim(), [
      "SELECT m.audio_key FROM peer p",
      "LEFT JOIN chat_conversations c ON c.user_low = LEAST(?::uuid, p.id) AND c.user_high = GREATEST(?::uuid, p.id)",
      "LEFT JOIN chat_messages m ON m.conversation_id = c.id AND m.id = ?::uuid AND m.audio_key IS NOT NULL",
    ].join(" "));
  });
});
