// The two push-device routes (src/routes/pushDevices.ts): PUT registers an iPhone's APNs device token with the signed-in account,
// DELETE takes it off again. Every request goes through the Worker's own router (worker.fetch) with the programmable fake that
// scripts/test-push.mjs swaps in for @neondatabase/serverless, so no database is ever contacted, and the statements a request
// ran are told apart by their SQL text. Neither route calls Apple, and a tripwire replaces the global fetch for the whole file,
// so a test that fell through to the network would fail without going anywhere.
//
// Usage: npm run test:push

import assert from "node:assert/strict";
import { after, afterEach, beforeEach, describe, it, mock } from "node:test";

import { SignJWT } from "jose";

import worker from "../../src/index";
import {
  handlePushDeviceRegister,
  handlePushDeviceUnregister,
  MAX_DEVICES_PER_ACCOUNT,
} from "../../src/routes/pushDevices";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import type { Query } from "../fakes/neon";

// Throwaway values made up for the tests; none of them is a real secret or a real device.
const JWT_SECRET = "push-devices-test-signing-secret-0123456789abcdef";
const VIEWER = "11111111-1111-4111-8111-111111111111";
const ALICE = "22222222-2222-4222-8222-222222222222";
const PATH = "/v1/users/me/push-device";
const DEVICE_TOKEN = "0f1e2d3c4b5a69788796a5b4c3d2e1f0".repeat(2);
const OTHER_TOKEN = "a1b2c3d4e5f60718293a4b5c6d7e8f90".repeat(2);
/** Put into every error the fake database throws, so that an answer or a log line that repeats an error is caught. */
const SECRET_DETAIL = "secret-detail";

const env = { DATABASE_URL: "postgres://fake.invalid/test", JWT_SIGNING_SECRET: JWT_SECRET } as never;
const envWithoutDatabase = { JWT_SIGNING_SECRET: JWT_SECRET } as never;

const INVALID_BODY = '{"error":"invalid push device"}';

// The tripwire: nothing in this file may reach the network, so the global fetch is replaced by a function that records the call
// and throws. A test that falls through to it fails in afterEach.
const globals = globalThis as unknown as { fetch: typeof fetch };
const realFetch = globals.fetch;
const strayFetches: string[] = [];
globals.fetch = (async (input: string | URL | Request) => {
  strayFetches.push(String(input));
  throw new TypeError("the real fetch must never be called by these tests");
}) as typeof fetch;
after(() => {
  globals.fetch = realFetch;
});

// Every line the code writes to the console is kept for the test. Whatever a test is about, none may hold a device token or the
// text of a database error: the check runs after each of them.
const levels = ["log", "info", "warn", "error", "debug"] as const;
const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<
  (typeof levels)[number],
  typeof console.log
>;
/** Each line as "<level>: <the arguments joined by spaces>". */
const logged: string[] = [];

beforeEach(() => {
  resetFakeNeon();
  logged.length = 0;
  strayFetches.length = 0;
  for (const level of levels) {
    console[level] = (...args: unknown[]) => void logged.push(`${level}: ${args.map(String).join(" ")}`);
  }
});

afterEach(() => {
  for (const level of levels) console[level] = realConsole[level];
  mock.timers.reset();
  assert.deepEqual(strayFetches, [], "the real fetch was called");
  assertNothingSecretWasLogged();
});

/** The device tokens (and any 16 characters of them) and the text of a database error are what no log line may hold. */
function assertNothingSecretWasLogged(): void {
  const secrets: Array<[string, string]> = [["the text of a database error", SECRET_DETAIL]];
  for (const token of [DEVICE_TOKEN, OTHER_TOKEN]) {
    secrets.push(["a device token", token]);
    for (let start = 0; start + 16 <= token.length; start += 1) {
      secrets.push(["a piece of a device token", token.slice(start, start + 16)]);
    }
  }
  for (const line of logged) {
    for (const [what, text] of secrets) {
      assert.ok(!line.includes(text), `a log line holds ${what}`);
    }
  }
}

async function tokenFor(userId: string, secret = JWT_SECRET): Promise<string> {
  return new SignJWT({})
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(secret));
}

async function bearerFor(userId: string): Promise<string> {
  return `Bearer ${await tokenFor(userId)}`;
}

