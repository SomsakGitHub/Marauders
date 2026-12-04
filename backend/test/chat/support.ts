// What every test file under test/chat shares: the ids, the Worker environment and the request and statement helpers
// of test/moderation/support.ts (the chat routes run the same hidden rule), plus the ids a message carries and what the
// voice routes need (a bucket in the environment, a form with an m4a file). Not a test file: scripts/test-chat.mjs
// bundles only *.test.ts.

import worker, { type Env } from "../../src/index";
import type { FakeBucket } from "../fakes/bucket";
import { env } from "../moderation/support";

export { ALICE, BOB, VIEWER, assertHiddenRule, blockRule, call, databaseError, env, folded, statement, tokenFor } from "../moderation/support";

/** The id the app made for a message; it has letters, so a test can send it in upper case. */
export const CLIENT_ID = "c1e7a5b0-0f3d-4c2a-9b8e-7d6c5b4a3f21";
/** The id the database gave a stored message. */
export const MESSAGE_ID = "d0000000-0000-4000-8000-0000000000d1";

/** The shared environment with `bucket` as the Worker's R2 bucket. */
export function voiceEnv(bucket: FakeBucket): Env {
  return { ...env, VIDEOS: bucket as unknown as R2Bucket } as Env;
}

/** A file that passes for an m4a: `size` bytes whose bytes 4 to 7 read `ftyp`, the box every MP4 container starts with. */
export function m4a(size = 2048): Uint8Array {
  const bytes = new Uint8Array(size);
  bytes.set(new TextEncoder().encode("ftypM4A ").subarray(0, Math.max(0, size - 4)), 4);
  return bytes;
}

/**
 * The multipart form the app sends to a voice route. Every field has a valid default; a test passes the one it breaks.
 * `file: null` leaves the file out, and a field that is left out of the form is deleted from it (`form.delete`).
 */
export function voiceForm(
  fields: Partial<{ file: Blob | null; clientId: string; durationMs: string; body: string; language: string }> = {},
): FormData {
  const form = new FormData();
  const file = fields.file === undefined ? new File([m4a()], "voice.m4a", { type: "audio/mp4" }) : fields.file;
  if (file !== null) form.set("file", file);
  form.set("clientId", fields.clientId ?? CLIENT_ID);
  form.set("durationMs", fields.durationMs ?? "12000");
  form.set("body", fields.body ?? "ไปเจอกันที่ร้านกาแฟตอนสิบโมงนะ");
  form.set("language", fields.language ?? "th");
  return form;
}

/**
 * One POST through the real router with `bucket` bound as the R2 bucket. A `FormData` is sent as multipart, with the boundary
 * the request makes; a string is sent as it is (a test sets its `content-type` through `headers`, or gets text/plain).
 */
export function callVoice(
  path: string,
  token: string | null,
  form: FormData | string,
  bucket: FakeBucket,
  headers: Record<string, string> = {},
): Promise<Response> {
  return worker.fetch(new Request(`https://api.test${path}`, {
    method: "POST",
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
    body: form,
  }), voiceEnv(bucket));
}
