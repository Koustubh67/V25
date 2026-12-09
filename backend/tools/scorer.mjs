// Scorer console: a local web page for scoring a match ball by ball into /live.
//
//   npm run scorer                  writes to production with your `firebase login` (admin)
//   npm run scorer -- --emulator    writes to the local Database emulator
//   npm run scorer -- --port 4317
//   npm run scorer -- --state /tmp/my-state.json   use a different state file
//
// Open http://127.0.0.1:4317. State is saved to backend/.live-state/ after every action, so you can stop and
// restart the console mid-match. Only listens on 127.0.0.1.
// Writes /live/matches/{id}, /live/commentary/{id}/… and /live/scorecards/{id}/i{n} (PLAN.md P.3 + P.6).

import { createServer } from "node:http";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import * as engine from "./live/engine.mjs";
import { createLiveWriter } from "./live/db.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const emulator = args.includes("--emulator");
const portArg = args.indexOf("--port");
const PORT = portArg >= 0 ? Number(args[portArg + 1]) : Number(process.env.SCORER_PORT ?? 4317);
const STATE_DIR = resolve(here, "../.live-state");
const stateArg = args.indexOf("--state");
const STATE_FILE =
  stateArg >= 0 && args[stateArg + 1]
    ? resolve(process.cwd(), args[stateArg + 1])
    : resolve(STATE_DIR, `scorer.${emulator ? "emulator" : "production"}.json`);
const PAGE = readFileSync(resolve(here, "live/scorer.html"), "utf8");

const writer = createLiveWriter({ emulator });

// ---------------------------------------------------------------------------------------------------
// Persistent state: { currentId, matches: { [id]: engineState } }
// ---------------------------------------------------------------------------------------------------

function load() {
  if (!existsSync(STATE_FILE)) return { currentId: null, matches: {} };
  const saved = JSON.parse(readFileSync(STATE_FILE, "utf8"));
  for (const match of Object.values(saved.matches ?? {})) engine.normalizeState(match);
  return saved;
}

function save(store) {
  mkdirSync(dirname(STATE_FILE), { recursive: true });
  const tmp = `${STATE_FILE}.tmp`;
  writeFileSync(tmp, JSON.stringify(store));
  renameSync(tmp, STATE_FILE);
}

let store = load();

function view() {
  const s = store.matches[store.currentId];
  const base = {
    target: writer.target,
    emulator,
    currentId: s ? s.id : null,
    matches: Object.values(store.matches).map((m) => ({ id: m.id, title: m.title, status: m.status })),
  };
  if (!s) return base;
  const inn = s.innings.at(-1);
  const open = inn && !inn.closed;
  const nextBattingTeam = inn ? (inn.team === "home" ? "away" : "home") : "home";
  const battingSide = open ? inn.team : nextBattingTeam;
  const batted = open ? inn.batters.map((b) => b.name.toLowerCase()) : [];
  const cards = engine.renderScorecards(s);
  return {
    ...base,
    match: {
      id: s.id,
      teams: s.teams,
      format: s.format,
      maxOvers: s.maxOvers,
      node: engine.renderMatch(s),
      inningsOpen: Boolean(open),
      inningsCount: s.innings.length,
      nextBattingTeam,
      toss: s.toss ?? "",
      xi: s.xi ?? { home: [], away: [] },
      // Suggestions for the name boxes: batters still to come in, and the fielding side's XI.
      batterChoices: [
        ...(open ? inn.batters.filter((b) => b.retired && !b.out).map((b) => b.name) : []),
        ...(s.xi?.[battingSide] ?? []).filter((n) => !batted.includes(n.toLowerCase())),
      ],
      fielderChoices: s.xi?.[battingSide === "home" ? "away" : "home"] ?? [],
      scorecard: inn ? cards[`i${s.innings.length}`] : null,
      needBatter: Boolean(open && (inn.striker === null || inn.nonStriker === null)),
      needBowler: Boolean(open && inn.bowler === null),
      striker: open && inn.striker !== null ? inn.batters[inn.striker].name : null,
      nonStriker: open && inn.nonStriker !== null ? inn.batters[inn.nonStriker].name : null,
      bowlers: open ? inn.bowlers.map((b) => b.name) : [],
      lastOverBowler: open && inn.lastOverBowler !== null ? inn.bowlers[inn.lastOverBowler].name : null,
      freeHit: Boolean(open && inn.freeHit),
      canUndo: (s.history ?? []).length > 0,
      commentary: s.commentary.slice(-25).reverse().map(engine.renderEntry),
    },
  };
}

