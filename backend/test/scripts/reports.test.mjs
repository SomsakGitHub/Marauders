// Tests of backend/scripts/lib/reports.mjs: what `npm run reports` reads, asks and deletes, and in which order. The
// database is a small in-memory fake that answers each statement by its text (and keeps the cascades of migration 024),
// the bucket is a fake deleter, and every step goes into a journal of events; nothing here touches a network.
//
// Usage: npm run test:scripts

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";

import {
  banAccount,
  dismissReports,
  listBans,
  listReports,
  removeReported,
  unbanAccount,
} from "../../scripts/lib/reports.mjs";
import { BACKEND_DIR, UsageError, loadEnvironments } from "../../scripts/lib/targets.mjs";

const ENVIRONMENTS = loadEnvironments();

const ALICE = "a11ce000-0000-4000-8000-000000000001";
const BOB = "b0b00000-0000-4000-8000-000000000002";
const CAROL = "ca201000-0000-4000-8000-000000000003";
const CLIP_MP4 = "c1100000-0000-4000-8000-0000000000a1";
const CLIP_HLS = "c1100000-0000-4000-8000-0000000000a2";
const CLIP_BOB = "c1100000-0000-4000-8000-0000000000b1";
const COMMENT_ALICE = "c0000000-0000-4000-8000-0000000000c1";
const AVATAR = "a0a0a0a0-0000-4000-8000-0000000000f1";
const CHAT_ALICE_BOB = "c4a70000-0000-4000-8000-0000000000d1";
const CHAT_BOB_CAROL = "c4a70000-0000-4000-8000-0000000000d2";
const AUDIO_SENT = `chat-audio/${CHAT_ALICE_BOB}/m1.m4a`;
const AUDIO_RECEIVED = `chat-audio/${CHAT_ALICE_BOB}/m3.m4a`;
const AUDIO_OTHERS = `chat-audio/${CHAT_BOB_CAROL}/m4.m4a`;

const fold = (text) => text.replace(/\s+/g, " ").trim();
const at = (minute) => new Date(Date.UTC(2026, 10, 28, 9, minute));

/**
 * Alice owns an MP4 clip, an HLS clip, an avatar and a comment; Bob and Carol report her things. Alice and Bob chat: she sent
 * one voice message, he sent her a text and a voice message; Bob and Carol's own conversation has a voice message too.
 */
function seed(config) {
  return {
    users: [
      { id: ALICE, apple_sub: "apple.alice", handle: "@alice", avatar_url: `${config.url}/v1/media/avatars/${AVATAR}.jpg` },
      { id: BOB, apple_sub: "apple.bob", handle: "@bob", avatar_url: null },
      { id: CAROL, apple_sub: "apple.carol", handle: "@carol", avatar_url: null },
    ],
    clips: [
      { id: CLIP_MP4, owner_user_id: ALICE, author_name: "@alice", caption: "my dog", stream_url: `${config.url}/v1/media/videos/${CLIP_MP4}.mp4`, created_at: at(1) },
      { id: CLIP_HLS, owner_user_id: ALICE, author_name: "@alice", caption: "the beach", stream_url: `${config.url}/v1/media/videos/${CLIP_HLS}/master.m3u8`, created_at: at(2) },
      { id: CLIP_BOB, owner_user_id: BOB, author_name: "@bob", caption: "lunch", stream_url: `${config.url}/v1/media/videos/${CLIP_BOB}.mp4`, created_at: at(3) },
    ],
    comments: [{ id: COMMENT_ALICE, video_id: CLIP_BOB, author_user_id: ALICE, body: "you are awful" }],
    reports: [
      { id: "1", reporter_user_id: BOB, target_video_id: CLIP_MP4, target_comment_id: null, target_user_id: null, reason: "spam", note: "again and again", created_at: at(10), dismissed_at: null },
      { id: "2", reporter_user_id: BOB, target_video_id: null, target_comment_id: COMMENT_ALICE, target_user_id: null, reason: "harassment", note: null, created_at: at(11), dismissed_at: null },
      { id: "3", reporter_user_id: CAROL, target_video_id: CLIP_MP4, target_comment_id: null, target_user_id: null, reason: "spam", note: null, created_at: at(12), dismissed_at: null },
      { id: "4", reporter_user_id: BOB, target_video_id: null, target_comment_id: null, target_user_id: ALICE, reason: "hate", note: "line one\nline two", created_at: at(13), dismissed_at: null },
      { id: "5", reporter_user_id: CAROL, target_video_id: CLIP_BOB, target_comment_id: null, target_user_id: null, reason: "other", note: "old", created_at: at(5), dismissed_at: at(6) },
      { id: "6", reporter_user_id: CAROL, target_video_id: CLIP_MP4, target_comment_id: null, target_user_id: null, reason: "violence", note: null, created_at: at(14), dismissed_at: null },
    ],
    bans: [],
    conversations: [
      { id: CHAT_ALICE_BOB, user_low: ALICE, user_high: BOB },
      { id: CHAT_BOB_CAROL, user_low: BOB, user_high: CAROL },
    ],
    messages: [
      { id: "m3", conversation_id: CHAT_ALICE_BOB, sender_user_id: BOB, audio_key: AUDIO_RECEIVED, created_at: at(22) },
      { id: "m1", conversation_id: CHAT_ALICE_BOB, sender_user_id: ALICE, audio_key: AUDIO_SENT, created_at: at(20) },
      { id: "m2", conversation_id: CHAT_ALICE_BOB, sender_user_id: BOB, audio_key: null, created_at: at(21) },
      { id: "m4", conversation_id: CHAT_BOB_CAROL, sender_user_id: CAROL, audio_key: AUDIO_OTHERS, created_at: at(23) },
    ],
  };
}

