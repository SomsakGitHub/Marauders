import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, it } from "node:test";

import { exportPKCS8, generateKeyPair, SignJWT } from "jose";

import worker from "../src/index";
import { insertFeedVideo } from "../src/db/feed";
import { resetApnsProviderTokenCache } from "../src/push/apns";
import { authorRelations, handleFollowChange } from "../src/routes/follows";
import { queries, resetFakeNeon, respondWith } from "./fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret.
const JWT_SECRET = "follows-test-signing-secret-0123456789abcdef";
const VIEWER = "11111111-1111-4111-8111-111111111111";
const ALICE = "22222222-2222-4222-8222-222222222222";
const VIDEO = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const OTHER_VIDEO = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

const env = { DATABASE_URL: "postgres://fake.invalid/test", JWT_SIGNING_SECRET: JWT_SECRET } as never;

async function tokenFor(userId: string): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(JWT_SECRET));
}

async function call(method: string, path: string, token: string | null = null): Promise<Response> {
  const headers: Record<string, string> = token ? { Authorization: `Bearer ${token}` } : {};
  return worker.fetch(new Request(`https://api.test${path}`, { method, headers }), env);
}

type Script = {
  followRow?: { target_id: string | null; follower_count: number; viewer_following_count: number; new_follow?: number } | null;
  changeError?: Error;
  accountRows?: unknown[];
  meRows?: unknown[];
  feedRows?: unknown[];
  likedRows?: unknown[];
  relationRows?: unknown[];
  rateCount?: number;
  /** What the follow push's claim statement answers: the followed account's phones, each with the follower's handle. */
  claimRows?: unknown[];
  claimError?: Error;
};

