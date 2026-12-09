// Unit tests for the live scoring engine (no emulator needed):  npm run test:live

import assert from "node:assert/strict";
import { describe, test } from "node:test";

import {
  MAX_COMMENTARY,
  addNote,
  ballLabel,
  createMatch,
  endInnings,
  liveUpdates,
  pushId,
  recordBall,
  renderCommentary,
  renderMatch,
  setBatter,
  setBowler,
  setStatus,
  startInnings,
  undo,
} from "../../tools/live/engine.mjs";

const T0 = Date.UTC(2026, 11, 7, 14, 0, 0);
let clock = T0;
const tick = () => (clock += 1000);

const IND = { name: "India", short: "IND", code: "IN" };
const PAK = { name: "Pakistan", short: "PAK", code: "PK" };

function newMatch(extra = {}) {
  return createMatch({ id: "ind-pak", title: "India vs Pakistan", series: "Asia Cup 2026", venue: "Dubai", format: "T20", home: IND, away: PAK, ...extra }, T0);
}

/** Applies a compact ball script: "1 4 0 wd nb 6 W b2 nb4 wd1". */
function play(state, script) {
  let s = state;
  for (const token of script.trim().split(/\s+/)) {
    let ball;
    if (/^[0-7]$/.test(token)) ball = { type: "runs", runs: Number(token) };
    else if (token === "W") ball = { type: "wicket", how: "bowled" };
    else if (token.startsWith("wd")) ball = { type: "wide", runs: Number(token.slice(2) || 0) };
    else if (token.startsWith("nb")) ball = { type: "noball", runs: Number(token.slice(2) || 0) };
    else if (token.startsWith("b")) ball = { type: "bye", runs: Number(token.slice(1) || 1) };
    else throw new Error(`bad token ${token}`);
    s = recordBall(s, ball, tick());
  }
  return s;
}

