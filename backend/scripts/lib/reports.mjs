// The commands of `npm run reports`: read the reports, remove what one points at, dismiss them, ban an account and
// lift a ban. Two of them delete data, and they follow the `db:purge` rule: show what will go, ask for the
// environment's phrase, delete the bucket objects one at a time, and only when every one of them worked delete the
// rows, because the rows are the only list of which objects exist. A failed run leaves the rows and a re-run finishes.
// `ban` writes its deny row first (after the phrase), so a ban stopped halfway already refuses the next Apple sign-in.
// The database and the bucket arrive as arguments, so test/scripts/reports.test.mjs runs this with fakes.
//
// Nothing printed here is a secret: no database URL, no token and no Apple user id. User text (captions, notes,
// comments) is printed quoted by JSON.stringify, so a newline or a terminal control character stays on one line.

import { keysToDeleteForRow, mediaKeyFromStreamUrl } from "./r2.mjs";
import { UsageError } from "./targets.mjs";

const REPORT_NUMBER = /^[1-9][0-9]{0,17}$/;
const HANDLE_BODY = /^[a-z0-9._]{1,63}$/;

/** A report number as the owner typed it (`reports remove 12`), refused before any statement when it is not one. */
function reportNumber(number) {
  const text = String(number ?? "").trim();
  if (!REPORT_NUMBER.test(text)) {
    throw new UsageError(`"${text}" is not a report number — use the number \`list\` shows`);
  }
  return text;
}

/** A handle read the way the Worker's parseHandle reads it: an optional `@`, any case, stored as `@` plus lowercase. */
function handleFrom(raw) {
  const trimmed = String(raw ?? "").trim();
  const body = (trimmed.startsWith("@") ? trimmed.slice(1) : trimmed).toLowerCase();
  if (!HANDLE_BODY.test(body)) {
    throw new UsageError("a handle is @ followed by 1 to 63 letters, numbers, dots or underscores");
  }
  return `@${body}`;
}

const quoted = (text) => JSON.stringify(text ?? "");
const when = (date) => `${new Date(date).toISOString().slice(0, 16).replace("T", " ")} UTC`;
const plural = (count, word) => `${count} ${word}${Number(count) === 1 ? "" : "s"}`;

function targetOf(row) {
  if (row.target_video_id) return { kind: "clip", key: `clip:${row.target_video_id}` };
  if (row.target_comment_id) return { kind: "comment", key: `comment:${row.target_comment_id}` };
  return { kind: "person", key: `person:${row.target_user_id}` };
}

function describeTarget(kind, row) {
  if (kind === "clip") return `${row.clip_handle}  ${quoted(row.clip_caption)}  ${row.target_video_id}`;
  if (kind === "comment") return `${quoted(row.comment_body)}  by ${row.comment_author_handle}`;
  return `${row.person_handle}  ${plural(row.person_clips, "clip")}, ${plural(row.person_comments, "comment")}`;
}

/**
 * Prints the reports grouped by target, the target with the oldest report first. A group is numbered by its oldest open
 * report (the number `remove` and `dismiss` take), or by its oldest report when every one is dismissed (`all` only).
 * Read only.
 */
