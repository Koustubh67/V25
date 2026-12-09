// CricketData.org mapper + feed poll step, against a saved sample response:  npm run test:live

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { describe, test } from "node:test";

import { bbbEvents, inningsSide, mapMatch, oversToBalls, shortName } from "../../tools/live/cricketdata.mjs";
import { emptyFeedState, pollStep } from "../../tools/live-feed.mjs";

const sample = JSON.parse(readFileSync(new URL("../fixtures/cricketdata-currentMatches.sample.json", import.meta.url), "utf8"));
const [indPak, ashes, nzSl, county] = sample.data;
const NOW = Date.UTC(2026, 11, 7, 16, 0, 0);
const HOUR = 3600_000;

const withScore = (m, scores, extra = {}) => ({ ...m, score: scores, ...extra });

describe("CricketData.org mapping", () => {
  test("overs, inning labels and short names", () => {
    assert.equal(oversToBalls(16.2), 98);
    assert.equal(oversToBalls(20), 120);
    assert.equal(oversToBalls("37.4"), 226);
    assert.equal(oversToBalls(102.4), 616);
    assert.equal(oversToBalls(undefined), 0);
    assert.equal(inningsSide("Middlesex,Northamptonshire Inning 1", "Middlesex", "Northamptonshire"), "home");
    assert.equal(inningsSide("northamptonshire Inning 1", "Middlesex", "Northamptonshire"), "away");
    assert.equal(inningsSide("India Women Inning 1", "India Women", "Pakistan Women"), "home");
    assert.equal(shortName("West Indies"), "WI");
    assert.equal(shortName("India Women"), "IND-W");
    assert.equal(shortName("Middlesex"), "MID");
  });

  test("a live T20 chase maps to the P.3 node", () => {
    const { id, node } = mapMatch(indPak, NOW);
    assert.equal(id, "cd-7c1e2a90-1111-4c5e-9b0a-ind000pak001");
    assert.deepEqual(node, {
      title: "India vs Pakistan",
      format: "T20",
      status: "live",
      statusText: "India need 34 runs in 22 balls",
      startTime: Date.UTC(2026, 11, 7, 14, 0, 0),
      updatedAt: NOW,
      teams: { home: { name: "India", short: "IND", code: "IN" }, away: { name: "Pakistan", short: "PAK", code: "PK" } },
      series: "4th Match, Group A, Asia Cup 2026",
      venue: "Dubai International Cricket Stadium, Dubai",
      maxOvers: 20,
      priority: 105,
      innings: {
        i1: { team: "away", runs: 172, wickets: 6, balls: 120 },
        i2: { team: "home", runs: 139, wickets: 4, balls: 98, target: 173 },
      },
    });
  });

  test("Tests, upcoming games, odd match types and breaks", () => {
    const test = mapMatch(ashes, NOW).node;
    assert.equal(test.format, "Test");
    assert.equal(test.status, "completed");
    assert.equal("maxOvers" in test, false);
    assert.deepEqual(Object.keys(test.innings), ["i1", "i2", "i3", "i4"]);
    assert.equal(test.innings.i4.target, 435);
    assert.equal(test.teams.away.code, undefined, "England has no ISO flag");

    const upcoming = mapMatch(nzSl, NOW).node;
    assert.equal(upcoming.status, "upcoming");
    assert.equal(upcoming.maxOvers, 50);
    assert.equal(upcoming.innings, undefined);

    const c = mapMatch(county, NOW).node;
    assert.equal(c.status, "break");
    assert.equal(c.format, "Match");
    assert.deepEqual(c.innings.i1, { team: "home", runs: 255, wickets: 10, balls: 329 });
    assert.equal(c.innings.i2.team, "away");
  });
});

