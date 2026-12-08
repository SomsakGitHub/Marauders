import assert from "node:assert/strict";
import { describe, it } from "node:test";

import type { Query } from "../fakes/neon";
import { ALICE, VIDEO, VIEWER, assertHiddenRule, assertPageIsCutAfterTheRule, blockRule, folded, reportRule } from "./support";

// Statements shaped like the ones the routes record: the Neon tagged template binds the viewer once for every place the
// SQL reads it, so a rule that reads the viewer three times holds the value three times.
const blocksAgainst = (owner: string) => `NOT EXISTS (SELECT 1 FROM user_blocks b
  WHERE (b.blocker_user_id = ?::uuid AND b.blocked_user_id = ${owner})
     OR (b.blocker_user_id = ${owner} AND b.blocked_user_id = ?::uuid))`;
const BLOCKS = blocksAgainst("v.owner_user_id");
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

// The feed as it will read: the country filter binds its value twice (null for all countries) before the rule, the rule
// binds the viewer three times, and the page's ORDER BY and LIMIT come last.
const FEED = `SELECT v.id, COALESCE(u.handle, v.author_name) AS author_name,
    (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
    (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count
  FROM feed_videos v
  LEFT JOIN app_users u ON u.id = v.owner_user_id
  WHERE (?::text IS NULL OR u.country = ?)
    AND ${BLOCKS}
    AND ${REPORTED_CLIP}
  ORDER BY v.sort_order DESC, v.created_at DESC, v.id DESC
  LIMIT ?`;

// A page of comments: the clip's id is bound first, then the rule against the comment's author and against the comment.
const COMMENTS = `SELECT c.id, c.body, u.handle
  FROM comments c
  JOIN app_users u ON u.id = c.user_id
  WHERE c.video_id = ?::uuid
    AND ${blocksAgainst("c.user_id")}
    AND NOT EXISTS (SELECT 1 FROM reports r WHERE r.reporter_user_id = ?::uuid AND r.target_comment_id = c.id)
  ORDER BY c.created_at DESC, c.id DESC
  LIMIT ?`;

/** `clause` as an EXISTS: it keeps what the rule hides and hides everything else. */
function withoutNot(clause: string): string {
  const positive = clause.replace("NOT EXISTS", "EXISTS");
  assert.notEqual(positive, clause, "the clause has a NOT EXISTS to turn into an EXISTS");
  return positive;
}

/** What a test expects of one statement: it throws an assertion whose message starts with `message`. */
function refuses(query: Query, options: Parameters<typeof assertHiddenRule>[1], message: RegExp): void {
  assert.throws(() => assertHiddenRule(query, options), { name: "AssertionError", message });
}

