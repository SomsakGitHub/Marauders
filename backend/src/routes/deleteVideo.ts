import { deleteDubbedAudio } from "./dubbedAudio";
import { deleteFeedVideo } from "../db/feed";
import type { Env } from "../index";
import { FeedValidationError, parseVideoId } from "../validation";

const MEDIA_PATH = "/v1/media/";

/** Extracts the R2 object key from a stored public stream URL. */
export function objectKeyFromStreamUrl(streamUrl: string): string | null {
  const index = streamUrl.indexOf(MEDIA_PATH);
  if (index < 0) {
    return null;
  }
  const key = streamUrl.slice(index + MEDIA_PATH.length);
  if (key.length === 0 || key.includes("..") || key.includes("\\")) {
    return null;
  }
  return key;
}

export async function handleVideoDelete(
  _request: Request,
  env: Env,
  videoIdRaw: string,
  ownerUserId: string,
): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return jsonError(503, "service configuration incomplete");
  }

  let videoId: string;
  try {
    videoId = parseVideoId(videoIdRaw);
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    return jsonError(400, "invalid request");
  }

  let deleted: { streamUrl: string; photoUrls: string[] } | null;
  try {
    deleted = await deleteFeedVideo(env.DATABASE_URL, videoId, ownerUserId);
  } catch {
    return jsonError(500, "failed to delete video");
  }

  if (!deleted) {
    return jsonError(404, "video not found");
  }

  // The stream URL, then every photo. A photo post's stream URL is its first photo, so the set keeps that key once.
  const keys = [
    ...new Set(
      [deleted.streamUrl, ...deleted.photoUrls]
        .map((url) => objectKeyFromStreamUrl(url))
        .filter((key): key is string => key !== null),
    ),
  ];
  if (keys.length > 0 && env.VIDEOS) {
    try {
      // One call for the whole post. A clip has one key and passes it as the string it always has.
      await env.VIDEOS.delete(keys.length === 1 ? keys[0] : keys);
    } catch (storageError) {
      console.error("r2 delete failed", storageError);
    }
  }

  if (env.VIDEOS) {
    try { await deleteDubbedAudio(env.VIDEOS, videoId); }
    catch (error) { console.error("Dubbed audio cleanup failed", error); }
  }
  return jsonOk({ deleted: true });
}

function jsonOk(body: unknown, status = 200): Response {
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
  return jsonOk({ error: message }, status);
}
