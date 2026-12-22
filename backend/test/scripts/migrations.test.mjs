// Tests of backend/scripts/lib/migrations.mjs (tracked migrations) and of the db:migrate CLI's refusals.
// A fake `query` records every call, so no test touches a database or the network.
//
// Usage: npm run test:scripts

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";

import {
  NEVER_MIGRATED,
  listMigrationFiles,
  planMigrations,
  runMigrations,
  statementsFromSql,
} from "../../scripts/lib/migrations.mjs";
import { BACKEND_DIR, UsageError } from "../../scripts/lib/targets.mjs";

const SQL_DIR = path.join(BACKEND_DIR, "sql");

const REAL_NAMES = [
  "001_schema.sql",
  "002_seed.sql",
  "003_remove_google_seeds.sql",
  "005_feed_video_coordinates.sql",
  "006_app_users_and_ownership.sql",
  "007_app_users_country.sql",
  "008_app_users_country_index.sql",
  "009_app_users_location.sql",
  "010_rate_limit_counters.sql",
  "011_app_users_handle.sql",
  "012_backfill_feed_author_handle.sql",
  "013_drop_music_title.sql",
  "014_app_users_avatar.sql",
  "015_video_audio_assessment.sql",
  "016_dubbed_audio_reports.sql",
  "017_comments.sql",
  "018_video_likes.sql",
  "019_user_follows.sql",
  "020_location_sharing.sql",
  "021_background_location_consent.sql",
  "022_refresh_tokens.sql",
  "023_feed_video_upload_key.sql",
  "024_reports_blocks_bans.sql",
  "025_chat.sql",
  "026_chat_voice.sql",
  "027_app_users_ready_for_sex.sql",
  "028_feed_video_photo_urls.sql",
  "029_app_users_sex.sql",
  "030_push_devices.sql",
  "031_admin_map.sql",
];

// Statements per real file: 001 to 023 measured on 2026-11-19 with the inline algorithm of the old migrate.mjs,
// 024, 025, 026, 027, 028, 029, 030 and 031 counted when they were added.
const REAL_STATEMENT_COUNTS = [3, 0, 1, 6, 4, 3, 1, 5, 2, 6, 1, 1, 3, 1, 1, 2, 2, 2, 1, 2, 3, 2, 8, 5, 5, 1, 3, 3, 3, 3];

const sha = (text) => createHash("sha256").update(text).digest("hex");

function file(name, text) {
  return { name, sha256: sha(text), text };
}

const FILE_A = file("001_a.sql", "CREATE TABLE a (id int);\nCREATE INDEX a_i ON a (id); -- trailing comment\n");
const FILE_B = file("002_b.sql", "ALTER TABLE a ADD COLUMN b int;\nALTER TABLE a ADD COLUMN fail_me int;\n");
const FILE_C = file("003_c.sql", "CREATE TABLE c (id int);\n");
const FILES = [FILE_A, FILE_B, FILE_C];

/** A database that remembers what a migration run did. `calls` lists every query in the order it was sent. */
function fakeDatabase({ hasTable = true, recorded = [], failOn } = {}) {
  const state = { hasTable, recorded: recorded.map((row) => ({ ...row })) };
  const calls = [];
  async function query(text, values) {
    calls.push({ text, values });
    if (/^\s*CREATE TABLE IF NOT EXISTS schema_migrations/i.test(text)) {
      state.hasTable = true;
      return { rows: [] };
    }
    if (/to_regclass/i.test(text)) {
      return { rows: [{ found: state.hasTable ? "schema_migrations" : null }] };
    }
    if (/^\s*SELECT name, sha256 FROM schema_migrations/i.test(text)) {
      if (!state.hasTable) {
        throw new Error('relation "schema_migrations" does not exist');
      }
      return { rows: state.recorded.map((row) => ({ ...row })) };
    }
    if (/^\s*INSERT INTO schema_migrations/i.test(text)) {
      const [name, sha256] = values;
      const existing = state.recorded.find((row) => row.name === name);
      if (existing) {
        existing.sha256 = sha256;
      } else {
        state.recorded.push({ name, sha256 });
      }
      return { rows: [] };
    }
    if (failOn?.(text)) {
      throw new Error("boom");
    }
    return { rows: [] };
  }
  return { query, calls, state };
}

