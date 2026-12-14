# Photo Posts, Round 1: The Worker Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built task by task on the branch `worktree-photo-posts-worker` and merged into `main` as `03aba05` on 2026-12-11; pushed with rounds 2 and 3 the same day. Migration 028 was applied and the Worker (version `76174056`) deployed to production on 2026-12-11. The record is `docs/adr/020-photo-posts.md`; the boxes below were not ticked as the work went.

**Goal:** `POST /v1/videos` accepts a post of 1 to 10 JPEG photos, every list of posts carries its `photoURLs`, `/v1/media/` serves its photos, and every path that removes a post (the delete route, account deletion, the three operator scripts) removes all of its photos. Nothing in the app makes a photo post yet.

**Architecture:** One `feed_videos` row per post with a new nullable JSONB column `photo_urls` (migration 028), and `stream_url` is the first photo. The photo branch of `handleVideoUpload` sits beside the video branch, whose code is not changed. Photos are stored one after another under `photos/<folder uuid>/NN.jpg`. Removal always works from the exact keys the row lists, never from a folder listing, so a photo post costs an account deletion what a plain clip costs.

**Tech Stack:** Cloudflare Worker (TypeScript), Neon serverless driver, R2 (`VIDEOS`), `node:test` bundled with esbuild, Node ESM scripts for the operator tools, PostgreSQL migration 028.

**Spec:** `docs/superpowers/specs/2026-12-10-photo-posts-design.md` (approved by the owner on 2026-12-10, "อนุมัติ"). This is round 1 of 3. The app rounds are `2026-12-10-photo-posts-round2-app-shows.md` and `2026-12-10-photo-posts-round3-app-uploads.md`; they need only this round's JSON contract (`item.photoURLs`, the request parts), not its code.

## Global Constraints

