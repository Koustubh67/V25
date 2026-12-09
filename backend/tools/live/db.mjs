// Writes multi-path updates under /live.
//   emulator   → REST PATCH to the local Database emulator (admin via `Authorization: Bearer owner`)
//   production → `firebase database:update /live <file> --force` with the owner's `firebase login`
// Writes are queued so they land in the order they were made.

import { spawn } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(here, "../../..");
// old: export const PROJECT = process.env.FIREBASE_PROJECT ?? "global-cricket-trivia";
export const PROJECT = process.env.FIREBASE_PROJECT ?? "lofomatix";
export const NAMESPACE = process.env.RTDB_NAMESPACE ?? `${PROJECT}-default-rtdb`;
export const EMULATOR = process.env.FIREBASE_DATABASE_EMULATOR_HOST ?? "127.0.0.1:9000";

function runFirebase(args) {
  return new Promise((resolvePromise, reject) => {
    const child = spawn("firebase", args, { cwd: ROOT, stdio: ["ignore", "pipe", "pipe"] });
    let output = "";
    child.stdout.on("data", (d) => (output += d));
    child.stderr.on("data", (d) => (output += d));
    child.on("error", (error) => reject(new Error(`Couldn't run the firebase CLI: ${error.message}`)));
    child.on("close", (code) =>
      code === 0 ? resolvePromise(output) : reject(new Error(`firebase ${args[0]} failed (are you logged in? run \`firebase login\`)\n${output.trim()}`)),
    );
  });
}

export function createLiveWriter({ emulator = false } = {}) {
  let queue = Promise.resolve();

  async function patchEmulator(updates) {
    const url = `http://${EMULATOR}/live.json?ns=${encodeURIComponent(NAMESPACE)}`;
    const response = await fetch(url, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", Authorization: "Bearer owner" },
      body: JSON.stringify(updates),
    });
    if (!response.ok) throw new Error(`Emulator write failed: ${response.status} ${await response.text()}`);
  }

  async function patchProduction(updates) {
    const dir = mkdtempSync(join(tmpdir(), "cricket-live-"));
    const file = join(dir, "update.json");
    try {
      writeFileSync(file, JSON.stringify(updates));
      await runFirebase(["database:update", "/live", file, "--project", PROJECT, "--force"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }

  return {
    target: emulator ? `emulator ${EMULATOR} (${NAMESPACE})` : `production (${PROJECT})`,
    /** Applies { "matches/x": {...}, "commentary/x/id": {...} | null } at /live. Empty updates are skipped. */
    update(updates) {
      if (!updates || Object.keys(updates).length === 0) return queue;
      const run = () => (emulator ? patchEmulator(updates) : patchProduction(updates));
      queue = queue.then(run, run);
      return queue;
    },
  };
}
