import assert from "node:assert/strict";
import { beforeEach, describe, it, mock } from "node:test";

import { REPORT_REASONS } from "../../src/db/reports";
import worker from "../../src/index";
import { REPORT_NOTE_MAX_CHARS, REPORT_REQUEST_MAX_BYTES, handleReportCreate, normalizeReportNote } from "../../src/routes/reports";
import { queries, resetFakeNeon, respondWith, type Query } from "../fakes/neon";
import { ALICE, COMMENT, VIDEO, VIEWER, blockRule, call, databaseError, env, folded, statement, tokenFor } from "./support";

type Outcome = { found?: boolean; own?: boolean; inserted?: boolean; blocked?: boolean };

type Script = Outcome & { reportError?: Error; rateCount?: number };

/** Answers the rate limit's counter, the report statement (one row: found, own, inserted, blocked) and the block route's. */
function script(s: Script = {}): void {
  respondWith((query) => {
    if (/rate_limit_counters/.test(query.text)) return [{ count: s.rateCount ?? 1 }];
    if (/INSERT INTO reports/.test(query.text)) {
      if (s.reportError) throw s.reportError;
      return [{ found: s.found ?? true, own: s.own ?? false, inserted: s.inserted ?? true, blocked: s.blocked ?? false }];
    }
    if (/INSERT INTO user_blocks/.test(query.text)) return [{ target_id: ALICE }];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}

async function report(body: unknown, token: string | null | undefined = undefined): Promise<Response> {
  return call("POST", "/v1/reports", token === undefined ? await tokenFor(VIEWER) : token, body);
}

/** The report statement the last request ran. */
function reportStatement(): Query {
  const found = statement(/INSERT INTO reports/);
  assert.ok(found, "no report statement was run");
  return found;
}

/** Every statement a request ran except the rate limit's counter. */
function writes() {
  return queries.filter((query) => !/rate_limit_counters/.test(query.text));
}

/** The body of the CTE `name AS (…)` of a statement, its parentheses matched by counting, whitespace folded. */
function cte(text: string, name: string): string {
  const start = new RegExp(`\\b${name} AS \\(`).exec(text);
  assert.ok(start, `the statement has no CTE ${name}`);
  const open = start.index + start[0].length - 1;
  let depth = 0;
  for (let at = open; at < text.length; at++) {
    if (text[at] === "(") depth++;
    else if (text[at] === ")" && --depth === 0) return folded(text.slice(open + 1, at)).trim();
  }
  assert.fail(`the CTE ${name} is never closed`);
}

const KINDS = [
  { kind: "clip", target: VIDEO, missing: "video not found" },
  { kind: "comment", target: COMMENT, missing: "comment not found" },
  { kind: "user", target: "@alice", missing: "profile not found" },
] as const;

describe("POST /v1/reports: statuses", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 201 for a new report of each kind, in one statement besides the rate limit's", async () => {
    for (const { kind, target } of KINDS) {
      resetFakeNeon();
      script();
      const res = await report({ kind, target, reason: "spam" });
      assert.equal(res.status, 201, kind);
      assert.equal(res.headers.get("cache-control"), "no-store");
      assert.deepEqual(await res.json(), { reported: true, blocked: false }, kind);
      assert.equal(queries.length, 2, `${kind}: the rate limit's statement and one more`);
    }
  });

  it("answers a repeat, which inserts nothing, 200 with the same body", async () => {
    for (const { kind, target } of KINDS) {
      resetFakeNeon();
      script({ inserted: false });
      const res = await report({ kind, target, reason: "spam" });
      assert.equal(res.status, 200, kind);
      assert.deepEqual(await res.json(), { reported: true, blocked: false }, kind);
      assert.equal(queries.length, 2, kind);
    }
  });

  it("says blocked when alsoBlock reached an owner account, on a new report and on a repeat", async () => {
    // The repeat's `{ inserted: false, blocked: true }` is a repeat that blocks, which real Postgres gives only when the
    // earlier report did not: after a report that blocked, the target is hidden by that block and a repeat is a 404.
    for (const inserted of [true, false]) {
      resetFakeNeon();
      script({ inserted, blocked: true });
      const res = await report({ kind: "clip", target: VIDEO, reason: "harassment", alsoBlock: true });
      assert.equal(res.status, inserted ? 201 : 200);
      assert.deepEqual(await res.json(), { reported: true, blocked: true });
      assert.equal(queries.length, 2, "the report and the block go in one statement");
    }
  });

  it("says not blocked for a clip with no owner account, even with alsoBlock", async () => {
    script({ blocked: false });
    const res = await report({ kind: "clip", target: VIDEO, reason: "spam", alsoBlock: true });
    assert.equal(res.status, 201);
    assert.deepEqual(await res.json(), { reported: true, blocked: false });
    assert.equal(queries.length, 2);
  });

  it("answers 422 for the reporter's own clip, comment or profile", async () => {
    for (const { kind, target } of KINDS) {
      resetFakeNeon();
      script({ own: true, inserted: false });
      const res = await report({ kind, target, reason: "spam", alsoBlock: true });
      assert.equal(res.status, 422, kind);
      assert.match((await res.json()).error, /own|yourself/, kind);
      assert.equal(queries.length, 2, kind);
    }
  });

  it("answers 404 by kind for a target that is missing or hidden by a block, and never a word about blocking", async () => {
    for (const { kind, target, missing } of KINDS) {
      resetFakeNeon();
      script({ found: false, own: false, inserted: false });
      const res = await report({ kind, target, reason: "spam", alsoBlock: true });
      assert.equal(res.status, 404, kind);
      const text = await res.text();
      assert.deepEqual(JSON.parse(text), { error: missing }, kind);
      assert.doesNotMatch(text, /block/i, kind);
      assert.equal(queries.length, 2, kind);
    }
  });
});

