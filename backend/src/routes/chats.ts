import type { Env } from "../index";
import {
  CHAT_BODY_MAX_CHARS, CHAT_PAGE_DEFAULT, CHAT_PAGE_MAX, countUnreadChats, listChatInbox, listChatMessages, markChatRead,
  sendChatMessage, type ChatMessageRow,
} from "../db/chats";
import { readBoundedText, RequestTooLarge } from "../requestBody";
import { parseHandle } from "../validation";
import { normalizeCommentBody, normalizeCommentLanguage } from "./comments";

/** A message is at most 1,000 code points, about 12 KB of JSON even with every character escaped, so nothing near this is one. */
export const CHAT_REQUEST_MAX_BYTES = 32 * 1024;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

/** What `wrangler tail` shows of a failed statement: the SQLSTATE and the database's message, never the request. */
export function logDatabaseFailure(action: string, error: unknown): void {
  const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
  console.error(`chats ${action} failed`, typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
}

/**
 * A message as the app reads it. `clientId` is only on the viewer's own messages: the app matches it to the message it
 * is sending, and the other person's id for it is none of the viewer's business. `voice` is only on a voice message, and
 * holds its length: the audio is read from its own route, and a row has no key to put here (see `ChatMessageRow`). The
 * body of a voice message is its transcript, `""` when it is audio only.
 */
export function chatMessageJSON(row: ChatMessageRow, viewerId: string): {
  id: string; body: string; language: string | null; createdAt: string; fromViewer: boolean; clientId?: string;
  voice?: { durationMs: number };
} {
  const fromViewer = row.sender_user_id.toLowerCase() === viewerId.toLowerCase();
  return {
    id: row.id,
    body: row.body,
    language: row.language,
    createdAt: new Date(row.created_at).toISOString(),
    fromViewer,
    ...(fromViewer ? { clientId: row.client_id } : {}),
    // `!= null`: a text message has no length, and neither has a row from a source that predates the column.
    ...(row.audio_duration_ms != null ? { voice: { durationMs: row.audio_duration_ms } } : {}),
  };
}

/**
 * What a send that threw answers, for the text route and the voice route alike. The session token is checked without a
 * database lookup, so it can outlive its account; the other account can also be removed between the lookup and the insert.
 * Neither succeeds on a retry. Anything else is logged by its SQLSTATE and the database's message, never the request, and
 * answers a generic 500.
 */
export function chatSendFailure(error: unknown): Response {
  const { code, constraint } = (error ?? {}) as { code?: unknown; constraint?: unknown };
  if (code === "23503" && constraint === "chat_messages_sender_user_id_fkey") return json({ error: "account not found" }, 401);
  if (code === "23503" && (constraint === "chat_conversations_user_low_fkey" || constraint === "chat_conversations_user_high_fkey")) {
    return json({ error: "profile not found" }, 404);
  }
  logDatabaseFailure("send", error);
  return json({ error: "failed to send message" }, 500);
}

/**
 * POST /v1/chats/{handle}/messages: `{ body, language?, clientId }` from `viewerId` to the account `rawHandle` names (already
 * URL-decoded). A new message is 201, a repeat of a `clientId` the viewer already sent to this person is 200 with the
 * stored message; who may write is decided by the statement (`sendChatMessage`), never here.
 */
export async function handleChatSend(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  let payload: unknown;
  try { payload = JSON.parse(await readBoundedText(request, CHAT_REQUEST_MAX_BYTES)); }
  catch (error) { return error instanceof RequestTooLarge ? json({ error: "request too large" }, 413) : json({ error: "invalid JSON" }, 400); }
  if (typeof payload !== "object" || payload === null || Array.isArray(payload)) return json({ error: "invalid JSON" }, 400);
  const fields = payload as { body?: unknown; language?: unknown; clientId?: unknown };
  if (typeof fields.clientId !== "string" || !UUID_RE.test(fields.clientId)) return json({ error: "clientId must be a valid UUID" }, 400);
  const clientId = fields.clientId.toLowerCase();
  const body = normalizeCommentBody(fields.body, CHAT_BODY_MAX_CHARS);
  if (!body) return json({ error: `message must be 1 to ${CHAT_BODY_MAX_CHARS} characters` }, 422);
  const language = normalizeCommentLanguage(fields.language);
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const outcome = await sendChatMessage(env.DATABASE_URL, { viewerId, handle, body, language, clientId });
    switch (outcome.status) {
      case "sent": return json({ message: chatMessageJSON(outcome.message, viewerId) }, 201);
      case "replayed": return json({ message: chatMessageJSON(outcome.message, viewerId) }, 200);
      case "not_found": return json({ error: "profile not found" }, 404);
      case "self": return json({ error: "cannot message yourself" }, 422);
      case "not_mutual": return json({ error: "not mutual" }, 403);
      // Mutual, but no message came back: a send with the same clientId was stored at the same moment. A retry answers it.
      case "conflict": return json({ error: "try again" }, 409);
    }
  } catch (error) {
    return chatSendFailure(error);
  }
}

