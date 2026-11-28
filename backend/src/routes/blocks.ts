import { clearBlock, listBlockedAccounts, setBlock } from "../db/blocks";
import type { Env } from "../index";
import { parseHandle } from "../validation";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

function logDatabaseFailure(action: string, error: unknown): void {
  const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
  console.error(`blocks ${action} failed`, typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
}

/**
 * PUT blocks the account with `rawHandle` as `viewerId` and ends the follows between the two, DELETE takes the block
 * back. Both are idempotent. Nothing in an answer says anything about the other person beyond whether the handle is an
 * account, and nothing is sent to them.
 */
export async function handleBlockChange(env: Env, rawHandle: string, viewerId: string, blocked: boolean): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const outcome = blocked
      ? await setBlock(env.DATABASE_URL, viewerId, handle)
      : await clearBlock(env.DATABASE_URL, viewerId, handle);
    if (outcome === "not_found") return json({ error: "profile not found" }, 404);
    if (outcome === "self") return json({ error: "cannot block yourself" }, 422);
    return json({ blocked });
  } catch (error) {
    const { code, constraint } = (error ?? {}) as { code?: unknown; constraint?: unknown };
    // The session token is checked without a database lookup, so it can outlive its account; the other account can
    // also be removed between the lookup and the insert. Neither succeeds on a retry.
    if (code === "23503" && constraint === "user_blocks_blocker_user_id_fkey") return json({ error: "account not found" }, 401);
    if (code === "23503" && constraint === "user_blocks_blocked_user_id_fkey") return json({ error: "profile not found" }, 404);
    logDatabaseFailure(blocked ? "block" : "unblock", error);
    return json({ error: "failed to save block" }, 500);
  }
}

/** GET /v1/users/me/blocks: the accounts `viewerId` blocked, newest block first (the Settings screen that unblocks them). */
export async function handleBlockList(env: Env, viewerId: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    return json({ items: await listBlockedAccounts(env.DATABASE_URL, viewerId) });
  } catch (error) {
    logDatabaseFailure("list", error);
    return json({ error: "failed to load blocked accounts" }, 500);
  }
}