/** One request to the Worker. `body` undefined sends none at all; `authorization` null sends no Authorization header. */
async function send(
  method: string,
  body: string | undefined,
  authorization: string | null,
  headers: Record<string, string> = {},
  runtimeEnv: never = env,
): Promise<Response> {
  const sent: Record<string, string> = { ...headers };
  if (authorization !== null) sent.Authorization = authorization;
  return worker.fetch(new Request(`https://api.test${PATH}`, { method, headers: sent, body }), runtimeEnv);
}

/** PUT or DELETE as VIEWER unless another `authorization` is given. */
async function put(body: string | undefined, authorization?: string): Promise<Response> {
  return send("PUT", body, authorization ?? (await bearerFor(VIEWER)));
}
async function remove(body: string | undefined, authorization?: string): Promise<Response> {
  return send("DELETE", body, authorization ?? (await bearerFor(VIEWER)));
}

const registerBody = (token = DEVICE_TOKEN, environment: unknown = "sandbox") => JSON.stringify({ token, environment });
const removeBody = (token = DEVICE_TOKEN) => JSON.stringify({ token });

/** Lowercase hex of exactly `length` characters. */
const hex = (length: number) => DEVICE_TOKEN.repeat(Math.ceil(length / DEVICE_TOKEN.length)).slice(0, length);

// The statements the routes run, told apart by their SQL text. The upsert and the trim are two statements of one PUT.
const LIMIT_COUNTER = /rate_limit_counters/;
const UPSERT = /INSERT INTO push_devices/;
const TRIM = /DELETE FROM push_devices[\s\S]*NOT IN/;
const REMOVE = /DELETE FROM push_devices\s+WHERE device_token = \?/;

function kind(query: Query): string {
  if (LIMIT_COUNTER.test(query.text)) return "limit";
  if (UPSERT.test(query.text)) return "register";
  if (TRIM.test(query.text)) return "trim";
  if (REMOVE.test(query.text)) return "remove";
  return `unexpected: ${query.text}`;
}

/** The statements that ran, as the names above, in the order they ran. */
const ran = () => queries.map(kind);

type Script = {
  rateCount?: number;
  upsertError?: unknown;
  trimError?: unknown;
  removeError?: unknown;
  removeRows?: unknown[];
};

/** Answers each statement the routes run; throw from it, as the real driver does, for a statement that is to fail. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (LIMIT_COUNTER.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (UPSERT.test(query.text)) {
      if (s.upsertError !== undefined) throw s.upsertError;
      return [];
    }
    if (TRIM.test(query.text)) {
      if (s.trimError !== undefined) throw s.trimError;
      return [];
    }
    if (REMOVE.test(query.text)) {
      if (s.removeError !== undefined) throw s.removeError;
      return s.removeRows ?? [];
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

const statement = (pattern: RegExp) => queries.find((query) => pattern.test(query.text));
const statementsMatching = (pattern: RegExp) => queries.filter((query) => pattern.test(query.text));
/** The statement on one line, with no space just inside a parenthesis, so that how the source lays it out does not matter. */
const folded = (text: string) => text.replace(/\s+/g, " ").replace(/\( /g, "(").replace(/ \)/g, ")").trim();

/** An error as the database driver throws it: a message that holds a secret, and a SQLSTATE `code` unless it is undefined. */
function databaseError(code: string | undefined): Error {
  const error = new Error(`database failure ${SECRET_DETAIL} ${DEVICE_TOKEN}`);
  return code === undefined ? error : Object.assign(error, { code });
}

/** A body that is the valid one but for a `pad` field, of exactly `bytes` bytes. */
function paddedBody(bytes: number): string {
  const size = (text: string) => new TextEncoder().encode(text).byteLength;
  const make = (padLength: number) => JSON.stringify({ token: DEVICE_TOKEN, environment: "sandbox", pad: "x".repeat(padLength) });
  const body = make(bytes - size(make(0)));
  assert.equal(size(body), bytes, "the padded body has the size the test asks for");
  return body;
}

type BadBody = { name: string; body: string | undefined; sent?: string };

const withToken = (token: unknown) => JSON.stringify({ token, environment: "sandbox" });
const badToken = (name: string, token: string): BadBody => ({
  name,
  body: withToken(token),
  // Nothing to look for in an answer when nothing was sent (every text includes the empty one).
  ...(token === "" ? {} : { sent: token }),
});