/** The fake database, the bucket and the journal. `deleteResult(key)` answers for each object delete. */
function world(name = "staging", { deleteResult = () => "deleted", confirmFails = false, mutate = () => {} } = {}) {
  const config = ENVIRONMENTS[name];
  const db = seed(config);
  mutate(db);
  const events = [];
  const statements = [];
  const deletions = [];
  const logs = [];
  const handleOf = (id) => db.users.find((user) => user.id === id)?.handle ?? null;

  const deleteClips = (predicate) => {
    const gone = db.clips.filter(predicate).map((clip) => clip.id);
    db.clips = db.clips.filter((clip) => !gone.includes(clip.id));
    const goneComments = db.comments.filter((comment) => gone.includes(comment.video_id)).map((comment) => comment.id);
    db.comments = db.comments.filter((comment) => !goneComments.includes(comment.id));
    db.reports = db.reports.filter(
      (report) => !gone.includes(report.target_video_id) && !goneComments.includes(report.target_comment_id),
    );
    return gone;
  };
  const deleteUser = (id) => {
    if (db.clips.some((clip) => clip.owner_user_id === id)) {
      throw new Error("feed_videos.owner_user_id has no ON DELETE action: the clips must go first");
    }
    const goneComments = db.comments.filter((comment) => comment.author_user_id === id).map((comment) => comment.id);
    db.comments = db.comments.filter((comment) => !goneComments.includes(comment.id));
    db.reports = db.reports.filter(
      (report) =>
        report.reporter_user_id !== id && report.target_user_id !== id && !goneComments.includes(report.target_comment_id),
    );
    // chat_conversations cascade from both of their people, and chat_messages from their conversation.
    const goneChats = db.conversations.filter((row) => row.user_low === id || row.user_high === id).map((row) => row.id);
    db.conversations = db.conversations.filter((row) => !goneChats.includes(row.id));
    db.messages = db.messages.filter((row) => !goneChats.includes(row.conversation_id));
    db.users = db.users.filter((user) => user.id !== id);
  };

  const sql = async (strings, ...values) => {
    const text = fold(strings.join("?"));
    statements.push({ text, values });
    if (text.startsWith("SELECT r.id, r.reason")) {
      events.push("select-reports");
      assert.match(text, /\?::boolean OR r\.dismissed_at IS NULL/);
      return db.reports
        .filter((report) => values[0] === true || report.dismissed_at === null)
        .sort((a, b) => a.created_at - b.created_at)
        .map((report) => {
          const clip = db.clips.find((row) => row.id === report.target_video_id);
          const comment = db.comments.find((row) => row.id === report.target_comment_id);
          const person = db.users.find((row) => row.id === report.target_user_id);
          return {
            ...report,
            reporter_handle: handleOf(report.reporter_user_id),
            clip_handle: clip?.author_name ?? null,
            clip_caption: clip?.caption ?? null,
            comment_body: comment?.body ?? null,
            comment_author_handle: comment ? handleOf(comment.author_user_id) : null,
            person_handle: person?.handle ?? null,
            person_clips: String(db.clips.filter((row) => person && row.owner_user_id === person.id).length),
            person_comments: String(db.comments.filter((row) => person && row.author_user_id === person.id).length),
          };
        });
    }
    if (text.startsWith("SELECT r.id, r.target_video_id")) {
      events.push("select-report");
      const report = db.reports.find((row) => row.id === values[0]);
      if (!report) return [];
      const clip = db.clips.find((row) => row.id === report.target_video_id);
      const comment = db.comments.find((row) => row.id === report.target_comment_id);
      return [
        {
          ...report,
          stream_url: clip?.stream_url ?? null,
          photo_urls: clip?.photo_urls ?? null,
          clip_handle: clip?.author_name ?? null,
          clip_caption: clip?.caption ?? null,
          comment_body: comment?.body ?? null,
          comment_author_handle: comment ? handleOf(comment.author_user_id) : null,
          person_handle: handleOf(report.target_user_id),
        },
      ];
    }
    if (text.startsWith("DELETE FROM feed_videos WHERE id =")) {
      events.push("delete-clip-row");
      return deleteClips((clip) => clip.id === values[0]).map((id) => ({ id }));
    }
    if (text.startsWith("DELETE FROM comments WHERE id =")) {
      events.push("delete-comment-row");
      const gone = db.comments.filter((comment) => comment.id === values[0]);
      db.comments = db.comments.filter((comment) => comment.id !== values[0]);
      db.reports = db.reports.filter((report) => report.target_comment_id !== values[0]);
      return gone.map(({ id }) => ({ id }));
    }
    if (text.startsWith("UPDATE reports AS r SET dismissed_at = now()")) {
      events.push("dismiss");
      const chosen = db.reports.find((row) => row.id === values[0]);
      if (!chosen) return [];
      const touched = db.reports.filter(
        (row) =>
          row.dismissed_at === null &&
          row.target_video_id === chosen.target_video_id &&
          row.target_comment_id === chosen.target_comment_id &&
          row.target_user_id === chosen.target_user_id,
      );
      for (const row of touched) row.dismissed_at = at(59);
      return touched.map(({ id }) => ({ id }));
    }
    if (text.startsWith("SELECT u.id, u.apple_sub")) {
      events.push("select-account");
      const user = db.users.find((row) => row.handle === values[0]);
      if (!user) return [];
      const clipIds = db.clips.filter((row) => row.owner_user_id === user.id).map((row) => row.id);
      const commentIds = db.comments.filter((row) => row.author_user_id === user.id).map((row) => row.id);
      return [
        {
          ...user,
          comments: String(commentIds.length),
          reports_against: String(
            db.reports.filter(
              (row) =>
                row.target_user_id === user.id ||
                clipIds.includes(row.target_video_id) ||
                commentIds.includes(row.target_comment_id),
            ).length,
          ),
          denied: db.bans.some((ban) => ban.apple_sub === user.apple_sub),
        },
      ];
    }
    if (text.startsWith("SELECT id, stream_url, photo_urls FROM feed_videos WHERE owner_user_id =")) {
      events.push("select-clips");
      return db.clips
        .filter((row) => row.owner_user_id === values[0])
        .map(({ id, stream_url, photo_urls }) => ({ id, stream_url, photo_urls: photo_urls ?? null }));
    }
    if (text.startsWith("SELECT m.audio_key FROM chat_messages m")) {
      events.push("select-voice");
      const chats = db.conversations
        .filter((row) => row.user_low === values[0] || row.user_high === values[0])
        .map((row) => row.id);
      return db.messages
        .filter((row) => chats.includes(row.conversation_id) && row.audio_key !== null)
        .sort((a, b) => a.created_at - b.created_at || (a.id < b.id ? -1 : 1))
        .map(({ audio_key }) => ({ audio_key }));
    }
    if (text.startsWith("SELECT handle, banned_at FROM banned_apple_subs WHERE handle =")) {
      events.push("select-ban");
      return db.bans.filter((ban) => ban.handle === values[0]).map(({ handle, banned_at }) => ({ handle, banned_at }));
    }
    if (text.startsWith("INSERT INTO banned_apple_subs")) {
      events.push("insert-ban");
      const [appleSub, handle] = values;
      const onConflictDoNothing = text.endsWith("ON CONFLICT DO NOTHING");
      if (!onConflictDoNothing || !db.bans.some((ban) => ban.apple_sub === appleSub)) {
        db.bans.push({ apple_sub: appleSub, handle, banned_at: at(30 + db.bans.length) });
      }
      return [];
    }
    if (text.startsWith("WITH deleted_clips AS")) {
      events.push("delete-account");
      assert.equal(values[0], values[1], "one person's clips and that person");
      deleteClips((clip) => clip.owner_user_id === values[0]);
      deleteUser(values[1]);
      return [];
    }
    if (text.startsWith("SELECT handle, banned_at FROM banned_apple_subs ORDER BY")) {
      events.push("select-bans");
      return [...db.bans].sort((a, b) => a.banned_at - b.banned_at).map(({ handle, banned_at }) => ({ handle, banned_at }));
    }
    if (text.startsWith("WITH newest AS")) {
      // The statement of unbanAccount: the newest row under the handle (by banned_at, then by apple_sub) goes, and the final
      // SELECT counts what is left under the handle. The statement's own text is pinned by its test; this is its effect.
      events.push("unban");
      assert.equal(values[0], values[1], "the same handle picks the row and counts the rest");
      const under = db.bans.filter((ban) => ban.handle === values[0]);
      const newest = [...under].sort((a, b) => b.banned_at - a.banned_at || (a.apple_sub < b.apple_sub ? 1 : -1))[0];
      if (newest) db.bans = db.bans.filter((ban) => ban !== newest);
      return [{ removed: newest ? 1 : 0, remaining: under.length - (newest ? 1 : 0) }];
    }
    throw new Error(`unexpected statement: ${text}`);
  };

  return {
    config,
    db,
    events,
    statements,
    deletions,
    logs,
    output: () => logs.join("\n"),
    sql,
    confirm: async (phrase) => {
      events.push(`confirm(${phrase})`);
      if (confirmFails) throw new UsageError("the phrase did not match — nothing was changed");
    },
    deleteObject: async (bucket, key) => {
      if (events.at(-1) !== "delete-objects") events.push("delete-objects");
      deletions.push({ bucket, key });
      return deleteResult(key);
    },
    log: (line) => logs.push(line),
  };
}

