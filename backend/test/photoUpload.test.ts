import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { SignJWT } from "jose";

import { findFeedVideoByUploadKey, insertFeedVideo, listFeedVideos, listUserFeedVideos } from "../src/db/feed";
import worker from "../src/index";
import { handleMediaGet } from "../src/routes/media";
import {
  FeedValidationError,
  PHOTO_MAX_BYTES,
  PHOTO_MAX_COUNT,
  assertMediaObjectKey,
  contentTypeForMediaKey,
  parsePhotoFiles,
} from "../src/validation";
import { FakeBucket, type FakePutOptions } from "./fakes/bucket";
import { queries, resetFakeNeon, respondWith, type Query } from "./fakes/neon";

// Throwaway values made up for the tests; none of them is real.
const DB = "postgres://fake.invalid/test";
const JWT_SECRET = "photo-upload-test-signing-secret-0123456789abcdef";
const OWNER = "11111111-1111-4111-8111-111111111111";
const KEY = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const POST_ID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const WINNER_ID = "99999999-9999-4999-8999-999999999999";
const CURSOR = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
const FOLDER = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const OTHER_FOLDER = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const media = (key: string) => `https://api.test/v1/media/${key}`;
const photoKeys = (folder: string, count: number) =>
  Array.from({ length: count }, (_, index) => `photos/${folder}/${String(index + 1).padStart(2, "0")}.jpg`);
const U1 = media(`photos/${FOLDER}/01.jpg`);
const U2 = media(`photos/${FOLDER}/02.jpg`);
const CLIP_URL = media("videos/x.mov");

/** The bytes of a JPEG as far as the Worker looks: the three-byte signature, then filler up to `length`. */
function jpegBytes(length = 16): Uint8Array {
  const bytes = new Uint8Array(length);
  bytes.set([0xff, 0xd8, 0xff]);
  return bytes;
}
const jpeg = (length = 16) => new File([jpegBytes(length)], "p.jpg", { type: "image/jpeg" });
const flat = (text: string) => text.replace(/\s+/g, " ");

type PutCall = { key: string; size: number; options?: FakePutOptions };
const putsOf = (bucket: FakeBucket): PutCall[] =>
  bucket.calls.filter((call) => call.op === "put").map((call) => call.arg as PutCall);
const deletesOf = (bucket: FakeBucket): unknown[] => bucket.calls.filter((call) => call.op === "delete").map((call) => call.arg);

async function refusal(entries: Array<string | File>): Promise<string> {
  try {
    await parsePhotoFiles(entries);
  } catch (error) {
    assert.ok(error instanceof FeedValidationError, String(error));
    assert.equal(error.status, 400);
    return error.message;
  }
  return assert.fail("expected a refusal");
}

describe("parsePhotoFiles", () => {
  it("acceptsOneToTenJpegsAndKeepsTheirOrder", async () => {
    for (const count of [1, 2, PHOTO_MAX_COUNT]) {
      const files = Array.from({ length: count }, (_, index) => jpeg(16 + index));
      assert.deepEqual((await parsePhotoFiles(files)).map((file) => file.size), files.map((file) => file.size));
    }
  });

  it("acceptsAJpegWhateverItIsCalledAndWhateverTypeItDeclares", async () => {
    const odd = new File([jpegBytes()], "x.mp4", { type: "video/mp4" });
    assert.equal((await parsePhotoFiles([odd])).length, 1);
  });

  it("refusesMoreThanTenPhotos", async () => {
    assert.equal(await refusal(Array.from({ length: PHOTO_MAX_COUNT + 1 }, () => jpeg())), "at most 10 photos");
  });

  it("refusesAnEntryThatIsNotAFile", async () => {
    assert.equal(await refusal([jpeg(), "not a file"]), "photo must be a file");
  });

  it("refusesAnEmptyPhotoAndOneOverEightMegabytesButAllowsExactlyEight", async () => {
    const message = "photo exceeds allowed size (max 8 MB)";
    assert.equal(await refusal([new File([], "e.jpg", { type: "image/jpeg" })]), message);
    assert.equal(await refusal([jpeg(PHOTO_MAX_BYTES + 1)]), message);
    assert.equal((await parsePhotoFiles([jpeg(PHOTO_MAX_BYTES)])).length, 1);
  });

  it("refusesPhotosThatPassFortyMegabytesInAllButAllowsExactlyForty", async () => {
    const sevenMegabytes = 7 * 1024 * 1024;
    assert.equal(
      await refusal(Array.from({ length: 6 }, () => jpeg(sevenMegabytes))),
      "photos exceed allowed size (max 40 MB in all)",
    );
    assert.equal((await parsePhotoFiles(Array.from({ length: 5 }, () => jpeg(PHOTO_MAX_BYTES)))).length, 5);
  });

  it("refusesWhatDoesNotStartWithTheJpegSignatureWhateverItDeclares", async () => {
    const png = new File([Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0)], "p.png", { type: "image/png" });
    const lie = new File([new TextEncoder().encode("hello")], "p.jpg", { type: "image/jpeg" });
    const tooShort = new File([Uint8Array.of(0xff, 0xd8)], "p.jpg", { type: "image/jpeg" });
    for (const bad of [png, lie, tooShort]) {
      assert.equal(await refusal([jpeg(), bad]), "photo must be a JPEG");
    }
  });
});

