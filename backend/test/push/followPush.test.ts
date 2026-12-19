// The follow push (src/push/followPush.ts): the alert a new follower causes, and notifyNewFollower, which claims the pair's 24
// hours and reads the followed person's phones in one statement, sends to each phone in turn and removes the tokens Apple
// called dead with one more.
//
// Nothing in this file reaches Apple, Cloudflare or a database. The database is the programmable fake that scripts/test-push.mjs
// swaps in for @neondatabase/serverless: the statements a call ran are told apart by their SQL text, and the rows each answers
// are the test's. Apple is a fake fetch handed to notifyNewFollower, and a tripwire replaces the global fetch for the whole
// file, so a call that fell through to the real one would fail its test without going anywhere. The key pair is generated on
// every run and is never written to a file.
//
// Usage: npm run test:push

import assert from "node:assert/strict";
import { after, afterEach, beforeEach, describe, it } from "node:test";

import { decodeJwt, decodeProtectedHeader, exportPKCS8, generateKeyPair, jwtVerify } from "jose";

import { resetApnsProviderTokenCache } from "../../src/push/apns";
import { followAlertPayload, notifyNewFollower } from "../../src/push/followPush";
import type { FollowPushEnv } from "../../src/push/followPush";
import { queries, resetFakeNeon, respondWith } from "../fakes/neon";
import type { Query } from "../fakes/neon";

// Throwaway values made up for the tests; none of them is a real credential, account or device.
const TEAM = "TEAM123456";
const KEY_ID = "KEY1234567";
const TOPIC = "com.example.marauders.test";
const FOLLOWER = "11111111-1111-4111-8111-111111111111";
const FOLLOWED = "22222222-2222-4222-8222-222222222222";
const HANDLE = "@alice";
const TOKEN_A = "0f1e2d3c4b5a69788796a5b4c3d2e1f0".repeat(2);
const TOKEN_B = "a1b2c3d4e5f60718293a4b5c6d7e8f90".repeat(2);
const TOKEN_C = "5e4d3c2b1a0f9e8d7c6b5a49382716f0".repeat(2);
const TOKENS = [TOKEN_A, TOKEN_B, TOKEN_C];
/** Put into every error the fake database throws and every answer Apple gives, so that a log line that repeats one is caught. */
const SECRET_DETAIL = "secret-detail";

/** The alert of the design, byte for byte, for the handle above. */
const ALERT =
  '{"aps":{"alert":{"loc-key":"push.follow.body","loc-args":["@alice"]},"sound":"default","thread-id":"follows"},"handle":"@alice"}';

async function newKeys() {
  const { publicKey, privateKey } = await generateKeyPair("ES256", { extractable: true });
  return { publicKey, pem: await exportPKCS8(privateKey) };
}
const keys = newKeys();

/** The Worker's environment as notifyNewFollower reads it: the database, the three APNs secrets and the app's bundle id. */
async function envWith(overrides: Partial<Record<keyof FollowPushEnv, unknown>> = {}): Promise<FollowPushEnv> {
  const { pem } = await keys;
  return {
    DATABASE_URL: "postgres://fake.invalid/test",
    APNS_TEAM_ID: TEAM,
    APNS_KEY_ID: KEY_ID,
    APNS_PRIVATE_KEY: pem,
    APPLE_CLIENT_ID: TOPIC,
    ...overrides,
  } as FollowPushEnv;
}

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

// Every line the code writes to the console is kept for the test. Whatever a test is about, none may hold a secret: the check
// runs after each of them.
const levels = ["log", "info", "warn", "error", "debug"] as const;
const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<
  (typeof levels)[number],
  typeof console.log
>;
/** Each line as "<level>: <the arguments joined by spaces>". */
const logged: string[] = [];
/** The provider token of every request the fake saw, to look for in the log. */
const seenProviderTokens: string[] = [];
/** What happened, in the order it happened: the statements ("claim", "delete") and the sends ("send A", "send B", ...). */
const events: string[] = [];

beforeEach(() => {
  resetFakeNeon();
  resetApnsProviderTokenCache();
  logged.length = 0;
  seenProviderTokens.length = 0;
  strayFetches.length = 0;
  events.length = 0;
  for (const level of levels) {
    console[level] = (...args: unknown[]) => void logged.push(`${level}: ${args.map(String).join(" ")}`);
  }
});

afterEach(async () => {
  for (const level of levels) console[level] = realConsole[level];
  assert.deepEqual(strayFetches, [], "the real fetch was called");
  await assertNothingSecretWasLogged();
});

/** The base64 lines of the key, joined: no log line may hold 40 characters in a row of them. */
async function keyBody(): Promise<string> {
  const { pem } = await keys;
  return pem
    .split("\n")
    .filter((line) => line !== "" && !line.startsWith("-----"))
    .join("");
}

