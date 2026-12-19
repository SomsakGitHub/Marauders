// Static checks of backend/sql/030_push_devices.sql: push_devices (the device tokens of the phones that may get a push)
// and follow_push_log (who was told about whom, kept so that one pair gets one push in 24 hours). The file is read as
// text and split the way `npm run db:migrate` splits it (backend/scripts/lib/migrations.mjs), so these tests see what a
// run would send, and nothing here touches a database. The statements have their comments stripped, so a comment cannot
// satisfy a rule.
//
// Usage: npm run test:scripts

import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";

import { statementsFromSql } from "../../scripts/lib/migrations.mjs";
import { BACKEND_DIR } from "../../scripts/lib/targets.mjs";

const MIGRATION = path.join(BACKEND_DIR, "sql", "030_push_devices.sql");

/** The text of the file, read by each test, so that while the file is missing every test fails with the same message. */
function migrationText() {
  assert.ok(existsSync(MIGRATION), "backend/sql/030_push_devices.sql exists");
  return readFileSync(MIGRATION, "utf8");
}

/** What a run sends: the statements of the file, comments gone, each run of whitespace folded into one space. */
function statements() {
  return statementsFromSql(migrationText()).map((statement) => statement.replace(/\s+/g, " "));
}

/** The one statement that creates `table`. */
function createTable(table) {
  const found = statements().filter((statement) => statement.startsWith(`CREATE TABLE IF NOT EXISTS ${table} (`));
  assert.equal(found.length, 1, `exactly one statement creates ${table}`);
  return found[0];
}

/**
 * The string literals and the `--` comments of a SQL text, found the way PostgreSQL reads it: a literal runs from a quote
 * to the next quote ('' inside it is an escaped quote), and a comment runs from `--` to the end of the line, but only
 * outside a literal. The runner is cruder: it cuts at every `;` and strips from every `--`, which is why neither may be
 * inside a literal, and why a `;` may not be in a comment either (the rest of that comment line would be left behind as
 * the start of the next statement). Only what these files use is understood: no dollar quoting, no E'' strings.
 */
function literalsAndComments(sql) {
  const literals = [];
  const comments = [];
  let at = 0;
  while (at < sql.length) {
    if (sql[at] === "'") {
      let literal = "";
      at += 1;
      for (;;) {
        assert.ok(at < sql.length, "every string literal is closed");
        if (sql[at] === "'") {
          if (sql[at + 1] !== "'") break;
          literal += "'";
          at += 2;
        } else {
          literal += sql[at];
          at += 1;
        }
      }
      literals.push(literal);
      at += 1;
    } else if (sql.startsWith("--", at)) {
      const newline = sql.indexOf("\n", at);
      const end = newline === -1 ? sql.length : newline;
      comments.push(sql.slice(at, end));
      at = end;
    } else {
      at += 1;
    }
  }
  return { literals, comments };
}

/**
 * The numbers inside every `{m}`, `{m,}` and `{m,n}` of a text, in order: `{32,400}` gives 32 and 400. PostgreSQL refuses a
 * regular expression whose repetition count is above 255 ("invalid repetition count(s)"), and it does so when a row is first
 * checked, not when the table is created, so a bound like that in a CHECK lets the migration apply cleanly and then fails
 * every insert. The read is deliberately crude: any `{`, digits and `}` count, in a string or in a comment.
 */
function repetitionCounts(text) {
  return [...text.matchAll(/\{(\d+)(?:,(\d*))?\}/g)]
    .flatMap((match) => [match[1], match[2]])
    .filter((digits) => digits !== undefined && digits !== "")
    .map(Number);
}

/** The largest repetition count in a PostgreSQL regular expression (documentation, "Regular Expression Details"). */
const MAX_REPETITION_COUNT = 255;

test("statementCountIsThree: the file is three statements, which is what migrations.test.mjs counts", () => {
  assert.equal(statements().length, 3);
});

test("everyCreateIsIfNotExists: two tables and one index, each IF NOT EXISTS, and nothing else, so the file can run twice", () => {
  const all = statements();
  const tables = all.filter((statement) => statement.startsWith("CREATE TABLE "));
  const indexes = all.filter((statement) => /^CREATE (UNIQUE )?INDEX /.test(statement));
  assert.equal(tables.length, 2, "two CREATE TABLE statements");
  assert.equal(indexes.length, 1, "one CREATE INDEX statement");
  assert.equal(tables.length + indexes.length, all.length, "no statement other than a CREATE TABLE or a CREATE INDEX");
  for (const statement of [...tables, ...indexes]) {
    assert.match(statement, /^CREATE (TABLE|(UNIQUE )?INDEX) IF NOT EXISTS /);
  }
});

test("everyKeyToAppUsersCascades: all three keys point at app_users and go with the account", () => {
  const sql = statements().join("\n");
  // Three keys and no fourth: push_devices.user_id and both columns of the log. A key to app_users that cascades is also
  // why account deletion needs no change: it deletes the app_users row, and these rows follow it.
  assert.equal(sql.match(/\bREFERENCES\b/g)?.length, 3, "three REFERENCES");
  assert.equal(sql.match(/\bREFERENCES app_users \(id\)/g)?.length, 3, "all three to app_users (id)");
  assert.equal(sql.match(/\bON DELETE CASCADE\b/g)?.length, 3, "all three ON DELETE CASCADE");
  // Each column by name. The look-behind keeps `user_id` from being found inside `follower_user_id`.
  for (const column of ["user_id", "follower_user_id", "followed_user_id"]) {
    assert.match(
      sql,
      new RegExp(`(?<![A-Za-z0-9_])${column} UUID NOT NULL REFERENCES app_users \\(id\\) ON DELETE CASCADE`),
      `${column} is a NOT NULL key to app_users that cascades`,
    );
  }
});

