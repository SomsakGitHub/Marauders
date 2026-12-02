import { neon } from "@neondatabase/serverless";

/** A message is 1 to 1,000 characters counted as Unicode code points, as `chat_messages.body`'s CHECK counts them. */
export const CHAT_BODY_MAX_CHARS = 1000;

/** The inbox lists at most this many conversations, newest first, with no cursor. */
export const CHAT_INBOX_LIMIT = 50;
/** A conversation's page: this many messages when the app names no `limit`, and never more than the most. */
export const CHAT_PAGE_DEFAULT = 30;
export const CHAT_PAGE_MAX = 50;

export type ChatMessageRow = { id: string; body: string; language: string | null; created_at: string; sender_user_id: string; client_id: string };

export type SendOutcome =
  | { status: "sent" | "replayed"; message: ChatMessageRow }
  | { status: "not_found" | "not_mutual" | "self" | "conflict" };

/** The one row the send statement answers; the message columns are null when no message came back. */
type SendRow = {
  peer_id: string | null;
  mutual: boolean;
  source: "existing" | "sent" | null;
  id: string | null;
  body: string | null;
  language: string | null;
  created_at: string | null;
  sender_user_id: string | null;
  client_id: string | null;
};

/**
 * Sends `body` from `viewerId` to the account `handle` names, in ONE statement, so who may write is decided where the
 * message is stored (the spec's "the send statement decides, never the app"):
 * - `peer` is the account of the handle when no block joins it and the viewer, in either direction (the hidden rule of
 *   the spec's section 7 for a person, with the viewer bound inside the NOT EXISTS);
 * - `mutual` is that account when it is not the viewer and each of the two follows the other;
 * - `existing` is the viewer's stored message of this pair with the same `clientId`, found through `peer` only, so a
 *   repeat after a lost answer is answered even when the two have stopped following each other since;
 * - `convo` writes the pair's conversation, the two ids ordered in SQL, only when they are mutual and the message is
 *   new; a conversation that exists already gets the new last message time and sender;
 * - `sent` stores the message; a concurrent send with the same `clientId` stores nothing and answers no row.
 * The outer SELECT sees the snapshot from before the writes, so it reads `sent`'s RETURNING, never the table.
 */
