// Runs the report-and-block tests (every test/moderation/*.test.ts) with node:test. The tests and the Worker code are
// bundled with esbuild into the OS temp directory, and @neondatabase/serverless is swapped for a programmable fake so no
// database connection is ever made. test/moderation/support.ts holds what the test files share; it is not a test file.
//
// Usage: npm run test:moderation

import { spawnSync } from "node:child_process";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { build } from "esbuild";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const testDir = path.join(root, "test", "moderation");
const fakeNeon = path.join(root, "test", "fakes", "neon.ts");

const useFakeNeon = {
  name: "fake-neon",
  setup(b) {
    b.onResolve({ filter: /^@neondatabase\/serverless$/ }, () => ({ path: fakeNeon }));
  },
};

// Found when the runner runs, so a later task that adds a test file adds no entry here.
const names = (await readdir(testDir)).filter((name) => /\.test\.ts$/.test(name)).sort();
if (names.length === 0) {
  console.error("no test/moderation/*.test.ts found");
  process.exit(1);
}

const outDir = await mkdtemp(path.join(tmpdir(), "marauders-moderation-"));
let exitCode = 1;
try {
  await build({
    entryPoints: names.map((name) => path.join(testDir, name)),
    outdir: outDir,
    outExtension: { ".js": ".mjs" },
    bundle: true,
    platform: "node",
    format: "esm",
    target: "node22",
    tsconfig: path.join(root, "tsconfig.json"),
    plugins: [useFakeNeon],
    logLevel: "warning",
  });
  // The rate-limit tests fix the clock with node:test's mock timers, which Node still calls experimental and warns about
  // on every run; the flag keeps that one warning out of the output.
  const result = spawnSync(
    process.execPath,
    ["--disable-warning=ExperimentalWarning", "--test", ...names.map((name) => path.join(outDir, name.replace(/\.ts$/, ".mjs")))],
    { stdio: "inherit" },
  );
  exitCode = result.status ?? 1;
} finally {
  await rm(outDir, { recursive: true, force: true });
}
process.exit(exitCode);