- **Contract, verbatim from the spec.** Request: `POST /v1/videos`, multipart, `latitude` and `longitude` required, `caption` optional, `Idempotency-Key` optional, and **either** `file` (one video, as today) **or** `photo` once to ten times (JPEG, in display order); both together are 400, neither is 400 with today's text `file is required`; `audioAssessment` is ignored for photos. Limits: 10 photos, 8 MB a photo (`8 * 1024 * 1024`), 40 MB a post (`40 * 1024 * 1024`), each file begins with the JPEG bytes `FF D8 FF` (the declared type is not trusted), one bad photo refuses the whole post and nothing is stored. Answer: `{ item }` with `item.photoURLs` (https URLs in order, `streamURL` equals the first) or `null` for a clip. Storage: `photos/<folder uuid>/01.jpg` to `10.jpg` (a fresh lowercase uuid that is not the row's id), `content-type: image/jpeg`, `cache-control: public, max-age=31536000, immutable`. Database: `photo_urls JSONB`, NULL for a clip, otherwise an array of 1 to 10 strings.
- **Error texts are pinned by tests, exactly:** `at most 10 photos`, `photo must be a file`, `photo exceeds allowed size (max 8 MB)`, `photos exceed allowed size (max 40 MB in all)`, `photo must be a JPEG`, `send a file or photos, not both`, `storage write failed`.
- **The video path is not touched.** The `file` branch of `handleVideoUpload` keeps its code, and every test that exists today stays green. The only existing tests edited are the ones this plan names: `test/scripts/migrations.test.mjs`, `test/accountDeletion.test.ts` (the fake's clip rows), `test/accountDeletionDb.test.ts` (the `listClipsForDeletion` expectation), `test/scripts/reports.test.mjs` (two fake statements).
- **A photo post costs account deletion what a plain clip costs** (ADR-011, Workers Free = 50 subrequests): `MAX_CLIPS_PER_DELETION` stays 17, `FIXED_CALLS` stays 11, no folder listing, the photo keys join the one batched delete of exact keys (at most 1,000 a call).
- **Migration rules.** `backend/scripts/lib/migrations.mjs` cuts a file on `;` before it drops `--` comments, so a comment in a migration never contains a semicolon. Files stay re-runnable: a column is added `IF NOT EXISTS`, and a check is dropped `IF EXISTS` and added again (migrations 005, 007, 009, 011, 014 and 026 do this), not written inside `ADD COLUMN IF NOT EXISTS`, which is not known to skip the check when the column is already there. Migration 028 runs BEFORE the Worker is deployed: every feed statement will name `photo_urls`, and until the column exists the feed answers 500.
- **Neon.** Every statement is written out in full (no fragments). A clip is written with SQL NULL in `photo_urls` (a JS `null`), never the JSON text `null`: `jsonb 'null'` fails the CHECK.
- **Memory.** `request.formData()` already holds the whole body in the Worker's 128 MB. The photo branch writes one photo at a time (reads one photo's bytes, `put`s it, lets go) and checks the count before reading any bytes.
- **Test commands, from `backend/`:** `npm run test:photo-upload` (this round's file), `npm run test:scripts`, `npm run test:account-deletion`, `npm run typecheck` (it covers `src/` only: test files are checked by being bundled and run), everything: `npm test`. A bundled test whose import does not exist fails the build, which is the expected red of a first step.
- **Commits** go on the branch the owner chose when he approved the plan (a worktree branch such as `worktree-photo-posts-worker`, or `main` if he said so). Stage files by name, never `git add -A` (`.superpowers/` stays untracked). Commit trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Merging into `main`, `git push`, the migration on production, the Worker deploy and anything that touches production are the owner's separate yeses, never a task step.

## Review Focus

The input classes the spec implies and its own test list does not name, most likely first; each has its test in the task named.

1. **A `photo` part that is not what it says:** plain text, an empty file, a PNG or text declared `image/jpeg`, a JPEG declared `video/mp4`. The bytes decide, and a bad one among good ones stores nothing. *Tasks 2 and 4.*
2. **A post that is over 40 MB though every photo is under 8 MB** (six photos of 7 MB), and one exactly at the limits (five of 8 MB). *Task 2.*
3. **A put that fails part-way, an insert that throws after all the puts, a lost insert answer, a lost race:** no half-stored post, and nobody is told the keys. *Task 4.*
4. **A row from before this change, or a wrong value in the column** (missing, NULL, `{}`, a string, `[]`): lists as a clip and never breaks the page. *Task 3.*
5. **Removal that sees only photo 01:** the delete route, account deletion at the cap with photo posts, `reports remove`, `reports ban` and `db:purge` must each take all ten photos, and the first photo (it is also `stream_url`) once. *Tasks 5, 6 and 7.*

## File map

| File | Change |
|------|--------|
| `backend/sql/028_feed_video_photo_urls.sql` | create: the column and its CHECK |
| `backend/src/validation.ts` | limits, `parsePhotoFiles`, the photo media key |
| `backend/src/db/feed.ts` | `photo_urls` in every statement, `FeedItemJson.photoURLs`, `insertFeedVideo` photo parameter, `deleteFeedVideo` returns the photo list |
| `backend/src/routes/upload.ts` | the photo branch (`storePhotoPost`) |
| `backend/src/routes/deleteVideo.ts` | deletes every photo key |
| `backend/src/db/accountDeletion.ts`, `backend/src/routes/deleteAccount.ts` | photo URLs join the batched delete |
| `backend/scripts/lib/r2.mjs`, `purge.mjs`, `reports.mjs` | every photo key of a row |
| `backend/test/photoUpload.test.ts`, `backend/scripts/test-photo-upload.mjs`, `backend/package.json` | create / create / `test:photo-upload` and the `npm test` chain |
| `backend/test/accountDeletion.test.ts`, `accountDeletionDb.test.ts`, `test/scripts/{migrations,r2,purge,reports}.test.mjs` | the edits and additions named in the tasks |
| `ARCHITECTURE.md`, `README.md`, `deployment/README.md`, `docs/adr/011-account-deletion.md` | docs (Task 8) |

---

### Task 1: Migration 028 and its pinned test

**Files:**
- Create: `backend/sql/028_feed_video_photo_urls.sql`
- Modify: `backend/test/scripts/migrations.test.mjs` (`REAL_NAMES`, `REAL_STATEMENT_COUNTS`, the statement total in the test `splits statements as the old script did`, the title that says 26 files, one new test after the 027 test)

**Interfaces:**
- Produces: column `feed_videos.photo_urls JSONB`, nullable, with the check `feed_videos_photo_urls_check` (NULL, or an array of 1 to 10). Later tasks select it, insert it and read it.

- [ ] **Step 1: Write the failing test.** In `migrations.test.mjs`: append `"028_feed_video_photo_urls.sql"` to `REAL_NAMES`; append `3` to `REAL_STATEMENT_COUNTS`; change the comment above that constant to `024, 025, 026, 027 and 028 counted when they were added`; in the test `splits statements as the old script did` change the total `71` to `74`; rename the test `lists the 26 real files in numeric order and never 004` to `lists the 27 real files in numeric order and never 004`; add after the 027 test:

```js
test("028 adds the photo list and its check, and can run twice", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "028_feed_video_photo_urls.sql");
  assert.ok(entry, "028_feed_video_photo_urls.sql exists");
  const names = files.map((candidate) => candidate.name);
  assert.equal(names.indexOf(entry.name), names.indexOf("027_app_users_ready_for_sex.sql") + 1, "028 comes right after 027");

  // NULL for a clip, otherwise a JSON array of 1 to 10 URLs. The check is a CASE so that no order of evaluation can ask for
  // the length of a value that is not an array, and a JSON null is refused (a clip stores SQL NULL). The order is what lets
  // the file run twice: the column is added IF NOT EXISTS, and the check is dropped IF EXISTS before it is added.
  assert.deepEqual(statementsFromSql(entry.text), [
    "ALTER TABLE feed_videos ADD COLUMN IF NOT EXISTS photo_urls JSONB",
    "ALTER TABLE feed_videos DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check",
    "ALTER TABLE feed_videos ADD CONSTRAINT feed_videos_photo_urls_check CHECK (CASE WHEN photo_urls IS NULL THEN true WHEN jsonb_typeof(photo_urls) = 'array' THEN jsonb_array_length(photo_urls) BETWEEN 1 AND 10 ELSE false END)",
  ]);

  // Additive: the one thing dropped is the file's own check, and no row is deleted or changed. Read from the whole file,
  // comments included.
  assert.doesNotMatch(
    entry.text.replace("DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check", ""),
    /\b(DROP|DELETE|UPDATE|TRUNCATE)\b/i,
  );
});
```

- [ ] **Step 2: Run it to see it fail.** `cd backend && node --test test/scripts/migrations.test.mjs`. Expected: FAIL (the real-file list and the 028 test; the file does not exist).

- [ ] **Step 3: Create `backend/sql/028_feed_video_photo_urls.sql`** with exactly this text (each statement on one line):

```sql
-- The photos of a photo post, in the order they are shown: a JSON array of 1 to 10 https URLs. NULL for a clip, and for every
-- row stored before this column existed. stream_url holds the first photo, so a post always has one. Re-runnable: the column
-- is added IF NOT EXISTS, and the check is dropped and added again, the way migrations 005, 007, 009, 011, 014 and 026 do.
-- The check is a CASE so that no order of evaluation can ask for the length of a value that is not an array, and a JSON null
-- is refused (a clip stores SQL NULL). No comment here may contain a semicolon, because the migration runner cuts the file
-- on semicolons before it removes the comments.

ALTER TABLE feed_videos ADD COLUMN IF NOT EXISTS photo_urls JSONB;

ALTER TABLE feed_videos DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check;

ALTER TABLE feed_videos ADD CONSTRAINT feed_videos_photo_urls_check CHECK (CASE WHEN photo_urls IS NULL THEN true WHEN jsonb_typeof(photo_urls) = 'array' THEN jsonb_array_length(photo_urls) BETWEEN 1 AND 10 ELSE false END);
```

- [ ] **Step 4: Run to see it pass.** `node --test test/scripts/migrations.test.mjs`, then `npm run test:scripts`. Expected: both exit 0, `fail 0`.

- [ ] **Step 5: Commit.**

```bash
git add backend/sql/028_feed_video_photo_urls.sql backend/test/scripts/migrations.test.mjs
git commit -m "feat(backend): migration 028 adds feed_videos.photo_urls" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Photo validation, the photo media key and the test runner

**Files:**
- Create: `backend/test/photoUpload.test.ts` (header and helpers written here, used by Tasks 3 to 6; this task writes its first three `describe` blocks)
- Create: `backend/scripts/test-photo-upload.mjs`
- Modify: `backend/package.json`
- Modify: `backend/src/validation.ts`

**Interfaces:**
- Produces (`validation.ts`): `export const PHOTO_MAX_COUNT = 10`; `export const PHOTO_MAX_BYTES = 8 * 1024 * 1024`; `export const PHOTO_POST_MAX_BYTES = 40 * 1024 * 1024`; `export async function parsePhotoFiles(entries: Array<string | File>): Promise<File[]>` (throws `FeedValidationError`, status 400, with the texts in Global Constraints); `assertMediaObjectKey` also accepts `photos/<lowercase uuid>/<01 to 10>.jpg`.
- Produces: `npm run test:photo-upload`, part of `npm test`.

- [ ] **Step 1: Create the runner.** Copy `backend/scripts/test-upload-idempotency.mjs` to `backend/scripts/test-photo-upload.mjs` and change only: the header comment (`photo post tests (test/photoUpload.test.ts)`, `Usage: npm run test:photo-upload`), the temp-dir prefix `marauders-upload-idempotency-` to `marauders-photo-upload-`, and the two uses of `uploadIdempotency.test` (the esbuild entry point and the `--test` argument, which becomes `photoUpload.test.mjs`) to `photoUpload.test`.

- [ ] **Step 2: Register it.** In `backend/package.json` add `"test:photo-upload": "node scripts/test-photo-upload.mjs"` after `test:upload-idempotency`, and insert `&& npm run test:photo-upload` right after `npm run test:upload-idempotency` in the `test` chain.

- [ ] **Step 3: Write the failing tests.** Create `backend/test/photoUpload.test.ts` with this header and helpers (Tasks 3 to 6 append `describe` blocks and use them; add an import when a later task's code needs it):

```ts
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
```

- [ ] **Step 4: Run it to see it fail.** `cd backend && npm run test:photo-upload`. Expected: FAIL at bundling (`parsePhotoFiles`, `PHOTO_MAX_COUNT`, `PHOTO_MAX_BYTES` are not exported by `validation.ts`).

- [ ] **Step 5: Implement in `backend/src/validation.ts`.** Add the three exported constants next to `UPLOAD_MAX_BYTES`. Add `const MEDIA_PHOTO_OBJECT_KEY_RE = /^photos\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(0[1-9]|10)\.jpg$/;` beside the other key patterns and add `!MEDIA_PHOTO_OBJECT_KEY_RE.test(key) &&` to `assertMediaObjectKey`. Add `parsePhotoFiles` after `parseUploadFile`, checking in this order: more than `PHOTO_MAX_COUNT` entries; each entry in order is a `File` and has a size from 1 to `PHOTO_MAX_BYTES`; the sizes add up to at most `PHOTO_POST_MAX_BYTES`; then each file's first three bytes (`new Uint8Array(await file.slice(0, 3).arrayBuffer())`) are `0xff, 0xd8, 0xff`. It returns the files unchanged and in order. Messages are the pinned texts; no byte of a file is read before the count and sizes pass.

- [ ] **Step 6: Run to see it pass.** `npm run test:photo-upload` (expected: exit 0, `fail 0`), then `npm run typecheck` (expected: no output).

- [ ] **Step 7: Commit.**

```bash
git add backend/src/validation.ts backend/test/photoUpload.test.ts backend/scripts/test-photo-upload.mjs backend/package.json
git commit -m "feat(backend): validate photo uploads and serve photos/ keys" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Every feed statement carries `photoURLs`

**Files:**
- Modify: `backend/src/db/feed.ts`
- Test: `backend/test/photoUpload.test.ts` (new `describe`)

**Interfaces:**
- Consumes: `assertHttpsStreamUrl(url: string): void` (`validation.ts`).
- Produces (`feed.ts`): `FeedItemJson.photoURLs: string[] | null`; `insertFeedVideo(databaseUrl: string, streamUrl: string, latitude: number, longitude: number, ownerUserId: string, caption: string = "", audioAssessment: Record<string, unknown> | null = null, uploadKey: string | null = null, photoUrls: string[] | null = null): Promise<FeedItemJson>`. `listFeedVideos`, `listUserFeedVideos` and `findFeedVideoByUploadKey` keep their signatures and now return `photoURLs`.

- [ ] **Step 1: Write the failing tests** (append to `photoUpload.test.ts`):

```ts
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

  it("insertFeedVideoWritesThePhotoListInBothStatementsAndNothingForAClip", async () => {
    for (const uploadKey of [null, KEY]) {
      resetFakeNeon();
      respondWith(() => [row({ photo_urls: [U1, U2] })]);
      const item = await insertFeedVideo(DB, U1, 1, 2, OWNER, "", null, uploadKey, [U1, U2]);
      assert.match(flat(queries[0].text), /INSERT INTO feed_videos \([^)]*photo_urls[^)]*\)/);
      assert.match(flat(queries[0].text), /RETURNING [^]*photo_urls/);
      assert.ok(queries[0].values.includes(JSON.stringify([U1, U2])), "the list is one JSON text value");
      assert.deepEqual(item.photoURLs, [U1, U2]);

      resetFakeNeon();
      respondWith(() => [row({ stream_url: CLIP_URL })]);
      const clip = await insertFeedVideo(DB, CLIP_URL, 1, 2, OWNER, "", null, uploadKey);
      assert.ok(
        !queries[0].values.some((value) => typeof value === "string" && value.startsWith("[")),
        "a clip writes no list: the column gets SQL NULL",
      );
      assert.equal(clip.photoURLs, null);
    }
  });
});
```

- [ ] **Step 2: Run it to see it fail.** `npm run test:photo-upload`. Expected: FAIL (`photoURLs` is undefined, the statements do not name `photo_urls`).

- [ ] **Step 3: Implement in `backend/src/db/feed.ts`.** (a) `FeedRow` gets `photo_urls?: unknown`; `FeedItemJson` gets `photoURLs: string[] | null` with a doc comment (the photos of a photo post in display order, `streamURL` is the first, null for a clip). (b) In both statements of `listFeedVideos`, in `listUserFeedVideos` and in `findFeedVideoByUploadKey`, add `v.photo_urls` right after `v.audio_assessment` in the SELECT list. (c) In both INSERT statements of `insertFeedVideo`, add the column `photo_urls` right after `audio_assessment`, the value `${photoUrls === null ? null : JSON.stringify(photoUrls)}::jsonb` right after the audio value (before the upload key in the keyed one), and `, photo_urls` at the end of each `RETURNING`; add the ninth parameter. (d) One helper `photoUrlsOf(row: FeedRow): string[] | null` used by `mapFeedRows` and `mapUploadedRow`: an array with at least one entry is returned after every entry passes `assertHttpsStreamUrl` (a non-string fails it); anything else is null. Both mappers set `photoURLs: photoUrlsOf(row)`.

- [ ] **Step 4: Run to see it pass, and nothing else moved.** `npm run test:photo-upload` (exit 0), then `npm test` from `backend/` (exit 0; the suites that read feed rows are `test:feed`, `test:likes`, `test:follows`, `test:comments`, `test:moderation`, `test:upload-idempotency`; none pins a column list).

- [ ] **Step 5: Commit.**

```bash
git add backend/src/db/feed.ts backend/test/photoUpload.test.ts
git commit -m "feat(backend): feed statements read and write photo_urls" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 4: The photo branch of `POST /v1/videos`

**Files:**
- Modify: `backend/src/routes/upload.ts`
- Test: `backend/test/photoUpload.test.ts` (new `describe`, helpers first)

**Interfaces:**
- Consumes: `parsePhotoFiles` (Task 2), `insertFeedVideo(..., photoUrls)` and `findFeedVideoByUploadKey` and `UploadKeyConflictError` (Task 3 and today's), `parseUploadCoordinates`, `parseUploadCaption`.
- Produces: the contract in Global Constraints. Internal: `async function storePhotoPost(input: { request: Request; env: Env; databaseUrl: string; ownerUserId: string; uploadKey: string | null; formData: FormData }): Promise<Response>` in `upload.ts`.

- [ ] **Step 1: Write the failing tests** (append to `photoUpload.test.ts`: helpers first, then the `describe`):

```ts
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

/** The row an insert answers with: what it was given, echoed. */
function echoOf(query: Query) {
  const list = query.values.find((value) => typeof value === "string" && value.startsWith('["https://'));
  return row({ stream_url: String(query.values[0]), photo_urls: list === undefined ? null : JSON.parse(String(list)) });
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
    const png = new File([Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0)], "p.png", { type: "image/png" });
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
    const parts: Part[] = [...where(), ...photos(10), ["audioAssessment", JSON.stringify({ content: "music" })]];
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
});
```

- [ ] **Step 2: Run it to see it fail.** `npm run test:photo-upload`. Expected: FAIL (a photo request today answers 400 `file is required`).

- [ ] **Step 3: Implement `storePhotoPost` in `backend/src/routes/upload.ts` and call it.** The call is the first statement inside the existing `try` of `handleVideoUpload`, before `parseUploadFile`, and nothing else in the video branch changes: `if (formData.getAll("photo").length > 0) { return await storePhotoPost({ request, env, databaseUrl: env.DATABASE_URL, ownerUserId, uploadKey, formData }); }`. `FeedValidationError` thrown inside it is caught by that `try` and answered 400. The function: (1) `formData.get("file") !== null` throws `FeedValidationError("send a file or photos, not both")`; (2) `parsePhotoFiles(formData.getAll("photo"))`, then `parseUploadCoordinates`, then `parseUploadCaption`; (3) one `crypto.randomUUID()` folder and the keys `photos/<folder>/NN.jpg` (two digits, from 01); (4) write the photos one after another, each as `new Uint8Array(await photo.arrayBuffer())` with `{ httpMetadata: { contentType: "image/jpeg", cacheControl: "public, max-age=31536000, immutable" } }`; if reading or putting a photo throws, delete the keys already written in one best-effort `env.VIDEOS.delete(written)` call (skipped when none), log `console.error("r2 put failed", error)` and answer `jsonError(500, "storage write failed")`, the video branch's text; (5) the public URLs through `publicStreamUrl`, then `insertFeedVideo(databaseUrl, urls[0], latitude, longitude, ownerUserId, caption, null, uploadKey, urls)`; (6) if the insert throws, the same decision tree as the video branch, with "this request's own post" meaning `stored.streamURL === urls[0]` and the cleanup being one `env.VIDEOS.delete(keys)` call (best effort); statuses and texts are the video branch's (`201` for a stored post, `200` for the winner's, `500 database write failed: …` otherwise); a comment above the tree says it mirrors the video branch's and the two stay in step.

- [ ] **Step 4: Run to see it pass, and the video tests untouched.** `npm run test:photo-upload` (exit 0), `npm run test:upload-idempotency` (exit 0, no edit to that file), `npm run typecheck` (no output).

- [ ] **Step 5: Commit.**

```bash
git add backend/src/routes/upload.ts backend/test/photoUpload.test.ts
git commit -m "feat(backend): POST /v1/videos accepts a post of photos" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 5: The delete route removes every photo