/** Answers each statement the routes run, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    // The two statements of the follow push (src/push/followPush.ts): the claim names follow_push_log, the removal of a dead
    // phone deletes from push_devices.
    if (/follow_push_log/.test(query.text)) {
      if (s.claimError) throw s.claimError;
      return s.claimRows ?? [];
    }
    if (/DELETE FROM push_devices/.test(query.text)) return [];
    if (/INSERT INTO user_follows|DELETE FROM user_follows/.test(query.text)) {
      if (s.changeError) throw s.changeError;
      return s.followRow === null ? [] : [s.followRow ?? { target_id: ALICE, follower_count: 1, viewer_following_count: 1 }];
    }
    if (/AS posted_by_viewer/.test(query.text)) return s.relationRows ?? [];
    if (/FROM video_likes WHERE user_id/.test(query.text)) return s.likedRows ?? [];
    if (/WHERE u\.handle = \?/.test(query.text)) return s.accountRows ?? [];
    if (/WHERE u\.id = \?::uuid/.test(query.text)) return s.meRows ?? [];
    if (/FROM feed_videos v/.test(query.text)) return s.feedRows ?? [];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

function statement(pattern: RegExp) {
  return queries.find((query) => pattern.test(query.text));
}

const folded = (text: string) => text.replace(/\s+/g, " ");

function databaseError(code: string, constraint?: string): Error {
  return Object.assign(new Error(`database failure ${code} secret-detail`), { code, constraint });
}

function feedRow(id: string) {
  return {
    id, stream_url: "https://media.test/clip.m3u8", latitude: null, longitude: null, country: "TH",
    author_name: "@alice", avatar_url: null, caption: null, audio_assessment: null, like_count: 0, comment_count: 0,
  };
}

function accountRow(overrides: Record<string, unknown> = {}) {
  return {
    id: ALICE, handle: "@alice", country: "TH", avatar_url: null, video_count: 1,
    follower_count: 3, following_count: 5, followed_by_viewer: false, ...overrides,
  };
}

describe("PUT and DELETE /v1/users/:handle/follow", () => {
  beforeEach(() => resetFakeNeon());

  it("follows an account and answers the server's counts", async () => {
    script({ followRow: { target_id: ALICE, follower_count: 4, viewer_following_count: 9 } });
    const res = await call("PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), { following: true, followerCount: 4, viewerFollowingCount: 9 });
    const insert = statement(/INSERT INTO user_follows/);
    assert.ok(insert, "a follow inserts a row");
    assert.match(insert.text, /ON CONFLICT \(follower_user_id, followed_user_id\) DO NOTHING/);
    assert.ok(insert.values.includes(VIEWER) && insert.values.includes("@alice"));
    // The viewer's own handle writes nothing.
    assert.match(folded(insert.text), /FROM target WHERE id <> \?::uuid/);
    // A repeated follow inserts nothing and must not count twice: the CTE adds only what it inserted.
    assert.equal(folded(insert.text).match(/\+ \(SELECT count\(\*\) FROM changed\)/g)?.length, 2);
  });

  it("stops following and answers the counts without the row", async () => {
    script({ followRow: { target_id: ALICE, follower_count: 2, viewer_following_count: 0 } });
    const res = await call("DELETE", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { following: false, followerCount: 2, viewerFollowingCount: 0 });
    const removal = statement(/DELETE FROM user_follows/);
    assert.ok(removal, "an unfollow deletes the viewer's row");
    assert.match(folded(removal.text), /WHERE follower_user_id = \?::uuid AND followed_user_id = \(SELECT id FROM target\)/);
    assert.ok(removal.values.includes(VIEWER));
    assert.equal(folded(removal.text).match(/- \(SELECT count\(\*\) FROM changed\)/g)?.length, 2);
    assert.equal(statement(/INSERT INTO user_follows/), undefined);
  });

  it("finds the account by its handle whatever the case, with or without the @", async () => {
    for (const path of ["/v1/users/%40Alice/follow", "/v1/users/ALICE/follow", "/v1/users/@alice/follow"]) {
      resetFakeNeon();
      script();
      assert.equal((await call("PUT", path, await tokenFor(VIEWER))).status, 200, path);
      assert.ok(statement(/INSERT INTO user_follows/)?.values.includes("@alice"), path);
    }
  });

  it("needs a signed-in viewer", async () => {
    script();
    for (const method of ["PUT", "DELETE"]) {
      assert.equal((await call(method, "/v1/users/@alice/follow")).status, 401, method);
    }
    assert.equal((await call("PUT", "/v1/users/@alice/follow", "not-a-token")).status, 401);
    assert.equal(queries.length, 0);
  });

  it("answers 404 for an account that is not there", async () => {
    script({ followRow: { target_id: null, follower_count: 0, viewer_following_count: 2 } });
    assert.equal((await call("PUT", "/v1/users/@nobody/follow", await tokenFor(VIEWER))).status, 404);
    script({ followRow: null });
    assert.equal((await call("DELETE", "/v1/users/@nobody/follow", await tokenFor(VIEWER))).status, 404);
    script({ changeError: databaseError("23503", "user_follows_followed_user_id_fkey") });
    const res = await call("PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
  });

  it("answers 401 when the token outlived its account", async () => {
    script({ changeError: databaseError("23503", "user_follows_follower_user_id_fkey") });
    const res = await call("PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "account not found" });
  });

  it("refuses to follow or unfollow the viewer themself", async () => {
    for (const method of ["PUT", "DELETE"]) {
      script({ followRow: { target_id: VIEWER.toUpperCase(), follower_count: 0, viewer_following_count: 0 } });
      const res = await call(method, "/v1/users/@me_myself/follow", await tokenFor(VIEWER));
      assert.equal(res.status, 422, method);
      assert.deepEqual(await res.json(), { error: "cannot follow yourself" });
    }
  });

  it("hides the database's message on other failures", async (t) => {
    t.mock.method(console, "error", () => {});
    script({ changeError: databaseError("57P01") });
    const res = await call("PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 500);
    assert.doesNotMatch(await res.text(), /secret-detail/);
  });

  it("refuses a handle that cannot be one", async () => {
    script();
    const token = await tokenFor(VIEWER);
    for (const path of ["/v1/users/al%20ice/follow", "/v1/users/@me/follow", "/v1/users/%E0%A4%A/follow", `/v1/users/${"a".repeat(64)}/follow`]) {
      const res = await call("PUT", path, token);
      assert.equal(res.status, 400, path);
    }
    assert.equal(statement(/user_follows/), undefined, "nothing may be written");
  });

  it("is not a follow for any other verb", async () => {
    script();
    const token = await tokenFor(VIEWER);
    for (const method of ["POST", "PATCH"]) {
      assert.equal((await call(method, "/v1/users/@alice/follow", token)).status, 405, method);
    }
    // A GET is a profile lookup, and "@alice/follow" is no handle.
    assert.equal((await call("GET", "/v1/users/@alice/follow", token)).status, 400);
    assert.equal(queries.length, 0, "nothing may reach the database");
  });

  it("limits follows per viewer", async () => {
    script({ rateCount: 31 });
    const res = await call("PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 429);
    assert.ok(res.headers.get("retry-after"));
    assert.equal(statement(/INSERT INTO user_follows/), undefined);
    assert.ok(statement(/rate_limit_counters/)?.values.includes(`follow:${VIEWER}`));
  });

  it("answers 503 and asks nothing when the database is not configured", async () => {
    script();
    const res = await handleFollowChange({} as never, "@alice", VIEWER, true);
    assert.equal(res.status, 503);
    assert.equal(queries.length, 0);
  });
});

describe("GET /v1/users/:handle follow fields", () => {
  beforeEach(() => resetFakeNeon());

  it("counts the account's followers and follows for a guest, who follows nobody", async () => {
    script({ accountRows: [accountRow()], feedRows: [feedRow(VIDEO)] });
    const res = await call("GET", "/v1/users/@alice");
    assert.equal(res.status, 200);
    const body = (await res.json()) as Record<string, unknown> & { videos: Record<string, unknown>[] };
    assert.deepEqual(
      { followerCount: body.followerCount, followingCount: body.followingCount, followedByViewer: body.followedByViewer, isViewer: body.isViewer },
      { followerCount: 3, followingCount: 5, followedByViewer: false, isViewer: false },
    );
    assert.deepEqual(body.videos.map(video => [video.postedByViewer, video.authorFollowedByViewer]), [[false, false]]);
    const lookup = statement(/WHERE u\.handle = \?/);
    assert.match(folded(lookup!.text), /\(SELECT count\(\*\) FROM user_follows f WHERE f\.followed_user_id = u\.id\)::int AS follower_count/);
    assert.match(folded(lookup!.text), /\(SELECT count\(\*\) FROM user_follows f WHERE f\.follower_user_id = u\.id\)::int AS following_count/);
    // The viewer is bound for each of the two follow lookups and again in each direction of the block test.
    assert.deepEqual(lookup!.values, [null, null, "@alice", null, null], "a guest is asked about as nobody");
  });

  it("tells a signed-in viewer whether they follow the account", async () => {
    script({ accountRows: [accountRow({ followed_by_viewer: true })], feedRows: [feedRow(VIDEO)] });
    const res = await call("GET", "/v1/users/@alice", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    const body = (await res.json()) as Record<string, unknown> & { videos: Record<string, unknown>[] };
    assert.equal(body.followedByViewer, true);
    assert.equal(body.isViewer, false);
    assert.deepEqual(body.videos.map(video => [video.postedByViewer, video.authorFollowedByViewer]), [[false, true]]);
    assert.deepEqual(statement(/WHERE u\.handle = \?/)?.values, [VIEWER, VIEWER, "@alice", VIEWER, VIEWER]);
  });

  it("tells a viewer when the profile is their own, whatever the case of the ids", async () => {
    script({ accountRows: [accountRow({ id: VIEWER.toUpperCase() })], feedRows: [feedRow(VIDEO)] });
    const res = await call("GET", "/v1/users/@alice", await tokenFor(VIEWER));
    const body = (await res.json()) as Record<string, unknown> & { videos: Record<string, unknown>[] };
    assert.equal(body.isViewer, true);
    assert.deepEqual(body.videos.map(video => video.postedByViewer), [true]);
  });

  it("refuses a session that is supplied but not valid instead of answering as a guest", async () => {
    script({ accountRows: [accountRow()] });
    const res = await call("GET", "/v1/users/@alice", "not-a-token");
    assert.equal(res.status, 401);
    assert.equal(queries.length, 0);
  });

  it("refuses a handle whose escapes do not decode", async () => {
    script();
    assert.equal((await call("GET", "/v1/users/%E0%A4%A")).status, 400);
    assert.equal(queries.length, 0);
  });

  it("reads counts the database sends as text as numbers", async () => {
    script({ accountRows: [accountRow({ follower_count: "12", following_count: "0" })], feedRows: [] });
    const body = (await (await call("GET", "/v1/users/@alice")).json()) as Record<string, unknown>;
    assert.deepEqual([body.followerCount, body.followingCount], [12, 0]);
  });
});

describe("GET /v1/users/me follow fields", () => {
  beforeEach(() => resetFakeNeon());

  it("counts the viewer's followers and follows, and marks their clips as theirs", async () => {
    script({
      meRows: [{
        id: VIEWER, handle: "@viewer", country: "TH", avatar_url: null, latitude: null, longitude: null,
        location_updated_at: null, video_count: 1, follower_count: 7, following_count: 2,
      }],
      feedRows: [feedRow(VIDEO)],
    });
    const res = await call("GET", "/v1/users/me", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    const body = (await res.json()) as Record<string, unknown> & { videos: Record<string, unknown>[] };
    assert.deepEqual([body.followerCount, body.followingCount], [7, 2]);
    assert.deepEqual(body.videos.map(video => video.postedByViewer), [true]);
    const lookup = statement(/WHERE u\.id = \?::uuid/);
    assert.match(folded(lookup!.text), /FROM user_follows f WHERE f\.followed_user_id = u\.id\)::int AS follower_count/);
    assert.match(folded(lookup!.text), /FROM user_follows f WHERE f\.follower_user_id = u\.id\)::int AS following_count/);
  });
});

describe("GET /v1/feed follow fields", () => {
  beforeEach(() => resetFakeNeon());

  it("tells the signed-in viewer which clips they posted and whose authors they follow", async () => {
    script({
      feedRows: [feedRow(VIDEO), feedRow(OTHER_VIDEO)],
      relationRows: [
        { video_id: VIDEO.toUpperCase(), posted_by_viewer: false, author_followed: true },
        { video_id: OTHER_VIDEO, posted_by_viewer: true, author_followed: false },
      ],
    });
    const res = await call("GET", "/v1/feed?limit=2", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    const items = ((await res.json()) as { items: Record<string, unknown>[] }).items;
    assert.deepEqual(items.map(({ id, postedByViewer, authorFollowedByViewer }) => ({ id, postedByViewer, authorFollowedByViewer })), [
      { id: VIDEO, postedByViewer: false, authorFollowedByViewer: true },
      { id: OTHER_VIDEO, postedByViewer: true, authorFollowedByViewer: false },
    ]);
    const relations = statement(/AS posted_by_viewer/);
    assert.deepEqual(relations?.values, [VIEWER, VIEWER, [VIDEO, OTHER_VIDEO]]);
    // The feed query knows the viewer only to hide what they blocked or reported (test/moderation/feedAndProfile.test.ts);
    // what each author is to them is the query above.
    assert.ok(statement(/FROM feed_videos v\s+LEFT JOIN/)?.values.includes(VIEWER));
  });

  it("leaves a clip the lookup did not answer for as neither", async () => {
    script({ feedRows: [feedRow(VIDEO)], relationRows: [] });
    const items = ((await (await call("GET", "/v1/feed?limit=2", await tokenFor(VIEWER))).json()) as { items: Record<string, unknown>[] }).items;
    assert.deepEqual(items.map(item => [item.postedByViewer, item.authorFollowedByViewer]), [[false, false]]);
  });

  it("asks nothing about follows for a guest", async () => {
    script({ feedRows: [feedRow(VIDEO)] });
    const items = ((await (await call("GET", "/v1/feed?limit=2")).json()) as { items: Record<string, unknown>[] }).items;
    assert.deepEqual(items.map(item => [item.postedByViewer, item.authorFollowedByViewer]), [[false, false]]);
    assert.equal(statement(/AS posted_by_viewer/), undefined);
  });

  it("asks nothing about follows when a signed-in viewer's feed is empty", async () => {
    script({ feedRows: [] });
    assert.equal((await call("GET", "/v1/feed?limit=2", await tokenFor(VIEWER))).status, 200);
    assert.equal(statement(/AS posted_by_viewer/), undefined);
  });

  it("asks the same of the map", async () => {
    script({ feedRows: [feedRow(VIDEO)], relationRows: [{ video_id: VIDEO, posted_by_viewer: false, author_followed: true }] });
    const items = ((await (await call("GET", "/v1/map/clips?limit=2", await tokenFor(VIEWER))).json()) as { items: Record<string, unknown>[] }).items;
    assert.deepEqual(items.map(item => item.authorFollowedByViewer), [true]);
  });
});

describe("author relations", () => {
  beforeEach(() => resetFakeNeon());

  it("leave a clip without an owner unfollowable, so the app offers no \"+\" for it", async () => {
    respondWith(() => [{ video_id: VIDEO, posted_by_viewer: null, author_followed: null }]);
    const relations = await authorRelations("postgres://fake.invalid/test", VIEWER, [VIDEO]);
    assert.deepEqual(relations.get(VIDEO), { postedByViewer: false, authorFollowedByViewer: null });
    assert.match(folded(queries[0].text), /COALESCE\(v\.owner_user_id = \?::uuid, false\) AS posted_by_viewer/);
    assert.match(folded(queries[0].text), /CASE WHEN v\.owner_user_id IS NULL THEN NULL ELSE EXISTS/);
    assert.match(folded(queries[0].text), /f\.follower_user_id = \?::uuid AND f\.followed_user_id = v\.owner_user_id\) END AS author_followed/);
  });

  it("send that null on in the feed", async () => {
    script({ feedRows: [feedRow(VIDEO)], relationRows: [{ video_id: VIDEO, posted_by_viewer: false, author_followed: null }] });
    const items = ((await (await call("GET", "/v1/feed?limit=2", await tokenFor(VIEWER))).json()) as { items: Record<string, unknown>[] }).items;
    assert.deepEqual(items.map(item => [item.postedByViewer, item.authorFollowedByViewer]), [[false, null]]);
  });

  it("start a new upload as the uploader's own", async () => {
    respondWith(() => [{
      id: VIDEO, stream_url: "https://media.test/clip.mp4", latitude: 1, longitude: 2,
      author_name: "@viewer", avatar_url: null, caption: "", audio_assessment: null,
    }]);
    const item = await insertFeedVideo("postgres://fake.invalid/test", "https://media.test/clip.mp4", 1, 2, VIEWER);
    assert.deepEqual([item.postedByViewer, item.authorFollowedByViewer], [true, false]);
  });
});

// The push to the followed person (src/push/followPush.ts, scheduled by handleFollowChange with ctx.waitUntil once the answer is
// built). The route cannot be handed a fetch, so Apple is the global fetch, replaced for each test of this block and put back
// after it; no test here reaches the network. The key of the APNs secrets is generated for the run.

const PUSH_TOKEN = "0f1e2d3c4b5a69788796a5b4c3d2e1f0".repeat(2);
/** The follower's handle as the claim statement returns it: the viewer's own, and not the `@alice` that the path names. */
const FOLLOWER_HANDLE = "@viewer";
const SANDBOX_URL = `https://api.sandbox.push.apple.com/3/device/${PUSH_TOKEN}`;
/** The alert of the design for FOLLOWER_HANDLE, byte for byte. */
const FOLLOW_ALERT =
  '{"aps":{"alert":{"loc-key":"push.follow.body","loc-args":["@viewer"]},"sound":"default","thread-id":"follows"},"handle":"@viewer"}';