/** What a run did, in order: `create-table`, `read`, `sql: <statement>` and `record <name>`. */
function describeCalls(calls) {
  return calls.map(({ text, values }) => {
    if (/^\s*CREATE TABLE IF NOT EXISTS schema_migrations/i.test(text)) return "create-table";
    if (/^\s*INSERT INTO schema_migrations/i.test(text)) return `record ${values[0]}`;
    if (/^\s*SELECT/i.test(text)) return "read";
    return `sql: ${text}`;
  });
}

function recordedLike(files) {
  return files.map(({ name, sha256 }) => ({ name, sha256 }));
}

test("lists the 30 real files in numeric order and never 004", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  assert.deepEqual(files.map((entry) => entry.name), REAL_NAMES);
  assert.deepEqual(NEVER_MIGRATED, ["004_purge_feed_videos.sql"]);
});

test("listMigrationFiles skips files that are not migrations and orders by number", async (t) => {
  const dir = mkdtempSync(path.join(tmpdir(), "migrations-test-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  for (const name of ["010_b.sql", "002_a.sql", "004_purge_feed_videos.sql", "notes.txt", "02_short.sql", "003_c.sql.bak"]) {
    writeFileSync(path.join(dir, name), "SELECT 1;");
  }
  mkdirSync(path.join(dir, "011_folder.sql"));
  const files = await listMigrationFiles(dir);
  assert.deepEqual(files.map((entry) => entry.name), ["002_a.sql", "010_b.sql"]);
});

test("splits statements as the old script did", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const statementsPerFile = files.map((entry) => statementsFromSql(entry.text));
  assert.deepEqual(statementsPerFile.map((statements) => statements.length), REAL_STATEMENT_COUNTS);
  assert.equal(statementsPerFile.flat().length, 83);
  for (const statement of statementsPerFile.flat()) {
    assert.ok(!statement.includes("--"), "comments are stripped");
    assert.equal(statement, statement.trim());
    assert.ok(statement.length > 0);
  }
});

test("024 is eight idempotent statements", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "024_reports_blocks_bans.sql");
  assert.ok(entry, "024_reports_blocks_bans.sql exists");
  const statements = statementsFromSql(entry.text);
  assert.equal(statements.length, 8);
  assert.equal(statements.filter((statement) => statement.startsWith("CREATE TABLE ")).length, 3);
  assert.equal(statements.filter((statement) => /^CREATE (UNIQUE )?INDEX /.test(statement)).length, 5);
  for (const statement of statements) {
    assert.match(statement, /\bIF NOT EXISTS\b/);
  }
});

test("025 is five idempotent statements", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "025_chat.sql");
  assert.ok(entry, "025_chat.sql exists");
  const statements = statementsFromSql(entry.text);
  assert.equal(statements.length, 5);
  assert.equal(statements.filter((statement) => statement.startsWith("CREATE TABLE ")).length, 2);
  assert.equal(statements.filter((statement) => /^CREATE (UNIQUE )?INDEX /.test(statement)).length, 3);
  for (const statement of statements) {
    assert.match(statement, /\bIF NOT EXISTS\b/);
  }

  // The rules that Tasks 3 and 4 rely on, read from the statements so that a comment cannot satisfy them.
  const sql = statements.join("\n");
  // RF 1: the length is counted in Unicode code points (char_length), as the Worker and the app count it.
  for (const rule of ["user_low < user_high", "char_length(body) BETWEEN 1 AND 1000"]) {
    assert.ok(sql.includes(rule), `${rule} is in the statements`);
  }
  assert.equal(sql.match(/ON DELETE CASCADE/g)?.length, 4);
  // Four keys and no fifth: every key goes with the account or the conversation it points at.
  assert.equal(sql.match(/\bREFERENCES\b/g)?.length, 4);
  // Inline REFERENCES, so that Postgres names the keys chat_conversations_user_low_fkey and so on, each to its table.
  for (const [column, table] of [
    ["user_low", "app_users"],
    ["user_high", "app_users"],
    ["conversation_id", "chat_conversations"],
    ["sender_user_id", "app_users"],
  ]) {
    assert.match(sql, new RegExp(`\\b${column} UUID NOT NULL REFERENCES ${table} \\(id\\) ON DELETE CASCADE`));
  }
  // A send that is repeated is found by its client id, so every message has one.
  assert.match(sql, /\bclient_id UUID NOT NULL,/);
  // The three indexes, each with exactly these columns in this order.
  for (const index of [
    "chat_conversations_low_last_idx ON chat_conversations (user_low, last_message_at DESC)",
    "chat_conversations_high_last_idx ON chat_conversations (user_high, last_message_at DESC)",
    "chat_messages_conversation_created_idx ON chat_messages (conversation_id, created_at DESC, id DESC)",
  ]) {
    assert.ok(
      statements.includes(`CREATE INDEX IF NOT EXISTS ${index}`),
      `the statements create the index ${index}`,
    );
  }
  for (const rule of [
    "UNIQUE (user_low, user_high)",
    "last_sender_user_id IN (user_low, user_high)",
    "UNIQUE (conversation_id, sender_user_id, client_id)",
  ]) {
    assert.ok(sql.includes(rule), `${rule} is in the statements`);
  }
});

