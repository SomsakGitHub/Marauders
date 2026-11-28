import assert from "node:assert/strict";
import { describe, it } from "node:test";

import type { Query } from "../fakes/neon";
import { ALICE, VIEWER, assertHiddenRule } from "./support";

// Statements shaped like the ones the routes record: the Neon tagged template binds the viewer once for every place the
// SQL reads it, so a rule that reads the viewer three times holds the value three times.
const BLOCKS = `NOT EXISTS (SELECT 1 FROM user_blocks b
  WHERE (b.blocker_user_id = ?::uuid AND b.blocked_user_id = v.owner_user_id)
     OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ?::uuid))`;
const REPORTED_CLIP = "NOT EXISTS (SELECT 1 FROM reports r WHERE r.reporter_user_id = ?::uuid AND r.target_video_id = v.id)";
const REPORTED_COMMENT = "NOT EXISTS (SELECT 1 FROM reports r WHERE r.reporter_user_id = ?::uuid AND r.target_comment_id = v.id)";
const REPORT_OF_ANYONE = "NOT EXISTS (SELECT 1 FROM reports r WHERE r.target_video_id = v.id)";
const PAGE = "ORDER BY v.created_at DESC, v.id DESC LIMIT 20";

/** A recorded statement whose every placeholder holds `viewer`. */
function recorded(text: string, viewer: string | null = VIEWER): Query {
  return { text, values: Array.from({ length: text.split("?").length - 1 }, () => viewer) };
}

const select = (where: string, tail = PAGE) => `SELECT v.id FROM feed_videos v WHERE ${where} ${tail}`;

const CLIP = recorded(select(`${BLOCKS} AND ${REPORTED_CLIP}`));
const COMMENT = recorded(select(`${BLOCKS} AND ${REPORTED_COMMENT}`));
const PERSON = recorded(select(BLOCKS));

/** What a test expects of one statement: it throws an assertion whose message starts with `message`. */
function refuses(query: Query, options: Parameters<typeof assertHiddenRule>[1], message: RegExp): void {
  assert.throws(() => assertHiddenRule(query, options), { name: "AssertionError", message });
}

describe("assertHiddenRule", () => {
  it("passes a statement that carries the whole rule for its viewer", () => {
    assertHiddenRule(CLIP, { viewer: VIEWER, reports: "clip" });
    assertHiddenRule(COMMENT, { viewer: VIEWER, reports: "comment" });
    // A person is hidden by the block test only.
    assertHiddenRule(PERSON, { viewer: VIEWER, reports: "none" });
  });

  it("passes a guest's statement, which holds null where the viewer would be", () => {
    assertHiddenRule(recorded(CLIP.text, null), { viewer: null, reports: "clip" });
  });

  it("throws when the statement does not read user_blocks", () => {
    refuses(recorded(select(REPORTED_CLIP)), { viewer: VIEWER, reports: "clip" }, /^the statement does not read user_blocks/);
    refuses(recorded(select("v.id IS NOT NULL")), { viewer: VIEWER, reports: "none" }, /^the statement does not read user_blocks/);
  });

  it("throws when the reports clause is missing or is for the other kind of target", () => {
    refuses(PERSON, { viewer: VIEWER, reports: "clip" }, /^the statement does not read reports/);
    refuses(PERSON, { viewer: VIEWER, reports: "comment" }, /^the statement does not read reports/);
    refuses(COMMENT, { viewer: VIEWER, reports: "clip" }, /^the reports clause does not test target_video_id/);
    refuses(CLIP, { viewer: VIEWER, reports: "comment" }, /^the reports clause does not test target_comment_id/);
  });

  it("throws when a reports clause is there that the rule does not want, or does not test the reporter", () => {
    refuses(CLIP, { viewer: VIEWER, reports: "none" }, /^the statement reads reports, which this rule does not use/);
    // Without `reporter_user_id = viewer` a report would hide the clip from everyone, not only from the person who made it.
    refuses(recorded(select(`${BLOCKS} AND ${REPORT_OF_ANYONE}`)), { viewer: VIEWER, reports: "clip" }, /^the reports clause does not test reporter_user_id/);
  });

  it("throws when a clause sits after the final ORDER BY, where a page that is already cut would be filtered", () => {
    // The page is cut inside a CTE and the rule filters what is left, so the page comes back short.
    const afterTheLimit = recorded(`WITH page AS (SELECT v.id, v.owner_user_id FROM feed_videos v ORDER BY v.created_at DESC LIMIT 20)
      SELECT v.id FROM page v WHERE ${BLOCKS} AND ${REPORTED_CLIP}`);
    refuses(afterTheLimit, { viewer: VIEWER, reports: "clip" }, /^user_blocks comes after the statement's final ORDER BY/);
    refuses(recorded(select(BLOCKS, `${PAGE} ${REPORTED_CLIP}`)), { viewer: VIEWER, reports: "clip" }, /^reports comes after the statement's final ORDER BY/);
  });

  it("throws when the values do not hold the viewer, and null is a viewer like any other", () => {
    refuses({ ...CLIP, values: [ALICE, ALICE, ALICE] }, { viewer: VIEWER, reports: "clip" }, /^the values do not hold the viewer/);
    // A signed-in viewer's statement is not a guest's, and a guest's is not a signed-in viewer's.
    refuses(CLIP, { viewer: null, reports: "clip" }, /^the values do not hold the viewer \(null\)/);
    refuses(recorded(CLIP.text, null), { viewer: VIEWER, reports: "clip" }, new RegExp(`^the values do not hold the viewer \\(${VIEWER}\\)`));
  });

  it("looks only at the final ORDER BY, and at none when the statement has none", () => {
    // A subquery sorts its own rows; the page's ORDER BY is the last one.
    const sortedSubquery = recorded(select(`${BLOCKS} AND ${REPORTED_CLIP}`)
      .replace("SELECT v.id FROM", "SELECT v.id, (SELECT c.id FROM comments c WHERE c.video_id = v.id ORDER BY c.created_at DESC LIMIT 1) AS latest FROM"));
    assert.ok(sortedSubquery.text.includes("ORDER BY c.created_at"), "the statement has a subquery that sorts");
    assertHiddenRule(sortedSubquery, { viewer: VIEWER, reports: "clip" });
    // An INSERT … SELECT has no page to fill.
    assertHiddenRule(recorded(`INSERT INTO comments (video_id) SELECT v.id FROM feed_videos v WHERE ${BLOCKS} AND ${REPORTED_CLIP} RETURNING id`), { viewer: VIEWER, reports: "clip" });
  });
});