describe("live feed poll step", () => {
  test("first poll writes every match and one intro line per started match", () => {
    const { updates, state } = pollStep(emptyFeedState(), sample.data, NOW);
    assert.equal(Object.keys(updates).filter((k) => k.startsWith("matches/")).length, 4);
    const comments = Object.entries(updates).filter(([k]) => k.startsWith("commentary/"));
    assert.equal(comments.length, 3, "upcoming match gets no intro");
    assert.equal(comments[0][1].text, "India vs Pakistan: India need 34 runs in 22 balls");
    assert.equal(Object.keys(state.matches).length, 4);
  });

  test("score changes become commentary; an unchanged poll writes nothing", () => {
    let { state } = pollStep(emptyFeedState(), [indPak], NOW);
    const id = "cd-7c1e2a90-1111-4c5e-9b0a-ind000pak001";

    let step = pollStep(state, [withScore(indPak, [indPak.score[0], { ...indPak.score[1], r: 143, o: 16.3 }])], NOW + 60_000);
    let entries = Object.entries(step.updates).filter(([k]) => k.startsWith(`commentary/${id}/`)).map(([, v]) => v);
    assert.deepEqual(entries, [{ at: NOW + 60_000, ball: "16.3", kind: "four", runs: 4, text: "FOUR! IND 143/4 (16.3 ov) · 4 runs from the last 1 ball.", innings: 2 }]);
    assert.equal(step.updates[`matches/${id}`].innings.i2.runs, 143);
    state = step.state;

    step = pollStep(state, [withScore(indPak, [indPak.score[0], { ...indPak.score[1], r: 144, w: 5, o: 17 }])], NOW + 120_000);
    entries = Object.entries(step.updates).filter(([k]) => k.startsWith("commentary/")).map(([, v]) => v);
    assert.equal(entries[0].kind, "wicket");
    assert.equal(entries[0].ball, "16.6");
    assert.match(entries[0].text, /^WICKET! IND 144\/5 \(17 ov\)/);
    state = step.state;

    step = pollStep(state, [withScore(indPak, [indPak.score[0], { ...indPak.score[1], r: 144, w: 5, o: 17 }])], NOW + 180_000);
    assert.deepEqual(step.updates, {});

    // Commentary keys sort chronologically across polls.
    const keys = state.matches[id].commentary;
    assert.deepEqual([...keys].sort(), keys);
  });

  test("status changes add a line; finished matches are pruned after 48 h and not re-added", () => {
    let { state } = pollStep(emptyFeedState(), [indPak], NOW);
    const id = "cd-7c1e2a90-1111-4c5e-9b0a-ind000pak001";
    const finished = { ...indPak, matchEnded: true, status: "Pakistan won by 12 runs" };
    let step = pollStep(state, [finished], NOW + HOUR);
    const texts = Object.entries(step.updates).filter(([k]) => k.startsWith("commentary/")).map(([, v]) => v.text);
    assert.ok(texts.includes("Pakistan won by 12 runs"));
    assert.equal(step.updates[`matches/${id}`].status, "completed");

    step = pollStep(step.state, [finished], NOW + 50 * HOUR);
    assert.equal(step.updates[`matches/${id}`], null);
    assert.equal(step.updates[`commentary/${id}`], null);
    assert.equal(step.state.matches[id], undefined);

    step = pollStep(step.state, [finished], NOW + 51 * HOUR);
    assert.deepEqual(step.updates, {});
  });

  test("ball-by-ball (unverified format) is deduped across polls", () => {
    const bbb = {
      bbb: [
        { n: 1, inning: 1, over: 16, ball: 3, batsman: { name: "Kohli" }, bowler: { name: "Shaheen" }, runs: 4 },
        { n: 2, inning: 1, over: 16, ball: 4, batsman: { name: "Kohli" }, bowler: { name: "Shaheen" }, runs: 0, dismissal: "caught" },
        { n: 3, inning: 1, over: 16, ball: 5, batsman: "Pandya", bowler: "Shaheen", runs: 1, penalty: "wide" },
      ],
    };
    const events = bbbEvents(bbb, NOW);
    assert.deepEqual(events.map((e) => [e.key, e.entry.ball, e.entry.kind]), [["1", "16.3", "four"], ["2", "16.4", "wicket"], ["3", "16.5", "wide"]]);
    assert.match(events[0].entry.text, /^Shaheen to Kohli, FOUR!/);

    let step = pollStep(emptyFeedState(), [indPak], NOW, { bbbById: { [indPak.id]: bbb } });
    const count = (u) => Object.entries(u).filter(([k, v]) => k.startsWith("commentary/") && v).length;
    assert.equal(count(step.updates), 4, "3 balls + intro line");
    step = pollStep(step.state, [indPak], NOW + 60_000, { bbbById: { [indPak.id]: bbb } });
    assert.equal(count(step.updates), 0);
  });
});