describe("the media key of a photo", () => {
  it("acceptsOneToTenOfAFolder", () => {
    for (const key of photoKeys(FOLDER, 10)) {
      assert.doesNotThrow(() => assertMediaObjectKey(key), key);
    }
  });

  it("refusesTheNearMisses", () => {
    for (const key of [
      `photos/${FOLDER}/00.jpg`,
      `photos/${FOLDER}/11.jpg`,
      `photos/${FOLDER}/1.jpg`,
      `photos/${FOLDER}/001.jpg`,
      `photos/${FOLDER}/01.jpeg`,
      `photos/${FOLDER}/01.png`,
      `photos/${FOLDER}/01.JPG`,
      `photos/${FOLDER.toUpperCase()}/01.jpg`,
      `photos/${FOLDER}.jpg`,
      `photos/${FOLDER}/01.jpg/more`,
      "photos//01.jpg",
      "photos/not-a-uuid/01.jpg",
      `chat-audio/${FOLDER}.m4a`,
    ]) {
      assert.throws(() => assertMediaObjectKey(key), FeedValidationError, key);
    }
    assert.equal(contentTypeForMediaKey(`photos/${FOLDER}/01.jpg`), "image/jpeg");
  });
});

/** A bucket that also answers `head`, which the media route asks for first. */
class MediaBucket extends FakeBucket {
  async head(key: string): Promise<{ size: number } | null> {
    const stored = this.objects.get(key);
    if (stored === undefined) return null;
    return { size: typeof stored === "string" ? new TextEncoder().encode(stored).byteLength : stored.byteLength };
  }
}

describe("GET /v1/media/photos/…", () => {
  it("servesAStoredPhotoAsAJpegWithTheLongCacheHeader", async () => {
    const bucket = new MediaBucket();
    const key = `photos/${FOLDER}/02.jpg`;
    await bucket.put(key, jpegBytes(16));
    const response = await handleMediaGet(new Request(media(key)), { VIDEOS: bucket } as never, key);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("content-type"), "image/jpeg");
    assert.equal(response.headers.get("cache-control"), "public, max-age=31536000, immutable");
    assert.equal(response.headers.get("content-length"), "16");
    assert.deepEqual(new Uint8Array(await response.arrayBuffer()), jpegBytes(16));
  });

  it("answers400ForANearMissAndNeverReadsTheBucket", async () => {
    const bucket = new MediaBucket();
    const key = `photos/${FOLDER}/11.jpg`;
    const response = await handleMediaGet(new Request(media(key)), { VIDEOS: bucket } as never, key);
    assert.equal(response.status, 400);
    assert.deepEqual(bucket.calls, []);
  });
});

/** The columns a stored post's card is read from, as the database would return them. */
function row(overrides: Record<string, unknown> = {}) {
  return {
    id: POST_ID,
    stream_url: U1,
    latitude: 13.75,
    longitude: 100.5,
    country: "TH",
    author_name: "@alice",
    avatar_url: null,
    caption: "",
    audio_assessment: null,
    like_count: 0,
    comment_count: 0,
    ...overrides,
  };
}