describe("POST /v1/reports: input", () => {
  beforeEach(() => resetFakeNeon());

  it("refuses a body that is not a report with 400, and runs nothing beyond the rate limit", async () => {
    const bad: [string, unknown][] = [
      ["bad JSON", "{not json"],
      ["a number", "42"],
      ["null", "null"],
      ["a string", JSON.stringify("report")],
      ["an array", JSON.stringify([{ kind: "clip", target: VIDEO, reason: "spam" }])],
      ["an unknown kind", { kind: "video", target: VIDEO, reason: "spam" }],
      ["no kind", { target: VIDEO, reason: "spam" }],
      ["an unknown reason", { kind: "clip", target: VIDEO, reason: "boring" }],
      ["a reason in the wrong case", { kind: "clip", target: VIDEO, reason: "Spam" }],
      ["no reason", { kind: "clip", target: VIDEO }],
      ["alsoBlock as a string", { kind: "clip", target: VIDEO, reason: "spam", alsoBlock: "yes" }],
      ["alsoBlock as a number", { kind: "clip", target: VIDEO, reason: "spam", alsoBlock: 1 }],
      ["alsoBlock as null", { kind: "clip", target: VIDEO, reason: "spam", alsoBlock: null }],
      ["a malformed clip id", { kind: "clip", target: "not-a-uuid", reason: "spam" }],
      ["a malformed comment id", { kind: "comment", target: `${COMMENT}0`, reason: "spam" }],
      ["a handle as a clip", { kind: "clip", target: "@alice", reason: "spam" }],
      ["a clip id as a handle", { kind: "user", target: VIDEO, reason: "spam" }],
      ["a malformed handle", { kind: "user", target: "@al ice", reason: "spam" }],
      ["a reserved handle", { kind: "user", target: "@me", reason: "spam" }],
      ["a target that is not text", { kind: "clip", target: 7, reason: "spam" }],
      ["no target", { kind: "user", reason: "spam" }],
    ];
    const token = await tokenFor(VIEWER);
    for (const [name, body] of bad) {
      resetFakeNeon();
      script();
      const res = await report(body, token);
      assert.equal(res.status, 400, name);
      assert.equal(writes().length, 0, `${name}: nothing beyond the rate limit`);
      assert.equal(queries.length, 1, `${name}: the rate limit's statement`);
    }
  });

  it("accepts every reason of the spec's list", async () => {
    assert.deepEqual([...REPORT_REASONS], ["spam", "harassment", "sexual", "violence", "hate", "private_info", "other"]);
    for (const reason of REPORT_REASONS) {
      resetFakeNeon();
      script();
      assert.equal((await report({ kind: "clip", target: VIDEO, reason })).status, 201, reason);
      assert.ok(reportStatement().values.includes(reason), reason);
    }
  });

  it("413s a body over 4 KiB, by its announced length and by the bytes it streams", async () => {
    assert.equal(REPORT_REQUEST_MAX_BYTES, 4 * 1024);
    script();
    const token = await tokenFor(VIEWER);
    // A Content-Length the `call` helper does not send: the body itself is small.
    const announced = await worker.fetch(new Request("https://api.test/v1/reports", {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "content-type": "application/json", "content-length": String(4 * 1024 + 1) },
      body: JSON.stringify({ kind: "clip", target: VIDEO, reason: "spam" }),
    }), env);
    assert.equal(announced.status, 413);

    const overhead = JSON.stringify({ kind: "clip", target: VIDEO, reason: "spam", padding: "" }).length;
    const ofSize = (bytes: number) => JSON.stringify({ kind: "clip", target: VIDEO, reason: "spam", padding: "y".repeat(bytes - overhead) });
    assert.equal(ofSize(4 * 1024).length, 4 * 1024);
    assert.equal((await report(ofSize(4 * 1024 + 1), token)).status, 413);
    assert.equal(statement(/INSERT INTO reports/), undefined, "a refused body stores nothing");
    assert.equal((await report(ofSize(4 * 1024), token)).status, 201, "exactly 4 KiB is read");
  });

  it("reads a user target as a handle: @Alice reaches the statement as @alice", async () => {
    script();
    assert.equal((await report({ kind: "user", target: "@Alice", reason: "spam" })).status, 201);
    const { values } = reportStatement();
    assert.ok(values.includes("@alice"));
    assert.ok(!values.includes("@Alice"));
  });

  it("reads a clip or comment id in any case and sends it in lower case", async () => {
    script();
    assert.equal((await report({ kind: "clip", target: VIDEO.toUpperCase(), reason: "spam" })).status, 201);
    assert.ok(reportStatement().values.includes(VIDEO));
  });
});

