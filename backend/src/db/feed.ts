import { neon } from "@neondatabase/serverless";
import { FeedValidationError, assertHttpsStreamUrl } from "../validation";

type FeedRow = {
  id: string;
  stream_url: string;
  latitude: number | null;
  longitude: number | null;
  country: string | null;
  author_name?: string | null;
  avatar_url?: string | null;
  caption?: string | null;
  audio_assessment?: Record<string, unknown> | null;
  /** Whatever the column holds: a row from before it existed has none, and a clip has NULL. Read through `photoUrlsOf`. */
  photo_urls?: unknown;
  like_count?: number | null;
  comment_count?: number | null;
};

export type FeedItemJson = {
  id: string;
  streamURL: string;
  latitude: number | null;
  longitude: number | null;
  country: string | null;
  authorName: string | null;
  authorAvatarURL: string | null;
  caption: string | null;
  audioAssessment: Record<string, unknown> | null;
  /** The photos of a photo post in display order, as https URLs, `streamURL` being the first; null for a clip. */
  photoURLs: string[] | null;
  likeCount: number;
  /** Whether the viewer who asked likes the clip; false for a guest and wherever the viewer is not looked up. */
  likedByViewer: boolean;
  commentCount: number;
  /** Whether the viewer who asked posted the clip; false for a guest and wherever the viewer is not looked up. */
  postedByViewer: boolean;
  /**
   * Whether the viewer who asked follows the clip's author; false for a guest and wherever not looked up, null for a
   * signed-in viewer when the clip has no owner account to follow.
   */
  authorFollowedByViewer: boolean | null;
};

/** Fallback author name when an owner row is missing (should not happen post-auth). */
const UPLOAD_AUTHOR_NAME = "@marauders";

/**
 * One page of the feed for the viewer `viewerId`, or for a guest when it is null. Everyone gets the same clips except
 * the ones hidden from this viewer (the hidden rule of the spec's section 7): a block joins the viewer and the clip's
 * owner, in either direction, or the viewer reported the clip. The rule is a `NOT EXISTS` pair in the WHERE, before the
 * ORDER BY and the LIMIT, so a page stays full; the driver composes no fragments, so each statement writes it out. A
 * null viewer matches no row of either table, so a guest's page is the whole list from the same statement. The count
 * subqueries are not filtered, and the cursor's own place in the order is read without the rule: a clip the viewer hid
 * is still a place to page from.
 */
export async function listFeedVideos(
  databaseUrl: string,
  limit: number,
  cursor: string | null,
  country: string | null = null,
  viewerId: string | null = null,
): Promise<FeedItemJson[]> {
  const sql = neon(databaseUrl);

  const rows = (cursor
    ? await sql`
        SELECT v.id, v.stream_url, v.latitude, v.longitude, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
          (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
          (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count
        FROM feed_videos v
        LEFT JOIN app_users u ON u.id = v.owner_user_id
        WHERE (${country}::text IS NULL OR u.country = ${country})
          AND (v.sort_order, v.created_at, v.id) < (
            SELECT sort_order, created_at, id FROM feed_videos WHERE id = ${cursor}::uuid
          )
          AND NOT EXISTS (SELECT 1 FROM user_blocks b
            WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
              OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
          AND NOT EXISTS (SELECT 1 FROM reports r
            WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
        ORDER BY v.sort_order DESC, v.created_at DESC, v.id DESC
        LIMIT ${limit}
      `
    : await sql`
        SELECT v.id, v.stream_url, v.latitude, v.longitude, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
          (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
          (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count
        FROM feed_videos v
        LEFT JOIN app_users u ON u.id = v.owner_user_id
        WHERE (${country}::text IS NULL OR u.country = ${country})
          AND NOT EXISTS (SELECT 1 FROM user_blocks b
            WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
              OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
          AND NOT EXISTS (SELECT 1 FROM reports r
            WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
        ORDER BY v.sort_order DESC, v.created_at DESC, v.id DESC
        LIMIT ${limit}
      `) as FeedRow[];

  return mapFeedRows(rows);
}

/**
 * The newest clips of the account `userId` for the viewer `viewerId`, or for a guest when it is null; the account's own
 * profile passes none, as no block and no report can join a person and their own clips. The whole hidden rule of
 * `listFeedVideos` is here, though the profile route has already answered 404 for a blocked pair before it asks for the
 * clips: one rule in every statement that lists clips, and a block that arrives between the two statements hides them too.
 */
