import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { listFeedVideos } from "../src/db/feed";
import worker from "../src/index";
import { FeedValidationError, parseFeedAuthorSex, type Sex } from "../src/validation";
import { queries, resetFakeNeon, respondWith, type Query } from "./fakes/neon";
import { VIDEO, VIEWER, env, folded, tokenFor } from "./moderation/support";

// The feed's filter by the sex of a post's author: the header `X-Feed-Author-Sex`, read by `parseFeedAuthorSex` and bound by
// `listFeedVideos` beside the country filter in each of its six statements. The fake driver never runs SQL, so a statement
// is proved here by its text and by the values bound to it; what the SQL does on a real engine is shown by the PGlite proof
// of the filter, not by this file.

const MESSAGE = "author sex must be male, female or other";
const SEED = "4242";
const NOW = new Date("2026-12-12T14:37:12.000Z");
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const POSITION = { latitude: 13.76, longitude: 100.5 };

describe("parseFeedAuthorSex", () => {
  it("is null when the header is absent or empty", () => {
    assert.equal(parseFeedAuthorSex(null), null);
    assert.equal(parseFeedAuthorSex(""), null);
  });

  it("keeps each of the three codes as it is", () => {
    assert.equal(parseFeedAuthorSex("male"), "male");
    assert.equal(parseFeedAuthorSex("female"), "female");
    assert.equal(parseFeedAuthorSex("other"), "other");
  });

  // The header reaches the Worker as the text of one header: another case, a space, a list and anything else are refused.
  const refused = ["Male", "FEMALE", " female", "female ", "female,male", "woman", "1", "x".repeat(40)];
  for (const raw of refused) {
    it(`refuses ${JSON.stringify(raw)} with a 400 and one message`, () => {
      assert.throws(
        () => parseFeedAuthorSex(raw),
        (error) => error instanceof FeedValidationError && error.status === 400 && error.message === MESSAGE,
      );
    });
  }

  // One fixed message cannot echo what was sent, and equality with it is the proof for every value above. These are the
  // values the message does not hold by itself: " female" and "female " are inside it by chance (", female or"), so a
  // "does not contain" check could not pass for them with the right message.
  for (const raw of refused.filter((value) => !MESSAGE.includes(value))) {
    it(`never repeats ${JSON.stringify(raw)}`, () => {
      assert.throws(
        () => parseFeedAuthorSex(raw),
        (error) => error instanceof FeedValidationError && !error.message.includes(raw),
      );
    });
  }
});

type Mode = { name: string; seed: string | null; position: typeof POSITION | null; alias: "u" | "s" };
/** The three orders of the feed. The ranked statements filter a derived table called `s`; the other two filter `u` itself. */
const MODES: Mode[] = [
  { name: "newest first", seed: null, position: null, alias: "u" },
  { name: "ranked", seed: SEED, position: null, alias: "s" },
  { name: "nearest first", seed: SEED, position: POSITION, alias: "u" },
];
const CURSORS: { where: string; cursor: string | null }[] = [
  { where: "the first page", cursor: null },
  { where: "a page after a cursor", cursor: CURSOR },
];
const FILTERS: { what: string; sex: Sex | null; country: string | null }[] = [
  { what: "a sex alone", sex: "female", country: null },
  { what: "a country alone", sex: null, country: "TH" },
  { what: "a sex and a country", sex: "female", country: "TH" },
  { what: "no filter", sex: null, country: null },
];

/** The one statement `listFeedVideos` runs for a page. */
async function listed(mode: Mode, cursor: string | null, sex: Sex | null, country: string | null): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, country, VIEWER, mode.seed, NOW, mode.position, undefined, sex);
  assert.equal(queries.length, 1, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
  return queries[0];
}

/**
 * One filter's predicate in a statement: where it sits in the folded text, the place in the value list of its first
 * placeholder (the second is the next), and what the two are bound to.
 */
type Predicate = { alias: string; start: number; end: number; ordinal: number; values: unknown[] };

/**
 * Every predicate `(?::text IS NULL OR <alias>.<column> = ?)` of the statement. The n-th `?` of the text is the n-th value
 * of the list, so the place of a predicate's placeholders is read from the text (the `?` before it), not counted by hand.
 */
