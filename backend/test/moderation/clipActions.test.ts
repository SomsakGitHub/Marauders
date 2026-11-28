import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import {
  ALICE, BOB, COMMENT, VIDEO, VIEWER, assertHiddenRule, assertPageIsCutAfterTheRule, blockRule, call, folded, reportRule,
  statement, tokenFor,
} from "./support";

// A second comment id, for a cursor and for a second row.
const COMMENT_B = "c0000000-0000-4000-8000-00000000000b";
// The order a page of comments sorts by, as the source of a regular expression.
const COMMENT_ORDER_BY = "ORDER BY c\\.created_at DESC, c\\.id DESC";

// The statements these routes run, told apart by their SQL text. The comments list checks the clip first (the one
// statement that selects from feed_videos alone) and then reads a page of comments; a new comment is one INSERT; a like
// is one INSERT INTO video_likes, an unlike one DELETE FROM video_likes.
const CLIP_CHECK = /^\s*SELECT 1 FROM feed_videos\b/;
const PAGE = /FROM comments c\b/;
const INSERT = /INSERT INTO comments\b/;
const LIKE = /INSERT INTO video_likes|DELETE FROM video_likes/;

/** The two kinds of viewer the comments list tells apart: an account, and a guest, whose viewer is null. */
const VIEWERS: { who: string; viewer: string | null }[] = [
  { who: "a signed-in viewer", viewer: VIEWER },
  { who: "a guest", viewer: null },
];

type Script = { clipRows?: unknown[]; pageRows?: unknown[]; insertRows?: unknown[]; likeRows?: unknown[] };

/** Answers each statement these routes run, with the rate limit's counter letting everything through. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: 1 }];
    if (CLIP_CHECK.test(query.text)) return s.clipRows ?? [{ "?column?": 1 }];
    if (PAGE.test(query.text)) return s.pageRows ?? [];
    if (INSERT.test(query.text)) return s.insertRows ?? [];
    if (LIKE.test(query.text)) return s.likeRows ?? [{ video_exists: 1, like_count: 1 }];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** A row as the comment statements answer it: `author` wrote the comment on a clip that `clipOwner` owns. */
function commentRow(author: string, clipOwner = ALICE, overrides: Record<string, unknown> = {}) {
  return {
    id: COMMENT, body: "Great spot", language: null, created_at: "2026-10-30T10:00:00.123Z",
    author_user_id: author, handle: "@writer", avatar_url: null, clip_owner_id: clipOwner, ...overrides,
  };
}

function found(pattern: RegExp, what: string): Query {
  const query = statement(pattern);
  assert.ok(query, `no ${what} statement was run`);
  return query;
}

const described = () => queries.map((query) => query.text.trim().slice(0, 40)).join(" | ");

/** The comments of the clip, read by `viewer` (null for a guest). */
async function list(viewer: string | null, params = "limit=2"): Promise<Response> {
  return call("GET", `/v1/videos/${VIDEO}/comments?${params}`, viewer === null ? null : await tokenFor(viewer));
}

type Flags = { id: string; canDelete: boolean; postedByViewer: boolean };

/** What each row of an answer says about who may delete it and who wrote it. */
async function flags(res: Response): Promise<Flags[]> {
  assert.equal(res.status, 200);
  return ((await res.json()) as { items: Flags[] }).items.map(({ id, canDelete, postedByViewer }) => ({ id, canDelete, postedByViewer }));
}

