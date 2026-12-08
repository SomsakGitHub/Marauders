// What every test file under test/moderation shares: the ids and the Worker environment, a signed-in request helper,
// readers for the statements the fake Neon driver recorded, the assertion that proves the hidden rule of the spec's
// section 7 in one of them, and the two patterns and the page check that pin what that assertion cannot see. Not a test
// file: scripts/test-moderation.mjs bundles only *.test.ts.

import assert from "node:assert/strict";

import { SignJWT } from "jose";

import worker, { type Env } from "../../src/index";
import { queries, type Query } from "../fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret.
const JWT_SECRET = "moderation-test-signing-secret-0123456789abcdef";
// The three user ids are all digits, so toUpperCase() leaves them as they are: a test of letter case needs an id with letters.
export const VIEWER = "11111111-1111-4111-8111-111111111111";
export const ALICE = "22222222-2222-4222-8222-222222222222";
export const BOB = "33333333-3333-4333-8333-333333333333";
export const VIDEO = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
export const COMMENT = "c0000000-0000-4000-8000-00000000000a";

export const env = { DATABASE_URL: "postgres://fake.invalid/test", JWT_SIGNING_SECRET: JWT_SECRET } as unknown as Env;

export async function tokenFor(userId: string): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(JWT_SECRET));
}

/**
 * One request through the real router. A string `body` is sent as it is (so a test can send text that is not JSON);
 * anything else is sent as JSON.
 */
export async function call(method: string, path: string, token: string | null = null, body?: unknown): Promise<Response> {
  const headers: Record<string, string> = token ? { Authorization: `Bearer ${token}` } : {};
  if (body !== undefined && typeof body !== "string") headers["content-type"] = "application/json";
  const payload = body === undefined || typeof body === "string" ? body : JSON.stringify(body);
  return worker.fetch(new Request(`https://api.test${path}`, { method, headers, body: payload }), env);
}

/** The first statement the fake driver recorded whose text matches. */
export function statement(pattern: RegExp): Query | undefined {
  return queries.find((query) => pattern.test(query.text));
}

export const folded = (text: string) => text.replace(/\s+/g, " ");

/** What the Neon driver throws: `message` is what a route must never send on, `code` and `constraint` are what it may read. */
export function databaseError(code: string, constraint?: string): Error {
  return Object.assign(new Error(`database failure ${code} secret-detail`), { code, constraint });
}

/** The statement's SQL as code: each comment and the inside of each quoted string blanked, and the whitespace folded. */
function codeOnly(sql: string): string {
  return folded(sql.replace(/--[^\n]*|\/\*[\s\S]*?\*\/|'(?:[^']|'')*'/g, (part) => (part.startsWith("'") ? "''" : " ")));
}

/** An `EXISTS (…)` or `NOT EXISTS (…)` of a statement: where its parentheses open and close, and whether the NOT is there. */
type Group = { negated: boolean; open: number; close: number };

