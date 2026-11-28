import assert from "node:assert/strict";
import { beforeEach, describe, it, mock } from "node:test";

import { BLOCK_LIST_LIMIT } from "../../src/db/blocks";
import { handleBlockChange, handleBlockList } from "../../src/routes/blocks";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import { ALICE, VIEWER, call, databaseError, folded, statement, tokenFor } from "./support";

const LETTERED_VIEWER = "abcdef01-2345-4678-8abc-def012345678";

type Script = {
  /** The `target_id` the block and unblock statements answer: an account's id, or null for no such account. */
  targetId?: string | null;
  changeError?: Error;
  listRows?: unknown[];
  listError?: Error;
  rateCount?: number;
};

/** Answers each statement the routes run, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (/INSERT INTO user_blocks|DELETE FROM user_blocks/.test(query.text)) {
      if (s.changeError) throw s.changeError;
      return [{ target_id: s.targetId === undefined ? ALICE : s.targetId }];
    }
    if (/FROM user_blocks b/.test(query.text)) {
      if (s.listError) throw s.listError;
      return s.listRows ?? [];
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** Every statement a request ran except the rate limit's counter. */
function writes() {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

describe("PUT /v1/users/:handle/block", () => {
  beforeEach(() => resetFakeNeon());

  it("blocks an account and ends the follows between the two, in one statement", async () => {
    script();
    const res = await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), { blocked: true });
    assert.equal(writes().length, 1, "one statement besides the rate limit's");
    const [write] = writes();
    assert.ok(write.values.includes(VIEWER) && write.values.includes("@alice"));
    assert.match(write.text, /INSERT INTO user_blocks/);
    assert.match(write.text, /ON CONFLICT/);
    assert.match(write.text, /DELETE FROM user_follows/);
  });

  it("writes the block row as the viewer's, for the account the handle names, and nothing for the viewer's own handle", async () => {
    script();
    await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    const text = folded(writes()[0].text);
    // A repeated block inserts nothing and is not an error.
    assert.match(text, /INSERT INTO user_blocks \(blocker_user_id, blocked_user_id\) SELECT \?::uuid, id FROM to_block ON CONFLICT \(blocker_user_id, blocked_user_id\) DO NOTHING/);
    // The viewer's own handle writes nothing: the table refuses a block of oneself, and the statement must not try.
    assert.match(text, /to_block AS \(SELECT id FROM target WHERE id <> \?::uuid\)/);
    assert.deepEqual(writes()[0].values, ["@alice", VIEWER, VIEWER, VIEWER, VIEWER]);
  });

  it("removes the follows in both directions, and only between the two", async () => {
    script();
    await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    const text = folded(writes()[0].text);
    assert.match(text, /DELETE FROM user_follows WHERE \(follower_user_id = \?::uuid AND followed_user_id IN \(SELECT id FROM to_block\)\) OR \(follower_user_id IN \(SELECT id FROM to_block\) AND followed_user_id = \?::uuid\)/);
    // The cleanup does not wait for the insert, so a block that already exists clears a follow that came back.
    assert.doesNotMatch(text, /FROM added_block|FROM removed_follows/);
    // The answer is the target alone: whether a row was written or deleted changes nothing about it.
    assert.match(text, /SELECT \(SELECT id FROM target\) AS target_id\s*$/);
  });

  it("answers a second PUT the same, and ends the follows again", async () => {
    script();
    const token = await tokenFor(VIEWER);
    for (let attempt = 0; attempt < 2; attempt += 1) {
      const res = await call("PUT", "/v1/users/@alice/block", token);
      assert.equal(res.status, 200);
      assert.deepEqual(await res.json(), { blocked: true });
    }
    assert.equal(writes().length, 2);
    for (const write of writes()) assert.match(write.text, /DELETE FROM user_follows/);
  });

  it("finds the account by its handle whatever the case, with or without the @", async () => {
    for (const path of ["/v1/users/%40Alice/block", "/v1/users/Alice/block", "/v1/users/ALICE/block", "/v1/users/@alice/block"]) {
      resetFakeNeon();
      script();
      assert.equal((await call("PUT", path, await tokenFor(VIEWER))).status, 200, path);
      assert.ok(statement(/INSERT INTO user_blocks/)?.values.includes("@alice"), path);
    }
  });
});

