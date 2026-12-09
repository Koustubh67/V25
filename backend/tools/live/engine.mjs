// Pure scoring state machine for one match. No I/O: every function takes a state and returns a new one.
//
// The rendered output matches the /live contract in PLAN.md (sections P.3 and P.6) exactly:
//   renderMatch(state)      → the /live/matches/{matchId} node
//   renderCommentary(state) → { [pushId]: entry } for /live/commentary/{matchId}
//   renderScorecards(state) → { i1: {...}, i2: {...} } for /live/scorecards/{matchId}
//   liveUpdates(prev, next) → one multi-path update rooted at /live (match node, changed scorecards,
//                             new/removed commentary)
//
// Used by tools/scorer.mjs (a person scoring ball by ball) and tools/live-feed.mjs (commentary text).

export const MAX_COMMENTARY = 200;
export const MAX_RECENT = 12;
const MAX_HISTORY = 40;
const MAX_XI = 15;
const STATUSES = ["upcoming", "live", "break", "completed"];
const DISMISSALS = ["bowled", "caught", "lbw", "run out", "stumped", "hit wicket"];
const DEFAULT_OVERS = { T20: 20, ODI: 50, T10: 10 };

// ---------------------------------------------------------------------------------------------------
// Push ids — chronological keys like the Firebase SDK's, but deterministic (time + per-match sequence).
// ---------------------------------------------------------------------------------------------------

const PUSH_CHARS = "-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz";

export function pushId(timeMs, seq) {
  let time = "";
  let t = Math.floor(timeMs);
  for (let i = 0; i < 8; i++) {
    time = PUSH_CHARS[t % 64] + time;
    t = Math.floor(t / 64);
  }
  let tail = "";
  let n = seq;
  for (let i = 0; i < 12; i++) {
    tail = PUSH_CHARS[n % 64] + tail;
    n = Math.floor(n / 64);
  }
  return time + tail;
}

/** Zero-padded row keys (b01, w01, f01) keep order and stop the database turning rows into arrays. */
export const rowKey = (prefix, index) => `${prefix}${String(index + 1).padStart(2, "0")}`;

// ---------------------------------------------------------------------------------------------------
// Commentary phrases
// ---------------------------------------------------------------------------------------------------

export const PHRASES = {
  dot: [
    "no run, defended solidly back down the pitch.",
    "beaten! Lovely delivery that leaves the bat outside off.",
    "no run, straight to the fielder in the ring.",
    "left alone outside off stump.",
    "no run, played and missed.",
  ],
  1: [
    "1 run, worked into the leg side.",
    "1 run, tapped to point and they scamper through.",
    "1 run, pushed down to long-on.",
    "1 run, dabbed to third man.",
  ],
  2: [
    "2 runs, driven into the gap and they come back for the second.",
    "2 runs, flicked off the pads and good running.",
    "2 runs, placed wide of deep cover.",
  ],
  3: ["3 runs, superb running between the wickets!", "3 runs, the fielder cuts it off just inside the rope."],
  4: [
    "FOUR! Driven beautifully through the covers.",
    "FOUR! Pulled away to the boundary.",
    "FOUR! Cracking cut shot, no chance for the fielder.",
    "FOUR! Flicked off the pads, races away to fine leg.",
    "FOUR! Edged, and it flies past the slip cordon.",
  ],
  5: ["5 runs! Overthrows add to the total."],
  6: [
    "SIX! Launched over long-on!",
    "SIX! That's gone a long way into the stands!",
    "SIX! Picked up off the pads and over fine leg.",
    "SIX! Stepped out and lofted straight down the ground.",
  ],
  wide: ["wide, drifting down the leg side.", "wide, way outside off stump.", "wide, too high, called by the umpire."],
  bye: ["the keeper couldn't gather it.", "it beats the bat and the keeper."],
  legbye: ["off the pad and they scamper through.", "deflected off the thigh pad into the leg side."],
};

const DISMISSAL_TEXT = {
  bowled: "OUT! Bowled him! The stumps are shattered.",
  caught: "OUT! Caught{by}!",
  lbw: "OUT! LBW! Trapped right in front.",
  "run out": "OUT! Run out{by}! A direct hit.",
  stumped: "OUT! Stumped{by}! Down the track and beaten.",
  "hit wicket": "OUT! Hit wicket! Knocked the bails off with the bat.",
};

/** Picks a phrase deterministically, so the same ball always gets the same line (and tests are stable). */
export function pick(list, seed) {
  return list[Math.abs(Math.floor(seed)) % list.length];
}