const writes = (w) => w.statements.filter(({ text }) => !text.startsWith("SELECT"));

// ---------------------------------------------------------------- list

test("list shows open reports grouped by target, the oldest waiting first, with no dismissed one", async () => {
  const w = world();
  await listReports({ sql: w.sql, all: false, log: w.log });
  const out = w.output();
  assert.deepEqual(w.events, ["select-reports"]);
  assert.deepEqual(w.statements[0].values, [false]);

  const clip = out.indexOf("#1 ");
  const comment = out.indexOf("#2 ");
  const person = out.indexOf("#4 ");
  assert.ok(clip >= 0 && comment > clip && person > comment, out);
  assert.ok(!out.includes("#3 ") && !out.includes("#6 "), "one entry per target, numbered by its oldest open report");
  assert.ok(!out.includes("#5 ") && !out.includes("lunch") && !out.includes('"old"'), "a dismissed report needs --all");

  const clipBlock = out.slice(clip, comment);
  assert.match(clipBlock, /clip/);
  assert.match(clipBlock, /spam 2/);
  assert.match(clipBlock, /violence 1/);
  assert.ok(clipBlock.includes("@alice") && clipBlock.includes('"my dog"') && clipBlock.includes(CLIP_MP4), clipBlock);
  assert.ok(clipBlock.includes('"again and again"'), clipBlock);
  assert.ok(clipBlock.includes("@bob") && clipBlock.includes("@carol"), clipBlock);

  const commentBlock = out.slice(comment, person);
  assert.match(commentBlock, /comment/);
  assert.match(commentBlock, /harassment 1/);
  assert.ok(commentBlock.includes('"you are awful"') && commentBlock.includes("@alice"), commentBlock);

  const personBlock = out.slice(person);
  assert.match(personBlock, /person/);
  assert.match(personBlock, /hate 1/);
  assert.ok(personBlock.includes("@alice") && /2 clips/.test(personBlock) && /1 comment/.test(personBlock), personBlock);
  assert.ok(personBlock.includes('"line one\\nline two"'), "a note is printed on one line, quoted");
});