/** What the follow statement answers for a follow that is new: the one row `changed` holds. */
const NEW_FOLLOW_ROW = { target_id: ALICE, follower_count: 4, viewer_following_count: 9, new_follow: 1 };
const NEW_FOLLOW_BODY = { following: true, followerCount: 4, viewerFollowingCount: 9 };

const pushKey = generateKeyPair("ES256", { extractable: true }).then(({ privateKey }) => exportPKCS8(privateKey));

/** The Worker's environment with the APNs secrets of the key made for this run; `without` names one secret to leave out. */
async function pushEnv(without?: string): Promise<never> {
  const environment: Record<string, unknown> = {
    DATABASE_URL: "postgres://fake.invalid/test",
    JWT_SIGNING_SECRET: JWT_SECRET,
    APNS_TEAM_ID: "TEAM123456",
    APNS_KEY_ID: "KEY1234567",
    APNS_PRIVATE_KEY: await pushKey,
    APPLE_CLIENT_ID: "com.example.marauders.test",
  };
  if (without !== undefined) delete environment[without];
  return environment as never;
}

/** What Cloudflare hands the Worker: waitUntil keeps the promise it is given, as the test's way to wait for the push. */
function recordingContext() {
  const promises: Promise<unknown>[] = [];
  const context = {
    waitUntil(promise: Promise<unknown>) {
      promises.push(promise);
    },
    passThroughOnException() {},
  } as unknown as ExecutionContext;
  return { context, promises };
}