const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
const sameName = (a, b) => String(a ?? "").trim().toLowerCase() === String(b ?? "").trim().toLowerCase();

/**
 * Scorecard dismissal text: "b Shaheen", "c Rizwan b Naseem", "c & b X", "lbw b X", "st F b X",
 * "run out (F)", "hit wicket b X". With no fielder recorded: "caught b X", "stumped b X", "run out".
 */
export function dismissalText({ how, bowler, fielder }) {
  const f = String(fielder ?? "").trim();
  switch (how) {
    case "bowled":
      return `b ${bowler}`;
    case "caught":
      if (f && sameName(f, bowler)) return `c & b ${bowler}`;
      return f ? `c ${f} b ${bowler}` : `caught b ${bowler}`;
    case "lbw":
      return `lbw b ${bowler}`;
    case "stumped":
      return f ? `st ${f} b ${bowler}` : `stumped b ${bowler}`;
    case "run out":
      return f ? `run out (${f})` : "run out";
    case "hit wicket":
      return `hit wicket b ${bowler}`;
    case "retired hurt":
      return "retired hurt";
    default:
      return how ? String(how) : "out";
  }
}

/**
 * One line of ball commentary, e.g. "Shaheen to Kohli, FOUR! Driven beautifully through the covers."
 * `ball` is { type: "runs"|"wicket"|"wide"|"noball"|"bye"|"legbye", runs?, how?, fielder? }.
 */
export function describeBall({ bowler, batter, ball, seed = 0, freeHitNext = false, outBatter }) {
  const prefix = bowler && batter ? `${bowler} to ${batter}, ` : "";
  const runs = ball.runs ?? 0;
  switch (ball.type) {
    case "runs":
      return prefix + (runs === 0 ? pick(PHRASES.dot, seed) : pick(PHRASES[runs] ?? [`${plural(runs, "run")}.`], seed));
    case "wicket": {
      const how = DISMISSAL_TEXT[ball.how] ?? DISMISSAL_TEXT.bowled;
      const by = ball.fielder ? (ball.how === "caught" && sameName(ball.fielder, bowler) ? " and bowled" : ` by ${ball.fielder}`) : "";
      const text = how.replace("{by}", by);
      const out = outBatter ? ` ${outBatter.name} ${outBatter.runs} (${outBatter.balls})` : "";
      return `${prefix}${text}${out}`;
    }
    case "wide": {
      const extra = runs > 0 ? ` and they run ${plural(runs, "more")}` : "";
      return `${prefix}${pick(PHRASES.wide, seed).replace(/\.$/, "")}${extra}.`;
    }
    case "noball": {
      const bat =
        runs === 4 || runs === 6
          ? `no-ball, and ${runs === 6 ? "SIX" : "FOUR"} off the bat too!`
          : `no-ball! Overstepped, ${runs === 0 ? "no run" : plural(runs, "run")} off the bat.`;
      return `${prefix}${bat}${freeHitNext ? " Free hit coming up." : ""}`;
    }
    case "bye":
      return `${prefix}${plural(runs, "bye")}, ${pick(PHRASES.bye, seed)}`;
    case "legbye":
      return `${prefix}${plural(runs, "leg bye")}, ${pick(PHRASES.legbye, seed)}`;
    default:
      return prefix.replace(/, $/, ".");
  }
}

// ---------------------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------------------

const clone = (value) => structuredClone(value);
const other = (side) => (side === "home" ? "away" : "home");
export const oversText = (balls) => `${Math.floor(balls / 6)}${balls % 6 ? `.${balls % 6}` : ""}`;
/** Ball label for the delivery about to be bowled after `legalBalls` legal balls: 0 → "0.1", 5 → "0.6". */
export const ballLabel = (legalBalls) => `${Math.floor(legalBalls / 6)}.${(legalBalls % 6) + 1}`;

function fail(message) {
  const error = new Error(message);
  error.userFacing = true;
  throw error;
}

function cleanName(name, what) {
  const value = String(name ?? "").trim();
  if (!value) fail(`${what} name is required`);
  return value.slice(0, 40);
}

function teamFrom(input = {}, fallback) {
  const name = String(input.name ?? "").trim() || fallback;
  const short = (String(input.short ?? "").trim() || name.replace(/[^A-Za-z]/g, "").slice(0, 3)).toUpperCase().slice(0, 5);
  const code = String(input.code ?? "").trim().toUpperCase();
  return { name, short, ...(/^[A-Z]{2}$/.test(code) ? { code } : {}) };
}