test("theTokenIsLowercaseHexOfThirtyTwoToFourHundred: the token is the key, and only that much lowercase hex gets in", () => {
  // 32 to 400 and not exactly 64: Apple does not promise a length, and the tokens of a simulator are longer than a phone's.
  // The length is a second condition of the one CHECK and not a bound in the pattern, because PostgreSQL refuses a repetition
  // count above 255 (see the guard at the end of this file). The two are joined by AND: with OR, a short token of hex or a
  // long one of anything would get in.
  const devices = createTable("push_devices");
  assert.ok(devices.includes("device_token ~ '^[0-9a-f]+$'"), "push_devices checks device_token ~ '^[0-9a-f]+$'");
  assert.ok(
    devices.includes("char_length(device_token) BETWEEN 32 AND 400"),
    "push_devices checks char_length(device_token) BETWEEN 32 AND 400",
  );
  assert.ok(
    devices.includes("CHECK (device_token ~ '^[0-9a-f]+$' AND char_length(device_token) BETWEEN 32 AND 400)"),
    "the two are one CHECK, joined by AND",
  );
});

test("theEnvironmentIsSandboxOrProduction: the environment names the Apple host, and no third value", () => {
  assert.ok(
    createTable("push_devices").includes("environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production'))"),
    "push_devices.environment is NOT NULL and IN ('sandbox', 'production')",
  );
});

test("theColumnsAreTheOnesTheWorkerNames: the two tables have the columns and keys that the later tasks read and write", () => {
  const devices = createTable("push_devices");
  for (const column of [
    "device_token TEXT PRIMARY KEY",
    "user_id UUID NOT NULL",
    "environment TEXT NOT NULL",
    "created_at TIMESTAMPTZ NOT NULL DEFAULT now()",
    "updated_at TIMESTAMPTZ NOT NULL DEFAULT now()",
  ]) {
    assert.ok(devices.includes(column), `push_devices has ${column}`);
  }
  const log = createTable("follow_push_log");
  for (const column of [
    "follower_user_id UUID NOT NULL",
    "followed_user_id UUID NOT NULL",
    "last_sent_at TIMESTAMPTZ NOT NULL DEFAULT now()",
    "PRIMARY KEY (follower_user_id, followed_user_id)",
  ]) {
    assert.ok(log.includes(column), `follow_push_log has ${column}`);
  }
});

test("theIndexServesTheNewestPhonesOfAnAccount: one index, on the account and then the newest update", () => {
  assert.ok(
    statements().includes("CREATE INDEX IF NOT EXISTS push_devices_user_idx ON push_devices (user_id, updated_at DESC)"),
    "the statements create push_devices_user_idx ON push_devices (user_id, updated_at DESC)",
  );
});

test("noStatementHasASemicolonOrDashesInAString: no string literal holds a character that the runner cuts at", () => {
  const { literals } = literalsAndComments(migrationText());
  // The token pattern and the two environments at least, so that this cannot pass by finding nothing.
  assert.ok(literals.length >= 3, `the scan found ${literals.length} string literals`);
  for (const literal of ["sandbox", "production"]) {
    assert.ok(literals.includes(literal), `the scan found the literal '${literal}'`);
  }
  for (const literal of literals) {
    assert.ok(!literal.includes(";"), `the literal '${literal}' holds a semicolon`);
    assert.ok(!literal.includes("--"), `the literal '${literal}' holds two dashes`);
  }
});

test("noCommentHasASemicolon: a semicolon in a comment would cut a statement in two", () => {
  const text = migrationText();
  // The header comment is where the prose is, and so where a semicolon is likely: a file that opens with SQL has none.
  assert.ok(text.startsWith("--"), "the file opens with a comment that says what the tables are for");
  const { comments } = literalsAndComments(text);
  for (const comment of comments) {
    assert.ok(!comment.includes(";"), `the comment '${comment}' holds a semicolon`);
  }
});

test("the scan that the two tests above rely on finds a literal and a comment where it should, and not where it should not", () => {
  const found = literalsAndComments(
    "INSERT INTO t VALUES ('a;b', 'c--d', 'it''s') -- one; two\nSELECT 1; -- it's 'not a literal'\n",
  );
  assert.deepEqual(found.literals, ["a;b", "c--d", "it's"]);
  assert.deepEqual(found.comments, ["-- one; two", "-- it's 'not a literal'"]);
  assert.deepEqual(literalsAndComments("SELECT 1"), { literals: [], comments: [] });
});

test("noRegexRepetitionCountIsAboveTwoHundredFiftyFive: PostgreSQL fails every insert, not the CREATE TABLE, over a bound above 255", () => {
  // The scan first, on samples, so that a broken scan fails here and not silently on the file: the bound that broke the
  // first token check, the three forms, the edge (255 is fine and 256 is not), and text that holds no bound at all.
  assert.deepEqual(repetitionCounts("device_token ~ '^[0-9a-f]{32,400}$'"), [32, 400]);
  assert.deepEqual(repetitionCounts("a{3} b{2,} c{1,255} d{0,256}"), [3, 2, 1, 255, 0, 256]);
  assert.deepEqual(repetitionCounts("VALUES ('{', '}'), a{x}, {,5}, {}"), []);
  // Then the whole text of the file, comments included: a bad bound written in a comment is the one that gets pasted into
  // the next migration.
  const tooBig = repetitionCounts(migrationText()).filter((count) => count > MAX_REPETITION_COUNT);
  assert.deepEqual(tooBig, [], `a repetition count above ${MAX_REPETITION_COUNT} is in the file`);
});
