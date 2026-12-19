// The Worker's side of Apple's push service (APNs): the credentials it needs, the provider token that signs each request, and
// one alert sent to one device, with Apple's answer sorted into the four results a caller acts on.
//
// What this module relies on, from Apple's documentation (every test uses a fake fetch, so only a real send proves it):
// - POST https://api.push.apple.com/3/device/<token> (production) or https://api.sandbox.push.apple.com/3/device/<token>
//   (the simulator, and builds installed from Xcode). APNs speaks HTTP/2; Cloudflare's network negotiates it for `fetch`.
// - Headers: authorization: bearer <provider token>, apns-topic (the app's bundle id), apns-push-type: alert,
//   apns-priority: 10 and apns-expiration (an absolute time, in seconds).
// - The provider token is an ES256 JWT: header alg and kid (the key id), claims iss (the team id) and iat. Apple takes one for
//   up to an hour and asks that a new one is not made more often than every 20 minutes.
// - 200 is accepted. 410, or 400 with the reason BadDeviceToken or DeviceTokenNotForTopic, says the device token is dead. 403
//   says our key or provider token is refused. A refusal's body is JSON with a "reason".

import * as jose from "jose";

export type ApnsEnvironment = "sandbox" | "production";

export type ApnsCredentials = {
  teamId: string;
  keyId: string;
  /** The text of the downloaded .p8 key, with real newlines or with "\n" escapes. */
  privateKeyPem: string;
  /** The app's bundle id: Apple's `apns-topic`. */
  topic: string;
};

/**
 * What a caller does with Apple's answer: `sent` (Apple took the alert), `gone` (the device token is dead: remove it),
 * `badCredentials` (Apple refuses our key, or the key cannot sign: remove no token) or `failed` (anything else, a network
 * error included: remove no token).
 */
export type ApnsResult = "sent" | "gone" | "badCredentials" | "failed";

const PRODUCTION_HOST = "https://api.push.apple.com";
const SANDBOX_HOST = "https://api.sandbox.push.apple.com";

/** A follow is not worth showing a day late: Apple drops the alert if it cannot deliver it by then. */
const EXPIRATION_SECONDS = 24 * 60 * 60;

/** iat is rounded down to a window, so that every request in it (and every isolate) carries the same iat. */
const IAT_WINDOW_SECONDS = 30 * 60;

/** A signed token is reused while it is younger than this, counted from its iat. Apple takes one for an hour. */
const REUSE_SECONDS = 50 * 60;

/**
 * How long one send may take, in milliseconds, from the moment the request is made until its answer has been read. A send that
 * is not done by then is abandoned: `fetch` rejects, which is a `failed` device like any network error. Apple answers in well
 * under a second when it is well, and the Worker's background work ends after about 30 seconds, so ten phones, sent to one after
 * the other, fit in it. Without a limit one stalled connection would hold the phones behind it and the removal of dead tokens.
 */
export const SEND_TIMEOUT_MS = 3000;

/** The credentials the Worker holds, or null when any of the four is missing or blank (a trailing newline is dropped). */
export function apnsCredentialsFromEnv(env: {
  APNS_TEAM_ID?: string;
  APNS_KEY_ID?: string;
  APNS_PRIVATE_KEY?: string;
  APPLE_CLIENT_ID?: string;
}): ApnsCredentials | null {
  const teamId = env.APNS_TEAM_ID?.trim();
  const keyId = env.APNS_KEY_ID?.trim();
  const privateKeyPem = env.APNS_PRIVATE_KEY?.trim();
  const topic = env.APPLE_CLIENT_ID?.trim();
  if (!teamId || !keyId || !privateKeyPem || !topic) {
    return null;
  }
  return { teamId, keyId, privateKeyPem, topic };
}

/** The one signed token this isolate holds, with the iat it carries and the three credentials it was signed for. */
type CachedProviderToken = { token: string; iat: number; teamId: string; keyId: string; privateKeyPem: string };
let cachedProviderToken: CachedProviderToken | null = null;

/** For tests only: forgets the signed token, so that one test's token is never handed to the next. */
export function resetApnsProviderTokenCache(): void {
  cachedProviderToken = null;
}

/**
 * The provider token for these credentials: the one already signed while it is younger than 50 minutes (counted from its
 * iat, not from this call), otherwise a new one whose iat is the start of the 1,800-second window of `now`. A key that cannot
 * be read or cannot sign gives null; this never throws, and a failure leaves the held token as it was.
 */