test("list --all adds the dismissed reports and says they are dismissed", async () => {
  const w = world();
  await listReports({ sql: w.sql, all: true, log: w.log });
  const out = w.output();
  assert.deepEqual(w.statements[0].values, [true]);
  const dismissed = out.indexOf("#5 ");
  assert.ok(dismissed >= 0 && dismissed < out.indexOf("#1 "), "the dismissed clip report is older, so it comes first");
  assert.match(out.slice(dismissed, out.indexOf("#1 ")), /dismissed/);
  assert.ok(out.includes('"lunch"') && out.includes('"old"'), out);
});

test("list with nothing open says so", async () => {
  const w = world("staging", { mutate: (db) => (db.reports = []) });
  await listReports({ sql: w.sql, all: false, log: w.log });
  assert.match(w.output(), /no open reports/);
});

// ---------------------------------------------------------------- remove

test("remove of a clip report asks its phrase, deletes each object one call at a time, then the row", async () => {
  const w = world("staging");
  await removeReported({ sql: w.sql, config: w.config, number: "3", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log });
  assert.deepEqual(w.events, ["select-report", "confirm(remove staging)", "delete-objects", "delete-clip-row"]);
  assert.deepEqual(w.deletions, [{ bucket: w.config.bucket, key: `videos/${CLIP_MP4}.mp4` }]);
  assert.ok(!w.db.clips.some((clip) => clip.id === CLIP_MP4));
  assert.ok(!w.db.reports.some((report) => report.target_video_id === CLIP_MP4), "the reports on it go with it");
});

test("remove of an HLS clip tries the playlist and its 200 segments, each alone, in the environment's bucket", async () => {
  for (const name of ["staging", "production"]) {
    const w = world(name, {
      mutate: (db) =>
        db.reports.push({ id: "7", reporter_user_id: BOB, target_video_id: CLIP_HLS, target_comment_id: null, target_user_id: null, reason: "spam", note: null, created_at: at(20), dismissed_at: null }),
    });
    await removeReported({ sql: w.sql, config: w.config, number: "7", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log });
    assert.equal(w.deletions.length, 201, name);
    assert.ok(w.deletions.every((entry) => entry.bucket === w.config.bucket), name);
    assert.deepEqual(w.deletions[0].key, `videos/${CLIP_HLS}/master.m3u8`);
    assert.deepEqual(w.deletions.at(-1).key, `videos/${CLIP_HLS}/seg199.ts`);
    assert.equal(w.events.at(-1), "delete-clip-row");
  }
});

// A photo post: Alice's row whose `stream_url` is its first photo and whose `photo_urls` lists all three, and a report on it.
const PHOTO_POST = "99999999-9999-4999-8999-999999999999";
const photoUrlsOf = (config) => [1, 2, 3].map((n) => `${config.url}/v1/media/photos/${PHOTO_POST}/0${n}.jpg`);
const addPhotoPost = (config) => (db) => {
  const urls = photoUrlsOf(config);
  db.clips.push({ id: PHOTO_POST, owner_user_id: ALICE, author_name: "@alice", caption: "", stream_url: urls[0], photo_urls: urls, created_at: at(4) });
  db.reports.push({ id: "8", reporter_user_id: BOB, target_video_id: PHOTO_POST, target_comment_id: null, target_user_id: null, reason: "sexual", note: null, created_at: at(30), dismissed_at: null });
};

