import { parseAudioAssessment } from "../audio/assessment";
import {
  findFeedVideoByUploadKey,
  insertFeedVideo,
  UploadKeyConflictError,
  type FeedItemJson,
} from "../db/feed";
import {
  MP4_FASTSTART_MAX_BYTES,
  mp4ApplyFastStart,
} from "../media/mp4FastStart";
import type { Env } from "../index";
import {
  extensionForVideoMime,
  FeedValidationError,
  parsePhotoFiles,
  parseUploadCaption,
  parseUploadCoordinates,
  parseUploadFile,
  parseUploadIdempotencyKey,
  resolveVideoMime,
} from "../validation";

function publicStreamUrl(request: Request, objectKey: string): string {
  const origin = new URL(request.url).origin;
  return `${origin}/v1/media/${objectKey}`;
}

export async function handleVideoUpload(
  request: Request,
  env: Env,
  ownerUserId: string,
): Promise<Response> {
  if (!env.DATABASE_URL || env.DATABASE_URL.length > 2048) {
    return jsonError(503, "service configuration incomplete");
  }
  if (!env.VIDEOS) {
    return jsonError(503, "video storage is not configured");
  }

  // The key is read before the body: a replay carries none, and a key that is already stored answers without one.
  let uploadKey: string | null;
  try {
    uploadKey = parseUploadIdempotencyKey(request.headers.get("Idempotency-Key"));
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    throw error;
  }
  if (uploadKey !== null) {
    try {
      const stored = await findFeedVideoByUploadKey(env.DATABASE_URL, ownerUserId, uploadKey);
      if (stored) {
        return jsonOk({ item: stored }, 200);
      }
    } catch (lookupError) {
      // Falling through to a new upload could make the duplicate the key exists to prevent.
      console.error("upload key lookup failed", lookupError);
      return jsonError(500, "upload lookup failed");
    }
  }

  const contentType = request.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().startsWith("multipart/form-data")) {
    return jsonError(400, "expected multipart form data");
  }

  let formData: FormData;
  try {
    formData = await request.formData();
  } catch {
    return jsonError(400, "invalid multipart body");
  }

  try {
    // A form with `photo` parts is a post of photos and takes its own path; a form without any is a clip, as it always was.
    if (formData.getAll("photo").length > 0) {
      return await storePhotoPost({
        request,
        env,
        databaseUrl: env.DATABASE_URL,
        ownerUserId,
        uploadKey,
        formData,
      });
    }

    const file = parseUploadFile(formData.get("file"));
    const coordinates = parseUploadCoordinates(
      formData.get("latitude"),
      formData.get("longitude"),
    );
    const caption = parseUploadCaption(formData.get("caption"));

    const videoId = crypto.randomUUID();
    const mime = resolveVideoMime(file);
    const extension = extensionForVideoMime(mime);
    const objectKey = `videos/${videoId}.${extension}`;

    let body = new Uint8Array(await file.arrayBuffer());
    if (
      mime === "video/mp4" &&
      body.byteLength > 0 &&
      body.byteLength <= MP4_FASTSTART_MAX_BYTES
    ) {
      body = new Uint8Array(mp4ApplyFastStart(body));
    }

    try {
      await env.VIDEOS.put(objectKey, body, {
        httpMetadata: {
          contentType: mime,
          cacheControl: "public, max-age=31536000, immutable",
        },
      });
    } catch (storageError) {
      console.error("r2 put failed", storageError);
      return jsonError(500, "storage write failed");
    }

    const streamUrl = publicStreamUrl(request, objectKey);
    let item;
    try {
      item = await insertFeedVideo(
        env.DATABASE_URL,
        streamUrl,
        coordinates.latitude,
        coordinates.longitude,
        ownerUserId,
        caption,
        parseAudioAssessment(formData.get("audioAssessment")),
        uploadKey,
      );
    } catch (databaseError) {
      console.error("database insert failed", databaseError);
      const detail =
        databaseError instanceof Error ? databaseError.message : "unknown";

      // What does the database hold under this key now? After a conflict, another request's clip. After any other failure it
      // may be this request's own clip: an insert can commit and only its answer be lost, and then the file must stay.
      let stored: FeedItemJson | null = null;
      let lookupFailed = false;
      if (uploadKey !== null) {
        try {
          stored = await findFeedVideoByUploadKey(env.DATABASE_URL, ownerUserId, uploadKey);
        } catch (lookupError) {
          console.error("upload key lookup failed", lookupError);
          lookupFailed = true;
        }
      }

      if (stored !== null && stored.streamURL === streamUrl) {
        // The insert committed. Keep its file and answer as the insert would have.
        return jsonOk({ item: stored }, 201);
      }
      if (lookupFailed && !(databaseError instanceof UploadKeyConflictError)) {
        // Nobody knows whether the row committed. A file no row points to is invisible; a row whose file is gone is a broken
        // clip in everyone's feed. So the file stays. (After a conflict the insert is known to have stored nothing.)
        return jsonError(500, `database write failed: ${detail.slice(0, 160)}`);
      }

      try {
        await env.VIDEOS.delete(objectKey);
      } catch {
        // best-effort rollback
      }
      if (stored !== null) {
        // A request with the same key stored its clip first: answer with that clip.
        return jsonOk({ item: stored }, 200);
      }
      return jsonError(500, `database write failed: ${detail.slice(0, 160)}`);
    }

    return jsonOk({ item }, 201);
  } catch (error) {
    if (error instanceof FeedValidationError) {
      return jsonError(error.status, error.message);
    }
    console.error("upload failed", error);
    const detail = error instanceof Error ? error.message : "unknown";
    return jsonError(500, `upload failed: ${detail.slice(0, 160)}`);
  }
}