export async function listUserFeedVideos(
  databaseUrl: string,
  userId: string,
  limit: number,
  viewerId: string | null = null,
): Promise<FeedItemJson[]> {
  const sql = neon(databaseUrl);

  const rows = (await sql`
    SELECT v.id, v.stream_url, v.latitude, v.longitude, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
          (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
          (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count
    FROM feed_videos v
    LEFT JOIN app_users u ON u.id = v.owner_user_id
    WHERE v.owner_user_id = ${userId}::uuid
      AND NOT EXISTS (SELECT 1 FROM user_blocks b
        WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
          OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
      AND NOT EXISTS (SELECT 1 FROM reports r
        WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
    ORDER BY v.sort_order DESC, v.created_at DESC, v.id DESC
    LIMIT ${limit}
  `) as FeedRow[];

  return mapFeedRows(rows);
}

/**
 * Deletes a post owned by `ownerUserId` and returns where its files are stored: its stream URL, and the photo URLs of a
 * photo post in display order (the first is also the stream URL), `[]` for a clip. Null if the post is not found or not
 * owned. The photos are read leniently, only the string entries of a list, because the row is already gone and a value
 * this does not understand must not stop the caller from removing the files it does.
 */
export async function deleteFeedVideo(
  databaseUrl: string,
  videoId: string,
  ownerUserId: string,
): Promise<{ streamUrl: string; photoUrls: string[] } | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    DELETE FROM feed_videos
    WHERE id = ${videoId}::uuid AND owner_user_id = ${ownerUserId}::uuid
    RETURNING stream_url, photo_urls
  `) as { stream_url: string; photo_urls?: unknown }[];

  const row = rows[0];
  if (!row) {
    return null;
  }
  const photoUrls = Array.isArray(row.photo_urls)
    ? row.photo_urls.filter((entry): entry is string => typeof entry === "string")
    : [];
  return { streamUrl: row.stream_url, photoUrls };
}

/**
 * The photos of a stored post in display order, or null for a clip. A row from before the column existed has no value and
 * a clip has NULL; anything else that is not a list with an entry in it is a value the database should never hold, and
 * reads as a clip too rather than break the page. A list is answered only when every entry is an https URL: one that is
 * not fails the row, as a bad `stream_url` does.
 */
function photoUrlsOf(row: FeedRow): string[] | null {
  const value = row.photo_urls;
  if (!Array.isArray(value) || value.length === 0) {
    return null;
  }
  const urls: string[] = [];
  for (const entry of value) {
    // Only a string goes to the check: given a list of URLs it would pass them as one text, and given null it would throw.
    if (typeof entry !== "string") {
      throw new FeedValidationError("invalid photo URL in database row");
    }
    assertHttpsStreamUrl(entry);
    urls.push(entry);
  }
  return urls;
}

function mapFeedRows(rows: FeedRow[]): FeedItemJson[] {  return rows.map((row) => {
    assertHttpsStreamUrl(row.stream_url);
    return {
      id: row.id,
      streamURL: row.stream_url,
      latitude: row.latitude,
      longitude: row.longitude,
      country: row.country,
      authorName: row.author_name ?? null,
      authorAvatarURL: row.avatar_url ?? null,
      caption: row.caption ?? null,
    audioAssessment: row.audio_assessment ?? null,
      photoURLs: photoUrlsOf(row),
      likeCount: Number(row.like_count ?? 0),
      likedByViewer: false,
      commentCount: Number(row.comment_count ?? 0),
      postedByViewer: false,
      authorFollowedByViewer: false,
    };
  });
}

/** Thrown when a keyed insert finds the account's upload key already taken: a request with the same key won. */
export class UploadKeyConflictError extends Error {
  constructor() {
    super("upload key conflict");
    this.name = "UploadKeyConflictError";
  }
}

/**
 * Stores a clip, or a photo post when `photoUrls` is given: the photos in display order, the first being `streamUrl`. A
 * clip passes null and stores SQL NULL in `photo_urls`: the JSON text `null` would fail the column's check.
 */
export async function insertFeedVideo(
  databaseUrl: string,
  streamUrl: string,
  latitude: number,
  longitude: number,
  ownerUserId: string,
  caption: string = "",
  audioAssessment: Record<string, unknown> | null = null,
  uploadKey: string | null = null,
  photoUrls: string[] | null = null,
): Promise<FeedItemJson> {
  assertHttpsStreamUrl(streamUrl);

  const sql = neon(databaseUrl);

  if (uploadKey !== null) {
    // The insert below plus the key. A second request with the same key for this account inserts nothing and gets no
    // row back, which is how the caller learns that it lost the race.
    const keyedRows = (await sql`
      INSERT INTO feed_videos (
        stream_url,
        author_name,
        caption,
        sort_order,
        latitude,
        longitude,
        owner_user_id,
        audio_assessment,
        photo_urls,
        upload_key
      )
      VALUES (
        ${streamUrl},
        COALESCE((SELECT handle FROM app_users WHERE id = ${ownerUserId}::uuid), ${UPLOAD_AUTHOR_NAME}),
        ${caption},
        (SELECT COALESCE(MAX(sort_order), 0) + 10 FROM feed_videos),
        ${latitude},
        ${longitude},
        ${ownerUserId}::uuid,
        ${audioAssessment === null ? null : JSON.stringify(audioAssessment)}::jsonb,
        ${photoUrls === null ? null : JSON.stringify(photoUrls)}::jsonb,
        ${uploadKey}::uuid
      )
      ON CONFLICT (owner_user_id, upload_key) WHERE upload_key IS NOT NULL DO NOTHING
      RETURNING id, stream_url, latitude, longitude, author_name,
        (SELECT avatar_url FROM app_users WHERE id = ${ownerUserId}::uuid) AS avatar_url,
        caption, audio_assessment, photo_urls
    `) as FeedRow[];

    const keyedRow = keyedRows[0];
    if (!keyedRow) {
      throw new UploadKeyConflictError();
    }
    return mapUploadedRow(keyedRow);
  }

  // Without a key this is the statement every build before the key ran, plus the photo list: it never reads or writes
  // upload_key.
  const rows = (await sql`
    INSERT INTO feed_videos (
      stream_url,
      author_name,
      caption,
      sort_order,
      latitude,
      longitude,
      owner_user_id,
      audio_assessment,
      photo_urls
    )
    VALUES (
      ${streamUrl},
      COALESCE((SELECT handle FROM app_users WHERE id = ${ownerUserId}::uuid), ${UPLOAD_AUTHOR_NAME}),
      ${caption},
      (SELECT COALESCE(MAX(sort_order), 0) + 10 FROM feed_videos),
      ${latitude},
      ${longitude},
      ${ownerUserId}::uuid,
      ${audioAssessment === null ? null : JSON.stringify(audioAssessment)}::jsonb,
      ${photoUrls === null ? null : JSON.stringify(photoUrls)}::jsonb
    )
    RETURNING id, stream_url, latitude, longitude, author_name,
      (SELECT avatar_url FROM app_users WHERE id = ${ownerUserId}::uuid) AS avatar_url,
      caption, audio_assessment, photo_urls
  `) as FeedRow[];

  const row = rows[0];
  if (!row) {
    throw new Error("insert failed");
  }

  return mapUploadedRow(row);
}

/** The clip an account stored under an upload key, or null when the key is new to the account. */
export async function findFeedVideoByUploadKey(
  databaseUrl: string,
  ownerUserId: string,
  uploadKey: string,
): Promise<FeedItemJson | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    SELECT v.id, v.stream_url, v.latitude, v.longitude, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls
    FROM feed_videos v
    LEFT JOIN app_users u ON u.id = v.owner_user_id
    WHERE v.owner_user_id = ${ownerUserId}::uuid AND v.upload_key = ${uploadKey}::uuid
    LIMIT 1
  `) as FeedRow[];

  const row = rows[0];
  return row ? mapUploadedRow(row) : null;
}

/** The answer for a clip its uploader just stored or stored earlier: counters at zero, posted by the viewer. */
function mapUploadedRow(row: FeedRow): FeedItemJson {
  return {
    id: row.id,
    streamURL: row.stream_url,
    latitude: row.latitude,
    longitude: row.longitude,
    country: null,
    authorName: row.author_name ?? null,
    authorAvatarURL: row.avatar_url ?? null,
    caption: row.caption ?? null,
    audioAssessment: row.audio_assessment ?? null,
    photoURLs: photoUrlsOf(row),
    likeCount: 0,
    likedByViewer: false,
    commentCount: 0,
    // Only the uploader is answered with the clip.
    postedByViewer: true,
    authorFollowedByViewer: false,
  };
}
