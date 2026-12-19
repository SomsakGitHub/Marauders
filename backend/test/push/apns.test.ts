// The APNs sender (src/push/apns.ts): the credentials the Worker holds, the ES256 provider token Apple asks for, and one alert
// sent to one device with Apple's answer sorted into four classes.
//
// Nothing in this file reaches Apple or any other host. Every call to sendApnsAlert hands it a fake fetch that records the
// request and answers what the test says, and a tripwire replaces the global fetch for the whole run, so a call that fell
// through to the real one would fail its test without going anywhere. The key pairs are generated on every run and are never
// written to a file.
//
// Usage: npm run test:push

import assert from "node:assert/strict";
import { after, afterEach, beforeEach, describe, it } from "node:test";

import { decodeJwt, decodeProtectedHeader, exportPKCS8, generateKeyPair, jwtVerify } from "jose";

import {
  SEND_TIMEOUT_MS,
  apnsCredentialsFromEnv,
  createApnsProviderToken,
  resetApnsProviderTokenCache,
  sendApnsAlert,
} from "../../src/push/apns";
import type { ApnsCredentials, ApnsEnvironment, ApnsResult } from "../../src/push/apns";

// Throwaway values made up for the tests; none of them is a real credential.
const TEAM = "TEAM123456";
const KEY_ID = "KEY1234567";
const TOPIC = "com.example.marauders.test";
const DEVICE_TOKEN = "0f1e2d3c4b5a69788796a5b4c3d2e1f0".repeat(2);
const HANDLE = "@alice";
/** Put into every answer a test hands back, so that a log line holding Apple's own words is caught. */
const SECRET_DETAIL = "secret-detail";

/** The alert of the follow push: the app's text (catalog key push.follow.body) with the handle, and the handle for the tap. */
const PAYLOAD = {
  aps: { alert: { "loc-key": "push.follow.body", "loc-args": [HANDLE] }, sound: "default", "thread-id": "follows" },
  handle: HANDLE,
};
const DEVICE = { token: DEVICE_TOKEN, environment: "sandbox" } as const;

// W is an exact multiple of 1,800 (it is the start of window number 1,000,000), so at(0) is the first second of a window
// and every offset in this file is counted from a window start. The cache tests depend on it: a provider token's age is
// counted from its iat, which is the start of its window, so a first call in the middle of a window reaches the 50 minutes
// sooner than the call's own clock says. The tests that want that say so and pick their own offset.
const W = 1_800_000_000;
const at = (seconds: number) => new Date((W + seconds) * 1000);

async function newKeys() {
  const { publicKey, privateKey } = await generateKeyPair("ES256", { extractable: true });
  const pem = await exportPKCS8(privateKey);
  const credentials: ApnsCredentials = { teamId: TEAM, keyId: KEY_ID, privateKeyPem: pem, topic: TOPIC };
  return { publicKey, pem, credentials };
}
const keys = newKeys();
const otherKeys = newKeys();

// The tripwire: nothing in this file may reach the network, so the global fetch is replaced by a function that records the
// call and throws. A test that falls through to it fails in afterEach.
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

// Every line the code writes to the console is kept for the test. Whatever a test is about, none may hold a secret: the
// check runs after each of them.
const levels = ["log", "info", "warn", "error", "debug"] as const;
const realConsole = Object.fromEntries(levels.map((level) => [level, console[level]])) as Record<
  (typeof levels)[number],
  typeof console.log
>;
/** Each line as "<level>: <the arguments joined by spaces>". */
const logged: string[] = [];
/** The provider token of every request the fake saw, to look for in the log. */
const seenProviderTokens: string[] = [];