export async function listReports({ sql, all, log }) {
  const rows = await sql`
    SELECT r.id, r.reason, r.note, r.created_at, r.dismissed_at,
           r.target_video_id, r.target_comment_id, r.target_user_id,
           reporter.handle AS reporter_handle,
           v.author_name AS clip_handle, v.caption AS clip_caption,
           c.body AS comment_body, comment_author.handle AS comment_author_handle,
           person.handle AS person_handle,
           (SELECT count(*) FROM feed_videos WHERE owner_user_id = person.id) AS person_clips,
           (SELECT count(*) FROM comments WHERE author_user_id = person.id) AS person_comments
    FROM reports AS r
    JOIN app_users AS reporter ON reporter.id = r.reporter_user_id
    LEFT JOIN feed_videos AS v ON v.id = r.target_video_id
    LEFT JOIN comments AS c ON c.id = r.target_comment_id
    LEFT JOIN app_users AS comment_author ON comment_author.id = c.author_user_id
    LEFT JOIN app_users AS person ON person.id = r.target_user_id
    WHERE ${all === true}::boolean OR r.dismissed_at IS NULL
    ORDER BY r.created_at ASC, r.id ASC
  `;
  if (rows.length === 0) {
    log(all === true ? "no reports" : "no open reports");
    return { groups: 0 };
  }

  const groups = new Map();
  for (const row of rows) {
    const { kind, key } = targetOf(row);
    if (!groups.has(key)) {
      groups.set(key, { kind, first: row, rows: [] });
    }
    groups.get(key).rows.push(row);
  }

  for (const { kind, first, rows: reports } of groups.values()) {
    const open = reports.filter((row) => row.dismissed_at === null);
    const number = (open[0] ?? reports[0]).id;
    const reasons = new Map();
    for (const row of reports) {
      reasons.set(row.reason, (reasons.get(row.reason) ?? 0) + 1);
    }
    const state = open.length === reports.length ? `${open.length} open` : `${open.length} open, ${reports.length - open.length} dismissed`;
    log(`#${number} ${kind}  ${state}  (${[...reasons].map(([reason, count]) => `${reason} ${count}`).join(", ")})`);
    log(`    ${kind.padEnd(8)}${describeTarget(kind, first)}`);
    const notes = reports.filter((row) => row.note).map((row) => quoted(row.note));
    if (notes.length > 0) {
      log(`    notes   ${notes.join(" / ")}`);
    }
    log(`    by      ${[...new Set(reports.map((row) => row.reporter_handle))].join(", ")}`);
    log(`    since   ${when(first.created_at)}`);
  }
  return { groups: groups.size };
}

/**
 * Deletes the objects at `keys` one call at a time; throws (after trying every key) when any delete failed, so the
 * caller's row statement never runs. `deleteObject(bucket, key)` answers `"deleted"`, `"missing"` or `"error: …"`.
 */
async function deleteObjects({ config, keys, deleteObject, log, rerun }) {
  let deleted = 0;
  let missing = 0;
  let errors = 0;
  for (const key of keys) {
    const result = await deleteObject(config.bucket, key);
    if (result === "deleted") {
      deleted += 1;
    } else if (result === "missing") {
      missing += 1;
    } else {
      errors += 1;
      log(`  ${key}: ${result}`);
    }
  }
  if (errors > 0) {
    throw new Error(`${errors} object delete(s) failed, so ${rerun}`);
  }
  log(`r2 deleted=${deleted} missing=${missing}`);
}

/**
 * Removes the clip or comment report `number` points at. A clip: its objects, then its row; a comment: its row. The
 * reports on it go with the row (ON DELETE CASCADE). A person report is refused: a person is removed with `ban`.
 */
export async function removeReported({ sql, config, number, confirm, deleteObject, log }) {
  const id = reportNumber(number);
  const [report] = await sql`
    SELECT r.id, r.target_video_id, r.target_comment_id, r.target_user_id,
           v.stream_url, v.photo_urls, v.author_name AS clip_handle, v.caption AS clip_caption,
           c.body AS comment_body, comment_author.handle AS comment_author_handle,
           person.handle AS person_handle
    FROM reports AS r
    LEFT JOIN feed_videos AS v ON v.id = r.target_video_id
    LEFT JOIN comments AS c ON c.id = r.target_comment_id
    LEFT JOIN app_users AS comment_author ON comment_author.id = c.author_user_id
    LEFT JOIN app_users AS person ON person.id = r.target_user_id
    WHERE r.id = ${id}::bigint
  `;
  if (!report) {
    throw new UsageError(`no report #${id} — \`list --all\` shows the numbers`);
  }
  const { kind } = targetOf(report);
  if (kind === "person") {
    throw new UsageError(`report #${id} is about a person, ${report.person_handle}: use ban ${report.person_handle}`);
  }

  if (kind === "clip") {
    const keys = keysToDeleteForRow(report.stream_url, report.photo_urls);
    log(`remove clip ${describeTarget(kind, report)}`);
    log(`r2 objects to try in ${config.bucket}: ${keys.length}`);
    await confirm(config.confirm.remove);
    await deleteObjects({
      config,
      keys,
      deleteObject,
      log,
      rerun: `the clip and its reports were left in place and a re-run of remove ${id} can try again`,
    });
    const removed = await sql`DELETE FROM feed_videos WHERE id = ${report.target_video_id}::uuid RETURNING id`;
    log(`clip rows removed: ${removed.length}`);
    return { kind, removed: removed.length };
  }

  log(`remove comment ${describeTarget(kind, report)}`);
  await confirm(config.confirm.remove);
  const removed = await sql`DELETE FROM comments WHERE id = ${report.target_comment_id}::uuid RETURNING id`;
  log(`comment rows removed: ${removed.length}`);
  return { kind, removed: removed.length };
}

