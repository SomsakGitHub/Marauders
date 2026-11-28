// What every test file under test/moderation shares: the ids and the Worker environment, a signed-in request helper,
// readers for the statements the fake Neon driver recorded, and the assertion that proves the hidden rule of the spec's
// section 7 in one of them. Not a test file: scripts/test-moderation.mjs bundles only *.test.ts.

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

/**
 * Asserts the hidden rule of the spec's section 7 in one recorded statement. `user_blocks` is read; `reports` is read with
 * `reporter_user_id` and `target_video_id` (`reports: "clip"`) or `target_comment_id` (`"comment"`), or not at all
 * (`"none"`: a person is hidden by the block test only); each of them comes before the statement's final ORDER BY, when it
 * has one, so a page is filtered before it is cut; and `values` holds `viewer` (null for a guest: holds null).
 *
 * It reads the names, their places and the values bound, not what the SQL does: it cannot tell the two directions of a
 * block apart, and it cannot see which placeholder holds the viewer, so a guest's check passes while any value is null (a
 * cursor, a country). The run against a real Postgres proves those.
 */
export function assertHiddenRule(query: Query, options: { viewer: string | null; reports: "clip" | "comment" | "none" }): void {
  const text = folded(query.text);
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

  assert.ok(query.values.includes(options.viewer), `the values do not hold the viewer (${options.viewer})`);
}
