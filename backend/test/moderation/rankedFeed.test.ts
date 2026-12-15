import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";
import { FEED_RANK, listFeedVideos, rankingClock } from "../../src/db/feed";
import { FeedValidationError, parseFeedSeed } from "../../src/validation";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { VIDEO, VIEWER, assertHiddenRule, assertPageIsCutAfterTheRule, blockRule, call, env, folded, reportRule, statement, tokenFor } from "./support";

const SEED_MESSAGE = "seed must be an integer from 0 to 4294967295";

describe("parseFeedSeed", () => {
  it("is null when the seed is absent or empty", () => {
    assert.equal(parseFeedSeed(null), null);
    assert.equal(parseFeedSeed(""), null);
  });
  it("keeps a seed from 0 to 4294967295 and drops leading zeros", () => {
    assert.equal(parseFeedSeed("0"), "0");
    assert.equal(parseFeedSeed("007"), "7");
    assert.equal(parseFeedSeed("4294967295"), "4294967295");
  });
  for (const raw of ["4294967296", "12345678901", "-1", "1.5", "abc", " 5", "5 ", "0x10"]) {
    it(`refuses ${JSON.stringify(raw)} with a 400 and one message`, () => {
      assert.throws(
        () => parseFeedSeed(raw),
        (error) => error instanceof FeedValidationError && error.status === 400 && error.message === SEED_MESSAGE,
      );
    });
  }
});

describe("rankingClock and FEED_RANK", () => {
  it("rounds the time down to the hour", () => {
    assert.equal(rankingClock(new Date("2026-12-12T14:59:59.999Z")), "2026-12-12T14:00:00.000Z");
    assert.equal(rankingClock(new Date("2026-12-12T15:00:00.000Z")), "2026-12-12T15:00:00.000Z");
  });
  it("holds the numbers of the design", () => {
    assert.deepEqual({ ...FEED_RANK }, { newBoost: 3, newHalfLifeHours: 24, likeBoost: 0.5, followBoost: 2 });
  });
});

const SEED = "4242";
const NOW = new Date("2026-12-12T14:37:12.000Z");
const CLOCK = "2026-12-12T14:00:00.000Z"; // NOW rounded down to the hour
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const RANKED = /AS rank_key/;
const ORDER = "ORDER BY s\\.rank_key, s\\.id";
const COLUMNS = ["id", "stream_url", "latitude", "longitude", "author_name", "avatar_url", "caption", "audio_assessment", "photo_urls", "country", "like_count", "comment_count"];
// The nine placeholders of one SCORE expression, in the order the SQL writes them.
const score = (viewer: string | null) => [SEED, FEED_RANK.newBoost, CLOCK, FEED_RANK.newHalfLifeHours, FEED_RANK.likeBoost, CLOCK, FEED_RANK.followBoost, viewer, CLOCK];
// What the two statements bind for listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW), which names no sex:
// the score of the page, the country twice, the author's sex twice (null), and for a page after a cursor the cursor's own
// score and its id, then the viewer in the rule's three places and the page size.
const valuesOf = (viewer: string | null, cursor: string | null) =>
  cursor === null
    ? [...score(viewer), "TH", "TH", null, null, viewer, viewer, viewer, 2]
    : [...score(viewer), "TH", "TH", null, null, ...score(viewer), cursor, viewer, viewer, viewer, 2];

/** The two kinds of viewer the rule tells apart: an account, and a guest, whose viewer is null. */
const VIEWERS: { who: string; viewer: string | null }[] = [
  { who: "a signed-in viewer", viewer: VIEWER },
  { who: "a guest", viewer: null },
];
const CURSORS: { where: string; cursor: string | null }[] = [
  { where: "the first page", cursor: null },
  { where: "a page after a cursor", cursor: CURSOR },
];

const clip = { id: VIDEO, stream_url: "https://media.test/clip.m3u8", latitude: null, longitude: null, country: "TH", author_name: "@alice", avatar_url: null, caption: null, audio_assessment: null, like_count: 0, comment_count: 0 };
/** One clip for any statement that lists clips, ranked or not; nothing for a viewer's likes and author relations. */
function script(): void {
  respondWith((query) => {
    if (/FROM video_likes WHERE user_id/.test(query.text) || /AS posted_by_viewer/.test(query.text)) return [];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return [clip];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}
async function asViewer(path: string, viewer: string | null): Promise<Response> {
  return call("GET", path, viewer === null ? null : await tokenFor(viewer));
}
async function rankedPage(viewer: string | null, cursor: string | null): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW);
  const found = statement(RANKED);
  assert.ok(found, "no ranked statement was run");
  return found;
}