**Files:**
- Modify: `backend/src/db/feed.ts` (`deleteFeedVideo`), `backend/src/routes/deleteVideo.ts`
- Test: `backend/test/photoUpload.test.ts` (new `describe`)

**Interfaces:**
- Consumes: `objectKeyFromStreamUrl(streamUrl: string): string | null` (`deleteVideo.ts`).
- Produces: `deleteFeedVideo(databaseUrl: string, videoId: string, ownerUserId: string): Promise<{ streamUrl: string; photoUrls: string[] } | null>` (`photoUrls` is `[]` for a clip).

- [ ] **Step 1: Write the failing tests** (append):

```ts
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
});
```

- [ ] **Step 2: Run it to see it fail.** `npm run test:photo-upload`. Expected: FAIL (the statement returns only `stream_url`; one key is deleted).

- [ ] **Step 3: Implement.** `deleteFeedVideo`: `RETURNING stream_url, photo_urls`; return `null` when no row, else `{ streamUrl, photoUrls }` where `photoUrls` is the column's string entries when it is an array and `[]` otherwise. `handleVideoDelete`: take `{ streamUrl, photoUrls }`; the keys are `objectKeyFromStreamUrl` of the stream URL then of each photo URL, `null`s dropped, duplicates dropped, in that order; when there is at least one key and `env.VIDEOS` exists, one `env.VIDEOS.delete(keys.length === 1 ? keys[0] : keys)` inside the existing try/catch (a failure is logged and the answer is unchanged); the dubbed-audio cleanup and the answers stay as they are.

