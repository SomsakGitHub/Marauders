import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { SignJWT } from "jose";

import worker from "../src/index";
import { queries, resetFakeNeon, respondWith } from "./fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret.
const JWT_SECRET = "ready-for-sex-test-signing-secret-0123456789abcdef";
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
      return s.updateRow === null ? [] : [s.updateRow ?? { handle: "@mara", ready_for_sex: false }];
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
    ready_for_sex: false, ...overrides,
  };
}

function accountRow(overrides: Record<string, unknown> = {}) {
  return {
    id: ALICE, handle: "@alice", country: "TH", avatar_url: null, video_count: 0, follower_count: 3,
    following_count: 5, followed_by_viewer: false, follows_viewer: false, ready_for_sex: false, ...overrides,
  };
}

describe("PATCH /v1/users/me: ready for sex", () => {
  beforeEach(() => resetFakeNeon());

  it("turns it on and answers it with the handle", async () => {
    script({ updateRow: { handle: "@mara", ready_for_sex: true } });
    const res = await patch({ readyForSex: true });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "private, max-age=0, no-store");
    assert.deepEqual(await res.json(), { handle: "@mara", readyForSex: true, sex: null });
    const update = statement(/UPDATE app_users/);
    assert.ok(update, "a change runs an UPDATE");
    assert.match(folded(update.text), /RETURNING handle, ready_for_sex, sex/);
    // The flags say which columns the request changes: here only the status.
    assert.deepEqual(update.values, [false, null, true, true, false, null, ME]);
  });

  it("turns it off, and false is not the same as leaving it out", async () => {
    script({ updateRow: { handle: "@mara", ready_for_sex: false } });
    const res = await patch({ readyForSex: false });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { handle: "@mara", readyForSex: false, sex: null });
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [false, null, true, false, false, null, ME]);
  });

  it("still changes the handle on its own, as an app that predates the status does, and leaves the status as it is", async () => {
    script({ updateRow: { handle: "@mara_x", ready_for_sex: true } });
    const res = await patch({ handle: " Mara_X " });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { handle: "@mara_x", readyForSex: true, sex: null });
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [true, "@mara_x", false, null, false, null, ME]);
  });

  it("saves both in one statement", async () => {
    script({ updateRow: { handle: "@mara_x", ready_for_sex: true } });
    const res = await patch({ handle: "@mara_x", readyForSex: true });
    assert.equal(res.status, 200);
    assert.equal(queries.filter((query) => /UPDATE app_users/.test(query.text)).length, 1);
    assert.deepEqual(statement(/UPDATE app_users/)?.values, [true, "@mara_x", true, true, false, null, ME]);
  });

  it("answers 409 for a handle that is already taken", async () => {
    script({ updateError: databaseError("23505") });
    const res = await patch({ handle: "@alice" });
    assert.equal(res.status, 409);
    assert.deepEqual(await res.json(), { error: "handle is already taken" });
  });

  it("changes nothing for a value that is not true or false, and never repeats it", async () => {
    script();
    const bad: unknown[] = [
      { readyForSex: "true" },
      { readyForSex: "false" },
      { readyForSex: "robot" },
      { readyForSex: 1 },
      { readyForSex: 0 },
      { readyForSex: null },
      { readyForSex: [] },
      { readyForSex: [true] },
      { readyForSex: {} },
      { handle: "@fine", readyForSex: "robot" },
    ];
    for (const body of bad) {
      const res = await patch(body);
      assert.equal(res.status, 400, JSON.stringify(body));
      assert.doesNotMatch(JSON.stringify(await res.json()), /robot/, JSON.stringify(body));
    }
    assert.equal(queries.length, 0, "no statement runs for a bad request");
  });

  it("answers 400 for a body with nothing to change", async () => {
    script();
    const token = await tokenFor(ME);
    for (const rawBody of ["{}", '{"unknown":1}', "[]", "null", '"yes"', "not json"]) {
      const res = await call("PATCH", "/v1/users/me", { token, rawBody });
      assert.equal(res.status, 400, rawBody);
    }
    assert.equal(queries.length, 0);
  });

  it("needs a signed-in user", async () => {
    script();
    assert.equal((await call("PATCH", "/v1/users/me", { body: { readyForSex: true } })).status, 401);
    assert.equal(
      (await call("PATCH", "/v1/users/me", { token: "not-a-token", body: { readyForSex: true } })).status,
      401,
    );
    assert.equal(queries.length, 0);
  });

  it("answers 500 when the database fails, without its detail", async () => {
    script({ updateError: databaseError("57P01") });
    const res = await patch({ readyForSex: true });
    assert.equal(res.status, 500);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), { error: "failed to update profile" });
    assert.doesNotMatch(text, /secret-detail/);
  });
});

describe("GET /v1/users/me and GET /v1/users/:handle", () => {
  beforeEach(() => resetFakeNeon());

  it("shows the signed-in user's own status", async () => {
    script({ meRows: [meRow({ ready_for_sex: true })] });
    const res = await call("GET", "/v1/users/me", { token: await tokenFor(ME) });
    assert.equal(res.status, 200);
    assert.equal(((await res.json()) as Record<string, unknown>).readyForSex, true);
    const select = statement(/WHERE u\.id = \?::uuid/);
    assert.match(folded(select!.text), /u\.ready_for_sex,/);
  });

  it("answers false for a user who never turned it on", async () => {
    script({ meRows: [meRow()] });
    const body = (await (await call("GET", "/v1/users/me", { token: await tokenFor(ME) })).json()) as Record<string, unknown>;
    assert.equal(body.readyForSex, false);
  });

  it("shows another account's status on its public profile, to a guest too", async () => {
    script({ accountRows: [accountRow({ ready_for_sex: true })] });
    const res = await call("GET", "/v1/users/@alice");
    assert.equal(res.status, 200);
    assert.equal(((await res.json()) as Record<string, unknown>).readyForSex, true);
    const select = statement(/WHERE u\.handle = \?/);
    assert.match(folded(select!.text), /u\.ready_for_sex,/);
  });

  it("answers false on a public profile where it is off", async () => {
    script({ accountRows: [accountRow()] });
    const body = (await (await call("GET", "/v1/users/@alice")).json()) as Record<string, unknown>;
    assert.equal(body.readyForSex, false);
  });
});