/** Bodies that are no push device whatever the verb: nothing parses, or the token is not lowercase hex of 32 to 400 characters. */
const BAD_BODIES: BadBody[] = [
  { name: "no body at all", body: undefined },
  { name: "an empty body", body: "" },
  { name: "a body of only whitespace", body: "  \n " },
  { name: "text that is not JSON", body: "not json", sent: "not json" },
  { name: "JSON that is cut off", body: `{"token":"${DEVICE_TOKEN}"`, sent: DEVICE_TOKEN },
  { name: "JSON null", body: "null" },
  { name: "a JSON string", body: JSON.stringify(DEVICE_TOKEN), sent: DEVICE_TOKEN },
  { name: "a JSON number", body: "42" },
  { name: "a JSON array", body: JSON.stringify([{ token: DEVICE_TOKEN, environment: "sandbox" }]), sent: DEVICE_TOKEN },
  { name: "no token", body: JSON.stringify({ environment: "sandbox" }) },
  { name: "a token that is null", body: withToken(null) },
  { name: "a token that is a number", body: withToken(1234567890) },
  { name: "a token that is true", body: withToken(true) },
  { name: "a token that is a list", body: withToken([DEVICE_TOKEN]), sent: DEVICE_TOKEN },
  { name: "a token that is an object", body: withToken({ hex: DEVICE_TOKEN }), sent: DEVICE_TOKEN },
  badToken("an empty token", ""),
  badToken("uppercase hex of the right length", DEVICE_TOKEN.toUpperCase()),
  badToken("lowercase hex with one capital", `A${DEVICE_TOKEN.slice(1)}`),
  badToken("a token of 31 characters", hex(31)),
  badToken("a token of 401 characters", hex(401)),
  badToken("a non-hex letter in a token of the right length", `g${DEVICE_TOKEN.slice(1)}`),
  badToken("a trailing newline after 64 hex characters", `${DEVICE_TOKEN}\n`),
  badToken("a trailing carriage return and newline", `${DEVICE_TOKEN}\r\n`),
  badToken("a leading newline", `\n${DEVICE_TOKEN}`),
  badToken("a trailing space", `${DEVICE_TOKEN} `),
  badToken("a leading space", ` ${DEVICE_TOKEN}`),
  badToken("a space inside", `${DEVICE_TOKEN.slice(0, 32)} ${DEVICE_TOKEN.slice(32)}`),
  badToken("a trailing NUL character", `${DEVICE_TOKEN}\u0000`),
  badToken("a leading 0x on a token of the right length", `0x${DEVICE_TOKEN.slice(2)}`),
  badToken("a leading 0x before 64 hex characters", `0x${DEVICE_TOKEN}`),
  badToken("an Arabic-Indic digit in place of a digit", `\u0663${DEVICE_TOKEN.slice(1)}`),
  badToken(
    "the angle-bracket form Xcode prints for a device token",
    `<${DEVICE_TOKEN.match(/.{8}/g)?.join(" ")}>`,
  ),
];

/** Bodies with a good token and a wrong `environment`: a PUT refuses them, a DELETE does not read the field. */
const withEnvironment = (name: string, environment: unknown): BadBody => ({
  name,
  body: registerBody(DEVICE_TOKEN, environment),
  sent: DEVICE_TOKEN,
});
const BAD_ENVIRONMENT_BODIES: BadBody[] = [
  { name: "no environment", body: JSON.stringify({ token: DEVICE_TOKEN }), sent: DEVICE_TOKEN },
  withEnvironment("the environment staging", "staging"),
  withEnvironment("an environment that is a number", 1),
  withEnvironment("an environment that is null", null),
  withEnvironment("an environment that is true", true),
  withEnvironment("an empty environment", ""),
  withEnvironment("Sandbox with a capital", "Sandbox"),
  withEnvironment("PRODUCTION in capitals", "PRODUCTION"),
  withEnvironment("sandbox with a trailing space", "sandbox "),
  withEnvironment("a list holding sandbox", ["sandbox"]),
  withEnvironment("an object naming sandbox", { name: "sandbox" }),
];