/** A playing XI from an array or a newline/comma separated string. Empty → []. */
export function parseXI(input) {
  const raw = Array.isArray(input) ? input : String(input ?? "").split(/[\n,]/);
  const names = [];
  for (const item of raw) {
    const name = String(item ?? "").trim().slice(0, 40);
    if (name && !names.some((n) => sameName(n, name))) names.push(name);
  }
  return names.slice(0, MAX_XI);
}

export function matchIdFor(title, now) {
  const slug = String(title).toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 40) || "match";
  return `${slug}-${Math.floor(now / 1000).toString(36)}`;
}

const currentInnings = (s) => s.innings[s.innings.length - 1];
const isLimited = (s) => Number.isInteger(s.maxOvers) && s.maxOvers > 0;
const teamName = (s, side) => s.teams[side].name;

/** Fills fields added after a state was saved (older scorer state files keep working). */
export function normalizeState(state) {
  const s = state;
  s.toss ??= null;
  s.xi ??= { home: [], away: [] };
  for (const inn of s.innings ?? []) {
    inn.extras = { b: 0, lb: 0, wd: 0, nb: 0, p: 0, ...(inn.extras ?? {}) };
    inn.fow ??= [];
    for (const b of inn.batters ?? []) {
      if (b.out && !b.dismissal) b.dismissal = b.how ?? "out"; // legacy state: the bowler/fielder weren't stored
    }
    for (const w of inn.bowlers ?? []) {
      w.wides ??= 0;
      w.noballs ??= 0;
    }
  }
  for (const h of s.history ?? []) if (h !== s) normalizeState(h);
  return s;
}

function addEntry(s, entry, now) {
  s.seq += 1;
  const id = pushId(now, s.seq);
  const inningsNumber = s.innings.length || undefined;
  s.commentary.push({ id, at: now, ...(inningsNumber ? { innings: inningsNumber } : {}), ...entry });
  if (s.commentary.length > MAX_COMMENTARY) s.commentary.splice(0, s.commentary.length - MAX_COMMENTARY);
}

/** Saves an undo point (the state without its own history), then returns a working copy. */
function begin(state) {
  const { history = [], ...rest } = state;
  const next = normalizeState(clone(rest));
  // Snapshots are never mutated, so older ones are shared rather than copied.
  next.history = [...history, clone(rest)].slice(-MAX_HISTORY);
  return next;
}

function totals(s) {
  const t = { home: 0, away: 0 };
  for (const inn of s.innings) t[inn.team] += inn.runs;
  return t;
}

/** Target for a new innings: the chase in innings 2 of a limited-overs match or innings 4 of a Test. */
function targetFor(s, team) {
  const index = s.innings.length; // 0-based index of the innings about to start
  if (isLimited(s) && index === 1) return s.innings[0].runs + 1;
  if (!isLimited(s) && index === 3) {
    const t = totals(s);
    const need = t[other(team)] - t[team] + 1;
    return need > 0 ? need : undefined;
  }
  return undefined;
}

/** The result once an innings closes, or null if the match goes on. */
function resultAfterClose(s) {
  const inn = currentInnings(s);
  const chasing = inn.target !== undefined;
  const last = isLimited(s) ? s.innings.length >= 2 : s.innings.length >= 4;
  if (chasing || last) {
    if (chasing && inn.runs >= inn.target) {
      const left = 10 - inn.wickets;
      return `${teamName(s, inn.team)} won by ${plural(left, "wicket")}`;
    }
    if (!chasing) return null;
    if (inn.runs === inn.target - 1) return "Match tied";
    if (inn.declared) return null;
    return `${teamName(s, other(inn.team))} won by ${plural(inn.target - 1 - inn.runs, "run")}`;
  }
  // Test: the side that batted twice still trails after three innings → innings victory.
  if (!isLimited(s) && s.innings.length === 3) {
    const t = totals(s);
    const twice = inn.team;
    if (s.innings.filter((i) => i.team === twice).length === 2 && t[twice] < t[other(twice)]) {
      return `${teamName(s, other(twice))} won by an innings and ${plural(t[other(twice)] - t[twice], "run")}`;
    }
  }
  return null;
}

function closeInnings(s, now, { declared = false } = {}) {
  const inn = currentInnings(s);
  inn.closed = true;
  if (declared) inn.declared = true;
  inn.striker = null;
  inn.nonStriker = null;
  inn.bowler = null;
  const name = teamName(s, inn.team);
  addEntry(s, { kind: "info", text: `${name} ${inn.runs}/${inn.wickets}${declared ? " declared" : ""} (${oversText(inn.balls)} ov). End of the innings.` }, now);
  const result = resultAfterClose(s);
  if (result) {
    s.status = "completed";
    s.result = result;
    addEntry(s, { kind: "info", text: `${result}.` }, now);
  } else {
    s.status = "break";
    const target = targetFor(s, other(inn.team));
    if (target) addEntry(s, { kind: "info", text: `${teamName(s, other(inn.team))} need ${target} to win.` }, now);
  }
  s.statusOverride = null;
}