test("026 is the five statements of the spec, in order, and never drops a table or a column", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "026_chat_voice.sql");
  assert.ok(entry, "026_chat_voice.sql exists");
  const names = files.map((candidate) => candidate.name);
  assert.equal(names.indexOf(entry.name), names.indexOf("025_chat.sql") + 1, "026 comes right after 025");

  // The block of the spec's "Data (migration 026)", as exact strings (the CHECK's lines after the first start with four
  // spaces, one and five). The order is what lets the file run twice: the two columns are added IF NOT EXISTS, and each
  // check is dropped IF EXISTS before the content check is added, which also removes the check that 025 made inline
  // on `body` (Postgres's default name chat_messages_body_check, to be confirmed by the PGlite run before production).
  // The voice branch writes `audio_duration_ms IS NOT NULL` out: a CHECK accepts a NULL result, and BETWEEN on a
  // missing length is NULL, so without it a row with a key and no length would get through.
  assert.deepEqual(statementsFromSql(entry.text), [
    "ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_key TEXT",
    "ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_duration_ms INTEGER",
    "ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_body_check",
    "ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_content_check",
    [
      "ALTER TABLE chat_messages ADD CONSTRAINT chat_messages_content_check CHECK (",
      "    (audio_key IS NULL AND audio_duration_ms IS NULL AND char_length(body) BETWEEN 1 AND 1000)",
      " OR (audio_key IS NOT NULL AND audio_duration_ms IS NOT NULL",
      "     AND audio_duration_ms BETWEEN 1 AND 60000 AND char_length(body) BETWEEN 0 AND 3000))",
    ].join("\n"),
  ]);

  // Additive: the only drops are the two constraints above, and no row is deleted or updated. Read from the whole
  // file, comments included, so that none of these words appears in it at all.
  assert.doesNotMatch(entry.text, /\b(DROP\s+TABLE|DROP\s+COLUMN|DELETE|UPDATE)\b/i);
});

test("027 is the one statement that adds the ready-for-sex status, and never drops anything", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "027_app_users_ready_for_sex.sql");
  assert.ok(entry, "027_app_users_ready_for_sex.sql exists");
  const names = files.map((candidate) => candidate.name);
  assert.equal(names.indexOf(entry.name), names.indexOf("026_chat_voice.sql") + 1, "027 comes right after 026");

  // The status is off for every account until its owner turns it on, so the column is NOT NULL with a default of
  // false: an account that already exists reads as off, and the Worker never has to tell "never chose" from "chose
  // off". The file runs twice without harm because the column is added IF NOT EXISTS.
  assert.deepEqual(statementsFromSql(entry.text), [
    "ALTER TABLE app_users ADD COLUMN IF NOT EXISTS ready_for_sex BOOLEAN NOT NULL DEFAULT false",
  ]);

  // Additive: nothing is dropped, deleted or changed in a row. Read from the whole file, comments included, so that
  // none of these words appears in it at all.
  assert.doesNotMatch(entry.text, /\b(DROP|DELETE|UPDATE|TRUNCATE)\b/i);
});

