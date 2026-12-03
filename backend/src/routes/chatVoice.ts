import type { Env } from "../index";
import { findChatAudio, sendChatMessage, type ChatAudioOutcome, type SendOutcome } from "../db/chats";
import { readBoundedBytes, RequestTooLarge } from "../requestBody";
import { withAttempts } from "../retry";
import { parseHandle } from "../validation";
import { chatMessageJSON, chatSendFailure, logDatabaseFailure } from "./chats";
import { normalizeCommentBody, normalizeCommentLanguage } from "./comments";

/** The whole request: the file, a transcript (at most 12 KB of UTF-8) and the multipart framing around them. */
export const CHAT_VOICE_REQUEST_MAX_BYTES = 1.25 * 1024 * 1024;
/** The audio file; the app's recorder writes about 240,000 bytes for its longest recording. */
export const CHAT_VOICE_FILE_MAX_BYTES = 1_000_000;
export const CHAT_VOICE_MAX_MS = 60_000;
/** The transcript, counted in code points as a comment's text is; `""` is a message that is audio only. */
export const CHAT_VOICE_BODY_MAX_CHARS = 3000;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

type VoiceUpload = { audio: Uint8Array; durationMs: number; clientId: string; body: string; language: string | null };

/** An MP4 container, which an m4a is, starts with a box named `ftyp`: its name is bytes 4 to 7, after the box's size. */
function startsWithFtypBox(bytes: Uint8Array): boolean {
  return new TextDecoder().decode(bytes.subarray(4, 8)) === "ftyp";
}

/**
 * The fields of the form, checked in the order the spec gives them, or the refusal to answer with. A field of the wrong
 * kind is 400; a value that is the right kind but outside what the Worker takes is 422. No message repeats what was sent.
 */
async function parseVoiceForm(form: FormData): Promise<VoiceUpload | Response> {
  const file = form.get("file");
  if (!(file instanceof File)) return json({ error: "file is required" }, 400);
  if (file.size < 1 || file.size > CHAT_VOICE_FILE_MAX_BYTES) return json({ error: `audio must be 1 to ${CHAT_VOICE_FILE_MAX_BYTES} bytes` }, 422);
  // The app sends `audio/mp4`; a client that sends no usable type still passes with the name an m4a has.
  if (file.type.toLowerCase() !== "audio/mp4" && !file.name.toLowerCase().endsWith(".m4a")) return json({ error: "audio must be an m4a file" }, 422);
  const audio = new Uint8Array(await file.arrayBuffer());
  if (!startsWithFtypBox(audio)) return json({ error: "audio must be an m4a file" }, 422);

  const rawDuration = form.get("durationMs");
  // The sign and the digits of an integer, so "12.5", "1e3", "0x10" and " 5 " are not one.
  if (typeof rawDuration !== "string" || !/^-?\d+$/.test(rawDuration) || !Number.isSafeInteger(Number(rawDuration))) {
    return json({ error: "durationMs must be an integer" }, 400);
  }
  const durationMs = Number(rawDuration);
  if (durationMs < 1 || durationMs > CHAT_VOICE_MAX_MS) return json({ error: `durationMs must be 1 to ${CHAT_VOICE_MAX_MS}` }, 422);

  const rawClientId = form.get("clientId");
  if (typeof rawClientId !== "string" || !UUID_RE.test(rawClientId)) return json({ error: "clientId must be a valid UUID" }, 400);

  const rawBody = form.get("body");
  if (rawBody !== null && typeof rawBody !== "string") return json({ error: "body must be text" }, 400);
  // No transcript is a message that is audio only. A text that is there is read as a comment is; what does not pass (too
  // long, nothing a reader can see, an unpaired surrogate) is refused rather than stored as an empty transcript.
  const body = rawBody === null || rawBody.trim() === "" ? "" : normalizeCommentBody(rawBody, CHAT_VOICE_BODY_MAX_CHARS);
  if (body === null) return json({ error: `body must be text of at most ${CHAT_VOICE_BODY_MAX_CHARS} characters` }, 422);

  // A language only with text: a message that is audio only has nothing a reader could translate.
  const language = body === "" ? null : normalizeCommentLanguage(form.get("language"));
  return { audio, durationMs, clientId: rawClientId.toLowerCase(), body, language };
}