beforeEach(() => {
  resetApnsProviderTokenCache();
  logged.length = 0;
  seenProviderTokens.length = 0;
  strayFetches.length = 0;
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
 * The device token, any 40 characters of the key, the provider token, the text of Apple's answer and the handle are the
 * things no log line, thrown error or returned value may hold. The assertion message names the kind and never the line.
 */
async function assertNothingSecretWasLogged(): Promise<void> {
  const body = await keyBody();
  const secrets: Array<[string, string]> = [
    ["the device token", DEVICE_TOKEN],
    ["the text of Apple's answer", SECRET_DETAIL],
    ["the handle", HANDLE.slice(1)],
  ];
  for (let start = 0; start + 16 <= DEVICE_TOKEN.length; start += 1) {
    secrets.push(["a piece of the device token", DEVICE_TOKEN.slice(start, start + 16)]);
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

type ApnsCall = {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: unknown;
  signal: AbortSignal | null | undefined;
};

/** Apple's push service, as far as the sender can tell: it records the request and answers what the test hands back. */
function fakeApns(
  answer: (call: ApnsCall) => Response | Promise<Response> = () => new Response(null, { status: 200 }),
) {
  const calls: ApnsCall[] = [];
  const fetchImpl = (async (input: string | URL | Request, init?: RequestInit) => {
    const call: ApnsCall = {
      url: String(input),
      method: init?.method ?? "GET",
      headers: Object.fromEntries(new Headers(init?.headers).entries()),
      body: init?.body,
      signal: init?.signal,
    };
    calls.push(call);
    const authorization = call.headers.authorization;
    if (authorization?.startsWith("bearer ")) seenProviderTokens.push(authorization.slice("bearer ".length));
    return await answer(call);
  }) as typeof fetch;
  return { calls, fetchImpl };
}

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const html = (status: number) =>
  new Response(`<html>${SECRET_DETAIL}</html>`, { status, headers: { "content-type": "text/html" } });
const empty = (status: number) => new Response(null, { status });
/** An answer whose body breaks while it is being read. */
const unreadable = (status: number) =>
  new Response(
    new ReadableStream({
      start(controller) {
        controller.error(new Error(`broken ${SECRET_DETAIL} ${DEVICE_TOKEN}`));
      },
    }),
    { status },
  );

/** A provider token for these credentials at W + seconds; the call must have signed one. */
async function signedAt(credentials: ApnsCredentials, seconds: number): Promise<string> {
  const token = await createApnsProviderToken(credentials, at(seconds));
  assert.ok(token, "a token was signed");
  return token;
}

async function send(
  answer: (call: ApnsCall) => Response | Promise<Response>,
  options: { credentials?: ApnsCredentials; now?: Date } = {},
): Promise<{ result: ApnsResult; calls: ApnsCall[] }> {
  const credentials = options.credentials ?? (await keys).credentials;
  const apns = fakeApns(answer);
  const result = await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, options.now ?? at(0));
  return { result, calls: apns.calls };
}

describe("apnsCredentialsFromEnv", () => {
  const complete = {
    APNS_TEAM_ID: TEAM,
    APNS_KEY_ID: KEY_ID,
    APNS_PRIVATE_KEY: "key text",
    APPLE_CLIENT_ID: TOPIC,
  };

  it("returns the three APNS values and the Apple client id as the topic when all four are set", () => {
    assert.deepEqual(apnsCredentialsFromEnv(complete), {
      teamId: TEAM,
      keyId: KEY_ID,
      privateKeyPem: "key text",
      topic: TOPIC,
    });
  });

  it("trims every value", () => {
    assert.deepEqual(
      apnsCredentialsFromEnv({
        APNS_TEAM_ID: ` ${TEAM}\n`,
        APNS_KEY_ID: `\t${KEY_ID} `,
        APNS_PRIVATE_KEY: "\nkey text\n",
        APPLE_CLIENT_ID: `  ${TOPIC}\r\n`,
      }),
      { teamId: TEAM, keyId: KEY_ID, privateKeyPem: "key text", topic: TOPIC },
    );
  });

  it("leaves the inside of the key alone: real newlines stay real and backslash-n escapes stay escapes", () => {
    const withNewlines = "first line\nsecond line";
    const withEscapes = "first line\\nsecond line";
    for (const key of [withNewlines, withEscapes]) {
      assert.equal(apnsCredentialsFromEnv({ ...complete, APNS_PRIVATE_KEY: `${key}\n` })?.privateKeyPem, key);
    }
  });

  for (const name of Object.keys(complete) as Array<keyof typeof complete>) {
    it(`returns null when ${name} is missing`, () => {
      const { [name]: _removed, ...rest } = complete;
      assert.equal(apnsCredentialsFromEnv(rest), null);
    });

    it(`returns null when ${name} is blank or only whitespace`, () => {
      for (const blank of ["", " ", "  \n", "\t\r\n"]) {
        assert.equal(apnsCredentialsFromEnv({ ...complete, [name]: blank }), null, JSON.stringify(blank));
      }
    });
  }

  it("does not use the Sign in with Apple key: the APPLE_ team id, key id and key are another key", () => {
    const appleKeyOnly = {
      APPLE_TEAM_ID: TEAM,
      APPLE_KEY_ID: KEY_ID,
      APPLE_PRIVATE_KEY: "key text",
      APPLE_CLIENT_ID: TOPIC,
    };
    assert.equal(apnsCredentialsFromEnv(appleKeyOnly), null);
  });
});

describe("createApnsProviderToken", () => {
  it("is tested from an exact window boundary: W is a multiple of 1,800 seconds", () => {
    assert.equal(W % 1800, 0);
  });

  it("signs a header that is exactly alg ES256 and the key id", async () => {
    const { credentials } = await keys;
    assert.deepEqual(decodeProtectedHeader(await signedAt(credentials, 0)), { alg: "ES256", kid: KEY_ID });
  });

  it("signs claims that are exactly iss, the team id, and iat, the start of the 1,800-second window of now", async () => {
    const { credentials } = await keys;
    assert.deepEqual(decodeJwt(await signedAt(credentials, 1234)), { iss: TEAM, iat: W });
  });

  // Each row is a fresh cache: the cache would otherwise hand back the token of the first call.
  const windows: Array<[string, number, number]> = [
    ["the first second of a window", 0, W],
    ["the middle of a window", 900, W],
    ["the last second of a window", 1799, W],
    ["the first second of the next window", 1800, W + 1800],
    ["the last second of the next window", 3599, W + 1800],
    ["a window two hours on", 7200 + 5, W + 7200],
  ];
  for (const [name, seconds, iat] of windows) {
    it(`rounds iat down to the start of its window: ${name}`, async () => {
      const { credentials } = await keys;
      resetApnsProviderTokenCache();
      assert.equal(decodeJwt(await signedAt(credentials, seconds)).iat, iat);
    });
  }

  it("rounds a time with milliseconds down to the second before it rounds to the window", async () => {
    const { credentials } = await keys;
    const token = await createApnsProviderToken(credentials, new Date((W + 1799) * 1000 + 999));
    assert.ok(token);
    assert.equal(decodeJwt(token).iat, W);
  });

  it("signs with the key: its public key verifies the token and another key's does not", async () => {
    const { credentials, publicKey } = await keys;
    const token = await signedAt(credentials, 100);

    const { payload, protectedHeader } = await jwtVerify(token, publicKey, {
      issuer: TEAM,
      algorithms: ["ES256"],
      requiredClaims: ["iat"],
      currentDate: at(100),
    });
    assert.deepEqual(protectedHeader, { alg: "ES256", kid: KEY_ID });
    assert.deepEqual(payload, { iss: TEAM, iat: W });
    await assert.rejects(jwtVerify(token, (await otherKeys).publicKey, { currentDate: at(100) }));
  });

  it("returns the same string for two calls in one window, even when the credentials were built twice", async () => {
    const { pem } = await keys;
    const env = { APNS_TEAM_ID: TEAM, APNS_KEY_ID: KEY_ID, APNS_PRIVATE_KEY: pem, APPLE_CLIENT_ID: TOPIC };
    const first = apnsCredentialsFromEnv(env);
    const second = apnsCredentialsFromEnv(env);
    assert.ok(first && second && first !== second, "two separate credential objects, equal in value");

    const original = await signedAt(first, 0);
    assert.equal(await signedAt(second, 600), original, "ten minutes on, other credentials object");
    assert.equal(await signedAt(first, 600), original, "ten minutes on, the same credentials object");
    assert.equal(await signedAt(first, 0), original, "the same instant again");
  });

  it("returns the same string 31 minutes later, because its iat is then 31 minutes old", async () => {
    const { credentials } = await keys;
    const first = await signedAt(credentials, 0);
    assert.equal(await signedAt(credentials, 31 * 60), first);
  });

  it("keeps a token until it is 50 minutes old, counted from its iat", async () => {
    const { credentials } = await keys;
    const first = await signedAt(credentials, 0);

    assert.equal(await signedAt(credentials, 3000 - 1), first, "49 minutes 59 seconds old");
    const next = await signedAt(credentials, 3000);
    assert.notEqual(next, first, "50 minutes old");
    assert.equal(decodeJwt(next).iat, W + 1800);
  });

  it("counts the 50 minutes from the iat and not from the call", async () => {
    const { credentials } = await keys;
    // The first call is 20 minutes into its window, so the iat (the start of the window) is 20 minutes older than the call.
    const first = await signedAt(credentials, 1200);
    assert.equal(decodeJwt(first).iat, W);

    assert.equal(await signedAt(credentials, 2999), first, "30 minutes after the call, 49:59 after the iat");
    const next = await signedAt(credentials, 3000);
    assert.notEqual(next, first, "30 minutes after the call, but 50 minutes after the iat");
    assert.equal(decodeJwt(next).iat, W + 1800);
  });

  it("signs a new token for a call 51 minutes after the first, with the start of the new window as its iat", async () => {
    const { credentials, publicKey } = await keys;
    const first = await signedAt(credentials, 0);

    const later = await signedAt(credentials, 51 * 60);
    assert.notEqual(later, first);
    assert.equal(decodeJwt(later).iat, W + 1800);
    await jwtVerify(later, publicKey, { issuer: TEAM, currentDate: at(51 * 60) });
    assert.equal(await signedAt(credentials, 51 * 60 + 120), later, "the new token is the one that is kept");
  });

  it("does not reuse a token for another key id", async () => {
    const { credentials } = await keys;
    const first = await signedAt(credentials, 0);
    const other = await signedAt({ ...credentials, keyId: "OTHERKEY99" }, 60);
    assert.notEqual(other, first);
    assert.deepEqual(decodeProtectedHeader(other), { alg: "ES256", kid: "OTHERKEY99" });
  });

  it("does not reuse a token for another team id", async () => {
    const { credentials } = await keys;
    const first = await signedAt(credentials, 0);
    const other = await signedAt({ ...credentials, teamId: "OTHERTEAM9" }, 60);
    assert.notEqual(other, first);
    assert.equal(decodeJwt(other).iss, "OTHERTEAM9");
  });

  it("does not reuse a token for another key", async () => {
    const { credentials, publicKey } = await keys;
    const second = await otherKeys;
    const first = await signedAt(credentials, 0);
    const other = await signedAt({ ...credentials, privateKeyPem: second.pem }, 60);
    assert.notEqual(other, first);
    await jwtVerify(other, second.publicKey, { issuer: TEAM, currentDate: at(60) });
    await assert.rejects(jwtVerify(other, publicKey, { currentDate: at(60) }));
  });

  it("signs with a key written with backslash-n escapes in place of its newlines", async () => {
    const { credentials, publicKey, pem } = await keys;
    const escaped = pem.replaceAll("\n", "\\n");
    assert.ok(escaped.includes("\\n") && !escaped.includes("\n"), "the escaped key has no real newline");

    const token = await signedAt({ ...credentials, privateKeyPem: escaped }, 0);
    await jwtVerify(token, publicKey, { issuer: TEAM, currentDate: at(0) });
  });

  it("gives null for text that is not a key, and a good call after it still signs", async () => {
    const { credentials, publicKey } = await keys;
    assert.equal(await createApnsProviderToken({ ...credentials, privateKeyPem: "not a key" }, at(0)), null);

    const token = await signedAt(credentials, 60);
    await jwtVerify(token, publicKey, { issuer: TEAM, currentDate: at(60) });
  });

  it("gives null, and never throws, for an empty key, a broken PEM and a PEM that is not a P-256 key", async () => {
    const { credentials, pem } = await keys;
    const p384 = await generateKeyPair("ES384", { extractable: true });
    const notP256 = await exportPKCS8(p384.privateKey);
    const lines = pem.trim().split("\n");
    const markersAroundGarbage = [lines[0], "AAAA", lines[lines.length - 1]].join("\n");
    const cutOff = pem.slice(0, Math.floor(pem.length / 2));
    for (const privateKeyPem of ["", markersAroundGarbage, cutOff, notP256]) {
      assert.equal(await createApnsProviderToken({ ...credentials, privateKeyPem }, at(0)), null);
    }
  });

  it("gives null for a bad key even when a token for a good one is in the cache", async () => {
    const { credentials } = await keys;
    await signedAt(credentials, 0);
    assert.equal(await createApnsProviderToken({ ...credentials, privateKeyPem: "not a key" }, at(60)), null);
  });
});

describe("sendApnsAlert: the request", () => {
  const hosts: Array<[ApnsEnvironment, string]> = [
    ["sandbox", "https://api.sandbox.push.apple.com"],
    ["production", "https://api.push.apple.com"],
  ];
  for (const [environment, host] of hosts) {
    it(`posts to the ${environment} host, at /3/device/ and the device token`, async () => {
      const { credentials } = await keys;
      const apns = fakeApns();
      const result = await sendApnsAlert(
        credentials,
        { token: DEVICE_TOKEN, environment },
        PAYLOAD,
        apns.fetchImpl,
        at(0),
      );

      assert.equal(result, "sent");
      assert.equal(apns.calls.length, 1);
      assert.equal(apns.calls[0].url, `${host}/3/device/${DEVICE_TOKEN}`);
      assert.equal(apns.calls[0].method, "POST");
      assert.deepEqual(logged, [`info: apns sent ${environment}`]);
    });
  }

  it("sends exactly five headers, with these values", async () => {
    const { credentials } = await keys;
    // 1,234 seconds and 567 milliseconds into a window: the expiration is counted from the whole second of now.
    const now = new Date((W + 1234) * 1000 + 567);
    const { calls } = await send(() => empty(200), { credentials, now });

    const [call] = calls;
    assert.deepEqual(Object.keys(call.headers).sort(), [
      "apns-expiration",
      "apns-priority",
      "apns-push-type",
      "apns-topic",
      "authorization",
    ]);
    assert.equal(call.headers["apns-topic"], TOPIC);
    assert.equal(call.headers["apns-push-type"], "alert");
    assert.equal(call.headers["apns-priority"], "10");
    assert.equal(call.headers["apns-expiration"], String(W + 1234 + 86400));
  });

  it("authorizes with the word bearer and a provider token that the public key verifies", async () => {
    const { credentials, publicKey } = await keys;
    const { calls } = await send(() => empty(200), { credentials, now: at(1234) });

    const parts = calls[0].headers.authorization.split(" ");
    assert.equal(parts.length, 2);
    assert.equal(parts[0], "bearer");
    const { payload, protectedHeader } = await jwtVerify(parts[1], publicKey, {
      issuer: TEAM,
      algorithms: ["ES256"],
      requiredClaims: ["iat"],
      currentDate: at(1234),
    });
    assert.deepEqual(protectedHeader, { alg: "ES256", kid: KEY_ID });
    assert.deepEqual(payload, { iss: TEAM, iat: W });
  });

  it("sends the payload's JSON as the body, byte for byte", async () => {
    const { calls } = await send(() => empty(200));
    assert.equal(typeof calls[0].body, "string");
    assert.equal(calls[0].body, JSON.stringify(PAYLOAD));
    assert.equal(
      calls[0].body,
      '{"aps":{"alert":{"loc-key":"push.follow.body","loc-args":["@alice"]},"sound":"default","thread-id":"follows"},"handle":"@alice"}',
    );
  });

  it("uses one provider token for two sends in a window and signs a new one in a later window", async () => {
    const { credentials } = await keys;
    const apns = fakeApns();
    for (const seconds of [0, 600, 3060]) {
      assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(seconds)), "sent");
    }

    const [first, second, third] = apns.calls.map((call) => call.headers.authorization);
    assert.equal(second, first, "ten minutes on, the same token");
    assert.notEqual(third, first, "51 minutes on, a new token");
  });

  it("keeps a device token that is not hex inside its path segment", async () => {
    const { credentials } = await keys;
    const apns = fakeApns();
    await sendApnsAlert(
      credentials,
      { token: "../../x?y#z", environment: "production" },
      PAYLOAD,
      apns.fetchImpl,
      at(0),
    );
    assert.equal(apns.calls[0].url, "https://api.push.apple.com/3/device/..%2F..%2Fx%3Fy%23z");
  });
});

describe("sendApnsAlert: what Apple answers", () => {
  // The log of each row is exactly the lines listed, "<console level>: <the arguments joined by spaces>". DEVICE is a sandbox device.
  const rows: Array<[string, () => Response, ApnsResult, string[]]> = [
    ["200 with an empty body", () => empty(200), "sent", ["info: apns sent sandbox"]],
    [
      "410 with Apple's JSON",
      () => json(410, { reason: "Unregistered", timestamp: 1, detail: SECRET_DETAIL }),
      "gone",
      ["warn: apns token gone 410 Unregistered"],
    ],
    ["410 with a body that is not JSON", () => html(410), "gone", ["warn: apns token gone 410"]],
    ["410 with an empty body", () => empty(410), "gone", ["warn: apns token gone 410"]],
    [
      "400 BadDeviceToken",
      () => json(400, { reason: "BadDeviceToken", detail: SECRET_DETAIL }),
      "gone",
      ["warn: apns token gone 400 BadDeviceToken"],
    ],
    [
      "400 DeviceTokenNotForTopic",
      () => json(400, { reason: "DeviceTokenNotForTopic", detail: SECRET_DETAIL }),
      "gone",
      ["warn: apns token gone 400 DeviceTokenNotForTopic"],
    ],
    [
      "400 PayloadEmpty",
      () => json(400, { reason: "PayloadEmpty", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 400 PayloadEmpty"],
    ],
    ["400 with an HTML body", () => html(400), "failed", ["error: apns send failed 400"]],
    ["400 with an empty body", () => empty(400), "failed", ["error: apns send failed 400"]],
    ["400 with JSON that has no reason", () => json(400, { detail: SECRET_DETAIL }), "failed", ["error: apns send failed 400"]],
    [
      "403 InvalidProviderToken",
      () => json(403, { reason: "InvalidProviderToken", detail: SECRET_DETAIL }),
      "badCredentials",
      ["error: apns key rejected InvalidProviderToken"],
    ],
    [
      "403 ExpiredProviderToken",
      () => json(403, { reason: "ExpiredProviderToken", detail: SECRET_DETAIL }),
      "badCredentials",
      ["error: apns key rejected ExpiredProviderToken"],
    ],
    // No reason to read: the old line, as it was.
    ["403 with an HTML body", () => html(403), "badCredentials", ["error: apns key rejected"]],
    ["403 with an empty body", () => empty(403), "badCredentials", ["error: apns key rejected"]],
    ["403 whose body breaks while it is read", () => unreadable(403), "badCredentials", ["error: apns key rejected"]],
    [
      "403 that says BadDeviceToken (the status decides, so no token is removed)",
      () => json(403, { reason: "BadDeviceToken", detail: SECRET_DETAIL }),
      "badCredentials",
      ["error: apns key rejected BadDeviceToken"],
    ],
    [
      "429 TooManyRequests",
      () => json(429, { reason: "TooManyRequests", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 429 TooManyRequests"],
    ],
    [
      "429 that says BadDeviceToken (only a 400 can say a token is gone)",
      () => json(429, { reason: "BadDeviceToken", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 429 BadDeviceToken"],
    ],
    [
      "500 InternalServerError",
      () => json(500, { reason: "InternalServerError", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 500 InternalServerError"],
    ],
    [
      "500 that says DeviceTokenNotForTopic (only a 400 can say a token is gone)",
      () => json(500, { reason: "DeviceTokenNotForTopic", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 500 DeviceTokenNotForTopic"],
    ],
    [
      "503 ServiceUnavailable",
      () => json(503, { reason: "ServiceUnavailable", detail: SECRET_DETAIL }),
      "failed",
      ["error: apns send failed 503 ServiceUnavailable"],
    ],
    ["503 with an HTML body", () => html(503), "failed", ["error: apns send failed 503"]],
    ["502 with an empty body", () => empty(502), "failed", ["error: apns send failed 502"]],
    ["204, because only a 200 is sent", () => empty(204), "failed", ["error: apns send failed 204"]],
    ["500 whose body breaks while it is read", () => unreadable(500), "failed", ["error: apns send failed 500"]],
    // The reason cannot be read, so the token is not called dead: a body cut short (by the timeout, say) removes nothing.
    ["400 whose body breaks while it is read", () => unreadable(400), "failed", ["error: apns send failed 400"]],
    ["410 whose body breaks while it is read", () => unreadable(410), "gone", ["warn: apns token gone 410"]],
  ];
  for (const [name, answer, result, lines] of rows) {
    it(`answers ${result} to ${name}`, async () => {
      const outcome = await send(answer);

      assert.equal(outcome.result, result);
      assert.equal(outcome.calls.length, 1, "one request, no retry");
      // The log is exactly these lines. The leak check after every test says what none of them may hold.
      assert.deepEqual(logged, lines);
    });
  }

  it("answers failed, and logs the failure without its text, when fetch rejects", async () => {
    const { credentials } = await keys;
    const rejecting = (async () => {
      throw new TypeError(`Network connection lost: ${DEVICE_TOKEN} ${HANDLE} ${SECRET_DETAIL}`);
    }) as typeof fetch;

    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, rejecting, at(0)), "failed");
    assert.deepEqual(logged, ["error: apns send failed"]);
  });

  it("answers failed when fetch throws at once, before it returns a promise", async () => {
    const { credentials } = await keys;
    const throwing = (() => {
      throw new TypeError(`Network connection lost: ${DEVICE_TOKEN} ${HANDLE} ${SECRET_DETAIL}`);
    }) as typeof fetch;

    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, throwing, at(0)), "failed");
    assert.deepEqual(logged, ["error: apns send failed"]);
  });

  it("answers failed, and does not throw, for a payload that cannot be written as JSON", async () => {
    const { credentials } = await keys;
    const circular: Record<string, unknown> = { handle: HANDLE };
    circular.self = circular;
    const apns = fakeApns();

    assert.equal(await sendApnsAlert(credentials, DEVICE, circular, apns.fetchImpl, at(0)), "failed");
    assert.equal(apns.calls.length, 0, "nothing was sent");
    assert.deepEqual(logged, ["error: apns send failed"]);
  });

  it("answers badCredentials and never calls fetch when the key cannot sign", async () => {
    const { credentials } = await keys;
    const apns = fakeApns();

    const result = await sendApnsAlert(
      { ...credentials, privateKeyPem: "not a key" },
      DEVICE,
      PAYLOAD,
      apns.fetchImpl,
      at(0),
    );

    assert.equal(result, "badCredentials");
    assert.equal(apns.calls.length, 0);
    // Its own line: Apple has refused nothing, so it must not read like Apple's refusal.
    assert.deepEqual(logged, ["error: apns key unreadable"]);
  });

  it("answers badCredentials for a key that is a PEM but not a P-256 key, and a later good key still sends", async () => {
    const { credentials } = await keys;
    const p384 = await generateKeyPair("ES384", { extractable: true });
    const apns = fakeApns();

    const bad = { ...credentials, privateKeyPem: await exportPKCS8(p384.privateKey) };
    assert.equal(await sendApnsAlert(bad, DEVICE, PAYLOAD, apns.fetchImpl, at(0)), "badCredentials");
    assert.equal(apns.calls.length, 0);
    assert.deepEqual(logged, ["error: apns key unreadable"]);

    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(60)), "sent");
    assert.equal(apns.calls.length, 1);
  });

  it("tells an unreadable key from Apple's refusal of a good key: two lines, so the first real send can be read", async () => {
    const { credentials } = await keys;
    const cannotSign = { ...credentials, privateKeyPem: "not a key" };

    assert.equal((await send(() => empty(200), { credentials: cannotSign })).result, "badCredentials");
    const unreadableLines = [...logged];
    logged.length = 0;
    assert.equal((await send(() => json(403, { reason: "InvalidProviderToken" }))).result, "badCredentials");
    const refusedLines = [...logged];

    assert.deepEqual(unreadableLines, ["error: apns key unreadable"]);
    assert.deepEqual(refusedLines, ["error: apns key rejected InvalidProviderToken"]);
  });

  // The reason is the one word of Apple's answer that may reach the log, and only when it is 1 to 40 letters or digits.
  const reasons: Array<[string, unknown, string | undefined]> = [
    ["the reason is letters", { reason: "PayloadEmpty", detail: SECRET_DETAIL }, "PayloadEmpty"],
    ["the reason is letters and digits", { reason: "Reason42", detail: SECRET_DETAIL }, "Reason42"],
    ["the reason is exactly 40 characters", { reason: "A".repeat(40), detail: SECRET_DETAIL }, "A".repeat(40)],
    ["the reason is 41 characters", { reason: "A".repeat(41), detail: SECRET_DETAIL }, undefined],
    ["the reason is empty", { reason: "", detail: SECRET_DETAIL }, undefined],
    ["the reason has a space", { reason: "Bad Request", detail: SECRET_DETAIL }, undefined],
    ["the reason has a hyphen", { reason: "bad-request", detail: SECRET_DETAIL }, undefined],
    ["the reason is markup", { reason: `<b>${SECRET_DETAIL}</b>` }, undefined],
    [
      "the reason has a line break that would forge a second log line",
      { reason: "Forged\nerror: apns key rejected" },
      undefined,
    ],
    ["the reason has a line break after its letters", { reason: "PayloadEmpty\n", detail: SECRET_DETAIL }, undefined],
    ["the reason is a number", { reason: 5, detail: SECRET_DETAIL }, undefined],
    ["the reason is an object", { reason: { reason: "PayloadEmpty" }, detail: SECRET_DETAIL }, undefined],
    ["the reason is null", { reason: null, detail: SECRET_DETAIL }, undefined],
    ["the body has no reason", { detail: SECRET_DETAIL }, undefined],
    ["the body is JSON null", null, undefined],
    ["the body is a bare JSON string", "PayloadEmpty", undefined],
    ["the body is a JSON array", ["PayloadEmpty"], undefined],
  ];
  // Three lines carry Apple's reason, and the same rule holds for each: a failed send (its status and the reason), a token Apple
  // calls dead (a 410 says so whatever the reason is) and a refused key (the reason only, no status).
  const carriers: Array<[string, number, ApnsResult, string]> = [
    ["a failed send", 500, "failed", "error: apns send failed 500"],
    ["a dead token", 410, "gone", "warn: apns token gone 410"],
    ["a refused key", 403, "badCredentials", "error: apns key rejected"],
  ];
  for (const [carrier, status, result, line] of carriers) {
    for (const [name, body, reason] of reasons) {
      it(`logs ${reason === undefined ? "no reason" : "the reason"} for ${carrier} when ${name}`, async () => {
        const outcome = await send(() => json(status, body));

        assert.equal(outcome.result, result);
        assert.deepEqual(logged, [`${line}${reason === undefined ? "" : ` ${reason}`}`]);
      });
    }
  }

  // The device's environment is one of two words, and the log says which of them it is: never whatever a caller passed in.
  const environments: Array<[string, string]> = [
    ["sandbox", "sandbox"],
    ["production", "production"],
    ["sandbox; evil", "production"],
    ["", "production"],
  ];
  for (const [given, said] of environments) {
    it(`logs "apns sent ${said}" for a sent alert to the device whose environment is ${JSON.stringify(given)}`, async () => {
      const { credentials } = await keys;
      const apns = fakeApns();
      const device = { token: DEVICE_TOKEN, environment: given as ApnsEnvironment };

      assert.equal(await sendApnsAlert(credentials, device, PAYLOAD, apns.fetchImpl, at(0)), "sent");
      assert.deepEqual(logged, [`info: apns sent ${said}`]);
    });
  }
});

describe("sendApnsAlert: the timeout of one send", () => {
  it("is 3 seconds, so that ten phones sent in turn fit the 30 seconds the Worker's background work has", () => {
    assert.equal(SEND_TIMEOUT_MS, 3000);
    assert.ok(10 * SEND_TIMEOUT_MS <= 30_000);
  });

  it("hands fetch a live AbortSignal on every send", async () => {
    const { credentials } = await keys;
    const apns = fakeApns();
    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(0)), "sent");

    assert.ok(apns.calls[0].signal instanceof AbortSignal, "the request init carries an AbortSignal");
    assert.equal(apns.calls[0].signal.aborted, false, "and it has not fired yet");
  });

  it("makes that signal with AbortSignal.timeout(SEND_TIMEOUT_MS), a new one for each send", async (t) => {
    const asked: number[] = [];
    const made: AbortSignal[] = [];
    t.mock.method(AbortSignal, "timeout", (delay: number) => {
      asked.push(delay);
      const signal = new AbortController().signal;
      made.push(signal);
      return signal;
    });
    const { credentials } = await keys;
    const apns = fakeApns();
    await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(0));
    await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(1));

    assert.deepEqual(asked, [SEND_TIMEOUT_MS, SEND_TIMEOUT_MS]);
    assert.equal(apns.calls.length, 2);
    assert.equal(apns.calls[0].signal, made[0]);
    assert.equal(apns.calls[1].signal, made[1]);
    assert.notEqual(made[0], made[1], "one signal for each send");
  });

  it("ends a send that never answers as failed, with the fixed line, when its signal fires", async (t) => {
    // The real timeout, shortened to 20 ms: a fetch that honours its signal, as the runtime's does, and that is never answered.
    // It gives up by itself after a second, so that a request with no signal fails this test and does not hang it.
    const realTimeout = AbortSignal.timeout.bind(AbortSignal);
    t.mock.method(AbortSignal, "timeout", () => realTimeout(20));
    const { credentials } = await keys;
    let endedBySignal = false;
    const hanging = ((_input: string | URL | Request, init?: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        const giveUp = setTimeout(() => reject(new Error("no signal ended this send")), 1000);
        init?.signal?.addEventListener("abort", () => {
          endedBySignal = true;
          clearTimeout(giveUp);
          reject(init.signal?.reason);
        });
      })) as typeof fetch;

    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, hanging, at(0)), "failed");
    assert.equal(endedBySignal, true, "the request's own signal ended the send");
    assert.deepEqual(logged, ["error: apns send failed"]);
  });

  for (const name of ["TimeoutError", "AbortError"]) {
    it(`answers failed, with the one fixed line, when fetch rejects with a ${name}`, async () => {
      const { credentials } = await keys;
      const aborted = (async () => {
        throw new DOMException(`The operation was aborted: ${DEVICE_TOKEN} ${HANDLE} ${SECRET_DETAIL}`, name);
      }) as typeof fetch;

      assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, aborted, at(0)), "failed");
      assert.deepEqual(logged, ["error: apns send failed"]);
    });
  }

  it("answers failed, and the sends that follow still go out, after a send that timed out", async () => {
    const { credentials } = await keys;
    const apns = fakeApns();
    const timedOut = (async () => {
      throw new DOMException("The operation timed out", "TimeoutError");
    }) as typeof fetch;

    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, timedOut, at(0)), "failed");
    assert.equal(await sendApnsAlert(credentials, DEVICE, PAYLOAD, apns.fetchImpl, at(1)), "sent");
    assert.equal(apns.calls.length, 1);
    assert.deepEqual(logged, ["error: apns send failed", "info: apns sent sandbox"]);
  });
});