test("remove of a photo post tries every one of its photos, each alone, then the row", async () => {
  const w = world("staging", { mutate: addPhotoPost(ENVIRONMENTS.staging) });
  await removeReported({ sql: w.sql, config: w.config, number: "8", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log });
  // The fake returns `photo_urls` whether or not the statement asks for it, so the SELECT's own text is pinned: one without
  // `v.photo_urls` would see only the first photo (it is also `stream_url`) in production.
  const select = w.statements.find(({ text }) => text.startsWith("SELECT r.id, r.target_video_id"));
  assert.ok(select, "remove reads the report with its SELECT");
  assert.match(select.text, /v\.photo_urls/);
  assert.deepEqual(w.deletions.map((entry) => entry.key), [1, 2, 3].map((n) => `photos/${PHOTO_POST}/0${n}.jpg`));
  assert.ok(!w.db.clips.some((clip) => clip.id === PHOTO_POST));
});

test("a failed object delete in remove throws and the row statement never runs", async () => {
  const w = world("staging", { deleteResult: () => "error: not logged in" });
  await assert.rejects(
    removeReported({ sql: w.sql, config: w.config, number: "1", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log }),
    (error) => /1 object delete/.test(error.message) && /re-run/.test(error.message),
  );
  assert.ok(!w.events.includes("delete-clip-row"));
  assert.ok(w.db.clips.some((clip) => clip.id === CLIP_MP4));
});

test("remove of a comment report deletes the comment row only", async () => {
  const w = world("production");
  await removeReported({ sql: w.sql, config: w.config, number: "2", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log });
  assert.deepEqual(w.events, ["select-report", "confirm(remove production)", "delete-comment-row"]);
  assert.deepEqual(w.deletions, []);
  assert.deepEqual(w.db.comments, []);
  assert.equal(w.db.clips.length, 3);
});

test("a refused phrase in remove deletes nothing", async () => {
  const w = world("production", { confirmFails: true });
  await assert.rejects(
    removeReported({ sql: w.sql, config: w.config, number: "1", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log }),
    UsageError,
  );
  assert.deepEqual(w.events, ["select-report", "confirm(remove production)"]);
  assert.deepEqual(writes(w), []);
  assert.deepEqual(w.deletions, []);
});

test("remove of a person report is refused with 'use ban' before anything is asked or written", async () => {
  const w = world();
  await assert.rejects(
    removeReported({ sql: w.sql, config: w.config, number: "4", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log }),
    (error) => error instanceof UsageError && error.message.includes("use ban @alice"),
  );
  assert.deepEqual(w.events, ["select-report"]);
  assert.deepEqual(w.deletions, []);
});

test("remove of an unknown number says so and asks and writes nothing", async () => {
  const w = world();
  await assert.rejects(
    removeReported({ sql: w.sql, config: w.config, number: "99", confirm: w.confirm, deleteObject: w.deleteObject, log: w.log }),
    (error) => error instanceof UsageError && /no report #99/.test(error.message),
  );
  assert.deepEqual(w.events, ["select-report"]);
});

test("remove and dismiss refuse a number that is not a report number before any statement", async () => {
  for (const number of ["", "0", "-1", "1.5", "12abc", "1; DROP TABLE reports"]) {
    const w = world();
    await assert.rejects(
      removeReported({ sql: w.sql, config: w.config, number, confirm: w.confirm, deleteObject: w.deleteObject, log: w.log }),
      UsageError,
      JSON.stringify(number),
    );
    await assert.rejects(dismissReports({ sql: w.sql, number, log: w.log }), UsageError, JSON.stringify(number));
    assert.deepEqual(w.statements, []);
  }
});

// ---------------------------------------------------------------- dismiss

test("dismiss closes every open report on the same target in one UPDATE and asks nothing", async () => {
  const w = world();
  await dismissReports({ sql: w.sql, number: "3", log: w.log });
  assert.deepEqual(w.events, ["dismiss"]);
  assert.equal(w.statements.length, 1);
  const closed = w.db.reports.filter((report) => report.dismissed_at !== null).map((report) => report.id).sort();
  assert.deepEqual(closed, ["1", "3", "5", "6"], "reports 1, 3 and 6 are on the same clip; 5 was dismissed already");
  assert.ok(w.db.reports.find((report) => report.id === "5").dismissed_at.getTime() === at(6).getTime(), "5 keeps its time");
  assert.match(w.output(), /3 report/);
});

test("dismiss of an unknown or already dismissed number says nothing was open", async () => {
  const w = world();
  await dismissReports({ sql: w.sql, number: "99", log: w.log });
  assert.match(w.output(), /no open report/);
});

// ---------------------------------------------------------------- ban

const banInput = (w, handle = "@alice") => ({
  sql: w.sql,
  config: w.config,
  handle,
  confirm: w.confirm,
  deleteObject: w.deleteObject,
  log: w.log,
});

