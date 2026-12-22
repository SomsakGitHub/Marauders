import { neon } from "@neondatabase/serverless";
import type { Env } from "../index";
import { pinFromRow, type FriendRow } from "./friendLocations";

/** With more people who agreed than this, the admin sees the most recently updated ones. */
export const ADMIN_LOCATION_LIMIT = 500;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

/**
 * The last known location of every user who shares their location and has said yes to the admin view, for an admin:
 * `{ items, truncated }`, each item shaped like a friend pin. An admin is an account marked `is_admin` in the database by
 * hand (no route writes it) that is not a dev-login one.
 *
 * A person is listed only with `shares_location`, `admin_consent_at` and a location on file, and without a block with the
 * admin in either direction. The admin is not in their own list. Newest report first, at most `ADMIN_LOCATION_LIMIT`;
 * `truncated` says there were more. Every list is logged in `admin_location_views` before it is sent, so when the row
 * cannot be written no list goes out.
 */
export async function handleAdminUserLocations(env: Env, adminID: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const sql = neon(env.DATABASE_URL);
    const admin = (await sql`
      SELECT is_admin AND apple_sub NOT LIKE 'dev:%' AS is_admin FROM app_users WHERE id = ${adminID}::uuid`) as
      { is_admin: boolean }[];
    // The session token is checked without a database lookup, so it can outlive its account.
    if (!admin.length) return json({ error: "account not found" }, 401);
    if (admin[0].is_admin !== true) return json({ error: "admin only" }, 403);
    // One row past the limit, to say whether anyone was left out.
    const rows = (await sql`
      SELECT u.handle, u.avatar_url, u.latitude, u.longitude, u.location_updated_at, u.sex
      FROM app_users u
      WHERE u.shares_location AND u.admin_consent_at IS NOT NULL AND u.latitude IS NOT NULL AND u.longitude IS NOT NULL
        AND u.id <> ${adminID}::uuid
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${adminID}::uuid AND b.blocked_user_id = u.id)
            OR (b.blocker_user_id = u.id AND b.blocked_user_id = ${adminID}::uuid))
      ORDER BY u.location_updated_at DESC NULLS LAST, u.handle
      LIMIT ${ADMIN_LOCATION_LIMIT + 1}`) as FriendRow[];
    const shown = rows.slice(0, ADMIN_LOCATION_LIMIT);
    await sql`INSERT INTO admin_location_views (admin_user_id, people_count) VALUES (${adminID}::uuid, ${shown.length})`;
    return json({ items: shown.map(pinFromRow), truncated: rows.length > ADMIN_LOCATION_LIMIT });
  } catch (error) {
    const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
    console.error("admin locations read failed", typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
    return json({ error: "failed to load user locations" }, 500);
  }
}