/**
 * The device tokens (and any 16 characters of them), any 40 characters of the key, the provider token, the text of an error or
 * of Apple's answer, the follower's handle and both account ids are what no log line may hold. The assertion message names the
 * kind and never the line.
 */
async function assertNothingSecretWasLogged(): Promise<void> {
  const body = await keyBody();
  const secrets: Array<[string, string]> = [
    ["the text of an error or of Apple's answer", SECRET_DETAIL],
    ["the follower's handle", HANDLE.slice(1)],
    ["the follower's id", FOLLOWER],
    ["the followed account's id", FOLLOWED],
  ];
  for (const token of TOKENS) {
    secrets.push(["a device token", token]);
    for (let start = 0; start + 16 <= token.length; start += 1) {
      secrets.push(["a piece of a device token", token.slice(start, start + 16)]);
    }
  }
  for (let start = 0; start + 40 <= body.length; start += 1) {
    secrets.push(["a piece of the key", body.slice(start, start + 40)]);
  }
  for (const token of seenProviderTokens) {
    secrets.push(["the provider token", token]);
    for (const part of token.split(".")) secrets.push(["a part of the provider token", part]);
  }
  for (const line of logged) {
    for (const [what, text] of secrets) {
      assert.ok(!line.includes(text), `a log line holds ${what}`);
    }
  }
}

// The statements, told apart by their SQL text: the claim is the one that names follow_push_log, the removal the one that
// deletes from push_devices.
const CLAIM = /follow_push_log/;
const REMOVAL = /DELETE FROM push_devices/;

type PhoneRow = { device_token: string; environment: "sandbox" | "production"; follower_handle: string };

/** A row of the claim statement's answer: one phone of the followed account, with the follower's handle. */
const phone = (
  device_token: string,
  environment: PhoneRow["environment"] = "sandbox",
  follower_handle = HANDLE,
): PhoneRow => ({ device_token, environment, follower_handle });

type Script = { rows?: PhoneRow[]; claimError?: unknown; deleteError?: unknown };

/** Answers each statement notifyNewFollower runs; throw from it, as the real driver does, for a statement that is to fail. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (CLAIM.test(query.text)) {
      events.push("claim");
      if (s.claimError !== undefined) throw s.claimError;
      return s.rows ?? [];
    }
    if (REMOVAL.test(query.text)) {
      events.push("delete");
      if (s.deleteError !== undefined) throw s.deleteError;
      return [];
    }
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

const statementsMatching = (pattern: RegExp): Query[] => queries.filter((query) => pattern.test(query.text));
/** The statement on one line, with no space just inside a parenthesis, so that how the source lays it out does not matter. */
const folded = (text: string) => text.replace(/\s+/g, " ").replace(/\( /g, "(").replace(/ \)/g, ")").trim();

/** An error as the database driver throws it: a message that holds secrets, and a SQLSTATE `code` unless it is undefined. */
async function databaseError(code: string | undefined): Promise<Error> {
  const error = new Error(`database failure ${SECRET_DETAIL} ${TOKEN_A} ${HANDLE} ${(await keyBody()).slice(0, 60)}`);
  return code === undefined ? error : Object.assign(error, { code });
}

type ApnsCall = {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: unknown;
  signal: AbortSignal | null | undefined;
};

/** A device token, as the letter the tests call it, from the URL a send was made to. */
const labelOf = (url: string) => {
  const token = decodeURIComponent(url.split("/").pop() ?? "");
  const index = TOKENS.indexOf(token);
  return index < 0 ? "?" : "ABC"[index];
};

/**
 * Apple's push service, as far as notifyNewFollower can tell: it records each request, in `events` too, and answers what the
 * test hands back. Every send waits one turn of the event loop, so that sends which overlap would show: `mostInFlight` is the
 * most that were under way at once.
 */
function fakeApns(
  answer: (call: ApnsCall, index: number) => Response | Promise<Response> = () => new Response(null, { status: 200 }),
) {
  const calls: ApnsCall[] = [];
  let inFlight = 0;
  let mostInFlight = 0;
  const fetchImpl = (async (input: string | URL | Request, init?: RequestInit) => {
    const call: ApnsCall = {
      url: String(input),
      method: init?.method ?? "GET",
      headers: Object.fromEntries(new Headers(init?.headers).entries()),
      body: init?.body,
      signal: init?.signal,
    };
    const index = calls.push(call) - 1;
    events.push(`send ${labelOf(call.url)}`);
    const authorization = call.headers.authorization;
    if (authorization?.startsWith("bearer ")) seenProviderTokens.push(authorization.slice("bearer ".length));
    inFlight += 1;
    mostInFlight = Math.max(mostInFlight, inFlight);
    try {
      await new Promise<void>((resolve) => setImmediate(resolve));
      return await answer(call, index);
    } finally {
      inFlight -= 1;
    }
  }) as typeof fetch;
  return { calls, fetchImpl, mostInFlight: () => mostInFlight };
}

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const html = (status: number) =>
  new Response(`<html>${SECRET_DETAIL}</html>`, { status, headers: { "content-type": "text/html" } });
