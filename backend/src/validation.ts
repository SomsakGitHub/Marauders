import { DUBBING_LANGUAGES } from "./audio/cache";
import { isWellFormedRefreshToken } from "./auth/refreshToken";
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const HTTPS_URL_RE = /^https:\/\/[^\s/$.?#][^\s]*$/i;

export const FEED_LIMIT_DEFAULT = 20;
export const FEED_LIMIT_MAX = 50;
/** The largest seed of a ranked feed: the app draws a UInt32. */
export const FEED_SEED_MAX = 4294967295;

export const UPLOAD_MAX_BYTES = 100 * 1024 * 1024;

/** A post of photos: how many, the most one photo may weigh and the most all of them may weigh together. */
export const PHOTO_MAX_COUNT = 10;
export const PHOTO_MAX_BYTES = 8 * 1024 * 1024;
export const PHOTO_POST_MAX_BYTES = 40 * 1024 * 1024;

const ALLOWED_VIDEO_MIME = new Set(["video/mp4", "video/quicktime"]);

export const AVATAR_MAX_BYTES = 5 * 1024 * 1024;

const ALLOWED_AVATAR_MIME = new Set(["image/jpeg", "image/png"]);

const MEDIA_OBJECT_KEY_RE =
  /^videos\/[0-9a-f-]{36}\.(mp4|mov)$/;
const MEDIA_HLS_OBJECT_KEY_RE =
  /^videos\/[0-9a-f-]{36}\/(master\.m3u8|seg\d{3}\.ts)$/;
const MEDIA_AVATAR_OBJECT_KEY_RE =
  /^avatars\/[0-9a-f-]{36}\.(jpg|jpeg|png)$/;
/** One photo of a photo post: a folder of its own (a lowercase UUID), then 01.jpg to 10.jpg in display order. */
const MEDIA_PHOTO_OBJECT_KEY_RE =
  /^photos\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(0[1-9]|10)\.jpg$/;
/** Shared AI audio: one object per clip revision and dubbing language (see audio/cache.ts). */
const MEDIA_DUBBED_AUDIO_KEY_RE = new RegExp(
  `^translations/[0-9a-f-]{36}/[0-9a-f]{64}-(${DUBBING_LANGUAGES.join("|")})-v1\\.m4a$`,
);

export function parseFeedLimit(raw: string | null): number {
  if (raw === null || raw === "") {
    return FEED_LIMIT_DEFAULT;
  }

  if (!/^\d+$/.test(raw)) {
    throw new FeedValidationError("limit must be a positive integer");
  }

  const limit = Number.parseInt(raw, 10);
  if (limit < 1 || limit > FEED_LIMIT_MAX) {
    throw new FeedValidationError(`limit must be between 1 and ${FEED_LIMIT_MAX}`);
  }

  return limit;
}

export function parseFeedCursor(raw: string | null): string | null {
  if (raw === null || raw === "") {
    return null;
  }

  if (raw.length > 36 || !UUID_RE.test(raw)) {
    throw new FeedValidationError("cursor must be a valid UUID");
  }

  return raw;
}

/**
 * The seed of a ranked feed (`GET /v1/feed?seed=`), as the decimal string a statement binds: digits only, at most 10 of
 * them and at most `FEED_SEED_MAX`. Absent or empty is no seed (the feed stays newest first). Leading zeros are dropped,
 * so "007" and "7" are one seed.
 */
export function parseFeedSeed(raw: string | null): string | null {
  if (raw === null || raw === "") {
    return null;
  }

  if (!/^\d{1,10}$/.test(raw) || Number(raw) > FEED_SEED_MAX) {
    throw new FeedValidationError(`seed must be an integer from 0 to ${FEED_SEED_MAX}`);
  }

  return String(Number(raw));
}

/** Where the viewer is, as one request sees it: two decimals (about a kilometre), from `X-Viewer-Position`. */
export type ViewerPosition = { latitude: number; longitude: number };

const VIEWER_POSITION_RE = /^-?\d{1,3}(\.\d{1,9})?,-?\d{1,3}(\.\d{1,9})?$/;

/** Rounds to two decimals; a -0 becomes 0, so a coordinate is never written "-0". */
function roundToTwoDecimals(value: number): number {
  const rounded = Math.round(value * 100) / 100;
  return rounded === 0 ? 0 : rounded;
}

/**
 * The position of a feed request (`X-Viewer-Position: <lat>,<lng>`): plain decimal numbers with at most 9 decimals,
 * latitude within -90 to 90 and longitude within -180 to 180 (checked as sent, before rounding), then both rounded to
 * two decimals again (the app has rounded them already). Absent or empty is no position. Anything else is a 400, whether
 * or not the request carries a seed. The position is bound into a statement and kept nowhere.
 */
export function parseViewerPosition(raw: string | null): ViewerPosition | null {
  if (raw === null || raw === "") {
    return null;
  }

  const refusal = 'position must be "lat,lng"';
  if (!VIEWER_POSITION_RE.test(raw)) {
    throw new FeedValidationError(refusal);
  }

  const comma = raw.indexOf(",");
  const latitude = Number(raw.slice(0, comma));
  const longitude = Number(raw.slice(comma + 1));
  if (Math.abs(latitude) > 90 || Math.abs(longitude) > 180) {
    throw new FeedValidationError(refusal);
  }

  return { latitude: roundToTwoDecimals(latitude), longitude: roundToTwoDecimals(longitude) };
}

/** Validates a feed video id path parameter. */
export function parseVideoId(raw: string): string {
  if (raw.length !== 36 || !UUID_RE.test(raw)) {
    throw new FeedValidationError("invalid video id");
  }
  return raw;
}

export const HANDLE_MAX_LENGTH = 63;

const HANDLE_BODY_RE = /^[A-Za-z0-9._]{1,63}$/;
const RESERVED_HANDLES = new Set([
  "me",
  "user",
  "admin",
  "marauders",
  "handle",
  "settings",
]);

/** Normalizes a user handle to `@lowercase`, validating format and reserved names. */
export function parseHandle(raw: unknown): string {
  if (typeof raw !== "string") {
    throw new FeedValidationError("handle must be a string");
  }

  const trimmed = raw.trim();
  const body = trimmed.startsWith("@") ? trimmed.slice(1) : trimmed;
  if (body.length < 1 || body.length > HANDLE_MAX_LENGTH) {
    throw new FeedValidationError(
      `handle must be 1-${HANDLE_MAX_LENGTH} characters`,
    );
  }
  if (!HANDLE_BODY_RE.test(body)) {
    throw new FeedValidationError(
      "handle may only contain letters, numbers, dots and underscores",
    );
  }

  const normalizedBody = body.toLowerCase();
  if (RESERVED_HANDLES.has(normalizedBody)) {
    throw new FeedValidationError("handle is not available");
  }
  return `@${normalizedBody}`;
}

/** The codes of the sex a user can show on their profile. No code at all is `null`: nobody has one until they pick it. */
export const SEX_VALUES = ["male", "female", "other"] as const;

export type Sex = (typeof SEX_VALUES)[number];

function isSex(value: unknown): value is Sex {
  return typeof value === "string" && (SEX_VALUES as readonly string[]).includes(value);
}

/**
 * What a PATCH /v1/users/me changes. A key is there only when the request changes it: a missing key differs from `false`
 * and from `null`, which turns the sex off.
 */
export type ProfileUpdate = {
  handle?: string;
  readyForSex?: boolean;
  sex?: Sex | null;
};

/**
 * Reads the body of PATCH /v1/users/me: any of `handle`, `readyForSex` and `sex`, and at least one of them. `readyForSex`
 * must be a real boolean: a string, a number or null is a mistake worth a 400. `sex` must be one of `SEX_VALUES`, written
 * exactly so, or `null` to take it off; anything else is a 400. The messages never repeat what was sent.
 */
export function parseProfileUpdate(body: unknown): ProfileUpdate {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw new FeedValidationError("invalid request body");
  }
  const record = body as Record<string, unknown>;
  const update: ProfileUpdate = {};
  if (record.handle !== undefined) {
    update.handle = parseHandle(record.handle);
  }
  if (record.readyForSex !== undefined) {
    if (typeof record.readyForSex !== "boolean") {
      throw new FeedValidationError("readyForSex must be true or false");
    }
    update.readyForSex = record.readyForSex;
  }
  if (record.sex !== undefined) {
    if (record.sex !== null && !isSex(record.sex)) {
      throw new FeedValidationError("sex must be male, female, other or null");
    }
    // The key is set even for null: a body of only `{ "sex": null }` is a change, and it is counted below.
    update.sex = record.sex;
  }
  if (Object.keys(update).length === 0) {
    throw new FeedValidationError("nothing to update");
  }
  return update;
}