describe("GET /v1/videos/:id/comments: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  for (const { who, viewer } of VIEWERS) {
    for (const cursor of [null, COMMENT_B]) {
      it(`hides what ${who} cannot see in the clip check and in the page, in the same 2 statements as before${cursor === null ? "" : ", after a cursor"}`, async () => {
        script({ pageRows: [commentRow(BOB)] });
        const res = await list(viewer, cursor === null ? "limit=2" : `limit=2&cursor=${cursor}`);
        assert.equal(res.status, 200);
        assert.deepEqual(((await res.json()) as { items: { id: string }[] }).items.map((item) => item.id), [COMMENT]);

        // The statement budget: the clip check and one page, as before, and no rate limit on a read.
        assert.equal(queries.length, 2, described());
        const check = found(CLIP_CHECK, "clip check");
        const page = found(PAGE, "page");
        assert.deepEqual(queries, [check, page]);

        // The clip check finds the clip under the hidden-clip rule: the clip's id, then the viewer in each direction of the
        // block against the clip's owner and in the viewer's own report of the clip.
        assertHiddenRule(check, { viewer, reports: "clip" });
        assert.deepEqual(check.values, [VIDEO, viewer, viewer, viewer]);
        assert.match(folded(check.text), blockRule("v.owner_user_id"));
        assert.match(folded(check.text), reportRule("clip", "v.id"));

        // The page hides a comment by its author (a block either way) and by the viewer's own report of it. Its values: the
        // clip, the cursor twice (null for none), the clip again, the rule's three places, and the page size last. The text
        // check cannot see which placeholder is which, so the whole array is pinned, and the column each place compares.
        assertHiddenRule(page, { viewer, reports: "comment" });
        assert.deepEqual(page.values, [VIDEO, cursor, cursor, VIDEO, viewer, viewer, viewer, 3]);
        assert.match(folded(page.text), blockRule("c.author_user_id"));
        assert.match(folded(page.text), reportRule("comment", "c.id"));
        assertPageIsCutAfterTheRule(page.text, COMMENT_ORDER_BY);
      });
    }
  }

  it("asks the same two statements of a guest and of a viewer: the same text, with the viewer in the rule's places only", async () => {
    script({ pageRows: [commentRow(BOB)] });
    await list(VIEWER);
    const forViewer = [...queries];
    resetFakeNeon();
    script({ pageRows: [commentRow(BOB)] });
    await list(null);
    const forGuest = [...queries];

    assert.deepEqual(forGuest.map((query) => query.text), forViewer.map((query) => query.text), "no second variant for a guest");
    // The clip check binds the viewer three times and the page three times, and nothing else is the viewer.
    assert.deepEqual(forViewer.map((query) => query.values.filter((value) => value === VIEWER).length), [3, 3]);
    assert.deepEqual(
      forViewer.map((query) => query.values.map((value) => (value === VIEWER ? null : value))),
      forGuest.map((query) => query.values),
    );
  });

  for (const { who, viewer } of VIEWERS) {
    it(`answers 404 video not found to ${who} when the clip check finds no row, and never reads a page`, async () => {
      // A block between the viewer and the clip's owner, or the viewer's own report of the clip, leaves the check no row, as
      // a clip that does not exist does.
      script({ clipRows: [] });
      const res = await list(viewer);
      assert.equal(res.status, 404);
      const body = await res.text();
      assert.deepEqual(JSON.parse(body), { error: "video not found" });
      assert.doesNotMatch(body, /block|report/i, "not a word about blocking or reporting");
      assert.equal(queries.length, 1, "the clip check alone");
      assert.equal(statement(PAGE), undefined, "the page statement must not run");
    });
  }

  it("reads the cursor's comment without the rule, so a comment the viewer hid since is still a place to page from", async () => {
    script();
    await list(VIEWER, `limit=2&cursor=${COMMENT_B}`);
    const sql = folded(found(PAGE, "page").text);
    // Were the lookup filtered too, a cursor that is hidden for the viewer would find no row and the next page would be empty.
    assert.match(sql, /\(c\.created_at, c\.id\) < \( SELECT created_at, id FROM comments WHERE id = \?::uuid AND video_id = \?::uuid\)\)/);
    assert.equal((sql.match(/\buser_blocks\b/g) ?? []).length, 1, "the block test is read once, for the rows of the page");
    assert.equal((sql.match(/\breports\b/g) ?? []).length, 1, "the report test is read once, for the rows of the page");
  });
});

describe("GET /v1/videos/:id/comments: postedByViewer", () => {
  beforeEach(() => resetFakeNeon());

  it("is true for the comments the viewer wrote and false for everyone else's", async () => {
    script({ pageRows: [commentRow(VIEWER, ALICE), commentRow(BOB, ALICE, { id: COMMENT_B })] });
    assert.deepEqual(await flags(await list(VIEWER)), [
      { id: COMMENT, canDelete: true, postedByViewer: true },
      { id: COMMENT_B, canDelete: false, postedByViewer: false },
    ]);
  });

  it("is false for a comment someone else wrote on the viewer's own clip, where canDelete is true", async () => {
    // The clip's owner may delete any comment under it, so canDelete cannot say who wrote one; this field can.
    script({ pageRows: [commentRow(BOB, VIEWER), commentRow(VIEWER, VIEWER, { id: COMMENT_B })] });
    assert.deepEqual(await flags(await list(VIEWER)), [
      { id: COMMENT, canDelete: true, postedByViewer: false },
      { id: COMMENT_B, canDelete: true, postedByViewer: true },
    ]);
  });

  it("is false on every row for a guest, whoever wrote it", async () => {
    script({ pageRows: [commentRow(VIEWER, ALICE), commentRow(BOB, VIEWER, { id: COMMENT_B })] });
    assert.deepEqual(await flags(await list(null)), [
      { id: COMMENT, canDelete: false, postedByViewer: false },
      { id: COMMENT_B, canDelete: false, postedByViewer: false },
    ]);
  });

  it("compares the author and the viewer whatever the letter case of their ids", async () => {
    // The three test ids are all digits; this one has letters, written in each case on each side.
    const lower = "abcdef01-2345-4678-8abc-def012345678";
    script({ pageRows: [commentRow(lower, ALICE)] });
    assert.deepEqual((await flags(await list(lower.toUpperCase()))).map((row) => row.postedByViewer), [true]);
    resetFakeNeon();
    script({ pageRows: [commentRow(lower.toUpperCase(), ALICE)] });
    assert.deepEqual((await flags(await list(lower))).map((row) => row.postedByViewer), [true]);
  });
});