describe("photo_urls in the feed statements", () => {
  beforeEach(() => resetFakeNeon());

  it("everyListStatementSelectsPhotoUrlsAndAnswersThemAsPhotoURLs", async () => {
    const answer = [row({ photo_urls: [U1, U2] }), row({ id: WINNER_ID, stream_url: CLIP_URL })];
    for (const run of [
      () => listFeedVideos(DB, 20, null),
      () => listFeedVideos(DB, 20, CURSOR),
      () => listUserFeedVideos(DB, OWNER, 20),
    ]) {
      resetFakeNeon();
      respondWith(() => answer);
      const items = await run();
      assert.match(flat(queries[0].text), /v\.audio_assessment, v\.photo_urls, u\.country/);
      assert.deepEqual(items.map((item) => item.photoURLs), [[U1, U2], null]);
    }
  });

  it("findFeedVideoByUploadKeySelectsPhotoUrls", async () => {
    respondWith(() => [row({ photo_urls: [U1, U2] })]);
    const item = await findFeedVideoByUploadKey(DB, OWNER, KEY);
    assert.match(flat(queries[0].text), /v\.audio_assessment, v\.photo_urls FROM feed_videos v/);
    assert.deepEqual(item?.photoURLs, [U1, U2]);
    assert.equal(item?.postedByViewer, true);
  });

  it("aRowWithoutTheColumnANullAndAWrongShapeAreAClip", async () => {
    for (const value of [undefined, null, {}, "x", 7, []]) {
      resetFakeNeon();
      respondWith(() => [row({ photo_urls: value })]);
      const [item] = await listFeedVideos(DB, 20, null);
      assert.equal(item.photoURLs, null, JSON.stringify(value));
    }
  });

  it("aPhotoUrlThatIsNotHttpsFailsTheRowLikeABadStreamUrl", async () => {
    respondWith(() => [row({ photo_urls: [U1, "http://api.test/x.jpg"] })]);
    await assert.rejects(listFeedVideos(DB, 20, null), FeedValidationError);
  });

  it("aPhotoUrlEntryThatIsNotAStringFailsTheRow", async () => {
    // A list of URLs would pass a bare regex test (it is coerced to text), and null would throw a TypeError instead.
    for (const entry of [7, null, {}, [U1], [U1, U2]]) {
      resetFakeNeon();
      respondWith(() => [row({ photo_urls: [U1, entry] })]);
      await assert.rejects(listFeedVideos(DB, 20, null), FeedValidationError, JSON.stringify(entry));
    }
  });

  it("insertFeedVideoWritesThePhotoListInBothStatementsAndNothingForAClip", async () => {
    // The fake never parses SQL, so the slot of `photo_urls` is pinned twice: in the column list, and by the position of
    // the bound value. The values are bound in this order: stream URL 0, owner 1, author name 2, caption 3, latitude 4,
    // longitude 5, owner 6, audio 7, photo list 8, then the upload key 9 when there is one.
    for (const uploadKey of [null, KEY]) {
      const columnListEnd =
        uploadKey === null ? /audio_assessment, photo_urls \) VALUES/ : /audio_assessment, photo_urls, upload_key \)/;
      resetFakeNeon();
      respondWith(() => [row({ photo_urls: [U1, U2] })]);
      const item = await insertFeedVideo(DB, U1, 1, 2, OWNER, "", null, uploadKey, [U1, U2]);
      assert.match(flat(queries[0].text), columnListEnd);
      assert.match(flat(queries[0].text), /RETURNING [^]*photo_urls/);
      assert.equal(queries[0].values[8], JSON.stringify([U1, U2]), "the list is one JSON text value, in the photo_urls slot");
      assert.deepEqual(item.photoURLs, [U1, U2]);

      resetFakeNeon();
      respondWith(() => [row({ stream_url: CLIP_URL })]);
      const clip = await insertFeedVideo(DB, CLIP_URL, 1, 2, OWNER, "", null, uploadKey);
      assert.equal(queries[0].values[8], null, "a clip binds a real SQL NULL");
      assert.equal(clip.photoURLs, null);
    }
  });
});
