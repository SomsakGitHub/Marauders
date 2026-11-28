import { createReport, REPORT_REASONS, type ReportInput, type ReportKind } from "../db/reports";
import type { Env } from "../index";
import { readBoundedText, RequestTooLarge } from "../requestBody";
import { parseHandle, parseVideoId } from "../validation";

/** A note is at most 300 Unicode characters, counted as code points like Postgres's `char_length` (migration 024). */
export const REPORT_NOTE_MAX_CHARS = 300;
/** A report with its longest note is about 2 KB of JSON even with every character escaped, so nothing near this is one. */
export const REPORT_REQUEST_MAX_BYTES = 4 * 1024;

/** The C0 and C1 controls and DEL, except tab, the line breaks and U+0085: what `normalizeCommentBody` drops too. */
const CONTROL_CHARACTERS_RE = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u0084\u0086-\u009f]/g;
/** With the `u` flag a valid surrogate pair is one code point, so only an unpaired surrogate is left to match. */
const UNPAIRED_SURROGATE_RE = /[\ud800-\udfff]/u;

const KINDS: readonly ReportKind[] = ["clip", "comment", "user"];

/** What a target that is not there, or is hidden from the reporter by a block, answers: the 404 its own route gives. */
const NOT_FOUND: Record<ReportKind, string> = { clip: "video not found", comment: "comment not found", user: "profile not found" };
const OWN_TARGET: Record<ReportKind, string> = {
  clip: "cannot report your own clip",
  comment: "cannot report your own comment",
  user: "cannot report yourself",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });
}

/** What `wrangler tail` shows of a failed statement: the SQLSTATE and the database's message, never the request or its note. */
function logDatabaseFailure(error: unknown): void {
  const { code, message } = (error ?? {}) as { code?: unknown; message?: unknown };
  console.error("reports create failed", typeof code === "string" ? code : "no code", typeof message === "string" ? message : "no message");
}

/**
 * The note as stored: control characters dropped as a comment's are, then trimmed; absent, null or blank is no note.
 * Text that is not a string, or holds an unpaired surrogate, is a malformed request (400); more than 300 characters,
 * counted as code points, is a note too long (422).
 */
export function normalizeReportNote(raw: unknown): { note: string | null } | { error: 400 | 422 } {
  if (raw === undefined || raw === null) return { note: null };
  if (typeof raw !== "string") return { error: 400 };
  const note = raw.replace(CONTROL_CHARACTERS_RE, "").trim();
  if (UNPAIRED_SURROGATE_RE.test(note)) return { error: 400 };
  if (!note) return { note: null };
  return [...note].length > REPORT_NOTE_MAX_CHARS ? { error: 422 } : { note };
}

/** The target as the statement takes it: a lower-case clip or comment id, or a handle as `parseHandle` gives it. */
function parseTarget(kind: ReportKind, raw: unknown): string | null {
  try {
    if (kind === "user") return parseHandle(raw);
    return typeof raw === "string" ? parseVideoId(raw).toLowerCase() : null;
  } catch {
    return null;
  }
}

/**
 * POST /v1/reports: `reporterId` reports a clip, a comment or a person, and with `alsoBlock` blocks its owner account
 * in the same statement. 201 for a new report, 200 with the same body for a repeat. A repeat applies its `alsoBlock` only
 * when no block exists yet (the first report did not block); after a report that blocked, the target is hidden by that
 * block and the repeat answers 404, as any block makes its target unreportable.
 * Read in this order: the body, its JSON, the fields, the note, then the one statement.
 */
export async function handleReportCreate(request: Request, env: Env, reporterId: string): Promise<Response> {
  let payload: unknown;
  try { payload = JSON.parse(await readBoundedText(request, REPORT_REQUEST_MAX_BYTES)); }
  catch (error) { return error instanceof RequestTooLarge ? json({ error: "request too large" }, 413) : json({ error: "invalid JSON" }, 400); }
  if (typeof payload !== "object" || payload === null || Array.isArray(payload)) return json({ error: "invalid JSON" }, 400);
  const fields = payload as Record<string, unknown>;

  const kind = fields.kind;
  if (typeof kind !== "string" || !(KINDS as readonly string[]).includes(kind)) return json({ error: "invalid kind" }, 400);
  const reportKind = kind as ReportKind;
  const target = parseTarget(reportKind, fields.target);
  if (!target) return json({ error: "invalid target" }, 400);
  const reason = fields.reason;
  if (typeof reason !== "string" || !(REPORT_REASONS as readonly string[]).includes(reason)) return json({ error: "invalid reason" }, 400);
  // Absent is false; null and anything else that is not a boolean is a mistake.
  const alsoBlock = fields.alsoBlock === undefined ? false : fields.alsoBlock;
  if (typeof alsoBlock !== "boolean") return json({ error: "alsoBlock must be a boolean" }, 400);
  const normalized = normalizeReportNote(fields.note);
  if ("error" in normalized) {
    return normalized.error === 422
      ? json({ error: `note must be at most ${REPORT_NOTE_MAX_CHARS} characters` }, 422)
      : json({ error: "invalid note" }, 400);
  }

  if (!env.DATABASE_URL) return json({ error: "service configuration incomplete" }, 503);
  const input: ReportInput = {
    reporterId, kind: reportKind, target, reason: reason as ReportInput["reason"], note: normalized.note, alsoBlock,
  };
  try {
    const result = await createReport(env.DATABASE_URL, input);
    if (result.status === "not_found") return json({ error: NOT_FOUND[reportKind] }, 404);
    if (result.status === "own_target") return json({ error: OWN_TARGET[reportKind] }, 422);
    return json({ reported: true, blocked: result.blocked }, result.status === "created" ? 201 : 200);
  } catch (error) {
    const { code, constraint } = (error ?? {}) as { code?: unknown; constraint?: unknown };
    // The session token is checked without a database lookup, so it can outlive its account; the target, or the
    // account to block, can also be removed between the lookup and the insert. Neither succeeds on a retry.
    if (code === "23503" && (constraint === "reports_reporter_user_id_fkey" || constraint === "user_blocks_blocker_user_id_fkey")) {
      return json({ error: "account not found" }, 401);
    }
    if (code === "23503" && typeof constraint === "string" &&
      (/^reports_target_(video|comment|user)_id_fkey$/.test(constraint) || constraint === "user_blocks_blocked_user_id_fkey")) {
      return json({ error: NOT_FOUND[reportKind] }, 404);
    }
    logDatabaseFailure(error);
    return json({ error: "failed to save report" }, 500);
  }
}