// ---------------------------------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------------------------------

function current() {
  const s = store.matches[store.currentId];
  if (!s) throw Object.assign(new Error("Create or select a match first"), { userFacing: true });
  return s;
}

/** Computes the next state, writes it to the database, then commits it locally. */
async function commit(prev, next) {
  await writer.update(engine.liveUpdates(prev, next));
  store = { ...store, currentId: next.id, matches: { ...store.matches, [next.id]: next } };
  save(store);
}

async function act(body) {
  const now = Date.now();
  switch (body.action) {
    case "create": {
      const startTime = body.startTime ? Date.parse(body.startTime) : undefined;
      const s = engine.createMatch({ ...body, startTime }, now);
      if (store.matches[s.id]) throw Object.assign(new Error(`Match ${s.id} already exists`), { userFacing: true });
      await commit(null, s);
      return;
    }
    case "select":
      if (!store.matches[body.id]) throw Object.assign(new Error("Unknown match"), { userFacing: true });
      store = { ...store, currentId: body.id };
      save(store);
      return;
    case "resync": {
      const s = current();
      await writer.update({ ...engine.deleteUpdates(s.id) });
      await commit(null, s);
      return;
    }
    case "delete": {
      const s = current();
      await writer.update(engine.deleteUpdates(s.id));
      const matches = { ...store.matches };
      delete matches[s.id];
      store = { currentId: Object.keys(matches)[0] ?? null, matches };
      save(store);
      return;
    }
  }
  const s = current();
  let next;
  switch (body.action) {
    case "startInnings":
      next = engine.startInnings(s, body, now);
      break;
    case "batter":
      next = engine.setBatter(s, body.name, now);
      break;
    case "bowler":
      next = engine.setBowler(s, body.name, now);
      break;
    case "ball":
      next = engine.recordBall(s, body, now);
      break;
    case "undo":
      next = engine.undo(s, now);
      break;
    case "endInnings":
      next = engine.endInnings(s, { declared: body.declared }, now);
      break;
    case "status":
      next = engine.setStatus(s, body, now);
      break;
    case "note":
      next = engine.addNote(s, body.text, now);
      break;
    case "retire":
      next = engine.retireBatter(s, { who: body.who }, now);
      break;
    case "details":
      next = engine.setDetails(s, { toss: body.toss, xiHome: body.xiHome, xiAway: body.xiAway }, now);
      break;
    default:
      throw Object.assign(new Error(`Unknown action "${body.action}"`), { userFacing: true });
  }
  await commit(s, next);
}

// ---------------------------------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------------------------------

function send(res, status, body, type = "application/json") {
  res.writeHead(status, { "Content-Type": `${type}; charset=utf-8`, "Cache-Control": "no-store" });
  res.end(type === "application/json" ? JSON.stringify(body) : body);
}

let busy = Promise.resolve();

const server = createServer((req, res) => {
  if (req.method === "GET" && (req.url === "/" || req.url === "/index.html")) return send(res, 200, PAGE, "text/html");
  if (req.method === "GET" && req.url === "/api/state") return send(res, 200, view());
  if (req.method === "POST" && req.url === "/api/action") {
    let raw = "";
    req.on("data", (chunk) => {
      raw += chunk;
      if (raw.length > 100_000) req.destroy();
    });
    req.on("end", () => {
      // One action at a time, in arrival order.
      busy = busy.then(async () => {
        try {
          const body = JSON.parse(raw || "{}");
          await act(body);
          send(res, 200, view());
        } catch (error) {
          console.error(`✖ ${error.message}`);
          send(res, error.userFacing ? 400 : 500, { error: error.message, ...view() });
        }
      });
    });
    return;
  }
  send(res, 404, { error: "Not found" });
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`🏏 Scorer console: http://127.0.0.1:${PORT}`);
  console.log(`   Writing to ${writer.target}`);
  console.log(`   State file: ${STATE_FILE}`);
});
