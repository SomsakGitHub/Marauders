import { neon } from "@neondatabase/serverless";
import type { Env } from "../index";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

function logDatabaseFailure(action: string, error: unknown): void {
  const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
  console.error(`location sharing ${action} failed`, typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
}

/** A viewer with more mutual followers who share than this sees the most recently updated ones. */
export const FRIEND_LOCATION_LIMIT = 500;

export type FriendRow = {
  handle: string;
  avatar_url: string | null;
  latitude: number | string;
  longitude: number | string;
  location_updated_at: string | Date | null;
  sex: string | null;
};

/** Coordinates go out rounded to three decimals, about 100 m: the precision the app asks its iPhone for. */
function rounded(value: number | string): number {
  return Math.round(Number(value) * 1000) / 1000;
}

/** One person on the map as the app reads them, a friend's pin here and the same for the admin view: no account id. */
export function pinFromRow(row: FriendRow) {
  return {
    handle: row.handle,
    avatarURL: row.avatar_url,
    latitude: rounded(row.latitude),
    longitude: rounded(row.longitude),
    locationUpdatedAt: row.location_updated_at === null ? null : new Date(row.location_updated_at).toISOString(),
    sex: row.sex ?? null,
  };
}

/**
 * The last known locations of the accounts `viewerID` follows that follow them back and share their location. Nothing
 * comes back unless the viewer shares too and has a location of their own on file: the switch works both ways, so
 * nobody sees others while staying unseen. `located` says whether the viewer's own location is on file yet.
 *
 * Nobody who has a block with the viewer, in either direction, is a pin, whatever the follow rows say (the hidden rule of
 * the spec's section 7 for a person). A block removes the follows between the two, but a follow that was in flight can
 * survive it, and a blocked person must never receive the blocker's location: the read is the guarantee, the removal is
 * cleanup. The rule is a `NOT EXISTS` in the WHERE, before the LIMIT, so the limit counts only pins the viewer may see.
 *
 * Each pin carries the sex its account picked for its profile, a code or null until it picks one. A profile shows it to
 * every reader, so a pin may too, and the app can filter the pins it already has by it without another request.
 *
 * Every answer also says whether the viewer is an admin (`isAdmin`, never for a dev-login account) and whether they have
 * said yes to the admin view (`adminConsent`): the app shows the admin's mode by the first and asks a sharer by the
 * second.
 */
export async function handleFriendLocations(env: Env, viewerID: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const sql = neon(env.DATABASE_URL);
    const viewer = (await sql`
      SELECT shares_location, latitude IS NOT NULL AS located, is_admin AND apple_sub NOT LIKE 'dev:%' AS is_admin,
        admin_consent_at IS NOT NULL AS admin_consent
      FROM app_users WHERE id = ${viewerID}::uuid`) as
      { shares_location: boolean; located: boolean; is_admin: boolean; admin_consent: boolean }[];
    // The session token is checked without a database lookup, so it can outlive its account.
    if (!viewer.length) return json({ error: "account not found" }, 401);
    const located = viewer[0].located === true;
    const account = { isAdmin: viewer[0].is_admin === true, adminConsent: viewer[0].admin_consent === true };
    if (viewer[0].shares_location !== true || !located) {
      return json({ sharing: viewer[0].shares_location === true, located, items: [], ...account });
    }
    const rows = (await sql`
      SELECT u.handle, u.avatar_url, u.latitude, u.longitude, u.location_updated_at, u.sex
      FROM user_follows mine
      JOIN user_follows theirs
        ON theirs.follower_user_id = mine.followed_user_id AND theirs.followed_user_id = mine.follower_user_id
      JOIN app_users u ON u.id = mine.followed_user_id
      WHERE mine.follower_user_id = ${viewerID}::uuid
        AND u.shares_location AND u.latitude IS NOT NULL AND u.longitude IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerID}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${viewerID}::uuid))
      ORDER BY u.location_updated_at DESC NULLS LAST, u.handle
      LIMIT ${FRIEND_LOCATION_LIMIT}`) as FriendRow[];
    return json({
      sharing: true,
      located: true,
      items: rows.map(pinFromRow),
      ...account,
    });
  } catch (error) {
    logDatabaseFailure("read", error);
    return json({ error: "failed to load friend locations" }, 500);
  }
}

/**
 * Turns the viewer's location sharing on or off: `{ enabled: boolean, adminConsent?: boolean }` →
 * `{ sharesLocation, adminConsent }`. Turning it on forgets the location on file, which the map stored before the viewer
 * agreed to share: mutual followers see only where the viewer is from then on (the app sends a fresh one at once).
 *
 * `adminConsent` is the viewer's yes to the admin view: the app sends true when it turns sharing on after wording that
 * names the admin. Sharing on with it records when (an earlier yes keeps its time). Sharing off, or on without it (an
 * installed build, whose wording names only mutual followers), takes the yes back.
 */
export async function handleLocationSharingUpdate(request: Request, env: Env, viewerID: string): Promise<Response> {
  let body: unknown;
  try { body = await request.json(); } catch { return json({ error: "invalid json body" }, 400); }
  const { enabled, adminConsent } = (typeof body === "object" && body !== null ? body : {}) as
    { enabled?: unknown; adminConsent?: unknown };
  if (typeof enabled !== "boolean") return json({ error: "enabled must be true or false" }, 400);
  if (adminConsent !== undefined && typeof adminConsent !== "boolean") {
    return json({ error: "adminConsent must be true or false" }, 400);
  }
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const sql = neon(env.DATABASE_URL);
    const consent = enabled && adminConsent === true;
    // Every expression reads the row as it was, so `NOT shares_location` means "was off".
    const rows = (await sql`
      UPDATE app_users SET
        latitude = CASE WHEN ${enabled} AND NOT shares_location THEN NULL ELSE latitude END,
        longitude = CASE WHEN ${enabled} AND NOT shares_location THEN NULL ELSE longitude END,
        location_updated_at = CASE WHEN ${enabled} AND NOT shares_location THEN NULL ELSE location_updated_at END,
        shares_location = ${enabled},
        admin_consent_at = CASE WHEN ${consent} THEN COALESCE(admin_consent_at, now()) ELSE NULL END
      WHERE id = ${viewerID}::uuid RETURNING shares_location, admin_consent_at IS NOT NULL AS admin_consent`) as
      { shares_location: boolean; admin_consent: boolean }[];
    if (!rows.length) return json({ error: "account not found" }, 401);
    return json({ sharesLocation: rows[0].shares_location === true, adminConsent: rows[0].admin_consent === true });
  } catch (error) {
    logDatabaseFailure("update", error);
    return json({ error: "failed to save location sharing" }, 500);
  }
}
