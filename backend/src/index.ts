import { authenticateBearerRequest } from "./auth/authenticateRequest";
import { listFeedVideos } from "./db/feed";
import { clientIp, enforceDatabaseRateLimit, isRateLimited } from "./rateLimit";
import { handleAppleAuth } from "./routes/authApple";
import { handleDevAuth } from "./routes/authDev";
import { handleRefresh, handleSignOut } from "./routes/authRefresh";
import { handleAvatarDelete, handleAvatarUpload } from "./routes/avatar";
import { handleBlockChange, handleBlockList } from "./routes/blocks";
import { handleChatInbox, handleChatMessages, handleChatRead, handleChatSend, handleChatUnread } from "./routes/chats";
import { handleChatAudio, handleChatVoiceSend } from "./routes/chatVoice";
import { handleCommentCreate, handleCommentDelete, handleCommentsList } from "./routes/comments";
import { handleAccountDelete } from "./routes/deleteAccount";
import { healthBody } from "./health";
import { handleDubbedAudio, handleDubbedAudioReport } from "./routes/dubbedAudio";
import { authorRelations, handleFollowChange } from "./routes/follows";
import { handleFollowList, type FollowListKind } from "./routes/followLists";
import { handleFriendLocations, handleLocationSharingUpdate } from "./routes/friendLocations";
import { handleAdminUserLocations } from "./routes/adminLocations";
import { handleLikeChange, likedVideoIDs } from "./routes/likes";
import { parseDubbingLanguage } from "./audio/cache";
import { handleMediaGet } from "./routes/media";
import { handlePublicProfileGet } from "./routes/publicProfile";
import { handlePushDeviceRegister, handlePushDeviceUnregister } from "./routes/pushDevices";
import { handleReportCreate } from "./routes/reports";
import { handleUserLocationUpdate } from "./routes/userLocation";
import { handleUserProfileGet, handleUserProfileUpdate } from "./routes/userProfile";
import { handleVideoDelete } from "./routes/deleteVideo";
import { handleVideoUpload } from "./routes/upload";
import {
  FeedValidationError,
  parseFeedAuthorSex,
  parseFeedCountry,
  parseFeedCursor,
  parseFeedLimit,
  parseFeedSeed,
  parseViewerPosition,
  type Sex,
  type ViewerPosition,
} from "./validation";

export interface Env {
  DATABASE_URL: string;
  VIDEOS: R2Bucket;
  JWT_SIGNING_SECRET: string;
  APPLE_CLIENT_ID: string;
  /**
   * The Sign in with Apple key that deleting an account needs to revoke the person's grant (docs/adr/011-account-deletion.md):
   * the team id, the key id and the text of the downloaded .p8 key. Secrets, never in the repo; without all three (and
   * `APPLE_CLIENT_ID`) deleting an Apple account answers 503, and a test account made by `/v1/auth/dev` is still deleted.
   */
  APPLE_TEAM_ID?: string;
  APPLE_KEY_ID?: string;
  APPLE_PRIVATE_KEY?: string;
  /**
   * The key that sends push notifications through Apple's push service (APNs): the team id, the key id and the text of the
   * downloaded .p8 key of a key with Apple Push Notifications service enabled. Secrets, never in the repo, and not the three
   * `APPLE_*` above: that key is for Sign in with Apple, and each can be changed without the other. Without all three (and
   * `APPLE_CLIENT_ID`, which is the topic) the Worker sends no push.
   */
  APNS_TEAM_ID?: string;
  APNS_KEY_ID?: string;
  APNS_PRIVATE_KEY?: string;
  /** Turns on `/v1/auth/dev` for the debug app on the Simulator; leave unset in normal operation. */
  DEV_LOGIN_SECRET?: string;
  /** General per-IP limit for reads/writes; see wrangler.toml. */
  RATE_LIMITER?: RateLimit;
  /** Stricter per-IP limit for the sign-in, refresh and sign-out endpoints. */
  AUTH_RATE_LIMITER?: RateLimit;
  /** `production` or `staging`, from the `vars` of the wrangler environment this Worker was deployed with. */
  ENVIRONMENT: string;
  /** The commit this Worker was deployed from (`scripts/deploy.mjs` passes it with `--var`); unset for `wrangler dev`. */
  GIT_SHA?: string;
}