/**
 * Whether `error` is Postgres refusing the statement, so that nothing was stored. Postgres names its errors with a SQLSTATE:
 * five characters of capital letters and digits, at least one a digit (a Node code such as `EPIPE` or `EBUSY` has none).
 * Three kinds of SQLSTATE are not a refusal, because they say the outcome is not known: class 08 (connection exception),
 * 40003 (statement_completion_unknown) and class 57P (the server shut down, crashed or cannot take connections). Those, and
 * any throw with no SQLSTATE (a timeout, a network or driver error), leave the outcome unknown: the statement may have
 * committed with only its answer lost, and deleting the audio of a message that exists leaves a voice message with no audio,
 * which the person sees. An object no message names costs at most 1,000,000 bytes under a random private key, so it is kept.
 */
function carriesSqlState(error: unknown): boolean {
  const { code } = (error ?? {}) as { code?: unknown };
  if (typeof code !== "string" || !/^[0-9A-Z]{5}$/.test(code) || !/\d/.test(code)) return false;
  return !(code.startsWith("08") || code === "40003" || code.startsWith("57P"));
}

/**
 * Deletes the object this request put, because the request stored no message that points to it. A failure changes nothing
 * for the sender: it is tried three times, then left (no row names the object, so nothing can reach it) and one fixed line
 * is logged. The line holds no key, no error (an R2 error can quote the key) and no transcript.
 */
async function discardAudio(env: Env, audioKey: string): Promise<void> {
  try {
    await withAttempts(() => env.VIDEOS.delete(audioKey));
  } catch {
    console.error("chats voice cleanup failed");
  }
}

/**
 * POST /v1/chats/{handle}/voice: a voice message from `viewerId` to the account `rawHandle` names (already URL-decoded), as
 * one multipart request: `file` (an m4a), `durationMs`, `clientId`, and `body` (the transcript, absent or blank when the
 * message is audio only) and `language` (stored only with a transcript). Every check of the form comes before anything is stored.
 *
 * The audio is put in R2 first, under a key made here (`chat-audio/<uuid>.m4a`, never reachable through `/v1/media`), because
 * the one send statement stores the key with the message and decides, itself, whether a message is stored at all. The object
 * is deleted whenever it was not: every outcome but `sent` (a repeat of a `clientId` is answered with the message that
 * stored its own audio) and a statement Postgres refused (a throw with a SQLSTATE but class 08, 40003 and class 57P). A throw
 * with none, or with one of those, leaves the outcome unknown, so the object is kept (see `carriesSqlState`). The key is never in an answer, a header or a log line. The outcomes
 * answer as the text route's do (201, 200, 404, 422, 403, 409); every throw goes through `chatSendFailure`.
 */
