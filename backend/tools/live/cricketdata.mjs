// Maps CricketData.org (api.cricapi.com/v1) responses into the /live contract (PLAN.md P.3).
//
// Verified field names (a real match_info response, plus developer reports on currentMatches):
//   { status: "success", data: [ { id, name, matchType, status, venue, date, dateTimeGMT, teams: [a, b],
//     teamInfo: [{ name, shortname, img }], score: [{ r, w, o, inning }], series_id, fantasyEnabled,
//     bbbEnabled, hasSquad, matchStarted, matchEnded } ], info: { hitsToday, hitsUsed, hitsLimit, ... } }
//   `score[].inning` is a label like "New Zealand Inning 1" (or "Middlesex,Northamptonshire Inning 1": the
//   batting side is the first name). `dateTimeGMT` has no zone suffix ("2024-11-19T09:00:00").
//   match_info also carries `tossWinner` ("New Zealand") and `tossChoice` ("bat") — seen in a real response.
// DOCUMENTED, NOT VERIFIED against a live response (vendor Fantasy API docs, via search excerpts; the docs
// page itself is script-rendered and didn't load): match_scorecard →
//   data.scorecard[] = { inning, batting: [{ batsman: { id, name }, dismissal, bowler, "dismissal-text", r, b,
//   "4s", "6s", sr }], bowling: [{ bowler: { id, name }, o, m, r, w, nb, wd, eco }], catching: [...],
//   extras: { b, lb, w, nb, p }, totals: { R, O, W, RR } }. No fall-of-wickets or yet-to-bat fields are
//   documented, so provider scorecards leave `fow` and `yetToBat` out. Paid plans only.
// NOT verified (no public docs reachable): match_bbb. Its parser below is defensive and only runs with --bbb.

import { ballLabel, describeBall, oversText, rowKey } from "./engine.mjs";

export const API_BASE = "https://api.cricapi.com/v1";
export const ID_PREFIX = "cd-";

/** ISO-3166 alpha-2 codes for flags. England, Scotland and West Indies have none, so the app shows 🏏. */
export const NATION_CODES = {
  india: "IN",
  pakistan: "PK",
  australia: "AU",
  "new zealand": "NZ",
  "south africa": "ZA",
  "sri lanka": "LK",
  bangladesh: "BD",
  afghanistan: "AF",
  zimbabwe: "ZW",
  ireland: "IE",
  netherlands: "NL",
  nepal: "NP",
  "united arab emirates": "AE",
  uae: "AE",
  "united states of america": "US",
  usa: "US",
  oman: "OM",
  namibia: "NA",
  canada: "CA",
  "hong kong": "HK",
  kenya: "KE",
  "papua new guinea": "PG",
  uganda: "UG",
  scotland: null,
  england: null,
  "west indies": null,
};

const SHORT_NAMES = {
  india: "IND", pakistan: "PAK", australia: "AUS", "new zealand": "NZ", "south africa": "SA", "sri lanka": "SL",
  bangladesh: "BAN", afghanistan: "AFG", zimbabwe: "ZIM", ireland: "IRE", netherlands: "NED", nepal: "NEP",
  "united arab emirates": "UAE", "united states of america": "USA", england: "ENG", "west indies": "WI", scotland: "SCO",
};

const baseNation = (name) =>
  String(name ?? "")
    .toLowerCase()
    .replace(/\b(women|men|u-?19|u-?23|a|xi|emerging)\b/g, "")
    .replace(/\s+/g, " ")
    .trim();

export function nationCode(name) {
  const code = NATION_CODES[baseNation(name)];
  return code ?? undefined;
}

export function shortName(name, teamInfo = []) {
  const info = teamInfo.find((t) => String(t?.name ?? "").toLowerCase() === String(name).toLowerCase());
  const fromProvider = String(info?.shortname ?? "").trim();
  if (fromProvider) return fromProvider.toUpperCase().slice(0, 5);
  const known = SHORT_NAMES[baseNation(name)];
  if (known) return /women/i.test(name) ? `${known}-W` : known;
  return String(name).replace(/[^A-Za-z]/g, "").slice(0, 3).toUpperCase() || "TBC";
}

/** Overs like 16.2 → 98 legal balls. Tolerates strings and float noise. */
export function oversToBalls(o) {
  const value = Number(o);
  if (!Number.isFinite(value) || value < 0) return 0;
  const whole = Math.floor(value + 1e-9);
  const part = Math.round((value - whole) * 10);
  return whole * 6 + Math.min(part, 5);
}