describe("normalizeReportNote (Review Focus 1)", () => {
  it("gives no note for an absent, null or blank one", () => {
    assert.deepEqual(normalizeReportNote(undefined), { note: null });
    assert.deepEqual(normalizeReportNote(null), { note: null });
    assert.deepEqual(normalizeReportNote(""), { note: null });
    assert.deepEqual(normalizeReportNote("   "), { note: null });
    assert.deepEqual(normalizeReportNote(" \n\t "), { note: null });
  });

  it("keeps 1 to 300 characters, trimmed, counted as code points", () => {
    assert.equal(REPORT_NOTE_MAX_CHARS, 300);
    assert.deepEqual(normalizeReportNote("  rude  "), { note: "rude" });
    assert.deepEqual(normalizeReportNote("x"), { note: "x" });
    assert.deepEqual(normalizeReportNote("x".repeat(300)), { note: "x".repeat(300) });
    // Each emoji is two UTF-16 units: 600 units, 300 characters.
    const emoji = "😀".repeat(300);
    assert.equal(emoji.length, 600);
    assert.deepEqual(normalizeReportNote(emoji), { note: emoji });
    // ที่ is one character a reader sees, three code points: 100 of them are 300.
    const thai = "ที่".repeat(100);
    assert.equal([...thai].length, 300);
    assert.deepEqual(normalizeReportNote(thai), { note: thai });
  });

  it("refuses 301 characters with 422", () => {
    assert.deepEqual(normalizeReportNote("x".repeat(301)), { error: 422 });
    assert.deepEqual(normalizeReportNote("😀".repeat(301)), { error: 422 });
    assert.deepEqual(normalizeReportNote(`${"ที่".repeat(100)}x`), { error: 422 });
    // The spaces around it are trimmed before counting.
    assert.deepEqual(normalizeReportNote(`  ${"x".repeat(300)}  `), { note: "x".repeat(300) });
  });

  it("drops control characters before counting, as a comment does, and keeps tabs and line breaks", () => {
    assert.deepEqual(normalizeReportNote("a\u0000b\u0007c\u001bd\u007fe\u0085f\u009fg"), { note: "abcde\u0085fg" });
    assert.deepEqual(normalizeReportNote(`${"x".repeat(300)}\u0001\u0002`), { note: "x".repeat(300) });
    assert.deepEqual(normalizeReportNote("line one\nline two\tend"), { note: "line one\nline two\tend" });
    assert.deepEqual(normalizeReportNote("\u0000\u0001"), { note: null });
  });

  it("refuses with 400 a note that is not text, or holds an unpaired surrogate", () => {
    assert.deepEqual(normalizeReportNote(42), { error: 400 });
    assert.deepEqual(normalizeReportNote({ text: "hi" }), { error: 400 });
    assert.deepEqual(normalizeReportNote(["hi"]), { error: 400 });
    assert.deepEqual(normalizeReportNote(true), { error: 400 });
    assert.deepEqual(normalizeReportNote("bad \ud83d note"), { error: 400 });
    assert.deepEqual(normalizeReportNote("bad \ude00 note"), { error: 400 });
  });
});