// ---------------------------------------------------------------------------------------------------
// Operations
// ---------------------------------------------------------------------------------------------------

export function createMatch(input, now) {
  const home = teamFrom(input.home, "Home");
  const away = teamFrom(input.away, "Away");
  const format = String(input.format ?? "T20").trim() || "T20";
  const overs = Number(input.maxOvers);
  const maxOvers = /^test$/i.test(format) ? null : Number.isInteger(overs) && overs > 0 ? overs : DEFAULT_OVERS[format.toUpperCase()] ?? null;
  const title = String(input.title ?? "").trim() || `${home.name} vs ${away.name}`;
  const id = String(input.id ?? "").trim() || matchIdFor(title, now);
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) fail("Match id may only use letters, digits, - and _");
  const startTime = Number(input.startTime);
  const priority = Number(input.priority);
  const s = {
    id,
    title,
    series: String(input.series ?? "").trim() || null,
    venue: String(input.venue ?? "").trim() || null,
    format,
    maxOvers,
    priority: Number.isFinite(priority) && input.priority !== "" && input.priority != null ? priority : null,
    startTime: Number.isFinite(startTime) && startTime > 0 ? startTime : now,
    updatedAt: now,
    status: "upcoming",
    statusOverride: null,
    result: null,
    toss: String(input.toss ?? "").trim().slice(0, 200) || null,
    xi: { home: parseXI(input.xiHome ?? input.xi?.home), away: parseXI(input.xiAway ?? input.xi?.away) },
    teams: { home, away },
    innings: [],
    commentary: [],
    seq: 0,
    history: [],
  };
  if (s.toss) addEntry(s, { kind: "info", text: s.toss }, now);
  return s;
}

/** Edits the toss text and/or a playing XI. Fields left undefined are unchanged. */
export function setDetails(state, { toss, xiHome, xiAway } = {}, now) {
  const s = begin(state);
  if (toss !== undefined) {
    const text = String(toss ?? "").trim().slice(0, 200) || null;
    if (text && text !== s.toss) addEntry(s, { kind: "info", text }, now);
    s.toss = text;
  }
  if (xiHome !== undefined) s.xi.home = parseXI(xiHome);
  if (xiAway !== undefined) s.xi.away = parseXI(xiAway);
  s.updatedAt = now;
  return s;
}

export function startInnings(state, { battingTeam, striker, nonStriker, bowler }, now) {
  const last = currentInnings(state);
  if (last && !last.closed) fail("End the current innings first");
  if (state.status === "completed") fail("The match is over");
  if (state.innings.length >= (isLimited(state) ? 2 : 4)) fail("No innings left in this match");
  const team = battingTeam === "home" || battingTeam === "away" ? battingTeam : last ? other(last.team) : "home";
  const a = cleanName(striker, "Striker");
  const b = cleanName(nonStriker, "Non-striker");
  if (sameName(a, b)) fail("Striker and non-striker must be different players");
  const opener = cleanName(bowler, "Bowler");
  const s = begin(state);
  const inn = {
    team,
    runs: 0,
    wickets: 0,
    balls: 0,
    extras: { b: 0, lb: 0, wd: 0, nb: 0, p: 0 },
    batters: [],
    striker: null,
    nonStriker: null,
    bowlers: [],
    bowler: null,
    lastOverBowler: null,
    overRuns: 0,
    overConceded: 0,
    recent: [],
    partnership: { runs: 0, balls: 0 },
    fow: [],
    freeHit: false,
    closed: false,
  };
  const target = targetFor(state, team);
  if (target) inn.target = target;
  s.innings.push(inn);
  inn.batters.push(newBatter(a), newBatter(b));
  inn.striker = 0;
  inn.nonStriker = 1;
  inn.bowlers.push(newBowler(opener));
  inn.bowler = 0;
  s.status = "live";
  s.statusOverride = null;
  s.updatedAt = now;
  const chase = target ? ` Target: ${target}.` : "";
  addEntry(s, { kind: "info", text: `${teamName(s, team)} innings begins. ${a} and ${b} at the crease, ${opener} to bowl.${chase}` }, now);
  return s;
}

