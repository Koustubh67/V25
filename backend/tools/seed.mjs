// Validates the question bank and uploads it to /questions.
//
//   npm run seed:check      validate content/questions.json only
//   npm run seed:emulator   upload to the local Database emulator (firebase emulators:start --only auth,database)
//   npm run seed            upload to production with your `firebase login` credentials
//
// /questions mirrors the file exactly (removed questions disappear). Answer stats live in /questionStats
// and are kept.

import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(here, "../..");
const QUESTIONS_FILE = resolve(ROOT, "content/questions.json");
// old: const PROJECT = process.env.FIREBASE_PROJECT ?? "global-cricket-trivia";
const PROJECT = process.env.FIREBASE_PROJECT ?? "lofomatix";
const NAMESPACE = process.env.RTDB_NAMESPACE ?? `${PROJECT}-default-rtdb`;
const EMULATOR = process.env.FIREBASE_DATABASE_EMULATOR_HOST ?? "127.0.0.1:9000";

const CATEGORIES = new Set(["ICC", "International", "League", "Domestic", "Records", "Legends", "Womens", "Laws"]);

export function validate(questions) {
  const problems = [];
  const ids = new Set();
  questions.forEach((q, index) => {
    const where = `#${index} (${q.id ?? "no id"})`;
    if (!/^[a-z0-9_]{1,64}$/.test(q.id ?? "")) problems.push(`${where}: id must be 1–64 lowercase letters, digits or _`);
    if (ids.has(q.id)) problems.push(`${where}: duplicate id`);
    ids.add(q.id);
    if (!q.prompt?.trim()) problems.push(`${where}: missing prompt`);
    if (!Array.isArray(q.options) || q.options.length !== 4) problems.push(`${where}: needs exactly 4 options`);
    else if (new Set(q.options.map((o) => String(o).trim().toLowerCase())).size !== 4) problems.push(`${where}: options must be unique`);
    if (!Number.isInteger(q.correctIndex) || q.correctIndex < 0 || q.correctIndex > 3) problems.push(`${where}: correctIndex must be 0–3`);
    if (!Number.isInteger(q.difficulty) || q.difficulty < 1 || q.difficulty > 5) problems.push(`${where}: difficulty must be 1–5`);
    if (!CATEGORIES.has(q.category)) problems.push(`${where}: unknown category "${q.category}"`);
    if (!q.explanation?.trim()) problems.push(`${where}: missing explanation`);
  });
  return problems;
}

/** The /questions node: keyed by id, matching the Swift `Question` decoder. */
export function toDatabase(questions) {
  return Object.fromEntries(
    questions.map((q) => [
      q.id,
      {
        prompt: q.prompt,
        options: q.options,
        correctIndex: q.correctIndex,
        explanation: q.explanation,
        category: q.category,
        ...(q.leagueTag ? { leagueTag: q.leagueTag } : {}),
        ...(q.countryTags?.length ? { countryTags: q.countryTags } : {}),
        difficulty: q.difficulty,
        active: q.active ?? true,
      },
    ]),
  );
}

async function uploadToEmulator(node) {
  const url = `http://${EMULATOR}/questions.json?ns=${encodeURIComponent(NAMESPACE)}`;
  const response = await fetch(url, {
    method: "PUT",
    headers: { "Content-Type": "application/json", Authorization: "Bearer owner" },
    body: JSON.stringify(node),
  });
  if (!response.ok) throw new Error(`Emulator upload failed: ${response.status} ${await response.text()}`);
  console.log(`✔ Uploaded to the emulator (${EMULATOR}, namespace ${NAMESPACE})`);
}

function uploadToProduction(node) {
  const dir = mkdtempSync(join(tmpdir(), "cricket-seed-"));
  const file = join(dir, "questions.json");
  try {
    writeFileSync(file, JSON.stringify(node));
    const result = spawnSync("firebase", ["database:set", "/questions", file, "--project", PROJECT, "--force"], {
      cwd: ROOT,
      stdio: "inherit",
    });
    if (result.status !== 0) throw new Error("firebase database:set failed (are you logged in? run `firebase login`)");
    console.log(`✔ Uploaded to production (${PROJECT})`);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

async function main() {
  const args = new Set(process.argv.slice(2));
  const questions = JSON.parse(readFileSync(QUESTIONS_FILE, "utf8"));

  const problems = validate(questions);
  if (problems.length > 0) {
    console.error(`✖ ${problems.length} problem(s) in ${QUESTIONS_FILE}:\n  ${problems.join("\n  ")}`);
    process.exit(1);
  }
  const byDifficulty = [1, 2, 3, 4, 5].map((d) => `${d}★ ${questions.filter((q) => q.difficulty === d).length}`);
  const answerSpread = [0, 1, 2, 3].map((i) => `${"ABCD"[i]} ${questions.filter((q) => q.correctIndex === i).length}`);
  console.log(`✔ ${questions.length} questions valid · ${byDifficulty.join(" · ")} · answers ${answerSpread.join(" ")}`);

  const node = toDatabase(questions);
  if (args.has("--emulator")) await uploadToEmulator(node);
  else if (args.has("--production")) uploadToProduction(node);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((error) => {
    console.error(`✖ ${error.message}`);
    process.exit(1);
  });
}
