import { neon } from "@neondatabase/serverless";

/** The newest blocks the list of blocked accounts holds; there is no cursor, so an older block is not listed. */
export const BLOCK_LIST_LIMIT = 200;

export type BlockedAccount = { handle: string; avatarURL: string | null };

/**
 * Blocks the account `handle` names for `viewerId` and ends every follow between the two, in both directions, in ONE
 * statement, so a failure leaves both or neither. A block that already exists is not an error, and its follows are
 * cleared again (a follow can come back through a request that was in flight). The viewer's own handle writes nothing.
 *
 * `target` is whoever the handle names and `to_block` is that account unless it is the viewer. The two data-modifying
 * CTEs read only `to_block` and the viewer; Postgres runs them to completion although the final SELECT does not read
 * them, and the SELECT sees the snapshot from before them, so its answer does not depend on what they wrote.
 */
export async function setBlock(databaseUrl: string, viewerId: string, handle: string): Promise<"blocked" | "not_found" | "self"> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH target AS (SELECT id FROM app_users WHERE handle = ${handle}),
    to_block AS (SELECT id FROM target WHERE id <> ${viewerId}::uuid),
    added_block AS (
      INSERT INTO user_blocks (blocker_user_id, blocked_user_id)
      SELECT ${viewerId}::uuid, id FROM to_block
      ON CONFLICT (blocker_user_id, blocked_user_id) DO NOTHING RETURNING 1),
    removed_follows AS (
      DELETE FROM user_follows
      WHERE (follower_user_id = ${viewerId}::uuid AND followed_user_id IN (SELECT id FROM to_block))
        OR (follower_user_id IN (SELECT id FROM to_block) AND followed_user_id = ${viewerId}::uuid)
      RETURNING 1)
    SELECT (SELECT id FROM target) AS target_id`) as { target_id: string | null }[];
  const targetId = rows[0]?.target_id;
  if (!targetId) return "not_found";
  return targetId.toLowerCase() === viewerId.toLowerCase() ? "self" : "blocked";
}

/**
 * Takes back the viewer's block of the account `handle` names, and nothing else: the follows it ended stay ended. An
 * account the viewer never blocked is "unblocked" too, so a repeat answers the same.
 */
export async function clearBlock(databaseUrl: string, viewerId: string, handle: string): Promise<"unblocked" | "not_found"> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH target AS (SELECT id FROM app_users WHERE handle = ${handle}),
    removed_block AS (
      DELETE FROM user_blocks
      WHERE blocker_user_id = ${viewerId}::uuid AND blocked_user_id = (SELECT id FROM target)
      RETURNING 1)
    SELECT (SELECT id FROM target) AS target_id`) as { target_id: string | null }[];
  return rows[0]?.target_id ? "unblocked" : "not_found";
}

/** The accounts `viewerId` blocked, newest block first, at most `BLOCK_LIST_LIMIT`. */
export async function listBlockedAccounts(databaseUrl: string, viewerId: string): Promise<BlockedAccount[]> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    SELECT u.handle, u.avatar_url
    FROM user_blocks b JOIN app_users u ON u.id = b.blocked_user_id
    WHERE b.blocker_user_id = ${viewerId}::uuid
    ORDER BY b.created_at DESC, u.handle
    LIMIT ${BLOCK_LIST_LIMIT}`) as { handle: string; avatar_url: string | null }[];
  return rows.map(row => ({ handle: row.handle, avatarURL: row.avatar_url }));
}