/** Optional ISO 3166-1 alpha-2 filter for the feed, normalized to uppercase. */export function parseFeedCountry(raw: string | null): string | null {
  if (raw === null || raw === "") {
    return null;
  }

  const trimmed = raw.trim();
  if (!/^[A-Za-z]{2}$/.test(trimmed)) {
    throw new FeedValidationError("country must be a 2-letter ISO code");
  }

  return trimmed.toUpperCase();
}

/**
 * Optional filter of the feed by the sex of a post's author, read from the header `X-Feed-Author-Sex`: one of `SEX_VALUES`,
 * written exactly so (no other case, no space, no list), or nothing at all, which is no filter. Anything else is a 400 whose
 * message never repeats what was sent.
 */
export function parseFeedAuthorSex(raw: string | null): Sex | null {
  if (raw === null || raw === "") {
    return null;
  }
  if (!isSex(raw)) {
    throw new FeedValidationError("author sex must be male, female or other");
  }
  return raw;
}

type MultipartField = string | File | null;

export function resolveVideoMime(file: File): string {
  const declaredMime = file.type.toLowerCase();
  const name = file.name.toLowerCase();
  const mime = ALLOWED_VIDEO_MIME.has(declaredMime)
    ? declaredMime
    : name.endsWith(".mov")
      ? "video/quicktime"
      : name.endsWith(".mp4") || name.endsWith(".m4v")
        ? "video/mp4"
        : declaredMime;

  if (!ALLOWED_VIDEO_MIME.has(mime)) {
    throw new FeedValidationError("file must be MP4 or QuickTime video");
  }
  return mime;
}

