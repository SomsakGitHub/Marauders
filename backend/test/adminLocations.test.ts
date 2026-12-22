import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import { SignJWT } from "jose";

import worker from "../src/index";
import { ADMIN_LOCATION_LIMIT, handleAdminUserLocations } from "../src/routes/adminLocations";
import { queries, resetFakeNeon, respondWith } from "./fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret.
const JWT_SECRET = "admin-locations-test-signing-secret-0123456789";
const ADMIN = "22222222-2222-4222-8222-222222222222";

const env = { DATABASE_URL: "postgres://fake.invalid/test", JWT_SIGNING_SECRET: JWT_SECRET } as never;

async function tokenFor(userId: string): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(JWT_SECRET));
}

async function call(method: string, token: string | null): Promise<Response> {
  const headers: Record<string, string> = token ? { Authorization: `Bearer ${token}` } : {};
  return worker.fetch(new Request("https://api.test/v1/admin/user-locations", { method, headers }), env);
}

const read = async () => call("GET", await tokenFor(ADMIN));

type Script = {
  adminRows?: unknown[];
  personRows?: unknown[];
  failWith?: Error;
  logFailsWith?: Error;
  rateCount?: number;
};

const ADMIN_ROW = /AS is_admin\s+FROM app_users/;
const LIST = /u\.admin_consent_at IS NOT NULL/;
const LOG = /INSERT INTO admin_location_views/;