describe("PUT and DELETE /v1/users/me/push-device: the session and the limit", () => {
  it("needs a signed-in caller and runs nothing without one", async () => {
    script();
    const otherKey = await tokenFor(VIEWER, "another-signing-secret-0123456789abcdef");
    const callers: Array<[string, string | null]> = [
      ["no Authorization header", null],
      ["a token that is no token", "Bearer not-a-token"],
      ["a token signed with another key", `Bearer ${otherKey}`],
      ["another scheme", "Token not-a-bearer-token-0123456789abcdef"],
    ];
    for (const method of ["PUT", "DELETE"]) {
      for (const [name, authorization] of callers) {
        const res = await send(method, method === "PUT" ? registerBody() : removeBody(), authorization);
        assert.equal(res.status, 401, `${method} with ${name}`);
        assert.deepEqual(await res.json(), { error: "authentication required" }, `${method} with ${name}`);
      }
    }
    assert.deepEqual(queries, [], "no statement runs for a caller nobody vouches for, not even the limit's counter");
  });

  it("counts each account's requests in 60-second windows: the 20th is served, the 21st is a 429", async () => {
    // Not on a minute boundary, so a window of any other length starts at another time and ends at another time.
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-12-19T10:07:20.000Z") });
    for (const [method, body] of [["PUT", registerBody()], ["DELETE", removeBody()]] as const) {
      resetFakeNeon();
      script({ rateCount: 20 });
      const served = await send(method, body, await bearerFor(VIEWER));
      assert.equal(served.status, 200, `${method}: the 20th request of the minute is served`);
      const counter = statement(LIMIT_COUNTER);
      assert.equal(counter?.values[0], `push-device:${VIEWER}`, `${method}: the bucket is the scope and the account`);
      assert.equal(counter?.values[1], "2026-12-19T10:07:00.000Z", `${method}: the window starts on the minute`);

      resetFakeNeon();
      script({ rateCount: 21 });
      const limited = await send(method, body, await bearerFor(VIEWER));
      assert.equal(limited.status, 429, `${method}: the 21st request is refused`);
      assert.equal(limited.headers.get("retry-after"), "40", `${method}: 40 seconds are left of the window`);
      assert.deepEqual(await limited.json(), { error: "too many requests" });
      assert.deepEqual(ran(), ["limit"], `${method}: no device statement runs past the limit`);
    }
  });

  it("keeps a count for each account: the bucket is the caller's, whichever verb it sends", async () => {
    script();
    assert.equal((await put(registerBody(), await bearerFor(ALICE))).status, 200);
    assert.equal((await remove(removeBody(), await bearerFor(ALICE))).status, 200);
    assert.deepEqual(
      statementsMatching(LIMIT_COUNTER).map((query) => query.values[0]),
      [`push-device:${ALICE}`, `push-device:${ALICE}`],
    );
  });

  it("answers 429 before it reads the body", async () => {
    script({ rateCount: 21 });
    for (const method of ["PUT", "DELETE"]) {
      const res = await send(method, "not json", await bearerFor(VIEWER));
      assert.equal(res.status, 429, method);
    }
    assert.deepEqual(ran(), ["limit", "limit"]);
  });

  it("answers through withCors like the other routes, whatever it answers", async () => {
    const origin = "https://app.test";
    const cases: Array<[string, Script, string | undefined, number]> = [
      ["PUT", {}, registerBody(), 200],
      ["DELETE", {}, removeBody(), 200],
      ["PUT", {}, "not json", 400],
      ["DELETE", {}, "", 400],
      ["PUT", { rateCount: 21 }, registerBody(), 429],
      ["PUT", { upsertError: databaseError("23503") }, registerBody(), 401],
      ["PUT", { upsertError: databaseError("57P01") }, registerBody(), 500],
      ["DELETE", { removeError: databaseError("57P01") }, removeBody(), 500],
    ];
    for (const [method, scripted, body, status] of cases) {
      resetFakeNeon();
      script(scripted);
      const res = await send(method, body, await bearerFor(VIEWER), { Origin: origin });
      assert.equal(res.status, status, `${method} ${status}`);
      assert.equal(res.headers.get("access-control-allow-origin"), origin, `${method} ${status}`);
      assert.match(res.headers.get("access-control-allow-methods") ?? "", /PUT.*DELETE/, `${method} ${status}`);
    }
    // The answer for no session comes from the router, and is no different.
    const noSession = await send("PUT", registerBody(), null, { Origin: origin });
    assert.equal(noSession.status, 401);
    assert.equal(noSession.headers.get("access-control-allow-origin"), origin);
  });
});