const newBatter = (name) => ({ name, runs: 0, balls: 0, fours: 0, sixes: 0, out: false });
const newBowler = (name) => ({ name, balls: 0, runs: 0, wickets: 0, maidens: 0, wides: 0, noballs: 0 });

export function setBatter(state, name, now) {
  const inn = currentInnings(state);
  if (!inn || inn.closed) fail("No innings in progress");
  if (inn.striker !== null && inn.nonStriker !== null) fail("Both batters are already at the crease");
  const batter = cleanName(name, "Batter");
  const s = begin(state);
  const i = currentInnings(s);
  // A retired-hurt batter may resume; anyone else who has batted can't come back.
  const returning = i.batters.findIndex((b) => sameName(b.name, batter) && b.retired && !b.out);
  const atCrease = [i.striker, i.nonStriker].filter((x) => x !== null).map((x) => i.batters[x]);
  if (atCrease.some((b) => sameName(b.name, batter))) fail(`${batter} is already batting`);
  if (returning < 0 && i.batters.some((b) => sameName(b.name, batter))) fail(`${batter} has already batted`);
  let index = returning;
  if (index >= 0) {
    delete i.batters[index].retired;
    delete i.batters[index].dismissal;
  } else {
    i.batters.push(newBatter(batter));
    index = i.batters.length - 1;
  }
  if (i.striker === null) i.striker = index;
  else i.nonStriker = index;
  s.updatedAt = now;
  addEntry(s, { kind: "info", text: returning >= 0 ? `${batter} resumes the innings.` : `${batter} walks out to bat.` }, now);
  return s;
}

export function setBowler(state, name, now) {
  const inn = currentInnings(state);
  if (!inn || inn.closed) fail("No innings in progress");
  const bowler = cleanName(name, "Bowler");
  const s = begin(state);
  const i = currentInnings(s);
  let index = i.bowlers.findIndex((b) => sameName(b.name, bowler));
  if (index >= 0 && index === i.lastOverBowler && i.balls % 6 === 0 && i.balls > 0) fail(`${i.bowlers[index].name} bowled the last over`);
  if (index < 0) {
    i.bowlers.push(newBowler(bowler));
    index = i.bowlers.length - 1;
  }
  const changingMidOver = i.bowler !== null && i.balls % 6 !== 0;
  i.bowler = index;
  s.updatedAt = now;
  addEntry(s, { kind: "info", text: changingMidOver ? `${i.bowlers[index].name} takes over mid-over.` : `${i.bowlers[index].name} comes into the attack.` }, now);
  return s;
}

/** A batter retires hurt: leaves the crease without a wicket or a ball; may resume later via setBatter. */
export function retireBatter(state, { who = "striker" } = {}, now) {
  const inn = currentInnings(state);
  if (!inn || inn.closed) fail("No innings in progress");
  const slot = who === "nonStriker" ? "nonStriker" : "striker";
  if (inn[slot] === null) fail("No batter there to retire");
  const s = begin(state);
  const i = currentInnings(s);
  const batter = i.batters[i[slot]];
  batter.retired = true;
  batter.dismissal = "retired hurt";
  i[slot] = null;
  i.partnership = { runs: 0, balls: 0 };
  s.updatedAt = now;
  addEntry(s, { kind: "info", text: `${batter.name} retires hurt on ${batter.runs} (${batter.balls}).` }, now);
  return s;
}

/**
 * Records one delivery.
 *   { type: "runs", runs: 0–7 } · { type: "wicket", how, fielder?, who?: "striker"|"nonStriker", runs? }
 *   { type: "wide", runs?: extra runs run } · { type: "noball", runs?: off the bat }
 *   { type: "bye", runs: 1–7 } · { type: "legbye", runs: 1–7 }
 * `text` (optional) replaces the generated commentary line.
 */