describe("POST /v1/reports: the note on the route (Review Focus 1)", () => {
  beforeEach(() => resetFakeNeon());

  it("stores 300 emoji, and refuses 301 with 422 storing nothing", async () => {
    script();
    const token = await tokenFor(VIEWER);
    const res = await report({ kind: "comment", target: COMMENT, reason: "other", note: "😀".repeat(300) }, token);
    assert.equal(res.status, 201);
    assert.ok(reportStatement().values.includes("😀".repeat(300)));

    resetFakeNeon();
    script();
    const refused = await report({ kind: "comment", target: COMMENT, reason: "other", note: "😀".repeat(301) }, token);
    assert.equal(refused.status, 422);
    assert.equal(writes().length, 0, "a refused note stores nothing");
  });

  it("refuses a note that is not text with 400, and sends a blank one as null", async () => {
    script();
    const token = await tokenFor(VIEWER);
    assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam", note: 5 }, token)).status, 400);
    assert.equal(writes().length, 0);
    assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam", note: "   " }, token)).status, 201);
    const { values } = reportStatement();
    assert.ok(values.includes(null), "the blank note is sent as null");
    assert.ok(!values.includes("   "));
  });

  it("refuses a note that is an unpaired surrogate in the JSON text with 400, and stores nothing", async () => {
    const token = await tokenFor(VIEWER);
    // The body is written by hand: a JSON escape of half an emoji, which `JSON.parse` turns into a lone surrogate.
    const withNote = (escaped: string) => `{"kind":"clip","target":"${VIDEO}","reason":"spam","note":"${escaped}"}`;
    for (const escaped of ["\\ud83d", "\\ude00", "bad \\ud83d note"]) {
      resetFakeNeon();
      script();
      const res = await report(withNote(escaped), token);
      assert.equal(res.status, 400, escaped);
      assert.deepEqual(await res.json(), { error: "invalid note" }, escaped);
      assert.equal(writes().length, 0, `${escaped}: nothing beyond the rate limit`);
    }
    // The two halves of one emoji, written as two escapes, are a valid pair and are stored as the emoji.
    resetFakeNeon();
    script();
    assert.equal((await report(withNote("\\ud83d\\ude00"), token)).status, 201);
    assert.ok(reportStatement().values.includes("😀"));
  });
});