export function mapFormat(matchType) {
  const t = String(matchType ?? "").toLowerCase();
  if (t === "t20" || t === "t20i") return { format: "T20", maxOvers: 20 };
  if (t === "odi") return { format: "ODI", maxOvers: 50 };
  if (t === "t10") return { format: "T10", maxOvers: 10 };
  if (t === "test") return { format: "Test" };
  return { format: t ? t.toUpperCase() : "Match" };
}

export function mapStatus(m) {
  if (m.matchEnded) return "completed";
  if (!m.matchStarted) return "upcoming";
  if (/innings break|stumps|lunch|tea\b|dinner|drinks/i.test(String(m.status ?? ""))) return "break";
  return "live";
}

/** "2024-11-19T09:00:00" (GMT, no zone) → ms epoch. Falls back to `date`, then `now`. */
export function parseStart(m, now) {
  const gmt = String(m.dateTimeGMT ?? "");
  if (gmt) {
    const ms = Date.parse(/[zZ]|[+-]\d\d:?\d\d$/.test(gmt) ? gmt : `${gmt}Z`);
    if (Number.isFinite(ms)) return ms;
  }
  const day = Date.parse(String(m.date ?? ""));
  return Number.isFinite(day) ? day : now;
}

/** Which side batted in a score entry, from its `inning` label. */
export function inningsSide(label, home, away) {
  const batting = String(label ?? "")
    .replace(/\s+inning(s)?\s*\d*\s*$/i, "")
    .split(",")[0]
    .trim()
    .toLowerCase();
  const match = (team) => {
    const t = team.toLowerCase();
    return batting && (batting === t || t.startsWith(batting) || batting.startsWith(t));
  };
  if (match(home)) return "home";
  if (match(away)) return "away";
  return null;
}

const validKey = (id) => `${ID_PREFIX}${String(id).replace(/[^A-Za-z0-9_-]/g, "")}`.slice(0, 64);

/** One provider match → { id, node } in the P.3 shape (no `current`: the list endpoint has no batters). */
export function mapMatch(m, now) {
  const [homeName = "Team A", awayName = "Team B"] = Array.isArray(m.teams) ? m.teams : [];
  const { format, maxOvers } = mapFormat(m.matchType);
  const status = mapStatus(m);
  const team = (name) => {
    const code = nationCode(name);
    return { name, short: shortName(name, m.teamInfo ?? []), ...(code ? { code } : {}) };
  };
  const nameParts = String(m.name ?? "").split(",").map((p) => p.trim());
  const series = nameParts.slice(1).join(", ") || undefined;

  const innings = {};
  const scores = Array.isArray(m.score) ? m.score : [];
  scores.forEach((s, index) => {
    if (index >= 4) return;
    const side = inningsSide(s.inning, homeName, awayName) ?? (index % 2 === 0 ? "home" : "away");
    innings[`i${index + 1}`] = { team: side, runs: Number(s.r ?? 0) || 0, wickets: Number(s.w ?? 0) || 0, balls: oversToBalls(s.o) };
  });
  // Targets: the chase in a limited-overs second innings, or a Test's fourth innings.
  if (maxOvers && innings.i2 && innings.i1) innings.i2.target = innings.i1.runs + 1;
  if (!maxOvers && innings.i4) {
    const totals = { home: 0, away: 0 };
    ["i1", "i2", "i3"].forEach((k) => innings[k] && (totals[innings[k].team] += innings[k].runs));
    const chasing = innings.i4.team;
    const need = totals[chasing === "home" ? "away" : "home"] - totals[chasing] + 1;
    if (need > 0) innings.i4.target = need;
  }

  const involvesIndPak = [homeName, awayName].some((n) => ["india", "pakistan"].includes(baseNation(n)));
  const node = {
    title: `${homeName} vs ${awayName}`,
    format,
    status,
    statusText: String(m.status ?? "").trim() || (status === "upcoming" ? "Match yet to begin" : ""),
    startTime: parseStart(m, now),
    updatedAt: now,
    teams: { home: team(homeName), away: team(awayName) },
    ...(series ? { series } : {}),
    ...(m.venue ? { venue: String(m.venue) } : {}),
    ...(maxOvers ? { maxOvers } : {}),
    priority: (status === "live" ? 100 : status === "break" ? 90 : status === "upcoming" ? 50 : 10) + (involvesIndPak ? 5 : 0),
    ...(Object.keys(innings).length ? { innings } : {}),
  };
  return { id: validKey(m.id), node };
}

