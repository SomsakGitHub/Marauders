import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { decodeJwt } from "jose";

import worker, { type Env } from "../../src/index";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import { VIEWER, databaseError, env, folded } from "./support";

const DAY = 86400;
const DEV_SECRET = "moderation-test-dev-login-secret-0123456789abcdef";
// At least 20 characters, which the body parser wants. The capitals are on purpose: an Apple id is case-sensitive, so the
// deny list has to be asked for it exactly as the verifier gave it.
const IDENTITY_TOKEN = "Valid-Identity-Token-0123456789";
// What the fake verifier (test/fakes/appleIdentityToken.ts) makes of that token.
const APPLE_SUB = `apple:${IDENTITY_TOKEN}`;

const signInEnv: Env = { ...env, APPLE_CLIENT_ID: "com.example.test", DEV_LOGIN_SECRET: DEV_SECRET };

type Script = {
  /** Whether the deny list holds the Apple id: the check answers a row, or none. */
  banned?: boolean;
  /** Makes the deny check fail with this error. */
  checkError?: Error;
  /** Makes the user upsert fail with this error. */
  upsertError?: Error;
};

/** Answers each statement a sign-in runs, told apart by their SQL text; any other statement is an error. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: 1 }];
    if (/banned_apple_subs/.test(query.text)) {
      if (s.checkError) throw s.checkError;
      // The row `SELECT 1` gives; the check reads only that there is one.
      return s.banned ? [{ "?column?": 1 }] : [];
    }
    if (/INSERT INTO app_users/.test(query.text)) {
      if (s.upsertError) throw s.upsertError;
      return [{ id: VIEWER }];
    }
    // The refresh token a sign-in stores, and the rotation of /v1/auth/refresh, which answers the user the token is of.
    if (/refresh_tokens/.test(query.text)) return [{ user_id: VIEWER }];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

/** What each statement of the request was, in the order they ran; one the script does not know is named by its SQL. */
function ran(): string[] {
  return queries.map((query) => {
    if (/rate_limit_counters/.test(query.text)) return "rate limit";
    if (/banned_apple_subs/.test(query.text)) return "deny check";
    if (/INSERT INTO app_users/.test(query.text)) return "user upsert";
    if (/INSERT INTO refresh_tokens/.test(query.text)) return "refresh token";
    return folded(query.text);
  });
}

const denyChecks = () => queries.filter((query) => /banned_apple_subs/.test(query.text));

function post(path: string, body: unknown): Promise<Response> {
  return worker.fetch(
    new Request(`https://api.test${path}`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    }),
    signInEnv,
  );
}

const signIn = (extra: object = {}, identityToken = IDENTITY_TOKEN) => post("/v1/auth/apple", { identityToken, ...extra });

/** What authApple.ts puts on every answer, its errors included. */
function assertFileHeaders(res: Response): void {
  assert.equal(res.headers.get("content-type"), "application/json; charset=utf-8");
  assert.equal(res.headers.get("cache-control"), "private, max-age=0, no-store");
  assert.equal(res.headers.get("x-content-type-options"), "nosniff");
}