/** The refusal for a placeholder of the group that reads `table`, at `values[ordinal]`, holding someone other than `viewer`. */
const holdsAnother = (viewer: string | null, table: string, ordinal: number) =>
  new RegExp(`^the values do not hold the viewer \\(${viewer}\\) in the NOT EXISTS \\(…\\) group that reads ${table}: values\\[${ordinal}\\] is `);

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

  it("throws when the statement reads dismissed_at, which a hide never does", () => {
    const options = { viewer: VIEWER, reports: "clip" } as const;
    // The rest of the rule is right; but a report hides its target from the reporter whatever the owner did with the report,
    // so a clause that lets a dismissed report show the clip again is wrong.
    const unlessDismissed = REPORTED_CLIP.replace("AND r.target_video_id = v.id", "AND r.target_video_id = v.id AND r.dismissed_at IS NULL");
    assert.notEqual(unlessDismissed, REPORTED_CLIP, "the clause tests dismissed_at");
    refuses(recorded(select(`${BLOCKS} AND ${unlessDismissed}`)), options, /^the statement reads dismissed_at/);
    // Anywhere in the statement counts, whatever the case.
    refuses(recorded(select(`${BLOCKS} AND ${REPORTED_CLIP} AND v.DISMISSED_AT IS NULL`)), options, /^the statement reads dismissed_at/);
    // The word in a comment or a quoted string is not code.
    const named = recorded(`SELECT v.id FROM feed_videos v
      WHERE v.caption <> 'dismissed_at' -- a hide never reads dismissed_at
        AND ${BLOCKS} AND ${REPORTED_CLIP} ${PAGE}`);
    assertHiddenRule(named, options);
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

  it("throws when a clause is EXISTS instead of NOT EXISTS, which would show only what the rule hides", () => {
    const options = { viewer: VIEWER, reports: "clip" } as const;
    refuses(recorded(select(`${withoutNot(BLOCKS)} AND ${REPORTED_CLIP}`)), options, /^the group that reads user_blocks is an EXISTS \(…\), not a NOT EXISTS \(…\)/);
    refuses(recorded(select(`${BLOCKS} AND ${withoutNot(REPORTED_CLIP)}`)), options, /^the group that reads reports is an EXISTS \(…\), not a NOT EXISTS \(…\)/);
    // A person is hidden by the block test alone, and that one must be negated too.
    refuses(recorded(select(withoutNot(BLOCKS))), { viewer: VIEWER, reports: "none" }, /^the group that reads user_blocks is an EXISTS/);
  });

  it("throws when the viewer is bound elsewhere in the statement and the rule's own placeholders hold another id", () => {
    // A follow list binds the viewer once in its join; the rule after it must bind the viewer itself.
    const friends = `SELECT u.handle FROM user_follows mine JOIN app_users u ON u.id = mine.followed_user_id
      WHERE mine.follower_user_id = ?::uuid AND ${blocksAgainst("u.id")} ORDER BY u.handle LIMIT ?`;
    refuses({ text: friends, values: [VIEWER, ALICE, ALICE, 200] }, { viewer: VIEWER, reports: "none" }, holdsAnother(VIEWER, "user_blocks", 1));
    // The same statement, bound as it should be.
    assertHiddenRule({ text: friends, values: [VIEWER, VIEWER, VIEWER, 200] }, { viewer: VIEWER, reports: "none" });
  });

  it("throws when a guest's rule is bound to an id and the nulls sit elsewhere", () => {
    // The country filter binds null twice, so a null among the values proves nothing about the rule.
    refuses({ text: FEED, values: [null, null, ALICE, ALICE, ALICE, 20] }, { viewer: null, reports: "clip" }, holdsAnother(null, "user_blocks", 2));
    refuses({ text: FEED, values: [null, null, null, null, ALICE, 20] }, { viewer: null, reports: "clip" }, holdsAnother(null, "reports", 4));
    // Null is the guest, not "nothing": a placeholder that was never filled in is not a guest's.
    refuses({ text: FEED, values: [null, null, undefined, undefined, undefined, 20] }, { viewer: null, reports: "clip" }, holdsAnother(null, "user_blocks", 2));
  });

  it("checks every placeholder of a group, not only the first, however deep its parentheses go", () => {
    // The block clause's second direction bound to someone else; then the report clause; then the same in a page of comments.
    refuses({ ...CLIP, values: [VIEWER, ALICE, VIEWER] }, { viewer: VIEWER, reports: "clip" }, holdsAnother(VIEWER, "user_blocks", 1));
    refuses({ ...CLIP, values: [VIEWER, VIEWER, ALICE] }, { viewer: VIEWER, reports: "clip" }, holdsAnother(VIEWER, "reports", 2));
    refuses({ text: COMMENTS, values: [VIDEO, VIEWER, VIEWER, ALICE, 50] }, { viewer: VIEWER, reports: "comment" }, holdsAnother(VIEWER, "reports", 3));
  });

  it("throws when a group holds no placeholder, so the viewer is not bound where the rule tests it", () => {
    const options = { viewer: VIEWER, reports: "clip" } as const;
    // The block clause compares columns only.
    const columnsOnly = "NOT EXISTS (SELECT 1 FROM user_blocks b WHERE b.blocker_user_id = v.owner_user_id)";
    refuses(recorded(select(`${columnsOnly} AND ${REPORTED_CLIP}`)), options, /^the NOT EXISTS \(…\) group that reads user_blocks holds no placeholder/);
    // The viewer is bound once in a CTE and read by name: the rule may be right, but no value can be checked against it.
    const boundOnce = recorded(`WITH me AS (SELECT ?::uuid AS id) SELECT v.id FROM feed_videos v, me
      WHERE NOT EXISTS (SELECT 1 FROM user_blocks b WHERE (b.blocker_user_id = me.id AND b.blocked_user_id = v.owner_user_id)
                                                       OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = me.id))
        AND ${REPORTED_CLIP} ${PAGE}`);
    refuses(boundOnce, options, /^the NOT EXISTS \(…\) group that reads user_blocks holds no placeholder/);
    // The report clause names the reporter but compares it with a column.
    const reporterIsTheOwner = "NOT EXISTS (SELECT 1 FROM reports r WHERE r.reporter_user_id = v.owner_user_id AND r.target_video_id = v.id)";
    refuses(recorded(select(`${BLOCKS} AND ${reporterIsTheOwner}`)), options, /^the NOT EXISTS \(…\) group that reads reports holds no placeholder/);
  });

  it("throws when a rule is read only outside any EXISTS group, or only by a comment or a quoted string", () => {
    const options = { viewer: VIEWER, reports: "none" } as const;
    refuses(recorded(select("v.owner_user_id NOT IN (SELECT b.blocked_user_id FROM user_blocks b WHERE b.blocker_user_id = ?::uuid)")), options, /^user_blocks is not read inside an EXISTS \(…\) group/);
    // The rule is written in a comment, and the table's name is in a string: neither reads anything.
    const inComment = recorded(`SELECT v.id FROM feed_videos v WHERE v.id IS NOT NULL -- NOT EXISTS (SELECT 1 FROM user_blocks b WHERE b.blocker_user_id = ?::uuid)
      ORDER BY v.id LIMIT 20`);
    refuses(inComment, options, /^the statement does not read user_blocks/);
    refuses(recorded(select("v.caption = 'user_blocks'")), options, /^the statement does not read user_blocks/);
  });

  it("throws when the placeholders and the values do not line up", () => {
    refuses({ ...CLIP, values: [VIEWER] }, { viewer: VIEWER, reports: "clip" }, /^the statement has 3 placeholders but its values hold 1/);
    refuses({ ...CLIP, values: [VIEWER, VIEWER, VIEWER, VIEWER] }, { viewer: VIEWER, reports: "clip" }, /^the statement has 3 placeholders but its values hold 4/);
  });

  it("passes the feed's statement, with its country filter ahead of the rule and its page cut after it", () => {
    assertHiddenRule({ text: FEED, values: [null, null, VIEWER, VIEWER, VIEWER, 20] }, { viewer: VIEWER, reports: "clip" });
    // A guest's: the same statement, null where the viewer would be.
    assertHiddenRule({ text: FEED, values: [null, null, null, null, null, 20] }, { viewer: null, reports: "clip" });
  });

  it("passes a page of comments, which the rule hides by the comment's author and by the comment itself", () => {
    assertHiddenRule({ text: COMMENTS, values: [VIDEO, VIEWER, VIEWER, VIEWER, 50] }, { viewer: VIEWER, reports: "comment" });
  });

  it("judges each rule group by itself: inside an EXISTS that binds the clip, and beside a group that reads neither table", () => {
    // The likes statement's shape: the clip is looked up in an EXISTS, with its id bound next to the rule that filters it.
    const wrapped = `SELECT EXISTS (SELECT 1 FROM feed_videos v WHERE v.id = ?::uuid AND ${BLOCKS} AND ${REPORTED_CLIP}) AS video_exists`;
    assertHiddenRule({ text: wrapped, values: [VIDEO, VIEWER, VIEWER, VIEWER] }, { viewer: VIEWER, reports: "clip" });
    // A group that reads neither table is not the rule's business, however it is signed and whatever it binds.
    const beside = select(`${BLOCKS} AND ${REPORTED_CLIP} AND EXISTS (SELECT 1 FROM app_users a WHERE a.id = v.owner_user_id AND a.handle = ?)`);
    assertHiddenRule({ text: beside, values: [VIEWER, VIEWER, VIEWER, "@alice"] }, { viewer: VIEWER, reports: "clip" });
  });

  it("reads NOT EXISTS whatever its case and spacing", () => {
    const options = { viewer: VIEWER, reports: "clip" } as const;
    const lower = BLOCKS.replace("NOT EXISTS (", "not\n    exists(");
    assert.notEqual(lower, BLOCKS, "the clause was written in lower case");
    assertHiddenRule(recorded(select(`${lower} AND ${REPORTED_CLIP}`)), options);
    // The table names too: SQL does not care.
    const shouted = (clause: string, table: string) => {
      const loud = clause.replace(table, table.toUpperCase());
      assert.notEqual(loud, clause, `the clause names ${table}`);
      return loud;
    };
    assertHiddenRule(recorded(select(`${shouted(BLOCKS, "user_blocks")} AND ${shouted(REPORTED_CLIP, "reports")}`)), options);
    // The same reading finds a group that is not negated.
    const lowerWithoutNot = BLOCKS.replace("NOT EXISTS (", "exists(");
    assert.notEqual(lowerWithoutNot, BLOCKS, "the clause was written in lower case, without its NOT");
    refuses(recorded(select(`${lowerWithoutNot} AND ${REPORTED_CLIP}`)), options, /^the group that reads user_blocks is an EXISTS/);
  });

  it("reads the SQL, not a parenthesis, a question mark or a rule inside a comment or a quoted string", () => {
    // The string holds a question mark and both kinds of parenthesis, and each comment holds a rule's words: none of it is code.
    const noisy = `SELECT v.id FROM feed_videos v
      WHERE v.caption <> '?)(' -- NOT EXISTS (SELECT 1 FROM user_blocks WHERE x = ?)
        AND /* NOT EXISTS (SELECT 1 FROM reports WHERE y = ?) */ ${BLOCKS}
        AND ${REPORTED_CLIP} ${PAGE}`;
    assertHiddenRule({ text: noisy, values: [VIEWER, VIEWER, VIEWER] }, { viewer: VIEWER, reports: "clip" });
    refuses({ text: noisy, values: [VIEWER, VIEWER, ALICE] }, { viewer: VIEWER, reports: "clip" }, holdsAnother(VIEWER, "reports", 2));
  });
});