const empty = (status: number) => new Response(null, { status });

/** One call of notifyNewFollower for FOLLOWER following FOLLOWED, with the environment and the fetch of the test. */
async function notify(apns: ReturnType<typeof fakeApns>, env?: FollowPushEnv): Promise<void> {
  const result = await notifyNewFollower(env ?? (await envWith()), FOLLOWER, FOLLOWED, apns.fetchImpl);
  assert.equal(result, undefined, "notifyNewFollower resolves to nothing");
}

describe("followAlertPayload", () => {
  it("is exactly the alert of the design: the app's text by key, the handle as its argument, and the handle for the tap", () => {
    assert.equal(JSON.stringify(followAlertPayload(HANDLE)), ALERT);
  });

  it("carries the handle exactly as it is given, in the one place it is shown and the one place a tap reads it, and no more", () => {
    // Nothing is lowercased, trimmed or checked here: the handle is the stored form, and the alert says nothing else of the follower.
    const handle = "@Mixed.Case_9 ";
    assert.deepEqual(followAlertPayload(handle), {
      aps: { alert: { "loc-key": "push.follow.body", "loc-args": [handle] }, sound: "default", "thread-id": "follows" },
      handle,
    });
  });
});

describe("notifyNewFollower: without the secrets", () => {
  const names = ["APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY", "APPLE_CLIENT_ID"] as const;
  const blanks: Array<[string, string | undefined]> = [
    ["missing", undefined],
    ["empty", ""],
    ["only whitespace", " \n\t "],
  ];
  for (const name of names) {
    for (const [what, value] of blanks) {
      it(`runs no statement and sends nothing when ${name} is ${what}`, async () => {
        script({ rows: [phone(TOKEN_A)] });
        const apns = fakeApns();
        await notify(apns, await envWith({ [name]: value }));
        // No statement at all: a claim here would use up the pair's 24 hours for a push that cannot be sent.
        assert.deepEqual(queries, []);
        assert.equal(apns.calls.length, 0);
        assert.deepEqual(logged, []);
      });
    }
  }
});

describe("notifyNewFollower: the claim statement", () => {
  // The statement as three parts, each told apart so that a failure names the clause that is wrong. They are what the
  // PostgreSQL proof runs and mutates, one condition at a time.
  const INSERT_PART =
    "WITH claim AS (INSERT INTO follow_push_log (follower_user_id, followed_user_id) " +
    "SELECT ?::uuid, ?::uuid WHERE EXISTS (SELECT 1 FROM push_devices WHERE user_id = ?::uuid)";
  const CONFLICT_PART =
    "ON CONFLICT (follower_user_id, followed_user_id) DO UPDATE SET last_sent_at = now() " +
    "WHERE follow_push_log.last_sent_at < now() - interval '24 hours' RETURNING follower_user_id, followed_user_id)";
  const SELECT_PART =
    "SELECT d.device_token, d.environment, u.handle AS follower_handle FROM claim c " +
    "JOIN push_devices d ON d.user_id = c.followed_user_id JOIN app_users u ON u.id = c.follower_user_id " +
    "ORDER BY d.updated_at DESC, d.device_token";

  async function claimStatement(): Promise<Query> {
    script();
    await notify(fakeApns());
    const claims = statementsMatching(CLAIM);
    assert.equal(claims.length, 1, "exactly one claim statement");
    return claims[0];
  }

  it("is the first and only statement a call with no phone runs, and it sends nothing", async () => {
    script({ rows: [] });
    const apns = fakeApns();
    await notify(apns);
    assert.equal(queries.length, 1);
    assert.match(queries[0].text, CLAIM);
    assert.deepEqual(events, ["claim"]);
    // No row is no push, and nothing is removed: a claim that wrote nothing has no phone to ask about.
    assert.equal(apns.calls.length, 0);
    assert.deepEqual(logged, []);
  });

  it("binds the follower once and the followed account twice, and writes no id into the text", async () => {
    const claim = await claimStatement();
    // The pair, in the order of the columns it is written to, and then the account whose phones the guard looks for.
    assert.deepEqual(claim.values, [FOLLOWER, FOLLOWED, FOLLOWED]);
    assert.ok(!claim.text.includes(FOLLOWER) && !claim.text.includes(FOLLOWED), "the ids are bound values");
  });

  it("writes the pair into follow_push_log only when the followed account has a phone (an EXISTS on push_devices)", async () => {
    assert.ok(folded((await claimStatement()).text).startsWith(INSERT_PART));
  });

  it("on a conflict updates the time only when the last one is 24 hours old, and returns only what it wrote", async () => {
    assert.ok(folded((await claimStatement()).text).includes(` ${CONFLICT_PART} `));
  });

  it("returns the followed account's phones, newest first with the token as the tie-break, and the follower's handle", async () => {
    assert.ok(folded((await claimStatement()).text).endsWith(` ${SELECT_PART}`));
  });

  it("is these three parts and nothing else", async () => {
    assert.equal(folded((await claimStatement()).text), `${INSERT_PART} ${CONFLICT_PART} ${SELECT_PART}`);
  });
});