async function callWith(
  runtimeEnv: never,
  context: ExecutionContext,
  method: string,
  path: string,
  token: string | null,
): Promise<Response> {
  const headers: Record<string, string> = token ? { Authorization: `Bearer ${token}` } : {};
  return worker.fetch(new Request(`https://api.test${path}`, { method, headers }), runtimeEnv, context);
}

type ApnsRequest = { url: string; headers: Record<string, string>; body: unknown };

/**
 * Apple's push service as the route can reach it: the global fetch. It records every request and answers what `answerWith` says
 * (200 at first). When `gated`, no answer is given until `release()`, so the test can look at the follow's answer while the push
 * is still waiting for Apple.
 */
function fakeApns({ gated = false }: { gated?: boolean } = {}) {
  const calls: ApnsRequest[] = [];
  let open: (() => void) | undefined;
  const gate = gated ? new Promise<void>((resolve) => (open = resolve)) : Promise.resolve();
  let answer: () => Response = () => new Response(null, { status: 200 });
  const fetchImpl = (async (input: string | URL | Request, init?: RequestInit) => {
    calls.push({
      url: String(input),
      headers: Object.fromEntries(new Headers(init?.headers).entries()),
      body: init?.body,
    });
    await gate;
    return answer();
  }) as typeof fetch;
  return {
    calls,
    fetchImpl,
    release: () => open?.(),
    answerWith(next: () => Response) {
      answer = next;
    },
  };
}