- [ ] **Step 4: Run to see it pass.** `npm run test:photo-upload` (exit 0), `npm run typecheck` (no output).

- [ ] **Step 5: Commit.**

```bash
git add backend/src/db/feed.ts backend/src/routes/deleteVideo.ts backend/test/photoUpload.test.ts
git commit -m "feat(backend): deleting a post deletes every photo" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Account deletion removes every photo inside the same budget

**Files:**
- Modify: `backend/src/db/accountDeletion.ts`, `backend/src/routes/deleteAccount.ts`
- Test: `backend/test/accountDeletion.test.ts`, `backend/test/accountDeletionDb.test.ts`

**Interfaces:**
- Consumes: `deleteClipObjects(bucket: R2Bucket, streamUrls: string[]): Promise<void>` (`storage/clipObjects.ts`, unchanged: a photo URL plans as one exact key).
- Produces: `ClipForDeletion = { id: string; streamUrl: string; photoUrls: string[] }`; `listClipsForDeletion` selects `id, stream_url, photo_urls`.

- [ ] **Step 1: Edit the tests that fake the clip rows, and add the new ones.**

In `accountDeletion.test.ts`: change `type Clip` to `{ id: string; streamUrl: string; photoUrls?: string[] }`; change the fake's `FROM feed_videos` answer to map `({ id: clip.id, stream_url: clip.streamUrl, photo_urls: clip.photoUrls ?? null })`. In `describe("which objects are removed")` add:

```ts
    it("removes every photo of a photo post by the exact keys its row lists, and leaves the neighbour's photos", async () => {
      const scene = await Scene.create();
      const mine = [1, 2, 3].map((n) => `photos/${uuid(401)}/0${n}.jpg`);
      const neighbour = `photos/${uuid(402)}/01.jpg`;
      scene.clips = [{ id: uuid(101), streamUrl: media(mine[0]), photoUrls: mine.map(media) }];
      scene.putObjects(...mine, neighbour);

      const response = await scene.call();

      assert.equal(response.status, 204);
      assert.deepEqual([...scene.bucket.objects.keys()], [neighbour]);
      const deleteCalls = scene.bucket.calls.filter((call) => call.op === "delete");
      assert.equal(deleteCalls.length, 1, "one batched delete");
      assert.deepEqual(
        [...(deleteCalls[0].arg as string[])].sort(),
        [...mine].sort(),
        "every photo, and the first one (also the stream URL) once",
      );
      const listed = scene.bucket.calls.filter((call) => call.op === "list").map((call) => (call.arg as { prefix: string }).prefix);
      assert.deepEqual(listed, [`translations/${uuid(101)}/`], "only dubbed audio is listed, never a photo folder");
    });
