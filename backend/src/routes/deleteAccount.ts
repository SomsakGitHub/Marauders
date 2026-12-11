import {
  AppleClientError,
  appleCredentialsFromEnv,
  exchangeAuthorizationCode,
  revokeAppleToken,
} from "../auth/appleClient";
import type { AppleCredentials } from "../auth/appleClient";
import { verifyAppleIdentityToken } from "../auth/appleIdentityToken";
import {
  deleteUserAndClips,
  getUserForDeletion,
  listClipsForDeletion,
  listVoiceKeysForDeletion,
} from "../db/accountDeletion";
import type { ClipForDeletion, UserForDeletion, VoiceKeysForDeletion } from "../db/accountDeletion";
import type { Env } from "../index";
import { withAttempts } from "../retry";
import { deleteAvatarObject, deleteClipObjects } from "../storage/clipObjects";
import { FeedValidationError, parseAccountDeletionBody } from "../validation";
import { deleteDubbedAudio } from "./dubbedAudio";

/**
 * Most clips one deletion takes. Every clip costs a few R2 calls, and all of them have to finish while the request is alive
 * (see the waitUntil note below); a person with more asks for help instead of getting a half-done deletion. Raise it only
 * with the Worker's plan limits in front of you.
 *
 * Why 17: Workers Free allows 50 subrequests per invocation (Cloudflare's limits page, read 2026-11-21). A deletion makes at
 * most 11 calls whatever the person has (the rate-limit query, the user row, the clips, the voice messages and the final
 * statement on Neon; Apple's code exchange, key set and revoke; the avatar; one delete for all plain video keys; one delete
 * for all chat audio), plus 2 per clip (the listing of its dubbed audio and the delete of what it finds) and 2 more per clip
 * converted with `npm run video:hls` (its prefix listing and delete). So 11 + 2 * clips + 2 * hlsClips must not pass 50, and
 * 17 plain clips cost 45, which leaves 5 calls for retries. A photo post costs the same as a plain clip: its photos (at most
 * ten) are exact keys that ride in that one batched delete of plain video keys, which takes up to 1,000 keys, and no photo
 * folder is ever listed. The tests "the cap on clips" in test/accountDeletion.test.ts count these calls and fail when the
 * cap, or what a deletion calls, goes past that budget. On 2026-11-21 production had no HLS clip and one person with 16
 * clips, and the app's upload writes `videos/<id>.<ext>`, so only that script makes HLS clips. Recompute when one appears or
 * the plan changes (ADR-011, "Triggers to revisit").
 */
export const MAX_CLIPS_PER_DELETION = 17;

/**
 * Most chat audio objects one deletion removes, in ONE R2 call (R2 deletes at most 1,000 keys at once). Unlike the clips this is
 * never a reason to refuse: a person with more voice messages is still deleted, the audio past the limit stays in the bucket
 * as objects that no row names any more, and how many were left is logged once for a later sweep (a script that is not part
 * of the Worker). The listing is ordered, so a deletion that is tried again names the same first keys and deletes them
 * again, which is safe; it never reaches the ones behind them.
 */
export const MAX_VOICE_OBJECTS_PER_DELETION = 1000;

/**
 * `DELETE /v1/users/me`: deletes the signed-in person's account for good. The router has already checked the Bearer token
 * and the rate limit; the steps here run in this order, and the person's row goes last, so a row that is gone always means
 * Apple was told:
 *
 *   body (400) -> the row (none: 204, and a code that came with the request is revoked, best effort, after the answer) ->
 *   clips, at most the cap (409) -> the audio of the chat's voice messages, listed and never a reason to refuse (500 when
 *   the listing fails, before anything outside is touched) -> Apple: exchange the code, check it is this person's Apple
 *   account (403), revoke the grant (skipped for a `dev:` test account) -> R2 files (the avatar, the dubbed audio and files
 *   of the clips, the chat audio) -> one SQL statement that deletes the clips and the person -> 204
 *
 * A failure after Apple was told leaves the row in place on purpose: the person tries again with a fresh code (Apple's codes
 * are single-use) and every step is safe to repeat. Nothing in this file logs more than a step name, or the one count of chat
 * audio left in the bucket: a code, a token, a key and a driver error that may echo them must not reach a log line, and no
 * answer carries upstream text.
 */