describe("POST /v1/reports: the statement", () => {
  beforeEach(() => resetFakeNeon());

  it("binds the reporter, the target, the reason, the note and the flag", async () => {
    for (const { kind, target } of KINDS) {
      resetFakeNeon();
      script();
      await report({ kind, target, reason: "private_info", note: "  my address  ", alsoBlock: true });
      const { values, text } = reportStatement();
      assert.ok(values.includes(VIEWER), kind);
      assert.ok(values.includes(target), kind);
      // The three targets are bound apart, and only the one of this kind is not null.
      assert.equal(values.filter((value) => value === target).length, 1, kind);
      assert.ok(values.includes("private_info"), kind);
      assert.ok(values.includes("my address"), kind);
      assert.ok(values.includes(true), kind);
      assert.ok(!values.includes(false), kind);
      assert.match(text, /ON CONFLICT/, kind);
    }
    resetFakeNeon();
    script();
    await report({ kind: "clip", target: VIDEO, reason: "spam" });
    assert.ok(reportStatement().values.includes(false), "alsoBlock absent is false");
  });

  it("finds each kind of target under the block clauses of the hidden rule, and not under the viewer's own reports", async () => {
    script();
    await report({ kind: "clip", target: VIDEO, reason: "spam" });
    const { text, values } = reportStatement();
    const target = cte(text, "target");
    // A clip: its owner and the viewer have no block either way.
    assert.match(target, /FROM feed_videos v WHERE v\.id = \?::uuid AND /);
    assert.match(target, blockRule("v.owner_user_id"));
    // A comment: its author, and its clip's owner, have no block with the viewer.
    assert.match(target, /FROM comments c JOIN feed_videos v ON v\.id = c\.video_id WHERE c\.id = \?::uuid AND /);
    assert.match(target, new RegExp(`${blockRule("c.author_user_id").source} AND ${blockRule("v.owner_user_id").source}`));
    // A person: by handle, the block test only.
    assert.match(target, /FROM app_users u WHERE u\.handle = \? AND /);
    assert.match(target, blockRule("u.id"));
    // Not the viewer's own reports, so a repeat still finds the target and answers 200.
    assert.doesNotMatch(target, /\breports\b/);
    // `target` opens the statement, so its placeholders are the first values: each target, and the viewer in every
    // block rule (a clip's, a comment's two, a person's), in that order.
    assert.match(text, /^\s*WITH target AS \(/);
    const targetMarks = (target.match(/\?/g) ?? []).length;
    assert.deepEqual(values.slice(0, targetMarks), [VIDEO, VIEWER, VIEWER, null, VIEWER, VIEWER, VIEWER, VIEWER, null, VIEWER, VIEWER]);
  });

  it("inserts one report per reporter and target, on the partial unique index of its kind, only when the target is not the reporter's", async () => {
    script();
    await report({ kind: "clip", target: VIDEO, reason: "spam" });
    const text = folded(reportStatement().text);
    for (const [name, column] of [["report_clip", "target_video_id"], ["report_comment", "target_comment_id"], ["report_user", "target_user_id"]]) {
      const insert = cte(reportStatement().text, name);
      const source = column.replace("target_", "");
      assert.equal(
        insert,
        `INSERT INTO reports (reporter_user_id, ${column}, reason, note) SELECT ?::uuid, ${source}, ?::text, ?::text FROM target WHERE ${source} IS NOT NULL AND (subject_id IS NULL OR subject_id <> ?::uuid) ON CONFLICT (reporter_user_id, ${column}) WHERE ${column} IS NOT NULL DO NOTHING RETURNING 1`,
        name,
      );
    }
    assert.doesNotMatch(text, /DO UPDATE/, "a repeat changes nothing of the first report");
    // The answer: whether the target was found, is the reporter's, got a new row, and is blocked now.
    assert.match(text, /SELECT EXISTS \(SELECT 1 FROM target\) AS found, EXISTS \(SELECT 1 FROM target WHERE subject_id = \?::uuid\) AS own, EXISTS \(SELECT 1 FROM report_clip UNION ALL SELECT 1 FROM report_comment UNION ALL SELECT 1 FROM report_user\) AS inserted, EXISTS \(SELECT 1 FROM to_block\) AS blocked\s*$/);
  });

  it("blocks and unfollows only on alsoBlock, only an owner account other than the reporter", async () => {
    script();
    await report({ kind: "user", target: "@alice", reason: "spam", alsoBlock: true });
    const { text } = reportStatement();
    assert.equal(cte(text, "to_block"), "SELECT subject_id AS id FROM target WHERE ?::boolean AND subject_id <> ?::uuid");
    assert.match(cte(text, "added_block"), /^INSERT INTO user_blocks \(blocker_user_id, blocked_user_id\) SELECT \?::uuid, id FROM to_block ON CONFLICT/);
    assert.match(cte(text, "removed_follows"), /^DELETE FROM user_follows/);
  });

  it("keeps its block and unfollow CTEs the same text as PUT /v1/users/@alice/block's", async () => {
    script();
    await call("PUT", "/v1/users/@alice/block", await tokenFor(VIEWER));
    const blockText = statement(/INSERT INTO user_blocks/)!.text;
    assert.doesNotMatch(blockText, /INSERT INTO reports/);
    resetFakeNeon();
    script();
    await report({ kind: "user", target: "@alice", reason: "spam", alsoBlock: true });
    const reportText = reportStatement().text;
    for (const name of ["added_block", "removed_follows"]) {
      assert.equal(cte(reportText, name), cte(blockText, name), `${name} drifted from setBlock's`);
    }
  });

  it("leaves a first report as it was when a second comes with another reason and note: the conflict is the statement's", async () => {
    script();
    const token = await tokenFor(VIEWER);
    assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam", note: "first" }, token)).status, 201);
    const first = structuredClone(reportStatement());
    script({ inserted: false });
    const res = await report({ kind: "clip", target: VIDEO, reason: "hate", note: "second" }, token);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { reported: true, blocked: false });
    const reports = queries.filter((query) => /INSERT INTO reports/.test(query.text));
    assert.equal(reports.length, 2);
    assert.deepEqual(reports[0], first, "the first statement's values are untouched");
    assert.equal(reports[1].text, first.text, "the second runs the same statement, which does nothing on a conflict");
    assert.ok(reports[1].values.includes("hate") && reports[1].values.includes("second"));
    assert.equal(queries.length, 4, "no other statement rewrites the first report");
    assert.doesNotMatch(reports[1].text, /UPDATE reports|DO UPDATE/);
  });
});