describe("PUT /v1/users/me/push-device: a body that is no push device", () => {
  for (const row of [...BAD_BODIES, ...BAD_ENVIRONMENT_BODIES]) {
    it(`refuses ${row.name} with a 400 that repeats nothing and runs no device statement`, async () => {
      script();
      const res = await put(row.body);
      assert.equal(res.status, 400);
      const text = await res.text();
      assert.equal(text, INVALID_BODY);
      if (row.sent !== undefined) assert.ok(!text.includes(row.sent), "the answer repeats what was sent");
      assert.deepEqual(ran(), ["limit"], "only the limit's counter ran");
      assert.deepEqual(logged, [], "nothing is logged for a body that is wrong");
    });
  }

  it("refuses a body of 4,097 bytes, valid or not, and takes one of exactly 4,096", async () => {
    script();
    const tooLarge = await put(paddedBody(4097));
    assert.equal(tooLarge.status, 400);
    assert.equal(await tooLarge.text(), INVALID_BODY);
    assert.deepEqual(ran(), ["limit"]);

    resetFakeNeon();
    script();
    const exactly = await put(paddedBody(4096));
    assert.equal(exactly.status, 200, "the cap counts bytes and is inclusive");
    assert.deepEqual(ran(), ["limit", "register", "trim"]);
  });

  it("refuses a body whose Content-Length is over 4,096, whatever the body holds", async () => {
    script();
    const res = await send("PUT", registerBody(), await bearerFor(VIEWER), { "content-length": "5000" });
    assert.equal(res.status, 400);
    assert.equal(await res.text(), INVALID_BODY);
    assert.deepEqual(ran(), ["limit"]);
  });

  it("answers the same 400 when the body breaks while it is read, and repeats nothing of the error", async () => {
    script();
    for (const method of ["PUT", "DELETE"]) {
      const broken = new ReadableStream({
        start(controller) {
          controller.error(new Error(`broken ${SECRET_DETAIL} ${DEVICE_TOKEN}`));
        },
      });
      const request = new Request(`https://api.test${PATH}`, {
        method,
        headers: { Authorization: await bearerFor(VIEWER) },
        body: broken,
        duplex: "half",
      } as RequestInit);
      const res = await worker.fetch(request, env);
      assert.equal(res.status, 400, method);
      assert.equal(await res.text(), INVALID_BODY, method);
    }
    assert.deepEqual(ran(), ["limit", "limit"]);
    assert.deepEqual(logged, []);
  });
});