describe("notifyNewFollower: the sends", () => {
  it("sends one alert to each phone the claim returned, in the order returned, each to the host of its environment", async () => {
    script({ rows: [phone(TOKEN_A, "sandbox"), phone(TOKEN_B, "production"), phone(TOKEN_C, "sandbox")] });
    const apns = fakeApns();
    await notify(apns);

    assert.deepEqual(
      apns.calls.map((call) => [call.method, call.url]),
      [
        ["POST", `https://api.sandbox.push.apple.com/3/device/${TOKEN_A}`],
        ["POST", `https://api.push.apple.com/3/device/${TOKEN_B}`],
        ["POST", `https://api.sandbox.push.apple.com/3/device/${TOKEN_C}`],
      ],
    );
    assert.deepEqual(events, ["claim", "send A", "send B", "send C"]);
    // A push that went well leaves one line for each phone, saying which Apple host took it and nothing else, and no statement
    // beyond the claim.
    assert.deepEqual(logged, ["info: apns sent sandbox", "info: apns sent production", "info: apns sent sandbox"]);
    assert.equal(queries.length, 1);
  });

  it("gives every send its own AbortSignal, so that one phone Apple never answers cannot hold the rest", async () => {
    script({ rows: [phone(TOKEN_A), phone(TOKEN_B, "production"), phone(TOKEN_C)] });
    const apns = fakeApns();
    await notify(apns);

    assert.equal(apns.calls.length, 3);
    const signals = apns.calls.map((call) => call.signal);
    for (const signal of signals) assert.ok(signal instanceof AbortSignal, "the request init carries an AbortSignal");
    assert.equal(new Set(signals).size, 3, "one signal for each send, so that the timeout of one is not spent by another");
  });

  it("sends the alert of the follower's handle, byte for byte, to every phone", async () => {
    script({ rows: [phone(TOKEN_A), phone(TOKEN_B, "production")] });
    const apns = fakeApns();
    await notify(apns);
    assert.deepEqual(
      apns.calls.map((call) => call.body),
      [ALERT, ALERT],
    );
  });

  it("builds the alert from the handle the claim returned", async () => {
    script({ rows: [phone(TOKEN_A, "sandbox", "@carol.k_2"), phone(TOKEN_B, "sandbox", "@carol.k_2")] });
    const apns = fakeApns();
    await notify(apns);
    const expected = JSON.stringify(followAlertPayload("@carol.k_2"));
    assert.deepEqual(
      apns.calls.map((call) => call.body),
      [expected, expected],
    );
    assert.match(String(apns.calls[0].body), /"loc-args":\["@carol\.k_2"\]/);
    assert.match(String(apns.calls[0].body), /"handle":"@carol\.k_2"\}$/);
  });

  it("sends to one phone at a time: the next send does not start before the last one answered", async () => {
    script({ rows: [phone(TOKEN_A), phone(TOKEN_B), phone(TOKEN_C)] });
    const apns = fakeApns();
    await notify(apns);
    assert.equal(apns.calls.length, 3);
    assert.equal(apns.mostInFlight(), 1);
  });

  it("signs with the Worker's APNs key and names the app as the topic: the team, key id and bundle id come from the environment", async () => {
    script({ rows: [phone(TOKEN_A)] });
    const { publicKey } = await keys;
    const apns = fakeApns();
    await notify(apns);

    const [call] = apns.calls;
    assert.equal(call.headers["apns-topic"], TOPIC);
    assert.equal(call.headers["apns-push-type"], "alert");
    const [scheme, providerToken] = call.headers.authorization.split(" ");
    assert.equal(scheme, "bearer");
    assert.deepEqual(decodeProtectedHeader(providerToken), { alg: "ES256", kid: KEY_ID });
    assert.equal(decodeJwt(providerToken).iss, TEAM);
    await jwtVerify(providerToken, publicKey, { issuer: TEAM, algorithms: ["ES256"] });
  });

  it("uses the global fetch of the moment it is called when it is handed none", async () => {
    // The route tests replace the global fetch for each test, so a default captured when the module loaded would miss them.
    script({ rows: [phone(TOKEN_A)] });
    const apns = fakeApns();
    const tripwire = globals.fetch;
    globals.fetch = apns.fetchImpl;
    try {
      assert.equal(await notifyNewFollower(await envWith(), FOLLOWER, FOLLOWED), undefined);
    } finally {
      globals.fetch = tripwire;
    }
    assert.equal(apns.calls.length, 1);
    assert.equal(apns.calls[0].url, `https://api.sandbox.push.apple.com/3/device/${TOKEN_A}`);
    assert.equal(apns.calls[0].body, ALERT);
  });
});

