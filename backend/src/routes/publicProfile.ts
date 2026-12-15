import { listUserFeedVideos } from "../db/feed";
import { getPublicAccountByHandle } from "../db/users";
import type { Env } from "../index";
import { FeedValidationError, parseHandle } from "../validation";

const PROFILE_VIDEO_LIMIT = 50;

/**
 * Public profile by handle — viewable without authentication (TikTok-style). `viewerID` is the signed-in viewer asking,
 * or null for a guest: it decides `followedByViewer`, `followsViewer` (the account follows the viewer back, so the app
 * may offer Message) and `isViewer`, and what the viewer cannot see. An account that has a block with the viewer, in
 * either direction, is `profile not found` (the same answer as for an account that does not exist, with no clips asked
 * for), and a clip the viewer reported is left out of the clips. Otherwise everyone sees the same profile.
 */
export async function handlePublicProfileGet(
  _request: Request,
  env: Env,
  rawHandle: string,
  viewerID: string | null = null,
): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return jsonError(503, "service configuration incomplete");
  }

  let handle: string;
  try {
    handle = parseHandle(rawHandle);
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    return jsonError(400, "invalid handle");
  }

  try {
    const account = await getPublicAccountByHandle(env.DATABASE_URL, handle, viewerID);
    if (!account) {
      return jsonError(404, "profile not found");
    }

    const videos = await listUserFeedVideos(
      env.DATABASE_URL,
      account.userId,
      PROFILE_VIDEO_LIMIT,
      viewerID,
    );
    const isViewer = viewerID !== null && account.userId.toLowerCase() === viewerID.toLowerCase();
    // Every clip here is the account's, so what the account is to the viewer holds for each of them.
    for (const video of videos) {
      video.postedByViewer = isViewer;
      video.authorFollowedByViewer = account.followedByViewer;
    }

    return jsonResponse({
      handle: account.handle,
      country: account.country,
      avatarURL: account.avatarURL,
      readyForSex: account.readyForSex,
      sex: account.sex,
      videoCount: account.videoCount,
      followerCount: account.followerCount,
      followingCount: account.followingCount,
      followedByViewer: account.followedByViewer,
      followsViewer: account.followsViewer,
      isViewer,
      videos,
    });
  } catch {
    return jsonError(500, "failed to load profile");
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
