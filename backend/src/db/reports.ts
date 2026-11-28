import { neon } from "@neondatabase/serverless";

export type ReportKind = "clip" | "comment" | "user";

/** The reason codes the app sends; migration 024's `reports_reason` CHECK repeats them. */
export const REPORT_REASONS = ["spam", "harassment", "sexual", "violence", "hate", "private_info", "other"] as const;

export type ReportInput = {
  reporterId: string;
  kind: ReportKind;
  /** A lower-case clip or comment id, or a handle as `parseHandle` gives it. */
  target: string;
  reason: (typeof REPORT_REASONS)[number];
  note: string | null;
  alsoBlock: boolean;
};

export type ReportResult = { status: "created" | "existing"; blocked: boolean } | { status: "not_found" } | { status: "own_target" };

/**
 * Reports a clip, a comment or a person for `reporterId`, and with `alsoBlock` blocks the target's owner account and
 * ends the follows between the two, in ONE statement, so a failure leaves none of it.
 *
 * `target` finds the target under the block clauses of the hidden rule (spec section 7), so a target hidden from the
 * reporter by a block is not found, but not under the reporter's own reports, so a repeat still finds it. Its
 * `subject_id` is the account the target belongs to: the clip's owner (null for a clip with no owner account), the
 * comment's author (whose clip's owner must not have a block with the reporter either), or the person. The three
 * targets are bound apart, each null unless it is this kind's, so a handle is never cast to a uuid.
 *
 * The three `report_*` CTEs insert this kind's row when the target is not the reporter's own; each names the partial
 * unique index of its kind with its predicate, which Postgres needs to use a partial index as the conflict target, and
 * does nothing on a conflict, so a repeat keeps the first reason and note. `to_block`, `added_block` and
 * `removed_follows` are `setBlock`'s (db/blocks.ts) for the owner account, copied because the driver composes no
 * fragments; a test keeps the copies the same. All the CTEs see one snapshot, so `target` does not see the rows the
 * others write, and the final SELECT answers from that snapshot and from what the inserts returned.
 */
export async function createReport(databaseUrl: string, input: ReportInput): Promise<ReportResult> {
  const sql = neon(databaseUrl);
  const viewerId = input.reporterId;
  const videoId = input.kind === "clip" ? input.target : null;
  const commentId = input.kind === "comment" ? input.target : null;
  const handle = input.kind === "user" ? input.target : null;
  const rows = (await sql`
    WITH target AS (
      SELECT v.id AS video_id, NULL::uuid AS comment_id, NULL::uuid AS user_id, v.owner_user_id AS subject_id
      FROM feed_videos v
      WHERE v.id = ${videoId}::uuid
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
            OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
      UNION ALL
      SELECT NULL::uuid, c.id, NULL::uuid, c.author_user_id
      FROM comments c JOIN feed_videos v ON v.id = c.video_id
      WHERE c.id = ${commentId}::uuid
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = c.author_user_id)
            OR (b.blocker_user_id = c.author_user_id AND b.blocked_user_id = ${viewerId}::uuid))
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
            OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
      UNION ALL
      SELECT NULL::uuid, NULL::uuid, u.id, u.id
      FROM app_users u
      WHERE u.handle = ${handle}
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerId}::uuid))),
    report_clip AS (
      INSERT INTO reports (reporter_user_id, target_video_id, reason, note)
      SELECT ${viewerId}::uuid, video_id, ${input.reason}::text, ${input.note}::text
      FROM target WHERE video_id IS NOT NULL AND (subject_id IS NULL OR subject_id <> ${viewerId}::uuid)
      ON CONFLICT (reporter_user_id, target_video_id) WHERE target_video_id IS NOT NULL DO NOTHING RETURNING 1),
    report_comment AS (
      INSERT INTO reports (reporter_user_id, target_comment_id, reason, note)
      SELECT ${viewerId}::uuid, comment_id, ${input.reason}::text, ${input.note}::text
      FROM target WHERE comment_id IS NOT NULL AND (subject_id IS NULL OR subject_id <> ${viewerId}::uuid)
      ON CONFLICT (reporter_user_id, target_comment_id) WHERE target_comment_id IS NOT NULL DO NOTHING RETURNING 1),
    report_user AS (
      INSERT INTO reports (reporter_user_id, target_user_id, reason, note)
      SELECT ${viewerId}::uuid, user_id, ${input.reason}::text, ${input.note}::text
      FROM target WHERE user_id IS NOT NULL AND (subject_id IS NULL OR subject_id <> ${viewerId}::uuid)
      ON CONFLICT (reporter_user_id, target_user_id) WHERE target_user_id IS NOT NULL DO NOTHING RETURNING 1),
    to_block AS (SELECT subject_id AS id FROM target WHERE ${input.alsoBlock}::boolean AND subject_id <> ${viewerId}::uuid),
    added_block AS (
      INSERT INTO user_blocks (blocker_user_id, blocked_user_id)
      SELECT ${viewerId}::uuid, id FROM to_block
      ON CONFLICT (blocker_user_id, blocked_user_id) DO NOTHING RETURNING 1),
    removed_follows AS (
      DELETE FROM user_follows
      WHERE (follower_user_id = ${viewerId}::uuid AND followed_user_id IN (SELECT id FROM to_block))
        OR (follower_user_id IN (SELECT id FROM to_block) AND followed_user_id = ${viewerId}::uuid)
      RETURNING 1)
    SELECT EXISTS (SELECT 1 FROM target) AS found,
      EXISTS (SELECT 1 FROM target WHERE subject_id = ${viewerId}::uuid) AS own,
      EXISTS (SELECT 1 FROM report_clip UNION ALL SELECT 1 FROM report_comment UNION ALL SELECT 1 FROM report_user) AS inserted,
      EXISTS (SELECT 1 FROM to_block) AS blocked`) as { found: boolean; own: boolean; inserted: boolean; blocked: boolean }[];
  const row = rows[0];
  if (!row?.found) return { status: "not_found" };
  if (row.own) return { status: "own_target" };
  return { status: row.inserted ? "created" : "existing", blocked: row.blocked };
}