```

In `describe("the cap on clips")`, after the test `at the cap, makes 11 calls and 2 per clip…`, add:

```ts
    const photoKeysOf = (index: number): string[] =>
      Array.from({ length: 10 }, (_, n) => `photos/${uuid(6000 + index)}/${String(n + 1).padStart(2, "0")}.jpg`);

    it("at the cap, photo posts of ten photos cost what plain clips cost", async () => {
      const scene = await Scene.withAccount();
      scene.clips = Array.from({ length: MAX_CLIPS_PER_DELETION }, (_, index) => ({
        id: uuid(1000 + index),
        streamUrl: media(photoKeysOf(index)[0]),
        photoUrls: photoKeysOf(index).map(media),
      }));
      scene.clips.forEach((clip, index) => scene.putObjects(...photoKeysOf(index), `translations/${clip.id}/th/abc.m4a`));
      scene.putVoiceMessages(1);

      const response = await scene.call();

      assert.equal(response.status, 204);
      assert.equal(subrequestsOf(scene), FIXED_CALLS + 2 * MAX_CLIPS_PER_DELETION, "170 photo keys go in the one batched delete");
      assert.deepEqual([...scene.bucket.objects.keys()].filter((objectKey) => objectKey.startsWith("photos/")), []);
    });
```

In `accountDeletionDb.test.ts`: in `reads at most the limit of the person's clips with one statement` change the last expectation to `[{ id: CLIP, streamUrl: "https://api.test/v1/media/videos/a.mp4", photoUrls: [] }]`, and add:

