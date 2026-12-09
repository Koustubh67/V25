// Live feed: polls CricketData.org (CricAPI) and writes scores + commentary into /live.
//
//   CRICKETDATA_API_KEY=... npm run live-feed                       production, every 10 minutes
//   CRICKETDATA_API_KEY=... npm run live-feed -- --emulator --once  one poll into the local emulator
//   options: --interval <seconds> (default 600) · --once · --bbb (ball-by-ball, paid plans; UNVERIFIED format)
//            --scorecard (match_scorecard → /live/scorecards + toss; paid plans; documented, NOT verified format)
//            --fixture <file.json> (use a saved currentMatches response instead of calling the API)
//            --scorecard-fixture <file.json> (a saved match_scorecard response, for the match with that data.id)
//
// The free plan allows ~100 calls a day: one currentMatches call per poll, +1 per live match with --bbb,
// +1 per live match with --scorecard (plus one final scorecard when a match ends).
// Commentary is generated from score changes between polls. Matches finished more than 48 h ago are removed.
// Only matches this feed created (ids starting "cd-") are ever touched, so the scorer console can run alongside.

import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { MAX_COMMENTARY, deleteUpdates, pushId } from "./live/engine.mjs";
import { ID_PREFIX, bbbEvents, fetchJSON, mapMatch, mapScorecard, scoreEvents, tossText } from "./live/cricketdata.mjs";
import { createLiveWriter } from "./live/db.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const KEEP_FINISHED_MS = 48 * 60 * 60 * 1000;
const MAX_SEEN_BALLS = 600;

// ---------------------------------------------------------------------------------------------------
// Pure poll step (exported for tests): provider matches + feed state → { updates, state }
// ---------------------------------------------------------------------------------------------------

export function emptyFeedState() {
  return { matches: {}, pruned: [] };
}

/**
 * @param providerMatches  `data` from currentMatches
 * @param bbbById          { [providerMatchId]: match_bbb `data` } (optional)
 * @param scorecardById    { [providerMatchId]: match_scorecard `data` } (optional)
 * @param force            rewrite every match node and stored scorecard (first poll after start, in case the
 *                         database was reset while the feed's state file survived)
 */
export function pollStep(feedState, providerMatches, now, { bbbById = {}, scorecardById = {}, force = false } = {}) {
  const state = structuredClone(feedState);
  const updates = {};
  const pruned = new Set(state.pruned ?? []);
  const seenNow = new Set();

  for (const m of providerMatches ?? []) {
    if (!m || !m.id) continue;
    const { id, node } = mapMatch(m, now);
    if (pruned.has(id)) continue;
    seenNow.add(id);
    const entry = state.matches[id] ?? { node: null, seq: 0, commentary: [], seen: [] };
    const fresh = [];

    // Toss and scorecards (match_scorecard), kept between polls that don't fetch them.
    const scorecard = scorecardById[m.id] ? mapScorecard(scorecardById[m.id], node) : null;
    const toss = scorecard?.toss ?? tossText(m) ?? entry.toss;
    if (toss) {
      node.toss = toss;
      entry.toss = toss;
    }
    const cards = scorecard ? scorecard.cards : entry.cards ?? {};
    for (const [key, card] of Object.entries(cards)) {
      if (force || JSON.stringify(card) !== JSON.stringify(entry.cards?.[key])) updates[`scorecards/${id}/${key}`] = card;
    }
    if (scorecard) {
      entry.cards = scorecard.cards;
      if (m.matchEnded) entry.finalCard = true;
    }

    const bbb = bbbById[m.id];
    if (bbb) {
      const seen = new Set(entry.seen);
      for (const { key, entry: e } of bbbEvents(bbb, now)) {
        if (seen.has(key)) continue;
        seen.add(key);
        fresh.push(e);
      }
      entry.seen = [...seen].slice(-MAX_SEEN_BALLS);
      // Ball-by-ball covers runs and wickets; keep only status changes from the score diff.
      fresh.push(...scoreEvents(entry.node, node, now).filter((e) => e.kind === "info"));
    } else {
      fresh.push(...scoreEvents(entry.node, node, now));
    }

    for (const e of fresh) {
      entry.seq += 1;
      const cid = pushId(now, entry.seq);
      updates[`commentary/${id}/${cid}`] = e;
      entry.commentary.push(cid);
    }
    while (entry.commentary.length > MAX_COMMENTARY) {
      updates[`commentary/${id}/${entry.commentary.shift()}`] = null;
    }

    const changed = JSON.stringify({ ...entry.node, updatedAt: 0 }) !== JSON.stringify({ ...node, updatedAt: 0 });
    if (changed || fresh.length > 0 || force) updates[`matches/${id}`] = node;
    if (node.status === "completed" && !entry.completedAt) entry.completedAt = now;
    entry.node = node;
    entry.lastSeen = now;
    state.matches[id] = entry;
  }

  for (const [id, entry] of Object.entries(state.matches)) {
    if (!id.startsWith(ID_PREFIX)) continue;
    const finishedLongAgo = entry.completedAt && now - entry.completedAt > KEEP_FINISHED_MS;
    const goneLongAgo = !seenNow.has(id) && now - (entry.lastSeen ?? 0) > KEEP_FINISHED_MS;
    if (finishedLongAgo || goneLongAgo) {
      Object.assign(updates, deleteUpdates(id));
      for (const key of Object.keys(updates)) {
        if (key.startsWith(`commentary/${id}/`) || key.startsWith(`scorecards/${id}/`)) delete updates[key];
      }
      delete state.matches[id];
      pruned.add(id);
    }
  }
  state.pruned = [...pruned].slice(-500);
  return { updates, state };
}