/**
 * GET /v1/chats: the viewer's conversations, newest first (at most 50, no cursor), each with the other person and its
 * last message, and `unreadCount` over every conversation the viewer may see, not only the 50 listed. The last message
 * carries no `clientId`: the inbox matches nothing the app is sending. It carries `voice` when it is a voice message,
 * with the transcript in `body` (`""` for audio only).
 */
export async function handleChatInbox(env: Env, viewerId: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const { rows, unreadCount } = await listChatInbox(env.DATABASE_URL, viewerId);
    const items = rows.map((row) => {
      // `voice` is undefined on a text message, and JSON.stringify leaves an undefined property out.
      const { id, body, language, createdAt, fromViewer, voice } = chatMessageJSON(row.message, viewerId);
      return { handle: row.handle, avatarURL: row.avatar_url, unread: row.unread, lastMessage: { id, body, language, createdAt, fromViewer, voice } };
    });
    return json({ items, unreadCount });
  } catch (error) {
    logDatabaseFailure("inbox", error);
    return json({ error: "failed to load chats" }, 500);
  }
}

/** GET /v1/chats/unread: `{ unreadCount }`, the number of conversations unread for the viewer. */
export async function handleChatUnread(env: Env, viewerId: string): Promise<Response> {
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    return json({ unreadCount: await countUnreadChats(env.DATABASE_URL, viewerId) });
  } catch (error) {
    logDatabaseFailure("unread", error);
    return json({ error: "failed to load unread count" }, 500);
  }
}

/** `limit` of a message page: absent is the default, anything but an integer from 1 to the most is null (a 400). */
function parsePageLimit(raw: string | null): number | null {
  if (raw === null || raw === "") return CHAT_PAGE_DEFAULT;
  if (!/^\d+$/.test(raw)) return null;
  const limit = Number.parseInt(raw, 10);
  return limit >= 1 && limit <= CHAT_PAGE_MAX ? limit : null;
}

/**
 * GET /v1/chats/{handle}/messages?limit=&before=|after=: `{ items, nextCursor, canSend }`, newest first. `before` (a message
 * id) pages back to older messages, `after` asks for newer ones; at most one of them. `nextCursor` is the id of the last
 * item when there are more, else null. `canSend` is whether the two follow each other now; the history is answered
 * either way. A person who does not exist or has a block with the viewer, either way, is 404 `profile not found`.
 */
export async function handleChatMessages(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  const params = new URL(request.url).searchParams;
  const limit = parsePageLimit(params.get("limit"));
  if (limit === null) return json({ error: `limit must be between 1 and ${CHAT_PAGE_MAX}` }, 400);
  const rawBefore = params.get("before");
  const rawAfter = params.get("after");
  if (rawBefore !== null && rawAfter !== null) return json({ error: "use before or after, not both" }, 400);
  for (const cursor of [rawBefore, rawAfter]) {
    if (cursor !== null && !UUID_RE.test(cursor)) return json({ error: "invalid cursor" }, 400);
  }
  const before = rawBefore?.toLowerCase() ?? null;
  const after = rawAfter?.toLowerCase() ?? null;
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const result = await listChatMessages(env.DATABASE_URL, { viewerId, handle, limit, before, after });
    if (result.status === "not_found") return json({ error: "profile not found" }, 404);
    const items = result.rows.slice(0, limit).map((row) => chatMessageJSON(row, viewerId));
    const nextCursor = result.rows.length > limit ? items[limit - 1].id : null;
    return json({ items, nextCursor, canSend: result.canSend });
  } catch (error) {
    logDatabaseFailure("messages", error);
    return json({ error: "failed to load messages" }, 500);
  }
}

/**
 * POST /v1/chats/{handle}/read with `{ throughMessageId }`: the viewer has seen the conversation up to that message. The
 * viewer's marker moves to it and never backward (`markChatRead`). A person who does not exist or has a block with the
 * viewer, either way, is 404 `profile not found`; a message that is not in this conversation is 404 `message not found`.
 */
export async function handleChatRead(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response> {
  let handle: string;
  try { handle = parseHandle(rawHandle); } catch { return json({ error: "invalid handle" }, 400); }
  let payload: unknown;
  try { payload = JSON.parse(await readBoundedText(request, CHAT_REQUEST_MAX_BYTES)); }
  catch (error) { return error instanceof RequestTooLarge ? json({ error: "request too large" }, 413) : json({ error: "invalid JSON" }, 400); }
  if (typeof payload !== "object" || payload === null || Array.isArray(payload)) return json({ error: "invalid JSON" }, 400);
  const { throughMessageId } = payload as { throughMessageId?: unknown };
  if (typeof throughMessageId !== "string" || !UUID_RE.test(throughMessageId)) {
    return json({ error: "throughMessageId must be a valid UUID" }, 400);
  }
  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  try {
    const outcome = await markChatRead(env.DATABASE_URL, { viewerId, handle, throughMessageId: throughMessageId.toLowerCase() });
    switch (outcome) {
      case "read": return json({ status: "read" });
      case "no_person": return json({ error: "profile not found" }, 404);
      case "no_message": return json({ error: "message not found" }, 404);
    }
  } catch (error) {
    logDatabaseFailure("read", error);
    return json({ error: "failed to mark read" }, 500);
  }
}
