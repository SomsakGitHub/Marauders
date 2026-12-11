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
    const png = new File([Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0)], "p.png", { type: "image/jpeg" });
    const lie = new File([new TextEncoder().encode("hello")], "p.jpg", { type: "image/jpeg" });
    const tooShort = new File([Uint8Array.of(0xff, 0xd8)], "p.jpg", { type: "image/jpeg" });
    // The signature is FF D8 FF and every one of the three bytes is read: each of these has the other two right.
    const wrongFirstByte = new File([Uint8Array.of(0x00, 0xd8, 0xff, 0x00)], "p.jpg", { type: "image/jpeg" });
    const wrongSecondByte = new File([Uint8Array.of(0xff, 0x00, 0xff, 0x00)], "p.jpg", { type: "image/jpeg" });
    const wrongThirdByte = new File([Uint8Array.of(0xff, 0xd8, 0x00, 0x00)], "p.jpg", { type: "image/jpeg" });
    for (const bad of [png, lie, tooShort, wrongFirstByte, wrongSecondByte, wrongThirdByte]) {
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
      `x/photos/${FOLDER}/01.jpg`,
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

async function tokenFor(userId: string): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(JWT_SECRET));
}

function makeEnv(bucket: FakeBucket = new FakeBucket()) {
  return { env: { DATABASE_URL: DB, JWT_SIGNING_SECRET: JWT_SECRET, VIDEOS: bucket } as never, bucket };
}

type Part = [string, string | File];
const where = (): Part[] => [["latitude", "13.75"], ["longitude", "100.5"]];
const photos = (count: number): Part[] => Array.from({ length: count }, (_, index) => ["photo", jpeg(16 + index)] as Part);

async function uploadRequest(parts: Part[], headers: Record<string, string> = {}): Promise<Request> {
  const form = new FormData();
  for (const [name, value] of parts) form.append(name, value);
  return new Request("https://api.test/v1/videos", {
    method: "POST",
    headers: { Authorization: `Bearer ${await tokenFor(OWNER)}`, ...headers },
    body: form,
  });
}

/** A replay carries the key and no body. */
async function replayRequest(): Promise<Request> {
  return new Request("https://api.test/v1/videos", {
    method: "POST",
    headers: { Authorization: `Bearer ${await tokenFor(OWNER)}`, "Idempotency-Key": KEY },
  });
}

/** The rows an insert answers with: the one row it stored, as it was given, echoed. */
function echoOf(query: Query): unknown[] {
  const list = query.values.find((value) => typeof value === "string" && value.startsWith('["https://'));
  return [row({ stream_url: String(query.values[0]), photo_urls: list === undefined ? null : JSON.parse(String(list)) })];
}

type Script = { lookup?: (query: Query) => unknown[]; insert?: (query: Query) => unknown[] };
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: 1 }];
    if (/v\.upload_key = \?::uuid/.test(query.text)) return (s.lookup ?? (() => []))(query);
    if (/INSERT INTO feed_videos/.test(query.text)) return (s.insert ?? echoOf)(query);
    throw new Error(`unexpected statement: ${query.text}`);
  });
}
const recorded = (pattern: RegExp): Query[] => queries.filter((query) => pattern.test(query.text));
type ItemBody = { item: { id: string; streamURL: string; photoURLs: string[] | null } };

/** An insert that throws the way a lost connection does: nothing in the error says whether the database committed. */
function insertThatThrows(onInsert?: (query: Query) => void): (query: Query) => never {
  return (query) => {
    onInsert?.(query);
    throw new Error("connection reset");
  };
}

/** A bucket whose `failing`-th put throws, as a storage outage part-way through a post would. */
class BucketThatFailsOnPut extends FakeBucket {
  private count = 0;
  constructor(private readonly failing: number) {
    super();
  }
  override async put(key: string, value: string | Uint8Array, options?: FakePutOptions): Promise<void> {
    this.count += 1;
    if (this.count === this.failing) throw new Error(`put failed (fake): ${key}`);
    await super.put(key, value, options);
  }
}