/** Answers each statement the route runs, told apart by their SQL text. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (s.failWith) throw s.failWith;
    if (ADMIN_ROW.test(query.text)) return s.adminRows ?? [{ is_admin: true }];
    if (LOG.test(query.text)) {
      if (s.logFailsWith) throw s.logFailsWith;
      return [];
    }
    if (LIST.test(query.text)) return s.personRows ?? [];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

function statement(pattern: RegExp) {
  return queries.find((query) => pattern.test(query.text));
}

const folded = (text: string) => text.replace(/\s+/g, " ");

function personRow(overrides: Record<string, unknown> = {}) {
  return {
    handle: "@alice", avatar_url: "https://media.test/a.jpg", latitude: 13.75, longitude: 100.5,
    location_updated_at: "2026-12-22T10:00:00.000Z", sex: "female", ...overrides,
  };
}

const people = (count: number) => Array.from({ length: count }, (_, index) => personRow({ handle: `@person${index}` }));

describe("GET /v1/admin/user-locations", () => {
  beforeEach(() => resetFakeNeon());

  it("needs a signed-in viewer", async () => {
    script();
    assert.equal((await call("GET", null)).status, 401);
    assert.equal((await call("GET", "not-a-token")).status, 401);
    assert.equal(queries.length, 0);
  });

  it("limits reads per admin", async () => {
    script({ rateCount: 31 });
    assert.equal((await read()).status, 429);
    assert.ok(statement(/rate_limit_counters/)?.values.includes(`admin-locations:${ADMIN}`));
    assert.equal(statement(ADMIN_ROW), undefined);
  });

  it("answers 401 when the token outlived its account", async () => {
    script({ adminRows: [] });
    const res = await read();
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: "account not found" });
    assert.equal(statement(LIST), undefined);
    assert.equal(statement(LOG), undefined);
  });

  // A dev-login account is no admin even with the flag, so the dev-login secret never opens the list.
  it("answers 403 to anyone who is not an admin, and reads and logs nothing", async () => {
    script({ adminRows: [{ is_admin: false }], personRows: [personRow()] });
    const res = await read();
    assert.equal(res.status, 403);
    assert.deepEqual(await res.json(), { error: "admin only" });
    assert.match(folded(statement(ADMIN_ROW)!.text), /is_admin AND apple_sub NOT LIKE 'dev:%' AS is_admin/);
    assert.deepEqual(statement(ADMIN_ROW)!.values, [ADMIN]);
    assert.equal(statement(LIST), undefined);
    assert.equal(statement(LOG), undefined);
  });

  it("sends the people who agreed, rounded, with six keys and no id", async () => {
    script({
      personRows: [
        personRow({ latitude: 13.75678, longitude: "100.50149" }),
        personRow({ handle: "@bob", avatar_url: null, location_updated_at: null, sex: null }),
      ],
    });
    const res = await read();
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.deepEqual(await res.json(), {
      items: [
        { handle: "@alice", avatarURL: "https://media.test/a.jpg", latitude: 13.757, longitude: 100.501, locationUpdatedAt: "2026-12-22T10:00:00.000Z", sex: "female" },
        { handle: "@bob", avatarURL: null, latitude: 13.75, longitude: 100.5, locationUpdatedAt: null, sex: null },
      ],
      truncated: false,
    });
  });

  it("asks only for sharers who agreed, are located and have no block with the admin, never the admin", async () => {
    script();
    await read();
    const list = statement(LIST);
    assert.ok(list);
    const text = folded(list.text);
    assert.match(
      text,
      /WHERE u\.shares_location AND u\.admin_consent_at IS NOT NULL AND u\.latitude IS NOT NULL AND u\.longitude IS NOT NULL AND u\.id <> \?::uuid AND NOT EXISTS \(SELECT 1 FROM user_blocks b WHERE \(b\.blocker_user_id = \?::uuid AND b\.blocked_user_id = u\.id\) OR \(b\.blocker_user_id = u\.id AND b\.blocked_user_id = \?::uuid\)\) ORDER BY u\.location_updated_at DESC NULLS LAST, u\.handle LIMIT \?/,
    );
    assert.equal(ADMIN_LOCATION_LIMIT, 500);
    assert.deepEqual(list.values, [ADMIN, ADMIN, ADMIN, ADMIN_LOCATION_LIMIT + 1]);
    const selected = /^\s*SELECT (.*?) FROM /.exec(text)?.[1];
    assert.ok(selected, "the statement selects columns");
    assert.doesNotMatch(selected, /\bid\b/, "no account id is sent back");
  });

  it("logs every list it sends, with the number of people, an empty one too", async () => {
    for (const count of [0, 2]) {
      resetFakeNeon();
      script({ personRows: people(count) });
      assert.equal((await read()).status, 200);
      const log = statement(LOG);
      assert.match(folded(log!.text), /INSERT INTO admin_location_views \(admin_user_id, people_count\) VALUES \(\?::uuid, \?\)/);
      assert.deepEqual(log!.values, [ADMIN, count]);
    }
  });

  it("sends the newest 500 and says there were more", async () => {
    for (const [found, truncated] of [[500, false], [501, true]] as const) {
      resetFakeNeon();
      script({ personRows: people(found) });
      const body = (await (await read()).json()) as { items: unknown[]; truncated: boolean };
      assert.equal(body.items.length, 500, `${found} rows`);
      assert.equal(body.truncated, truncated, `${found} rows`);
      assert.deepEqual(statement(LOG)!.values, [ADMIN, 500]);
    }
  });

  it("sends no list when the read cannot be logged", async (t) => {
    t.mock.method(console, "error", () => {});
    script({ personRows: [personRow()], logFailsWith: new Error("secret-detail") });
    const res = await read();
    assert.equal(res.status, 500);
    const text = await res.text();
    assert.deepEqual(JSON.parse(text), { error: "failed to load user locations" });
    assert.doesNotMatch(text, /@alice|secret-detail/);
  });

  it("hides the database's message on a failure", async (t) => {
    t.mock.method(console, "error", () => {});
    script({ failWith: Object.assign(new Error("secret-detail"), { code: "57P01" }) });
    const res = await read();
    assert.equal(res.status, 500);
    assert.doesNotMatch(await res.text(), /secret-detail/);
  });

  it("answers 503 and asks nothing when the database is not configured", async () => {
    script();
    assert.equal((await handleAdminUserLocations({} as never, ADMIN)).status, 503);
    assert.equal(queries.length, 0);
  });

  it("is not a list for any other verb", async () => {
    script({ personRows: [personRow()] });
    assert.notEqual((await call("POST", await tokenFor(ADMIN))).status, 200);
    assert.equal(statement(ADMIN_ROW), undefined);
    assert.equal(statement(LIST), undefined);
  });
});