```ts
    it("reads a photo post's photo list in the same statement", async () => {
      const folder = "https://api.test/v1/media/photos/dddddddd-dddd-4ddd-8ddd-dddddddddddd";
      const urls = [`${folder}/01.jpg`, `${folder}/02.jpg`];
      respondWith(() => [{ id: CLIP, stream_url: urls[0], photo_urls: urls }]);

      const clips = await listClipsForDeletion(DATABASE_URL, USER, 16);

      assert.equal(queries.length, 1);
      assert.match(queries[0].text, /SELECT id, stream_url, photo_urls\s+FROM feed_videos/);
      assert.deepEqual(clips, [{ id: CLIP, streamUrl: urls[0], photoUrls: urls }]);
    });
```

- [ ] **Step 2: Run to see them fail.** `cd backend && npm run test:account-deletion`. Expected: FAIL (the DB test expects `photoUrls`; the photo posts leave their photos in the bucket).

- [ ] **Step 3: Implement.** `accountDeletion.ts`: `ClipForDeletion` gains `photoUrls: string[]`; `listClipsForDeletion` selects `id, stream_url, photo_urls` and maps `photoUrls` to the column's string entries when it is an array, else `[]`. `deleteAccount.ts` `runDeletion`: build the URL list as every clip's `streamUrl` then its `photoUrls`, drop duplicates, and pass it to the existing `deleteClipObjects(env.VIDEOS, urls)` call; no other call is added, so `MAX_CLIPS_PER_DELETION` (17) and its comment's arithmetic stand (add one sentence to that comment: a photo post's keys ride in the same batched delete of exact keys).

- [ ] **Step 4: Run to see them pass.** `npm run test:account-deletion` (exit 0; read the test count it prints, it must be higher than before by exactly the three tests added), `npm run typecheck`.

- [ ] **Step 5: Commit.**

```bash
git add backend/src/db/accountDeletion.ts backend/src/routes/deleteAccount.ts backend/test/accountDeletion.test.ts backend/test/accountDeletionDb.test.ts
git commit -m "feat(backend): account deletion removes every photo at no extra cost" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 7: The operator scripts remove every photo

**Files:**
- Modify: `backend/scripts/lib/r2.mjs`, `backend/scripts/lib/purge.mjs`, `backend/scripts/lib/reports.mjs`
- Test: `backend/test/scripts/r2.test.mjs`, `purge.test.mjs`, `reports.test.mjs`

**Interfaces:**
- Produces: `keysToDeleteForRow(streamUrl: string, photoUrls?: string[] | null): string[]`: the keys it returns today for the stream URL, then each photo URL's key (`mediaKeyFromStreamUrl`) that is not already listed; a null, missing or empty list adds nothing; a photo URL outside `/v1/media/` adds nothing.

- [ ] **Step 1: Write the failing tests.**

`r2.test.mjs` (after the other `keysToDeleteForRow` tests; `UUID` is already defined there):

```js
test("keysToDeleteForRow: a photo post is every photo, and the first one once", () => {
  const url = (n) => `https://marauders-api.js6ctz7gtj.workers.dev/v1/media/photos/${UUID}/0${n}.jpg`;
  assert.deepEqual(keysToDeleteForRow(url(1), [url(1), url(2), url(3)]), [1, 2, 3].map((n) => `photos/${UUID}/0${n}.jpg`));
});