/** Closes every open report on the target of report `number`, in one statement. The reporters' hides stay. */
export async function dismissReports({ sql, number, log }) {
  const id = reportNumber(number);
  const dismissed = await sql`
    UPDATE reports AS r SET dismissed_at = now()
    FROM reports AS chosen
    WHERE chosen.id = ${id}::bigint
      AND r.dismissed_at IS NULL
      AND r.target_video_id IS NOT DISTINCT FROM chosen.target_video_id
      AND r.target_comment_id IS NOT DISTINCT FROM chosen.target_comment_id
      AND r.target_user_id IS NOT DISTINCT FROM chosen.target_user_id
    RETURNING r.id
  `;
  if (dismissed.length === 0) {
    log(`no open report on the target of #${id} (an unknown number, or every report on it is dismissed already)`);
  } else {
    log(`dismissed ${plural(dismissed.length, "report")}: ${dismissed.map((row) => `#${row.id}`).join(", ")}`);
  }
  return { dismissed: dismissed.length };
}

/**
 * Ejects the account `handle`: shows it, asks for the phrase, then (1) writes its deny row, (2) deletes every object of
 * every clip (every photo of a photo post), of the avatar and of every voice message of every conversation the account
 * is part of (what the person sent and what they received: the cascade of (3) removes those rows, so their
 * `chat-audio/` objects must go first; the listing is the statement of listVoiceKeysForDeletion with no LIMIT, pinned
 * by the same test),
 * (3) deletes the clips and the account with the statement of deleteUserAndClips
 * (src/db/accountDeletion.ts; this is its copy, and test/scripts/reports.test.mjs fails when the two differ).
 * A failed object delete stops before (3), so a re-run finds the account and finishes; the deny row is written with
 * ON CONFLICT DO NOTHING, so the re-run adds no second one. A handle with no account but a deny row is already banned.
 */
export async function banAccount({ sql, config, handle, confirm, deleteObject, log }) {
  const wanted = handleFrom(handle);
  const [account] = await sql`
    SELECT u.id, u.apple_sub, u.handle, u.avatar_url,
           (SELECT count(*) FROM comments WHERE author_user_id = u.id) AS comments,
           (SELECT count(*) FROM reports AS r
             WHERE r.target_user_id = u.id
                OR r.target_video_id IN (SELECT id FROM feed_videos WHERE owner_user_id = u.id)
                OR r.target_comment_id IN (SELECT id FROM comments WHERE author_user_id = u.id)) AS reports_against,
           EXISTS (SELECT 1 FROM banned_apple_subs AS b WHERE b.apple_sub = u.apple_sub) AS denied
    FROM app_users AS u
    WHERE u.handle = ${wanted}
  `;
  if (!account) {
    const bans = await sql`SELECT handle, banned_at FROM banned_apple_subs WHERE handle = ${wanted}`;
    if (bans.length > 0) {
      log(`${wanted} is already banned (since ${when(bans[0].banned_at)}) and has no account: nothing to do`);
      return { alreadyBanned: true };
    }
    throw new UsageError(`no account ${wanted} and no ban stored under that handle — nothing was changed`);
  }

  const clips = await sql`SELECT id, stream_url, photo_urls FROM feed_videos WHERE owner_user_id = ${account.id}::uuid ORDER BY created_at ASC`;
  const keys = clips.flatMap((clip) => keysToDeleteForRow(clip.stream_url, clip.photo_urls));
  const avatarKey = mediaKeyFromStreamUrl(account.avatar_url ?? "");
  if (avatarKey !== null && avatarKey.startsWith("avatars/")) {
    keys.push(avatarKey);
  }
  // The statement of listVoiceKeysForDeletion (src/db/accountDeletion.ts) with no LIMIT and no total: this is its copy,
  // and test/scripts/reports.test.mjs fails when the two differ in anything else.
  const voice = await sql`
    SELECT m.audio_key
    FROM chat_messages m
    JOIN chat_conversations c ON c.id = m.conversation_id
    WHERE ${account.id}::uuid IN (c.user_low, c.user_high) AND m.audio_key IS NOT NULL
    ORDER BY m.created_at, m.id
  `;
  keys.push(...voice.map((row) => row.audio_key));

  log(`ban ${account.handle}`);
  log(`    clips            ${clips.length}`);
  log(`    comments         ${account.comments}`);
  log(`    chat audio       ${voice.length}`);
  log(`    reports against  ${account.reports_against}`);
  log(`    r2 objects to try in ${config.bucket}: ${keys.length}`);
  if (account.denied === true) {
    log("    already on the deny list: this run finishes the deletion");
  }
  await confirm(config.confirm.ban);

  await sql`INSERT INTO banned_apple_subs (apple_sub, handle) VALUES (${account.apple_sub}, ${account.handle}) ON CONFLICT DO NOTHING`;
  log(`deny row written: ${account.handle} can no longer sign in with Apple`);

  await deleteObjects({
    config,
    keys,
    deleteObject,
    log,
    rerun: `the account and its clips were left in place (the deny row stays, so sign-in is refused); run ban ${account.handle} again to finish`,
  });

  const userId = account.id;
  await sql`
    WITH deleted_clips AS (
      DELETE FROM feed_videos WHERE owner_user_id = ${userId}::uuid RETURNING id
    )
    DELETE FROM app_users WHERE id = ${userId}::uuid
  `;
  log(`account ${account.handle} and ${plural(clips.length, "clip")} deleted`);
  return { banned: true, clips: clips.length, keys: keys.length };
}

/** Prints every deny row by the handle stored at ban time, oldest first. The Apple user id is not printed. */
export async function listBans({ sql, log }) {
  const bans = await sql`SELECT handle, banned_at FROM banned_apple_subs ORDER BY banned_at ASC`;
  if (bans.length === 0) {
    log("no banned accounts");
  }
  for (const ban of bans) {
    log(`${ban.handle}  banned ${when(ban.banned_at)}`);
  }
  return { bans: bans.length };
}

/**
 * Deletes the NEWEST deny row stored under `handle` (by `banned_at`), so that Apple ID may sign in again (as a new
 * account), and says how many rows are left under the handle. Two rows share a handle only when a banned person's handle
 * was later taken by a new account that was banned too; the spec says unban removes ONE row, so a second run lifts the
 * next one and a run never lifts a second person's ban unseen. One statement: the row is picked and deleted together.
 * The final SELECT reads the table as it was before the DELETE (the CTEs share one snapshot), so the rows left are its
 * count minus the one removed.
 */
export async function unbanAccount({ sql, handle, log }) {
  const wanted = handleFrom(handle);
  const [counts] = await sql`
    WITH newest AS (
      SELECT apple_sub FROM banned_apple_subs WHERE handle = ${wanted} ORDER BY banned_at DESC, apple_sub DESC LIMIT 1
    ),
    removed AS (
      DELETE FROM banned_apple_subs WHERE apple_sub IN (SELECT apple_sub FROM newest) RETURNING 1
    )
    SELECT (SELECT count(*) FROM removed)::int AS removed,
      ((SELECT count(*) FROM banned_apple_subs WHERE handle = ${wanted}) - (SELECT count(*) FROM removed))::int AS remaining
  `;
  const removed = Number(counts.removed);
  const remaining = Number(counts.remaining);
  if (removed === 0) {
    log(`${wanted} is not banned: nothing to do`);
  } else if (remaining === 0) {
    log(`${wanted} may sign in again (${plural(removed, "deny row")} removed, none left under this handle)`);
  } else {
    log(
      `${wanted} may sign in again (the newest deny row removed, ${remaining} left under this handle: ` +
        `run unban ${wanted} again to remove the next one)`,
    );
  }
  return { removed, remaining };
}