export function parseUploadFile(raw: MultipartField): File {
  if (!(raw instanceof File)) {
    throw new FeedValidationError("file is required");
  }
  if (raw.size < 1 || raw.size > UPLOAD_MAX_BYTES) {
    throw new FeedValidationError("file exceeds allowed size (max 100 MB)");
  }
  resolveVideoMime(raw);
  return raw;
}

/**
 * Checks the `photo` parts of a post of photos and returns the files as they came, in order. There are at most
 * PHOTO_MAX_COUNT, each a file of 1 byte to PHOTO_MAX_BYTES, PHOTO_POST_MAX_BYTES in all, and each begins with the JPEG
 * signature (FF D8 FF): the type and the name the client declares are not trusted, the bytes decide. One bad photo
 * refuses the whole post. The count and the sizes are checked before any byte of any file is read.
 */
export async function parsePhotoFiles(entries: Array<string | File>): Promise<File[]> {
  if (entries.length > PHOTO_MAX_COUNT) {
    throw new FeedValidationError(`at most ${PHOTO_MAX_COUNT} photos`);
  }

  let totalBytes = 0;
  const files: File[] = [];
  for (const entry of entries) {
    if (!(entry instanceof File)) {
      throw new FeedValidationError("photo must be a file");
    }
    if (entry.size < 1 || entry.size > PHOTO_MAX_BYTES) {
      throw new FeedValidationError("photo exceeds allowed size (max 8 MB)");
    }
    totalBytes += entry.size;
    files.push(entry);
  }
  if (totalBytes > PHOTO_POST_MAX_BYTES) {
    throw new FeedValidationError("photos exceed allowed size (max 40 MB in all)");
  }

  for (const file of files) {
    const start = new Uint8Array(await file.slice(0, 3).arrayBuffer());
    if (start.length < 3 || start[0] !== 0xff || start[1] !== 0xd8 || start[2] !== 0xff) {
      throw new FeedValidationError("photo must be a JPEG");
    }
  }
  return files;
}

export const CAPTION_MAX_LENGTH = 500;

/** Optional free-text caption for an upload, trimmed and length-checked. */
export function parseUploadCaption(raw: MultipartField): string {
  if (typeof raw !== "string") {
    return "";
  }
  const trimmed = raw.trim();
  if (trimmed.length > CAPTION_MAX_LENGTH) {
    throw new FeedValidationError(
      `caption exceeds ${CAPTION_MAX_LENGTH} characters`,
    );
  }
  return trimmed;
}