describe("CricketData.org scorecards (documented, unverified format)", async () => {
  const { mapScorecard, tossText } = await import("../../tools/live/cricketdata.mjs");
  const scorecard = JSON.parse(readFileSync(new URL("../fixtures/cricketdata-match_scorecard.sample.json", import.meta.url), "utf8")).data;
  const node = mapMatch(indPak, NOW).node;

  test("toss text", () => {
    assert.equal(tossText({ tossWinner: "pakistan", tossChoice: "bat" }), "Pakistan won the toss and chose to bat");
    assert.equal(tossText({ tossWinner: "New Zealand", tossChoice: "field" }), "New Zealand won the toss and chose to bowl");
    assert.equal(tossText({ tossWinner: "" }), undefined);
    assert.equal(tossText({}), undefined);
  });

  test("maps innings to the P.6 shape", () => {
    const { cards, toss } = mapScorecard(scorecard, node);
    assert.equal(toss, "Pakistan won the toss and chose to bat");
    assert.deepEqual(Object.keys(cards), ["i1", "i2"]);
    assert.deepEqual(cards.i1, {
      team: "away",
      batting: {
        b01: { name: "Babar Azam", dismissal: "c Ravindra Jadeja b Jasprit Bumrah", runs: 58, balls: 41, fours: 6, sixes: 1 },
        b02: { name: "Mohammad Rizwan", dismissal: "b Arshdeep Singh", runs: 44, balls: 35, fours: 4, sixes: 0 },
        b03: { name: "Fakhar Zaman", dismissal: "not out", runs: 39, balls: 22, fours: 2, sixes: 3 },
        b04: { name: "Shadab Khan", dismissal: "not out", runs: 12, balls: 8, fours: 1, sixes: 0 },
      },
      bowling: {
        w01: { name: "Jasprit Bumrah", balls: 24, maidens: 0, runs: 28, wickets: 2, wides: 1, noballs: 0 },
        w02: { name: "Arshdeep Singh", balls: 24, maidens: 1, runs: 31, wickets: 1, wides: 2, noballs: 1 },
        w03: { name: "Kuldeep Yadav", balls: 22, maidens: 0, runs: 36, wickets: 0, wides: 0, noballs: 0 },
      },
      extras: { b: 4, lb: 6, wd: 6, nb: 2, p: 1, total: 19 },
    });
    assert.equal(cards.i2.team, "home");
    assert.deepEqual(Object.keys(cards.i2.batting), ["b01", "b02"], "rows without a name are skipped");
    assert.equal(cards.i2.batting.b02.dismissal, "not out", "'batting' → not out");
    assert.deepEqual(cards.i2.bowling.w01, { name: "Shaheen Afridi", balls: 20, maidens: 0, runs: 25, wickets: 1, wides: 0, noballs: 0 });
    assert.equal(cards.i1.fow, undefined);
    assert.equal(cards.i1.yetToBat, undefined);
    assert.deepEqual(mapScorecard({}, node), { cards: {} });
    assert.deepEqual(mapScorecard({ scorecard: [null, "x"] }, node), { cards: {} });
  });

  test("feed writes scorecards + toss, only when changed, rewrites on force, prunes with the match", () => {
    const id = "cd-7c1e2a90-1111-4c5e-9b0a-ind000pak001";
    let step = pollStep(emptyFeedState(), [indPak], NOW, { scorecardById: { [indPak.id]: scorecard } });
    assert.equal(step.updates[`matches/${id}`].toss, "Pakistan won the toss and chose to bat");
    assert.equal(step.updates[`scorecards/${id}/i1`].batting.b01.name, "Babar Azam");
    assert.ok(step.updates[`scorecards/${id}/i2`]);

    // Same data again: nothing to write. A poll without a scorecard keeps the toss.
    step = pollStep(step.state, [indPak], NOW + 60_000, { scorecardById: { [indPak.id]: scorecard } });
    assert.deepEqual(step.updates, {});
    step = pollStep(step.state, [indPak], NOW + 120_000);
    assert.deepEqual(step.updates, {});
    assert.equal(step.state.matches[id].node.toss, "Pakistan won the toss and chose to bat");

    // Force (first poll after a restart) rewrites the match node and stored cards.
    const forced = pollStep(step.state, [indPak], NOW + 180_000, { force: true });
    assert.ok(forced.updates[`matches/${id}`]);
    assert.ok(forced.updates[`scorecards/${id}/i1`]);

    // A changed card is rewritten alone.
    const changed = structuredClone(scorecard);
    changed.scorecard[1].batting[1].r = 75;
    step = pollStep(step.state, [indPak], NOW + 240_000, { scorecardById: { [indPak.id]: changed } });
    assert.deepEqual(Object.keys(step.updates).filter((k) => k.startsWith("scorecards/")), [`scorecards/${id}/i2`]);

    const finished = { ...indPak, matchEnded: true, status: "India won by 4 wickets" };
    step = pollStep(step.state, [finished], NOW + HOUR, { scorecardById: { [indPak.id]: changed } });
    assert.equal(step.state.matches[id].finalCard, true);
    step = pollStep(step.state, [finished], NOW + 60 * HOUR, { scorecardById: { [indPak.id]: changed } });
    assert.equal(step.updates[`scorecards/${id}`], null);
    assert.equal(Object.keys(step.updates).some((k) => k.startsWith(`scorecards/${id}/`)), false);
  });
});