const JSON_HEADERS: Record<string, string> = {
  "content-type": "application/json; charset=utf-8",
  "cache-control": "private, max-age=0, no-store",
  "x-content-type-options": "nosniff",
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

function errorResponse(status: number, message: string): Response {
  return jsonResponse({ error: message }, status);
}

function rateLimitedResponse(retryAfterSeconds = 60): Response {
  const response = errorResponse(429, "too many requests");
  response.headers.set("retry-after", String(retryAfterSeconds));
  return response;
}

/** Limit rules for the authoritative Neon-backed limiter. */
const AUTH_RATE_LIMIT = { scope: "auth", limit: 30, windowSeconds: 60 };

/** Sign-in, refresh and sign-out answer to POST only and share the one `auth` limit above. */
const AUTH_ROUTES = new Map<string, (request: Request, env: Env) => Promise<Response>>([
  ["/v1/auth/apple", handleAppleAuth],
  ["/v1/auth/dev", handleDevAuth],
  ["/v1/auth/refresh", handleRefresh],
  ["/v1/auth/signout", handleSignOut],
]);

const UPLOAD_RATE_LIMIT = { scope: "upload", limit: 10, windowSeconds: 60 };

/**
 * Deleting an account: a person whose code Apple refused, or whose connection dropped, tries again a few times, never dozens,
 * and every request that gets past this limit makes calls to Apple signed with the Worker's own key.
 */
const ACCOUNT_DELETE_RATE_LIMIT = { scope: "account-delete", limit: 5, windowSeconds: 3600 };

/** What a caller that passes no Cloudflare context gets (the tests do): nothing is kept running after the response. */
const NO_CONTEXT = { waitUntil() {}, passThroughOnException() {} } as unknown as ExecutionContext;

function withCors(response: Response, request: Request): Response {
  const headers = new Headers(response.headers);
  const origin = request.headers.get("Origin");
  if (origin) {
    headers.set("access-control-allow-origin", origin);
    headers.set("vary", "Origin");
  }
  headers.set("access-control-allow-methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS");
  headers.set("access-control-allow-headers", "Content-Type, Authorization, X-Source-SHA256");
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

async function handleFeed(request: Request, env: Env): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return errorResponse(503, "service configuration incomplete");
  }

  const url = new URL(request.url);
  let limit: number;
  let cursor: string | null;
  let country: string | null;
  let seed: string | null;
  let position: ViewerPosition | null;
  let sex: Sex | null;

  try {
    limit = parseFeedLimit(url.searchParams.get("limit"));
    cursor = parseFeedCursor(url.searchParams.get("cursor"));
    country = parseFeedCountry(url.searchParams.get("country"));
    // Only the feed is ranked. The map's pins stay newest first, so a seed on that path is not even read.
    seed = url.pathname === "/v1/feed" ? parseFeedSeed(url.searchParams.get("seed")) : null;
    // The same goes for where the viewer is (`X-Viewer-Position`): it only orders the ranked feed, nearest first, so the
    // map never reads it, and a bad one is a 400 on the feed whether or not the request carries a seed.
    position = url.pathname === "/v1/feed" ? parseViewerPosition(request.headers.get("X-Viewer-Position")) : null;
    // And the sex of the post's author to filter by (`X-Feed-Author-Sex`: a header and not a query parameter, so that no URL,
    // and no log of one, carries it): the map never reads it, and a bad one is a 400 before any query, with or without a seed.
    sex = url.pathname === "/v1/feed" ? parseFeedAuthorSex(request.headers.get("X-Feed-Author-Sex")) : null;
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return errorResponse(error.status, error.message);
    }
    return errorResponse(400, "invalid request");
  }

  try {
    // The feed depends on who asks only through what the viewer blocked or reported and who blocked them, but a supplied
    // session is still checked: a bad one is an error the app can report, not a feed that quietly looks like a guest's.
    const auth = request.headers.has("Authorization")
      ? await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "")
      : null;
    if (request.headers.has("Authorization") && !auth) {
      return errorResponse(401, "invalid session");
    }
    // The viewer's own clips are in the feed. What the viewer blocked or reported is not, and neither is what an
    // account that blocked the viewer posted: the query hides those for the viewer it is given, and a guest has none.
    const items = await listFeedVideos(
      env.DATABASE_URL, limit, cursor, country, auth?.userId ?? null, seed, undefined, position, undefined, sex,
    );
    // Which clips the viewer likes, and what each author is to them, are further questions, so the feed query itself
    // differs only by those hidden clips.
    if (auth) {
      const ids = items.map(item => item.id);
      const [liked, relations] = await Promise.all([
        likedVideoIDs(env.DATABASE_URL, auth.userId, ids),
        authorRelations(env.DATABASE_URL, auth.userId, ids),
      ]);
      for (const item of items) {
        item.likedByViewer = liked.has(item.id.toLowerCase());
        const relation = relations.get(item.id.toLowerCase());
        item.postedByViewer = relation?.postedByViewer ?? false;
        // Not `??`: null (an author nobody can follow) has to reach the app as null.
        item.authorFollowedByViewer = relation ? relation.authorFollowedByViewer : false;
      }
    }
    // `viewerID` stays in the answer: app builds from 8d3657d (feed without own clips) until this change refuse a
    // signed-in feed that lacks it.
    return jsonResponse({ items, viewerID: auth?.userId ?? null });
  } catch {
    return errorResponse(500, "failed to load feed");
  }
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext = NO_CONTEXT): Promise<Response> {
    if (request.method === "OPTIONS") {
      return withCors(new Response(null, { status: 204 }), request);
    }

    const url = new URL(request.url);

    if (url.pathname === "/health" && request.method === "GET") {
      return withCors(jsonResponse(healthBody(env)), request);
    }

    if (
      url.pathname.startsWith("/v1/") &&
      !url.pathname.startsWith("/v1/media/")
    ) {
      const isAuthRoute = AUTH_ROUTES.has(url.pathname);
      const limiter = isAuthRoute ? env.AUTH_RATE_LIMITER : env.RATE_LIMITER;
      const key = `${isAuthRoute ? "auth" : "api"}:${clientIp(request)}`;
      if (await isRateLimited(limiter, key)) {
        return withCors(rateLimitedResponse(), request);
      }
    }

    const authHandler = AUTH_ROUTES.get(url.pathname);
    if (authHandler && request.method === "POST") {
      const decision = await enforceDatabaseRateLimit(
        env.DATABASE_URL,
        AUTH_RATE_LIMIT,
        clientIp(request),
      );
      if (!decision.allowed) {
        return withCors(
          rateLimitedResponse(decision.retryAfterSeconds),
          request,
        );
      }
      return withCors(await authHandler(request, env), request);
    }

    // The map reads the same list as the feed; installed apps still call it by its own path.
    if ((url.pathname === "/v1/feed" || url.pathname === "/v1/map/clips") && request.method === "GET") {
      return withCors(await handleFeed(request, env), request);
    }

    if (url.pathname === "/v1/videos" && request.method === "POST") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      const decision = await enforceDatabaseRateLimit(
        env.DATABASE_URL,
        UPLOAD_RATE_LIMIT,
        auth.userId,
      );
      if (!decision.allowed) {
        return withCors(
          rateLimitedResponse(decision.retryAfterSeconds),
          request,
        );
      }
      return withCors(
        await handleVideoUpload(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me/location" && request.method === "POST") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      return withCors(
        await handleUserLocationUpdate(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me" && request.method === "GET") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      return withCors(
        await handleUserProfileGet(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me" && request.method === "PATCH") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      return withCors(
        await handleUserProfileUpdate(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me" && request.method === "DELETE") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      const decision = await enforceDatabaseRateLimit(
        env.DATABASE_URL,
        ACCOUNT_DELETE_RATE_LIMIT,
        auth.userId,
      );
      if (!decision.allowed) {
        return withCors(
          rateLimitedResponse(decision.retryAfterSeconds),
          request,
        );
      }
      return withCors(
        await handleAccountDelete(request, env, ctx, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me/avatar" && request.method === "POST") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      const decision = await enforceDatabaseRateLimit(
        env.DATABASE_URL,
        UPLOAD_RATE_LIMIT,
        auth.userId,
      );
      if (!decision.allowed) {
        return withCors(
          rateLimitedResponse(decision.retryAfterSeconds),
          request,
        );
      }
      return withCors(
        await handleAvatarUpload(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me/avatar" && request.method === "DELETE") {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      return withCors(
        await handleAvatarDelete(request, env, auth.userId),
        request,
      );
    }

    if (url.pathname === "/v1/users/me/friend-locations" && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      return withCors(await handleFriendLocations(env, auth.userId), request);
    }

    // Every consenting user's location, for an admin account: the handler checks that the caller is one.
    if (url.pathname === "/v1/admin/user-locations" && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "admin-locations", limit: 30, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleAdminUserLocations(env, auth.userId), request);
    }

    // Before the profile catch-all (every other GET under /v1/users/), which would take "me/blocks" as a handle and answer 400.
    if (url.pathname === "/v1/users/me/blocks" && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      return withCors(await handleBlockList(env, auth.userId), request);
    }

    if (url.pathname === "/v1/users/me/location-sharing" && request.method === "PUT") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "location-sharing", limit: 20, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleLocationSharingUpdate(request, env, auth.userId), request);
    }

    // The follow push's device routes: one bucket for both verbs. Any other verb is no route and falls through as before.
    if (url.pathname === "/v1/users/me/push-device" && (request.method === "PUT" || request.method === "DELETE")) {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "push-device", limit: 20, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      const handler = request.method === "PUT" ? handlePushDeviceRegister : handlePushDeviceUnregister;
      return withCors(await handler(request, env, auth.userId), request);
    }

    const followMatch = url.pathname.match(/^\/v1\/users\/([^/]+)\/follow$/);
    if (followMatch && (request.method === "PUT" || request.method === "DELETE")) {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "follow", limit: 30, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(followMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleFollowChange(env, rawHandle, auth.userId, request.method === "PUT", ctx), request);
    }

    if (url.pathname === "/v1/reports" && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "report", limit: 30, windowSeconds: 3600 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleReportCreate(request, env, auth.userId), request);
    }

    const blockMatch = url.pathname.match(/^\/v1\/users\/([^/]+)\/block$/);
    if (blockMatch && (request.method === "PUT" || request.method === "DELETE")) {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "block", limit: 30, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(blockMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleBlockChange(env, rawHandle, auth.userId, request.method === "PUT"), request);
    }

    // The two exact paths come before the handle patterns. The inbox, the unread count, a conversation's messages and the
    // read marker share one limit.
    if ((url.pathname === "/v1/chats" || url.pathname === "/v1/chats/unread") && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-read", limit: 120, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      const response = url.pathname === "/v1/chats"
        ? await handleChatInbox(env, auth.userId)
        : await handleChatUnread(env, auth.userId);
      return withCors(response, request);
    }

    const chatMessagesMatch = url.pathname.match(/^\/v1\/chats\/([^/]+)\/messages$/);
    if (chatMessagesMatch && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-read", limit: 120, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(chatMessagesMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleChatMessages(request, env, rawHandle, auth.userId), request);
    }

    const chatReadMatch = url.pathname.match(/^\/v1\/chats\/([^/]+)\/read$/);
    if (chatReadMatch && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-read", limit: 120, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(chatReadMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleChatRead(request, env, rawHandle, auth.userId), request);
    }

    if (chatMessagesMatch && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-send", limit: 30, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(chatMessagesMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleChatSend(request, env, rawHandle, auth.userId), request);
    }

    // A voice message is its own limit: each one is a file stored in R2 and a statement, and is up to 1.25 MB to read.
    const chatVoiceMatch = url.pathname.match(/^\/v1\/chats\/([^/]+)\/voice$/);
    if (chatVoiceMatch && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-voice-send", limit: 10, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(chatVoiceMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleChatVoiceSend(request, env, rawHandle, auth.userId), request);
    }

    // The audio of a voice message has its own authenticated route and is not a `/v1/media` key: the two people of the
    // conversation read it, under the chat reads' limit. Only GET is matched, so a HEAD falls through to the 405 below.
    const chatAudioMatch = url.pathname.match(/^\/v1\/chats\/([^/]+)\/messages\/([^/]+)\/audio$/);
    if (chatAudioMatch && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "chat-read", limit: 120, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(chatAudioMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleChatAudio(request, env, rawHandle, chatAudioMatch[2], auth.userId), request);
    }

    // Before the catch-all below, which would take "@bob/followers" as a handle and answer 400.
    const followListMatch = url.pathname.match(/^\/v1\/users\/([^/]+)\/(followers|following)$/);
    if (followListMatch && request.method === "GET") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "follow-list", limit: 60, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      let rawHandle: string;
      try { rawHandle = decodeURIComponent(followListMatch[1]); } catch { return withCors(errorResponse(400, "invalid handle"), request); }
      return withCors(await handleFollowList(request, env, rawHandle, followListMatch[2] as FollowListKind, auth.userId), request);
    }

    if (
      url.pathname.startsWith("/v1/users/") &&
      request.method === "GET"
    ) {
      // Like the feed's, a supplied session is checked: a bad one is an error, not a profile seen as a guest.
      const auth = request.headers.has("Authorization")
        ? await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "") : null;
      if (request.headers.has("Authorization") && !auth) {
        return withCors(errorResponse(401, "invalid session"), request);
      }
      let rawHandle: string;
      try {
        rawHandle = decodeURIComponent(url.pathname.slice("/v1/users/".length));
      } catch {
        return withCors(errorResponse(400, "invalid handle"), request);
      }
      return withCors(await handlePublicProfileGet(request, env, rawHandle, auth?.userId ?? null), request);
    }

    const commentsMatch = url.pathname.match(/^\/v1\/videos\/([^/]+)\/comments$/);
    if (commentsMatch && request.method === "GET") {
      const auth = request.headers.has("Authorization")
        ? await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "") : null;
      if (request.headers.has("Authorization") && !auth) {
        return withCors(errorResponse(401, "invalid session"), request);
      }
      return withCors(await handleCommentsList(request, env, commentsMatch[1], auth?.userId ?? null), request);
    }
    if (commentsMatch && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "comment", limit: 10, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleCommentCreate(request, env, commentsMatch[1], auth.userId), request);
    }
    const commentMatch = url.pathname.match(/^\/v1\/videos\/([^/]+)\/comments\/([^/]+)$/);
    if (commentMatch && request.method === "DELETE") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      return withCors(await handleCommentDelete(env, commentMatch[1], commentMatch[2], auth.userId), request);
    }

    const likeMatch = url.pathname.match(/^\/v1\/videos\/([^/]+)\/like$/);
    if (likeMatch && (request.method === "PUT" || request.method === "DELETE")) {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "like", limit: 60, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleLikeChange(env, likeMatch[1], auth.userId, request.method === "PUT"), request);
    }

    const dubbedReportMatch = url.pathname.match(/^\/v1\/videos\/([^/]+)\/dubbed-audio\/report$/);
    if (dubbedReportMatch && request.method === "POST") {
      const auth = await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "");
      if (!auth) return withCors(errorResponse(401, "authentication required"), request);
      const language = parseDubbingLanguage(url.searchParams.get("lang"));
      if (!language) return withCors(errorResponse(400, "unsupported language"), request);
      const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
        { scope: "dubbed-audio-report", limit: 10, windowSeconds: 60 }, auth.userId);
      if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      return withCors(await handleDubbedAudioReport(request, env, dubbedReportMatch[1], language, auth.userId), request);
    }

    // `thai-audio` is the original Thai-only path, kept for app versions that predate listening languages.
    const dubbedAudioMatch = url.pathname.match(/^\/v1\/videos\/([^/]+)\/(dubbed-audio|thai-audio)$/);
    if (dubbedAudioMatch && (request.method === "GET" || request.method === "POST")) {
      const language = dubbedAudioMatch[2] === "thai-audio" ? "th" : parseDubbingLanguage(url.searchParams.get("lang"));
      if (!language) return withCors(errorResponse(400, "unsupported language"), request);
      const auth = request.headers.has("Authorization")
        ? await authenticateBearerRequest(request, env.JWT_SIGNING_SECRET ?? "") : null;
      if ((request.headers.has("Authorization") || request.method === "POST") && !auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      if (request.method === "POST") {
        const decision = await enforceDatabaseRateLimit(env.DATABASE_URL,
          { scope: "dubbed-audio-upload", limit: 10, windowSeconds: 60 }, auth!.userId);
        if (!decision.allowed) return withCors(rateLimitedResponse(decision.retryAfterSeconds), request);
      }
      return withCors(await handleDubbedAudio(request, env, dubbedAudioMatch[1], language, auth?.userId), request);
    }

    if (
      url.pathname.startsWith("/v1/videos/") &&
      request.method === "DELETE"
    ) {
      const auth = await authenticateBearerRequest(
        request,
        env.JWT_SIGNING_SECRET ?? "",
      );
      if (!auth) {
        return withCors(errorResponse(401, "authentication required"), request);
      }
      const videoId = decodeURIComponent(url.pathname.slice("/v1/videos/".length));
      return withCors(
        await handleVideoDelete(request, env, videoId, auth.userId),
        request,
      );
    }

    if (
      url.pathname.startsWith("/v1/media/") &&
      (request.method === "GET" || request.method === "HEAD")
    ) {
      const objectKey = decodeURIComponent(url.pathname.slice("/v1/media/".length));
      if (objectKey.includes("..") || objectKey.includes("\\")) {
        return withCors(errorResponse(400, "invalid path"), request);
      }
      return withCors(await handleMediaGet(request, env, objectKey), request);
    }

    if (request.method !== "GET") {
      return withCors(errorResponse(405, "method not allowed"), request);
    }

    return withCors(errorResponse(404, "not found"), request);
  },
};