describe("DELETE /v1/users/:handle/block", () => {
  beforeEach(() => resetFakeNeon());

  it("takes back the viewer's block of the account and nothing else", async () => {
    script();
    const res = await call("DELETE", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), { blocked: false });
    assert.equal(writes().length, 1, "one statement besides the rate limit's");
    const [removal] = writes();
    assert.deepEqual(removal.values, ["@alice", VIEWER]);
    assert.match(folded(removal.text), /DELETE FROM user_blocks WHERE blocker_user_id = \?::uuid AND blocked_user_id = \(SELECT id FROM target\)/);
    // An unblock gives no follow back: it touches the block row alone.
    assert.doesNotMatch(removal.text, /user_follows|INSERT/);
  });

  it("answers 200 for an account the viewer never blocked, since what was deleted does not change the answer", async () => {
    script();
    const res = await call("DELETE", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { blocked: false });
    assert.match(folded(writes()[0].text), /SELECT \(SELECT id FROM target\) AS target_id\s*$/);
    assert.doesNotMatch(writes()[0].text, /FROM removed_block/);
  });

  it("answers 404 for an account that is not there", async () => {
    script({ targetId: null });
    const res = await call("DELETE", "/v1/users/@nobody/block", await tokenFor(VIEWER));
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
  });
});

describe("the block routes' refusals", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 404 for an account that is not there", async () => {
    script({ targetId: null });
    const res = await call("PUT", "/v1/users/@nobody/block", await tokenFor(VIEWER));
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
  });

  it("refuses to block the viewer themself, whatever the case the database answers their id in", async () => {
    // VIEWER is all digits, so its upper case is itself; a test of letter case needs an id with letters.
    assert.notEqual(LETTERED_VIEWER.toUpperCase(), LETTERED_VIEWER);
    for (const targetId of [LETTERED_VIEWER, LETTERED_VIEWER.toUpperCase()]) {
      script({ targetId });
      const res = await call("PUT", "/v1/users/@viewer/block", await tokenFor(LETTERED_VIEWER));
      assert.equal(res.status, 422, targetId);
      assert.deepEqual(await res.json(), { error: "cannot block yourself" });
    }
  });

  it("refuses a handle that cannot be one, and writes nothing", async () => {
    script();
    const token = await tokenFor(VIEWER);
    // `@me` is reserved; `%E0` is an escape that does not decode.
    for (const path of ["/v1/users/@me/block", "/v1/users/%E0%A4%A/block"]) {
      for (const method of ["PUT", "DELETE"]) {
        const res = await call(method, path, token);
        assert.equal(res.status, 400, `${method} ${path}`);
        assert.deepEqual(await res.json(), { error: "invalid handle" });
      }
    }
    assert.equal(statement(/user_blocks|user_follows/), undefined, "nothing may be written");
  });

  it("needs a signed-in viewer on all three routes", async () => {
    script();
    for (const [method, path] of [["PUT", "/v1/users/@alice/block"], ["DELETE", "/v1/users/@alice/block"], ["GET", "/v1/users/me/blocks"]]) {
      // A guest asking for the list would be a profile lookup of "me/blocks" if the route were not matched first.
      assert.equal((await call(method, path)).status, 401, `${method} ${path} without a token`);
      assert.equal((await call(method, path, "not-a-token")).status, 401, `${method} ${path} with a bad token`);
    }
    assert.equal(queries.length, 0, "nothing may reach the database");
  });

  it("is not a block for any other verb", async () => {
    script();
    const token = await tokenFor(VIEWER);
    for (const method of ["POST", "PATCH"]) {
      assert.equal((await call(method, "/v1/users/@alice/block", token)).status, 405, method);
    }
    // A GET is a profile lookup, and "@alice/block" is no handle.
    assert.equal((await call("GET", "/v1/users/@alice/block", token)).status, 400);
    // The list only reads.
    for (const method of ["POST", "PUT", "DELETE"]) {
      assert.equal((await call(method, "/v1/users/me/blocks", token)).status, 405, `${method} the list`);
    }
    assert.equal(queries.length, 0, "nothing may reach the database");
  });

  it("limits blocks per viewer", async () => {
    script({ rateCount: 31 });
    const res = await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 429);
    assert.ok(res.headers.get("retry-after"));
    assert.equal(writes().length, 0, "nothing may be written");
  });

  it("counts each viewer's blocks and unblocks together, 30 in one-minute windows, and says when the window is over", async () => {
    // Not on a ten-minute boundary, so a window of the wrong length starts at a different time.
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-11-28T10:07:20.000Z") });
    try {
      script({ rateCount: 30 });
      assert.equal((await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER))).status, 200, "the thirtieth is served");
      const counter = statement(/rate_limit_counters/);
      assert.equal(counter?.values[0], `block:${VIEWER}`);
      assert.equal(counter?.values[1], "2026-11-28T10:07:00.000Z");

      resetFakeNeon();
      script({ rateCount: 31 });
      const res = await call("DELETE", "/v1/users/@alice/block", await tokenFor(VIEWER));
      assert.equal(res.status, 429);
      assert.equal(res.headers.get("retry-after"), "40");
      assert.equal(statement(/user_blocks/), undefined, "nothing may be written");
      assert.equal(statement(/rate_limit_counters/)?.values[0], `block:${VIEWER}`, "the same bucket as a PUT");
    } finally {
      mock.timers.reset();
    }
  });

  it("answers 503 and asks nothing when the database is not configured", async () => {
    script();
    for (const blocked of [true, false]) {
      assert.equal((await handleBlockChange({} as never, "@alice", VIEWER, blocked)).status, 503);
    }
    assert.equal((await handleBlockList({} as never, VIEWER)).status, 503);
    assert.equal(queries.length, 0);
  });
});

