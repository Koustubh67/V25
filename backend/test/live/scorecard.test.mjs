// Scorecards (PLAN.md P.6) from the live scoring engine:  npm run test:live

import assert from "node:assert/strict";
import { describe, test } from "node:test";

import {
  createMatch,
  deleteUpdates,
  dismissalText,
  liveUpdates,
  normalizeState,
  recordBall,
  renderCommentary,
  renderMatch,
  renderScorecards,
  retireBatter,
  rowKey,
  setBatter,
  setBowler,
  setDetails,
  startInnings,
  undo,
} from "../../tools/live/engine.mjs";

const T0 = Date.UTC(2026, 11, 7, 14, 0, 0);
let clock = T0;
const tick = () => (clock += 1000);
const XI = ["Rohit", "Gill", "Kohli", "Pant", "Hardik", "Jadeja", "Axar", "Bumrah", "Kuldeep", "Siraj", "Arshdeep"];

const ball = (s, b) => recordBall(s, b, tick());

/** Over 1 (Shaheen): 1, wd, nb, lb2, 0, W c Rizwan, b1, 4 → over 2 (Naseem): c & b. */
function scoredInnings({ xi = XI.join("\n") } = {}) {
  let s = createMatch(
    {
      id: "ind-pak",
      home: { name: "India", short: "IND", code: "IN" },
      away: { name: "Pakistan", short: "PAK", code: "PK" },
      format: "T20",
      toss: "Pakistan won the toss and chose to bowl",
      xiHome: xi,
    },
    T0,
  );
  s = startInnings(s, { battingTeam: "home", striker: "Rohit", nonStriker: "Gill", bowler: "Shaheen" }, tick());
  s = ball(s, { type: "runs", runs: 1 }); // Rohit 1 → Gill on strike
  s = ball(s, { type: "wide" });
  s = ball(s, { type: "noball" }); // free hit next
  s = ball(s, { type: "legbye", runs: 2 }); // the free hit
  s = ball(s, { type: "runs", runs: 0 });
  s = ball(s, { type: "wicket", how: "caught", fielder: "Rizwan" }); // Gill c Rizwan b Shaheen — 5/1 after 4 balls
  s = setBatter(s, "Kohli", tick());
  s = ball(s, { type: "bye", runs: 1 }); // Kohli → Rohit on strike
  s = ball(s, { type: "runs", runs: 4 }); // end of over 1; Kohli on strike
  s = setBowler(s, "Naseem", tick());
  const beforeCandB = s;
  s = ball(s, { type: "wicket", how: "caught", fielder: "naseem" }); // c & b — 10/2 after 7 balls
  return { s, beforeCandB };
}