export async function handleAccountDelete(
  request: Request,
  env: Env,
  ctx: ExecutionContext,
  userId: string,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return jsonError(503, "service configuration incomplete");
  }

  // Nothing outside the Worker is touched for a request that is not well formed.
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonError(400, "invalid json body");
  }
  let authorizationCode: string | null;
  try {
    authorizationCode = parseAccountDeletionBody(body).authorizationCode;
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    return jsonError(400, "invalid request");
  }

  let user: UserForDeletion | null;
  try {
    user = await getUserForDeletion(env.DATABASE_URL, userId);
  } catch {
    return failed("read the account", 500, "failed to delete account");
  }
  if (!user) {
    return settleAlreadyDeleted(env, ctx, authorizationCode, fetchImpl);
  }

  if (!env.VIDEOS) {
    return jsonError(503, "video storage is not configured");
  }
  // A test account made by the debug sign-in has no Apple grant; every other account must confirm with Apple.
  let credentials: AppleCredentials | null = null;
  if (!user.appleSub.startsWith("dev:")) {
    if (authorizationCode === null) {
      return jsonError(400, "authorizationCode is required");
    }
    credentials = appleCredentialsFromEnv(env);
    if (!credentials) {
      return jsonError(503, "service configuration incomplete");
    }
  }

  let clips: ClipForDeletion[];
  try {
    // One more than the cap, to learn that the cap was passed without reading every clip.
    clips = await listClipsForDeletion(env.DATABASE_URL, userId, MAX_CLIPS_PER_DELETION + 1);
  } catch {
    return failed("read the clips", 500, "failed to delete account");
  }
  if (clips.length > MAX_CLIPS_PER_DELETION) {
    return jsonResponse({ error: "too many clips to delete at once", limit: MAX_CLIPS_PER_DELETION }, 409);
  }

  // Chat audio never blocks a deletion: the listing is cut at what one delete takes, and the rest is only counted (see
  // runDeletion). It is read here, like the clips, so a failure answers before Apple is told anything.
  let voice: VoiceKeysForDeletion;
  try {
    voice = await listVoiceKeysForDeletion(env.DATABASE_URL, userId, MAX_VOICE_OBJECTS_PER_DELETION);
  } catch {
    return failed("read the voice messages", 500, "failed to delete account");
  }

  // From here on the person may close the app. Cloudflare keeps work given to waitUntil running for up to 30 seconds after the
  // client disconnects (https://developers.cloudflare.com/workers/runtime-apis/context/, read 2026-11-20), far more than this
  // takes, so the deletion finishes even then. The response still awaits the same promise, which never rejects.
  const work = runDeletion(env, userId, user, clips, voice, credentials, authorizationCode, fetchImpl).catch(() =>
    failed("delete the account", 500, "failed to delete account"),
  );
  ctx.waitUntil(work);
  return await work;
}

/**
 * The account is already gone (a retry after a lost answer, or a device that was still signed in): there is nothing left to
 * delete, and the answer is 204. A code that comes with the request is another Apple confirmation, though, and the first run
 * revoked the earlier grant, so that confirmation made a new one that nothing else would ever revoke: it would stay listed
 * under Sign in with Apple with no account behind it. Asking Apple to revoke it is best effort and happens after the answer,
 * so the person has their 204 at once and a slow or failing Apple costs them nothing. No `sub` is compared: the grant belongs
 * to whoever confirmed on the sheet, and revoking it touches no one else's account. A test account (the debug sign-in) sends
 * no code, and a Worker without the Apple secrets could not do it anyway.
 */
function settleAlreadyDeleted(
  env: Env,
  ctx: ExecutionContext,
  authorizationCode: string | null,
  fetchImpl: typeof fetch,
): Response {
  const credentials = authorizationCode === null ? null : appleCredentialsFromEnv(env);
  if (credentials && authorizationCode !== null) {
    ctx.waitUntil(revokeLateGrant(credentials, authorizationCode, fetchImpl));
  }
  return noContent();
}

/** Exchanges the code and revokes what it gave. Never rejects: the only trace of a failure is the name of the step. */
async function revokeLateGrant(
  credentials: AppleCredentials,
  authorizationCode: string,
  fetchImpl: typeof fetch,
): Promise<void> {
  try {
    const tokens = await exchangeAuthorizationCode(credentials, authorizationCode, fetchImpl);
    await revokeAppleToken(credentials, tokens.refreshToken, fetchImpl);
  } catch (error) {
    const kind = error instanceof AppleClientError ? error.kind : "unavailable";
    logFailure(`revoke the grant of an account that was already deleted (${kind})`);
  }
}