test("ban shows the account, asks its phrase, then writes the deny row, deletes every object, then the account", async () => {
  const w = world("staging");
  await banAccount(banInput(w));
  assert.deepEqual(w.events, [
    "select-account",
    "select-clips",
    "select-voice",
    "confirm(ban staging)",
    "insert-ban",
    "delete-objects",
    "delete-account",
  ]);
  const shown = w.logs.slice(0, w.logs.findIndex((line) => /deny row written/.test(line))).join("\n");
  assert.match(shown, /ban @alice/);
  assert.match(shown, /clips\s+2/);
  assert.match(shown, /comments\s+1/);
  assert.match(shown, /reports against\s+5/);
  assert.ok(shown.includes("    chat audio       2"), shown);

  assert.deepEqual(w.db.bans.map(({ apple_sub, handle }) => ({ apple_sub, handle })), [
    { apple_sub: "apple.alice", handle: "@alice" },
  ]);
  const keys = w.deletions.map((entry) => entry.key);
  assert.equal(keys.length, 1 + 201 + 1 + 2, "the MP4, the HLS playlist and 200 segments, the avatar and two recordings");
  assert.equal(keys[0], `videos/${CLIP_MP4}.mp4`);
  assert.equal(keys[1], `videos/${CLIP_HLS}/master.m3u8`);
  assert.equal(keys.at(-3), `avatars/${AVATAR}.jpg`);
  assert.deepEqual(keys.slice(-2), [AUDIO_SENT, AUDIO_RECEIVED], "what she sent and what she received, oldest first");
  assert.ok(!keys.includes(AUDIO_OTHERS), "Bob and Carol's own conversation is not hers");
  assert.ok(w.db.messages.every((row) => row.conversation_id === CHAT_BOB_CAROL), "her conversation went with her");
  assert.ok(w.deletions.every((entry) => entry.bucket === w.config.bucket));
  assert.ok(!w.db.users.some((user) => user.id === ALICE));
  assert.ok(!w.db.clips.some((clip) => clip.owner_user_id === ALICE));
  assert.equal(w.db.clips.length, 1, "Bob's clip stays");
});

test("ban takes every photo of the account's photo posts with the rest of its objects", async () => {
  const w = world("staging", { mutate: addPhotoPost(ENVIRONMENTS.staging) });
  await banAccount(banInput(w));
  const keys = w.deletions.map((entry) => entry.key);
  for (const n of [1, 2, 3]) assert.ok(keys.includes(`photos/${PHOTO_POST}/0${n}.jpg`), `photo ${n}`);
  assert.equal(keys.length, 1 + 201 + 3 + 1 + 2, "the MP4, the HLS playlist and 200 segments, 3 photos, the avatar and two recordings");
});

test("ban in production asks the production phrase", async () => {
  const w = world("production");
  await banAccount(banInput(w));
  assert.ok(w.events.includes("confirm(ban production)"), w.events.join(","));
});

test("ban reads the handle the way the Worker does: with or without @, any case", async () => {
  const w = world();
  await banAccount(banInput(w, " Alice "));
  assert.deepEqual(w.statements[0].values, ["@alice"]);
  assert.ok(!w.db.users.some((user) => user.id === ALICE));
  const bad = world();
  await assert.rejects(banAccount(banInput(bad, "@no spaces")), UsageError);
  assert.deepEqual(bad.statements, []);
});

test("a refused phrase in ban writes and deletes nothing", async () => {
  const w = world("production", { confirmFails: true });
  await assert.rejects(banAccount(banInput(w)), UsageError);
  assert.deepEqual(w.events, ["select-account", "select-clips", "select-voice", "confirm(ban production)"]);
  assert.deepEqual(writes(w), []);
  assert.deepEqual(w.deletions, []);
  assert.deepEqual(w.db.bans, []);
});

test("RF 5: a failed object delete in ban keeps the account and clips, keeps the deny row, and says a re-run finishes it", async () => {
  const w = world("staging", { deleteResult: (key) => (key.startsWith("avatars/") ? "error: network" : "deleted") });
  await assert.rejects(
    banAccount(banInput(w)),
    (error) => /1 object delete/.test(error.message) && /ban @alice/.test(error.message) && /again/.test(error.message),
  );
  assert.ok(!w.events.includes("delete-account"));
  assert.ok(w.db.users.some((user) => user.id === ALICE));
  assert.equal(w.db.clips.filter((clip) => clip.owner_user_id === ALICE).length, 2);
  assert.equal(w.db.bans.length, 1, "sign-in is already refused");
});

test("RF 5: the re-run of a ban stopped halfway finds the account, adds no second deny row and finishes", async () => {
  let failing = true;
  const w = world("staging", { deleteResult: () => (failing ? "error: network" : "deleted") });
  await assert.rejects(banAccount(banInput(w)));
  failing = false;
  w.events.length = 0;
  await banAccount(banInput(w));
  assert.deepEqual(w.events, [
    "select-account",
    "select-clips",
    "select-voice",
    "confirm(ban staging)",
    "insert-ban",
    "delete-objects",
    "delete-account",
  ]);
  assert.equal(w.db.bans.length, 1, "one deny row");
  assert.match(w.output(), /already on the deny list/);
  assert.ok(!w.db.users.some((user) => user.id === ALICE));
});

test("RF 5: a handle already gone with a deny row says 'already banned', asks nothing and writes nothing", async () => {
  const w = world("staging", {
    mutate: (db) => {
      db.bans.push({ apple_sub: "apple.gone", handle: "@gone", banned_at: at(40) });
    },
  });
  await banAccount(banInput(w, "@gone"));
  assert.deepEqual(w.events, ["select-account", "select-ban"]);
  assert.match(w.output(), /@gone is already banned/);
  assert.deepEqual(writes(w), []);
  assert.deepEqual(w.deletions, []);
});

test("RF 5: a handle with no account and no deny row says so, asks nothing and writes nothing", async () => {
  const w = world();
  await assert.rejects(
    banAccount(banInput(w, "@nobody")),
    (error) => error instanceof UsageError && /no account @nobody/.test(error.message),
  );
  assert.deepEqual(w.events, ["select-account", "select-ban"]);
  assert.deepEqual(writes(w), []);
  assert.deepEqual(w.deletions, []);
});

