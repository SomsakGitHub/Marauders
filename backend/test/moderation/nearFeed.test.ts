import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";
import { FEED_NEAR, listFeedVideos } from "../../src/db/feed";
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
    assert.deepEqual({ ...FEED_NEAR }, { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 });
  });
  it("widens from the inner ring to the outer one", () => {
    const [inner, middle, outer] = FEED_NEAR.ringsKm;
    assert.ok(0 < inner && inner <= middle && middle <= outer);
  });
});

const SEED = "4242";
const NOW = new Date("2026-12-12T14:37:12.000Z");
const CLOCK = "2026-12-12T14:00:00.000Z"; // NOW rounded down to the hour: what the shuffle of ADR-022 binds, and the near statements must not
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const COLUMNS = ["id", "stream_url", "latitude", "longitude", "author_name", "avatar_url", "caption", "audio_assessment", "photo_urls", "country", "like_count", "comment_count"];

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
const NEAR_ORDER = "ORDER BY p\\.lead_slot, p\\.dist_key, p\\.recent_key, p\\.id";
const L = FEED_NEAR.leadCount;
// What the near statements bind for listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW, POSITION), which names no sex,
// in the order the SQL writes them: the lead places, the two inner rings, the outer ring and the minimum of likes, the viewer's position,
// the country twice, the author's sex twice (null), the viewer three times (the hidden rule), and for a page after a cursor the cursor's
// own place (its position again, then its id).
// The rings are read inside the function, so a module that fails to load can never hide a test that was meant to run.
const base = (viewer: string | null) => {
  const [r1, r2, r3] = FEED_NEAR.ringsKm;
  return [r1, r2, r3, FEED_NEAR.minLikes, 13.76, 13.76, 100.5, "TH", "TH", null, null, viewer, viewer, viewer];
};
const valuesOfNear = (viewer: string | null, cursor: string | null) =>
  cursor === null
    ? [L, L, ...base(viewer), 2]
    : [L, L, cursor, L, L, L, ...base(viewer), 13.76, 13.76, 100.5, cursor, 2];

async function nearPage(viewer: string | null, cursor: string | null, seed: string = SEED, now: Date = NOW): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, seed, now, POSITION);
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

      it(`numbers the candidates by ring, then likes, then distance, then newest, then id, and only the candidates: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(
          sql.includes(
            "CASE WHEN n.is_candidate THEN row_number() OVER (PARTITION BY n.is_candidate ORDER BY (CASE WHEN n.dist_km <= ?::float8 THEN 1 WHEN n.dist_km <= ?::float8 THEN 2 ELSE 3 END), n.like_count DESC, n.dist_km, n.created_at DESC, n.id DESC) END AS candidate_rank",
          ),
          "the candidates are not numbered by ring, likes, distance, newest and id",
        );
      });

      it(`makes a candidate of a post inside the outer ring with enough likes, and gives the lead places 1 to the lead count and everyone else the next place: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(sql.includes("COALESCE(s.dist_km <= ?::float8 AND s.like_count >= ?::int, false) AS is_candidate"), "is_candidate is not the outer ring and the minimum of likes");
        assert.ok(
          sql.includes("CASE WHEN t.candidate_rank <= ?::int THEN t.candidate_rank ELSE ?::int + 1 END AS lead_slot"),
          "lead_slot is not 1 to the lead count for a lead and the next place for everybody else",
        );
      });

      it(`counts likes now, with no clock: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(sql.includes("(SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count"), "likes are not counted now");
        assert.doesNotMatch(sql, /l\.created_at/);
      });

      it(`clamps the distance and measures it only for a post that has both coordinates: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(sql.includes("asin(least(1::float8, sqrt(greatest(0::float8,"), "the distance is not clamped");
        assert.match(
          sql,
          /CASE WHEN v\.latitude IS NOT NULL AND v\.longitude IS NOT NULL THEN \(2 \* 6371\.0088::float8 \* asin\(least\(1::float8, sqrt\(greatest\(0::float8, .+? END AS dist_km/,
          "a post with one coordinate missing is not left out of the distance",
        );
      });

      it(`orders everyone else by distance, a post without coordinates after them, then newest: ${where} for ${who}`, async () => {
        const sql = folded((await nearPage(viewer, cursor)).text);
        assert.ok(sql.includes("COALESCE(n.dist_km, 'Infinity'::float8) AS dist_key"), "a post without coordinates does not come last");
        assert.ok(sql.includes("-extract(epoch FROM n.created_at) AS recent_key"), "newest is not first among posts at one distance");
      });

      it(`does not read the seed, the ranking clock or the boosts, so another seed or another hour asks the same question: ${where} for ${who}`, async () => {
        const near = await nearPage(viewer, cursor);
        assert.doesNotMatch(folded(near.text), /rank_key|user_follows|md5|\bln\(|power\(0\.5/);
        assert.ok(!near.values.includes(SEED) && !near.values.includes(CLOCK), "the seed or the clock is bound");
        const other = await nearPage(viewer, cursor, "7", new Date("2026-12-13T03:10:00.000Z"));
        assert.deepEqual(other, near);
      });
    }
  }

  for (const { who, viewer } of VIEWERS) {
    it(`reads the cursor's place from feed_videos alone, with the page's own distance expression: ${who}`, async () => {
      const sql = folded((await nearPage(viewer, CURSOR)).text);
      const page = sql.match(/(CASE WHEN v\.latitude IS NOT NULL AND v\.longitude IS NOT NULL THEN .+? END) AS dist_km/);
      const place = sql.match(
        /> \(SELECT p\.cursor_slot, COALESCE\((CASE WHEN k\.latitude IS NOT NULL AND k\.longitude IS NOT NULL THEN .+? END), 'Infinity'::float8\), -extract\(epoch FROM k\.created_at\), k\.id FROM feed_videos k WHERE k\.id = \?::uuid\)/,
      );
      assert.ok(page?.[1], "the page's distance was not found");
      assert.ok(place?.[1], "the cursor's place was not found");
      assert.equal(place[1].replace(/\bk\./g, "v."), page[1]);
      assert.ok(sql.includes("WHERE (p.lead_slot, p.dist_key, p.recent_key, p.id) > (SELECT p.cursor_slot,"), "the page is not cut after the cursor's four keys");
      // The cursor's own place is not run through the hidden rule: a post the viewer hid is still a place to page from.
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
      await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", VIEWER, SEED, NOW, POSITION, { leadCount: 3, ringsKm: [1, 2, 4], minLikes: 7 });
      const near = statement(NEAR);
      assert.ok(near, "no near statement was run");
      assert.deepEqual(
        near.values,
        cursor === null
          ? [3, 3, 1, 2, 4, 7, 13.76, 13.76, 100.5, "TH", "TH", null, null, VIEWER, VIEWER, VIEWER, 2]
          : [3, 3, cursor, 3, 3, 3, 1, 2, 4, 7, 13.76, 13.76, 100.5, "TH", "TH", null, null, VIEWER, VIEWER, VIEWER, 13.76, 13.76, 100.5, cursor, 2],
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
      // After the two lead counts, the three rings and the minimum of likes: latitude twice, then longitude.
      assert.deepEqual(near.values.slice(6, 9), [13.76, 13.76, 100.5]);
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
