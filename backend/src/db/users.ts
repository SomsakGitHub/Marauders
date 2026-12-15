import { neon } from "@neondatabase/serverless";

import type { ProfileUpdate, Sex } from "../validation";

type UserRow = { id: string };

type UserProfileRow = {
  id: string;
  handle: string;
  country: string | null;
  avatar_url: string | null;
  ready_for_sex: boolean;
  /** The CHECK of migration 029 keeps the column to the three codes and NULL. */
  sex: Sex | null;
  latitude: number | null;
  longitude: number | null;
  location_updated_at: string | null;
  video_count: number;
  follower_count: number;
  following_count: number;
  shares_location: boolean;
};

export type UserProfileJson = {
  id: string;
  handle: string;
  country: string | null;
  avatarURL: string | null;
  /** Whether the user shows "ready for sex" on their profile (off until they turn it on). */
  readyForSex: boolean;
  /** The sex the user shows on their profile: a code, or null until they pick one (and again after they take it off). */
  sex: Sex | null;
  latitude: number | null;
  longitude: number | null;
  locationUpdatedAt: string | null;
  videoCount: number;
  followerCount: number;
  followingCount: number;
  /** Whether the user shows their last location to mutual followers who share theirs. */
  sharesLocation: boolean;
};

export type PublicAccountJson = {
  userId: string;
  handle: string;
  country: string | null;
  avatarURL: string | null;
  /** Whether the account shows "ready for sex" on its profile (off until its owner turns it on). */
  readyForSex: boolean;
  /** The sex the account shows on its profile: a code, or null until its owner picks one (and again after they take it off). */
  sex: Sex | null;
  videoCount: number;
  followerCount: number;
  followingCount: number;
  /** Whether the viewer the account was looked up for follows it; false for a guest. */
  followedByViewer: boolean;
  /** Whether the account follows that viewer back; false for a guest. */
  followsViewer: boolean;
};

export class HandleConflictError extends Error {
  constructor() {
    super("handle already taken");
    this.name = "HandleConflictError";
  }
}

function isUniqueViolation(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    (error as { code?: string }).code === "23505"
  );
}

function generateHandle(): string {
  const token = crypto.randomUUID().replace(/-/g, "").slice(0, 12);
  return `@user_${token}`;
}

export async function upsertUserByAppleSub(
  databaseUrl: string,
  appleSub: string,
  country: string | null = null,
): Promise<string> {
  const sql = neon(databaseUrl);

  for (let attempt = 0; attempt < 5; attempt += 1) {
    try {
      const rows = (await sql`
        INSERT INTO app_users (apple_sub, country, handle)
        VALUES (${appleSub}, ${country}, ${generateHandle()})
        ON CONFLICT (apple_sub) DO UPDATE SET
          country = COALESCE(EXCLUDED.country, app_users.country)
        RETURNING id
      `) as UserRow[];

      const row = rows[0];
      if (row?.id) {
        return row.id;
      }
      throw new Error("user upsert failed");
    } catch (error) {
      // A generated handle collided with an existing one — try another.
      if (isUniqueViolation(error) && attempt < 4) {
        continue;
      }
      throw error;
    }
  }

  throw new Error("user upsert failed");
}

/**
 * Stores the user's location and answers whether they share it with mutual followers. `onlyIfSharing` is for what the
 * app sends while it is closed: the user agreed to that only while sharing, so without it the location on file stays.
 */
export async function updateUserLocation(
  databaseUrl: string,
  userId: string,
  latitude: number,
  longitude: number,
  onlyIfSharing = false,
): Promise<boolean> {
  const sql = neon(databaseUrl);
  // Every expression reads the row as it was.
  const rows = (await sql`
    UPDATE app_users
    SET latitude = CASE WHEN ${onlyIfSharing} AND NOT shares_location THEN latitude ELSE ${latitude} END,
        longitude = CASE WHEN ${onlyIfSharing} AND NOT shares_location THEN longitude ELSE ${longitude} END,
        location_updated_at = CASE WHEN ${onlyIfSharing} AND NOT shares_location THEN location_updated_at ELSE now() END
    WHERE id = ${userId}
    RETURNING id, shares_location
  `) as (UserRow & { shares_location: boolean })[];

  if (!rows[0]?.id) {
    throw new Error("user not found");
  }
  return rows[0].shares_location === true;
}

/**
 * Changes what `update` names and leaves the rest of the row as it is: a key that is not there changes nothing,
 * `readyForSex: false` turns the status off and `sex: null` takes the sex off. One statement, so a request that changes
 * more than one field changes all of them or none (a handle that is taken stops the status and the sex too). Answers the
 * three fields as they are afterwards.
 */
export async function updateUserProfile(
  databaseUrl: string,
  userId: string,
  update: ProfileUpdate,
): Promise<{ handle: string; readyForSex: boolean; sex: Sex | null }> {
  const sql = neon(databaseUrl);
  try {
    // Every expression reads the row as it was, so a column that is not named is written back with its own value.
    const rows = (await sql`
      UPDATE app_users
      SET handle = CASE WHEN ${update.handle !== undefined} THEN ${update.handle ?? null} ELSE handle END,
          ready_for_sex = CASE WHEN ${update.readyForSex !== undefined}
            THEN ${update.readyForSex ?? null} ELSE ready_for_sex END,
          sex = CASE WHEN ${update.sex !== undefined}
            THEN ${update.sex ?? null} ELSE sex END
      WHERE id = ${userId}::uuid
      RETURNING handle, ready_for_sex, sex
    `) as { handle: string; ready_for_sex: boolean; sex: Sex | null }[];

    const row = rows[0];
    if (!row?.handle) {
      throw new Error("user not found");
    }
    return { handle: row.handle, readyForSex: row.ready_for_sex === true, sex: row.sex ?? null };
  } catch (error) {
    if (isUniqueViolation(error)) {
      throw new HandleConflictError();
    }
    throw error;
  }
}