export function recordBall(state, ball, now) {
  const inn = currentInnings(state);
  if (!inn || inn.closed) fail("Start an innings first");
  if (state.status === "completed") fail("The match is over");
  if (inn.striker === null || inn.nonStriker === null) fail("Send in the new batter first");
  if (inn.bowler === null) fail("Choose the bowler for this over first");
  const type = ball?.type;
  if (!["runs", "wicket", "wide", "noball", "bye", "legbye"].includes(type)) fail(`Unknown ball type "${type}"`);
  const runs = Number(ball.runs ?? 0);
  if (!Number.isInteger(runs) || runs < 0 || runs > 7) fail("Runs must be a whole number 0–7");
  if ((type === "bye" || type === "legbye") && runs < 1) fail(`${type === "bye" ? "Byes" : "Leg byes"} need at least 1 run`);
  const how = type === "wicket" ? String(ball.how ?? "bowled").toLowerCase() : null;
  if (type === "wicket" && !DISMISSALS.includes(how)) fail(`Unknown dismissal "${ball.how}"`);
  if (type === "wicket" && inn.freeHit && how !== "run out") fail("Free hit: only a run out is possible");
  const fielder = String(ball.fielder ?? "").trim().slice(0, 40);

  const s = begin(state);
  const i = currentInnings(s);
  const striker = i.batters[i.striker];
  const bowler = i.bowlers[i.bowler];
  const label = ballLabel(i.balls);
  const seed = i.balls * 7 + i.runs + s.seq;
  const legal = type !== "wide" && type !== "noball";
  const swap = () => ([i.striker, i.nonStriker] = [i.nonStriker, i.striker]);
  let kind;
  let total = 0;
  let outBatter;

  switch (type) {
    case "runs":
      striker.runs += runs;
      striker.balls += 1;
      if (runs === 4) striker.fours += 1;
      if (runs === 6) striker.sixes += 1;
      bowler.runs += runs;
      total = runs;
      i.recent.push(String(runs));
      kind = runs === 0 ? "dot" : runs === 4 ? "four" : runs === 6 ? "six" : "run";
      if (runs % 2 === 1) swap();
      break;
    case "bye":
    case "legbye":
      striker.balls += 1;
      i.extras[type === "bye" ? "b" : "lb"] += runs;
      total = runs;
      i.recent.push(type === "bye" ? "b" : "lb");
      kind = "bye";
      if (runs % 2 === 1) swap();
      break;
    case "wide":
      total = 1 + runs;
      bowler.runs += total;
      bowler.wides += 1;
      i.extras.wd += total;
      i.recent.push("wd");
      kind = "wide";
      if (runs % 2 === 1) swap();
      break;
    case "noball":
      total = 1 + runs;
      striker.runs += runs;
      striker.balls += 1;
      if (runs === 4) striker.fours += 1;
      if (runs === 6) striker.sixes += 1;
      bowler.runs += total;
      bowler.noballs += 1;
      i.extras.nb += 1;
      i.recent.push("nb");
      kind = "noball";
      if (runs % 2 === 1) swap();
      break;
    case "wicket": {
      striker.balls += 1;
      striker.runs += runs;
      bowler.runs += runs;
      total = runs;
      if (how !== "run out") bowler.wickets += 1;
      i.wickets += 1;
      i.recent.push("W");
      kind = "wicket";
      const outSlot = how === "run out" && ball.who === "nonStriker" ? "nonStriker" : "striker";
      outBatter = i.batters[i[outSlot]];
      outBatter.out = true;
      outBatter.how = how;
      outBatter.dismissal = dismissalText({ how, bowler: bowler.name, fielder });
      i[outSlot] = null;
      i.partnership = { runs: 0, balls: 0 };
      break;
    }
  }

  i.runs += total;
  i.overConceded += total;
  if (type !== "bye" && type !== "legbye") i.overRuns += total;
  if (type !== "wicket") {
    i.partnership.runs += total;
    if (legal) i.partnership.balls += 1;
  }
  if (legal) {
    i.balls += 1;
    bowler.balls += 1;
  }
  if (outBatter) i.fow.push({ runs: i.runs, wickets: i.wickets, name: outBatter.name, balls: i.balls });
  i.recent = i.recent.slice(-MAX_RECENT);
  const freeHitNext = type === "noball" ? isLimited(s) : type === "wide" ? i.freeHit : false;
  i.freeHit = freeHitNext;

  const custom = String(ball.text ?? "").trim();
  const text = custom || describeBall({ bowler: bowler.name, batter: striker.name, ball: { ...ball, type, runs, how, fielder }, seed, freeHitNext, outBatter });
  addEntry(s, { ball: label, kind, ...(total > 0 || kind === "dot" ? { runs: total } : {}), text }, now);

  s.status = "live";
  s.statusOverride = null;
  s.updatedAt = now;

  const overDone = legal && i.balls % 6 === 0;
  if (overDone) {
    if (i.overRuns === 0) bowler.maidens += 1;
    const overNumber = i.balls / 6;
    addEntry(
      s,
      { kind: "info", text: `End of over ${overNumber}: ${s.teams[i.team].short} ${i.runs}/${i.wickets}. ${plural(i.overConceded, "run")} from the over.` },
      now,
    );
    i.overRuns = 0;
    i.overConceded = 0;
    swap();
    i.lastOverBowler = i.bowler;
    i.bowler = null;
  }

  const allOut = i.wickets >= 10;
  const oversUp = isLimited(s) && i.balls >= s.maxOvers * 6;
  const chased = i.target !== undefined && i.runs >= i.target;
  if (allOut || oversUp || chased) closeInnings(s, now);
  return s;
}