export async function createApnsProviderToken(
  credentials: ApnsCredentials,
  now: Date = new Date(),
): Promise<string | null> {
  const nowSeconds = Math.floor(now.getTime() / 1000);
  const held = cachedProviderToken;
  if (
    held !== null &&
    held.teamId === credentials.teamId &&
    held.keyId === credentials.keyId &&
    held.privateKeyPem === credentials.privateKeyPem &&
    nowSeconds - held.iat < REUSE_SECONDS
  ) {
    return held.token;
  }

  const iat = Math.floor(nowSeconds / IAT_WINDOW_SECONDS) * IAT_WINDOW_SECONDS;
  try {
    // A key stored as a one-line secret carries its newlines as the two characters "\n"; the PEM reader needs real ones.
    const key = await jose.importPKCS8(credentials.privateKeyPem.replace(/\\n/g, "\n"), "ES256");
    const token = await new jose.SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: credentials.keyId })
      .setIssuer(credentials.teamId)
      .setIssuedAt(iat)
      .sign(key);
    cachedProviderToken = {
      token,
      iat,
      teamId: credentials.teamId,
      keyId: credentials.keyId,
      privateKeyPem: credentials.privateKeyPem,
    };
    return token;
  } catch {
    // Nothing is logged here: the error can describe the key.
    return null;
  }
}

/**
 * Sends one alert to one device and says what Apple answered: 200 is `sent`; 410, or 400 with the reason BadDeviceToken or
 * DeviceTokenNotForTopic, is `gone`; 403 is `badCredentials`; anything else, a network error included, is `failed`. It never
 * throws and never retries. A key that cannot sign is `badCredentials` and `fetchImpl` is not called. A send that has not
 * finished within `SEND_TIMEOUT_MS` is abandoned by its signal, and `fetch` rejecting is `failed` like any network error.
 *
 * Every outcome leaves one fixed line, so that whoever watches `wrangler tail` at the first real send can tell them apart:
 * `apns sent <sandbox|production>` (info), `apns token gone <status>` (warning), `apns key rejected` (error, Apple's 403),
 * `apns key unreadable` (error, the key could not sign, so nothing was asked of Apple), `apns send failed [<status>]` (error,
 * anything else, a network error and a timeout included). Where Apple answered with a refusal, the line adds its `reason`, only
 * when that is 1 to 40 letters or digits. Never the device token, the key, the provider token, the URL, a response body, the
 * payload, the handle or a caught error, each of which can hold one of them: the status and the reason come from the response
 * alone, and the environment is one of the two words, whatever the caller passed in.
 */
export async function sendApnsAlert(
  credentials: ApnsCredentials,
  device: { token: string; environment: ApnsEnvironment },
  payload: object,
  fetchImpl: typeof fetch = fetch,
  now: Date = new Date(),
): Promise<ApnsResult> {
  const providerToken = await createApnsProviderToken(credentials, now);
  if (providerToken === null) {
    // Apple was asked nothing, so this is not its refusal: the line says the key is the problem (its own text, not the error's).
    console.error("apns key unreadable");
    return "badCredentials";
  }

  const environment = device.environment === "sandbox" ? "sandbox" : "production";
  const host = environment === "sandbox" ? SANDBOX_HOST : PRODUCTION_HOST;
  let response: Response;
  try {
    response = await fetchImpl(`${host}/3/device/${encodeURIComponent(device.token)}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${providerToken}`,
        "apns-topic": credentials.topic,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-expiration": String(Math.floor(now.getTime() / 1000) + EXPIRATION_SECONDS),
      },
      body: JSON.stringify(payload),
      // A stalled connection ends here as a rejection, the same as a dropped one, instead of holding the phones behind it.
      signal: AbortSignal.timeout(SEND_TIMEOUT_MS),
    });
  } catch {
    // The error can quote the URL, which holds the device token: it is not logged. A timeout lands here too.
    console.error("apns send failed");
    return "failed";
  }

  if (response.status === 200) {
    console.info("apns sent", environment);
    return "sent";
  }
  const reason = await reasonOf(response);
  // A line names Apple's status and its reason, when it has a plain one, and nothing else of the answer.
  const answered = reason === undefined ? [response.status] : [response.status, reason];
  // A 410 says the device token is dead, whatever it adds. A 400 says so only with one of these two reasons. No other answer may
  // make a caller remove a token.
  const tokenIsRefused = reason === "BadDeviceToken" || reason === "DeviceTokenNotForTopic";
  if (response.status === 410 || (response.status === 400 && tokenIsRefused)) {
    // A dead token is no fault of ours, so it is a warning, not an error: phones that were deleted or reinstalled do this.
    console.warn("apns token gone", ...answered);
    return "gone";
  }
  if (response.status === 403) {
    // The line does not repeat the status, which is the 403 it is about. The reason (InvalidProviderToken, say) is what tells the
    // owner what to look at.
    console.error("apns key rejected", ...(reason === undefined ? [] : [reason]));
    return "badCredentials";
  }
  console.error("apns send failed", ...answered);
  return "failed";
}

/** The `reason` of Apple's refusal, only when it is 1 to 40 letters or digits: any other body, or none, has no reason. */
async function reasonOf(response: Response): Promise<string | undefined> {
  try {
    const body: unknown = JSON.parse(await response.text());
    const reason = typeof body === "object" && body !== null ? (body as { reason?: unknown }).reason : undefined;
    return typeof reason === "string" && /^[A-Za-z0-9]{1,40}$/.test(reason) ? reason : undefined;
  } catch {
    // Not JSON, or the body broke while it was read: there is no reason to read.
    return undefined;
  }
}