function predicatesOn(query: Query, column: "sex" | "country"): Predicate[] {
  const sql = folded(query.text);
  const pattern = new RegExp(`\\(\\?::text IS NULL OR ([us])\\.${column} = \\?\\)`, "g");
  return [...sql.matchAll(pattern)].map((match) => {
    const start = match.index;
    const ordinal = (sql.slice(0, start).match(/\?/g) ?? []).length;
    return { alias: match[1], start, end: start + match[0].length, ordinal, values: query.values.slice(ordinal, ordinal + 2) };
  });
}

// The two predicates, as the source of a regular expression, for the statements that are pinned around them.
const COUNTRY = (alias: string) => `\\(\\?::text IS NULL OR ${alias}\\.country = \\?\\)`;
const SEX = (alias: string) => `\\(\\?::text IS NULL OR ${alias}\\.sex = \\?\\)`;
const JOIN = "LEFT JOIN app_users u ON u\\.id = v\\.owner_user_id";
const BLOCK_RULE = "NOT EXISTS \\(SELECT 1 FROM user_blocks b";

describe("the six statements of listFeedVideos", () => {
  beforeEach(() => resetFakeNeon());

  for (const mode of MODES) {
    for (const { where, cursor } of CURSORS) {
      for (const { what, sex, country } of FILTERS) {
        it(`holds one sex predicate beside the country one, in the same WHERE, and binds both: ${mode.name}, ${where}, ${what}`, async () => {
          const query = await listed(mode, cursor, sex, country);
          const sql = folded(query.text);
          assert.equal((sql.match(/\?/g) ?? []).length, query.values.length, "a placeholder for each value");

          const bySex = predicatesOn(query, "sex");
          const byCountry = predicatesOn(query, "country");
          assert.equal(bySex.length, 1, "exactly one sex predicate");
          assert.equal(byCountry.length, 1, "exactly one country predicate");
          const [sexPredicate] = bySex;
          const [countryPredicate] = byCountry;
          assert.equal(sexPredicate.alias, mode.alias, "the sex is read where the country is");
          assert.equal(countryPredicate.alias, mode.alias);

          // Both placeholders of each predicate hold its value, and a filter that is off holds null.
          assert.deepEqual(sexPredicate.values, [sex, sex]);
          assert.deepEqual(countryPredicate.values, [country, country]);
          if (sex !== null) {
            assert.equal(query.values.filter((value) => value === sex).length, 2, "the sex is bound nowhere else");
          }

          // The same WHERE: nothing that opens or leaves one (a SELECT, a FROM, a WHERE, a window) lies between the two
          // predicates, and what joins them is an AND, so both filters hold at once. In the nearest-first statements this
          // WHERE is the innermost one: the lead slots' window, which comes earlier in the text, numbers the rows it keeps.
          const [first, second] = sexPredicate.start < countryPredicate.start ? [sexPredicate, countryPredicate] : [countryPredicate, sexPredicate];
          const between = sql.slice(first.end, second.start);
          assert.doesNotMatch(between, /\b(SELECT|FROM|WHERE)\b|OVER \(/);
          assert.equal(between, " AND ");
        });
      }
    }

    it(`asks one text whatever the filter is: ${mode.name}`, async () => {
      for (const { where, cursor } of CURSORS) {
        const texts = new Set<string>();
        for (const { sex, country } of FILTERS) {
          texts.add((await listed(mode, cursor, sex, country)).text);
        }
        assert.equal(texts.size, 1, `the text changes with the filter: ${where}`);
      }
    });
  }

  // Where each statement keeps the pair, pinned around it: the fake driver runs no SQL, and a predicate in the wrong WHERE
  // (above the lead slots' window, in a SELECT list, or OR'd with another condition) would still read as "present".
  it("newest first: the pair is the first condition of the WHERE, ahead of the page's cursor and the hidden rule", async () => {
    const first = folded((await listed(MODES[0], null, "female", "TH")).text);
    assert.match(first, new RegExp(`${JOIN} WHERE ${COUNTRY("u")} AND ${SEX("u")} AND ${BLOCK_RULE}`));
    const after = folded((await listed(MODES[0], CURSOR, "female", "TH")).text);
    assert.match(after, new RegExp(`${JOIN} WHERE ${COUNTRY("u")} AND ${SEX("u")} AND \\(v\\.sort_order, v\\.created_at, v\\.id\\) < \\(`));
  });

  it("ranked: the pair filters the derived table s in the outer WHERE, ahead of the cursor and the hidden rule", async () => {
    const first = folded((await listed(MODES[1], null, "female", "TH")).text);
    assert.match(first, new RegExp(`\\) s WHERE ${COUNTRY("s")} AND ${SEX("s")} AND ${BLOCK_RULE}`));
    const after = folded((await listed(MODES[1], CURSOR, "female", "TH")).text);
    assert.match(after, new RegExp(`\\) s WHERE ${COUNTRY("s")} AND ${SEX("s")} AND \\(s\\.rank_key, s\\.id\\) > \\(`));
  });

  it("ranked: the derived table selects the sex the outer WHERE reads", async () => {
    for (const { where, cursor } of CURSORS) {
      const sql = folded((await listed(MODES[1], cursor, "female", null)).text);
      const derivedTable = sql.slice(sql.indexOf("FROM ("), sql.indexOf("FROM feed_videos v"));
      assert.match(derivedTable, /\bu\.sex\b/, where);
    }
  });

  it("nearest first: the pair sits in the innermost WHERE with the hidden rule, so a post filtered out takes no lead slot", async () => {
    for (const { where, cursor } of CURSORS) {
      const sql = folded((await listed(MODES[2], cursor, "female", "TH")).text);
      assert.match(sql, new RegExp(`${JOIN} WHERE ${COUNTRY("u")} AND ${SEX("u")} AND ${BLOCK_RULE}`), where);
    }
  });
});

const clip = { id: VIDEO, stream_url: "https://media.test/clip.m3u8", latitude: null, longitude: null, country: "TH", author_name: "@alice", avatar_url: null, caption: null, audio_assessment: null, like_count: 0, comment_count: 0 };
/** One clip for the statement that lists clips, ranked or not; nothing for a viewer's likes and author relations. */
function script(): void {
  respondWith((query) => {
    if (/FROM video_likes WHERE user_id/.test(query.text) || /AS posted_by_viewer/.test(query.text)) return [];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return [clip];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

async function getFeed(path: string, headers: Record<string, string>, viewer: string | null = null): Promise<Response> {
  const auth: Record<string, string> = viewer === null ? {} : { Authorization: `Bearer ${await tokenFor(viewer)}` };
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

/** What the list statement of a request binds as the sex: the two placeholders of its predicate, which must agree. */
function boundSex(query: Query): unknown {
  const found = predicatesOn(query, "sex");
  assert.equal(found.length, 1, "the list statement carries one sex predicate");
  assert.equal(found[0].values[0], found[0].values[1], "both placeholders of the sex predicate hold one value");
  return found[0].values[0];
}

const REQUESTS: { name: string; path: string; headers: Record<string, string> }[] = [
  { name: "newest first", path: "/v1/feed?limit=2&country=TH", headers: {} },
  { name: "ranked", path: "/v1/feed?limit=2&country=TH&seed=4242", headers: {} },
  { name: "nearest first", path: "/v1/feed?limit=2&country=TH&seed=4242", headers: { "X-Viewer-Position": "13.756331,100.501762" } },
];

describe("GET /v1/feed with the header X-Feed-Author-Sex", () => {
  beforeEach(() => resetFakeNeon());

  for (const { name, path, headers } of REQUESTS) {
    it(`binds the sex the header names, and null without it or with an empty one: ${name}`, async () => {
      assert.equal(boundSex(await onlyStatement(path, { ...headers, "X-Feed-Author-Sex": "female" })), "female");
      assert.equal(boundSex(await onlyStatement(path, headers)), null);
      assert.equal(boundSex(await onlyStatement(path, { ...headers, "X-Feed-Author-Sex": "" })), null);
    });

    it(`changes only the two values of the sex predicate: ${name}`, async () => {
      const without = await onlyStatement(path, headers);
      const withHeader = await onlyStatement(path, { ...headers, "X-Feed-Author-Sex": "female" });
      assert.equal(withHeader.text, without.text, "the same text for every filter");
      const found = predicatesOn(withHeader, "sex");
      assert.equal(found.length, 1, "the list statement carries one sex predicate");
      const { ordinal } = found[0];
      assert.deepEqual(
        withHeader.values,
        without.values.map((value, place) => (place === ordinal || place === ordinal + 1 ? "female" : value)),
      );
      // Both filters at once: the country is still bound where it was.
      const byCountry = predicatesOn(withHeader, "country");
      assert.equal(byCountry.length, 1, "the list statement carries one country predicate");
      assert.deepEqual(byCountry[0].values, ["TH", "TH"]);
    });
  }

  it("takes each of the three codes", async () => {
    for (const code of ["male", "female", "other"]) {
      assert.equal(boundSex(await onlyStatement("/v1/feed?limit=2", { "X-Feed-Author-Sex": code })), code, code);
    }
  });

  it("runs the same three statements for a signed-in viewer, the list binding the sex", async () => {
    resetFakeNeon();
    script();
    const res = await getFeed("/v1/feed?limit=2&seed=4242", { "X-Feed-Author-Sex": "other" }, VIEWER);
    assert.equal(res.status, 200);
    assert.equal(queries.length, 3, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
    assert.equal(boundSex(queries[0]), "other");
    assert.match(queries[1].text, /FROM video_likes WHERE user_id/);
    assert.match(queries[2].text, /AS posted_by_viewer/);
  });

  // " female" and "female " are not here: a request header loses the space around its value on the way in.
  const bad = ["Male", "FEMALE", "female,male", "woman", "1", "x".repeat(40)];
  for (const path of ["/v1/feed?limit=2", "/v1/feed?limit=2&seed=4242"]) {
    for (const value of bad) {
      it(`answers 400 for the header ${JSON.stringify(value)} and asks the database nothing: ${path}`, async () => {
        script();
        const res = await getFeed(path, { "X-Feed-Author-Sex": value });
        assert.equal(res.status, 400);
        const text = await res.text();
        assert.deepEqual(JSON.parse(text), { error: MESSAGE });
        assert.ok(!text.includes(value), "the value is not repeated");
        assert.equal(queries.length, 0);
      });
    }
  }

  it("answers 400 before any query for a bad header on a nearest-first request, and for a signed-in viewer", async () => {
    script();
    const asGuest = await getFeed("/v1/feed?limit=2&seed=4242", { "X-Feed-Author-Sex": "woman", "X-Viewer-Position": "13.7,100.5" });
    assert.equal(asGuest.status, 400);
    assert.deepEqual(await asGuest.json(), { error: MESSAGE });
    const asViewer = await getFeed("/v1/feed?limit=2", { "X-Feed-Author-Sex": "woman" }, VIEWER);
    assert.equal(asViewer.status, 400);
    assert.deepEqual(await asViewer.json(), { error: MESSAGE });
    assert.equal(queries.length, 0);
  });

  it("refuses a header sent twice, which reads as a list", async () => {
    script();
    const headers = new Headers();
    headers.append("X-Feed-Author-Sex", "female");
    headers.append("X-Feed-Author-Sex", "male");
    const res = await worker.fetch(new Request("https://api.test/v1/feed?limit=2", { method: "GET", headers }), env);
    assert.equal(res.status, 400);
    assert.deepEqual(await res.json(), { error: MESSAGE });
    assert.equal(queries.length, 0);
  });

  it("logs neither the sex nor the country, on an answer, a refusal or a database that fails", async (t) => {
    const lines: string[] = [];
    for (const name of ["log", "info", "warn", "error", "debug"] as const) {
      t.mock.method(console, name, (...args: unknown[]) => {
        lines.push(args.map(String).join(" "));
      });
    }
    script();
    assert.equal((await getFeed("/v1/feed?limit=2&country=TH", { "X-Feed-Author-Sex": "female" })).status, 200);
    assert.equal((await getFeed("/v1/feed?limit=2&country=TH", { "X-Feed-Author-Sex": "woman" })).status, 400);
    respondWith(() => {
      throw new Error("database failure");
    });
    assert.equal((await getFeed("/v1/feed?limit=2&country=TH", { "X-Feed-Author-Sex": "female" })).status, 500);
    assert.doesNotMatch(lines.join("\n"), /female|woman|\bTH\b/);
  });
});

describe("GET /v1/map/clips and the header X-Feed-Author-Sex", () => {
  beforeEach(() => resetFakeNeon());

  // The map reads the same handler as the feed but not the header, as it does not read the seed or the position: a pin is
  // never filtered by it, and a header the feed would refuse is not even looked at.
  for (const path of ["/v1/map/clips?limit=2&country=TH", "/v1/map/clips?limit=2&country=TH&seed=4242"]) {
    for (const value of ["female", "woman", ""]) {
      it(`binds null and answers 200, whatever the header says: ${path} with ${JSON.stringify(value)}`, async () => {
        const without = await onlyStatement(path, {});
        const withHeader = await onlyStatement(path, { "X-Feed-Author-Sex": value });
        assert.equal(boundSex(withHeader), null);
        assert.deepEqual(withHeader, without);
      });
    }
  }
});
