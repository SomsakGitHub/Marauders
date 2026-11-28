import { verifyAppleIdentityToken } from "../auth/appleIdentityToken";
import { issueSession } from "../auth/session";
import { isAppleSubBanned } from "../db/bannedAppleSubs";
import { upsertUserByAppleSub } from "../db/users";
import type { Env } from "../index";
import { FeedValidationError, parseAppleAuthBody } from "../validation";

export async function handleAppleAuth(
  request: Request,
  env: Env,
): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return jsonError(503, "service configuration incomplete");
  }
  if (!env.JWT_SIGNING_SECRET || env.JWT_SIGNING_SECRET.length < 32) {
    return jsonError(503, "service configuration incomplete");
  }
  if (!env.APPLE_CLIENT_ID || env.APPLE_CLIENT_ID.length > 256) {
    return jsonError(503, "service configuration incomplete");
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonError(400, "invalid json body");
  }

  let identityToken: string;
  let country: string | null;
  let supportsRefreshTokens: boolean;
  try {
    ({ identityToken, country, supportsRefreshTokens } = parseAppleAuthBody(body));
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    return jsonError(400, "invalid request");
  }

  let appleSub: string;
  try {
    appleSub = await verifyAppleIdentityToken(
      identityToken,
      env.APPLE_CLIENT_ID,
    );
  } catch {
    return jsonError(401, "invalid apple identity token");
  }

  // The deny list: asked once the token is known to be Apple's, and before an account is made or found for the id. It has
  // its own try, so a database failure is our 500 and never the 401 above, which would tell a good token it was bad; and it
  // fails closed, so a check that could not be made signs nobody in. Nothing here logs: the driver's error may echo the id.
  let denied: boolean;
  try {
    denied = await isAppleSubBanned(env.DATABASE_URL, appleSub);
  } catch {
    return jsonError(500, "sign in failed");
  }
  if (denied) {
    return jsonError(403, "account not allowed");
  }

  let userId: string;
  try {
    userId = await upsertUserByAppleSub(env.DATABASE_URL, appleSub, country);
  } catch {
    return jsonError(401, "invalid apple identity token");
  }

  // Outside the try above: a refresh token that cannot be stored is our failure, not a bad identity token.
  try {
    return jsonResponse(await issueSession(env, userId, supportsRefreshTokens));
  } catch {
    return jsonError(500, "sign in failed");
  }
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "private, max-age=0, no-store",
      "x-content-type-options": "nosniff",
    },
  });
}

function jsonError(status: number, message: string): Response {
  return jsonResponse({ error: message }, status);
}
