import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { encodeFollowListCursor } from "../../src/routes/followLists";
import { FRIEND_LOCATION_LIMIT } from "../../src/routes/friendLocations";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { ALICE, VIEWER, assertHiddenRule, blockRule, call, folded, statement, tokenFor } from "./support";

// Where a cursor stops: a follow time as the Worker reads it back (to_char, microseconds kept), and the account's handle.
const T2 = "2026-11-01T10:30:00.000000Z";
const CURSOR = encodeFollowListCursor({ followedAt: T2, handle: "@carol" });

// The statements these routes run, told apart by their SQL text. The owner lookup is the one that selects an account's id
// by handle; its WHERE is pinned by the tests below. A page reads user_follows as `f` and, in a subquery for the follow
// state, as `mine`; the friend pins read `mine` joined to `theirs`.
const OWNER = /^\s*SELECT (?:u\.)?id FROM app_users\b/;
const PAGE = /FROM user_follows f\b/;
const VIEWER_ROW = /AS located FROM app_users/;
const PINS = /FROM user_follows mine\s+JOIN user_follows theirs/;
const FOLLOW = /INSERT INTO user_follows|DELETE FROM user_follows/;

type Script = { ownerRows?: unknown[]; pageRows?: unknown[]; viewerRows?: unknown[]; pinRows?: unknown[]; followRows?: unknown[] };

/** Answers each statement these routes run, with the rate limit's counter letting everything through. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: 1 }];
    if (OWNER.test(query.text)) return s.ownerRows ?? [{ id: ALICE }];
    if (PAGE.test(query.text)) return s.pageRows ?? [];
    if (VIEWER_ROW.test(query.text)) return s.viewerRows ?? [{ shares_location: true, located: true }];
    if (PINS.test(query.text)) return s.pinRows ?? [];
    if (FOLLOW.test(query.text)) return s.followRows ?? [{ target_id: ALICE, follower_count: 1, viewer_following_count: 1 }];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function ran(): Query[] {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

function found(pattern: RegExp, what: string): Query {
  const query = statement(pattern);
  assert.ok(query, `no ${what} statement was run`);
  return query;
}

/**
 * What a statement that lists rows holds besides its WHERE: the page is cut by the one LIMIT, at the end of the one SELECT
 * that carries the rule. A CTE or a second LIMIT could cut the page before the rule filters it, which a text check of the
 * groups cannot see.
 */
function assertCutAfterTheRule(text: string, orderBy: string): void {
  const sql = folded(text);
  assert.doesNotMatch(sql, /\bWITH\b/i);
  assert.equal((sql.match(/\bLIMIT\b/g) ?? []).length, 1, "one LIMIT");
  assert.match(sql, new RegExp(`${orderBy} LIMIT \\?\\s*$`));
}

const LISTS = [
  { kind: "followers", orderBy: "ORDER BY f\\.created_at DESC, f\\.follower_user_id ASC" },
  { kind: "following", orderBy: "ORDER BY f\\.created_at DESC, f\\.followed_user_id ASC" },
] as const;

