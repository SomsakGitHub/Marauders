import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { SignJWT } from "jose";

import worker from "../src/index";
import { queries, resetFakeNeon, respondWith } from "./fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret.
const JWT_SECRET = "sex-profile-test-signing-secret-0123456789abcdefgh";
const ME = "11111111-1111-4111-8111-111111111111";
const ALICE = "22222222-2222-4222-8222-222222222222";

const env = { DATABASE_URL: "postgres://fake.invalid/test", JWT_SIGNING_SECRET: JWT_SECRET } as never;

async function tokenFor(userId: string): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(JWT_SECRET));
}

async function call(
  method: string,
  path: string,
  options: { token?: string | null; body?: unknown; rawBody?: string } = {},
): Promise<Response> {
  const headers: Record<string, string> = {};
  if (options.token) headers.Authorization = `Bearer ${options.token}`;
  let body: string | undefined;
  if (options.rawBody !== undefined) {
    body = options.rawBody;
  } else if (options.body !== undefined) {
    headers["content-type"] = "application/json";
    body = JSON.stringify(options.body);
  }
  return worker.fetch(new Request(`https://api.test${path}`, { method, headers, body }), env);
}

/** The signed-in user's PATCH /v1/users/me. */
async function patch(body: unknown): Promise<Response> {
  return call("PATCH", "/v1/users/me", { token: await tokenFor(ME), body });
}

type Script = {
  updateRow?: Record<string, unknown> | null;
  updateError?: Error;
  meRows?: unknown[];
  accountRows?: unknown[];
};