test("ban of an account with no clips, no avatar and no voice message writes the row and deletes the account", async () => {
  const w = world("staging", { mutate: (db) => (db.messages = db.messages.filter((row) => row.id !== "m4")) });
  await banAccount(banInput(w, "@carol"));
  assert.deepEqual(w.deletions, []);
  assert.deepEqual(w.events, [
    "select-account",
    "select-clips",
    "select-voice",
    "confirm(ban staging)",
    "insert-ban",
    "delete-account",
  ]);
  assert.ok(w.output().includes("    chat audio       0"), w.output());
  assert.ok(!w.db.users.some((user) => user.handle === "@carol"));
});

test("ban deletes the voice audio of both directions before the account statement runs", async () => {
  const w = world("staging", { mutate: (db) => (db.messages = db.messages.filter((row) => row.id !== "m4")) });
  const order = [];
  const deleteObject = async (bucket, key) => {
    order.push(key.startsWith("chat-audio/") ? `audio ${key}` : "object");
    return w.deleteObject(bucket, key);
  };
  const sql = async (strings, ...values) => {
    const result = await w.sql(strings, ...values);
    if (w.events.at(-1) === "delete-account") order.push("account");
    return result;
  };
  await banAccount({ ...banInput(w, "@bob"), sql, deleteObject });
  assert.deepEqual(order, ["object", `audio ${AUDIO_SENT}`, `audio ${AUDIO_RECEIVED}`, "account"],
    "Bob's clip, then what Alice sent him and what he sent her, then his account");
  assert.ok(w.output().includes("    chat audio       2"), w.output());
  assert.deepEqual(w.db.messages, [], "the cascade took the rows of the conversation");
});

test("a failed audio delete in ban stops before any account statement and keeps the deny row", async () => {
  const w = world("staging", { deleteResult: (key) => (key === AUDIO_RECEIVED ? "error: network" : "deleted") });
  await assert.rejects(
    banAccount(banInput(w)),
    (error) => /1 object delete/.test(error.message) && /ban @alice/.test(error.message) && /again/.test(error.message),
  );
  assert.ok(!w.events.includes("delete-account"));
  assert.ok(!writes(w).some(({ text }) => text.startsWith("WITH deleted_clips")), "no account SQL ran");
  assert.ok(w.db.users.some((user) => user.id === ALICE));
  assert.equal(w.db.messages.filter((row) => row.conversation_id === CHAT_ALICE_BOB).length, 3, "the rows stay to list the keys again");
  assert.equal(w.db.bans.length, 1, "sign-in is already refused");
});

test("the ban's account delete is the statement of deleteUserAndClips, word for word", async () => {
  const source = readFileSync(path.join(BACKEND_DIR, "src", "db", "accountDeletion.ts"), "utf8");
  const match = /export async function deleteUserAndClips\([\s\S]*?await sql`([\s\S]*?)`;/.exec(source);
  assert.ok(match, "deleteUserAndClips and its sql`…` statement were found");
  const original = fold(match[1].replace(/\$\{[^}]*\}/g, "?"));
  assert.match(original, /^WITH deleted_clips AS \( DELETE FROM feed_videos .* \) DELETE FROM app_users /);

  const w = world();
  await banAccount(banInput(w));
  const copy = w.statements.find(({ text }) => text.startsWith("WITH deleted_clips"));
  assert.equal(copy.text, original);
  assert.deepEqual(copy.values, [ALICE, ALICE]);
});

test("the ban's voice listing is the statement of listVoiceKeysForDeletion, less its LIMIT and its total", async () => {
  // Compared: the whole statement of the Worker's listing (the join, the person's side of the conversation, the
  // `audio_key IS NOT NULL` filter and the order), with each ${…} as `?`. Left out on purpose, and only these two: the
  // `count(*) OVER () AS total` column (the Worker reports a total; the script needs only the keys) and the `LIMIT ?` (the
  // Worker has a subrequest budget; the script has none and deletes every key).
  const source = readFileSync(path.join(BACKEND_DIR, "src", "db", "accountDeletion.ts"), "utf8");
  const match = /export async function listVoiceKeysForDeletion\([\s\S]*?await sql`([\s\S]*?)`\)/.exec(source);
  assert.ok(match, "listVoiceKeysForDeletion and its sql`…` statement were found");
  const original = fold(match[1].replace(/\$\{[^}]*\}/g, "?"));
  assert.match(original, /^SELECT m\.audio_key, count\(\*\) OVER \(\) AS total FROM chat_messages m /);
  assert.match(original, / LIMIT \?$/);
  const expected = original.replace("m.audio_key, count(*) OVER () AS total", "m.audio_key").replace(/ LIMIT \?$/, "");

  const w = world();
  await banAccount(banInput(w));
  const copy = w.statements.find(({ text }) => text.startsWith("SELECT m.audio_key"));
  assert.equal(copy.text, expected);
  assert.deepEqual(copy.values, [ALICE]);
});

// ---------------------------------------------------------------- bans and unban