test("keysToDeleteForRow: no list, an empty list and a photo outside /v1/media/ add nothing", () => {
  const clip = `https://marauders-api.js6ctz7gtj.workers.dev/v1/media/videos/${UUID}.mp4`;
  for (const photoUrls of [undefined, null, [], ["https://example.com/x.jpg"]]) {
    assert.deepEqual(keysToDeleteForRow(clip, photoUrls), [`videos/${UUID}.mp4`]);
  }
});
```

`purge.test.mjs`: give `fixture` an option `extraRows = []` appended after its three rows (`const rows = [ …the three rows…, ...extraRows ]`), then add:

```js
test("a photo post is purged with every one of its photos", async () => {
  const config = ENVIRONMENTS.staging;
  const folder = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
  const photo = (n) => `${config.url}/v1/media/photos/${folder}/0${n}.jpg`;
  const { input, deletions } = fixture("staging", {
    extraRows: [{ id: "4", stream_url: photo(1), photo_urls: [photo(1), photo(2), photo(3)] }],
  });
  const result = await purgeVideos(input);
  assert.deepEqual(deletions.slice(-3).map((entry) => entry.key), [1, 2, 3].map((n) => `photos/${folder}/0${n}.jpg`));
  assert.equal(result.keys, 202 + 3);
});
```

`reports.test.mjs`: in `world`'s fake database change the `SELECT r.id, r.target_video_id` answer to add `photo_urls: clip?.photo_urls ?? null` after `stream_url: …`; change the clips statement matcher to `text.startsWith("SELECT id, stream_url, photo_urls FROM feed_videos WHERE owner_user_id =")` and its map to `({ id, stream_url, photo_urls }) => ({ id, stream_url, photo_urls: photo_urls ?? null })`. Add (near the `remove` and `ban` tests; `ALICE`, `BOB`, `at`, `banInput`, `ENVIRONMENTS` exist there):

```js
const PHOTO_POST = "99999999-9999-4999-8999-999999999999";
const photoUrlsOf = (config) => [1, 2, 3].map((n) => `${config.url}/v1/media/photos/${PHOTO_POST}/0${n}.jpg`);
const addPhotoPost = (config) => (db) => {
  const urls = photoUrlsOf(config);
  db.clips.push({ id: PHOTO_POST, owner_user_id: ALICE, author_name: "@alice", caption: "", stream_url: urls[0], photo_urls: urls, created_at: at(4) });
  db.reports.push({ id: "8", reporter_user_id: BOB, target_video_id: PHOTO_POST, target_comment_id: null, target_user_id: null, reason: "sexual", note: null, created_at: at(30), dismissed_at: null });
};

test("remove of a photo post tries every one of its photos, each alone, then the row", async () => {
  const w = world("staging", { mutate: addPhotoPost(ENVIRONMENTS.staging) });
  await removeReported({ sql: w.sql, config: w.config, number: "8", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log });
  assert.deepEqual(w.deletions.map((entry) => entry.key), [1, 2, 3].map((n) => `photos/${PHOTO_POST}/0${n}.jpg`));
  assert.ok(!w.db.clips.some((clip) => clip.id === PHOTO_POST));
});

test("ban takes every photo of the account's photo posts with the rest of its objects", async () => {
  const w = world("staging", { mutate: addPhotoPost(ENVIRONMENTS.staging) });
  await banAccount(banInput(w));
  const keys = w.deletions.map((entry) => entry.key);
  for (const n of [1, 2, 3]) assert.ok(keys.includes(`photos/${PHOTO_POST}/0${n}.jpg`), `photo ${n}`);
  assert.equal(keys.length, 1 + 201 + 3 + 1 + 2, "the MP4, the HLS playlist and 200 segments, 3 photos, the avatar and two recordings");
});
```

- [ ] **Step 2: Run to see them fail.** `cd backend && npm run test:scripts`. Expected: FAIL in the three new `r2`/`purge`/`reports` tests (the existing ban test also fails until the clips statement text matches: the fake now expects `photo_urls`).

- [ ] **Step 3: Implement.** `r2.mjs`: extend `keysToDeleteForRow` as in Interfaces (the early `return []` for a stream URL that is not ours must not skip the photo URLs; keep today's HLS expansion exactly). `purge.mjs`: `SELECT id, stream_url, photo_urls FROM feed_videos ORDER BY created_at ASC` and `keysToDeleteForRow(row.stream_url, row.photo_urls)`. `reports.mjs`: add `v.photo_urls` after `v.stream_url` in the `removeReported` report statement and pass `report.photo_urls` as the second argument; in `banAccount` select `id, stream_url, photo_urls` (statement text exactly `SELECT id, stream_url, photo_urls FROM feed_videos WHERE owner_user_id = … ORDER BY created_at ASC`) and use `keysToDeleteForRow(clip.stream_url, clip.photo_urls)`.

- [ ] **Step 4: Run to see them pass.** `npm run test:scripts` (exit 0, `fail 0`).

- [ ] **Step 5: Commit.**

```bash
git add backend/scripts/lib/r2.mjs backend/scripts/lib/purge.mjs backend/scripts/lib/reports.mjs backend/test/scripts/r2.test.mjs backend/test/scripts/purge.test.mjs backend/test/scripts/reports.test.mjs
git commit -m "feat(backend): purge, remove and ban take every photo of a post" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 8: Docs

**Files:**
- Modify: `ARCHITECTURE.md`, `README.md`, `deployment/README.md`, `docs/adr/011-account-deletion.md`

**Interfaces:** none (prose).

- [ ] **Step 1: `ARCHITECTURE.md`.** (a) The `POST /v1/videos` row of the endpoint table: after "multipart `file` (MP4/MOV, ≤ 100 MB)" add "**or** `photo` once to ten times (JPEG only, each ≤ 8 MB and ≤ 40 MB in all, in display order; `file` together with `photo` is **400**)", and at the end of the row: "A photo post is one row with `photo_urls` (migration 028) and `stream_url` = the first photo; the answer's `item.photoURLs` lists them in order, `null` for a clip." (b) In *Backend — video on write and read → Upload*, after the numbered list and before the sentence that starts "`feed_videos.id` (row UUID)", add a paragraph **Photo posts**: every photo is checked first (count, size, the JPEG signature `FF D8 FF`) and nothing is stored when one is refused; photos are written one after another under `photos/<folder uuid>/NN.jpg` and the one row is inserted with the keyed insert's decision tree as for a clip, except that a cleanup deletes all of the post's photos in one call; removal (the delete route, account deletion, `reports remove`, `reports ban`, `db:purge`) works from the exact keys the row lists. (c) *Media GET → Keys*: add `photos/{folder-uuid}/NN.jpg` (`01` to `10`). (d) *Operational scripts*: in the `db:purge` and `reports` rows add "(a photo post's photos too)". (e) *Data model*: change "`001`…`027`" to "`001`…`028`"; in the `feed_videos` row add "`photo_urls jsonb`, nullable (028): the URLs of a photo post's photos in display order (`CHECK`: an array of 1 to 10), NULL for a clip, `stream_url` holds the first"; in the sentence that starts "R2 (`marauders-videos`) holds" add `photos/` to the prefixes it lists, and add `photos/{folder-uuid}/NN.jpg` to the key list in *Media GET*. (f) *Tests*: add `test:photo-upload` to the backend list and to the scripts row of the operational table.

