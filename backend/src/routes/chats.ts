import type { Env } from "../index";
import { CHAT_BODY_MAX_CHARS, sendChatMessage, type ChatMessageRow } from "../db/chats";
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
function logDatabaseFailure(action: string, error: unknown): void {
  const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
  console.error(`chats ${action} failed`, typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
}

/**
 * A message as the app reads it. `clientId` is only on the viewer's own messages: the app matches it to the message it
 * is sending, and the other person's id for it is none of the viewer's business.
 */
export function chatMessageJSON(row: ChatMessageRow, viewerId: string): {
  id: string; body: string; language: string | null; createdAt: string; fromViewer: boolean; clientId?: string;
} {
  const fromViewer = row.sender_user_id.toLowerCase() === viewerId.toLowerCase();
  return {
    id: row.id,
    body: row.body,
    language: row.language,
    createdAt: new Date(row.created_at).toISOString(),
    fromViewer,
    ...(fromViewer ? { clientId: row.client_id } : {}),
  };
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
    const { code, constraint } = (error ?? {}) as { code?: unknown; constraint?: unknown };
    // The session token is checked without a database lookup, so it can outlive its account; the other account can also
    // be removed between the lookup and the insert. Neither succeeds on a retry.
    if (code === "23503" && constraint === "chat_messages_sender_user_id_fkey") return json({ error: "account not found" }, 401);
    if (code === "23503" && (constraint === "chat_conversations_user_low_fkey" || constraint === "chat_conversations_user_high_fkey")) {
      return json({ error: "profile not found" }, 404);
    }
    logDatabaseFailure("send", error);
    return json({ error: "failed to send message" }, 500);
  }
}