test("bans prints the handle stored at ban time and the date, and no Apple id", async () => {
  const w = world("staging", {
    mutate: (db) => db.bans.push({ apple_sub: "apple.gone", handle: "@gone", banned_at: at(40) }),
  });
  await listBans({ sql: w.sql, log: w.log });
  assert.deepEqual(w.events, ["select-bans"]);
  assert.match(w.output(), /@gone/);
  assert.match(w.output(), /2026-11-28 09:40/);
  assert.ok(!w.output().includes("apple.gone"));
});

test("bans with none says so", async () => {
  const w = world();
  await listBans({ sql: w.sql, log: w.log });
  assert.match(w.output(), /no banned accounts/);
});

test("unban deletes that row and says so, or says there is none", async () => {
  const w = world("staging", {
    mutate: (db) => db.bans.push({ apple_sub: "apple.gone", handle: "@gone", banned_at: at(40) }),
  });
  const result = await unbanAccount({ sql: w.sql, handle: "@gone", log: w.log });
  assert.deepEqual(w.events, ["unban"]);
  assert.deepEqual(w.db.bans, []);
  assert.deepEqual(result, { removed: 1, remaining: 0 });
  assert.match(w.output(), /@gone may sign in again \(1 deny row removed, none left under this handle\)/);

  const again = world();
  assert.deepEqual(await unbanAccount({ sql: again.sql, handle: "@gone", log: again.log }), { removed: 0, remaining: 0 });
  assert.match(again.output(), /@gone is not banned/);
});

test("unban removes ONLY the newest deny row under the handle, and says how many are left", async () => {
  // A banned person's handle can be taken by a new account that is banned too: two Apple ids under one handle. The spec says
  // unban removes one row, so it must never lift the second person's ban in the same run. The newest row is written first
  // here, so the order the rows were stored in is not what picks it.
  const w = world("staging", {
    mutate: (db) =>
      db.bans.push(
        { apple_sub: "apple.new", handle: "@dup", banned_at: at(50) },
        { apple_sub: "apple.old", handle: "@dup", banned_at: at(40) },
        { apple_sub: "apple.other", handle: "@other", banned_at: at(60) },
      ),
  });
  const kept = () => w.db.bans.map((ban) => ban.apple_sub).sort();

  const first = await unbanAccount({ sql: w.sql, handle: "@dup", log: w.log });
  assert.deepEqual(first, { removed: 1, remaining: 1 });
  assert.deepEqual(kept(), ["apple.old", "apple.other"], "the newest @dup row went, the older one and @other's stayed");
  assert.match(w.output(), /@dup may sign in again \(the newest deny row removed, 1 left under this handle: run unban @dup again/);

  const second = await unbanAccount({ sql: w.sql, handle: "@dup", log: w.log });
  assert.deepEqual(second, { removed: 1, remaining: 0 });
  assert.deepEqual(kept(), ["apple.other"], "the next run lifts the older row");

  const third = await unbanAccount({ sql: w.sql, handle: "@dup", log: w.log });
  assert.deepEqual(third, { removed: 0, remaining: 0 });
  assert.deepEqual(kept(), ["apple.other"], "a handle with no row left changes nothing");
  assert.match(w.output(), /@dup is not banned: nothing to do/);
});

test("unban is one statement that picks the newest row by banned_at and deletes it by its key, never by the handle", async () => {
  const w = world("staging", {
    mutate: (db) => db.bans.push({ apple_sub: "apple.gone", handle: "@gone", banned_at: at(40) }),
  });
  await unbanAccount({ sql: w.sql, handle: "@Gone", log: w.log });
  assert.equal(w.statements.length, 1, "one statement: a lost connection cannot leave it half done");
  const [{ text, values }] = w.statements;
  assert.deepEqual(values, ["@gone", "@gone"], "the handle as the Worker stores it, once for the row and once for the count");
  assert.match(text, /^WITH newest AS \( SELECT apple_sub FROM banned_apple_subs WHERE handle = \? ORDER BY banned_at DESC, apple_sub DESC LIMIT 1 \)/);
  assert.match(text, /DELETE FROM banned_apple_subs WHERE apple_sub IN \(SELECT apple_sub FROM newest\) RETURNING 1/);
  assert.doesNotMatch(text, /DELETE FROM banned_apple_subs WHERE handle/, "a delete by handle would remove every row under it");
  // The row the statement deletes is still in the table the final SELECT reads, so the rows left are the count minus it.
  assert.match(text, /\(\(SELECT count\(\*\) FROM banned_apple_subs WHERE handle = \?\) - \(SELECT count\(\*\) FROM removed\)\)::int AS remaining/);
  assert.ok(!w.output().includes("apple.gone"), "no Apple id is printed");
});

// ---------------------------------------------------------------- phrases and secrets

test("each environment has its own remove and ban phrases", () => {
  assert.equal(ENVIRONMENTS.staging.confirm.remove, "remove staging");
  assert.equal(ENVIRONMENTS.staging.confirm.ban, "ban staging");
  assert.equal(ENVIRONMENTS.production.confirm.remove, "remove production");
  assert.equal(ENVIRONMENTS.production.confirm.ban, "ban production");
});

test("nothing the commands print holds an Apple id", async () => {
  const w = world();
  await listReports({ sql: w.sql, all: true, log: w.log });
  await banAccount(banInput(w));
  await listBans({ sql: w.sql, log: w.log });
  assert.ok(!/apple\./.test(w.output()), w.output());
});
