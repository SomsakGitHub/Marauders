// What every test file under test/chat shares: the ids, the Worker environment and the request and statement helpers
// of test/moderation/support.ts (the chat routes run the same hidden rule), plus the ids a message carries. Not a test
// file: scripts/test-chat.mjs bundles only *.test.ts.

export { ALICE, BOB, VIEWER, assertHiddenRule, blockRule, call, databaseError, env, folded, statement, tokenFor } from "../moderation/support";

/** The id the app made for a message; it has letters, so a test can send it in upper case. */
export const CLIENT_ID = "c1e7a5b0-0f3d-4c2a-9b8e-7d6c5b4a3f21";
/** The id the database gave a stored message. */
export const MESSAGE_ID = "d0000000-0000-4000-8000-0000000000d1";