export function parseUploadCoordinates(
  latitudeField: MultipartField,
  longitudeField: MultipartField,
): { latitude: number; longitude: number } {
  if (typeof latitudeField !== "string" || typeof longitudeField !== "string") {
    throw new FeedValidationError("latitude and longitude are required");
  }
  const latitudeText = latitudeField.trim();
  const longitudeText = longitudeField.trim();
  if (
    latitudeText.length === 0 ||
    longitudeText.length === 0 ||
    latitudeText.length > 32 ||
    longitudeText.length > 32
  ) {
    throw new FeedValidationError("invalid coordinates");
  }

  const latitude = Number(latitudeText);
  const longitude = Number(longitudeText);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude)) {
    throw new FeedValidationError("latitude and longitude must be numbers");
  }
  if (latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
    throw new FeedValidationError("coordinates out of range");
  }

  return { latitude, longitude };
}

/**
 * The optional Idempotency-Key header of an upload: null when the header is absent, a lower-case UUID when it is well
 * formed. Anything else, an empty value included, is refused, so a damaged key never passes for no key.
 */
export function parseUploadIdempotencyKey(raw: string | null): string | null {
  if (raw === null) {
    return null;
  }
  if (raw.length !== 36 || !UUID_RE.test(raw)) {
    throw new FeedValidationError("Idempotency-Key must be a UUID");
  }
  return raw.toLowerCase();
}

export function extensionForVideoMime(mime: string): "mp4" | "mov" {
  if (mime === "video/mp4") {
    return "mp4";
  }
  if (mime === "video/quicktime") {
    return "mov";
  }
  throw new FeedValidationError("unsupported video type");
}

function resolveAvatarMime(file: File): "image/jpeg" | "image/png" {
  const declaredMime = file.type.toLowerCase();
  if (ALLOWED_AVATAR_MIME.has(declaredMime)) {
    return declaredMime as "image/jpeg" | "image/png";
  }
  const name = file.name.toLowerCase();
  if (name.endsWith(".png")) {
    return "image/png";
  }
  if (name.endsWith(".jpg") || name.endsWith(".jpeg")) {
    return "image/jpeg";
  }
  throw new FeedValidationError("avatar must be a JPEG or PNG image");
}

export function parseAvatarFile(raw: MultipartField): File {
  if (!(raw instanceof File)) {
    throw new FeedValidationError("file is required");
  }
  if (raw.size < 1 || raw.size > AVATAR_MAX_BYTES) {
    throw new FeedValidationError("avatar exceeds allowed size (max 5 MB)");
  }
  resolveAvatarMime(raw);
  return raw;
}

export function avatarMimeFor(file: File): "image/jpeg" | "image/png" {
  return resolveAvatarMime(file);
}

export function extensionForAvatarMime(mime: string): "jpg" | "png" {
  if (mime === "image/jpeg") {
    return "jpg";
  }
  if (mime === "image/png") {
    return "png";
  }
  throw new FeedValidationError("unsupported avatar type");
}

export function assertMediaObjectKey(key: string): void {
  if (
    !MEDIA_OBJECT_KEY_RE.test(key) &&
    !MEDIA_HLS_OBJECT_KEY_RE.test(key) &&
    !MEDIA_AVATAR_OBJECT_KEY_RE.test(key) &&
    !MEDIA_PHOTO_OBJECT_KEY_RE.test(key) &&
    !MEDIA_DUBBED_AUDIO_KEY_RE.test(key)
  ) {
    throw new FeedValidationError("invalid media path");
  }
}

export function contentTypeForMediaKey(objectKey: string): string {
  if (objectKey.endsWith(".m4a")) return "audio/mp4";
  if (objectKey.endsWith(".m3u8")) {
    return "application/vnd.apple.mpegurl";
  }
  if (objectKey.endsWith(".ts")) {
    return "video/mp2t";
  }
  if (objectKey.endsWith(".jpg") || objectKey.endsWith(".jpeg")) {
    return "image/jpeg";
  }
  if (objectKey.endsWith(".png")) {
    return "image/png";
  }
  const extension = objectKey.split(".").pop()?.toLowerCase() ?? "mp4";
  if (extension === "mov") {
    return "video/quicktime";
  }
  return "video/mp4";
}