describe("the block routes' database errors", () => {
  beforeEach(() => resetFakeNeon());

  it("hides the database's message on any other failure, and logs what failed", async (t) => {
    const logged = t.mock.method(console, "error", (..._line: unknown[]) => {});
    for (const method of ["PUT", "DELETE"]) {
      script({ changeError: databaseError("57P01") });
      const res = await call(method, "/v1/users/@alice/block", await tokenFor(VIEWER));
      assert.equal(res.status, 500, method);
      assert.doesNotMatch(await res.text(), /secret-detail/);
    }
    assert.equal(logged.mock.callCount(), 2);
    assert.ok(logged.mock.calls[0].arguments.includes("57P01"), "the SQLSTATE is in the log");
  });

  it("answers 401 when the token outlived its account", async (t) => {
    const logged = t.mock.method(console, "error", () => {});
    script({ changeError: databaseError("23503", "user_blocks_blocker_user_id_fkey") });
    const res = await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "account not found" });
    assert.equal(logged.mock.callCount(), 0, "an account that is gone is an expected answer, not a failure");
  });

  it("answers 404 when the account is removed between the lookup and the insert", async (t) => {
    const logged = t.mock.method(console, "error", () => {});
    script({ changeError: databaseError("23503", "user_blocks_blocked_user_id_fkey") });
    const res = await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: "profile not found" });
    assert.equal(logged.mock.callCount(), 0);
  });
});

describe("GET /v1/users/me/blocks", () => {
  beforeEach(() => resetFakeNeon());

  it("lists the blocked accounts in the order the statement answers them", async () => {
    script({
      listRows: [
        { handle: "@bob", avatar_url: "https://media.test/b.jpg" },
        { handle: "@alice", avatar_url: null },
      ],
    });
    const res = await call("GET", "/v1/users/me/blocks", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), {
      items: [
        { handle: "@bob", avatarURL: "https://media.test/b.jpg" },
        { handle: "@alice", avatarURL: null },
      ],
    });
  });

  it("asks one question, for the newest 200 blocks of the viewer, and no limiter", async () => {
    script({ rateCount: 99 });
    const res = await call("GET", "/v1/users/me/blocks", await tokenFor(VIEWER));
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { items: [] });
    assert.equal(queries.length, 1, "one statement, and none for the rate limit");
    assert.equal(BLOCK_LIST_LIMIT, 200);
    assert.deepEqual(queries[0].values, [VIEWER, 200]);
    assert.match(folded(queries[0].text), /FROM user_blocks b JOIN app_users u ON u\.id = b\.blocked_user_id WHERE b\.blocker_user_id = \?::uuid ORDER BY b\.created_at DESC.* LIMIT \?\s*$/);
  });

  it("hides the database's message on a failure", async (t) => {
    t.mock.method(console, "error", () => {});
    script({ listError: databaseError("57P01") });
    const res = await call("GET", "/v1/users/me/blocks", await tokenFor(VIEWER));
    assert.equal(res.status, 500);
    assert.doesNotMatch(await res.text(), /secret-detail/);
  });
});
