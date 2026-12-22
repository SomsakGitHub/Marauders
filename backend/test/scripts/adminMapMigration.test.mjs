// Static checks of backend/sql/031_admin_map.sql: the admin flag, the yes to the admin view, and the log of every admin
// read. The file is read as text and split the way `npm run db:migrate` splits it (backend/scripts/lib/migrations.mjs),
// so these tests see what a run would send, and nothing here touches a database. The statements have their comments
// stripped, so a comment cannot satisfy a rule.
//
// Usage: npm run test:scripts

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";

import { statementsFromSql } from "../../scripts/lib/migrations.mjs";
import { BACKEND_DIR } from "../../scripts/lib/targets.mjs";

const MIGRATION = path.join(BACKEND_DIR, "sql", "031_admin_map.sql");

/** What a run sends: the statements of the file, comments gone, each run of whitespace folded into one space. */
function statements() {
  assert.ok(existsSync(MIGRATION), "backend/sql/031_admin_map.sql exists");
  return statementsFromSql(readFileSync(MIGRATION, "utf8")).map((statement) => statement.replace(/\s+/g, " "));
}

test("adds the two account columns and the read log in three statements", () => {
  const all = statements();

  assert.equal(all.length, 3);
  assert.equal(all[0], "ALTER TABLE app_users ADD COLUMN IF NOT EXISTS is_admin BOOLEAN NOT NULL DEFAULT false");
  assert.equal(all[1], "ALTER TABLE app_users ADD COLUMN IF NOT EXISTS admin_consent_at TIMESTAMPTZ");
  assert.ok(all[2].startsWith("CREATE TABLE IF NOT EXISTS admin_location_views ("), all[2]);
});

test("the log outlives the account it names", () => {
  assert.doesNotMatch(statements()[2], /\bREFERENCES\b/);
});

test("makes nobody an admin and records no yes", () => {
  for (const statement of statements()) assert.doesNotMatch(statement, /\b(UPDATE|INSERT)\b/);
});