/** The parentheses are matched by counting, so a nested pair does not end a group early; one never closed runs to the end. */
function existsGroups(sql: string): Group[] {
  return [...sql.matchAll(/\b(NOT\s+)?EXISTS\s*\(/gi)].map((match) => {
    const open = match.index + match[0].length - 1;
    let depth = 0;
    let close = sql.length;
    for (let at = open; at < sql.length; at++) {
      if (sql[at] === "(") depth++;
      else if (sql[at] === ")" && --depth === 0) {
        close = at;
        break;
      }
    }
    return { negated: match[1] !== undefined, open, close };
  });
}

/**
 * Asserts the hidden rule of the spec's section 7 in one recorded statement, by reading its SQL as text:
 * - `user_blocks` is read in a `NOT EXISTS (…)` group, and so is `reports` when `reports` is "clip" (the statement names
 *   `reporter_user_id` and `target_video_id`) or "comment" (`target_comment_id`); "none" is a statement that reads no
 *   `reports`, as a person is hidden by the block test only;
 * - each such group holds at least one placeholder, and every placeholder in it holds `viewer` (null for a guest), so the
 *   viewer is bound where the rule tests it, not only somewhere else in the statement;
 * - every place that names `user_blocks` or `reports` comes before the statement's final ORDER BY, when it has one, so a
 *   page is filtered before it is cut;
 * - the statement never names `dismissed_at`: a report hides its target from the reporter whatever the owner did with it.
 * A group is the parentheses after `EXISTS`, matched by counting them, and a table is read by the innermost EXISTS around
 * it, so an EXISTS that wraps a rule is judged by the rule inside it. A comment and the inside of a quoted string are not
 * code and are skipped. A viewer bound once in a CTE and read by name leaves the group no placeholder and is refused: write
 * the placeholder in each group.
 *
 * What a text check cannot see, and passes:
 * - which column of a group pairs with which: the two directions of a block, a report's reporter against the right owner
 *   (`blockRule` and `reportRule` below pin them, in the test of the statement);
 * - a LIMIT inside a CTE that cuts the page before the rule filters it, when the outer query sorts again
 *   (`assertPageIsCutAfterTheRule` below pins that, for a statement that lists a page);
 * - a rule that is present but does not filter the page: in a SELECT list, in a CTE nothing reads, in a LEFT JOIN's ON, or
 *   OR'd with another condition (the feed's country filter losing its parentheses).
 * Task 9 proves those on a real Postgres, and each later task also pins the viewer's positions in `values` itself.
 */
export function assertHiddenRule(query: Query, options: { viewer: string | null; reports: "clip" | "comment" | "none" }): void {
  const text = codeOnly(query.text);
  assert.ok(!/\bdismissed_at\b/i.test(text), "the statement reads dismissed_at, which a hide never does");
  const positions = (pattern: RegExp): number[] => [...text.matchAll(pattern)].map((match) => match.index);
  // A subquery may sort its own rows; the page's ORDER BY is the last one, and the LIMIT after it cuts the page.
  const finalOrderBy = positions(/\bORDER BY\b/gi).at(-1) ?? Infinity;
  const beforeIt = (name: string, found: number[]) =>
    assert.ok(found.every((position) => position < finalOrderBy), `${name} comes after the statement's final ORDER BY`);

  const blocks = positions(/\buser_blocks\b/gi);
  assert.ok(blocks.length > 0, "the statement does not read user_blocks");
  beforeIt("user_blocks", blocks);

  const reports = positions(/\breports\b/gi);
  if (options.reports === "none") {
    assert.equal(reports.length, 0, "the statement reads reports, which this rule does not use");
  } else {
    const target = options.reports === "clip" ? "target_video_id" : "target_comment_id";
    assert.ok(reports.length > 0, "the statement does not read reports");
    const targets = positions(new RegExp(`\\b${target}\\b`, "gi"));
    assert.ok(targets.length > 0, `the reports clause does not test ${target}`);
    const reporters = positions(/\breporter_user_id\b/gi);
    assert.ok(reporters.length > 0, "the reports clause does not test reporter_user_id");
    beforeIt("reports", [...reports, ...targets, ...reporters]);
  }

  // The n-th `?` is `values[n]`: the fake driver joins the template's strings with it.
  const marks = positions(/\?/g);
  assert.equal(marks.length, query.values.length, `the statement has ${marks.length} placeholders but its values hold ${query.values.length}`);

  const groups = existsGroups(text);
  const innermost = (position: number) => groups.filter((group) => group.open < position && position < group.close).at(-1);
  for (const table of options.reports === "none" ? ["user_blocks"] : ["user_blocks", "reports"]) {
    const rules = new Set(positions(new RegExp(`\\b${table}\\b`, "gi")).flatMap((position) => innermost(position) ?? []));
    assert.ok(rules.size > 0, `${table} is not read inside an EXISTS (…) group`);
    for (const rule of rules) {
      assert.ok(rule.negated, `the group that reads ${table} is an EXISTS (…), not a NOT EXISTS (…)`);
      const bound = marks.flatMap((mark, ordinal) => (rule.open < mark && mark < rule.close ? [ordinal] : []));
      assert.ok(bound.length > 0, `the NOT EXISTS (…) group that reads ${table} holds no placeholder, so it does not test the viewer`);
      for (const ordinal of bound) {
        assert.ok(
          query.values[ordinal] === options.viewer,
          `the values do not hold the viewer (${options.viewer}) in the NOT EXISTS (…) group that reads ${table}: values[${ordinal}] is ${String(query.values[ordinal])}`,
        );
      }
    }
  }
}

/** `text` as the source of a regular expression that matches exactly that text: each character a regular expression gives a meaning, a backslash and a dot among them, is escaped. */
function escapeForRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/**
 * Both directions of a block between the viewer and `column`, as the hidden rule of the spec's section 7 writes them.
 * Match it against `folded(text)`. `assertHiddenRule` proves the viewer is in each placeholder of the group; this proves
 * the group compares the right column in each direction.
 */
export function blockRule(column: string): RegExp {
  const c = escapeForRegExp(column);
  return new RegExp(
    `NOT EXISTS \\(SELECT 1 FROM user_blocks b WHERE \\(b\\.blocker_user_id = \\?::uuid AND b\\.blocked_user_id = ${c}\\) OR \\(b\\.blocker_user_id = ${c} AND b\\.blocked_user_id = \\?::uuid\\)\\)`,
  );
}

/**
 * The viewer's own report of the clip or comment in `column`: the reporter is the viewer, so what one person reports
 * stays on screen for the rest. Match it against `folded(text)`.
 */
export function reportRule(target: "clip" | "comment", column: string): RegExp {
  const c = escapeForRegExp(column);
  const targetColumn = target === "clip" ? "target_video_id" : "target_comment_id";
  return new RegExp(`NOT EXISTS \\(SELECT 1 FROM reports r WHERE r\\.reporter_user_id = \\?::uuid AND r\\.${targetColumn} = ${c}\\)`);
}

/**
 * What a statement that lists a page holds besides its WHERE: the page is cut by the one LIMIT, at the end of the one
 * SELECT that carries the rule, after `orderBy` (the source of a regular expression: the ORDER BY the page sorts by). A
 * CTE or a second LIMIT could cut the page before the rule filters it, which a text check of the groups cannot see.
 */
export function assertPageIsCutAfterTheRule(text: string, orderBy: string): void {
  const sql = folded(text);
  assert.doesNotMatch(sql, /\bWITH\b/i);
  assert.equal((sql.match(/\bLIMIT\b/g) ?? []).length, 1, "one LIMIT");
  assert.match(sql, new RegExp(`${orderBy} LIMIT \\?\\s*$`));
}