/**
 * Commentary from score changes between two polls (works on every plan; no ball-by-ball access needed).
 * `prev` is the previous node (or null the first time we see the match). Returns entries without ids.
 */
export function scoreEvents(prev, node, now) {
  const out = [];
  const add = (entry) => out.push({ at: now, ...entry });
  if (!prev) {
    if (node.status !== "upcoming" && node.statusText) add({ kind: "info", text: `${node.title}: ${node.statusText}` });
    return out;
  }
  for (const [key, inn] of Object.entries(node.innings ?? {})) {
    const number = Number(key.slice(1));
    const short = node.teams[inn.team]?.short ?? inn.team;
    const before = prev.innings?.[key];
    if (!before) {
      const target = inn.target ? ` Target: ${inn.target}.` : "";
      add({ kind: "info", text: `${node.teams[inn.team]?.name ?? short} innings under way.${target}`, innings: number });
      if (inn.runs === 0 && inn.wickets === 0 && inn.balls === 0) continue;
    }
    const b = before ?? { runs: 0, wickets: 0, balls: 0 };
    const dr = inn.runs - b.runs;
    const dw = inn.wickets - b.wickets;
    const db = inn.balls - b.balls;
    if (dr === 0 && dw === 0 && db <= 0) continue;
    const ball = inn.balls > 0 ? ballLabel(inn.balls - 1) : undefined;
    const score = `${short} ${inn.runs}/${inn.wickets} (${oversText(inn.balls)} ov)`;
    if (dw > 0) {
      add({ ...(ball ? { ball } : {}), kind: "wicket", runs: Math.max(dr, 0), text: `WICKET! ${dw > 1 ? `${dw} wickets have fallen. ` : ""}${score}.`, innings: number });
      continue;
    }
    let kind = "run";
    if (db === 1 && dr === 4) kind = "four";
    else if (db === 1 && dr === 6) kind = "six";
    else if (dr === 0) kind = "dot";
    const what =
      db <= 0 ? `${dr} run${dr === 1 ? "" : "s"} in extras` : `${dr} run${dr === 1 ? "" : "s"} from the last ${db} ball${db === 1 ? "" : "s"}`;
    const lead = kind === "four" ? "FOUR! " : kind === "six" ? "SIX! " : "";
    add({ ...(ball ? { ball } : {}), kind, runs: Math.max(dr, 0), text: `${lead}${score} · ${what}.`, innings: number });
  }
  if (prev.status !== node.status && node.statusText) add({ kind: "info", text: node.statusText });
  return out;
}

/**
 * UNVERIFIED: ball-by-ball (match_bbb). Field names are guesses with fallbacks; entries we can't read are
 * skipped. Returns [{ key, entry }] where `key` dedupes the delivery across polls.
 */
export function bbbEvents(data, now) {
  const list = Array.isArray(data?.bbb) ? data.bbb : Array.isArray(data) ? data : [];
  const out = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const over = Number(item.over);
    const ballNo = Number(item.ball);
    const inning = Number(item.inning ?? 0);
    const key = String(item.n ?? item.id ?? `${inning}-${over}-${ballNo}`);
    if (!Number.isFinite(over) || !Number.isFinite(ballNo)) continue;
    const name = (v) => (typeof v === "string" ? v : v?.name ?? "");
    const batter = name(item.batsman ?? item.batter);
    const bowler = name(item.bowler);
    const runs = Number(item.runs ?? 0) || 0;
    const penalty = String(item.penalty ?? item.extraType ?? "").toLowerCase();
    let ball;
    if (item.dismissal) ball = { type: "wicket", how: String(item.dismissal).toLowerCase() };
    else if (penalty.includes("wide")) ball = { type: "wide", runs: Math.max(runs - 1, 0) };
    else if (penalty.includes("no")) ball = { type: "noball", runs };
    else if (penalty.includes("bye")) ball = { type: "bye", runs: Math.max(runs, 1) };
    else ball = { type: "runs", runs };
    const kind = { wicket: "wicket", wide: "wide", noball: "noball", bye: "bye" }[ball.type] ?? (runs === 0 ? "dot" : runs === 4 ? "four" : runs === 6 ? "six" : "run");
    const text = describeBall({ bowler, batter, ball, seed: over * 6 + ballNo });
    out.push({
      key,
      // `innings` is left out: whether the provider's `inning` is 0- or 1-based isn't documented.
      entry: { ball: `${over}.${ballNo}`, kind, runs: ball.type === "wide" ? runs || 1 : runs, text, at: now },
    });
  }
  return out;
}