/**
 * A post of photos: the `photo` parts of the form, one to ten JPEGs in display order, stored under one fresh folder as
 * `photos/<folder>/01.jpg`, `02.jpg` and so on, and one row whose `stream_url` is the first photo and whose `photo_urls`
 * lists them all. A bad photo, a missing coordinate or a file sent along with the photos throws a FeedValidationError, which
 * handleVideoUpload answers 400, before anything is stored. The photos are read and put one at a time, so one photo's bytes
 * are held on top of the body the form already holds.
 */
async function storePhotoPost(input: {
  request: Request;
  env: Env;
  databaseUrl: string;
  ownerUserId: string;
  uploadKey: string | null;
  formData: FormData;
}): Promise<Response> {
  const { request, env, databaseUrl, ownerUserId, uploadKey, formData } = input;

  if (formData.get("file") !== null) {
    throw new FeedValidationError("send a file or photos, not both");
  }
  const photos = await parsePhotoFiles(formData.getAll("photo"));
  const coordinates = parseUploadCoordinates(formData.get("latitude"), formData.get("longitude"));
  const caption = parseUploadCaption(formData.get("caption"));

  const folder = crypto.randomUUID();
  const keys = photos.map((_, index) => `photos/${folder}/${String(index + 1).padStart(2, "0")}.jpg`);

  const written: string[] = [];
  try {
    for (const [index, photo] of photos.entries()) {
      const body = new Uint8Array(await photo.arrayBuffer());
      await env.VIDEOS.put(keys[index], body, {
        httpMetadata: {
          contentType: "image/jpeg",
          cacheControl: "public, max-age=31536000, immutable",
        },
      });
      written.push(keys[index]);
    }
  } catch (storageError) {
    console.error("r2 put failed", storageError);
    await deletePhotos(env, written);
    return jsonError(500, "storage write failed");
  }

  const urls = keys.map((key) => publicStreamUrl(request, key));
  let item: FeedItemJson;
  try {
    item = await insertFeedVideo(
      databaseUrl,
      urls[0],
      coordinates.latitude,
      coordinates.longitude,
      ownerUserId,
      caption,
      null,
      uploadKey,
      urls,
    );
  } catch (databaseError) {
    console.error("database insert failed", databaseError);
    const detail = databaseError instanceof Error ? databaseError.message : "unknown";

    // This mirrors the decision tree of the video branch in handleVideoUpload, and the two stay in step: a change to one is
    // made to the other. The one difference is the cleanup: where the video branch deletes its file, this deletes every
    // photo, in one call. What does the database hold under this key now? After a conflict, another request's post. After
    // any other failure it may be this request's own post: an insert can commit and only its answer be lost, and then the
    // photos must stay. Its own post is told apart by its first URL, because the folder is this request's alone.
    let stored: FeedItemJson | null = null;
    let lookupFailed = false;
    if (uploadKey !== null) {
      try {
        stored = await findFeedVideoByUploadKey(databaseUrl, ownerUserId, uploadKey);
      } catch (lookupError) {
        console.error("upload key lookup failed", lookupError);
        lookupFailed = true;
      }
    }

    if (stored !== null && stored.streamURL === urls[0]) {
      // The insert committed. Keep its photos and answer as the insert would have.
      return jsonOk({ item: stored }, 201);
    }
    if (lookupFailed && !(databaseError instanceof UploadKeyConflictError)) {
      // Nobody knows whether the row committed. Photos no row points to are invisible; a row whose photos are gone is a
      // broken post in everyone's feed. So the photos stay. (After a conflict the insert is known to have stored nothing.)
      return jsonError(500, `database write failed: ${detail.slice(0, 160)}`);
    }

    await deletePhotos(env, keys);
    if (stored !== null) {
      // A request with the same key stored its post first: answer with that post.
      return jsonOk({ item: stored }, 200);
    }
    return jsonError(500, `database write failed: ${detail.slice(0, 160)}`);
  }

  return jsonOk({ item }, 201);
}

/**
 * Deletes the given photos in one best-effort call, and does nothing when there are none. A photo left behind is a file
 * no row points to, which nobody sees.
 */
async function deletePhotos(env: Env, keys: string[]): Promise<void> {
  if (keys.length === 0) {
    return;
  }
  try {
    await env.VIDEOS.delete(keys);
  } catch {
    // best-effort rollback
  }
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
