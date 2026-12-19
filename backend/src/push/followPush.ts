// The follow push: when someone follows an account for the first time, the phones of the followed person are told who. The follow
// route hands this to `ctx.waitUntil` once its answer is built, so nothing here can change that answer, and nothing here ever
// throws: a failure is one log line that holds no token, no key, no handle and no message.
//
// What it does, in this order: no APNs credentials, nothing at all (not even a statement, so a Worker without the key does not use
// up a pair's 24 hours for a push it cannot send); one statement that claims the pair's 24 hours and reads the phones; one send
// per phone, in turn; one DELETE of the tokens Apple said are dead. Migration 030 makes the two tables it uses.

import { neon } from "@neondatabase/serverless";
import type { Env } from "../index";
import { apnsCredentialsFromEnv, sendApnsAlert } from "./apns";
import type { ApnsEnvironment } from "./apns";

/** What `notifyNewFollower` reads from the Worker's environment: the database, the three APNs secrets and the app's bundle id. */
export type FollowPushEnv = Pick<
  Env,
  "DATABASE_URL" | "APNS_TEAM_ID" | "APNS_KEY_ID" | "APNS_PRIVATE_KEY" | "APPLE_CLIENT_ID"
>;

/** A SQLSTATE: five digits or capital letters. Anything else a driver puts in `code` is not logged. */
const SQLSTATE_PATTERN = /^[0-9A-Z]{5}$/;

/**
 * The alert of a new follower. The text is the app's own (the catalog key `push.follow.body`, with the handle as its argument), so
 * the same bytes go to everyone and the iPhone writes the sentence in the language it shows the app in; the custom `handle` is
 * what a tap opens. The handle goes in exactly as it was given (the stored form: `@`, then lowercase), and nothing else about the
 * follower is sent.
 */
export function followAlertPayload(handle: string): object {
  return {
    aps: { alert: { "loc-key": "push.follow.body", "loc-args": [handle] }, sound: "default", "thread-id": "follows" },
    handle,
  };
}

/** One row of the claim statement's answer: a phone of the followed account, and the handle of the follower it is told about. */
type ClaimedPhone = { device_token: string; environment: ApnsEnvironment; follower_handle: string };

/**
 * Tells the phones of `followedId` that `followerId` followed them, at most once per pair in 24 hours, and takes off the phones
 * Apple says are gone. It resolves to nothing and never rejects: the one `try` holds all of it, from reading the credentials to
 * the last statement, and a throw is one log line, `follow push failed` and the error's SQLSTATE when it has one.
 *
 * The first statement does the whole deciding, so that two requests racing for one pair cannot both pass:
 * - the pair is written into `follow_push_log` only when the followed account has a phone, so an account with no phone does not
 *   use up the pair's 24 hours;
 * - when the pair is there already, it is updated only when its last push is over 24 hours old, and otherwise nothing is written
 *   and nothing is returned;
 * - only when it wrote does the same statement return anything, and then the followed account's phones, newest first, with the
 *   follower's handle. The log row is written when the Worker decides to send, not when Apple answers.
 *
 * `fetchImpl` is a parameter whose default is looked up on each call, never captured when the module loads, so a test that
 * replaces the global fetch after the Worker was built is heard.
 */
export async function notifyNewFollower(
  env: FollowPushEnv,
  followerId: string,
  followedId: string,
  fetchImpl: typeof fetch = fetch,
): Promise<void> {
  try {
    const credentials = apnsCredentialsFromEnv(env);
    if (credentials === null) return;

    const sql = neon(env.DATABASE_URL);
    const phones = (await sql`
      WITH claim AS (
        INSERT INTO follow_push_log (follower_user_id, followed_user_id)
        SELECT ${followerId}::uuid, ${followedId}::uuid
        WHERE EXISTS (SELECT 1 FROM push_devices WHERE user_id = ${followedId}::uuid)
        ON CONFLICT (follower_user_id, followed_user_id) DO UPDATE SET last_sent_at = now()
          WHERE follow_push_log.last_sent_at < now() - interval '24 hours'
        RETURNING follower_user_id, followed_user_id)
      SELECT d.device_token, d.environment, u.handle AS follower_handle
      FROM claim c
      JOIN push_devices d ON d.user_id = c.followed_user_id
      JOIN app_users u ON u.id = c.follower_user_id
      ORDER BY d.updated_at DESC, d.device_token`) as ClaimedPhone[];
    if (phones.length === 0) return;

    // Every row carries the same handle, the follower's, so the alert is built once.
    const alert = followAlertPayload(phones[0].follower_handle);
    const gone: string[] = [];
    // One phone at a time, so that a slow Apple is not asked for ten things at once. A refusal of our key stops the loop: the next
    // phone would get the same answer, and the sender has logged it once already.
    for (const phone of phones) {
      const result = await sendApnsAlert(
        credentials,
        { token: phone.device_token, environment: phone.environment },
        alert,
        fetchImpl,
      );
      if (result === "gone") gone.push(phone.device_token);
      if (result === "badCredentials") break;
    }
    // Only a token Apple called dead is ever removed, whatever stopped the loop, and with no such token there is no statement.
    if (gone.length > 0) await sql`DELETE FROM push_devices WHERE device_token = ANY(${gone}::text[])`;
  } catch (error) {
    logFailure(error);
  }
}

/**
 * A fixed line and, when the error has one, its SQLSTATE. Never the error's message, which can quote a device token, the key or a
 * value the statement was bound to.
 */
function logFailure(error: unknown): void {
  const { code } = (error ?? {}) as { code?: unknown };
  if (typeof code === "string" && SQLSTATE_PATTERN.test(code)) {
    console.error("follow push failed", code);
  } else {
    console.error("follow push failed");
  }
}