describe("POST /v1/videos/:id/comments: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  const post = async () => call("POST", `/v1/videos/${VIDEO}/comments`, await tokenFor(VIEWER), { body: "hello", language: "th" });

  it("inserts only on a clip the author can see, in 1 statement besides the rate limit's", async () => {
    script({ insertRows: [commentRow(VIEWER, ALICE, { body: "hello", language: "th" })] });
    const res = await post();
    assert.equal(res.status, 201);

    // The statement budget: the rate limit's counter and the one insert, as before.
    assert.equal(queries.length, 2, described());
    const insert = found(INSERT, "insert");
    assert.equal(queries[1], insert);

    assertHiddenRule(insert, { viewer: VIEWER, reports: "clip" });
    // The author, the text and the language, the clip's id, then the author in the rule's three places. The text and the
    // language are bound outside the rule's groups, so the groups hold the viewer and nothing else.
    assert.deepEqual(insert.values, [VIEWER, "hello", "th", VIDEO, VIEWER, VIEWER, VIEWER]);
    // The rule is in the WHERE of the SELECT that feeds the INSERT, beside the clip's id: a refused comment finds no clip,
    // so nothing is written. Anywhere else it would hide the answer and still write the comment.
    assert.match(
      folded(insert.text),
      new RegExp(
        `SELECT v\\.id, \\?::uuid, \\?, \\? FROM feed_videos v WHERE v\\.id = \\?::uuid AND ${blockRule("v.owner_user_id").source} AND ${reportRule("clip", "v.id").source} RETURNING `,
      ),
    );
  });

  it("answers the existing 404 video not found when the insert finds no clip, and says nothing of blocking", async () => {
    script({ insertRows: [] });
    const res = await post();
    assert.equal(res.status, 404);
    const body = await res.text();
    assert.deepEqual(JSON.parse(body), { error: "video not found" });
    assert.doesNotMatch(body, /block|report/i, "not a word about blocking or reporting");
    assert.equal(queries.length, 2, "the rate limit's counter and the insert, and no second look");
  });

  it("answers the new comment with postedByViewer true, and adds nothing else to it", async () => {
    script({ insertRows: [commentRow(VIEWER, ALICE, { body: "hello", language: "th" })] });
    const res = await post();
    assert.equal(res.status, 201);
    assert.deepEqual(await res.json(), {
      comment: {
        id: COMMENT, body: "hello", language: "th", createdAt: "2026-10-30T10:00:00.123Z",
        authorName: "@writer", authorAvatarURL: null, canDelete: true, postedByViewer: true,
      },
    });
  });
});

// A comment and a like need a session, so these statements always bind a real viewer and have no guest variant to test:
// test/commentsRoutes.test.ts and test/likes.test.ts pin the 401 and that nothing reaches the database.
describe("PUT and DELETE /v1/videos/:id/like: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  for (const method of ["PUT", "DELETE"]) {
    it(`${method} finds the clip only when no block joins its owner and the viewer and the viewer has not reported it, in 1 statement`, async () => {
      script();
      const res = await call(method, `/v1/videos/${VIDEO}/like`, await tokenFor(VIEWER));
      assert.equal(res.status, 200);

      // The statement budget: the rate limit's counter and the one statement, as before.
      assert.equal(queries.length, 2, described());
      const like = found(LIKE, "like");
      assert.equal(queries[1], like);

      assertHiddenRule(like, { viewer: VIEWER, reports: "clip" });
      // The clip's id, the viewer in the rule's three places, the viewer again in the write itself, and the clip's id in the count.
      assert.deepEqual(like.values, [VIDEO, VIEWER, VIEWER, VIEWER, VIEWER, VIDEO]);
      const sql = folded(like.text);
      // The rule is in the `v` CTE that every other part of the statement reads, so a hidden clip is no clip: `video_exists`
      // is 0 and the answer is the 404 the route already has.
      assert.match(
        sql,
        new RegExp(
          `^\\s*WITH v AS \\(SELECT fv\\.id FROM feed_videos fv WHERE fv\\.id = \\?::uuid AND ${blockRule("fv.owner_user_id").source} AND ${reportRule("clip", "fv.id").source}\\),`,
        ),
      );
      // And the write reads `v` too, so a request that answers 404 has changed nothing: no like is added for a hidden clip,
      // and none is taken back from one.
      assert.match(
        sql,
        method === "PUT"
          ? /INSERT INTO video_likes \(video_id, user_id\) SELECT id, \?::uuid FROM v ON CONFLICT/
          : /DELETE FROM video_likes WHERE video_id = \(SELECT id FROM v\) AND user_id = \?::uuid RETURNING 1\)/,
      );
    });

    it(`${method} answers the existing 404 video not found when the statement finds no clip, and says nothing of blocking`, async () => {
      // A block between the viewer and the clip's owner, or the viewer's own report of the clip, leaves the `v` CTE empty.
      script({ likeRows: [{ video_exists: 0, like_count: 0 }] });
      const res = await call(method, `/v1/videos/${VIDEO}/like`, await tokenFor(VIEWER));
      assert.equal(res.status, 404);
      const body = await res.text();
      assert.deepEqual(JSON.parse(body), { error: "video not found" });
      assert.doesNotMatch(body, /block|report/i, "not a word about blocking or reporting");
      assert.equal(queries.length, 2, "the rate limit's counter and the like statement, and no second look");
    });
  }
});
