import { neon } from "@neondatabase/serverless";

/**
 * Whether `appleSub` is on the deny list (`banned_apple_subs`, spec section 3): an Apple user id that may not sign in. One
 * read-only statement, and a row means denied. The id is compared as it is, the way `upsertUserByAppleSub` finds the
 * account by it, so the list and the account always speak of the same id. A database error is thrown as it is and is never
 * read as "not denied": the caller answers a check that could not be made with an error of its own.
 */
export async function isAppleSubBanned(databaseUrl: string, appleSub: string): Promise<boolean> {
  const sql = neon(databaseUrl);
  const rows = (await sql`SELECT 1 FROM banned_apple_subs WHERE apple_sub = ${appleSub}`) as unknown[];
  return rows.length > 0;
}