describe("scorecards", () => {
  test("dismissal texts", () => {
    const cases = [
      [{ how: "bowled", bowler: "Shaheen" }, "b Shaheen"],
      [{ how: "caught", bowler: "Naseem", fielder: "Rizwan" }, "c Rizwan b Naseem"],
      [{ how: "caught", bowler: "Naseem", fielder: " naseem " }, "c & b Naseem"],
      [{ how: "caught", bowler: "Naseem" }, "caught b Naseem"],
      [{ how: "lbw", bowler: "Shaheen" }, "lbw b Shaheen"],
      [{ how: "stumped", bowler: "Shadab", fielder: "Rizwan" }, "st Rizwan b Shadab"],
      [{ how: "stumped", bowler: "Shadab" }, "stumped b Shadab"],
      [{ how: "run out", bowler: "Shadab", fielder: "Fakhar" }, "run out (Fakhar)"],
      [{ how: "run out", bowler: "Shadab" }, "run out"],
      [{ how: "hit wicket", bowler: "Haris" }, "hit wicket b Haris"],
      [{ how: "retired hurt" }, "retired hurt"],
    ];
    for (const [input, expected] of cases) assert.equal(dismissalText(input), expected);
    assert.equal(rowKey("b", 0), "b01");
    assert.equal(rowKey("w", 9), "w10");
  });

  test("a full innings card: batting, bowling with extras, extras, FOW, yet to bat", () => {
    let { s } = scoredInnings();
    s = setBatter(s, "Pant", tick()); // replaces Kohli at the striker's end
    s = retireBatter(s, { who: "nonStriker" }, tick()); // Rohit retires hurt
    s = setBatter(s, "Hardik", tick());
    const { i1 } = renderScorecards(s);
    assert.deepEqual(i1, {
      team: "home",
      batting: {
        b01: { name: "Rohit", dismissal: "retired hurt", runs: 5, balls: 2, fours: 1, sixes: 0 },
        b02: { name: "Gill", dismissal: "c Rizwan b Shaheen", runs: 0, balls: 4, fours: 0, sixes: 0 },
        b03: { name: "Kohli", dismissal: "c & b Naseem", runs: 0, balls: 2, fours: 0, sixes: 0 },
        b04: { name: "Pant", dismissal: "not out", runs: 0, balls: 0, fours: 0, sixes: 0 },
        b05: { name: "Hardik", dismissal: "not out", runs: 0, balls: 0, fours: 0, sixes: 0 },
      },
      bowling: {
        w01: { name: "Shaheen", balls: 6, maidens: 0, runs: 7, wickets: 1, wides: 1, noballs: 1 },
        w02: { name: "Naseem", balls: 1, maidens: 0, runs: 0, wickets: 1, wides: 0, noballs: 0 },
      },
      extras: { b: 1, lb: 2, wd: 1, nb: 1, p: 0, total: 5 },
      fow: {
        f01: { runs: 5, wickets: 1, name: "Gill", balls: 4 },
        f02: { runs: 10, wickets: 2, name: "Kohli", balls: 7 },
      },
      yetToBat: ["Jadeja", "Axar", "Bumrah", "Kuldeep", "Siraj", "Arshdeep"],
    });

    const node = renderMatch(s);
    assert.equal(node.innings.i1.runs, 10);
    assert.equal(node.toss, "Pakistan won the toss and chose to bowl");
    const lb = Object.values(renderCommentary(s)).find((e) => e.ball === "0.2" && e.kind === "bye");
    assert.match(lb.text, /2 leg byes/);
    assert.equal(lb.runs, 2);
    assert.equal(Object.values(renderCommentary(s))[0].text, "Pakistan won the toss and chose to bowl");
  });

  test("leg byes show as 'lb' in recent balls and aren't charged to the bowler", () => {
    const { beforeCandB } = scoredInnings();
    assert.deepEqual(renderMatch(beforeCandB).current.recent, ["1", "wd", "nb", "lb", "0", "W", "b", "4"]);
  });

  test("retired batters can resume; dismissed batters can't come back", () => {
    let { s } = scoredInnings();
    assert.throws(() => setBatter(s, "Gill", tick()), /already batted/);
    assert.throws(() => setBatter(s, "Rohit", tick()), /already batting/);
    s = setBatter(s, "Pant", tick());
    s = retireBatter(s, { who: "striker" }, tick());
    s = setBatter(s, "pant", tick());
    assert.equal(renderScorecards(s).i1.batting.b04.dismissal, "not out");
    assert.equal(Object.keys(renderScorecards(s).i1.batting).length, 4);
  });

  test("undo reverts scorecards in the database update", () => {
    const { s, beforeCandB } = scoredInnings();
    const forward = liveUpdates(beforeCandB, s);
    assert.equal(forward["scorecards/ind-pak/i1"].fow.f02.name, "Kohli");
    const reverted = undo(s, tick());
    const back = liveUpdates(s, reverted);
    assert.deepEqual(Object.keys(back["scorecards/ind-pak/i1"].fow), ["f01"]);
    assert.equal(back["scorecards/ind-pak/i1"].batting.b03.dismissal, "not out");

    // Undoing the start of an innings removes its card.
    let m = createMatch({ id: "m2", home: { name: "A" }, away: { name: "B" } }, T0);
    const started = startInnings(m, { striker: "x", nonStriker: "y", bowler: "z" }, tick());
    assert.ok(liveUpdates(m, started)["scorecards/m2/i1"]);
    assert.equal(liveUpdates(started, undo(started, tick()))["scorecards/m2/i1"], null);
  });

  test("no XI → no yetToBat; details edit toss and XI; delete removes scorecards", () => {
    let { s } = scoredInnings({ xi: "" });
    assert.equal("yetToBat" in renderScorecards(s).i1, false);
    s = setDetails(s, { toss: "India won the toss and chose to bat", xiHome: "Rohit, Gill, Kohli, Pant" }, tick());
    assert.equal(renderMatch(s).toss, "India won the toss and chose to bat");
    assert.deepEqual(renderScorecards(s).i1.yetToBat, ["Pant"]);
    assert.equal(Object.values(renderCommentary(s)).at(-1).text, "India won the toss and chose to bat");
    assert.deepEqual(deleteUpdates("ind-pak"), { "matches/ind-pak": null, "commentary/ind-pak": null, "scorecards/ind-pak": null });
  });

  test("older saved states (before scorecards) still load and render", () => {
    const { s } = scoredInnings();
    const legacy = structuredClone(s);
    delete legacy.toss;
    delete legacy.xi;
    for (const inn of legacy.innings) {
      delete inn.fow;
      inn.extras = { wd: inn.extras.wd, nb: inn.extras.nb, b: inn.extras.b };
      for (const b of inn.batters) delete b.dismissal;
      for (const w of inn.bowlers) {
        delete w.wides;
        delete w.noballs;
      }
    }
    const card = renderScorecards(normalizeState(legacy)).i1;
    assert.equal(card.batting.b02.dismissal, "caught");
    assert.deepEqual(card.extras, { b: 1, lb: 0, wd: 1, nb: 1, p: 0, total: 3 });
    assert.equal(card.fow, undefined);
  });
});