describe("the tripwire", () => {
  it("replaces the global fetch, so that a call which is not handed a fake goes nowhere", async () => {
    assert.notEqual(globals.fetch, realFetch);
    await assert.rejects(globals.fetch("https://tripwire.invalid/"), TypeError);
    assert.deepEqual(strayFetches, ["https://tripwire.invalid/"]);
    strayFetches.length = 0;
  });
});

describe("the leak check itself", () => {
  it("notices each thing that no log line may hold", async () => {
    const { credentials } = await keys;
    const providerToken = await signedAt(credentials, 0);
    const body = await keyBody();
    const leaks: Array<[string, string]> = [
      ["the device token", DEVICE_TOKEN],
      ["a piece of the device token", DEVICE_TOKEN.slice(5, 21)],
      ["the handle", HANDLE],
      ["Apple's own words", `<html>${SECRET_DETAIL}</html>`],
      ["40 characters of the key", body.slice(30, 70)],
      ["the provider token", providerToken],
      ["the signature of the provider token", providerToken.split(".")[2]],
    ];
    try {
      for (const [what, text] of leaks) {
        seenProviderTokens.push(providerToken);
        logged.length = 0;
        logged.push(`error: apns send failed 500 ${text}`);
        await assert.rejects(assertNothingSecretWasLogged(), `${what} goes unnoticed`);
      }
    } finally {
      logged.length = 0;
      seenProviderTokens.length = 0;
    }
  });

  it("lets the sender's own lines through", async () => {
    logged.push(
      "info: apns sent sandbox",
      "info: apns sent production",
      "warn: apns token gone 410",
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

  it("sees every console channel the sender writes to: a secret in an info, warn or error line is noticed", async () => {
    const { credentials } = await keys;
    const providerToken = await signedAt(credentials, 0);
    try {
      for (const level of ["info", "warn", "error"] as const) {
        logged.length = 0;
        console[level](`apns something ${DEVICE_TOKEN}`);
        assert.deepEqual(logged, [`${level}: apns something ${DEVICE_TOKEN}`], `a ${level} line is captured`);
        await assert.rejects(assertNothingSecretWasLogged(), `a device token in a ${level} line goes unnoticed`);

        logged.length = 0;
        seenProviderTokens.push(providerToken);
        console[level](`apns something ${providerToken}`);
        await assert.rejects(assertNothingSecretWasLogged(), `a provider token in a ${level} line goes unnoticed`);
        seenProviderTokens.length = 0;
      }
    } finally {
      logged.length = 0;
      seenProviderTokens.length = 0;
    }
  });
});