describe("notifyNewFollower: what Apple answers", () => {
  /** Answers of Apple that say the device token itself is dead: the only ones that may remove a token. */
  const gone: Array<[string, () => Response, string]> = [
    [
      "410 with Apple's JSON",
      () => json(410, { reason: "Unregistered", timestamp: 1, detail: SECRET_DETAIL }),
      "warn: apns token gone 410 Unregistered",
    ],
    ["410 with an HTML body", () => html(410), "warn: apns token gone 410"],
    ["410 with an empty body", () => empty(410), "warn: apns token gone 410"],
    [
      "400 BadDeviceToken",
      () => json(400, { reason: "BadDeviceToken", detail: SECRET_DETAIL }),
      "warn: apns token gone 400 BadDeviceToken",
    ],
    [
      "400 DeviceTokenNotForTopic",
      () => json(400, { reason: "DeviceTokenNotForTopic", detail: SECRET_DETAIL }),
      "warn: apns token gone 400 DeviceTokenNotForTopic",
    ],
  ];

  /** Answers that are a failure and no more: the token stays, the next phone is sent, and the sender's own line is the log. */
  const failures: Array<[string, () => Response, string]> = [
    [
      "500 InternalServerError",
      () => json(500, { reason: "InternalServerError", detail: SECRET_DETAIL }),
      "error: apns send failed 500 InternalServerError",
    ],
    ["503 with an HTML body", () => html(503), "error: apns send failed 503"],
    [
      "429 TooManyRequests",
      () => json(429, { reason: "TooManyRequests", detail: SECRET_DETAIL }),
      "error: apns send failed 429 TooManyRequests",
    ],
    [
      "400 PayloadEmpty, a 400 that does not say the token is dead",
      () => json(400, { reason: "PayloadEmpty", detail: SECRET_DETAIL }),
      "error: apns send failed 400 PayloadEmpty",
    ],
    ["400 with an HTML body", () => html(400), "error: apns send failed 400"],
    ["400 with an empty body", () => empty(400), "error: apns send failed 400"],
    [
      "500 that says BadDeviceToken, because only a 400 can say a token is dead",
      () => json(500, { reason: "BadDeviceToken", detail: SECRET_DETAIL }),
      "error: apns send failed 500 BadDeviceToken",
    ],
    ["204, because only a 200 is sent", () => empty(204), "error: apns send failed 204"],
  ];

  /** Answers that say our key is refused: the loop stops, and no token is removed. */
  const refusals: Array<[string, () => Response, string]> = [
    [
      "403 InvalidProviderToken",
      () => json(403, { reason: "InvalidProviderToken", detail: SECRET_DETAIL }),
      "error: apns key rejected InvalidProviderToken",
    ],
    [
      "403 ExpiredProviderToken",
      () => json(403, { reason: "ExpiredProviderToken", detail: SECRET_DETAIL }),
      "error: apns key rejected ExpiredProviderToken",
    ],
    ["403 with an HTML body", () => html(403), "error: apns key rejected"],
    [
      "403 that says BadDeviceToken, because the status decides",
      () => json(403, { reason: "BadDeviceToken" }),
      "error: apns key rejected BadDeviceToken",
    ],
  ];

  const three = () => script({ rows: [phone(TOKEN_A), phone(TOKEN_B, "production"), phone(TOKEN_C)] });
  const removals = () => statementsMatching(REMOVAL);

  for (const [name, answer, line] of gone) {
    it(`removes all three tokens with one statement, after the three sends, when every phone answers ${name}`, async () => {
      three();
      const apns = fakeApns(answer);
      await notify(apns);

      assert.equal(apns.calls.length, 3);
      assert.deepEqual(events, ["claim", "send A", "send B", "send C", "delete"]);
      assert.equal(removals().length, 1, "one statement for all of them");
      assert.deepEqual(removals()[0].values, [[TOKEN_A, TOKEN_B, TOKEN_C]]);
      // A dead token is no failure of ours, so it is a warning: the sender says so once for each phone, with Apple's status and
      // its reason when it has a plain one, and the removal itself says nothing.
      assert.deepEqual(logged, [line, line, line]);
    });
  }

  it("removes with exactly this statement: the tokens as one array, named by token alone", async () => {
    three();
    await notify(fakeApns(() => empty(410)));
    assert.equal(folded(removals()[0].text), "DELETE FROM push_devices WHERE device_token = ANY(?::text[])");
    assert.equal(removals()[0].values.length, 1);
    assert.ok(Array.isArray(removals()[0].values[0]));
  });

  it("lists only the tokens that came back dead: a sent one and a failed one stay", async () => {
    three();
    const answers = [() => empty(410), () => json(500, { reason: "InternalServerError" }), () => empty(200)];
    const apns = fakeApns((_call, index) => answers[index]());
    await notify(apns);
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_A]]]);
    assert.deepEqual(logged, [
      "warn: apns token gone 410",
      "error: apns send failed 500 InternalServerError",
      "info: apns sent sandbox",
    ]);

    resetFakeNeon();
    logged.length = 0;
    three();
    const later = [() => empty(200), () => json(400, { reason: "BadDeviceToken" }), () => empty(410)];
    await notify(fakeApns((_call, index) => later[index]()));
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_B, TOKEN_C]]]);
    assert.deepEqual(logged, [
      "info: apns sent sandbox",
      "warn: apns token gone 400 BadDeviceToken",
      "warn: apns token gone 410",
    ]);
  });

  it("runs no removal at all when every phone is sent", async () => {
    three();
    await notify(fakeApns());
    assert.deepEqual(removals(), []);
    assert.deepEqual(events, ["claim", "send A", "send B", "send C"]);
  });

  for (const [name, answer, line] of failures) {
    it(`keeps every token and still sends to the next phone when each answers ${name}`, async () => {
      three();
      const apns = fakeApns(answer);
      await notify(apns);

      assert.equal(apns.calls.length, 3, "a failed phone does not stop the loop");
      assert.deepEqual(removals(), [], "no removal statement at all");
      // Each of the three failures is the sender's own line, and nothing is added to it.
      assert.deepEqual(logged, [line, line, line]);
    });
  }

  /** The error a network that dropped the request throws: it quotes what was sent, which no log line may repeat. */
  const networkError = () =>
    new TypeError(`Network connection lost: https://api.push.apple.com/3/device/${TOKEN_A} ${HANDLE} ${SECRET_DETAIL}`);

  it("resolves, sends to the next phone and removes nothing when fetch rejects for the first one", async () => {
    three();
    const apns = fakeApns((_call, index) => {
      if (index === 0) throw networkError();
      return empty(200);
    });
    await notify(apns);

    assert.equal(apns.calls.length, 3, "the phones after the failed one are still sent");
    assert.deepEqual(events, ["claim", "send A", "send B", "send C"]);
    assert.deepEqual(removals(), [], "a network error never removes a token");
    // The sender's fixed line and nothing of the error, which quoted the device token, the handle and Apple's address, and then
    // the line of each phone that was sent (the second phone is a production one).
    assert.deepEqual(logged, ["error: apns send failed", "info: apns sent production", "info: apns sent sandbox"]);
  });

  it("resolves, sends to the next phone and removes nothing when fetch throws at once, before it returns a promise", async () => {
    three();
    const calls: string[] = [];
    const fetchImpl = ((input: string | URL | Request, init?: RequestInit) => {
      calls.push(String(input));
      events.push(`send ${labelOf(String(input))}`);
      const authorization = new Headers(init?.headers).get("authorization");
      if (authorization?.startsWith("bearer ")) seenProviderTokens.push(authorization.slice("bearer ".length));
      if (calls.length === 1) throw networkError();
      return Promise.resolve(empty(200));
    }) as typeof fetch;
    assert.equal(await notifyNewFollower(await envWith(), FOLLOWER, FOLLOWED, fetchImpl), undefined);

    assert.equal(calls.length, 3);
    assert.deepEqual(removals(), []);
    assert.deepEqual(logged, ["error: apns send failed", "info: apns sent production", "info: apns sent sandbox"]);
  });

  it("keeps every token and sends to all three phones when the network fails each time", async () => {
    three();
    const apns = fakeApns(() => {
      throw networkError();
    });
    await notify(apns);

    assert.equal(apns.calls.length, 3);
    assert.deepEqual(removals(), []);
    // The sender's fixed line, once for each phone.
    assert.deepEqual(logged, ["error: apns send failed", "error: apns send failed", "error: apns send failed"]);
  });

  /** What a send that ran out of time rejects with (the signal of AbortSignal.timeout): it quotes what was sent. */
  const timeoutError = () =>
    new DOMException(
      `The operation timed out: https://api.push.apple.com/3/device/${TOKEN_A} ${HANDLE} ${SECRET_DETAIL}`,
      "TimeoutError",
    );

  it("treats a send that timed out as a failed phone: the next phones are still sent and the dead one is still removed", async () => {
    three();
    const answers = [() => timeoutError(), () => empty(410), () => empty(200)];
    const apns = fakeApns((_call, index) => {
      const answer = answers[index]();
      if (answer instanceof Response) return answer;
      throw answer;
    });
    await notify(apns);

    assert.equal(apns.calls.length, 3, "the phones after the timed-out one are still sent");
    assert.deepEqual(events, ["claim", "send A", "send B", "send C", "delete"]);
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_B]]], "only the phone Apple called dead goes");
    // The timeout is the sender's fixed network-error line, and nothing of the error, which quoted the device token.
    assert.deepEqual(logged, ["error: apns send failed", "warn: apns token gone 410", "info: apns sent sandbox"]);
  });

  it("still runs the removal of the dead phones when the last send is the one that timed out", async () => {
    three();
    const apns = fakeApns((_call, index) => {
      if (index === 2) throw timeoutError();
      return empty(410);
    });
    await notify(apns);

    assert.deepEqual(events, ["claim", "send A", "send B", "send C", "delete"]);
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_A, TOKEN_B]]], "the timed-out phone stays");
    assert.deepEqual(logged, ["warn: apns token gone 410", "warn: apns token gone 410", "error: apns send failed"]);
  });

  it("goes on after a send Apple never answers, once that send's own signal fires", async (t) => {
    // The real AbortSignal.timeout, shortened to 20 ms: a fetch that honours its signal, as the runtime's does, and an Apple that
    // never answers the first phone. The stalled send gives up by itself after a second, so that a request with no signal fails
    // this test and does not hang it.
    const realTimeout = AbortSignal.timeout.bind(AbortSignal);
    t.mock.method(AbortSignal, "timeout", () => realTimeout(20));
    three();
    let endedBySignal = false;
    const apns = fakeApns((call, index) => {
      if (index === 0) {
        return new Promise<Response>((_resolve, reject) => {
          const giveUp = setTimeout(() => reject(new Error("no signal ended this send")), 1000);
          call.signal?.addEventListener("abort", () => {
            endedBySignal = true;
            clearTimeout(giveUp);
            reject(call.signal?.reason);
          });
        });
      }
      return index === 1 ? empty(410) : empty(200);
    });
    await notify(apns);

    assert.equal(endedBySignal, true, "the request's own signal ended the stalled send");
    assert.equal(apns.calls.length, 3, "the stalled phone did not hold back the other two");
    assert.deepEqual(events, ["claim", "send A", "send B", "send C", "delete"]);
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_B]]]);
    assert.deepEqual(logged, ["error: apns send failed", "warn: apns token gone 410", "info: apns sent sandbox"]);
  });

  for (const [name, answer, line] of refusals) {
    it(`stops after the first phone, removes nothing and logs the refusal once when Apple answers ${name}`, async () => {
      three();
      const apns = fakeApns(answer);
      await notify(apns);

      assert.equal(apns.calls.length, 1, "one fetch for three phones");
      assert.deepEqual(events, ["claim", "send A"]);
      assert.deepEqual(removals(), []);
      // The sender logs it; notifyNewFollower must not log it a second time.
      assert.deepEqual(logged, [line]);
    });
  }

  it("stops at the refusal but still removes the token an earlier phone proved dead, and nothing else", async () => {
    three();
    const answers = [() => empty(410), () => json(403, { reason: "InvalidProviderToken" }), () => empty(410)];
    const apns = fakeApns((_call, index) => answers[index]());
    await notify(apns);

    assert.equal(apns.calls.length, 2, "the third phone is never sent");
    assert.deepEqual(events, ["claim", "send A", "send B", "delete"]);
    assert.deepEqual(removals().map((removal) => removal.values), [[[TOKEN_A]]]);
    assert.deepEqual(logged, ["warn: apns token gone 410", "error: apns key rejected InvalidProviderToken"]);
  });

  it("removes nothing when the refusal comes first, though every later phone would have been dead", async () => {
    three();
    const answers = [() => json(403, { reason: "InvalidProviderToken" }), () => empty(410), () => empty(410)];
    await notify(fakeApns((_call, index) => answers[index]()));
    assert.deepEqual(removals(), []);
    assert.deepEqual(logged, ["error: apns key rejected InvalidProviderToken"]);
  });

  it("answers an unreadable key like a refusal: no fetch at all, the loop stops, nothing is removed, one line is logged", async () => {
    three();
    const apns = fakeApns();
    await notify(apns, await envWith({ APNS_PRIVATE_KEY: "not a key" }));

    assert.equal(apns.calls.length, 0, "a key that cannot sign sends nothing");
    assert.deepEqual(removals(), [], "a bad key must never empty the table");
    // Three phones, one line: the loop stopped at the first, and the line is the unreadable key's own, not Apple's refusal.
    assert.deepEqual(logged, ["error: apns key unreadable"]);
    assert.deepEqual(events, ["claim"]);
  });
});

