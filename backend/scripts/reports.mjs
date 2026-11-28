#!/usr/bin/env node
/**
 * The owner's side of report and block, for ONE environment:
 *
 *   npm run reports -- --env <staging|production> list [--all]
 *   npm run reports -- --env <env> remove <n>       removes the clip or comment report <n> points at (phrase `remove <env>`)
 *   npm run reports -- --env <env> dismiss <n>      closes every open report on that target
 *   npm run reports -- --env <env> ban @handle      denies the Apple ID, deletes the files, then the account (phrase `ban <env>`)
 *   npm run reports -- --env <env> bans             lists the denied accounts by the handle stored at ban time
 *   npm run reports -- --env <env> unban @handle    removes the NEWEST deny row under that handle, says how many are left
 *
 * The database comes from the environment's vars file (backend/.dev.vars.<env>) and nowhere else, and the banner
 * names the target before anything runs. `remove` and `ban` show what they will delete and ask for their phrase (typed,
 * or passed with --confirm when there is no terminal) before they write anything. If an object delete fails the rows
 * are kept and a re-run finishes (scripts/lib/reports.mjs holds the order). Objects go through
 * `wrangler r2 object delete --remote`, one process per key (an HLS clip tries 201 keys). Every failed delete counts as a
 * failure, a key that is not there included (scripts/lib/r2.mjs says why): how wrangler answers a delete of an ABSENT key
 * is not known, and if R2 refuses it, `remove` or `ban` of an HLS clip with fewer than 200 segments tries every key,
 * counts each absent one as a failure and then stops with the rows kept, until that refusal can be told apart from a
 * real failure.
 */

import { execFile } from "node:child_process";
import { promisify } from "node:util";

import { neon, neonConfig } from "@neondatabase/serverless";
import ws from "ws";

import { deleteR2Object } from "./lib/r2.mjs";
import { banAccount, dismissReports, listBans, listReports, removeReported, unbanAccount } from "./lib/reports.mjs";
import { BACKEND_DIR, UsageError, banner, confirm, loadVars, parseCli, runCli } from "./lib/targets.mjs";

neonConfig.webSocketConstructor = ws;

const execFileAsync = promisify(execFile);
const runNpx = (args) => execFileAsync("npx", args, { cwd: BACKEND_DIR });

/** Each command and the argument it takes (null for none). */
const COMMANDS = {
  list: null,
  remove: "<n>",
  dismiss: "<n>",
  ban: "@handle",
  bans: null,
  unban: "@handle",
};

function usage() {
  return Object.entries(COMMANDS)
    .map(([command, argument]) => (argument ? `${command} ${argument}` : command === "list" ? "list [--all]" : command))
    .join(" | ");
}

async function main() {
  const { name, config, values, positionals } = parseCli(
    process.argv.slice(2),
    { all: { type: "boolean" } },
    { maxPositionals: 2 },
  );
  const [command, argument] = positionals;
  if (command === undefined || !Object.hasOwn(COMMANDS, command)) {
    throw new UsageError(`${command === undefined ? "a command is required" : `unknown command "${command}"`} — use one of: ${usage()}`);
  }
  if (COMMANDS[command] !== null && argument === undefined) {
    throw new UsageError(`${command} needs ${COMMANDS[command]}`);
  }
  if (COMMANDS[command] === null && argument !== undefined) {
    throw new UsageError(`unexpected argument "${argument}"`);
  }
  if (values.all === true && command !== "list") {
    throw new UsageError("--all goes with list only");
  }

  const databaseUrl = loadVars(config).DATABASE_URL;
  if (!databaseUrl) {
    throw new UsageError(`DATABASE_URL is missing in ${config.varsFile}`);
  }
  console.log(banner({ name, config, action: `reports ${command}`, databaseUrl }));

  const sql = neon(databaseUrl);
  const log = console.log;
  const ask = (phrase) => confirm({ phrase, flag: values.confirm });
  const deleteObject = (bucket, key) => deleteR2Object({ run: runNpx, bucket, key });

  switch (command) {
    case "list":
      await listReports({ sql, all: values.all === true, log });
      break;
    case "remove":
      await removeReported({ sql, config, number: argument, confirm: ask, deleteObject, log });
      break;
    case "dismiss":
      await dismissReports({ sql, number: argument, log });
      break;
    case "ban":
      await banAccount({ sql, config, handle: argument, confirm: ask, deleteObject, log });
      break;
    case "bans":
      await listBans({ sql, log });
      break;
    case "unban":
      await unbanAccount({ sql, handle: argument, log });
      break;
  }
}

runCli(main);
