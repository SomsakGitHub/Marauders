import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";
import { FEED_NEAR, FEED_RANK, listFeedVideos } from "../../src/db/feed";
import worker from "../../src/index";
import { FeedValidationError, parseViewerPosition } from "../../src/validation";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { VIDEO, VIEWER, assertHiddenRule, assertPageIsCutAfterTheRule, blockRule, env, folded, reportRule, statement, tokenFor } from "./support";

const MESSAGE = 'position must be "lat,lng"';

describe("parseViewerPosition", () => {
  it("is null when the header is absent or empty", () => {
    assert.equal(parseViewerPosition(null), null);
    assert.equal(parseViewerPosition(""), null);
  });
  it("rounds both numbers to two decimals", () => {
    assert.deepEqual(parseViewerPosition("13.756331,100.501762"), { latitude: 13.76, longitude: 100.5 });
    assert.deepEqual(parseViewerPosition("-33.8688,151.2093"), { latitude: -33.87, longitude: 151.21 });
  });
  it("keeps the edges and never answers -0", () => {
    assert.deepEqual(parseViewerPosition("90,180"), { latitude: 90, longitude: 180 });
    assert.deepEqual(parseViewerPosition("-90,-180"), { latitude: -90, longitude: -180 });
    const zero = parseViewerPosition("-0.004,-0.004");
    assert.ok(zero !== null && Object.is(zero.latitude, 0) && Object.is(zero.longitude, 0));
  });
  const refused = ["abc", "13.7", "13.7,", ",100.5", "13.7,100.5,5", " 13.7,100.5", "13.7, 100.5", "+13.7,100.5", "1e1,2", "NaN,1",
    "13.7;100.5", "90.01,0", "-90.01,0", "0,180.01", "0,-180.01", "90.004,0", "0,-180.004", "1.1234567891,2", "1234,5", "1".repeat(40)];
  for (const raw of refused) {
    it(`refuses ${JSON.stringify(raw)} with a 400 and one message`, () => {
      assert.throws(
        () => parseViewerPosition(raw),
        (error) => error instanceof FeedValidationError && error.status === 400 && error.message === MESSAGE,
      );
    });
  }
});

describe("FEED_NEAR", () => {
  it("holds the numbers of the design", () => {
    assert.deepEqual({ ...FEED_NEAR }, { leadCount: 5, radiusKm: 50, minLikes: 1 });
  });
});

const SEED = "4242";
const NOW = new Date("2026-12-12T14:37:12.000Z");
const CLOCK = "2026-12-12T14:00:00.000Z"; // NOW rounded down to the hour
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const COLUMNS = ["id", "stream_url", "latitude", "longitude", "author_name", "avatar_url", "caption", "audio_assessment", "photo_urls", "country", "like_count", "comment_count"];
// The nine placeholders of one SCORE expression, in the order the SQL writes them.
const score = (viewer: string | null) => [SEED, FEED_RANK.newBoost, CLOCK, FEED_RANK.newHalfLifeHours, FEED_RANK.likeBoost, CLOCK, FEED_RANK.followBoost, viewer, CLOCK];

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

const POSITION = { latitude: 13.76, longitude: 100.5 };
const NEAR = /AS lead_slot/;
const RANKED = /AS rank_key/;
const UNRANKED_ORDER = /ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/;
const NEAR_ORDER = "ORDER BY p\\.lead_slot, p\\.rank_key, p\\.id";
const L = FEED_NEAR.leadCount;
// What the near statements bind for listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW, POSITION), in the order the SQL writes them.
const base = (viewer: string | null) => [...score(viewer), 13.76, 13.76, 100.5, FEED_NEAR.radiusKm, FEED_NEAR.minLikes, "TH", "TH", viewer, viewer, viewer];
const valuesOfNear = (viewer: string | null, cursor: string | null) =>
  cursor === null
    ? [L, L, ...base(viewer), 2]
    : [L, L, cursor, L, L, L, ...base(viewer), ...score(viewer), cursor, cursor, 2];