async function runDeletion(
  env: Env,
  userId: string,
  user: UserForDeletion,
  clips: ClipForDeletion[],
  voice: VoiceKeysForDeletion,
  credentials: AppleCredentials | null,
  authorizationCode: string | null,
  fetchImpl: typeof fetch,
): Promise<Response> {
  if (credentials && authorizationCode !== null) {
    const refused = await confirmWithApple(credentials, authorizationCode, user.appleSub, fetchImpl);
    if (refused) {
      return refused;
    }
  }

  try {
    await deleteAvatarObject(env.VIDEOS, user.avatarUrl);
    for (const clip of clips) {
      await withAttempts(() => deleteDubbedAudio(env.VIDEOS, clip.id));
    }
    // Each post's stream URL, then its photos. A photo post's stream URL is its first photo, so the set keeps that one once.
    const urls = [...new Set(clips.flatMap((clip) => [clip.streamUrl, ...clip.photoUrls]))];
    await deleteClipObjects(env.VIDEOS, urls);
    if (voice.keys.length > 0) {
      // One call for every key listed. A key that is already gone is not an error, so a deletion tried again repeats this safely.
      await withAttempts(() => env.VIDEOS.delete(voice.keys));
    }
  } catch {
    return failed("remove the files", 502, "failed to remove files");
  }
  if (voice.total > voice.keys.length) {
    logVoiceLeftover(voice.total - voice.keys.length);
  }

  try {
    await withAttempts(() => deleteUserAndClips(env.DATABASE_URL, userId));
  } catch {
    return failed("delete the rows", 500, "failed to delete account");
  }
  return noContent();
}

/** Null when Apple confirmed this person and the grant is revoked, or the response that says why not. */
async function confirmWithApple(
  credentials: AppleCredentials,
  authorizationCode: string,
  expectedSubject: string,
  fetchImpl: typeof fetch,
): Promise<Response | null> {
  let tokens: { idToken: string; refreshToken: string };
  try {
    tokens = await exchangeAuthorizationCode(credentials, authorizationCode, fetchImpl);
  } catch (error) {
    return appleFailure("exchange the code", error, true);
  }

  let subject: string;
  try {
    subject = await verifyAppleIdentityToken(tokens.idToken, credentials.clientId);
  } catch {
    return failed("check the identity token", 502, "apple could not confirm the account");
  }
  if (subject !== expectedSubject) {
    // A different Apple account signed in on the sheet. Its grant is not ours to revoke.
    return failed("compare the apple account", 403, "apple account does not match");
  }

  try {
    await revokeAppleToken(credentials, tokens.refreshToken, fetchImpl);
  } catch (error) {
    return appleFailure("revoke the grant", error, false);
  }
  return null;
}

/**
 * What a refusal from Apple means for the person. `aboutTheCode` is true only for the exchange: there invalid_grant says the
 * code they just authorised is no good (400, they confirm again). The code was accepted a moment before the revoke, so a
 * revoke that Apple refuses is Apple's trouble (502), never the person's.
 */
function appleFailure(step: string, error: unknown, aboutTheCode: boolean): Response {
  const kind = error instanceof AppleClientError ? error.kind : "unavailable";
  if (kind === "invalid_grant" && aboutTheCode) {
    return failed(`${step} (invalid_grant)`, 400, "authorization code was not accepted");
  }
  if (kind === "invalid_client") {
    return failed(`${step} (invalid_client)`, 503, "service configuration incomplete");
  }
  return failed(`${step} (${kind})`, 502, "apple could not confirm the account");
}

/** Logs the step that failed (a fixed phrase, never a value) and builds the answer. */
function failed(step: string, status: number, message: string): Response {
  logFailure(step);
  return jsonError(status, message);
}

function logFailure(step: string): void {
  console.error(`account deletion: could not ${step}`);
}

/** The chat audio that stays in the bucket for a later sweep. Only the count is logged: no key, no person. */
function logVoiceLeftover(count: number): void {
  console.warn(`account deletion: ${count} voice messages are left in storage for a later sweep`);
}

const HEADERS = {
  "cache-control": "private, max-age=0, no-store",
  "x-content-type-options": "nosniff",
};

function noContent(): Response {
  return new Response(null, { status: 204, headers: HEADERS });
}

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", ...HEADERS },
  });
}

function jsonError(status: number, message: string): Response {
  return jsonResponse({ error: message }, status);
}