export function endInnings(state, { declared = false } = {}, now) {
  const inn = currentInnings(state);
  if (!inn || inn.closed) fail("No innings in progress");
  const s = begin(state);
  s.updatedAt = now;
  closeInnings(s, now, { declared: Boolean(declared) });
  return s;
}

/** Sets the status by hand (e.g. "break" + "Rain delay", or "completed" + "Match drawn"). */
export function setStatus(state, { status, statusText } = {}, now) {
  if (!STATUSES.includes(status)) fail(`Status must be one of ${STATUSES.join(", ")}`);
  const s = begin(state);
  s.status = status;
  const text = String(statusText ?? "").trim();
  s.statusOverride = text || null;
  if (status === "completed" && text) s.result = text;
  s.updatedAt = now;
  if (text) addEntry(s, { kind: "info", text }, now);
  return s;
}

export function addNote(state, text, now) {
  const note = String(text ?? "").trim();
  if (!note) fail("Note text is required");
  const s = begin(state);
  s.updatedAt = now;
  addEntry(s, { kind: "info", text: note.slice(0, 500) }, now);
  return s;
}

export function undo(state, now) {
  const history = state.history ?? [];
  if (history.length === 0) fail("Nothing to undo");
  const restored = normalizeState(clone(history[history.length - 1]));
  restored.history = history.slice(0, -1);
  restored.seq = Math.max(restored.seq, state.seq); // never reuse a commentary id
  restored.updatedAt = now;
  return restored;
}

// ---------------------------------------------------------------------------------------------------
// Rendering (PLAN.md P.3 + P.6)
// ---------------------------------------------------------------------------------------------------

export function statusText(s) {
  if (s.statusOverride) return s.statusOverride;
  const inn = currentInnings(s);
  switch (s.status) {
    case "upcoming":
      return "Match yet to begin";
    case "completed":
      return s.result ?? "Match over";
    case "break": {
      if (!inn) return "Break in play";
      const nextTeam = other(inn.team);
      const target = inn.closed ? targetFor(s, nextTeam) : undefined;
      if (target) return `Innings break · ${teamName(s, nextTeam)} need ${target} to win`;
      return inn.closed ? `End of innings · ${teamName(s, nextTeam)} to bat` : "Break in play";
    }
    default: {
      if (!inn) return "Match yet to begin";
      const name = teamName(s, inn.team);
      if (inn.target !== undefined) {
        const need = inn.target - inn.runs;
        if (isLimited(s)) return `${name} need ${plural(need, "run")} from ${plural(s.maxOvers * 6 - inn.balls, "ball")}`;
        return `${name} need ${plural(need, "run")} to win`;
      }
      if (s.innings.length === 1) return `${name} batting first`;
      const t = totals(s);
      const diff = t[inn.team] - t[other(inn.team)];
      if (diff === 0) return `${name} batting · scores level`;
      return diff > 0 ? `${name} lead by ${plural(diff, "run")}` : `${name} trail by ${plural(-diff, "run")}`;
    }
  }
}

const teamNode = (t) => ({ name: t.name, short: t.short, ...(t.code ? { code: t.code } : {}) });

export function renderMatch(s) {
  const node = {
    title: s.title,
    format: s.format,
    status: s.status,
    statusText: statusText(s),
    startTime: s.startTime,
    updatedAt: s.updatedAt,
    teams: { home: teamNode(s.teams.home), away: teamNode(s.teams.away) },
  };
  if (s.series) node.series = s.series;
  if (s.venue) node.venue = s.venue;
  if (Number.isInteger(s.maxOvers)) node.maxOvers = s.maxOvers;
  if (Number.isFinite(s.priority)) node.priority = s.priority;
  if (s.toss) node.toss = s.toss;
  if (s.innings.length > 0) {
    node.innings = Object.fromEntries(
      s.innings.map((inn, index) => [
        `i${index + 1}`,
        {
          team: inn.team,
          runs: inn.runs,
          wickets: inn.wickets,
          balls: inn.balls,
          ...(inn.target !== undefined ? { target: inn.target } : {}),
          ...(inn.declared ? { declared: true } : {}),
        },
      ]),
    );
  }
  const inn = currentInnings(s);
  if (inn && !inn.closed && s.status !== "completed") {
    const atCrease = [inn.striker, inn.nonStriker].filter((x) => x !== null).sort((a, b) => a - b);
    const batters = Object.fromEntries(
      atCrease.map((index, slot) => {
        const b = inn.batters[index];
        return [`b${slot + 1}`, { name: b.name, runs: b.runs, balls: b.balls, fours: b.fours, sixes: b.sixes, onStrike: index === inn.striker }];
      }),
    );
    const bowlerIndex = inn.bowler ?? inn.lastOverBowler;
    const current = { recent: inn.recent.slice(-MAX_RECENT) };
    if (atCrease.length > 0) current.batters = batters;
    if (bowlerIndex !== null && bowlerIndex !== undefined) {
      const b = inn.bowlers[bowlerIndex];
      current.bowler = { name: b.name, balls: b.balls, runs: b.runs, wickets: b.wickets, maidens: b.maidens };
    }
    current.partnership = { ...inn.partnership };
    if (current.recent.length === 0) delete current.recent;
    node.current = current;
  }
  return node;
}