// The two patterns every task's test of a statement uses to pin the columns the assertion above cannot see.
describe("blockRule and reportRule", () => {
  it("match the rule as the routes write it, in both directions, for the column they are given", () => {
    assert.match(folded(BLOCKS), blockRule("v.owner_user_id"));
    assert.match(folded(blocksAgainst("u.id")), blockRule("u.id"));
    assert.match(folded(REPORTED_CLIP), reportRule("clip", "v.id"));
    assert.match(folded(REPORTED_COMMENT), reportRule("comment", "v.id"));
  });

  it("refuse another column, one direction written twice, and the other kind of report", () => {
    assert.doesNotMatch(folded(BLOCKS), blockRule("u.id"));
    // The second direction copied from the first: a person the viewer did not block, who blocked the viewer, would still show.
    const oneWay = BLOCKS.replace("(b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ?::uuid)", "(b.blocker_user_id = ?::uuid AND b.blocked_user_id = v.owner_user_id)");
    assert.notEqual(oneWay, BLOCKS, "the second direction was rewritten");
    assert.doesNotMatch(folded(oneWay), blockRule("v.owner_user_id"));
    assert.doesNotMatch(folded(REPORTED_CLIP), reportRule("comment", "v.id"));
    assert.doesNotMatch(folded(REPORTED_COMMENT), reportRule("clip", "v.id"));
    assert.doesNotMatch(folded(REPORTED_CLIP), reportRule("clip", "c.id"));
  });

  it("read the column as plain text: a dot, a backslash or a bracket in it is that character and nothing else", () => {
    const column = String.raw`t.a\b[1]`;
    assert.match(folded(blocksAgainst(column)), blockRule(column));
    assert.match(folded(`NOT EXISTS (SELECT 1 FROM reports r WHERE r.reporter_user_id = ?::uuid AND r.target_video_id = ${column})`), reportRule("clip", column));
    // The dot is a dot and not any character, whatever else the column holds.
    assert.doesNotMatch(folded(blocksAgainst(column.replace(".", "x"))), blockRule(column));
  });
});