export async function sendChatMessage(
  databaseUrl: string,
  input: { viewerId: string; handle: string; body: string; language: string | null; clientId: string },
): Promise<SendOutcome> {
  const { viewerId, handle, body, language, clientId } = input;
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH peer AS (
      SELECT u.id FROM app_users u
      WHERE u.handle = ${handle}
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))),
    mutual AS (
      SELECT p.id FROM peer p
      WHERE p.id <> ${viewerId}::uuid
        AND EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = p.id)
        AND EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = p.id AND f.followed_user_id = ${viewerId}::uuid)),
    existing AS (
      SELECT m.id, m.body, m.language, m.created_at, m.sender_user_id, m.client_id
      FROM peer p
      JOIN chat_conversations c
        ON c.user_low = LEAST(${viewerId}::uuid, p.id) AND c.user_high = GREATEST(${viewerId}::uuid, p.id)
      JOIN chat_messages m ON m.conversation_id = c.id
      WHERE m.sender_user_id = ${viewerId}::uuid AND m.client_id = ${clientId}::uuid),
    convo AS (
      INSERT INTO chat_conversations (user_low, user_high, last_sender_user_id)
      SELECT LEAST(${viewerId}::uuid, x.id), GREATEST(${viewerId}::uuid, x.id), ${viewerId}::uuid FROM mutual x
      WHERE NOT EXISTS (SELECT 1 FROM existing)
      ON CONFLICT (user_low, user_high) DO UPDATE SET last_message_at = now(), last_sender_user_id = EXCLUDED.last_sender_user_id
      RETURNING id),
    sent AS (
      INSERT INTO chat_messages (conversation_id, sender_user_id, body, language, client_id)
      SELECT c.id, ${viewerId}::uuid, ${body}, ${language}, ${clientId}::uuid FROM convo c
      ON CONFLICT (conversation_id, sender_user_id, client_id) DO NOTHING
      RETURNING id, body, language, created_at, sender_user_id, client_id)
    SELECT s.peer_id, s.mutual, r.source, r.id, r.body, r.language, r.created_at, r.sender_user_id, r.client_id
    FROM (SELECT (SELECT id FROM peer) AS peer_id, EXISTS (SELECT 1 FROM mutual) AS mutual) s
    LEFT JOIN (
      SELECT 'existing' AS source, id, body, language, created_at, sender_user_id, client_id FROM existing
      UNION ALL
      SELECT 'sent' AS source, id, body, language, created_at, sender_user_id, client_id FROM sent) r ON true`) as SendRow[];
  const row = rows[0];
  if (!row?.peer_id) return { status: "not_found" };
  if (row.peer_id.toLowerCase() === viewerId.toLowerCase()) return { status: "self" };
  // A message's columns are all set or all null: they come from one row of `existing` or `sent`, or from no row.
  const message: ChatMessageRow | null = row.id === null ? null : {
    id: row.id,
    body: row.body as string,
    language: row.language,
    created_at: row.created_at as string,
    sender_user_id: row.sender_user_id as string,
    client_id: row.client_id as string,
  };
  if (message && row.source === "existing") return { status: "replayed", message };
  if (!row.mutual) return { status: "not_mutual" };
  if (message && row.source === "sent") return { status: "sent", message };
  return { status: "conflict" };
}

export type InboxRow = { handle: string; avatar_url: string | null; message: ChatMessageRow; unread: boolean };

/** What the inbox statement answers per row; the conversation columns are null on the one row of an empty inbox. */
type InboxStatementRow = {
  unread_count: number | string;
  handle: string | null;
  avatar_url: string | null;
  unread: boolean | null;
  id: string | null;
  body: string | null;
  language: string | null;
  created_at: string | null;
  sender_user_id: string | null;
  client_id: string | null;
};

/**
 * The viewer's conversations, newest first, at most `CHAT_INBOX_LIMIT`, each with the other person and its last
 * message, and the number of unread conversations among ALL of them, in ONE statement:
 * - `visible` is every conversation of the viewer whose other person has no block with the viewer, in either direction
 *   (the hidden rule, with the viewer bound inside the NOT EXISTS), with whether it is unread for the viewer: its last
 *   message is from the other person and the viewer's own marker is null or older than that message;
 * - `page` cuts the newest 50 of them, after the rule filtered them;
 * - the outer SELECT answers the count of `visible` on every row, and one row with null columns when there is no
 *   conversation, so an empty inbox still answers its count (0).
 */
export async function listChatInbox(databaseUrl: string, viewerId: string): Promise<{ rows: InboxRow[]; unreadCount: number }> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH visible AS (
      SELECT c.id, c.last_message_at, u.handle, u.avatar_url,
        (c.last_sender_user_id <> ${viewerId}::uuid
          AND COALESCE((CASE WHEN c.user_low = ${viewerId}::uuid THEN c.low_read_at ELSE c.high_read_at END) < c.last_message_at, true)) AS unread
      FROM chat_conversations c
      JOIN app_users u ON u.id = CASE WHEN c.user_low = ${viewerId}::uuid THEN c.user_high ELSE c.user_low END
      WHERE (c.user_low = ${viewerId}::uuid OR c.user_high = ${viewerId}::uuid)
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))),
    page AS (
      SELECT v.* FROM visible v ORDER BY v.last_message_at DESC, v.id DESC LIMIT ${CHAT_INBOX_LIMIT})
    SELECT (SELECT count(*) FROM visible WHERE unread)::int AS unread_count,
      p.handle, p.avatar_url, p.unread, m.id, m.body, m.language, m.created_at, m.sender_user_id, m.client_id
    FROM (SELECT 1) one
    LEFT JOIN (page p
      JOIN LATERAL (SELECT x.id, x.body, x.language, x.created_at, x.sender_user_id, x.client_id
        FROM chat_messages x WHERE x.conversation_id = p.id
        ORDER BY x.created_at DESC, x.id DESC LIMIT 1) m ON true) ON true
    ORDER BY p.last_message_at DESC, p.id DESC`) as InboxStatementRow[];
  const unreadCount = Number(rows[0]?.unread_count ?? 0);
  const inbox = rows.flatMap((row): InboxRow[] => row.handle === null || row.id === null ? [] : [{
    handle: row.handle,
    avatar_url: row.avatar_url,
    unread: row.unread === true,
    message: {
      id: row.id,
      body: row.body as string,
      language: row.language,
      created_at: row.created_at as string,
      sender_user_id: row.sender_user_id as string,
      client_id: row.client_id as string,
    },
  }]);
  return { rows: inbox, unreadCount };
}