/** One innings in the P.6 scorecard shape. */
export function renderScorecard(s, inn) {
  const extras = { b: 0, lb: 0, wd: 0, nb: 0, p: 0, ...(inn.extras ?? {}) };
  const card = {
    team: inn.team,
    batting: Object.fromEntries(
      inn.batters.map((b, index) => [
        rowKey("b", index),
        {
          name: b.name,
          dismissal: b.out ? b.dismissal ?? b.how ?? "out" : b.retired ? "retired hurt" : "not out",
          runs: b.runs,
          balls: b.balls,
          fours: b.fours,
          sixes: b.sixes,
        },
      ]),
    ),
    bowling: Object.fromEntries(
      inn.bowlers.map((w, index) => [
        rowKey("w", index),
        { name: w.name, balls: w.balls, maidens: w.maidens, runs: w.runs, wickets: w.wickets, wides: w.wides ?? 0, noballs: w.noballs ?? 0 },
      ]),
    ),
    extras: { b: extras.b, lb: extras.lb, wd: extras.wd, nb: extras.nb, p: extras.p, total: extras.b + extras.lb + extras.wd + extras.nb + extras.p },
  };
  if ((inn.fow ?? []).length > 0) card.fow = Object.fromEntries(inn.fow.map((f, index) => [rowKey("f", index), { ...f }]));
  const xi = s.xi?.[inn.team] ?? [];
  if (xi.length > 0) {
    const yet = xi.filter((name) => !inn.batters.some((b) => sameName(b.name, name)));
    if (yet.length > 0) card.yetToBat = yet;
  }
  if (Object.keys(card.batting).length === 0) delete card.batting;
  if (Object.keys(card.bowling).length === 0) delete card.bowling;
  return card;
}

export function renderScorecards(s) {
  return Object.fromEntries(s.innings.map((inn, index) => [`i${index + 1}`, renderScorecard(s, inn)]));
}

export function renderEntry(e) {
  return {
    ...(e.ball ? { ball: e.ball } : {}),
    kind: e.kind,
    ...(Number.isInteger(e.runs) ? { runs: e.runs } : {}),
    text: e.text,
    at: e.at,
    ...(e.innings ? { innings: e.innings } : {}),
  };
}

export function renderCommentary(s) {
  return Object.fromEntries(s.commentary.map((e) => [e.id, renderEntry(e)]));
}

/** Multi-path update rooted at /live that turns `prev` (or nothing) into `next`. */
export function liveUpdates(prev, next) {
  const updates = { [`matches/${next.id}`]: renderMatch(next) };
  const cardsBefore = prev ? renderScorecards(prev) : {};
  const cardsAfter = renderScorecards(next);
  for (const [key, card] of Object.entries(cardsAfter)) {
    if (JSON.stringify(card) !== JSON.stringify(cardsBefore[key])) updates[`scorecards/${next.id}/${key}`] = card;
  }
  for (const key of Object.keys(cardsBefore)) if (!(key in cardsAfter)) updates[`scorecards/${next.id}/${key}`] = null;
  const before = new Set((prev?.commentary ?? []).map((e) => e.id));
  const after = new Set(next.commentary.map((e) => e.id));
  for (const e of next.commentary) if (!before.has(e.id)) updates[`commentary/${next.id}/${e.id}`] = renderEntry(e);
  for (const id of before) if (!after.has(id)) updates[`commentary/${next.id}/${id}`] = null;
  return updates;
}

/** Removes a match with its commentary and scorecards. */
export const deleteUpdates = (matchId) => ({
  [`matches/${matchId}`]: null,
  [`commentary/${matchId}`]: null,
  [`scorecards/${matchId}`]: null,
});
