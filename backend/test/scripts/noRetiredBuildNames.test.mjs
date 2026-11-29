// A scheme or a configuration that was renamed leaves "scheme not found" behind in every place that still names the old
// one: a command in a README or a CI file, a fastlane lane, a test's comment telling how to run it. A stale name breaks
// at the worst moment (a Jenkins run, a teammate following the docs). The app's scheme used to be "Marauders" and its
// configurations "Debug" and "Release"; from 2026-11-20 to 2026-11-29 there were two schemes, "Marauders Staging" and
// "Marauders Production", over the configurations "Debug-Staging" and "Release-Production"
// (docs/superpowers/specs/2026-11-20-app-environments-design.md); since 2026-11-29 the Staging build is gone (the Fourth
// amendment of docs/adr/010-environments.md): one scheme, "Marauders Production", and the configurations "Debug" (the
// one the tests use) and "Release-Production". This test reads the places where such commands are written down (the
// README, ARCHITECTURE.md, the CI files, the docs of the deployment, the scripts, the comments of the tests) and fails
// when one still names a retired scheme or configuration. iosEnvironments.test.mjs checks the project file itself.
//
// Usage: npm run test:scripts

import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import test from "node:test";

import { BACKEND_DIR } from "../../scripts/lib/targets.mjs";

const REPO = path.resolve(BACKEND_DIR, "..");

const PLACES = [
  "README.md", "ARCHITECTURE.md", "Jenkinsfile", "docs/ci-cd.md", "deployment", ".github",
  "Marauders-ios/fastlane", "Marauders-ios/Scripts", "Marauders-ios/MaraudersTests", "Marauders-ios/MaraudersUITests",
];
const TEXT_FILE = /\.(md|mjs|js|json|ya?ml|sh|rb|swift|py|txt|toml)$|(^|\/)(Jenkinsfile|Fastfile)$/;
const SKIPPED_FOLDERS = new Set(["node_modules", ".build", "build", "vendor", ".git"]);
const RETIRED = [
  { what: 'the scheme "Marauders"', pattern: /-scheme\s+(?:"Marauders"|'Marauders'|Marauders(?![\w.-]))/ },
  // The Ruby and Groovy forms: `scheme: "Marauders"`, `TEST_SCHEME = "Marauders"`. A scheme that is not there fails in
  // Jenkins with "scheme not found", and the command-line form above does not see these.
  { what: 'the scheme "Marauders" given to a variable or an argument', pattern: /\w*(?:scheme|Scheme|SCHEME)\w*\s*[:=]\s*["']Marauders["']/ },
  // The Staging build was removed on 2026-11-29. Its scheme and its configuration (renamed Debug) must not come back
  // into a command, a lane or a doc: "scheme not found" at the worst moment.
  { what: 'the scheme "Marauders Staging", removed on 2026-11-29', pattern: /Marauders Staging/ },
  { what: 'the configuration "Debug-Staging", now "Debug"', pattern: /Debug-Staging/ },
  // "Debug" is the current name again (the tests' configuration), so only "Release" is retired.
  { what: 'the configuration "Release"', pattern: /-configuration\s+(?:"Release"|'Release'|Release(?![\w.-]))/ },
  { what: 'a configuration "Release" given to gym or kept in a constant', pattern: /\w*(?:configuration|Configuration|CONFIGURATION)\w*\s*[:=]\s*["']Release["']/ },
];

/** Yields the repo-relative path of every file under `entry` (a file or a folder; a missing entry yields nothing) that TEXT_FILE accepts, skipping SKIPPED_FOLDERS. */
function* textFiles(entry) {
  const full = path.join(REPO, entry);
  if (!existsSync(full)) return;
  if (statSync(full).isFile()) {
    if (TEXT_FILE.test(entry)) yield entry;
    return;
  }
  for (const name of readdirSync(full)) {
    if (!SKIPPED_FOLDERS.has(name)) yield* textFiles(path.join(entry, name));
  }
}

function retiredNames(line) {
  return RETIRED.filter(({ pattern }) => pattern.test(line)).map(({ what }) => what);
}

test("the scan flags the retired names and accepts the new ones", () => {
  for (const line of [
    "xcodebuild test -scheme Marauders -destination x", "(`xcodebuild test -scheme Marauders`)", '-scheme "Marauders"',
    "-scheme Marauders \\", "-scheme Marauders Production", "-configuration Release -destination x", '-configuration "Release"',
    'gym(configuration: "Release")',
    // The Ruby and Groovy forms: a constant, a keyword argument, a variable in the Jenkinsfile.
    'TEST_SCHEME = "Marauders"', "RELEASE_SCHEME = 'Marauders'", 'scheme: "Marauders",', '    scheme: "Marauders"', 'SCHEME="Marauders"',
    'RELEASE_CONFIGURATION = "Release"', "CONFIGURATION = 'Release'", 'build_configuration: "Release"',
    // The Staging build, removed on 2026-11-29: its scheme and its configuration, in every spelling a command takes.
    '-scheme "Marauders Staging"', "-scheme 'Marauders Staging'", "-scheme Marauders Staging", 'TEST_SCHEME = "Marauders Staging"',
    "-configuration Debug-Staging", '-configuration "Debug-Staging"', 'TEST_CONFIGURATION = "Debug-Staging"',
  ]) {
    assert.notEqual(retiredNames(line).length, 0, line);
  }
  for (const line of [
    '-scheme "Marauders Production"', "-scheme 'Marauders Production'", '"-scheme #{SCHEME}"', "-configuration Release-Production",
    "-configuration Debug", '-configuration "Debug"', "configuration: RELEASE_CONFIGURATION", "-only-testing:MaraudersTests", "-project Marauders.xcodeproj",
    'SCHEME                = "Marauders Production"', 'RELEASE_CONFIGURATION = "Release-Production"', "scheme: SCHEME,",
    'scheme: "Marauders Production"', 'scheme = "MaraudersTests"', 'TEST_CONFIGURATION = "Debug"',
    "# The project and the ipa are named Marauders. The app has one scheme, Marauders Production:",
  ]) {
    assert.deepEqual(retiredNames(line), [], line);
  }
});

test("no written-down command names a retired scheme or configuration", () => {
  const violations = [];
  for (const place of PLACES) {
    for (const file of textFiles(place)) {
      readFileSync(path.join(REPO, file), "utf8").split("\n").forEach((line, index) => {
        for (const what of retiredNames(line)) violations.push(`${file}:${index + 1}: ${what}: ${line.trim().slice(0, 100)}`);
      });
    }
  }
  assert.deepEqual(violations, []);
});