async function nearPage(viewer: string | null, cursor: string | null): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW, POSITION);
  const found = statement(NEAR);
  assert.ok(found, "no near statement was run");
  return found;
}
async function getFeed(path: string, headers: Record<string, string>, viewer: string | null = null): Promise<Response> {
  const auth = viewer === null ? {} : { Authorization: `Bearer ${await tokenFor(viewer)}` };
  return worker.fetch(new Request(`https://api.test${path}`, { method: "GET", headers: { ...headers, ...auth } }), env);
}
/** The one statement a guest's request to `path` runs, with the answer of `script()`. */
async function onlyStatement(path: string, headers: Record<string, string>): Promise<Query> {
  resetFakeNeon();
  script();
  const res = await getFeed(path, headers);
  assert.equal(res.status, 200, path);
  assert.equal(queries.length, 1, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
  return queries[0];
}

describe("the near statements", () => {
  beforeEach(() => resetFakeNeon());

  for (const { where, cursor } of CURSORS) {
    for (const { who, viewer } of VIEWERS) {
      it(`hides what the viewer cannot see before the lead list is chosen, cuts the page after the rule, and binds every value in order: ${where} for ${who}`, async () => {
        const near = await nearPage(viewer, cursor);
        assertHiddenRule(near, { viewer, reports: "clip" });
        assert.deepEqual(near.values, valuesOfNear(viewer, cursor));
        const sql = folded(near.text);
        // The rule is written against the base rows `v`, which only the innermost level has: it is applied before the window.
        assert.match(sql, blockRule("v.owner_user_id"));
        assert.match(sql, reportRule("clip", "v.id"));
        assertPageIsCutAfterTheRule(near.text, NEAR_ORDER);
        // The viewer's own posts can lead, as they show in the feed.
        assert.doesNotMatch(near.text, /owner_user_id\s+(IS DISTINCT FROM|<>|!=)/);
      });

      it(`returns every column the mapper reads: ${where} for ${who}`, async () => {
        const selectList = folded((await nearPage(viewer, cursor)).text).split("FROM (")[0];
        for (const name of COLUMNS) {
          assert.match(selectList, new RegExp(`\\bp\\.${name}\\b`), name);
        }
      });

      it(`numbers the candidates by likes, then newest, then id, and only the candidates: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(
          sql.includes("CASE WHEN s.is_candidate THEN row_number() OVER (PARTITION BY s.is_candidate ORDER BY s.like_count DESC, s.created_at DESC, s.id DESC) END AS candidate_rank"),
          "the candidates are not numbered by likes, then newest, then id",
        );
      });

      it(`counts likes now for the lead list, not at the ranking clock: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.match(sql, /\(SELECT count\(\*\) FROM video_likes l WHERE l\.video_id = v\.id\) >= \?::int\) AS is_candidate/);
      });

      it(`clamps the distance so one bad row cannot fail a page: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(sql.includes("asin(least(1::float8, sqrt(greatest(0::float8,"), "the distance is not clamped");
      });
    }
  }

  for (const { who, viewer } of VIEWERS) {
    it(`scores the cursor with the same expression as the page and reads its place from feed_videos alone: ${who}`, async () => {
      const sql = folded((await nearPage(viewer, CURSOR)).text);
      const firstPageSql = folded((await nearPage(viewer, null)).text);
      const scoreOf = (text: string) => text.match(/(-ln\(.+?\)) AS rank_key/)?.[1];
      const page = scoreOf(sql);
      const place = sql.match(/> \(p\.cursor_slot, \(SELECT (-ln\(.+?\)) FROM feed_videos k WHERE k\.id = \?::uuid\), \?::uuid\)/);
      assert.ok(page, "the page's score was not found");
      assert.ok(place?.[1], "the cursor's score was not found");
      assert.equal(place[1].replace(/\bk\./g, "v."), page);
      assert.equal(scoreOf(firstPageSql), page, "the first page scores with another expression than the page after a cursor");
      assert.doesNotMatch(place[0], /user_blocks|reports|\bs\./);
    });
  }

  for (const { where, cursor } of CURSORS) {
    it(`asks a guest the same text as a viewer, with null where the viewer was: ${where}`, async () => {
      const asAViewer = await nearPage(VIEWER, cursor);
      const asAGuest = await nearPage(null, cursor);
      assert.equal(asAGuest.text, asAViewer.text);
      assert.deepEqual(
        asAViewer.values.map((value) => (value === VIEWER ? null : value)),
        asAGuest.values,
      );
      assert.deepEqual(asAGuest.values, valuesOfNear(null, cursor));
    });
  }

  for (const { where, cursor } of CURSORS) {
    it(`runs today's statement when there is no position, no seed, or a lead count of 0: ${where}`, async () => {
      resetFakeNeon();
      await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", VIEWER, SEED, NOW, null);
      assert.ok(statement(RANKED), "no position: ADR-022's ranked statement was not run");
      assert.equal(statement(NEAR), undefined);

      resetFakeNeon();
      await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", VIEWER, SEED, NOW, POSITION, { ...FEED_NEAR, leadCount: 0 });
      assert.ok(statement(RANKED), "a lead count of 0: ADR-022's ranked statement was not run");
      assert.equal(statement(NEAR), undefined);

      resetFakeNeon();
      await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", VIEWER, null, NOW, POSITION);
      assert.equal(queries.length, 1);
      const sql = folded(queries[0].text);
      assert.match(sql, UNRANKED_ORDER);
      assert.doesNotMatch(sql, /rank_key|lead_slot/);
    });

    it(`binds the numbers it is given: ${where}`, async () => {
      resetFakeNeon();
      await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", VIEWER, SEED, NOW, POSITION, { leadCount: 2, radiusKm: 5, minLikes: 3 });
      const near = statement(NEAR);
      assert.ok(near, "no near statement was run");
      assert.deepEqual(
        near.values,
        cursor === null
          ? [2, 2, ...score(VIEWER), 13.76, 13.76, 100.5, 5, 3, "TH", "TH", VIEWER, VIEWER, VIEWER, 2]
          : [2, 2, cursor, 2, 2, 2, ...score(VIEWER), 13.76, 13.76, 100.5, 5, 3, "TH", "TH", VIEWER, VIEWER, VIEWER, ...score(VIEWER), cursor, cursor, 2],
      );
    });
  }
});

