import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import { ALICE, VIEWER, assertHiddenRule, blockRule, call, folded, statement, tokenFor } from "./support";

// The statement that looks the account up, told apart from the clips' statement, which binds the owner's id instead.
const ACCOUNT = /WHERE u\.handle = \?/;

/** The row the account statement answers. `follows_viewer` is left out until a test sets it, as a stale script would. */
function accountRow(overrides: Record<string, unknown> = {}) {
  return {
    id: ALICE, handle: "@alice", country: "TH", avatar_url: null, video_count: 0,
    follower_count: 3, following_count: 5, followed_by_viewer: false, ...overrides,
  };
}

/** Answers the account statement with `row` and the account's clips with none. */
function script(row: Record<string, unknown>): void {
  respondWith((query) => {
    if (ACCOUNT.test(query.text)) return [row];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return [];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** `GET /v1/users/@alice` as `viewer` (null for a guest), answered 200, as the JSON the app decodes. */
async function profileAs(viewer: string | null, row: Record<string, unknown>): Promise<Record<string, unknown>> {
  script(row);
  const res = await call("GET", "/v1/users/@alice", viewer === null ? null : await tokenFor(viewer));
  assert.equal(res.status, 200);
  return (await res.json()) as Record<string, unknown>;
}

describe("GET /v1/users/:handle: followsViewer", () => {
  beforeEach(() => resetFakeNeon());

  it("answers true when the account follows the viewer back", async () => {
    const body = await profileAs(VIEWER, accountRow({ follows_viewer: true }));
    assert.equal(body.followsViewer, true);
  });

  it("answers false when the row says false and when it says nothing", async () => {
    for (const row of [accountRow({ follows_viewer: false }), accountRow()]) {
      resetFakeNeon();
      // Equal to the boolean itself: a field that is missing from the answer would be undefined, not false.
      assert.equal((await profileAs(VIEWER, row)).followsViewer, false);
    }
  });

  it("keeps it apart from followedByViewer, whichever way each of the two is set", async () => {
    for (const [followedByViewer, followsViewer] of [[true, false], [false, true], [true, true], [false, false]]) {
      resetFakeNeon();
      const body = await profileAs(VIEWER, accountRow({ followed_by_viewer: followedByViewer, follows_viewer: followsViewer }));
      assert.deepEqual([body.followedByViewer, body.followsViewer], [followedByViewer, followsViewer]);
    }
  });

  it("answers false for a guest and asks the statement about nobody: null where the viewer goes", async () => {
    const body = await profileAs(null, accountRow({ follows_viewer: false }));
    assert.equal(body.followsViewer, false);
    // The follow lookup, the new column, then the handle, then each direction of the block test.
    assert.deepEqual(statement(ACCOUNT)?.values, [null, null, "@alice", null, null]);
    assert.equal(queries.length, 2, "the account and its clips, as before");
  });

  it("binds the viewer one more time than before, in the same two statements", async () => {
    await profileAs(VIEWER, accountRow());
    const account = statement(ACCOUNT);
    assert.ok(account, "no account statement was run");
    // The follow lookup's placeholder, the new column's, then the handle, then the block rule's two.
    assert.deepEqual(account.values, [VIEWER, VIEWER, "@alice", VIEWER, VIEWER]);
    assert.equal(account.values.filter((value) => value === VIEWER).length, 4, "four viewer placeholders: the follow lookup, the new column and the block rule's two");
    assert.equal(queries.length, 2, "the account and its clips, as before");
    // The hidden rule is still there, with the viewer in each of its two places.
    assertHiddenRule(account, { viewer: VIEWER, reports: "none" });
    assert.match(folded(account.text), blockRule("u.id"));
  });

  it("reads the new column from the account to the viewer, the reverse of followed_by_viewer", async () => {
    await profileAs(VIEWER, accountRow());
    const sql = folded(statement(ACCOUNT)?.text ?? "");
    assert.match(sql, /EXISTS \(SELECT 1 FROM user_follows f WHERE f\.follower_user_id = u\.id AND f\.followed_user_id = \?::uuid\) AS follows_viewer/);
    assert.match(sql, /EXISTS \(SELECT 1 FROM user_follows f WHERE f\.follower_user_id = \?::uuid AND f\.followed_user_id = u\.id\) AS followed_by_viewer/);
  });
});
