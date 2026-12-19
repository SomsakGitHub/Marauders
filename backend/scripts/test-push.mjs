// Runs the push tests (the files listed below, all in test/push) with node:test. The tests and the Worker code are bundled
// with esbuild into the OS temp directory, and @neondatabase/serverless is swapped for a programmable fake so no database
// connection is ever made. No test reaches Apple: the APNs sender takes the fetch that each test hands it.
//
// Usage: npm run test:push

import { spawnSync } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { build } from "esbuild";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const fakeNeon = path.join(root, "test", "fakes", "neon.ts");

const useFakeNeon = {
  name: "fake-neon",
  setup(b) {
    b.onResolve({ filter: /^@neondatabase\/serverless$/ }, () => ({ path: fakeNeon }));
  },
};

// A later task that adds a push test file adds it here.
const tests = ["test/push/apns.test.ts", "test/push/pushDevices.test.ts", "test/push/followPush.test.ts"];

const outDir = await mkdtemp(path.join(tmpdir(), "marauders-push-"));
let exitCode = 1;
try {
  await build({
    entryPoints: tests.map((file) => path.join(root, file)),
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
  const result = spawnSync(
    process.execPath,
    ["--test", ...tests.map((file) => path.join(outDir, path.basename(file).replace(/\.ts$/, ".mjs")))],
    { stdio: "inherit" },
  );
  exitCode = result.status ?? 1;
} finally {
  await rm(outDir, { recursive: true, force: true });
}
process.exit(exitCode);