// ---------------------------------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------------------------------

function option(args, name, fallback) {
  const i = args.indexOf(name);
  return i >= 0 && args[i + 1] ? args[i + 1] : fallback;
}

async function main() {
  const args = process.argv.slice(2);
  const emulator = args.includes("--emulator");
  const once = args.includes("--once");
  const useBbb = args.includes("--bbb");
  const useScorecard = args.includes("--scorecard");
  const fixture = option(args, "--fixture", null);
  const scorecardFixture = option(args, "--scorecard-fixture", null);
  const intervalSeconds = Math.max(15, Number(option(args, "--interval", 600)) || 600);
  const apikey = process.env.CRICKETDATA_API_KEY;
  if (!apikey && !fixture) {
    console.error("✖ Set CRICKETDATA_API_KEY (get one at https://cricketdata.org), or pass --fixture <file>.");
    process.exit(1);
  }

  const writer = createLiveWriter({ emulator });
  const stateDir = resolve(here, "../.live-state");
  const stateFile = resolve(stateDir, `feed.${emulator ? "emulator" : "production"}.json`);
  let feedState = existsSync(stateFile) ? JSON.parse(readFileSync(stateFile, "utf8")) : emptyFeedState();
  let pausedUntil = 0;
  let firstPoll = true;

  console.log(
    `🏏 Live feed → ${writer.target} · every ${intervalSeconds}s${useBbb ? " · ball-by-ball on" : ""}${useScorecard ? " · scorecards on" : ""}${fixture ? ` · fixture ${fixture}` : ""}`,
  );

  async function poll() {
    const now = Date.now();
    if (now < pausedUntil) {
      console.log(`… daily API limit reached; paused until ${new Date(pausedUntil).toISOString()}`);
      return;
    }
    let body;
    if (fixture) body = JSON.parse(readFileSync(resolve(process.cwd(), fixture), "utf8"));
    else body = await fetchJSON("currentMatches", { apikey, offset: 0 });
    const info = body.info ?? {};
    if (info.hitsToday !== undefined) console.log(`  API hits today: ${info.hitsToday}/${info.hitsLimit ?? "?"}`);

    const matches = Array.isArray(body.data) ? body.data : [];
    const bbbById = {};
    if (useBbb && !fixture) {
      for (const m of matches.filter((x) => x.matchStarted && !x.matchEnded && x.bbbEnabled)) {
        try {
          bbbById[m.id] = (await fetchJSON("match_bbb", { apikey, id: m.id })).data;
        } catch (error) {
          console.warn(`  ⚠ ball-by-ball for ${m.name ?? m.id}: ${error.message}`);
        }
      }
    }

    const scorecardById = {};
    if (scorecardFixture) {
      const data = JSON.parse(readFileSync(resolve(process.cwd(), scorecardFixture), "utf8")).data;
      if (data?.id) scorecardById[data.id] = data;
    } else if (useScorecard && !fixture) {
      // Live matches every poll; finished ones once more for the final card.
      const wanted = matches.filter((x) => x.matchStarted && (!x.matchEnded || !feedState.matches[mapMatch(x, now).id]?.finalCard));
      for (const m of wanted) {
        try {
          scorecardById[m.id] = (await fetchJSON("match_scorecard", { apikey, id: m.id })).data;
        } catch (error) {
          console.warn(`  ⚠ scorecard for ${m.name ?? m.id}: ${error.message}`);
        }
      }
    }

    const { updates, state } = pollStep(feedState, matches, now, { bbbById, scorecardById, force: firstPoll });
    const changedMatches = Object.keys(updates).filter((k) => k.startsWith("matches/")).length;
    const cardsWritten = Object.entries(updates).filter(([k, v]) => k.startsWith("scorecards/") && v).length;
    const newComments = Object.entries(updates).filter(([k, v]) => k.startsWith("commentary/") && v).length;
    await writer.update(updates);
    feedState = state;
    firstPoll = false;
    mkdirSync(stateDir, { recursive: true });
    writeFileSync(`${stateFile}.tmp`, JSON.stringify(feedState));
    renameSync(`${stateFile}.tmp`, stateFile);
    console.log(`✔ ${new Date(now).toISOString()} · ${matches.length} provider matches · ${changedMatches} updated · ${newComments} new commentary · ${cardsWritten} scorecards`);

    if (Number.isFinite(info.hitsLimit) && Number.isFinite(info.hitsToday) && info.hitsToday >= info.hitsLimit) {
      const tomorrow = new Date(now);
      tomorrow.setUTCHours(24, 0, 30, 0);
      pausedUntil = tomorrow.getTime();
    }
  }

  const run = async () => {
    try {
      await poll();
    } catch (error) {
      console.error(`✖ ${error.message}`);
      if (once) process.exitCode = 1;
    }
  };
  await run();
  if (once) return;
  setInterval(run, intervalSeconds * 1000);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main();
}