test("028 adds the photo list and its check, and can run twice", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "028_feed_video_photo_urls.sql");
  assert.ok(entry, "028_feed_video_photo_urls.sql exists");
  const names = files.map((candidate) => candidate.name);
  assert.equal(names.indexOf(entry.name), names.indexOf("027_app_users_ready_for_sex.sql") + 1, "028 comes right after 027");

  // NULL for a clip, otherwise a JSON array of 1 to 10 URLs. The check is a CASE so that no order of evaluation can ask for
  // the length of a value that is not an array, and a JSON null is refused (a clip stores SQL NULL). The order is what lets
  // the file run twice: the column is added IF NOT EXISTS, and the check is dropped IF EXISTS before it is added.
  assert.deepEqual(statementsFromSql(entry.text), [
    "ALTER TABLE feed_videos ADD COLUMN IF NOT EXISTS photo_urls JSONB",
    "ALTER TABLE feed_videos DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check",
    "ALTER TABLE feed_videos ADD CONSTRAINT feed_videos_photo_urls_check CHECK (CASE WHEN photo_urls IS NULL THEN true WHEN jsonb_typeof(photo_urls) = 'array' THEN jsonb_array_length(photo_urls) BETWEEN 1 AND 10 ELSE false END)",
  ]);

  // Additive: the one thing dropped is the file's own check, and no row is deleted or changed. Read from the whole file,
  // comments included.
  assert.doesNotMatch(
    entry.text.replace("DROP CONSTRAINT IF EXISTS feed_videos_photo_urls_check", ""),
    /\b(DROP|DELETE|UPDATE|TRUNCATE)\b/i,
  );
});

test("029 adds the nullable sex column and its check, and can run twice", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  const entry = files.find((candidate) => candidate.name === "029_app_users_sex.sql");
  assert.ok(entry, "029_app_users_sex.sql exists");
  const names = files.map((candidate) => candidate.name);
  assert.equal(names.indexOf(entry.name), names.indexOf("028_feed_video_photo_urls.sql") + 1, "029 comes right after 028");

  // Plain TEXT, nullable with no default, so every account that exists reads as having none and nobody has one until they
  // pick it: a NOT NULL or a DEFAULT would change the first statement. The check lets NULL through and holds exactly the
  // three codes the Worker takes. The order is what lets the file run twice: the column is added IF NOT EXISTS, and the
  // check is dropped IF EXISTS before it is added.
  assert.deepEqual(statementsFromSql(entry.text), [
    "ALTER TABLE app_users ADD COLUMN IF NOT EXISTS sex TEXT",
    "ALTER TABLE app_users DROP CONSTRAINT IF EXISTS app_users_sex_check",
    "ALTER TABLE app_users ADD CONSTRAINT app_users_sex_check CHECK (sex IS NULL OR sex IN ('male', 'female', 'other'))",
  ]);

  // Additive: the one thing dropped is the file's own check, and no row is deleted or changed. Read from the whole file,
  // comments included.
  assert.doesNotMatch(
    entry.text.replace("DROP CONSTRAINT IF EXISTS app_users_sex_check", ""),
    /\b(DROP|DELETE|UPDATE|TRUNCATE)\b/i,
  );
});

test("statementsFromSql drops comments, blank pieces and surrounding whitespace", () => {
  assert.deepEqual(statementsFromSql("-- only a comment\n"), []);
  assert.deepEqual(statementsFromSql("SELECT 1; -- one\n\n  SELECT 2 ;;\n"), ["SELECT 1", "SELECT 2"]);
});

test("sha256 is the hex digest of the file text", async () => {
  const files = await listMigrationFiles(SQL_DIR);
  for (const entry of files) {
    assert.match(entry.sha256, /^[0-9a-f]{64}$/);
    assert.equal(entry.sha256, sha(entry.text));
  }
  const again = await listMigrationFiles(SQL_DIR);
  assert.deepEqual(again.map((entry) => entry.sha256), files.map((entry) => entry.sha256));
});

test("plans pending, changed, unknown and out-of-order files", () => {
  const local = [
    { name: "001_a.sql", sha256: "h1" },
    { name: "002_b.sql", sha256: "h2" },
    { name: "003_c.sql", sha256: "h3" },
  ];
  assert.deepEqual(
    planMigrations(local, [
      { name: "001_a.sql", sha256: "h1" },
      { name: "003_c.sql", sha256: "h3" },
    ]),
    { pending: ["002_b.sql"], changed: [], unknown: [], outOfOrder: ["002_b.sql"] },
  );
  assert.deepEqual(
    planMigrations(local, [
      { name: "001_a.sql", sha256: "edited" },
      { name: "002_b.sql", sha256: "h2" },
      { name: "003_c.sql", sha256: "h3" },
      { name: "009_gone.sql", sha256: "h9" },
    ]),
    { pending: [], changed: ["001_a.sql"], unknown: ["009_gone.sql"], outOfOrder: [] },
  );
  assert.deepEqual(planMigrations(local, []), {
    pending: ["001_a.sql", "002_b.sql", "003_c.sql"],
    changed: [],
    unknown: [],
    outOfOrder: [],
  });
  assert.deepEqual(planMigrations([], []), { pending: [], changed: [], unknown: [], outOfOrder: [] });
});