- [ ] **Step 2: `README.md`.** In the tests table add a row after the `test:ready-for-sex` one (Thai, like its neighbours): `| Backend photo posts | \`npm run test:photo-upload\` | ใน \`backend/\` ใช้ \`node:test\` + fake ของ Neon driver และ fake ของ R2 (N เทสต์) ตรวจ \`POST /v1/videos\` แบบรูป (JPEG 1–10 รูป ไม่เกิน 8 MB ต่อรูปและ 40 MB ต่อโพสต์ ตรวจจากไบต์แรกของไฟล์ เก็บทีละรูป ล้มกลางทางแล้วลบที่เขียนไปแล้ว replay ด้วย \`Idempotency-Key\`) \`photoURLs\` ในทุก statement ของฟีด การเสิร์ฟ \`photos/…\` ที่ \`/v1/media/\` และการลบรูปทุกรูปตอนลบโพสต์ |`, with `N` the count `npm run test:photo-upload` prints.

- [ ] **Step 3: `deployment/README.md`.** After the paragraph that starts `**ก่อน deploy Worker ที่รับ \`Idempotency-Key\` ต้องรัน migration \`023\` ก่อนเสมอ:**` add one in the same style: `**ก่อน deploy Worker ที่รับรูป (\`photo\`) ต้องรัน migration \`028\` ก่อนเสมอ:** ทุก statement ของฟีดอ่านคอลัมน์ \`photo_urls\` ถ้ายังไม่มีคอลัมน์ ฟีดจะตอบ 500 (\`deploy:<env>\` รัน migration ก่อน deploy ให้อยู่แล้ว) migration นี้แค่เพิ่มคอลัมน์ที่ว่างได้และรันซ้ำได้ และยังไม่มีแอปที่ส่งรูป จึงไม่มีใครเห็นอะไรเปลี่ยนจนกว่าจะมี build ที่อัปโหลดรูปได้`.

- [ ] **Step 4: `docs/adr/011-account-deletion.md`.** (a) In the bullet that begins "**R2 by prefix, but only for a clean key.**" append: "A photo post (migration 028) is not deleted by prefix: its row lists its photos in `feed_videos.photo_urls`, the clips statement reads them with `stream_url`, and their keys join the one batched delete of exact keys." (b) In the *Evidence* bullet "**Subrequests and the cap:**" append: "A photo post adds no call: its photo keys ride in the same batched delete of exact keys (at most 1,000 a call, so 17 posts of 10 photos are 170 keys and one call). A folder listing and delete would have cost 2 calls more for each photo post and passed the budget at 17 clips of which 3 are photo posts (45 + 6 = 51); `test/accountDeletion.test.ts` holds the photo case at `FIXED_CALLS + 2 * MAX_CLIPS_PER_DELETION`."

- [ ] **Step 5: Check.** `grep -n "001…027" ARCHITECTURE.md` prints nothing; `grep -c "photo_urls" ARCHITECTURE.md` is at least 3; `git diff --stat` lists only the four files.

- [ ] **Step 6: Commit.**

```bash
git add ARCHITECTURE.md README.md deployment/README.md docs/adr/011-account-deletion.md
git commit -m "docs: photo posts on the Worker (migration 028, photos/ keys, removal by exact keys)" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 9: The round's proof

**Files:** none changed.

- [ ] **Step 1: Everything, once.** `cd backend && npm test`. Expected: exit 0. Read each suite's own count line; `typecheck`, `test:scripts` and every `test:*` ran, and `test:photo-upload` is in the chain.

- [ ] **Step 2: The tree is what the round says.** `git status --short` lists nothing but untracked `.superpowers/` (when the round was committed task by task) and `git log --oneline` shows the eight commits above.

- [ ] **Step 3 (the owner's yes first: it downloads a package into the scratchpad): prove migration 028 on PostgreSQL, nothing committed.** As ADR-011 did, with PGlite in a scratch directory: apply every `backend/sql/*.sql` except `004` in name order, run `028` a second time (it must succeed and leave exactly one `feed_videos_photo_urls_check`), then show that inserts behave: SQL NULL and `'["https://a"]'::jsonb` are accepted; `'[]'`, `'{}'`, `'"x"'`, `'null'::jsonb` (the JSON text `null`, which is why a clip must be written with SQL NULL) and an array of 11 entries are refused with SQLSTATE 23514. Put the result in the round's report.

- [ ] **Step 4: Hand over.** Say what is ready, that nothing is merged, pushed, migrated or deployed, and the order for when he says go: `npm run deploy:production -- --confirm production` (its migration step runs 028 before `wrangler deploy`, and it asks its own phrase), then round 2 and 3's builds. Rollback of the Worker is `wrangler rollback` to the version the deploy prints; migration 028 only adds a nullable column and is harmless to leave.