/**
 * The number of the viewer's conversations that are unread for the viewer (the inbox's rule: the last message is from
 * the other person and the viewer's own marker is null or older than it), leaving out every person with a block with
 * the viewer, in either direction. ONE statement.
 */
export async function countUnreadChats(databaseUrl: string, viewerId: string): Promise<number> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    SELECT count(*)::int AS unread_count
    FROM chat_conversations c
    JOIN app_users u ON u.id = CASE WHEN c.user_low = ${viewerId}::uuid THEN c.user_high ELSE c.user_low END
    WHERE (c.user_low = ${viewerId}::uuid OR c.user_high = ${viewerId}::uuid)
      AND c.last_sender_user_id <> ${viewerId}::uuid
      AND COALESCE((CASE WHEN c.user_low = ${viewerId}::uuid THEN c.low_read_at ELSE c.high_read_at END) < c.last_message_at, true)
      AND NOT EXISTS (SELECT 1 FROM user_blocks b
        WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
          OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))`) as { unread_count: number | string }[];
  return Number(rows[0]?.unread_count ?? 0);
}

export type MessagesResult = { status: "ok"; canSend: boolean; rows: ChatMessageRow[] } | { status: "not_found" };

/** What the message statement answers per row; the message columns are null on the one row of an empty page. */
type MessagesStatementRow = {
  peer_id: string | null;
  can_send: boolean;
  id: string | null;
  body: string | null;
  language: string | null;
  created_at: string | null;
  sender_user_id: string | null;
  client_id: string | null;
};

/**
 * One page of the conversation between the viewer and the account `handle` names, newest first, in ONE statement.
 * `limit + 1` rows are asked for: the caller answers the first `limit` and knows from the extra one whether there is more.
 * - `peer` is the account of the handle when no block joins it and the viewer, in either direction (the hidden rule);
 * - `convo` is the pair's conversation, if any;
 * - `cursor_before` and `cursor_after` find the cursor message inside that conversation only, so an id from another
 *   conversation finds nothing, the row comparison is null and the page is empty;
 * - `before` keeps the messages strictly older than the cursor by `(created_at, id)`, `after` strictly newer;
 * - `can_send` is whether the two follow each other now (the history stays readable after an unfollow).
 * The outer SELECT answers one row with null message columns when the page is empty, so the peer and `can_send` come back.
 */
export async function listChatMessages(
  databaseUrl: string,
  input: { viewerId: string; handle: string; limit: number; before: string | null; after: string | null },
): Promise<MessagesResult> {
  const { viewerId, handle, limit, before, after } = input;
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH peer AS (
      SELECT u.id FROM app_users u
      WHERE u.handle = ${handle}
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))),
    convo AS (
      SELECT c.id FROM peer p
      JOIN chat_conversations c
        ON c.user_low = LEAST(${viewerId}::uuid, p.id) AND c.user_high = GREATEST(${viewerId}::uuid, p.id)),
    cursor_before AS (SELECT m.created_at, m.id FROM chat_messages m JOIN convo c ON m.conversation_id = c.id WHERE m.id = ${before}::uuid),
    cursor_after AS (SELECT m.created_at, m.id FROM chat_messages m JOIN convo c ON m.conversation_id = c.id WHERE m.id = ${after}::uuid),
    page AS (
      SELECT m.id, m.body, m.language, m.created_at, m.sender_user_id, m.client_id
      FROM chat_messages m JOIN convo c ON m.conversation_id = c.id
      WHERE (${before}::uuid IS NULL OR (m.created_at, m.id) < (SELECT created_at, id FROM cursor_before))
        AND (${after}::uuid IS NULL OR (m.created_at, m.id) > (SELECT created_at, id FROM cursor_after))
      ORDER BY m.created_at DESC, m.id DESC LIMIT ${limit + 1})
    SELECT s.peer_id, s.can_send, r.id, r.body, r.language, r.created_at, r.sender_user_id, r.client_id
    FROM (SELECT (SELECT id FROM peer) AS peer_id,
      EXISTS (SELECT 1 FROM peer p
        WHERE p.id <> ${viewerId}::uuid
          AND EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = p.id)
          AND EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = p.id AND f.followed_user_id = ${viewerId}::uuid)) AS can_send) s
    LEFT JOIN page r ON true
    ORDER BY r.created_at DESC, r.id DESC`) as MessagesStatementRow[];
  const first = rows[0];
  if (!first?.peer_id) return { status: "not_found" };
  const messages = rows.flatMap((row): ChatMessageRow[] => row.id === null ? [] : [{
    id: row.id,
    body: row.body as string,
    language: row.language,
    created_at: row.created_at as string,
    sender_user_id: row.sender_user_id as string,
    client_id: row.client_id as string,
  }]);
  return { status: "ok", canSend: first.can_send === true, rows: messages };
}