// What the text check of the groups cannot see, which the test of each statement that lists a page pins with this one.
describe("assertPageIsCutAfterTheRule", () => {
  const ORDER_BY = "ORDER BY v\\.created_at DESC, v\\.id DESC";
  const CUT = "ORDER BY v.created_at DESC, v.id DESC LIMIT ?";

  /** What a test expects of one statement: it throws an assertion whose message starts with `message`. */
  const refusesPage = (text: string, message: RegExp) => assert.throws(() => assertPageIsCutAfterTheRule(text, ORDER_BY), { name: "AssertionError", message });

  it("passes the one SELECT that ends with its ORDER BY and a bound LIMIT, whatever its whitespace", () => {
    assertPageIsCutAfterTheRule(select(BLOCKS, CUT), ORDER_BY);
    assertPageIsCutAfterTheRule(`SELECT v.id\n  FROM feed_videos v\n  WHERE ${BLOCKS}\n  ORDER BY v.created_at DESC, v.id DESC\n  LIMIT ?\n`, ORDER_BY);
  });

  it("throws when the page is cut in a CTE, or by a second LIMIT, before the rule filters it", () => {
    refusesPage(
      `WITH page AS (SELECT v.id FROM feed_videos v ORDER BY v.created_at DESC LIMIT ?) SELECT v.id FROM page v WHERE ${BLOCKS} ${CUT}`,
      /^The input was expected to not match the regular expression/,
    );
    refusesPage(
      `SELECT v.id, (SELECT c.id FROM comments c WHERE c.video_id = v.id ORDER BY c.created_at DESC LIMIT 1) AS latest FROM feed_videos v WHERE ${BLOCKS} ${CUT}`,
      /^one LIMIT/,
    );
  });

  it("throws when the page is not sorted by the ORDER BY it is given, its size is not bound, or anything follows its LIMIT", () => {
    const refused = /^The input did not match the regular expression/;
    refusesPage(select(BLOCKS, "ORDER BY v.id DESC LIMIT ?"), refused);
    refusesPage(select(BLOCKS, "ORDER BY v.created_at DESC, v.id DESC LIMIT 20"), refused);
    refusesPage(select(BLOCKS, `${CUT} OFFSET 5`), refused);
  });
});