describe("notifyNewFollower: a failure never escapes", () => {
  it("resolves, sends nothing and logs a fixed line and the SQLSTATE when the claim statement throws", async () => {
    script({ claimError: await databaseError("57P01") });
    const apns = fakeApns();
    await notify(apns);

    assert.deepEqual(logged, ["error: follow push failed 57P01"]);
    assert.equal(apns.calls.length, 0);
    assert.deepEqual(events, ["claim"]);
  });

  it("resolves and logs a fixed line and the SQLSTATE when the removal throws, after every phone was sent", async () => {
    script({ rows: [phone(TOKEN_A), phone(TOKEN_B)], deleteError: await databaseError("40001") });
    const apns = fakeApns(() => empty(410));
    await notify(apns);

    assert.equal(apns.calls.length, 2);
    assert.deepEqual(events, ["claim", "send A", "send B", "delete"]);
    // Each phone's own line, and then the removal's failure: the line of the removal holds nothing of the error's message.
    assert.deepEqual(logged, ["warn: apns token gone 410", "warn: apns token gone 410", "error: follow push failed 40001"]);
  });

  const odd: Array<[string, () => Promise<unknown>]> = [
    ["an error without a code", () => databaseError(undefined)],
    ["a code that is no SQLSTATE", () => databaseError("ECONNRESET")],
    ["a code that carries the message", () => databaseError(`57P01 ${SECRET_DETAIL}`)],
    ["a code in lowercase", () => databaseError("abcde")],
    ["a code of four characters", () => databaseError("57P0")],
    ["a code of six characters", () => databaseError("57P012")],
    ["a code with something in front of five good characters", () => databaseError("x57P01")],
    ["a code with five good characters and a line break after them", () => databaseError("57P01\n")],
    ["a code with a line break that would forge a second log line", () => databaseError("57P01\nerror: x")],
    ["a string that was thrown", async () => `${SECRET_DETAIL} ${TOKEN_A} ${HANDLE}`],
    ["null that was thrown", async () => null],
    ["undefined that was thrown", async () => undefined],
  ];
  for (const [name, thrown] of odd) {
    it(`logs a fixed line and no code for ${name}`, async () => {
      // `undefined` cannot be told from "no error" by the script, so the claim answers through a throw of its own.
      const error = await thrown();
      respondWith((query) => {
        if (CLAIM.test(query.text)) throw error;
        throw new Error(`unexpected statement: ${query.text}`);
      });
      await notify(fakeApns());
      assert.deepEqual(logged, ["error: follow push failed"]);
    });
  }

  it("resolves and logs the fixed line when the environment itself is unusable, since everything is inside the try", async () => {
    script({ rows: [phone(TOKEN_A)] });
    const apns = fakeApns();
    // A key that is not even text: reading the credentials throws, before any statement.
    await notify(apns, await envWith({ APNS_PRIVATE_KEY: 12345 }));
    assert.deepEqual(logged, ["error: follow push failed"]);
    assert.deepEqual(queries, []);
    assert.equal(apns.calls.length, 0);
  });
});

