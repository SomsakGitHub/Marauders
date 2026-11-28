import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { ALICE, VIDEO, VIEWER, assertHiddenRule, call, folded, statement, tokenFor } from "./support";

// A clip id that is not VIDEO, for the cursor of a page.
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
// What a profile asks for: its newest 50 clips (routes/publicProfile.ts).
const PROFILE_VIDEO_LIMIT = 50;

// The statements a feed or profile request runs, told apart by their SQL text. The account statement also counts clips
// (`FROM feed_videos v WHERE v.owner_user_id = u.id`), which the profile's clip list does not match: it binds the owner.
const FEED = /WHERE \(\?::text IS NULL OR u\.country = \?\)/;
const ACCOUNT = /WHERE u\.handle = \?/;
const PROFILE_CLIPS = /WHERE v\.owner_user_id = \?::uuid/;

/** The two kinds of viewer the rule tells apart: an account, and a guest, whose viewer is null. */
const VIEWERS: { who: string; viewer: string | null }[] = [
  { who: "a signed-in viewer", viewer: VIEWER },
  { who: "a guest", viewer: null },
];

type Script = { clipRows?: unknown[]; accountRows?: unknown[] };

/** Answers each statement a feed or profile request runs. The likes and the author relations of a viewer's feed are empty. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/FROM video_likes WHERE user_id/.test(query.text)) return [];
    if (/AS posted_by_viewer/.test(query.text)) return [];
    if (ACCOUNT.test(query.text)) return s.accountRows ?? [];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return s.clipRows ?? [];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

function clipRow(id: string) {
  return {
    id, stream_url: "https://media.test/clip.m3u8", latitude: null, longitude: null, country: "TH",
    author_name: "@alice", avatar_url: null, caption: null, audio_assessment: null, like_count: 0, comment_count: 0,
  };
}

function accountRow() {
  return { id: ALICE, handle: "@alice", country: "TH", avatar_url: null, video_count: 1, follower_count: 3, following_count: 5, followed_by_viewer: false };
}

/** Both directions of a block between the viewer and `column`, as the hidden rule of the spec's section 7 writes them. */
function blockRule(column: string): RegExp {
  const c = column.replace(/\./g, "\\.");
  return new RegExp(
    `NOT EXISTS \\(SELECT 1 FROM user_blocks b WHERE \\(b\\.blocker_user_id = \\?::uuid AND b\\.blocked_user_id = ${c}\\) OR \\(b\\.blocker_user_id = ${c} AND b\\.blocked_user_id = \\?::uuid\\)\\)`,
  );
}

/** The viewer's own report on the clip `v`: the reporter is the viewer, so what one person reports stays on screen for the rest. */
const REPORT_RULE = /NOT EXISTS \(SELECT 1 FROM reports r WHERE r\.reporter_user_id = \?::uuid AND r\.target_video_id = v\.id\)/;

/** The statement a feed or map request ran to list clips. */
function feedStatement(): Query {
  const found = statement(FEED);
  assert.ok(found, "no feed statement was run");
  return found;
}

async function asViewer(path: string, viewer: string | null): Promise<Response> {
  return call("GET", path, viewer === null ? null : await tokenFor(viewer));
}

/** What every statement that lists clips holds in common, apart from its WHERE: the page is cut at the end of the one SELECT. */
function assertPageIsCutAfterTheRule(text: string): void {
  const sql = folded(text);
  // A CTE or a second LIMIT could cut the page before the rule filters it, which a text check of the groups cannot see.
  assert.doesNotMatch(sql, /\bWITH\b/i);
  assert.equal((sql.match(/\bLIMIT\b/g) ?? []).length, 1, "one LIMIT");
  assert.match(sql, /ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/);
}