/** "Pakistan won the toss and chose to bat" from match_info/match_scorecard `tossWinner` + `tossChoice`. */
export function tossText(data) {
  const winner = String(data?.tossWinner ?? "").trim();
  if (!winner) return undefined;
  const raw = String(data?.tossChoice ?? "").trim().toLowerCase();
  const choice = /bowl|field/.test(raw) ? "bowl" : /bat/.test(raw) ? "bat" : raw;
  const titled = winner.replace(/\b[a-z]/g, (c) => c.toUpperCase());
  return choice ? `${titled} won the toss and chose to ${choice}` : `${titled} won the toss`;
}

const num = (v) => {
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 ? Math.round(n) : 0;
};
const personName = (v) => String((typeof v === "string" ? v : v?.name) ?? "").trim();

/** Provider dismissal text → P.6 ("not out" while batting). */
export function providerDismissal(text) {
  const t = String(text ?? "").trim();
  if (!t || /^(not out|batting|not-out|\*)$/i.test(t)) return "not out";
  return t;
}

/**
 * match_scorecard `data` → { cards: { i1: {...} }, toss? } in the P.6 shape (DOCUMENTED, NOT VERIFIED fields).
 * Innings are numbered in provider order, like `score[]` in currentMatches. Rows without a name are skipped.
 */
export function mapScorecard(data, node) {
  const homeName = node?.teams?.home?.name ?? "";
  const awayName = node?.teams?.away?.name ?? "";
  const list = Array.isArray(data?.scorecard) ? data.scorecard : [];
  const cards = {};
  list.slice(0, 4).forEach((inn, index) => {
    if (!inn || typeof inn !== "object") return;
    const key = `i${index + 1}`;
    const team = inningsSide(inn.inning, homeName, awayName) ?? node?.innings?.[key]?.team ?? (index % 2 === 0 ? "home" : "away");
    const batting = (Array.isArray(inn.batting) ? inn.batting : [])
      .map((b) => ({
        name: personName(b?.batsman ?? b?.batter),
        dismissal: providerDismissal(b?.["dismissal-text"] ?? b?.dismissalText),
        runs: num(b?.r),
        balls: num(b?.b),
        fours: num(b?.["4s"]),
        sixes: num(b?.["6s"]),
      }))
      .filter((b) => b.name);
    const bowling = (Array.isArray(inn.bowling) ? inn.bowling : [])
      .map((w) => ({
        name: personName(w?.bowler),
        balls: oversToBalls(w?.o),
        maidens: num(w?.m),
        runs: num(w?.r),
        wickets: num(w?.w),
        wides: num(w?.wd),
        noballs: num(w?.nb),
      }))
      .filter((w) => w.name);
    const e = inn.extras && typeof inn.extras === "object" ? inn.extras : {};
    const extras = { b: num(e.b), lb: num(e.lb), wd: num(e.w ?? e.wd), nb: num(e.nb), p: num(e.p) };
    extras.total = extras.b + extras.lb + extras.wd + extras.nb + extras.p;
    const card = { team, extras };
    if (batting.length) card.batting = Object.fromEntries(batting.map((b, i) => [rowKey("b", i), b]));
    if (bowling.length) card.bowling = Object.fromEntries(bowling.map((w, i) => [rowKey("w", i), w]));
    cards[key] = { team: card.team, ...(card.batting ? { batting: card.batting } : {}), ...(card.bowling ? { bowling: card.bowling } : {}), extras };
  });
  const toss = tossText(data);
  return { cards, ...(toss ? { toss } : {}) };
}

export async function fetchJSON(path, params, fetchImpl = fetch) {
  const url = new URL(`${API_BASE}/${path}`);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, v);
  const response = await fetchImpl(url);
  if (!response.ok) throw new Error(`${path}: HTTP ${response.status}`);
  const body = await response.json();
  if (body.status !== "success") throw new Error(`${path}: ${body.reason ?? body.status ?? "failed"}`);
  return body;
}
