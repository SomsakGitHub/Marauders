import { neon } from "@neondatabase/serverless";
import { FeedValidationError, assertHttpsStreamUrl, type Sex, type ViewerPosition } from "../validation";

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
 * The numbers of the ranked feed (`GET /v1/feed?seed=`). A post weighs F × L × R and comes first with a chance in
 * proportion to its weight. They are first guesses: production held 5 posts when they were chosen, so nothing could be
 * tuned. A boost of 0 switches its factor off.
 *  - F, new:      1 + newBoost × 0.5^(age in hours / newHalfLifeHours)  (4 for a post just made, 2.5 after a day, about 1 after a week)
 *  - L, likes:    1 + likeBoost × ln(1 + likes)                         (1.7 with 3 likes, 2.2 with 10, 3.3 with 100)
 *  - R, followed: 1 + followBoost when the viewer follows the author    (3 for a followed author; 1 for anyone else and for a guest)
 */
export const FEED_RANK = { newBoost: 3, newHalfLifeHours: 24, likeBoost: 0.5, followBoost: 2 } as const;

/**
 * The time a ranked feed is scored at: `now` rounded down to the hour, as an ISO 8601 string. Inside that hour nothing
 * time-based moves (a post's age, which likes and follows count), so every page of a launch is cut from one order.
 */
export function rankingClock(now: Date): string {
  const hour = 60 * 60 * 1000;
  return new Date(Math.floor(now.getTime() / hour) * hour).toISOString();
}

/**
 * The numbers of the order of a feed that carries a seed and a position (`X-Viewer-Position`): up to `leadCount` posts that
 * lie within the outer of the three `ringsKm` of the viewer and have at least `minLikes` likes now come first, the inner
 * ring first and, inside a ring, the most liked first; every other post follows from near to far. The rings only widen
 * (5, 10 and 20 km), and three equal numbers make one radius. They are first guesses: production held 7 posts when they
 * were chosen. A `leadCount` of 0 switches the order off.
 */
export type FeedNear = { readonly leadCount: number; readonly ringsKm: readonly [number, number, number]; readonly minLikes: number };
export const FEED_NEAR: FeedNear = { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 };

/**
 * One page of the feed for the viewer `viewerId`, or for a guest when it is null. Everyone gets the same clips except
 * the ones hidden from this viewer (the hidden rule of the spec's section 7): a block joins the viewer and the clip's
 * owner, in either direction, or the viewer reported the clip. The rule is a `NOT EXISTS` pair in the WHERE, before the
 * ORDER BY and the LIMIT, so a page stays full; the driver composes no fragments, so each statement writes it out. A
 * null viewer matches no row of either table, so a guest's page is the whole list from the same statement. The count
 * subqueries are not filtered, and the cursor's own place in the order is read without the rule: a clip the viewer hid
 * is still a place to page from.
 *
 * The page can be narrowed by who wrote the post: `country` is the author's `app_users.country` and `sex` the author's
 * `app_users.sex`, each null for no filter, and both together are an AND. The rule is that **a filtered feed is the
 * ordinary feed computed over the matching posts alone**: each predicate sits in the WHERE that holds the hidden rule,
 * before the ORDER BY and the LIMIT, so every page but the last stays full, the cursor never skips or repeats a matching
 * post, and a post that is filtered out takes no place in any order. An author with no sex (or no country), the viewer's
 * own posts too, is on the feed only while that filter is null. The three orders write the predicates where each reads the
 * author: newest first beside `u.country`; ranked in the outer WHERE on the derived table `s`, which for that selects
 * `u.sex` as it does `u.country`; nearest first in the innermost WHERE, below the lead slots' window (see the last
 * paragraph). The values are only bound, never logged, and `sex` is the last parameter, so every earlier call stays valid.
 *
 * With a `seed` the page is a weighted shuffle instead of newest first (`FEED_RANK` has the numbers; with a position too the
 * order is by distance, see the last paragraph). Every post gets
 * the score `-ln(u) / w` and a page is cut from the ascending order of that score, then of the id: `u` is a number
 * strictly between 0 and 1 from a hash of the post's id and the seed, and `w` the post's weight, so a post of weight 4
 * comes first four times as often as one of weight 1. The score counts only the likes and the follows made at or before
 * `rankingClock(now)`, so every page of a launch is cut from one order. Each statement writes the score out, and the
 * cursor's own score is read from `feed_videos` alone, like its place above. A statement that lists a page has no `WITH`
 * (a CTE with a LIMIT could cut a page before the rule), so the scores sit in a derived table and the rule in the outer
 * WHERE. A cursor whose post was deleted gives an empty page, as it does without a seed.
 *
 * The age enters as `power(0.5, age / half-life)`. PostgreSQL's float8 `power` raises "value out of range: underflow" when
 * the result would round to 0, which 0.5^x does from x = 1075 (a post about 2.9 years old at a 24 hour half-life), and a
 * platform whose pow() flags a denormal result may raise an error from about x = 1022. One such post would fail every
 * ranked page for everyone, so the exponent is capped at 60 half-lives, where the factor is 1 to the last bit anyway
 * (3 x 0.5^60 is about 2.6e-18).
 *
 * With a `seed` and a `position` (and a `near.leadCount` above 0) the page is ordered by distance, with a lead list in front
 * (`FEED_NEAR` has the numbers). The leads are up to `near.leadCount` posts that have both coordinates within the outer ring
 * of the viewer (great-circle distance) and at least `near.minLikes` likes now (not at the ranking clock); they are numbered by
 * ring (inside the first ring, inside the second, inside the third), then the most liked, then the nearer, then the newer, then
 * the larger id. Everyone else follows from near to far, a post without both coordinates after all that have them, then the
 * newer, then the smaller id (one keyset direction). The seed, the ranking clock and the boosts of `FEED_RANK` play no part,
 * so two launches from one place show one order until a like or a post changes it. The page is cut from one total order,
 * `(lead slot, dist_key, recent_key, id)`: the slot is 1 to `leadCount` for a lead and `leadCount + 1` for everybody else,
 * so keyset paging holds for any page size. The leads are numbered by a window function over the posts the viewer can see,
 * so the hidden rule, the country filter and the sex filter sit in the innermost WHERE, below the window: a post the viewer
 * hid, or the filters leave out, takes no slot and no place. The cursor's slot is read from the same window
 * (`max(...) OVER ()`), so a cursor that is no longer a lead, or that the viewer hid, pages as an ordinary post; its
 * distance and its age are read from `feed_videos` alone with the page's own expressions, and a deleted cursor gives an
 * empty page. The distance is measured only for a post that has both coordinates (`greatest()` ignores a NULL, so a post
 * with one coordinate would read as distance 0) and clamps the arguments of `sqrt` and `asin`: rounding can push either
 * past its range, and one such row would fail every page. Without a position, without a seed or with a lead count of 0
 * nothing above applies and the statements are the ones before it.
 */
