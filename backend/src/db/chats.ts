import { neon } from "@neondatabase/serverless";

/** A message is 1 to 1,000 characters counted as Unicode code points, as `chat_messages.body`'s CHECK counts them. */
export const CHAT_BODY_MAX_CHARS = 1000;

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