/**
 * Moves the viewer's own read marker of the conversation with the account `handle` names to the named message, in ONE
 * statement. The marker is the viewer's side (`low_read_at` when the viewer is `user_low`, else `high_read_at`) and becomes
 * `GREATEST(marker, the message's created_at)`, so it never moves backward and a message that arrived after the one the
 * app showed stays unread. The message is found inside the pair's conversation only. No peer (none, or a block either
 * way) is `no_person`; a message that is not in the pair's conversation is `no_message`.
 */
export async function markChatRead(
  databaseUrl: string,
  input: { viewerId: string; handle: string; throughMessageId: string },
): Promise<"read" | "no_person" | "no_message"> {
  const { viewerId, handle, throughMessageId } = input;
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH peer AS (
      SELECT u.id FROM app_users u
      WHERE u.handle = ${handle}
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))),
    target AS (
      SELECT c.id AS conversation_id, m.created_at FROM peer p
      JOIN chat_conversations c
        ON c.user_low = LEAST(${viewerId}::uuid, p.id) AND c.user_high = GREATEST(${viewerId}::uuid, p.id)
      JOIN chat_messages m ON m.conversation_id = c.id AND m.id = ${throughMessageId}::uuid),
    marked AS (
      UPDATE chat_conversations c SET
        low_read_at = CASE WHEN c.user_low = ${viewerId}::uuid THEN GREATEST(c.low_read_at, t.created_at) ELSE c.low_read_at END,
        high_read_at = CASE WHEN c.user_high = ${viewerId}::uuid THEN GREATEST(c.high_read_at, t.created_at) ELSE c.high_read_at END
      FROM target t WHERE c.id = t.conversation_id
      RETURNING c.id)
    SELECT EXISTS (SELECT 1 FROM peer) AS has_peer, EXISTS (SELECT 1 FROM marked) AS marked`) as { has_peer: boolean; marked: boolean }[];
  const row = rows[0];
  if (!row?.has_peer) return "no_person";
  return row.marked ? "read" : "no_message";
}