describe("the ranked feed statements", () => {
  beforeEach(() => resetFakeNeon());

  for (const { where, cursor } of CURSORS) {
    for (const { who, viewer } of VIEWERS) {
      it(`hides what the viewer cannot see, cuts after the rule, and binds every value in order: ${where} for ${who}`, async () => {
        const feed = await rankedPage(viewer, cursor);
        assertHiddenRule(feed, { viewer, reports: "clip" });
        assert.deepEqual(feed.values, valuesOf(viewer, cursor));
        const sql = folded(feed.text);
        assert.match(sql, blockRule("s.owner_user_id"));
        assert.match(sql, reportRule("clip", "s.id"));
        assertPageIsCutAfterTheRule(feed.text, ORDER);
        assert.doesNotMatch(feed.text, /sort_order/);
      });

      it(`returns every column the mapper reads: ${where} for ${who}`, async () => {
        const feed = await rankedPage(viewer, cursor);
        const selectList = folded(feed.text).split("FROM (")[0];
        for (const name of COLUMNS) {
          assert.match(selectList, new RegExp(`\\bs\\.${name}\\b`), name);
        }
      });

      it(`counts only likes and follows made at or before the ranking clock, and never lets the age go below 0: ${where} for ${who}`, async () => {
        const sql = folded((await rankedPage(viewer, cursor)).text);
        assert.ok(sql.includes("l.created_at <= ?::timestamptz"), "likes after the clock are counted");
        assert.ok(sql.includes("f.created_at <= ?::timestamptz"), "follows after the clock are counted");
        assert.ok(sql.includes("greatest(0::float8,"), "the age can go below 0");
      });

      // PostgreSQL's float8 power() raises "value out of range: underflow" when the result would round to 0, which
      // 0.5^x does from x = 1075 (a post about 2.9 years old at a 24 hour half-life), and from about x = 1022 on a
      // platform whose pow() flags a denormal result: one such post would fail every ranked page for everyone. The
      // exponent is capped, at a point where the factor is 1 to the last bit anyway.
      it(`caps the exponent of every power() so that a very old post cannot raise an underflow error: ${where} for ${who}`, async () => {
        const sql = folded((await rankedPage(viewer, cursor)).text);
        const powers = sql.match(/power\(/g) ?? [];
        const capped = sql.match(/power\(0\.5::float8, least\(.+?, 60::float8\)\)/g) ?? [];
        assert.equal(powers.length, cursor === null ? 1 : 2, "the page is scored, and the cursor too when there is one");
        assert.equal(capped.length, powers.length, "a power() with an uncapped exponent");
      });
    }
  }

  for (const { who, viewer } of VIEWERS) {
    it(`scores the cursor with the same expression as the page: ${who}`, async () => {
      const sql = folded((await rankedPage(viewer, CURSOR)).text);
      const firstPageSql = folded((await rankedPage(viewer, null)).text);
      const scoreOf = (text: string) => text.match(/(-ln\(.+?\)) AS rank_key/)?.[1];
      const page = scoreOf(sql);
      const cursor = sql.match(/> \(\s*SELECT (-ln\(.+?\)), k\.id FROM feed_videos k WHERE k\.id = \?::uuid\s*\)/)?.[1];
      assert.ok(page, "the page's score was not found");
      assert.ok(cursor, "the cursor's score was not found");
      assert.equal(cursor.replace(/\bk\./g, "v."), page);
      assert.equal(scoreOf(firstPageSql), page, "the first page scores with another expression than the page after a cursor");
    });

    it(`reads the cursor's place from feed_videos alone: ${who}`, async () => {
      const sql = folded((await rankedPage(viewer, CURSOR)).text);
      const place = sql.match(/> \(\s*SELECT .+? FROM feed_videos k WHERE k\.id = \?::uuid\s*\)/)?.[0];
      assert.ok(place, "the cursor's subquery was not found");
      assert.doesNotMatch(place, /user_blocks|reports|\bs\./);
    });
  }

  for (const { where, cursor } of CURSORS) {
    it(`asks a guest the same text as a viewer, with null where the viewer was: ${where}`, async () => {
      const asAViewer = await rankedPage(VIEWER, cursor);
      const asAGuest = await rankedPage(null, cursor);
      assert.equal(asAGuest.text, asAViewer.text);
      assert.deepEqual(
        asAViewer.values.map((value) => (value === VIEWER ? null : value)),
        asAGuest.values,
      );
    });
  }
});

describe("GET /v1/feed with a seed", () => {
  beforeEach(() => resetFakeNeon());

  for (const { who, viewer } of VIEWERS) {
    it(`runs one statement for a guest and three for a viewer, the seed first among the values: ${who}`, async () => {
      script();
      const res = await asViewer("/v1/feed?limit=2&country=TH&seed=4242", viewer);
      assert.equal(res.status, 200);
      assert.equal(queries.length, viewer === null ? 1 : 3, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
      assert.equal(statement(RANKED)?.values[0], "4242");
    });
  }

  for (const path of ["/v1/feed?limit=2", "/v1/map/clips?limit=2&seed=4242", "/v1/map/clips?limit=2&seed=abc"]) {
    it(`leaves today's statements alone: ${path}`, async () => {
      script();
      const res = await asViewer(path, null);
      assert.equal(res.status, 200);
      assert.equal(queries.length, 1);
      const sql = folded(queries[0].text);
      assert.match(sql, /ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/);
      assert.doesNotMatch(sql, /rank_key/);
    });
  }

  it("answers 400 for a bad seed on /v1/feed and asks the database nothing", async () => {
    script();
    const res = await asViewer("/v1/feed?seed=abc", null);
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: SEED_MESSAGE });
    assert.equal(queries.length, 0);
  });
});