describe("POST /v1/auth/apple and the deny list", () => {
  beforeEach(() => {
    resetFakeNeon();
    script();
  });

  for (const extra of [{}, { supportsRefreshTokens: true }]) {
    it(`answers 403 to a denied Apple id, runs nothing after the check and hands out no token, to a client that sends ${JSON.stringify(extra)}`, async () => {
      script({ banned: true });

      const res = await signIn(extra);

      assert.equal(res.status, 403);
      // The whole body: an error, and no token of either kind.
      assert.equal(await res.text(), '{"error":"account not allowed"}');
      assertFileHeaders(res);
      // No app_users and no refresh_tokens statement: the id is not made an account, and no session row is written.
      assert.deepEqual(ran(), ["rate limit", "deny check"]);
    });
  }

  const clients = [
    { extra: {}, keys: ["accessToken"], lifetime: 30 * DAY, statements: ["rate limit", "deny check", "user upsert"] },
    {
      extra: { supportsRefreshTokens: true },
      keys: ["accessToken", "refreshToken"],
      lifetime: DAY,
      statements: ["rate limit", "deny check", "user upsert", "refresh token"],
    },
  ];
  for (const client of clients) {
    it(`signs an allowed Apple id in as before, to a client that sends ${JSON.stringify(client.extra)}, with the check as the one statement more`, async () => {
      const res = await signIn(client.extra);

      assert.equal(res.status, 200);
      const body = (await res.json()) as Record<string, unknown>;
      assert.deepEqual(Object.keys(body).sort(), client.keys);
      const claims = decodeJwt(body.accessToken as string);
      assert.equal(claims.sub, VIEWER);
      assert.equal((claims.exp ?? 0) - (claims.iat ?? 0), client.lifetime);
      // Today's statements, with the check before the user upsert.
      assert.deepEqual(ran(), client.statements);
    });
  }

  it("asks the deny list about the Apple id the identity token verified to, as it is, and signs in that same id", async () => {
    await signIn();

    const [check] = denyChecks();
    assert.ok(check, "the deny list was not asked");
    assert.deepEqual(check.values, [APPLE_SUB]);
    assert.match(folded(check.text), /^\s*SELECT .+ FROM banned_apple_subs WHERE apple_sub = \?\s*$/);
    const upsert = queries.find((query) => /INSERT INTO app_users/.test(query.text));
    assert.equal(upsert?.values[0], APPLE_SUB, "the id that was checked is the id that signed in");
  });

  it("still answers 401 to an identity token Apple refuses, and never asks the deny list", async () => {
    // The list holds every id here, so a check that ran on anything would show as a 403.
    script({ banned: true });

    const res = await signIn({}, "invalid-identity-token-0123456789");

    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "invalid apple identity token" });
    assert.deepEqual(ran(), ["rate limit"]);
  });

  it("answers 500, never the 401 of a bad identity token, when the check itself fails, and signs nobody in", async (t) => {
    // The driver's error may echo the Apple id, so a failed check logs nothing at any level.
    const logs = (["log", "warn", "error"] as const).map((level) => t.mock.method(console, level, () => {}));
    script({ checkError: databaseError("57P01") });

    const res = await signIn({ supportsRefreshTokens: true });

    assert.equal(res.status, 500);
    const text = await res.text();
    assert.equal(text, '{"error":"sign in failed"}');
    assert.doesNotMatch(text, /secret-detail/, "the driver's message stays here");
    assertFileHeaders(res);
    // A check that could not be made lets nothing through: no user upsert and no refresh token follow it.
    assert.deepEqual(ran(), ["rate limit", "deny check"]);
    assert.deepEqual(logs.map((spy) => spy.mock.callCount()), [0, 0, 0], "console.log, console.warn and console.error stay silent");
  });

  it("keeps the 401 it gave before when the user upsert fails after an allowed check", async () => {
    script({ upsertError: databaseError("57P01") });

    const res = await signIn();

    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "invalid apple identity token" });
    assert.deepEqual(ran(), ["rate limit", "deny check", "user upsert"]);
  });
});

describe("the sign-in routes that do not ask the deny list", () => {
  // A debug id is not an Apple id, and a banned account's refresh tokens are gone with the account. The list answers a row
  // to every statement here, so a route that asked it would show as a 403, and the recorded statements show it as well.
  beforeEach(() => {
    resetFakeNeon();
    script({ banned: true });
  });

  it("signs in through /v1/auth/dev without a check", async () => {
    const res = await post("/v1/auth/dev", { secret: DEV_SECRET, label: "alice" });

    assert.equal(res.status, 200);
    assert.deepEqual(ran(), ["rate limit", "user upsert"]);
    assert.equal(denyChecks().length, 0);
  });

  it("refreshes through /v1/auth/refresh without a check", async () => {
    const res = await post("/v1/auth/refresh", { refreshToken: "r".repeat(43) });

    assert.equal(res.status, 200);
    assert.deepEqual(ran(), ["rate limit", "refresh token"]);
    assert.equal(denyChecks().length, 0);
  });
});