describe("GET /v1/feed and GET /v1/map/clips: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  for (const path of ["/v1/feed", "/v1/map/clips"]) {
    for (const cursor of [null, CURSOR]) {
      for (const { who, viewer } of VIEWERS) {
        it(`${path} ${cursor === null ? "from the top" : "after a cursor"} hides what ${who} cannot see, in ${viewer === null ? "1 statement" : "3 statements"}`, async () => {
          script({ clipRows: [clipRow(VIDEO)] });
          const res = await asViewer(`${path}?limit=2&country=TH${cursor === null ? "" : `&cursor=${cursor}`}`, viewer);
          assert.equal(res.status, 200);
          assert.deepEqual(((await res.json()) as { items: { id: string }[] }).items.map((item) => item.id), [VIDEO]);

          const feed = feedStatement();
          assertHiddenRule(feed, { viewer, reports: "clip" });
          // The text check cannot see which placeholder is which, so the whole array is pinned: the country twice, the
          // cursor when there is one, the viewer in each of the rule's three places, and the page size last.
          assert.deepEqual(feed.values, cursor === null ? ["TH", "TH", viewer, viewer, viewer, 2] : ["TH", "TH", cursor, viewer, viewer, viewer, 2]);
          // And so are the columns each place compares: the clip's owner in both directions of a block, the viewer's own report.
          const sql = folded(feed.text);
          assert.match(sql, blockRule("v.owner_user_id"));
          assert.match(sql, REPORT_RULE);
          assertPageIsCutAfterTheRule(feed.text);

          // The statement budget: the feed alone for a guest; for a viewer the feed, the likes and the author relations.
          assert.equal(queries.length, viewer === null ? 1 : 3, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
          assert.equal(queries[0], feed);
          if (viewer !== null) {
            assert.match(queries[1].text, /FROM video_likes WHERE user_id/);
            assert.match(queries[2].text, /AS posted_by_viewer/);
          }
        });
      }
    }
  }

  it("asks one statement of a guest and of a viewer: the same text, with the viewer in the rule's three places only", async () => {
    script({ clipRows: [clipRow(VIDEO)] });
    await asViewer("/v1/feed?limit=2&country=TH", VIEWER);
    const forViewer = feedStatement();
    resetFakeNeon();
    script({ clipRows: [clipRow(VIDEO)] });
    await asViewer("/v1/feed?limit=2&country=TH", null);
    const forGuest = feedStatement();

    assert.equal(forGuest.text, forViewer.text, "no second variant for a guest");
    assert.equal(forViewer.values.filter((value) => value === VIEWER).length, 3);
    assert.deepEqual(forViewer.values.map((value) => (value === VIEWER ? null : value)), forGuest.values);
  });

  it("reads the cursor's place in the order from feed_videos alone, so a clip the viewer hid is still a place to page from", async () => {
    script({ clipRows: [clipRow(VIDEO)] });
    await asViewer(`/v1/feed?limit=2&cursor=${CURSOR}`, VIEWER);
    // Were the lookup filtered too, a cursor that is hidden for the viewer would find no row and the next page would be empty.
    assert.match(folded(feedStatement().text), /\(v\.sort_order, v\.created_at, v\.id\) < \( SELECT sort_order, created_at, id FROM feed_videos WHERE id = \?::uuid \)/);
  });

  it("does not filter the counts: a clip's likes and comments are the same for every viewer", async () => {
    script({ clipRows: [clipRow(VIDEO)] });
    await asViewer("/v1/feed?limit=2", VIEWER);
    const sql = folded(feedStatement().text);
    assert.match(sql, /\(SELECT count\(\*\) FROM video_likes l WHERE l\.video_id = v\.id\)::int AS like_count/);
    assert.match(sql, /\(SELECT count\(\*\) FROM comments c WHERE c\.video_id = v\.id\)::int AS comment_count/);
  });

  it("still answers 401 invalid session for a session that is supplied but not valid, and asks the database nothing", async () => {
    script({ clipRows: [clipRow(VIDEO)] });
    for (const path of ["/v1/feed", "/v1/map/clips"]) {
      const res = await call("GET", path, "not-a-token");
      assert.equal(res.status, 401, path);
      assert.deepEqual(await res.json(), { error: "invalid session" }, path);
    }
    assert.equal(queries.length, 0, "nothing may reach the database");
  });
});

describe("GET /v1/users/:handle: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 404 profile not found when a block joins the viewer and the account, and never asks for its clips", async () => {
    // The account statement finds no row for a blocked pair, whichever of the two blocked the other.
    script({ accountRows: [] });
    const res = await asViewer("/v1/users/@alice", VIEWER);
    assert.equal(res.status, 404);
    const body = await res.text();
    assert.deepEqual(JSON.parse(body), { error: "profile not found" });
    assert.doesNotMatch(body, /block/i, "not a word about blocking");
    assert.equal(queries.length, 1, "the account statement alone");
    assert.equal(statement(PROFILE_CLIPS), undefined, "the clips statement must not run");
  });

  for (const { who, viewer } of VIEWERS) {
    it(`hides for ${who} in the account and in its clips, in the same two statements as before`, async () => {
      script({ accountRows: [accountRow()], clipRows: [clipRow(VIDEO)] });
      const res = await asViewer("/v1/users/@alice", viewer);
      assert.equal(res.status, 200);
      assert.deepEqual(((await res.json()) as { videos: { id: string }[] }).videos.map((video) => video.id), [VIDEO]);
      assert.equal(queries.length, 2, "the account and its clips");

      // A person is hidden by the block test alone, so the account statement reads no reports. Its first placeholder is
      // `followed_by_viewer`'s, then the handle, then the rule's two.
      const account = statement(ACCOUNT);
      assert.ok(account, "no account statement was run");
      assertHiddenRule(account, { viewer, reports: "none" });
      assert.deepEqual(account.values, [viewer, "@alice", viewer, viewer]);
      assert.match(folded(account.text), blockRule("u.id"));

      // The clips of the account asked for: its id, the rule's three places, the page size.
      const clips = statement(PROFILE_CLIPS);
      assert.ok(clips, "no clips statement was run");
      assertHiddenRule(clips, { viewer, reports: "clip" });
      assert.deepEqual(clips.values, [ALICE, viewer, viewer, viewer, PROFILE_VIDEO_LIMIT]);
      assert.match(folded(clips.text), blockRule("v.owner_user_id"));
      assert.match(folded(clips.text), REPORT_RULE);
      assertPageIsCutAfterTheRule(clips.text);
    });
  }

  it("does not filter the counts: the clip count, the followers and each clip's likes and comments are the same for every viewer", async () => {
    script({ accountRows: [accountRow()], clipRows: [clipRow(VIDEO)] });
    await asViewer("/v1/users/@alice", VIEWER);
    const account = folded(statement(ACCOUNT)!.text);
    assert.match(account, /\(SELECT COUNT\(\*\) FROM feed_videos v WHERE v\.owner_user_id = u\.id\) AS video_count/);
    assert.match(account, /\(SELECT count\(\*\) FROM user_follows f WHERE f\.followed_user_id = u\.id\)::int AS follower_count/);
    assert.match(account, /\(SELECT count\(\*\) FROM user_follows f WHERE f\.follower_user_id = u\.id\)::int AS following_count/);
    const clips = folded(statement(PROFILE_CLIPS)!.text);
    assert.match(clips, /\(SELECT count\(\*\) FROM video_likes l WHERE l\.video_id = v\.id\)::int AS like_count/);
    assert.match(clips, /\(SELECT count\(\*\) FROM comments c WHERE c\.video_id = v\.id\)::int AS comment_count/);
  });
});