/** The claim statement's answer: one phone of the followed account, with the follower's handle. */
const claimRow = (environment = "sandbox") => ({ device_token: PUSH_TOKEN, environment, follower_handle: FOLLOWER_HANDLE });

const PENDING = Symbol("pending");
/** Whether a promise has not settled yet, found without waiting for it. */
const isPending = async (promise: Promise<unknown>) => (await Promise.race([promise, Promise.resolve(PENDING)])) === PENDING;

const statementsMatching = (pattern: RegExp) => queries.filter((query) => pattern.test(query.text));

describe("PUT /v1/users/:handle/follow: the push to the followed person", () => {
  const globals = globalThis as unknown as { fetch: typeof fetch };
  const realFetch = globals.fetch;

  // Every line the code writes to the console is kept for the test. Whatever a test is about, none may hold a device token, the
  // key, a provider token or the follower's handle: the check runs after each of them.
  const levels = ["log", "info", "warn", "error", "debug"] as const;
  const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<
    (typeof levels)[number],
    typeof console.log
  >;
  const logged: string[] = [];
  const seenProviderTokens: string[] = [];
  let apns = fakeApns();

  /** Puts a new fake of Apple in place of the global fetch for the rest of the test. */
  function useApns(options?: { gated?: boolean }) {
    apns = fakeApns(options);
    const recorded = apns.fetchImpl;
    globals.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
      const authorization = new Headers(init?.headers).get("authorization");
      if (authorization?.startsWith("bearer ")) seenProviderTokens.push(authorization.slice("bearer ".length));
      return recorded(input, init);
    }) as typeof fetch;
    return apns;
  }

  beforeEach(() => {
    resetFakeNeon();
    resetApnsProviderTokenCache();
    logged.length = 0;
    seenProviderTokens.length = 0;
    useApns();
    for (const level of levels) {
      console[level] = (...args: unknown[]) => void logged.push(`${level}: ${args.map(String).join(" ")}`);
    }
  });

  /** The device token (and any 16 characters of it), any 40 characters of the key, a provider token and the follower's handle. */
  async function assertNothingSecretWasLogged(): Promise<void> {
    const keyBody = (await pushKey)
      .split("\n")
      .filter((line) => line !== "" && !line.startsWith("-----"))
      .join("");
    const secrets: Array<[string, string]> = [
      ["the follower's handle", FOLLOWER_HANDLE.slice(1)],
      ["a device token", PUSH_TOKEN],
    ];
    for (let start = 0; start + 16 <= PUSH_TOKEN.length; start += 1) {
      secrets.push(["a piece of a device token", PUSH_TOKEN.slice(start, start + 16)]);
    }
    for (let start = 0; start + 40 <= keyBody.length; start += 1) {
      secrets.push(["a piece of the key", keyBody.slice(start, start + 40)]);
    }
    for (const token of seenProviderTokens) {
      secrets.push(["the provider token", token]);
      for (const part of token.split(".")) secrets.push(["a part of the provider token", part]);
    }
    for (const line of logged) {
      for (const [what, text] of secrets) assert.ok(!line.includes(text), `a log line holds ${what}`);
    }
  }

  afterEach(async () => {
    for (const level of levels) console[level] = realConsole[level];
    globals.fetch = realFetch;
    await assertNothingSecretWasLogged();
  });

  it("a new follow schedules one push after the answer, and the answer does not wait for Apple", { timeout: 15_000 }, async () => {
    const apple = useApns({ gated: true });
    script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow()] });
    const { context, promises } = recordingContext();

    // The answer arrives although Apple has not answered: the gate stays shut until the assertions below were made.
    const res = await callWith(await pushEnv(), context, "PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), NEW_FOLLOW_BODY, "the body is the follow's own: nothing of the push is in it");
    assert.equal(promises.length, 1, "waitUntil is called once");
    assert.equal(await isPending(promises[0]), true, "the push is still waiting for Apple when the answer is given");

    apple.release();
    assert.equal(await promises[0], undefined, "the push resolves to nothing");
    assert.equal(apple.calls.length, 1);
    assert.equal(apple.calls[0].url, SANDBOX_URL);
    assert.equal(apple.calls[0].body, FOLLOW_ALERT);
    assert.equal(apple.calls[0].headers["apns-topic"], "com.example.marauders.test");
    // The claim names the viewer as the follower and the row's target as the followed account, and runs after the follow.
    const claims = statementsMatching(/follow_push_log/);
    assert.equal(claims.length, 1);
    assert.deepEqual(claims[0].values, [VIEWER, ALICE, ALICE]);
    assert.ok(queries.indexOf(claims[0]) > queries.findIndex((query) => /INSERT INTO user_follows/.test(query.text)));
    assert.deepEqual(statementsMatching(/DELETE FROM push_devices/), [], "a phone Apple took stays");
    // The one line of a push that went well: which Apple host took it, and nothing else.
    assert.deepEqual(logged, ["info: apns sent sandbox"]);
  });

  it("the push goes to the phone of the environment the claim returned", async () => {
    script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow("production")] });
    const { context, promises } = recordingContext();
    const res = await callWith(await pushEnv(), context, "PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    await Promise.all(promises);
    assert.deepEqual(apns.calls.map((call) => call.url), [`https://api.push.apple.com/3/device/${PUSH_TOKEN}`]);
  });

  const row = { target_id: ALICE, follower_count: 1, viewer_following_count: 1 };
  const noPush: Array<{
    name: string;
    status: number;
    script: Script;
    method?: string;
    path?: string;
    session?: false;
  }> = [
    { name: "a repeat follow, whose statement inserted nothing", status: 200, script: { followRow: { ...row, new_follow: 0 } } },
    { name: "a follow whose row has no new_follow", status: 200, script: { followRow: row } },
    { name: "a follow whose row says new_follow is null", status: 200, script: { followRow: { ...row, new_follow: null as never } } },
    { name: "an unfollow, even when its row says a follow is new", status: 200, method: "DELETE", script: { followRow: { ...row, new_follow: 1 } } },
    { name: "a follow of oneself", status: 422, script: { followRow: { ...row, target_id: VIEWER, new_follow: 1 } } },
    {
      name: "a target that is missing or blocked, whose row has no id",
      status: 404,
      script: { followRow: { target_id: null, follower_count: 0, viewer_following_count: 2, new_follow: 1 } },
    },
    { name: "a target whose statement returned no row", status: 404, script: { followRow: null } },
    { name: "a handle that cannot be one", status: 400, path: "/v1/users/al%20ice/follow", script: { followRow: { ...row, new_follow: 1 } } },
    { name: "a statement that failed", status: 500, script: { changeError: databaseError("57P01") } },
    {
      name: "a session whose account is gone (foreign key)",
      status: 401,
      script: { changeError: databaseError("23503", "user_follows_follower_user_id_fkey") },
    },
    {
      name: "a target removed in between (foreign key)",
      status: 404,
      script: { changeError: databaseError("23503", "user_follows_followed_user_id_fkey") },
    },
    { name: "a rate-limited call", status: 429, script: { rateCount: 31, followRow: { ...row, new_follow: 1 } } },
    { name: "no session", status: 401, session: false, script: { followRow: { ...row, new_follow: 1 } } },
  ];
  for (const scenario of noPush) {
    it(`schedules no push for ${scenario.name}`, async () => {
      // Phones are on offer, so that a push scheduled by mistake would have somewhere to go.
      script({ claimRows: [claimRow()], ...scenario.script });
      const { context, promises } = recordingContext();
      const token = scenario.session === false ? null : await tokenFor(VIEWER);
      const res = await callWith(
        await pushEnv(),
        context,
        scenario.method ?? "PUT",
        scenario.path ?? "/v1/users/@alice/follow",
        token,
      );

      assert.equal(res.status, scenario.status);
      assert.equal(promises.length, 0, "waitUntil is never called");
      assert.deepEqual(statementsMatching(/follow_push_log/), [], "the pair is not claimed");
      assert.deepEqual(apns.calls, [], "Apple is told nothing");
    });
  }

  it("schedules no push when the database is not configured: the 503 comes first", async () => {
    script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow()] });
    for (const runtimeEnv of [{}, { DATABASE_URL: "" }]) {
      const { context, promises } = recordingContext();
      const res = await handleFollowChange(runtimeEnv as never, "@alice", VIEWER, true, context);
      assert.equal(res.status, 503);
      assert.equal(promises.length, 0);
    }
    assert.deepEqual(queries, []);
    assert.deepEqual(apns.calls, []);
  });

  it("schedules nothing when there is no context to schedule with, as in a direct call", async () => {
    script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow()] });
    const res = await handleFollowChange(await pushEnv(), "@alice", VIEWER, true);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), NEW_FOLLOW_BODY);
    assert.deepEqual(statementsMatching(/follow_push_log/), []);
    assert.deepEqual(apns.calls, []);
  });

  it("a push that fails never reaches the caller: a claim statement that throws leaves the 200", async () => {
    // The error's message holds a device token and the follower's handle, as a driver's can: none may reach the log.
    const claimError = Object.assign(new Error(`database failure ${PUSH_TOKEN} ${FOLLOWER_HANDLE} secret-detail`), { code: "57P01" });
    script({ followRow: NEW_FOLLOW_ROW, claimError });
    const { context, promises } = recordingContext();
    const res = await callWith(await pushEnv(), context, "PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));

    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), NEW_FOLLOW_BODY);
    assert.equal(promises.length, 1);
    assert.equal(await promises[0], undefined, "the promise handed to waitUntil resolves, it never rejects");
    // The log line is a fixed text and the SQLSTATE, and nothing of the error's message.
    assert.deepEqual(logged, ["error: follow push failed 57P01"]);
    assert.deepEqual(apns.calls, []);
  });

  const appleAnswers: Array<[string, () => Response, string[], boolean]> = [
    ["403", () => new Response('{"reason":"InvalidProviderToken"}', { status: 403 }), ["error: apns key rejected InvalidProviderToken"], false],
    ["500", () => new Response('{"reason":"InternalServerError"}', { status: 500 }), ["error: apns send failed 500 InternalServerError"], false],
    [
      "an HTML 503",
      () => new Response("<html>unavailable</html>", { status: 503, headers: { "content-type": "text/html" } }),
      ["error: apns send failed 503"],
      false,
    ],
    [
      "a network error",
      () => {
        throw new TypeError(`Network connection lost: ${SANDBOX_URL}`);
      },
      ["error: apns send failed"],
      false,
    ],
    ["410, which says the token is dead", () => new Response(null, { status: 410 }), ["warn: apns token gone 410"], true],
  ];
  for (const [name, answer, lines, removesTheToken] of appleAnswers) {
    it(`the follow answers the same when Apple answers ${name}, and only a dead token is removed`, async () => {
      script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow()] });
      apns.answerWith(answer);
      const { context, promises } = recordingContext();
      const res = await callWith(await pushEnv(), context, "PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));

      assert.equal(res.status, 200);
      assert.deepEqual(await res.json(), NEW_FOLLOW_BODY);
      assert.equal(await promises[0], undefined);
      assert.deepEqual(logged, lines);
      const removals = statementsMatching(/DELETE FROM push_devices/);
      if (removesTheToken) {
        assert.deepEqual(removals.map((removal) => removal.values), [[[PUSH_TOKEN]]]);
      } else {
        assert.deepEqual(removals, []);
      }
    });
  }

  const noSecrets: Array<[string, () => Promise<never>]> = [
    ["no APNs secret at all", async () => env],
    ...["APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY", "APPLE_CLIENT_ID"].map(
      (name): [string, () => Promise<never>] => [`${name} missing`, () => pushEnv(name)],
    ),
  ];
  for (const [name, makeEnv] of noSecrets) {
    it(`with ${name} the follow answers, the push is scheduled and finds nothing to do: no statement, no fetch`, async () => {
      script({ followRow: NEW_FOLLOW_ROW, claimRows: [claimRow()] });
      const { context, promises } = recordingContext();
      const res = await callWith(await makeEnv(), context, "PUT", "/v1/users/@alice/follow", await tokenFor(VIEWER));

      assert.equal(res.status, 200);
      assert.deepEqual(await res.json(), NEW_FOLLOW_BODY);
      assert.equal(promises.length, 1, "waitUntil is called");
      assert.equal(await promises[0], undefined);
      assert.deepEqual(statementsMatching(/follow_push_log/), [], "the pair is not claimed for a push that cannot be sent");
      assert.deepEqual(apns.calls, []);
      assert.deepEqual(logged, []);
    });
  }

  it("asks the follow statement for the rows it inserted, and the unfollow statement for nothing new", async () => {
    script({ followRow: NEW_FOLLOW_ROW });
    const token = await tokenFor(VIEWER);
    assert.equal((await call("PUT", "/v1/users/@alice/follow", token)).status, 200);
    assert.equal((await call("DELETE", "/v1/users/@alice/follow", token)).status, 200);

    const insert = statement(/INSERT INTO user_follows/);
    const removal = statement(/DELETE FROM user_follows/);
    assert.ok(insert && removal);
    const added = folded(insert.text);
    assert.equal(added.split("(SELECT count(*) FROM changed)::int AS new_follow").length, 2, "the column is there once");
    assert.match(added, /AS viewer_following_count, \(SELECT count\(\*\) FROM changed\)::int AS new_follow$/, "it is the last column");
    // The two counts that already added the row stay as they were.
    assert.equal(added.match(/\+ \(SELECT count\(\*\) FROM changed\)/g)?.length, 2);
    assert.ok(!folded(removal.text).includes("new_follow"), "an unfollow asks for nothing of the kind");
    assert.equal(folded(removal.text).match(/- \(SELECT count\(\*\) FROM changed\)/g)?.length, 2);
  });

  it("the check after each test of this block notices a device token, a piece of one, the key and the handle in a log line", async () => {
    const keyBody = (await pushKey)
      .split("\n")
      .filter((line) => line !== "" && !line.startsWith("-----"))
      .join("");
    const leaks: Array<[string, string]> = [
      ["a device token", PUSH_TOKEN],
      ["a piece of a device token", PUSH_TOKEN.slice(7, 23)],
      ["40 characters of the key", keyBody.slice(20, 60)],
      ["the handle", FOLLOWER_HANDLE],
    ];
    try {
      for (const [what, text] of leaks) {
        logged.length = 0;
        logged.push(`error: follow push failed ${text}`);
        await assert.rejects(assertNothingSecretWasLogged(), `${what} goes unnoticed`);
      }
    } finally {
      logged.length = 0;
    }
  });
});
