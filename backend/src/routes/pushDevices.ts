// The two device routes of the follow push: PUT /v1/users/me/push-device registers an iPhone's APNs device token with the
// signed-in account, DELETE takes it off again. Migration 030 makes the table, and the token is its key because a token
// belongs to one account at a time. Neither route calls Apple; the push itself is sent from src/push.

import { neon } from "@neondatabase/serverless";
import type { Env } from "../index";
import type { ApnsEnvironment } from "../push/apns";
import { readBoundedText } from "../requestBody";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

/** An account keeps this many phones, the ones it registered most recently; registering one more forgets the oldest. */
export const MAX_DEVICES_PER_ACCOUNT = 10;

/** The body of either route is one token and one environment, far under this. */
const PUSH_DEVICE_REQUEST_MAX_BYTES = 4096;

/**
 * A device token as the app sends it: lowercase hex of 32 to 400 characters, since Apple does not promise a length. Without the
 * `m` flag `$` matches only at the very end of the text, so a token with a trailing newline is no token.
 */
const DEVICE_TOKEN_PATTERN = /^[0-9a-f]{32,400}$/;

/** A SQLSTATE: five digits or capital letters. Anything else a driver puts in `code` is not logged. */
const SQLSTATE_PATTERN = /^[0-9A-Z]{5}$/;

type PushDeviceBody = { token: string; environment: ApnsEnvironment };

/**
 * The token and the environment of a request body, or null when the body is no push device: not JSON, not an object, no
 * token, or a token that is not lowercase hex of 32 to 400 characters. A PUT needs an `environment` of exactly "sandbox" or
 * "production" (`needsEnvironment`). A DELETE reads only the token and never looks at `environment`, so a wrong or missing one
 * does not matter to it; the `environment` that comes back then is a placeholder ("production") that nothing may use, and the
 * DELETE statement does not bind it.
 */
function parsePushDeviceBody(text: string, needsEnvironment: boolean): PushDeviceBody | null {
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return null;
  }
  if (typeof body !== "object" || body === null || Array.isArray(body)) return null;
  const { token, environment } = body as { token?: unknown; environment?: unknown };
  if (typeof token !== "string" || !DEVICE_TOKEN_PATTERN.test(token)) return null;
  if (!needsEnvironment) return { token, environment: "production" };
  if (environment !== "sandbox" && environment !== "production") return null;
  return { token, environment };
}

/**
 * The request's push device, or null. A body that is too large, one that breaks while it is read and one that is no push
 * device are all the same 400.
 */
async function readPushDevice(request: Request, needsEnvironment: boolean): Promise<PushDeviceBody | null> {
  let text: string;
  try {
    text = await readBoundedText(request, PUSH_DEVICE_REQUEST_MAX_BYTES);
  } catch {
    // Nothing of the error is kept: neither the answer nor the log may hold a value that was sent.
    return null;
  }
  return parsePushDeviceBody(text, needsEnvironment);
}

/**
 * The session token is checked without a database lookup, so it can outlive its account: the key to `app_users` then refuses
 * a registration, and no retry changes that. Both routes map the error the same way, though only a registration can meet it.
 */
function isAccountGone(error: unknown): boolean {
  const { code } = (error ?? {}) as { code?: unknown };
  return code === "23503";
}

/**
 * A fixed line and, when the error has one, its SQLSTATE. Never the error's message, which can quote the device token or a
 * value it was bound to.
 */
function logDatabaseFailure(action: "save" | "remove", error: unknown): void {
  const { code } = (error ?? {}) as { code?: unknown };
  if (typeof code === "string" && SQLSTATE_PATTERN.test(code)) {
    console.error(`push device ${action} failed`, code);
  } else {
    console.error(`push device ${action} failed`);
  }
}

/**
 * PUT /v1/users/me/push-device `{ token, environment }` → `{ registered: true }`. The token becomes the caller's: a token
 * that another account held moves to the caller (a phone that changes hands), and a token the caller already holds gets the
 * environment and the time of this registration. Then, as a statement of its own, every phone of the caller beyond their
 * `MAX_DEVICES_PER_ACCOUNT` most recently registered is dropped. Read in this order: the database is configured, the body is
 * a push device, then the statements.
 */
export async function handlePushDeviceRegister(request: Request, env: Env, userId: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  const device = await readPushDevice(request, true);
  if (device === null) return json({ error: "invalid push device" }, 400);
  try {
    const sql = neon(env.DATABASE_URL);
    await sql`
      INSERT INTO push_devices (device_token, user_id, environment)
      VALUES (${device.token}, ${userId}::uuid, ${device.environment})
      ON CONFLICT (device_token) DO UPDATE SET
        user_id = EXCLUDED.user_id, environment = EXCLUDED.environment, updated_at = now()`;
    // Both the rows to drop and the rows to keep are the caller's own, newest first; the device token breaks a tie, so the
    // same rows go every time. The cap is a bound value.
    await sql`
      DELETE FROM push_devices
      WHERE user_id = ${userId}::uuid
        AND device_token NOT IN (
          SELECT device_token FROM push_devices
          WHERE user_id = ${userId}::uuid
          ORDER BY updated_at DESC, device_token
          LIMIT ${MAX_DEVICES_PER_ACCOUNT}::int)`;
    return json({ registered: true });
  } catch (error) {
    if (isAccountGone(error)) return json({ error: "account not found" }, 401);
    logDatabaseFailure("save", error);
    return json({ error: "failed to save push device" }, 500);
  }
}

/**
 * DELETE /v1/users/me/push-device `{ token }` → `{ registered: false }`. The row goes only when it is the caller's, so nobody
 * can take another person's phone off, and the answer is the same whether a row went or not, so nobody can learn who holds
 * a token. `environment` is not read.
 */
export async function handlePushDeviceUnregister(request: Request, env: Env, userId: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  const device = await readPushDevice(request, false);
  if (device === null) return json({ error: "invalid push device" }, 400);
  try {
    const sql = neon(env.DATABASE_URL);
    await sql`DELETE FROM push_devices WHERE device_token = ${device.token} AND user_id = ${userId}::uuid`;
    return json({ registered: false });
  } catch (error) {
    if (isAccountGone(error)) return json({ error: "account not found" }, 401);
    logDatabaseFailure("remove", error);
    return json({ error: "failed to remove push device" }, 500);
  }
}