describe("GET /v1/feed with a position", () => {
  beforeEach(() => resetFakeNeon());

  for (const { who, viewer } of VIEWERS) {
    it(`reads the header on /v1/feed, rounds it again and binds it: ${who}`, async () => {
      script();
      const res = await getFeed("/v1/feed?limit=2&country=TH&seed=4242", { "X-Viewer-Position": "13.756331,100.501762" }, viewer);
      assert.equal(res.status, 200);
      assert.equal(queries.length, viewer === null ? 1 : 3, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
      const near = statement(NEAR);
      assert.ok(near, "no near statement was run");
      // After the two lead counts and the nine placeholders of the score: latitude twice, then longitude.
      assert.deepEqual(near.values.slice(11, 14), [13.76, 13.76, 100.5]);
      assert.ok(!near.values.includes(13.756331) && !near.values.includes(100.501762), "the header was bound unrounded");
    });
  }

  const untouched = [
    { path: "/v1/feed?limit=2", header: "13.7,100.5" },
    { path: "/v1/map/clips?limit=2&seed=4242", header: "13.7,100.5" },
    { path: "/v1/map/clips?limit=2&seed=4242", header: "abc" },
  ];
  for (const { path, header } of untouched) {
    it(`leaves the feed without a seed and the map alone, whatever the header says: ${path} with ${JSON.stringify(header)}`, async () => {
      const without = await onlyStatement(path, {});
      const withHeader = await onlyStatement(path, { "X-Viewer-Position": header });
      assert.deepEqual(withHeader, without);
      const sql = folded(withHeader.text);
      assert.match(sql, UNRANKED_ORDER);
      assert.doesNotMatch(sql, /lead_slot|rank_key/);
    });
  }

  for (const path of ["/v1/feed?limit=2&seed=4242", "/v1/feed?limit=2"]) {
    it(`answers 400 for a bad position on /v1/feed and asks the database nothing: ${path}`, async () => {
      script();
      const res = await getFeed(path, { "X-Viewer-Position": "abc" });
      assert.equal(res.status, 400);
      assert.deepEqual(await res.json(), { error: MESSAGE });
      assert.equal(queries.length, 0);
    });
  }
});