export function assertHttpsStreamUrl(url: string): void {
  if (url.length > 2048 || !HTTPS_URL_RE.test(url)) {
    throw new FeedValidationError("invalid stream URL in database row");
  }
}

/**
 * The optional `supportsRefreshTokens` of the sign-in bodies. Absent, null and false all mean "this client cannot
 * refresh" (an installed build), so only a real boolean is accepted and anything else is a mistake worth a 400.
 */
export function parseSupportsRefreshTokens(value: unknown): boolean {
  if (value === undefined || value === null || value === false) {
    return false;
  }
  if (value === true) {
    return true;
  }
  throw new FeedValidationError("supportsRefreshTokens must be a boolean");
}

export function parseAppleAuthBody(body: unknown): {
  identityToken: string;
  country: string | null;
  supportsRefreshTokens: boolean;
} {
  if (!body || typeof body !== "object") {
    throw new FeedValidationError("invalid request body");
  }
  const record = body as Record<string, unknown>;
  const token = record.identityToken;
  if (typeof token !== "string") {
    throw new FeedValidationError("identityToken is required");
  }
  const trimmed = token.trim();
  if (trimmed.length < 20 || trimmed.length > 8192) {
    throw new FeedValidationError("identityToken length is invalid");
  }

  const supportsRefreshTokens = parseSupportsRefreshTokens(record.supportsRefreshTokens);

  const rawCountry = record.country;
  if (rawCountry === undefined || rawCountry === null) {
    return { identityToken: trimmed, country: null, supportsRefreshTokens };
  }
  if (typeof rawCountry !== "string" || !/^[A-Za-z]{2}$/.test(rawCountry.trim())) {
    throw new FeedValidationError("country must be a 2-letter ISO code");
  }

  return { identityToken: trimmed, country: rawCountry.trim().toUpperCase(), supportsRefreshTokens };
}

/** The body of `/v1/auth/refresh` and `/v1/auth/signout`. The message never repeats what was sent. */
export function parseRefreshBody(body: unknown): { refreshToken: string } {
  if (!body || typeof body !== "object") {
    throw new FeedValidationError("invalid request body");
  }
  const refreshToken = (body as Record<string, unknown>).refreshToken;
  if (!isWellFormedRefreshToken(refreshToken)) {
    throw new FeedValidationError("refreshToken is invalid");
  }
  return { refreshToken };
}

/**
 * The body of `DELETE /v1/users/me`. The authorization code is optional here (a test account deleted without Apple sends none),
 * so an absent one is null; a code that is there must be a string of 1 to 1,024 characters. The message never repeats what was
 * sent.
 */
export function parseAccountDeletionBody(body: unknown): { authorizationCode: string | null } {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    throw new FeedValidationError("invalid request body");
  }
  const code = (body as Record<string, unknown>).authorizationCode;
  if (code === undefined) {
    return { authorizationCode: null };
  }
  if (typeof code !== "string" || code.length < 1 || code.length > 1024) {
    throw new FeedValidationError("authorizationCode is invalid");
  }
  return { authorizationCode: code };
}

export function parseLocationBody(body: unknown): {
  latitude: number;
  longitude: number;
} {
  if (!body || typeof body !== "object") {
    throw new FeedValidationError("invalid request body");
  }
  const record = body as Record<string, unknown>;
  const latitude = parseCoordinate(record.latitude);
  const longitude = parseCoordinate(record.longitude);
  if (latitude === null || longitude === null) {
    throw new FeedValidationError("latitude and longitude must be numbers");
  }
  if (latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
    throw new FeedValidationError("coordinates out of range");
  }
  return { latitude, longitude };
}

function parseCoordinate(value: unknown): number | null {
  if (typeof value === "number") {
    return Number.isFinite(value) ? value : null;
  }
  if (typeof value === "string") {
    const trimmed = value.trim();
    if (trimmed.length === 0 || trimmed.length > 32) {
      return null;
    }
    const parsed = Number(trimmed);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}

export class FeedValidationError extends Error {
  readonly status = 400;

  constructor(message: string) {
    super(message);
    this.name = "FeedValidationError";
  }
}