/** Answers each statement the routes run, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/UPDATE app_users/.test(query.text)) {
      if (s.updateError) throw s.updateError;
      return s.updateRow === null ? [] : [s.updateRow ?? { handle: "@mara", ready_for_sex: false, sex: null }];
    }
    if (/WHERE u\.handle = \?/.test(query.text)) return s.accountRows ?? [];
    if (/WHERE u\.id = \?::uuid/.test(query.text)) return s.meRows ?? [];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return [];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

function statement(pattern: RegExp) {
  return queries.find((query) => pattern.test(query.text));
}

const folded = (text: string) => text.replace(/\s+/g, " ");

function databaseError(code: string, detail = "secret-detail"): Error {
  return Object.assign(new Error(`database failure ${code} ${detail}`), { code });
}

function meRow(overrides: Record<string, unknown> = {}) {
  return {
    id: ME, handle: "@mara", country: "TH", avatar_url: null, latitude: null, longitude: null,
    location_updated_at: null, video_count: 0, follower_count: 0, following_count: 0, shares_location: false,
    ready_for_sex: false, sex: null, ...overrides,
  };
}

function accountRow(overrides: Record<string, unknown> = {}) {
  return {
    id: ALICE, handle: "@alice", country: "TH", avatar_url: null, video_count: 0, follower_count: 3,
    following_count: 5, followed_by_viewer: false, follows_viewer: false, ready_for_sex: false, sex: null,
    ...overrides,
  };
}

describe("PATCH /v1/users/me: sex", () => {
  beforeEach(() => resetFakeNeon());

  it("saves a sex and answers it with the handle and the status", async () => {
    script({ updateRow: { handle: "@mara", ready_for_sex: false, sex: "female" } });
    const res = await patch({ sex: "female" });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "private, max-age=0, no-store");
    assert.deepEqual(await res.json(), { handle: "@mara", readyForSex: false, sex: "female" });
    const update = statement(/UPDATE app_users/);
    assert.ok(update, "a change runs an UPDATE");
    assert.match(folded(update.text), /RETURNING handle, ready_for_sex, sex/);
    // The flags say which columns the request changes: here only the sex.
    assert.deepEqual(update.values, [false, null, false, null, true, "female", ME]);
  });

  it("takes each of the three codes", async () => {
    for (const code of ["male", "female", "other"]) {
      resetFakeNeon();
      script({ updateRow: { handle: "@mara", ready_for_sex: false, sex: code } });
      const res = await patch({ sex: code });
      assert.equal(res.status, 200, code);
      assert.equal(((await res.json()) as Record<string, unknown>).sex, code, code);
      assert.equal(statement(/UPDATE app_users/)?.values[5], code, code);
    }
  });

  it("takes it off with null, which is not the same as leaving it out", async () => {
    script({ updateRow: { handle: "@mara", ready_for_sex: false, sex: null } });
    const res = await patch({ sex: null });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { handle: "@mara", readyForSex: false, sex: null });
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [false, null, false, null, true, null, ME]);

    // A save that does not name the sex leaves it alone: its flag is false, so the column is written back as it was.
    resetFakeNeon();
    script({ updateRow: { handle: "@mara", ready_for_sex: true, sex: "other" } });
    const status = await patch({ readyForSex: true });
    assert.equal(status.status, 200);
    assert.deepEqual(await status.json(), { handle: "@mara", readyForSex: true, sex: "other" });
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [false, null, true, true, false, null, ME]);
  });

  it("saves the handle, the status and the sex in one statement", async () => {
    script({ updateRow: { handle: "@mara_x", ready_for_sex: true, sex: "other" } });
    const res = await patch({ handle: " Mara_X ", readyForSex: true, sex: "other" });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { handle: "@mara_x", readyForSex: true, sex: "other" });
    assert.equal(queries.filter((query) => /UPDATE app_users/.test(query.text)).length, 1);
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [true, "@mara_x", true, true, true, "other", ME]);
  });

  it("changes nothing for a value that is not a code, and never repeats it", async () => {
    script();
    const bad: unknown[] = [
      { sex: "Female" },
      { sex: "FEMALE" },
      { sex: " female" },
      { sex: "man" },
      { sex: "" },
      { sex: "robot" },
      { sex: 0 },
      { sex: 1 },
      { sex: false },
      { sex: true },
      { sex: [] },
      { sex: ["female"] },
      { sex: {} },
      { handle: "@fine", sex: "robot" },
    ];
    for (const body of bad) {
      const res = await patch(body);
      assert.equal(res.status, 400, JSON.stringify(body));
      const text = await res.text();
      assert.deepEqual(JSON.parse(text), { error: "sex must be male, female, other or null" }, JSON.stringify(body));
      assert.doesNotMatch(text, /robot/, JSON.stringify(body));
    }
    assert.equal(queries.length, 0, "no statement runs for a bad request");
  });

  it("needs a signed-in user", async () => {
    script();
    assert.equal((await call("PATCH", "/v1/users/me", { body: { sex: "female" } })).status, 401);
    assert.equal((await call("PATCH", "/v1/users/me", { token: "not-a-token", body: { sex: "female" } })).status, 401);
    assert.equal(queries.length, 0);
  });

  it("answers 500 when the database fails, without its detail", async () => {
    // 42703 is "undefined column": what a database that has not run migration 029 yet answers to the new statement.
    script({ updateError: databaseError("42703") });
    const res = await patch({ sex: "female" });
    assert.equal(res.status, 500);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), { error: "failed to update profile" });
    assert.doesNotMatch(text, /secret-detail/);
  });
});

describe("GET /v1/users/me and GET /v1/users/:handle: sex", () => {
  beforeEach(() => resetFakeNeon());

  it("shows the signed-in user's own sex", async () => {
    script({ meRows: [meRow({ sex: "female" })] });
    const res = await call("GET", "/v1/users/me", { token: await tokenFor(ME) });
    assert.equal(res.status, 200);
    assert.equal(((await res.json()) as Record<string, unknown>).sex, "female");
    const select = statement(/WHERE u\.id = \?::uuid/);
    assert.match(folded(select!.text), /u\.sex,/);
  });

  it("answers null for a user who never picked one", async () => {
    script({ meRows: [meRow()] });
    const body = (await (await call("GET", "/v1/users/me", { token: await tokenFor(ME) })).json()) as Record<string, unknown>;
    assert.ok("sex" in body, "the key is there");
    assert.equal(body.sex, null);
  });

  it("shows another account's sex on its public profile, to a guest too", async () => {
    script({ accountRows: [accountRow({ sex: "male" })] });
    const res = await call("GET", "/v1/users/@alice");
    assert.equal(res.status, 200);
    assert.equal(((await res.json()) as Record<string, unknown>).sex, "male");
    const select = statement(/WHERE u\.handle = \?/);
    assert.match(folded(select!.text), /u\.sex,/);
  });

  it("answers null on a public profile where nobody picked one", async () => {
    script({ accountRows: [accountRow()] });
    const body = (await (await call("GET", "/v1/users/@alice")).json()) as Record<string, unknown>;
    assert.ok("sex" in body, "the key is there");
    assert.equal(body.sex, null);
  });
});