describe("POST /v1/reports: edges", () => {
  beforeEach(() => resetFakeNeon());

  it("needs a signed-in reporter", async () => {
    script();
    assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam" }, null)).status, 401);
    assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam" }, "not-a-token")).status, 401);
    assert.equal(queries.length, 0, "nothing may reach the database");
  });

  it("is not a report for any other verb", async () => {
    script();
    const token = await tokenFor(VIEWER);
    for (const method of ["PUT", "DELETE", "PATCH"]) {
      assert.equal((await call(method, "/v1/reports", token)).status, 405, method);
    }
    assert.equal(queries.length, 0);
  });

  it("counts each reporter's reports, 30 in one-hour windows, and says when the window is over", async () => {
    // Not on an hour's boundary, so a window of the wrong length starts at a different time.
    mock.timers.enable({ apis: ["Date"], now: Date.parse("2026-11-28T10:07:20.000Z") });
    try {
      script({ rateCount: 30 });
      assert.equal((await report({ kind: "clip", target: VIDEO, reason: "spam" })).status, 201, "the thirtieth is served");
      const counter = statement(/rate_limit_counters/);
      assert.equal(counter?.values[0], `report:${VIEWER}`);
      assert.equal(counter?.values[1], "2026-11-28T10:00:00.000Z");

      resetFakeNeon();
      script({ rateCount: 31 });
      const res = await report({ kind: "clip", target: VIDEO, reason: "spam" });
      assert.equal(res.status, 429);
      // From 10:07:20 to 11:00:00.
      assert.equal(res.headers.get("retry-after"), "3160");
      assert.equal(statement(/rate_limit_counters/)?.values[0], `report:${VIEWER}`);
      assert.equal(writes().length, 0, "nothing may be written");
    } finally {
      mock.timers.reset();
    }
  });

  it("answers 503 and asks nothing when the database is not configured", async () => {
    script();
    const request = new Request("https://api.test/v1/reports", {
      method: "POST",
      body: JSON.stringify({ kind: "clip", target: VIDEO, reason: "spam" }),
    });
    assert.equal((await handleReportCreate(request, {} as never, VIEWER)).status, 503);
    assert.equal(queries.length, 0);
  });
});