describe("the checks of this file", () => {
  it("catch a call to the real fetch", async () => {
    // The tripwire answers this one: the address never resolves, so nothing could leave even if it were not armed.
    await assert.rejects(fetch("https://tripwire.invalid/"), TypeError);
    assert.equal(strayFetches.length, 1, "the tripwire recorded the call");
    strayFetches.length = 0;
  });

  it("notice each thing that no log line may hold", async () => {
    const body = await keyBody();
    const providerToken = "aaaaaaaa.bbbbbbbb.cccccccc";
    const leaks: Array<[string, string]> = [
      ["a device token", TOKEN_B],
      ["a piece of a device token", TOKEN_C.slice(5, 21)],
      ["the handle", HANDLE],
      ["the follower's id", FOLLOWER],
      ["the followed account's id", FOLLOWED],
      ["the text of an error", `<html>${SECRET_DETAIL}</html>`],
      ["40 characters of the key", body.slice(30, 70)],
      ["the provider token", providerToken],
      ["the signature of the provider token", providerToken.split(".")[2]],
    ];
    try {
      for (const [what, text] of leaks) {
        seenProviderTokens.push(providerToken);
        logged.length = 0;
        logged.push(`error: follow push failed ${text}`);
        await assert.rejects(assertNothingSecretWasLogged(), `${what} goes unnoticed`);
      }
    } finally {
      logged.length = 0;
      seenProviderTokens.length = 0;
    }
  });

  it("let the lines of the sender and of this module through", async () => {
    logged.push(
      "error: follow push failed",
      "error: follow push failed 57P01",
      "info: apns sent sandbox",
      "info: apns sent production",
      "warn: apns token gone 410 Unregistered",
      "warn: apns token gone 400 BadDeviceToken",
      "error: apns key rejected",
      "error: apns key rejected InvalidProviderToken",
      "error: apns key unreadable",
      "error: apns send failed 503 ServiceUnavailable",
      "error: apns send failed",
    );
    await assertNothingSecretWasLogged();
    logged.length = 0;
  });
});