describe("live scoring engine", () => {
  test("ball labels and push ids", () => {
    assert.equal(ballLabel(0), "0.1");
    assert.equal(ballLabel(5), "0.6");
    assert.equal(ballLabel(6), "1.1");
    assert.equal(ballLabel(113), "18.6");
    const ids = [pushId(T0, 1), pushId(T0, 2), pushId(T0 + 1, 3), pushId(T0 + 1000, 64)];
    assert.deepEqual([...ids].sort(), ids);
    assert.equal(new Set(ids).size, ids.length);
    assert.match(ids[0], /^[-0-9A-Za-z_]{20}$/);
  });

  test("an upcoming match renders the P.3 node with maxOvers for T20", () => {
    const s = newMatch({ priority: 5 });
    assert.deepEqual(renderMatch(s), {
      title: "India vs Pakistan",
      format: "T20",
      status: "upcoming",
      statusText: "Match yet to begin",
      startTime: T0,
      updatedAt: T0,
      teams: { home: { name: "India", short: "IND", code: "IN" }, away: { name: "Pakistan", short: "PAK", code: "PK" } },
      series: "Asia Cup 2026",
      venue: "Dubai",
      maxOvers: 20,
      priority: 5,
    });
    assert.equal(createMatch({ home: IND, away: PAK, format: "ODI" }, T0).maxOvers, 50);
    assert.equal(createMatch({ home: IND, away: PAK, format: "Test" }, T0).maxOvers, null);
    assert.equal("maxOvers" in renderMatch(createMatch({ home: IND, away: PAK, format: "Test" }, T0)), false);
    assert.equal(createMatch({ home: IND, away: PAK, format: "T20", maxOvers: 5 }, T0).maxOvers, 5);
  });

  test("runs, extras, strike rotation, figures and recent balls", () => {
    let s = newMatch();
    s = startInnings(s, { battingTeam: "away", striker: "Babar", nonStriker: "Rizwan", bowler: "Bumrah" }, tick());
    s = play(s, "1 4 0 wd nb1 6");
    // Babar 1 → Rizwan faces: 4, 0, wide (not legal), no-ball + 1 off the bat (swap back to Babar), 6 off Babar.
    const node = renderMatch(s);
    assert.equal(node.status, "live");
    assert.equal(node.statusText, "Pakistan batting first");
    assert.deepEqual(node.innings, { i1: { team: "away", runs: 1 + 4 + 0 + 1 + 2 + 6, wickets: 0, balls: 4 } });
    assert.deepEqual(node.current.batters, {
      b1: { name: "Babar", runs: 7, balls: 2, fours: 0, sixes: 1, onStrike: true },
      b2: { name: "Rizwan", runs: 5, balls: 3, fours: 1, sixes: 0, onStrike: false },
    });
    assert.deepEqual(node.current.bowler, { name: "Bumrah", balls: 4, runs: 14, wickets: 0, maidens: 0 });
    assert.deepEqual(node.current.recent, ["1", "4", "0", "wd", "nb", "6"]);
    assert.deepEqual(node.current.partnership, { runs: 14, balls: 4 });

    const entries = Object.values(renderCommentary(s));
    assert.equal(entries[0].kind, "info");
    assert.deepEqual(
      entries.slice(1).map((e) => [e.ball, e.kind, e.runs]),
      [
        ["0.1", "run", 1],
        ["0.2", "four", 4],
        ["0.3", "dot", 0],
        ["0.4", "wide", 1],
        ["0.4", "noball", 2],
        ["0.4", "six", 6],
      ],
    );
    assert.match(entries[2].text, /^Bumrah to Rizwan, FOUR!/);
    assert.match(entries[5].text, /no-ball/);
    assert.match(entries[5].text, /Free hit coming up/);
    for (const e of entries) assert.equal(e.innings, 1);
  });

  test("end of over: strike swaps, bowler must change, maidens count", () => {
    let s = newMatch();
    s = startInnings(s, { battingTeam: "home", striker: "Rohit", nonStriker: "Gill", bowler: "Shaheen" }, tick());
    s = play(s, "0 0 0 0 0 0");
    let node = renderMatch(s);
    assert.equal(node.current.bowler.maidens, 1);
    assert.equal(node.current.batters.b2.onStrike, true, "Gill on strike for the new over");
    assert.throws(() => play(s, "1"), /bowler/i);
    assert.throws(() => setBowler(s, "shaheen", tick()), /last over/);
    s = setBowler(s, "Naseem", tick());
    s = play(s, "b1");
    node = renderMatch(s);
    assert.deepEqual(node.current.bowler, { name: "Naseem", balls: 1, runs: 0, wickets: 0, maidens: 0 });
    assert.deepEqual(node.current.recent.slice(-1), ["b"]);
    const texts = Object.values(renderCommentary(s)).map((e) => e.text);
    assert.ok(texts.includes("End of over 1: IND 0/0. 0 runs from the over."));
  });

  test("wickets: new batter needed, partnership resets, free hit protects", () => {
    let s = newMatch();
    s = startInnings(s, { battingTeam: "home", striker: "Rohit", nonStriker: "Gill", bowler: "Shaheen" }, tick());
    s = play(s, "4 W");
    let node = renderMatch(s);
    assert.equal(node.innings.i1.wickets, 1);
    assert.deepEqual(Object.keys(node.current.batters), ["b1"]);
    assert.equal(node.current.batters.b1.name, "Gill");
    assert.deepEqual(node.current.partnership, { runs: 0, balls: 0 });
    assert.equal(node.current.bowler.wickets, 1);
    assert.throws(() => play(s, "1"), /new batter/);
    s = setBatter(s, "Kohli", tick());
    node = renderMatch(s);
    assert.deepEqual(node.current.batters.b2, { name: "Kohli", runs: 0, balls: 0, fours: 0, sixes: 0, onStrike: true });

    s = play(s, "nb");
    assert.throws(() => play(s, "W"), /Free hit/);
    s = recordBall(s, { type: "wicket", how: "run out", who: "nonStriker" }, tick());
    node = renderMatch(s);
    assert.equal(node.innings.i1.wickets, 2);
    assert.equal(node.current.bowler.wickets, 1, "run outs aren't the bowler's");
    const last = Object.values(renderCommentary(s)).at(-1);
    assert.equal(last.kind, "wicket");
    assert.match(last.text, /Run out/);
  });

  test("chase won by wickets, with need-from statusText", () => {
    let s = newMatch({ maxOvers: 1 });
    s = startInnings(s, { battingTeam: "away", striker: "Babar", nonStriker: "Rizwan", bowler: "Bumrah" }, tick());
    s = play(s, "1 1 1 1 1 1");
    let node = renderMatch(s);
    assert.equal(node.status, "break");
    assert.equal(node.statusText, "Innings break · India need 7 to win");
    assert.equal(node.current, undefined);

    s = startInnings(s, { striker: "Rohit", nonStriker: "Kohli", bowler: "Shaheen" }, tick());
    node = renderMatch(s);
    assert.equal(node.innings.i2.team, "home");
    assert.equal(node.innings.i2.target, 7);
    assert.equal(node.statusText, "India need 7 runs from 6 balls");
    s = play(s, "4 W");
    assert.equal(renderMatch(s).statusText, "India need 3 runs from 4 balls");
    s = setBatter(s, "Pant", tick());
    s = play(s, "1 2");
    node = renderMatch(s);
    assert.equal(node.status, "completed");
    assert.equal(node.statusText, "India won by 9 wickets");
    assert.equal(node.current, undefined);
    assert.throws(() => play(s, "1"), /over|innings/i);
  });

  test("defended total and tie", () => {
    let s = newMatch({ maxOvers: 1 });
    s = startInnings(s, { battingTeam: "home", striker: "A", nonStriker: "B", bowler: "X" }, tick());
    s = play(s, "6 6 0 0 0 0");
    s = startInnings(s, { striker: "C", nonStriker: "D", bowler: "Y" }, tick());
    const lost = play(s, "1 1 1 1 1 1");
    assert.equal(renderMatch(lost).statusText, "India won by 6 runs");
    const tied = play(s, "6 0 0 0 0 6");
    assert.equal(renderMatch(tied).statusText, "Match tied");
  });

  test("Test match: no maxOvers, lead/trail text, innings victory", () => {
    let s = newMatch({ format: "Test" });
    s = startInnings(s, { battingTeam: "home", striker: "A", nonStriker: "B", bowler: "X" }, tick());
    s = play(s, "6 6 6 6");
    s = endInnings(s, { declared: true }, tick());
    assert.equal(renderMatch(s).innings.i1.declared, true);
    s = startInnings(s, { striker: "C", nonStriker: "D", bowler: "Y" }, tick());
    s = play(s, "4");
    assert.equal(renderMatch(s).statusText, "Pakistan trail by 20 runs");
    s = endInnings(s, {}, tick());
    s = startInnings(s, { battingTeam: "away", striker: "E", nonStriker: "F", bowler: "Y" }, tick());
    s = play(s, "1");
    s = endInnings(s, {}, tick());
    const node = renderMatch(s);
    assert.equal(node.status, "completed");
    assert.equal(node.statusText, "India won by an innings and 19 runs");
    assert.deepEqual(Object.keys(node.innings), ["i1", "i2", "i3"]);
  });

  test("undo reverts the match and removes its commentary from the database", () => {
    let s = newMatch();
    s = startInnings(s, { battingTeam: "home", striker: "Rohit", nonStriker: "Gill", bowler: "Shaheen" }, tick());
    const before = s;
    s = play(s, "6");
    const added = liveUpdates(before, s);
    const addedIds = Object.keys(added).filter((k) => k.startsWith("commentary/"));
    assert.equal(addedIds.length, 1);
    const reverted = undo(s, tick());
    assert.equal(renderMatch(reverted).innings.i1.runs, 0);
    const updates = liveUpdates(s, reverted);
    assert.equal(updates[addedIds[0]], null);
    assert.equal(updates["matches/ind-pak"].innings.i1.runs, 0);
    const again = play(reverted, "4");
    const newIds = Object.keys(liveUpdates(reverted, again)).filter((k) => k.startsWith("commentary/"));
    assert.notEqual(newIds[0], addedIds[0], "commentary ids are never reused");
  });

  test("status overrides, notes and the commentary cap", () => {
    let s = newMatch();
    s = setStatus(s, { status: "break", statusText: "Rain delay" }, tick());
    assert.equal(renderMatch(s).statusText, "Rain delay");
    for (let i = 0; i < MAX_COMMENTARY + 10; i++) s = addNote(s, `note ${i}`, tick());
    const entries = Object.entries(renderCommentary(s));
    assert.equal(entries.length, MAX_COMMENTARY);
    assert.equal(entries.at(-1)[1].text, `note ${MAX_COMMENTARY + 9}`);
    const keys = entries.map(([k]) => k);
    assert.deepEqual([...keys].sort(), keys, "keys sort chronologically");
    s = setStatus(s, { status: "completed", statusText: "No result" }, tick());
    assert.equal(renderMatch(s).statusText, "No result");
  });
});