describe("POST /v1/reports: database errors", () => {
  beforeEach(() => resetFakeNeon());

  it("answers 401 when the token outlived its account", async (t) => {
    const logged = t.mock.method(console, "error", () => {});
    for (const constraint of ["reports_reporter_user_id_fkey", "user_blocks_blocker_user_id_fkey"]) {
      resetFakeNeon();
      script({ reportError: databaseError("23503", constraint) });
      const res = await report({ kind: "user", target: "@alice", reason: "spam", alsoBlock: true });
      assert.equal(res.status, 401, constraint);
      assert.deepEqual(await res.json(), { error: "account not found" });
    }
    assert.equal(logged.mock.callCount(), 0, "an account that is gone is an expected answer, not a failure");
  });

  it("answers the kind's 404 when the target goes between the lookup and the insert", async (t) => {
    const logged = t.mock.method(console, "error", () => {});
    const cases = [
      ["reports_target_video_id_fkey", "clip", VIDEO, "video not found"],
      ["reports_target_comment_id_fkey", "comment", COMMENT, "comment not found"],
      ["reports_target_user_id_fkey", "user", "@alice", "profile not found"],
      ["user_blocks_blocked_user_id_fkey", "user", "@alice", "profile not found"],
      ["user_blocks_blocked_user_id_fkey", "clip", VIDEO, "video not found"],
    ] as const;
    for (const [constraint, kind, target, missing] of cases) {
      resetFakeNeon();
      script({ reportError: databaseError("23503", constraint) });
      const res = await report({ kind, target, reason: "spam", alsoBlock: true });
      assert.equal(res.status, 404, constraint);
      assert.deepEqual(await res.json(), { error: missing }, constraint);
    }
    assert.equal(logged.mock.callCount(), 0);
  });

  it("hides the database's message and the note on any other failure, and logs what failed", async (t) => {
    const logged = t.mock.method(console, "error", (..._line: unknown[]) => {});
    for (const error of [databaseError("57P01"), databaseError("23503", "some_other_fkey"), databaseError("23514", "reports_note_length")]) {
      resetFakeNeon();
      script({ reportError: error });
      const res = await report({ kind: "clip", target: VIDEO, reason: "spam", note: "private-note-text" });
      assert.equal(res.status, 500);
      const body = await res.text();
      assert.doesNotMatch(body, /secret-detail/);
      assert.doesNotMatch(body, /private-note-text/);
    }
    assert.equal(logged.mock.callCount(), 3);
    assert.ok(logged.mock.calls[0].arguments.includes("57P01"), "the SQLSTATE is in the log");
    for (const call of logged.mock.calls) assert.ok(!call.arguments.some((part) => String(part).includes("private-note-text")), "the note is never logged");
  });
});