describe("GET /v1/users/:handle/followers and /following: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  for (const { kind, orderBy } of LISTS) {
    for (const cursor of [null, CURSOR]) {
      it(`/${kind} ${cursor === null ? "from the top" : "after a cursor"} hides a blocked account in the lookup and in the page, in 2 statements`, async () => {
        script({ pageRows: [{ handle: "@bob", avatar_url: null, followed_at: T2, followed_by_viewer: false, is_viewer: false }] });
        const res = await call("GET", `/v1/users/@alice/${kind}?limit=2${cursor === null ? "" : `&cursor=${cursor}`}`, await tokenFor(VIEWER));
        assert.equal(res.status, 200);
        assert.deepEqual(((await res.json()) as { items: { handle: string }[] }).items.map((item) => item.handle), ["@bob"]);

        // The statement budget: the profile's owner and one page, as before.
        assert.equal(ran().length, 2, ran().map((query) => query.text.trim().slice(0, 40)).join(" | "));
        const owner = found(OWNER, "owner lookup");
        const page = found(PAGE, "page");
        assert.deepEqual(ran(), [owner, page]);

        // The owner lookup: the handle, then the viewer in each direction of the block. A person is hidden by the block
        // test alone, so it reads no reports.
        assertHiddenRule(owner, { viewer: VIEWER, reports: "none" });
        assert.deepEqual(owner.values, ["@alice", VIEWER, VIEWER]);
        assert.match(folded(owner.text), blockRule("u.id"));

        // The page: the follow state and the viewer's own row, the profile's owner, the cursor (four values, null for none),
        // the rule's two, and the page size last. The text check cannot see which placeholder is which, so the whole array
        // is pinned, and the column each direction compares: the listed account.
        assertHiddenRule(page, { viewer: VIEWER, reports: "none" });
        assert.deepEqual(
          page.values,
          cursor === null
            ? [VIEWER, VIEWER, ALICE, null, null, null, null, VIEWER, VIEWER, 3]
            : [VIEWER, VIEWER, ALICE, T2, T2, T2, "@carol", VIEWER, VIEWER, 3],
        );
        assert.match(folded(page.text), blockRule("u.id"));
        assertCutAfterTheRule(page.text, orderBy);
      });
    }
  }

  it("answers 404 profile not found when the lookup finds no account, and never reads a page", async () => {
    for (const { kind } of LISTS) {
      resetFakeNeon();
      // A block between the viewer and the profile's account leaves the lookup no row, as an account that does not exist does.
      script({ ownerRows: [] });
      const res = await call("GET", `/v1/users/@alice/${kind}`, await tokenFor(VIEWER));
      assert.equal(res.status, 404, kind);
      const body = await res.text();
      assert.deepEqual(JSON.parse(body), { error: "profile not found" }, kind);
      assert.doesNotMatch(body, /block/i, `${kind}: not a word about blocking`);
      assert.equal(ran().length, 1, `${kind}: the lookup alone`);
      assert.equal(statement(PAGE), undefined, `${kind}: the page statement must not run`);
    }
  });

  it("reads the cursor's account by its handle without the rule, so an account the viewer has blocked since is still a place to page from", async () => {
    script();
    await call("GET", `/v1/users/@alice/followers?limit=2&cursor=${CURSOR}`, await tokenFor(VIEWER));
    const sql = folded(found(PAGE, "page").text);
    assert.match(sql, /COALESCE\(\s*\(SELECT id FROM app_users WHERE handle = \?\),\s*'00000000-0000-0000-0000-000000000000'::uuid\)/);
    assert.equal((sql.match(/\buser_blocks\b/g) ?? []).length, 1, "the rule is read once, for the rows of the page");
  });
});

describe("GET /v1/users/me/friend-locations: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  it("filters a blocked pair out of the pins itself, beside the mutual-follow join, in 2 statements", async () => {
    script({ pinRows: [{ handle: "@alice", avatar_url: null, latitude: 13.75, longitude: 100.5, location_updated_at: "2026-11-01T10:00:00.000Z" }] });
    const res = await call("GET", "/v1/users/me/friend-locations", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.deepEqual(((await res.json()) as { items: { handle: string }[] }).items.map((item) => item.handle), ["@alice"]);

    // The statement budget: the viewer's own row and the pins, and no rate limit (a session is all it needs).
    assert.equal(queries.length, 2, queries.map((query) => query.text.trim().slice(0, 40)).join(" | "));
    const pins = found(PINS, "pins");
    assert.equal(queries[1], pins);

    // A follow row that survived a race must reveal nothing, so the pins test the block themselves: the viewer in the
    // follow's filter, in each direction of the rule, and the page size last.
    assertHiddenRule(pins, { viewer: VIEWER, reports: "none" });
    assert.deepEqual(pins.values, [VIEWER, VIEWER, VIEWER, FRIEND_LOCATION_LIMIT]);
    const sql = folded(pins.text);
    assert.match(sql, blockRule("u.id"));
    // In the WHERE that holds the follow's filters, before the order and the LIMIT, so the LIMIT counts only pins the viewer may see.
    assert.match(
      sql,
      new RegExp(
        `WHERE mine\\.follower_user_id = \\?::uuid AND u\\.shares_location AND u\\.latitude IS NOT NULL AND u\\.longitude IS NOT NULL AND ${blockRule("u.id").source} ORDER BY u\\.location_updated_at DESC NULLS LAST, u\\.handle LIMIT \\?\\s*$`,
      ),
    );
    // Beside the mutual-follow join, not instead of it.
    assert.match(sql, /JOIN user_follows theirs ON theirs\.follower_user_id = mine\.followed_user_id AND theirs\.followed_user_id = mine\.follower_user_id/);
    assert.doesNotMatch(sql, /\bWITH\b/i);
  });

  for (const [who, viewerRow] of [
    ["does not share", { shares_location: false, located: true }],
    ["shares but has no location of their own yet", { shares_location: true, located: false }],
  ] as const) {
    it(`gives a viewer who ${who} no pins, from the first statement alone, as before`, async () => {
      script({ viewerRows: [viewerRow] });
      const res = await call("GET", "/v1/users/me/friend-locations", await tokenFor(VIEWER));
      assert.equal(res.status, 200);
      assert.deepEqual(await res.json(), { sharing: viewerRow.shares_location, located: viewerRow.located, items: [] });
      assert.equal(queries.length, 1, "the viewer's own row alone");
      assert.equal(statement(PINS), undefined, "the pins must not be read");
      // That statement reads only the viewer's own row, which no block hides from the viewer: it carries no rule.
      assert.deepEqual(queries[0].values, [VIEWER]);
      assert.doesNotMatch(queries[0].text, /user_blocks/);
    });
  }
});