export async function listFeedVideos(
  databaseUrl: string,
  limit: number,
  cursor: string | null,
  country: string | null = null,
  viewerId: string | null = null,
  seed: string | null = null,
  now: Date = new Date(),
  position: ViewerPosition | null = null,
  near: FeedNear = FEED_NEAR,
  sex: Sex | null = null,
): Promise<FeedItemJson[]> {
  const sql = neon(databaseUrl);

  if (seed !== null) {
    const clock = rankingClock(now);
    const { newBoost, newHalfLifeHours, likeBoost, followBoost } = FEED_RANK;

    if (position !== null && near.leadCount > 0) {
      const { leadCount, ringsKm, minLikes } = near;
      const [ring1, ring2, ring3] = ringsKm;
      const { latitude, longitude } = position;
      const nearRows = (cursor
        ? await sql`
            SELECT p.id, p.stream_url, p.latitude, p.longitude, p.author_name, p.avatar_url, p.caption, p.audio_assessment, p.photo_urls, p.country, p.like_count, p.comment_count
            FROM (
              SELECT t.*,
                CASE WHEN t.candidate_rank <= ${leadCount}::int THEN t.candidate_rank ELSE ${leadCount}::int + 1 END AS lead_slot,
                COALESCE(max(CASE WHEN t.id = ${cursor}::uuid THEN CASE WHEN t.candidate_rank <= ${leadCount}::int THEN t.candidate_rank ELSE ${leadCount}::int + 1 END END) OVER (), ${leadCount}::int + 1) AS cursor_slot
              FROM (
                SELECT n.*,
                  CASE WHEN n.is_candidate THEN row_number() OVER (PARTITION BY n.is_candidate ORDER BY (CASE WHEN n.dist_km <= ${ring1}::float8 THEN 1 WHEN n.dist_km <= ${ring2}::float8 THEN 2 ELSE 3 END), n.like_count DESC, n.dist_km, n.created_at DESC, n.id DESC) END AS candidate_rank,
                  COALESCE(n.dist_km, 'Infinity'::float8) AS dist_key,
                  -extract(epoch FROM n.created_at) AS recent_key
                FROM (
                  SELECT s.*, COALESCE(s.dist_km <= ${ring3}::float8 AND s.like_count >= ${minLikes}::int, false) AS is_candidate
                  FROM (
                    SELECT v.id, v.stream_url, v.latitude, v.longitude, v.created_at, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
                      (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
                      (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
                      CASE WHEN v.latitude IS NOT NULL AND v.longitude IS NOT NULL THEN (2 * 6371.0088::float8 * asin(least(1::float8, sqrt(greatest(0::float8,
                      power(sin(radians(v.latitude - ${latitude}::float8) / 2), 2)
                      + cos(radians(${latitude}::float8)) * cos(radians(v.latitude)) * power(sin(radians(v.longitude - ${longitude}::float8) / 2), 2)))))) END AS dist_km
                    FROM feed_videos v
                    LEFT JOIN app_users u ON u.id = v.owner_user_id
                    WHERE (${country}::text IS NULL OR u.country = ${country})
                      AND (${sex}::text IS NULL OR u.sex = ${sex})
                      AND NOT EXISTS (SELECT 1 FROM user_blocks b
                        WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
                          OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
                      AND NOT EXISTS (SELECT 1 FROM reports r
                        WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
                  ) s
                ) n
              ) t
            ) p
            WHERE (p.lead_slot, p.dist_key, p.recent_key, p.id) > (SELECT p.cursor_slot, COALESCE(CASE WHEN k.latitude IS NOT NULL AND k.longitude IS NOT NULL THEN (2 * 6371.0088::float8 * asin(least(1::float8, sqrt(greatest(0::float8,
                power(sin(radians(k.latitude - ${latitude}::float8) / 2), 2)
                + cos(radians(${latitude}::float8)) * cos(radians(k.latitude)) * power(sin(radians(k.longitude - ${longitude}::float8) / 2), 2)))))) END, 'Infinity'::float8), -extract(epoch FROM k.created_at), k.id
              FROM feed_videos k WHERE k.id = ${cursor}::uuid)
            ORDER BY p.lead_slot, p.dist_key, p.recent_key, p.id
            LIMIT ${limit}
          `
        : await sql`
            SELECT p.id, p.stream_url, p.latitude, p.longitude, p.author_name, p.avatar_url, p.caption, p.audio_assessment, p.photo_urls, p.country, p.like_count, p.comment_count
            FROM (
              SELECT t.*,
                CASE WHEN t.candidate_rank <= ${leadCount}::int THEN t.candidate_rank ELSE ${leadCount}::int + 1 END AS lead_slot
              FROM (
                SELECT n.*,
                  CASE WHEN n.is_candidate THEN row_number() OVER (PARTITION BY n.is_candidate ORDER BY (CASE WHEN n.dist_km <= ${ring1}::float8 THEN 1 WHEN n.dist_km <= ${ring2}::float8 THEN 2 ELSE 3 END), n.like_count DESC, n.dist_km, n.created_at DESC, n.id DESC) END AS candidate_rank,
                  COALESCE(n.dist_km, 'Infinity'::float8) AS dist_key,
                  -extract(epoch FROM n.created_at) AS recent_key
                FROM (
                  SELECT s.*, COALESCE(s.dist_km <= ${ring3}::float8 AND s.like_count >= ${minLikes}::int, false) AS is_candidate
                  FROM (
                    SELECT v.id, v.stream_url, v.latitude, v.longitude, v.created_at, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
                      (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
                      (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
                      CASE WHEN v.latitude IS NOT NULL AND v.longitude IS NOT NULL THEN (2 * 6371.0088::float8 * asin(least(1::float8, sqrt(greatest(0::float8,
                      power(sin(radians(v.latitude - ${latitude}::float8) / 2), 2)
                      + cos(radians(${latitude}::float8)) * cos(radians(v.latitude)) * power(sin(radians(v.longitude - ${longitude}::float8) / 2), 2)))))) END AS dist_km
                    FROM feed_videos v
                    LEFT JOIN app_users u ON u.id = v.owner_user_id
                    WHERE (${country}::text IS NULL OR u.country = ${country})
                      AND (${sex}::text IS NULL OR u.sex = ${sex})
                      AND NOT EXISTS (SELECT 1 FROM user_blocks b
                        WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
                          OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
                      AND NOT EXISTS (SELECT 1 FROM reports r
                        WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
                  ) s
                ) n
              ) t
            ) p
            ORDER BY p.lead_slot, p.dist_key, p.recent_key, p.id
            LIMIT ${limit}
          `) as FeedRow[];

      return mapFeedRows(nearRows);
    }

    const rankedRows = (cursor
      ? await sql`
          SELECT s.id, s.stream_url, s.latitude, s.longitude, s.author_name, s.avatar_url, s.caption, s.audio_assessment, s.photo_urls, s.country, s.like_count, s.comment_count
          FROM (
            SELECT v.id, v.stream_url, v.latitude, v.longitude, v.owner_user_id, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country, u.sex,
              (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
              (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
              -ln(((('x' || substr(md5(v.id::text || ':' || ${seed}::text), 1, 13))::bit(52)::bigint)::float8 + 0.5) / 4503599627370496.0)
                / ( (1 + ${newBoost}::float8 * power(0.5::float8, least(greatest(0::float8, extract(epoch FROM (${clock}::timestamptz - v.created_at))::float8) / 3600.0 / ${newHalfLifeHours}::float8, 60::float8)))
                  * (1 + ${likeBoost}::float8 * ln(1 + (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id AND l.created_at <= ${clock}::timestamptz)::float8))
                  * (1 + ${followBoost}::float8 * (CASE WHEN EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = v.owner_user_id AND f.created_at <= ${clock}::timestamptz) THEN 1 ELSE 0 END)::float8) ) AS rank_key
            FROM feed_videos v
            LEFT JOIN app_users u ON u.id = v.owner_user_id
          ) s
          WHERE (${country}::text IS NULL OR s.country = ${country})
            AND (${sex}::text IS NULL OR s.sex = ${sex})
            AND (s.rank_key, s.id) > (
              SELECT -ln(((('x' || substr(md5(k.id::text || ':' || ${seed}::text), 1, 13))::bit(52)::bigint)::float8 + 0.5) / 4503599627370496.0)
                / ( (1 + ${newBoost}::float8 * power(0.5::float8, least(greatest(0::float8, extract(epoch FROM (${clock}::timestamptz - k.created_at))::float8) / 3600.0 / ${newHalfLifeHours}::float8, 60::float8)))
                  * (1 + ${likeBoost}::float8 * ln(1 + (SELECT count(*) FROM video_likes l WHERE l.video_id = k.id AND l.created_at <= ${clock}::timestamptz)::float8))
                  * (1 + ${followBoost}::float8 * (CASE WHEN EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = k.owner_user_id AND f.created_at <= ${clock}::timestamptz) THEN 1 ELSE 0 END)::float8) ),
                k.id
              FROM feed_videos k WHERE k.id = ${cursor}::uuid
            )
            AND NOT EXISTS (SELECT 1 FROM user_blocks b
              WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = s.owner_user_id)
                OR (b.blocker_user_id = s.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
            AND NOT EXISTS (SELECT 1 FROM reports r
              WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = s.id)
          ORDER BY s.rank_key, s.id
          LIMIT ${limit}
        `
      : await sql`
          SELECT s.id, s.stream_url, s.latitude, s.longitude, s.author_name, s.avatar_url, s.caption, s.audio_assessment, s.photo_urls, s.country, s.like_count, s.comment_count
          FROM (
            SELECT v.id, v.stream_url, v.latitude, v.longitude, v.owner_user_id, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country, u.sex,
              (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
              (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
              -ln(((('x' || substr(md5(v.id::text || ':' || ${seed}::text), 1, 13))::bit(52)::bigint)::float8 + 0.5) / 4503599627370496.0)
                / ( (1 + ${newBoost}::float8 * power(0.5::float8, least(greatest(0::float8, extract(epoch FROM (${clock}::timestamptz - v.created_at))::float8) / 3600.0 / ${newHalfLifeHours}::float8, 60::float8)))
                  * (1 + ${likeBoost}::float8 * ln(1 + (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id AND l.created_at <= ${clock}::timestamptz)::float8))
                  * (1 + ${followBoost}::float8 * (CASE WHEN EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = v.owner_user_id AND f.created_at <= ${clock}::timestamptz) THEN 1 ELSE 0 END)::float8) ) AS rank_key
            FROM feed_videos v
            LEFT JOIN app_users u ON u.id = v.owner_user_id
          ) s
          WHERE (${country}::text IS NULL OR s.country = ${country})
            AND (${sex}::text IS NULL OR s.sex = ${sex})
            AND NOT EXISTS (SELECT 1 FROM user_blocks b
              WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = s.owner_user_id)
                OR (b.blocker_user_id = s.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
            AND NOT EXISTS (SELECT 1 FROM reports r
              WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = s.id)
          ORDER BY s.rank_key, s.id
          LIMIT ${limit}
        `) as FeedRow[];

    return mapFeedRows(rankedRows);
  }

  const rows = (cursor
    ? await sql`
        SELECT v.id, v.stream_url, v.latitude, v.longitude, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
          (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
          (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count
        FROM feed_videos v
        LEFT JOIN app_users u ON u.id = v.owner_user_id
        WHERE (${country}::text IS NULL OR u.country = ${country})
          AND (${sex}::text IS NULL OR u.sex = ${sex})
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
          AND (${sex}::text IS NULL OR u.sex = ${sex})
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