describe("PUT /v1/users/me/push-device: registering", () => {
  it("answers 200 {registered:true}, with the upsert and then the trim", async () => {
    script();
    const res = await put(registerBody());
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/json; charset=utf-8");
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.equal(await res.text(), '{"registered":true}');
    assert.deepEqual(ran(), ["limit", "register", "trim"]);
    assert.deepEqual(logged, []);
  });

  for (const environment of ["sandbox", "production"]) {
    it(`upserts the token for the caller by its token, binding ${environment}`, async () => {
      script();
      assert.equal((await put(registerBody(DEVICE_TOKEN, environment))).status, 200);
      const upsert = statement(UPSERT);
      assert.ok(upsert, "a registration inserts a row");
      const text = folded(upsert.text);
      assert.match(
        text,
        /^INSERT INTO push_devices \(device_token, user_id, environment\) VALUES \(\?, \?::uuid, \?\) ON CONFLICT/,
      );
      // The row of a token that is already there is taken over: it goes to the caller, with the environment and the time of
      // this registration. Nothing follows, so no condition stops the takeover.
      assert.match(
        text,
        /ON CONFLICT \(device_token\) DO UPDATE SET user_id = EXCLUDED\.user_id, environment = EXCLUDED\.environment, updated_at = now\(\)$/,
      );
      assert.deepEqual(upsert.values, [DEVICE_TOKEN, VIEWER, environment]);
    });
  }

  it("accepts a token of exactly 32 and of exactly 400 lowercase hex characters", async () => {
    for (const length of [32, 400]) {
      resetFakeNeon();
      script();
      const token = hex(length);
      assert.equal((await put(registerBody(token))).status, 200, `${length} characters`);
      assert.deepEqual(statement(UPSERT)?.values, [token, VIEWER, "sandbox"], `${length} characters`);
    }
  });

  it("then keeps the caller's 10 newest phones: the trim names only the caller's rows, and the 10 is a bound value", async () => {
    script();
    assert.equal((await put(registerBody())).status, 200);
    const trims = statementsMatching(TRIM);
    assert.equal(trims.length, 1, "exactly one trim");
    const text = folded(trims[0].text);
    // The rows to drop are the caller's own ...
    assert.match(text, /^DELETE FROM push_devices WHERE user_id = \?::uuid AND device_token NOT IN \(/);
    // ... and the rows to keep are picked from the caller's own, newest first, with a tie-break that is the same every time.
    assert.match(
      text,
      /\(SELECT device_token FROM push_devices WHERE user_id = \?::uuid ORDER BY updated_at DESC, device_token LIMIT \?::int\)$/,
    );
    assert.equal(MAX_DEVICES_PER_ACCOUNT, 10);
    assert.deepEqual(trims[0].values, [VIEWER, VIEWER, MAX_DEVICES_PER_ACCOUNT]);
    assert.doesNotMatch(text, /\d/, "the cap is a bound value: no number is written into the SQL text");
    assert.ok(ran().indexOf("trim") > ran().indexOf("register"), "the trim runs after the registration");
  });

  it("answers two identical PUTs the same, and each runs both statements", async () => {
    script();
    const first = await put(registerBody());
    const second = await put(registerBody());
    assert.equal(first.status, 200);
    assert.equal(second.status, 200);
    assert.equal(await first.text(), await second.text());
    assert.deepEqual(ran(), ["limit", "register", "trim", "limit", "register", "trim"]);
    const [firstUpsert, secondUpsert] = statementsMatching(UPSERT);
    assert.deepEqual(secondUpsert, firstUpsert, "the same statement with the same values");
  });

  it("is the same statement when a second account registers the same token, which moves the phone to them", async () => {
    script();
    assert.equal((await put(registerBody(), await bearerFor(VIEWER))).status, 200);
    assert.equal((await put(registerBody(), await bearerFor(ALICE))).status, 200);
    const upserts = statementsMatching(UPSERT);
    assert.equal(upserts.length, 2);
    assert.equal(upserts[1].text, upserts[0].text, "one statement, which sets user_id on a conflict");
    assert.deepEqual(upserts[0].values, [DEVICE_TOKEN, VIEWER, "sandbox"]);
    assert.deepEqual(upserts[1].values, [DEVICE_TOKEN, ALICE, "sandbox"]);
    // Each account's trim is about that account and no other.
    assert.deepEqual(
      statementsMatching(TRIM).map((trim) => trim.values),
      [
        [VIEWER, VIEWER, 10],
        [ALICE, ALICE, 10],
      ],
    );
  });

  it("does not read the fields it does not know", async () => {
    script();
    const body = JSON.stringify({ token: DEVICE_TOKEN, environment: "production", user_id: ALICE, userId: ALICE, handle: "@alice" });
    assert.equal((await put(body)).status, 200);
    assert.deepEqual(statement(UPSERT)?.values, [DEVICE_TOKEN, VIEWER, "production"], "the caller is the session's, never the body's");
  });

  it("answers 401 account not found when the account is gone (a foreign-key error), and trims nothing", async () => {
    script({ upsertError: databaseError("23503") });
    const res = await put(registerBody());
    assert.equal(res.status, 401);
    assert.equal(await res.text(), '{"error":"account not found"}');
    assert.deepEqual(ran(), ["limit", "register"]);
    assert.deepEqual(logged, []);
  });

  it("answers 500 failed to save push device for any other statement error, and says nothing of the error", async () => {
    script({ upsertError: databaseError("57P01") });
    const res = await put(registerBody());
    assert.equal(res.status, 500);
    assert.equal(await res.text(), '{"error":"failed to save push device"}');
    assert.deepEqual(ran(), ["limit", "register"], "the trim does not run after a registration that failed");
    // The log line holds a fixed text and the SQLSTATE: not the message, which can hold the token.
    assert.deepEqual(logged, ["error: push device save failed 57P01"]);
  });

  it("answers 500 too when the trim fails, after the phone was saved", async () => {
    script({ trimError: databaseError("40001") });
    const res = await put(registerBody());
    assert.equal(res.status, 500);
    assert.equal(await res.text(), '{"error":"failed to save push device"}');
    assert.deepEqual(ran(), ["limit", "register", "trim"]);
    assert.deepEqual(logged, ["error: push device save failed 40001"]);
  });

  const odd: Array<[string, unknown]> = [
    ["an error without a code", databaseError(undefined)],
    ["a code that is no SQLSTATE", databaseError("ECONNRESET")],
    ["a code that carries the message", databaseError(`57P01 ${SECRET_DETAIL}`)],
    ["a code in lowercase", databaseError("abcde")],
    ["a string that was thrown", `${SECRET_DETAIL} ${DEVICE_TOKEN}`],
    ["null that was thrown", null],
  ];
  for (const [name, thrown] of odd) {
    it(`logs a fixed line and no code for ${name}`, async () => {
      script({ upsertError: thrown });
      const res = await put(registerBody());
      assert.equal(res.status, 500);
      assert.equal(await res.text(), '{"error":"failed to save push device"}');
      assert.deepEqual(logged, ["error: push device save failed"]);
    });
  }
});

describe("DELETE /v1/users/me/push-device", () => {
  for (const row of BAD_BODIES) {
    it(`refuses ${row.name} the way a PUT does`, async () => {
      script();
      const res = await remove(row.body);
      assert.equal(res.status, 400);
      const text = await res.text();
      assert.equal(text, INVALID_BODY);
      if (row.sent !== undefined) assert.ok(!text.includes(row.sent), "the answer repeats what was sent");
      assert.deepEqual(ran(), ["limit"], "only the limit's counter ran");
      assert.deepEqual(logged, []);
    });
  }

  it("refuses a body of 4,097 bytes and takes one of exactly 4,096", async () => {
    script();
    const tooLarge = await remove(paddedBody(4097));
    assert.equal(tooLarge.status, 400);
    assert.equal(await tooLarge.text(), INVALID_BODY);
    assert.deepEqual(ran(), ["limit"]);

    resetFakeNeon();
    script();
    assert.equal((await remove(paddedBody(4096))).status, 200, "the cap counts bytes and is inclusive");
    assert.deepEqual(ran(), ["limit", "remove"]);
  });

  it("answers 200 {registered:false} and runs one DELETE of the caller's row for that token", async () => {
    script();
    const res = await remove(removeBody());
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/json; charset=utf-8");
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.equal(await res.text(), '{"registered":false}');
    assert.deepEqual(ran(), ["limit", "remove"], "one statement, and no trim");
    const removal = statement(REMOVE);
    assert.equal(folded(removal?.text ?? ""), "DELETE FROM push_devices WHERE device_token = ? AND user_id = ?::uuid");
    assert.deepEqual(removal?.values, [DEVICE_TOKEN, VIEWER]);
    assert.deepEqual(logged, []);
  });

  it("answers the same whether a row went or not", async () => {
    script({ removeRows: [] });
    const none = await remove(removeBody());
    resetFakeNeon();
    script({ removeRows: [{ device_token: DEVICE_TOKEN }] });
    const one = await remove(removeBody());
    assert.equal(none.status, 200);
    assert.equal(one.status, 200);
    assert.equal(await none.text(), '{"registered":false}');
    assert.equal(await one.text(), '{"registered":false}');
  });

  it("takes a row only when it is the caller's: the owner is the session's, never the body's", async () => {
    script();
    const body = JSON.stringify({ token: OTHER_TOKEN, user_id: VIEWER, userId: VIEWER });
    assert.equal((await remove(body, await bearerFor(ALICE))).status, 200);
    assert.deepEqual(statement(REMOVE)?.values, [OTHER_TOKEN, ALICE]);
  });

  it("does not read environment: a wrong one, a missing one and a right one all remove the phone", async () => {
    for (const row of [...BAD_ENVIRONMENT_BODIES, withEnvironment("a right environment", "production")]) {
      resetFakeNeon();
      script();
      const res = await remove(row.body);
      assert.equal(res.status, 200, row.name);
      assert.equal(await res.text(), '{"registered":false}', row.name);
      assert.deepEqual(statement(REMOVE)?.values, [DEVICE_TOKEN, VIEWER], row.name);
    }
  });

  it("accepts a token of exactly 32 and of exactly 400 lowercase hex characters", async () => {
    for (const length of [32, 400]) {
      resetFakeNeon();
      script();
      const token = hex(length);
      assert.equal((await remove(removeBody(token))).status, 200, `${length} characters`);
      assert.deepEqual(statement(REMOVE)?.values, [token, VIEWER], `${length} characters`);
    }
  });

  it("answers 500 failed to remove push device on a statement error, and says nothing of the error", async () => {
    script({ removeError: databaseError("57P01") });
    const res = await remove(removeBody());
    assert.equal(res.status, 500);
    assert.equal(await res.text(), '{"error":"failed to remove push device"}');
    assert.deepEqual(logged, ["error: push device remove failed 57P01"]);
  });

  it("answers 401 account not found for a foreign-key error, as a PUT does", async () => {
    script({ removeError: databaseError("23503") });
    const res = await remove(removeBody());
    assert.equal(res.status, 401);
    assert.equal(await res.text(), '{"error":"account not found"}');
    assert.deepEqual(logged, []);
  });

  it("logs a fixed line and no code when the error has none, or has a code that is no SQLSTATE", async () => {
    for (const thrown of [databaseError(undefined), databaseError("ECONNRESET"), `${SECRET_DETAIL} ${DEVICE_TOKEN}`]) {
      logged.length = 0;
      resetFakeNeon();
      script({ removeError: thrown });
      const res = await remove(removeBody());
      assert.equal(res.status, 500);
      assert.deepEqual(logged, ["error: push device remove failed"]);
    }
  });
});

describe("the push-device handlers without a database", () => {
  it("answer 503 service configuration incomplete and run nothing, before they look at the body", async () => {
    script();
    for (const method of ["PUT", "DELETE"]) {
      for (const body of [method === "PUT" ? registerBody() : removeBody(), "not json", undefined]) {
        const res = await send(method, body, await bearerFor(VIEWER), {}, envWithoutDatabase);
        assert.equal(res.status, 503, `${method}`);
        assert.equal(await res.text(), '{"error":"service configuration incomplete"}', `${method}`);
      }
    }
    assert.deepEqual(queries, []);
  });

  it("answer the same when they are called directly, and also for an empty DATABASE_URL", async () => {
    script();
    for (const runtimeEnv of [{}, { DATABASE_URL: "" }]) {
      const registered = await handlePushDeviceRegister(
        new Request(`https://api.test${PATH}`, { method: "PUT", body: registerBody() }),
        runtimeEnv as never,
        VIEWER,
      );
      assert.equal(registered.status, 503);
      assert.equal(await registered.text(), '{"error":"service configuration incomplete"}');
      const removed = await handlePushDeviceUnregister(
        new Request(`https://api.test${PATH}`, { method: "DELETE", body: removeBody() }),
        runtimeEnv as never,
        VIEWER,
      );
      assert.equal(removed.status, 503);
      assert.equal(await removed.text(), '{"error":"service configuration incomplete"}');
    }
    assert.deepEqual(queries, []);
  });
});

describe("the push-device path for any other verb", () => {
  it("is no route: the verbs it did not add answer as they would for any other path", async () => {
    script();
    const token = await bearerFor(VIEWER);
    for (const method of ["POST", "PATCH", "HEAD"]) {
      const res = await send(method, undefined, token);
      assert.equal(res.status, 405, method);
    }
    // A GET is a profile lookup, and "me/push-device" is no handle.
    assert.equal((await send("GET", undefined, token)).status, 400);
    assert.deepEqual(queries, [], "nothing may reach the database");
  });
});

describe("the checks of this file", () => {
  it("catch a call to the real fetch", async () => {
    // The tripwire answers this one: the address never resolves, so nothing could leave even if it were not armed.
    await assert.rejects(fetch("https://tripwire.invalid/"), TypeError);
    assert.equal(strayFetches.length, 1, "the tripwire recorded the call");
    strayFetches.length = 0;
  });

  it("catch a device token, a piece of one and the text of a database error in a log line", () => {
    for (const secret of [DEVICE_TOKEN, OTHER_TOKEN, DEVICE_TOKEN.slice(10, 26), SECRET_DETAIL]) {
      logged.push(`error: push device save failed ${secret}`);
      assert.throws(() => assertNothingSecretWasLogged(), assert.AssertionError, secret);
      logged.length = 0;
    }
    logged.push("error: push device save failed 57P01");
    assertNothingSecretWasLogged();
  });
});