describe("POST /v1/videos with photos", () => {
  beforeEach(() => resetFakeNeon());
  const keyed = { "Idempotency-Key": KEY };
  const three = (): Part[] => [...where(), ...photos(3)];

  it("tenPhotosAreStoredInOrderUnderOneFolderAndAnswer201", async () => {
    script();
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest([...where(), ...photos(10)]), env);
    assert.equal(res.status, 201);
    const puts = putsOf(bucket);
    const shape = /^photos\/([0-9a-f-]{36})\/(\d{2})\.jpg$/;
    assert.equal(puts.length, 10);
    assert.equal(new Set(puts.map((put) => shape.exec(put.key)?.[1])).size, 1, "one folder");
    assert.deepEqual(puts.map((put) => shape.exec(put.key)?.[2]), ["01", "02", "03", "04", "05", "06", "07", "08", "09", "10"]);
    assert.deepEqual(puts.map((put) => put.size), [16, 17, 18, 19, 20, 21, 22, 23, 24, 25], "the order of picking is kept");
    for (const put of puts) {
      assert.deepEqual(put.options, {
        httpMetadata: { contentType: "image/jpeg", cacheControl: "public, max-age=31536000, immutable" },
      });
      // The key the upload makes must be one the media route serves, or the photo would be stored and never shown.
      assert.doesNotThrow(() => assertMediaObjectKey(put.key), put.key);
    }
    const urls = puts.map((put) => media(put.key));
    const insert = recorded(/INSERT INTO feed_videos/)[0];
    assert.equal(insert.values[0], urls[0], "stream_url is the first photo");
    assert.ok(insert.values.includes(JSON.stringify(urls)));
    const body = (await res.json()) as ItemBody;
    assert.equal(body.item.streamURL, urls[0]);
    assert.deepEqual(body.item.photoURLs, urls);
  });

  it("aPostOfOnePhotoIsStillAPhotoPost", async () => {
    script();
    const { env } = makeEnv();
    const res = await worker.fetch(await uploadRequest([...where(), ...photos(1)]), env);
    assert.equal(res.status, 201);
    assert.equal(((await res.json()) as ItemBody).item.photoURLs?.length, 1);
  });

  it("aJpegDeclaredAsAnythingIsStoredAsAJpeg", async () => {
    script();
    const { env, bucket } = makeEnv();
    const odd = new File([jpegBytes()], "x.mp4", { type: "video/mp4" });
    const res = await worker.fetch(await uploadRequest([...where(), ["photo", odd]]), env);
    assert.equal(res.status, 201);
    assert.equal(putsOf(bucket)[0].options?.httpMetadata?.contentType, "image/jpeg");
  });

  it("whatIsNotAValidPostIsRefusedWithNothingStored", async () => {
    const png = new File([Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0)], "p.png", { type: "image/jpeg" });
    const clip = new File([new Uint8Array(16)], "clip.mov", { type: "video/quicktime" });
    const cases: Array<[string, () => Part[], string]> = [
      ["eleven photos", () => photos(11), "at most 10 photos"],
      ["an empty photo", () => [["photo", new File([], "e.jpg", { type: "image/jpeg" })]], "photo exceeds allowed size (max 8 MB)"],
      ["a photo over 8 MB", () => [["photo", jpeg(PHOTO_MAX_BYTES + 1)]], "photo exceeds allowed size (max 8 MB)"],
      [
        "six photos of 7 MB",
        () => Array.from({ length: 6 }, () => ["photo", jpeg(7 * 1024 * 1024)] as Part),
        "photos exceed allowed size (max 40 MB in all)",
      ],
      ["a PNG among JPEGs", () => [...photos(3), ["photo", png]], "photo must be a JPEG"],
      ["a text field named photo", () => [["photo", "not a file"]], "photo must be a file"],
      ["a file and photos together", () => [["file", clip], ...photos(1)], "send a file or photos, not both"],
    ];
    for (const [label, build, message] of cases) {
      resetFakeNeon();
      script();
      const { env, bucket } = makeEnv();
      const res = await worker.fetch(await uploadRequest([...where(), ...build()]), env);
      assert.equal(res.status, 400, label);
      assert.deepEqual(await res.json(), { error: message }, label);
      assert.equal(putsOf(bucket).length, 0, `${label}: nothing is stored`);
      assert.equal(recorded(/INSERT INTO feed_videos/).length, 0, `${label}: no row`);
    }
  });

  it("coordinatesAreStillRequiredAndNeitherAFileNorAPhotoAnswersTodaysText", async () => {
    script();
    const { env, bucket } = makeEnv();
    const noCoordinates = await worker.fetch(await uploadRequest(photos(2)), env);
    assert.equal(noCoordinates.status, 400);
    assert.deepEqual(await noCoordinates.json(), { error: "latitude and longitude are required" });
    const nothing = await worker.fetch(await uploadRequest(where()), env);
    assert.equal(nothing.status, 400);
    assert.deepEqual(await nothing.json(), { error: "file is required" });
    assert.equal(putsOf(bucket).length, 0);
  });

  it("anAudioAssessmentIsIgnoredAndTheRateLimitCountsThePostOnce", async () => {
    script();
    const { env } = makeEnv();
    // One that parseAudioAssessment accepts, so that a Worker that stored it would show: a clip's would be kept.
    const assessment = { content: "music", signal: "detected", speechConfidence: 0.1, musicConfidence: 0.9, sampledSeconds: 5 };
    const parts: Part[] = [...where(), ...photos(10), ["audioAssessment", JSON.stringify(assessment)]];
    const res = await worker.fetch(await uploadRequest(parts), env);
    assert.equal(res.status, 201);
    const values = recorded(/INSERT INTO feed_videos/)[0].values;
    assert.ok(!values.some((value) => typeof value === "string" && value.includes("music")));
    assert.equal(recorded(/rate_limit_counters/).length, 1, "ten photos, one request, one count");
  });

  it("aPutThatFailsPartWayDeletesWhatWasWrittenAndStoresNoRow", async () => {
    script();
    const bucket = new BucketThatFailsOnPut(3);
    const { env } = makeEnv(bucket);
    const res = await worker.fetch(await uploadRequest([...where(), ...photos(4)]), env);
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { error: "storage write failed" });
    assert.equal(bucket.objects.size, 0, "photos 1 and 2 are gone");
    // The third put threw before the bucket recorded it, and the fourth photo was never tried: two were written, and they
    // go in one call, in order, as after a failed insert.
    assert.equal(putsOf(bucket).length, 2);
    assert.deepEqual(deletesOf(bucket), [putsOf(bucket).map((put) => put.key)], "one call with the two keys that were written");
    assert.equal(recorded(/INSERT INTO feed_videos/).length, 0);
  });

  it("aReplayOfAStoredPhotoPostAnswers200WithItsPhotoURLsAndWritesNothing", async () => {
    script({ lookup: () => [row({ photo_urls: [U1, U2] })] });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await replayRequest(), env);
    assert.equal(res.status, 200);
    assert.deepEqual(((await res.json()) as ItemBody).item.photoURLs, [U1, U2]);
    assert.deepEqual(bucket.calls, []);
  });

  it("anInsertThatThrewWithoutCommittingDeletesEveryPhotoInOneCall", async () => {
    script({ lookup: () => [], insert: insertThatThrows() });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest(three(), keyed), env);
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { error: "database write failed: connection reset" });
    assert.deepEqual(deletesOf(bucket), [putsOf(bucket).map((put) => put.key)], "one call with every key, in order");
    assert.equal(bucket.objects.size, 0);
  });

  it("anInsertThatCommittedButThrewKeepsEveryPhotoAndAnswers201", async () => {
    let firstUrl = "";
    const lookups: Array<() => unknown[]> = [() => [], () => [row({ stream_url: firstUrl, photo_urls: [firstUrl] })]];
    script({
      lookup: () => (lookups.shift() ?? (() => []))(),
      insert: insertThatThrows((query) => {
        firstUrl = String(query.values[0]);
      }),
    });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest(three(), keyed), env);
    assert.equal(res.status, 201);
    assert.equal(bucket.objects.size, 3);
    assert.deepEqual(deletesOf(bucket), []);
  });

  it("aLoserDeletesItsPhotosAndAnswersTheWinnersPost", async () => {
    const lookups: unknown[][] = [[], [row({ id: WINNER_ID, photo_urls: [U1, U2] })]];
    script({ lookup: () => lookups.shift() ?? [], insert: () => [] });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest(three(), keyed), env);
    assert.equal(res.status, 200);
    assert.equal(((await res.json()) as ItemBody).item.id, WINNER_ID);
    assert.equal(bucket.objects.size, 0, "the photos this request wrote are gone");
  });

  it("aLookupThatFailsAfterAFailedInsertKeepsEveryPhotoAndLeaksNothing", async () => {
    const lookups: Array<() => unknown[]> = [
      () => [],
      () => {
        throw new Error("connection refused secret-detail");
      },
    ];
    script({ lookup: () => (lookups.shift() ?? (() => []))(), insert: insertThatThrows() });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest(three(), keyed), env);
    assert.equal(res.status, 500);
    assert.doesNotMatch(JSON.stringify(await res.json()), /secret-detail|photos\//);
    assert.equal(bucket.objects.size, 3, "nobody knows whether a row points to the photos, and a stray file is invisible");
    assert.deepEqual(deletesOf(bucket), []);
  });

  it("anUploadWithoutAKeyDeletesItsPhotosWhenTheInsertThrows", async () => {
    script({ insert: insertThatThrows() });
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await uploadRequest(three()), env);
    assert.equal(res.status, 500);
    assert.equal(bucket.objects.size, 0);
    assert.equal(recorded(/v\.upload_key = \?::uuid/).length, 0, "no key, no lookup");
  });

  it("aCaptionAndThePlaceReachTheRowAndALongCaptionIsRefusedBeforeAnythingIsStored", async () => {
    script();
    const { env } = makeEnv();
    const res = await worker.fetch(await uploadRequest([...where(), ...photos(2), ["caption", "  hello  "]]), env);
    assert.equal(res.status, 201);
    const values = recorded(/INSERT INTO feed_videos/)[0].values;
    assert.deepEqual([values[3], values[4], values[5]], ["hello", 13.75, 100.5], "the trimmed caption, latitude, longitude");

    resetFakeNeon();
    script();
    const refused = makeEnv();
    const tooLong = await worker.fetch(await uploadRequest([...where(), ...photos(2), ["caption", "x".repeat(501)]]), refused.env);
    assert.equal(tooLong.status, 400);
    assert.deepEqual(await tooLong.json(), { error: "caption exceeds 500 characters" });
    assert.equal(putsOf(refused.bucket).length, 0, "nothing is stored");
    assert.equal(recorded(/INSERT INTO feed_videos/).length, 0);
  });
});