test("a fresh database creates the table, applies every file in order and records each one after its statements", async () => {
  const database = fakeDatabase({ hasTable: false });
  const ok = [FILE_A, FILE_C];
  const result = await runMigrations({ query: database.query, files: ok, dryRun: false, acceptChanged: [], log: () => {} });
  const steps = describeCalls(database.calls);
  assert.equal(steps[0], "create-table");
  assert.deepEqual(steps.filter((step) => step !== "read"), [
    "create-table",
    "sql: CREATE TABLE a (id int)",
    "sql: CREATE INDEX a_i ON a (id)",
    "record 001_a.sql",
    "sql: CREATE TABLE c (id int)",
    "record 003_c.sql",
  ]);
  assert.deepEqual(result, { applied: ["001_a.sql", "003_c.sql"], pending: [] });
  assert.deepEqual(database.state.recorded, [
    { name: "001_a.sql", sha256: FILE_A.sha256 },
    { name: "003_c.sql", sha256: FILE_C.sha256 },
  ]);
  const create = database.calls[0].text;
  assert.match(create, /name text PRIMARY KEY/i);
  assert.match(create, /sha256 text NOT NULL/i);
  assert.match(create, /applied_at timestamptz NOT NULL DEFAULT now\(\)/i);
  const insert = database.calls.find((call) => /^\s*INSERT INTO schema_migrations/i.test(call.text)).text;
  assert.match(insert, /ON CONFLICT \(name\) DO UPDATE SET sha256 = EXCLUDED\.sha256, applied_at = now\(\)/i);
});

test("a failure inside a file leaves that file unrecorded and stops", async () => {
  const database = fakeDatabase({ hasTable: false, failOn: (text) => text.includes("fail_me") });
  await assert.rejects(
    runMigrations({ query: database.query, files: FILES, dryRun: false, acceptChanged: [], log: () => {} }),
    (error) => error.message.includes("002_b.sql") && error.message.includes("statement 2"),
  );
  assert.deepEqual(database.state.recorded.map((row) => row.name), ["001_a.sql"]);
  const steps = describeCalls(database.calls);
  assert.ok(!steps.some((step) => step.includes("CREATE TABLE c")), "the next file never ran");
  assert.ok(!steps.includes("record 002_b.sql"));
});

test("a second run applies nothing", async () => {
  const database = fakeDatabase({ recorded: recordedLike(FILES) });
  const result = await runMigrations({ query: database.query, files: FILES, dryRun: false, acceptChanged: [], log: () => {} });
  assert.deepEqual(result, { applied: [], pending: [] });
  assert.deepEqual(describeCalls(database.calls).filter((step) => step !== "read"), ["create-table"]);
});

test("a changed file stops the run unless accepted", async () => {
  const edited = { ...FILE_A, sha256: "sha-of-the-version-that-was-applied" };
  const recorded = recordedLike([edited, FILE_B, FILE_C]);

  const stopped = fakeDatabase({ recorded });
  await assert.rejects(
    runMigrations({ query: stopped.query, files: FILES, dryRun: false, acceptChanged: [], log: () => {} }),
    (error) => error instanceof UsageError && error.message.includes("001_a.sql") && error.message.includes("--accept-changed 001_a.sql"),
  );
  assert.deepEqual(describeCalls(stopped.calls).filter((step) => step.startsWith("sql:") || step.startsWith("record")), []);

  const dry = fakeDatabase({ recorded });
  await assert.rejects(
    runMigrations({ query: dry.query, files: FILES, dryRun: true, acceptChanged: [], log: () => {} }),
    (error) => error instanceof UsageError && error.message.includes("--accept-changed 001_a.sql"),
  );

  const accepted = fakeDatabase({ recorded });
  const result = await runMigrations({
    query: accepted.query,
    files: FILES,
    dryRun: false,
    acceptChanged: ["001_a.sql"],
    log: () => {},
  });
  assert.deepEqual(result, { applied: ["001_a.sql"], pending: [] });
  assert.deepEqual(describeCalls(accepted.calls).filter((step) => step !== "read" && step !== "create-table"), [
    "sql: CREATE TABLE a (id int)",
    "sql: CREATE INDEX a_i ON a (id)",
    "record 001_a.sql",
  ]);
  assert.equal(accepted.state.recorded.find((row) => row.name === "001_a.sql").sha256, FILE_A.sha256);
});