export async function getUserProfile(
  databaseUrl: string,
  userId: string,
): Promise<UserProfileJson | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    SELECT
      u.id,
      u.handle,
      u.country,
      u.avatar_url,
      u.ready_for_sex,
      u.sex,
      u.latitude,
      u.longitude,
      u.location_updated_at,
      (SELECT COUNT(*) FROM feed_videos v WHERE v.owner_user_id = u.id) AS video_count,
      (SELECT count(*) FROM user_follows f WHERE f.followed_user_id = u.id)::int AS follower_count,
      (SELECT count(*) FROM user_follows f WHERE f.follower_user_id = u.id)::int AS following_count,
      u.shares_location
    FROM app_users u
    WHERE u.id = ${userId}::uuid
  `) as UserProfileRow[];

  const row = rows[0];
  if (!row) {
    return null;
  }

  return {
    id: row.id,
    handle: row.handle,
    country: row.country,
    avatarURL: row.avatar_url,
    readyForSex: row.ready_for_sex === true,
    sex: row.sex ?? null,
    latitude: row.latitude,
    longitude: row.longitude,
    locationUpdatedAt: row.location_updated_at,
    videoCount: Number(row.video_count),
    followerCount: Number(row.follower_count ?? 0),
    followingCount: Number(row.following_count ?? 0),
    sharesLocation: row.shares_location === true,
  };
}

/**
 * `viewerID` is the signed-in viewer asking, or null for a guest. It decides `followedByViewer` and `followsViewer`
 * (the two directions of a follow between the two), and whether the account is there for the viewer at all: a block
 * between the two, in either direction, finds no row (the hidden rule of the spec's section 7 for a person, the block
 * test alone), so the caller answers `profile not found` as it does for an account that does not exist. A null viewer
 * matches no block and no follow. The counts are not filtered.
 */
export async function getPublicAccountByHandle(
  databaseUrl: string,
  handle: string,
  viewerID: string | null = null,
): Promise<PublicAccountJson | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    SELECT
      u.id,
      u.handle,
      u.country,
      u.avatar_url,
      u.ready_for_sex,
      u.sex,
      (SELECT COUNT(*) FROM feed_videos v WHERE v.owner_user_id = u.id) AS video_count,
      (SELECT count(*) FROM user_follows f WHERE f.followed_user_id = u.id)::int AS follower_count,
      (SELECT count(*) FROM user_follows f WHERE f.follower_user_id = u.id)::int AS following_count,
      EXISTS (SELECT 1 FROM user_follows f
        WHERE f.follower_user_id = ${viewerID}::uuid AND f.followed_user_id = u.id) AS followed_by_viewer,
      EXISTS (SELECT 1 FROM user_follows f
        WHERE f.follower_user_id = u.id AND f.followed_user_id = ${viewerID}::uuid) AS follows_viewer
    FROM app_users u
    WHERE u.handle = ${handle}
      AND NOT EXISTS (SELECT 1 FROM user_blocks b
        WHERE (b.blocker_user_id = ${viewerID}::uuid AND b.blocked_user_id = u.id)
          OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerID}::uuid))
  `) as {
    id: string;
    handle: string;
    country: string | null;
    avatar_url: string | null;
    ready_for_sex: boolean;
    sex: Sex | null;
    video_count: number;
    follower_count: number;
    following_count: number;
    followed_by_viewer: boolean;
    follows_viewer: boolean;
  }[];

  const row = rows[0];
  if (!row) {
    return null;
  }

  return {
    userId: row.id,
    handle: row.handle,
    country: row.country,
    avatarURL: row.avatar_url,
    readyForSex: row.ready_for_sex === true,
    sex: row.sex ?? null,
    videoCount: Number(row.video_count),
    followerCount: Number(row.follower_count ?? 0),
    followingCount: Number(row.following_count ?? 0),
    followedByViewer: row.followed_by_viewer === true,
    followsViewer: row.follows_viewer === true,
  };
}

/** Sets the avatar URL, returning the previous URL (for best-effort R2 cleanup). */
export async function setUserAvatar(
  databaseUrl: string,
  userId: string,
  avatarUrl: string,
): Promise<string | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH prev AS (
      SELECT avatar_url FROM app_users WHERE id = ${userId}::uuid
    )
    UPDATE app_users
    SET avatar_url = ${avatarUrl}
    WHERE id = ${userId}::uuid
    RETURNING (SELECT avatar_url FROM prev) AS previous_avatar_url
  `) as { previous_avatar_url: string | null }[];

  const row = rows[0];
  if (!row) {
    throw new Error("user not found");
  }
  return row.previous_avatar_url ?? null;
}

/** Clears the avatar URL, returning the previous URL (for best-effort R2 cleanup). */
export async function clearUserAvatar(
  databaseUrl: string,
  userId: string,
): Promise<string | null> {
  const sql = neon(databaseUrl);
  const rows = (await sql`
    WITH prev AS (
      SELECT avatar_url FROM app_users WHERE id = ${userId}::uuid
    )
    UPDATE app_users
    SET avatar_url = NULL
    WHERE id = ${userId}::uuid
    RETURNING (SELECT avatar_url FROM prev) AS previous_avatar_url
  `) as { previous_avatar_url: string | null }[];

  const row = rows[0];
  if (!row) {
    throw new Error("user not found");
  }
  return row.previous_avatar_url ?? null;
}