describe("PUT and DELETE /v1/users/:handle/follow: the hidden rule", () => {
  beforeEach(() => resetFakeNeon());

  for (const method of ["PUT", "DELETE"]) {
    it(`${method} finds the account only when no block joins it and the viewer, in 1 statement`, async () => {
      script();
      const res = await call(method, "/v1/users/@alice/follow", await tokenFor(VIEWER));
      assert.equal(res.status, 200);

      // The statement budget: one statement besides the rate limit's counter, as before.
      assert.equal(ran().length, 1, ran().map((query) => query.text.trim().slice(0, 40)).join(" | "));
      assert.equal(queries.length, 2, "the rate limit's counter and the follow");
      const write = found(FOLLOW, "follow");

      assertHiddenRule(write, { viewer: VIEWER, reports: "none" });
      // The handle, then the viewer in each direction of the rule; after them what the follow itself binds: the viewer
      // twice in the insert (PUT) or once in the delete, and once in the viewer's own count.
      assert.deepEqual(
        write.values,
        method === "PUT" ? ["@alice", VIEWER, VIEWER, VIEWER, VIEWER, VIEWER] : ["@alice", VIEWER, VIEWER, VIEWER, VIEWER],
      );
      // The rule is in the `target` CTE that every other part of the statement reads, so a hidden account is no target:
      // nothing is inserted or deleted for it, and the answer's `target_id` is null.
      assert.match(
        folded(write.text),
        new RegExp(`^\\s*WITH target AS \\(SELECT u\\.id FROM app_users u WHERE u\\.handle = \\? AND ${blockRule("u.id").source}\\),`),
      );
    });

    it(`${method} answers the existing 404 profile not found when the statement finds no target, and says nothing of blocking`, async () => {
      // A block between the viewer and the account leaves the `target` CTE empty: the one row the statement answers has no id.
      script({ followRows: [{ target_id: null, follower_count: 0, viewer_following_count: 2 }] });
      const res = await call(method, "/v1/users/@alice/follow", await tokenFor(VIEWER));
      assert.equal(res.status, 404);
      const body = await res.text();
      assert.deepEqual(JSON.parse(body), { error: "profile not found" });
      assert.doesNotMatch(body, /block/i, "not a word about blocking");
      assert.equal(ran().length, 1, "the follow statement alone, and no second look");
    });
  }
});

describe("the follow lists, the friend pins and the follow writes serve no guest", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 401 to a request without a session or with a bad one, and asks the database nothing", async () => {
    script();
    for (const [method, path] of [
      ["GET", "/v1/users/@alice/followers"],
      ["GET", "/v1/users/@alice/following"],
      ["GET", "/v1/users/me/friend-locations"],
      ["PUT", "/v1/users/@alice/follow"],
      ["DELETE", "/v1/users/@alice/follow"],
    ]) {
      for (const token of [null, "not-a-token"]) {
        assert.equal((await call(method, path, token)).status, 401, `${method} ${path} ${token}`);
      }
    }
    // So the rule always binds a real viewer, and these statements have no guest variant to test.
    assert.equal(queries.length, 0, "nothing may reach the database");
  });
});