test("a dry run writes nothing", async () => {
  const noTable = fakeDatabase({ hasTable: false });
  const lines = [];
  const result = await runMigrations({ query: noTable.query, files: FILES, dryRun: true, acceptChanged: [], log: (line) => lines.push(line) });
  assert.deepEqual(result, { applied: [], pending: ["001_a.sql", "002_b.sql", "003_c.sql"] });
  assert.ok(noTable.calls.length > 0);
  for (const call of noTable.calls) {
    assert.match(call.text, /^\s*SELECT/i, "a dry run only reads");
  }
  assert.equal(noTable.state.hasTable, false, "the tracking table was not created");
  assert.ok(lines.some((line) => line.includes("001_a.sql")), "the plan is printed");

  const upToDate = fakeDatabase({ recorded: recordedLike(FILES) });
  assert.deepEqual(
    await runMigrations({ query: upToDate.query, files: FILES, dryRun: true, acceptChanged: [], log: () => {} }),
    { applied: [], pending: [] },
  );
  for (const call of upToDate.calls) {
    assert.match(call.text, /^\s*SELECT/i);
  }
});

test("the first run says that nothing is recorded and that the files are re-runnable", async () => {
  const lines = [];
  const database = fakeDatabase({ hasTable: false });
  await runMigrations({ query: database.query, files: [FILE_A], dryRun: true, acceptChanged: [], log: (line) => lines.push(line) });
  const text = lines.join("\n");
  assert.match(text, /re-runnable/);
  assert.match(text, /nothing is recorded/i);
});

test("recorded names with no local file are logged, not fatal", async () => {
  const lines = [];
  const database = fakeDatabase({ recorded: [...recordedLike(FILES), { name: "099_gone.sql", sha256: "x" }] });
  const result = await runMigrations({
    query: database.query,
    files: FILES,
    dryRun: false,
    acceptChanged: [],
    log: (line) => lines.push(line),
  });
  assert.deepEqual(result, { applied: [], pending: [] });
  assert.ok(lines.some((line) => line.includes("099_gone.sql")));
});

test("a file numbered below an applied one is applied and called out of order", async () => {
  const lines = [];
  const database = fakeDatabase({ recorded: recordedLike([FILE_A, FILE_C]) });
  const result = await runMigrations({
    query: database.query,
    files: [FILE_A, { ...FILE_B, text: "ALTER TABLE a ADD COLUMN b int;\n", sha256: sha("ALTER TABLE a ADD COLUMN b int;\n") }, FILE_C],
    dryRun: false,
    acceptChanged: [],
    log: (line) => lines.push(line),
  });
  assert.deepEqual(result.applied, ["002_b.sql"]);
  assert.ok(lines.some((line) => line.includes("002_b.sql") && /out of order/i.test(line)));
});

test("the db:migrate CLI refuses a missing or unknown target before it reads any vars file", () => {
  const script = path.join(BACKEND_DIR, "scripts", "migrate.mjs");
  const cases = [
    { args: [], expect: "--env" },
    { args: ["--env", "qa"], expect: "qa" },
    { args: ["--env", "staging", "--nope"], expect: "nope" },
    { args: ["--env", "staging", "extra"], expect: "extra" },
  ];
  for (const { args, expect } of cases) {
    const run = spawnSync(process.execPath, [script, ...args], { encoding: "utf8", timeout: 20000 });
    assert.equal(run.status, 2, `${args.join(" ")} -> ${run.stderr}`);
    assert.ok(run.stderr.startsWith("error: "), run.stderr);
    assert.ok(run.stderr.includes(expect), run.stderr);
    assert.ok(!run.stderr.includes("    at "), "no stack trace");
  }
});