async function deleteRequest(id: string): Promise<Request> {
  return new Request(`https://api.test/v1/videos/${id}`, {
    method: "DELETE",
    headers: { Authorization: `Bearer ${await tokenFor(OWNER)}` },
  });
}
function scriptDelete(answer: unknown[]): void {
  respondWith((query) => {
    if (/DELETE FROM feed_videos/.test(query.text)) return answer;
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

describe("DELETE /v1/videos/:id", () => {
  beforeEach(() => resetFakeNeon());

  it("aPhotoPostTakesEveryPhotoWithItInOneBucketCall", async () => {
    const mine = photoKeys(FOLDER, 3);
    const neighbour = photoKeys(OTHER_FOLDER, 2);
    scriptDelete([{ stream_url: media(mine[0]), photo_urls: mine.map(media) }]);
    const bucket = new FakeBucket();
    for (const key of [...mine, ...neighbour]) bucket.objects.set(key, "bytes");
    const res = await worker.fetch(await deleteRequest(POST_ID), makeEnv(bucket).env);
    assert.equal(res.status, 200);
    assert.match(flat(queries[0].text), /RETURNING stream_url, photo_urls/);
    assert.deepEqual([...bucket.objects.keys()].sort(), neighbour, "the neighbour's photos stay");
    assert.deepEqual(deletesOf(bucket), [mine], "one call, and the first photo (also stream_url) once");
  });

  it("aClipStillDeletesItsOneKeyAsAString", async () => {
    const clipKey = "videos/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa.mp4";
    scriptDelete([{ stream_url: media(clipKey) }]);
    const bucket = new FakeBucket();
    bucket.objects.set(clipKey, "bytes");
    const res = await worker.fetch(await deleteRequest(POST_ID), makeEnv(bucket).env);
    assert.equal(res.status, 200);
    assert.deepEqual(deletesOf(bucket), [clipKey], "today's call, a string and not a list");
  });

  it("aPostThatIsNotTheCallersAnswers404AndTouchesNoObject", async () => {
    scriptDelete([]);
    const { env, bucket } = makeEnv();
    const res = await worker.fetch(await deleteRequest(POST_ID), env);
    assert.equal(res.status, 404);
    assert.deepEqual(bucket.calls, []);
  });

  it("aWrongValueInTheColumnNeverBreaksTheDeleteAndOnlyStringEntriesAreUsed", async () => {
    // The row is already gone when its photos are read, so a value the database should never hold must not stop the
    // files from being removed: a value that is not a list adds no key, and a list adds the keys of its string entries.
    const [first, second, third] = photoKeys(FOLDER, 3);
    const cases: Array<[unknown, string | string[]]> = [
      [null, first],
      [{}, first],
      ["x", first],
      [7, first],
      [[], first],
      // A list inside the list is not a URL, and `third` appears nowhere else: a reader that flattened the nested list would
      // delete it.
      [[media(first), 7, null, {}, [media(third)], media(second)], [first, second]],
    ];
    for (const [value, deleted] of cases) {
      resetFakeNeon();
      scriptDelete([{ stream_url: media(first), photo_urls: value }]);
      const { env, bucket } = makeEnv();
      const res = await worker.fetch(await deleteRequest(POST_ID), env);
      assert.equal(res.status, 200, JSON.stringify(value));
      assert.deepEqual(deletesOf(bucket), [deleted], JSON.stringify(value));
      assert.ok(!deletesOf(bucket).flat().includes(third), `${JSON.stringify(value)}: the key inside a nested list is not deleted`);
    }
  });
});