export async function handleChatVoiceSend(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  let bytes: Uint8Array;
  try { bytes = await readBoundedBytes(request, CHAT_VOICE_REQUEST_MAX_BYTES); }
  catch (error) { return error instanceof RequestTooLarge ? json({ error: "request too large" }, 413) : json({ error: "invalid multipart body" }, 400); }
  if (!(request.headers.get("content-type") ?? "").toLowerCase().startsWith("multipart/form-data")) {
    return json({ error: "expected multipart form data" }, 400);
  }
  let form: FormData;
  try { form = await new Request(request.url, { method: "POST", headers: request.headers, body: bytes }).formData(); }
  catch { return json({ error: "invalid multipart body" }, 400); }
  const upload = await parseVoiceForm(form);
  if (upload instanceof Response) return upload;
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  if (!env.VIDEOS) return json({ error: "storage is not configured" }, 503);

  const audioKey = `chat-audio/${crypto.randomUUID()}.m4a`;
  try {
    await env.VIDEOS.put(audioKey, upload.audio, { httpMetadata: { contentType: "audio/mp4", cacheControl: "private, no-store" } });
  } catch {
    // Only a fixed line: an R2 error can quote the key.
    console.error("chats voice put failed");
    return json({ error: "storage write failed" }, 500);
  }

  let outcome: SendOutcome;
  try {
    outcome = await sendChatMessage(env.DATABASE_URL, {
      viewerId, handle, body: upload.body, language: upload.language, clientId: upload.clientId,
      voice: { audioKey, durationMs: upload.durationMs },
    });
  } catch (error) {
    if (carriesSqlState(error)) {
      await discardAudio(env, audioKey);
    } else {
      // A fixed line, so it holds no key, no words, no handle and no error; `chatSendFailure` logs the statement's own line.
      console.error("chats voice send outcome unknown, audio kept");
    }
    return chatSendFailure(error);
  }
  if (outcome.status === "sent") return json({ message: chatMessageJSON(outcome.message, viewerId) }, 201);
  // No message of this request was stored, so nothing points to the new object.
  await discardAudio(env, audioKey);
  switch (outcome.status) {
    case "replayed": return json({ message: chatMessageJSON(outcome.message, viewerId) }, 200);
    case "not_found": return json({ error: "profile not found" }, 404);
    case "self": return json({ error: "cannot message yourself" }, 422);
    case "not_mutual": return json({ error: "not mutual" }, 403);
    // Mutual, but no message came back: a send with the same clientId was stored at the same moment. A retry answers it.
    case "conflict": return json({ error: "try again" }, 409);
  }
}

/**
 * GET /v1/chats/{handle}/messages/{messageId}/audio: the audio of one voice message, for `viewerId`, one of the two people of
 * the conversation with the account `rawHandle` names (already URL-decoded). `rawMessageId` is the path segment as it came: a
 * UUID has nothing to decode, so anything that is not one is 400, and an id in capitals is looked up in lower case.
 *
 * Who may read is decided by the one lookup statement (`findChatAudio`), never here, and it answers two refusals only: no
 * account the viewer may see (no such account, or a block either way) is 404 `profile not found`, and no voice message of that
 * id in their conversation (another conversation's message, a text message, one that does not exist) is 404 `message not
 * found`. Neither is ever 403: that would tell a person who may not read a message that it exists. The key the statement
 * answers is read here and goes no further: it is in no answer, no header and no log line (an R2 error can quote it, so a
 * failing `get` logs one fixed line). The file is streamed as it is, with four headers; `Range` is ignored (the whole file,
 * 200), so `request` is not read, and the router sends `GET` here and nothing else (a `HEAD` is 405).
 */
export async function handleChatAudio(
  request: Request, env: Env, rawHandle: string, rawMessageId: string, viewerId: string,
): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  // The statement casts the id with `::uuid`, which Postgres refuses for anything that is not one: a 500 instead of this 400.
  if (!UUID_RE.test(rawMessageId)) return json({ error: "invalid message id" }, 400);
  const messageId = rawMessageId.toLowerCase();
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  if (!env.VIDEOS) return json({ error: "storage is not configured" }, 503);

  let outcome: ChatAudioOutcome;
  try {
    outcome = await findChatAudio(env.DATABASE_URL, { viewerId, handle, messageId });
  } catch (error) {
    logDatabaseFailure("audio", error);
    return json({ error: "failed to load audio" }, 500);
  }
  switch (outcome.status) {
    case "no_person": return json({ error: "profile not found" }, 404);
    case "no_message": return json({ error: "message not found" }, 404);
    case "ok": break;
  }

  let object: R2ObjectBody | null;
  try {
    object = await env.VIDEOS.get(outcome.audioKey);
  } catch {
    // Only a fixed line: an R2 error can quote the key.
    console.error("chats audio get failed");
    return json({ error: "failed to load audio" }, 500);
  }
  // A message whose object is gone (a half-finished deletion, an object removed by hand) has no audio to give, so it answers
  // as a message that does not exist.
  if (!object) return json({ error: "message not found" }, 404);
  return new Response(object.body, {
    status: 200,
    headers: {
      "content-type": "audio/mp4",
      "content-length": String(object.size),
      "cache-control": "private, no-store",
      "x-content-type-options": "nosniff",
    },
  });
}
