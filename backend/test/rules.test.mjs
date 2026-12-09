// Security-rules tests on the Realtime Database emulator.
//   npm test            (starts and stops the emulator for you)
//
// The settlement helper below writes exactly what the iOS app writes (RealtimeQuizRepository.swift).

import assert from "node:assert/strict";
import { after, before, beforeEach, describe, test } from "node:test";
import { readFileSync } from "node:fs";

import { assertFails, assertSucceeds, initializeTestEnvironment } from "@firebase/rules-unit-testing";
import { get, increment, ref, remove, serverTimestamp, set, update } from "firebase/database";

import { RULES_PATH } from "../rules/build.mjs";

const UID = "alice";
const OTHER = "bob";
const MONTH = "S2026-12";
const WEEK = "W2026-50";
const BOARDS = [`${MONTH}_GLOBAL`, `${MONTH}_IN`, `${WEEK}_GLOBAL`];
const LIFELINES = ["fiftyFifty", "dugoutPoll", "freeHit", "superSub"];

let env;

const dbFor = (uid) => (uid ? env.authenticatedContext(uid).database() : env.unauthenticatedContext().database());
const admin = (fn) => env.withSecurityRulesDisabled((context) => fn(context.database()));
const read = async (path) => {
  let value;
  await admin(async (db) => {
    value = (await get(ref(db, path))).val();
  });
  return value;
};

const starterWallet = () => ({
  coins: 100,
  xp: 0,
  unlockedLevel: 1,
  inventory: Object.fromEntries(LIFELINES.map((t) => [t, 1])),
  stats: { matchesPlayed: 0, correctAnswers: 0, bestStreak: 0, totalScore: 0 },
});

async function createPlayer(uid = UID, country = "IN") {
  await assertSucceeds(
    update(ref(dbFor(uid), `users/${uid}`), {
      profile: { username: `${uid}_99`, countryCode: country, createdAt: serverTimestamp() },
      wallet: starterWallet(),
    }),
  );
}

/** An active session that started `agoMs` ago (written as admin so tests don't have to wait). */
async function seedSession(sid, { mode = "career", level = 1, challengeId, agoMs = 60_000, uid = UID } = {}) {
  await admin((db) =>
    set(ref(db, `sessions/${uid}/${sid}`), {
      mode,
      ...(level !== undefined && mode === "career" ? { level } : {}),
      ...(challengeId ? { challengeId } : {}),
      status: "active",
      startedAt: Date.now() - agoMs,
    }),
  );
}

/** Legit result numbers for a match, mirroring MatchSettlement.swift. */
function result({ mode = "career", correct, ballsFaced, score, bestStreak = correct, wicketsLost = 0, lifelines = {}, firstClear = true }) {
  const isCareer = mode === "career";
  const passed = isCareer ? correct >= 4 : true;
  const stars = isCareer && passed ? correct - 3 : 0;
  const coins = correct * 5 + (isCareer && passed ? 20 : 0) + (isCareer && passed && firstClear ? 50 : 0);
  return {
    score,
    correct,
    ballsFaced,
    wicketsLost,
    bestStreak,
    stars,
    passed,
    coins,
    xp: Math.floor(score / 10),
    lifelines: Object.fromEntries(LIFELINES.map((t) => [t, lifelines[t] ?? 0])),
  };
}

/** The atomic multi-path update the app sends when a match ends. `tweak` lets tests corrupt one part. */
function settlement({ sid, res, wallet, level, mode = "career", uid = UID, profile = { username: `${uid}_99`, countryCode: "IN" }, boards = BOARDS, tweak = (u) => u }) {
  const u = {
    [`sessions/${uid}/${sid}/status`]: "completed",
    [`sessions/${uid}/${sid}/completedAt`]: serverTimestamp(),
    [`sessions/${uid}/${sid}/result`]: res,
    [`sessions/${uid}/${sid}/balls`]: Array.from({ length: res.ballsFaced }, (_, i) => ({ q: `q${i}`, a: 1, s: 12 })),
    [`users/${uid}/wallet/lastSession`]: sid,
    [`users/${uid}/wallet/coins`]: increment(res.coins),
    [`users/${uid}/wallet/xp`]: increment(res.xp),
    [`users/${uid}/wallet/stats/matchesPlayed`]: increment(1),
    [`users/${uid}/wallet/stats/correctAnswers`]: increment(res.correct),
    [`users/${uid}/wallet/stats/totalScore`]: increment(res.score),
  };
  for (const t of LIFELINES) {
    if (res.lifelines[t] > 0) u[`users/${uid}/wallet/inventory/${t}`] = increment(-res.lifelines[t]);
  }
  if (res.bestStreak > wallet.stats.bestStreak) u[`users/${uid}/wallet/stats/bestStreak`] = res.bestStreak;
  if (mode === "career" && res.passed && level + 1 > wallet.unlockedLevel) u[`users/${uid}/wallet/unlockedLevel`] = Math.min(level + 1, 50);
  if (mode === "career" && res.stars > (wallet.levelStars?.[`L${level}`] ?? 0)) u[`users/${uid}/wallet/levelStars/L${level}`] = res.stars;
  if (res.score > 0) {
    for (const board of boards) {
      u[`leaderboards/${board}/${uid}/score`] = increment(res.score);
      u[`leaderboards/${board}/${uid}/username`] = profile.username;
      u[`leaderboards/${board}/${uid}/countryCode`] = profile.countryCode;
      u[`leaderboards/${board}/${uid}/lastSession`] = sid;
      u[`leaderboards/${board}/${uid}/updatedAt`] = serverTimestamp();
      u[`users/${uid}/boards/${board}`] = true;
    }
  }
  return tweak(u);
}

const send = (uid, updates) => update(ref(dbFor(uid)), updates);

// A perfect Career over at level 1: 6/6 correct, 2,950 points (see ScoringTests.swift for the arithmetic).
const perfectOver = () => result({ correct: 6, ballsFaced: 6, score: 2950, bestStreak: 6 });

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-lofomatix",
    database: { host: "127.0.0.1", port: 9000, rules: readFileSync(RULES_PATH, "utf8") },
  });
});

after(async () => {
  await env?.cleanup();
});

beforeEach(async () => {
  await env.clearDatabase();
  await admin((db) =>
    set(ref(db, "questions"), {
      q_1: { prompt: "?", options: ["a", "b", "c", "d"], correctIndex: 0, difficulty: 1 },
    }),
  );
});

describe("profile & wallet creation", () => {
  test("a new player gets exactly the starter wallet", async () => {
    await createPlayer();
    assert.equal((await read(`users/${UID}/wallet/coins`)), 100);
  });

  test("can't start with extra coins", async () => {
    await assertFails(
      update(ref(dbFor(UID), `users/${UID}`), {
        profile: { username: "alice_99", countryCode: "IN", createdAt: serverTimestamp() },
        wallet: { ...starterWallet(), coins: 5000 },
      }),
    );
  });

  test("can't recreate a wallet over an existing one", async () => {
    await createPlayer();
    await assertFails(set(ref(dbFor(UID), `users/${UID}/wallet`), starterWallet()));
  });

  test("can't write someone else's profile", async () => {
    await assertFails(set(ref(dbFor(OTHER), `users/${UID}/profile/username`), "hacker"));
  });

  test("profile edits are validated", async () => {
    await createPlayer();
    await assertSucceeds(update(ref(dbFor(UID), `users/${UID}/profile`), { username: "Cover_Drive", countryCode: "AU" }));
    await assertFails(update(ref(dbFor(UID), `users/${UID}/profile`), { username: "no spaces!" }));
    await assertFails(update(ref(dbFor(UID), `users/${UID}/profile`), { countryCode: "india" }));
    await assertFails(update(ref(dbFor(UID), `users/${UID}/profile`), { isAdmin: true }));
  });
});

describe("wallet can't be edited directly", () => {
  test("coins, xp, lifelines and level are locked", async () => {
    await createPlayer();
    const db = dbFor(UID);
    await assertFails(set(ref(db, `users/${UID}/wallet/coins`), 99_999));
    await assertFails(set(ref(db, `users/${UID}/wallet/xp`), 99_999));
    await assertFails(set(ref(db, `users/${UID}/wallet/inventory/freeHit`), 50));
    await assertFails(set(ref(db, `users/${UID}/wallet/unlockedLevel`), 50));
    await assertFails(set(ref(db, `users/${UID}/wallet/levelStars/L1`), 3));
    await assertFails(remove(ref(db, `users/${UID}/wallet`)));
  });
});

describe("match sessions", () => {
  test("start a Career match at an unlocked level", async () => {
    await createPlayer();
    await assertSucceeds(
      set(ref(dbFor(UID), `sessions/${UID}/s1`), { mode: "career", level: 1, status: "active", startedAt: serverTimestamp() }),
    );
  });

  test("can't start a locked level, backdate a session or start one already completed", async () => {
    await createPlayer();
    const db = dbFor(UID);
    await assertFails(set(ref(db, `sessions/${UID}/s1`), { mode: "career", level: 7, status: "active", startedAt: serverTimestamp() }));
    await assertFails(set(ref(db, `sessions/${UID}/s2`), { mode: "superOver", status: "active", startedAt: Date.now() - 600_000 }));
    await assertFails(set(ref(db, `sessions/${UID}/s3`), { mode: "superOver", status: "completed", startedAt: serverTimestamp() }));
    await assertFails(set(ref(db, `sessions/${UID}/s4`), { mode: "livePulse", status: "active", startedAt: serverTimestamp() }));
  });

  test("can't open a session for someone else", async () => {
    await createPlayer(OTHER);
    await assertFails(
      set(ref(dbFor(UID), `sessions/${OTHER}/s1`), { mode: "superOver", status: "active", startedAt: serverTimestamp() }),
    );
  });
});

describe("settling a match", () => {
  test("a perfect Career over pays out, unlocks the next level and posts to all three boards", async () => {
    await createPlayer();
    await seedSession("s1");
    await assertSucceeds(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet: starterWallet(), level: 1 })));

    const wallet = await read(`users/${UID}/wallet`);
    assert.equal(wallet.coins, 100 + 6 * 5 + 20 + 50);
    assert.equal(wallet.xp, 295);
    assert.equal(wallet.unlockedLevel, 2);
    assert.deepEqual(wallet.levelStars, { L1: 3 });
    assert.equal(wallet.stats.matchesPlayed, 1);
    for (const board of BOARDS) assert.equal(await read(`leaderboards/${board}/${UID}/score`), 2950);
    assert.equal(await read(`sessions/${UID}/s1/status`), "completed");
  });

  test("a match can only be paid out once", async () => {
    await createPlayer();
    await seedSession("s1");
    await assertSucceeds(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet: starterWallet(), level: 1 })));
    const wallet = await read(`users/${UID}/wallet`);
    await assertFails(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet, level: 1 })));
  });

  test("a failed over pays 5 per correct, no stars, no unlock", async () => {
    await createPlayer();
    await seedSession("s1");
    const res = result({ correct: 3, ballsFaced: 6, wicketsLost: 3, score: 900, bestStreak: 2 });
    await assertSucceeds(send(UID, settlement({ sid: "s1", res, wallet: starterWallet(), level: 1 })));
    const wallet = await read(`users/${UID}/wallet`);
    assert.equal(wallet.coins, 115);
    assert.equal(wallet.unlockedLevel, 1);
    assert.equal(wallet.levelStars, undefined);
  });

  test("replaying a cleared level gets the pass bonus but not the first-clear bonus", async () => {
    await createPlayer();
    await seedSession("s1");
    await assertSucceeds(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet: starterWallet(), level: 1 })));
    const wallet = await read(`users/${UID}/wallet`);
    await seedSession("s2");
    await assertFails(send(UID, settlement({ sid: "s2", res: perfectOver(), wallet, level: 1 })));
    const replay = result({ correct: 6, ballsFaced: 6, score: 2950, firstClear: false });
    await assertSucceeds(send(UID, settlement({ sid: "s2", res: replay, wallet, level: 1 })));
  });

  test("Super Over with lifelines deducts them from the inventory", async () => {
    await createPlayer();
    await seedSession("s1", { mode: "superOver" });
    const res = result({ mode: "superOver", correct: 12, ballsFaced: 14, score: 9800, bestStreak: 9, lifelines: { freeHit: 1, fiftyFifty: 1 } });
    await assertSucceeds(send(UID, settlement({ sid: "s1", res, wallet: starterWallet(), mode: "superOver" })));
    const wallet = await read(`users/${UID}/wallet`);
    assert.equal(wallet.inventory.freeHit, 0);
    assert.equal(wallet.inventory.fiftyFifty, 0);
    assert.equal(wallet.inventory.superSub, 1);
    assert.equal(wallet.coins, 160);
  });

  const cheats = {
    "claiming extra coins": (u) => ({ ...u, [`users/${UID}/wallet/coins`]: increment(5000) }),
    "keeping used lifelines": (u) => {
      const copy = { ...u };
      delete copy[`users/${UID}/wallet/inventory/freeHit`];
      return copy;
    },
    "skipping a Career level": (u) => ({ ...u, [`users/${UID}/wallet/unlockedLevel`]: 9 }),
    "stars for another level": (u) => ({ ...u, [`users/${UID}/wallet/levelStars/L5`]: 3 }),
    "inflating a leaderboard": (u) => ({ ...u, [`leaderboards/${MONTH}_GLOBAL/${UID}/score`]: increment(1_000_000) }),
    "posting to another country's board": (u) => ({
      ...u,
      [`leaderboards/${MONTH}_AU/${UID}/score`]: increment(2950),
      [`leaderboards/${MONTH}_AU/${UID}/username`]: "alice_99",
      [`leaderboards/${MONTH}_AU/${UID}/countryCode`]: "IN",
      [`leaderboards/${MONTH}_AU/${UID}/lastSession`]: "s1",
      [`leaderboards/${MONTH}_AU/${UID}/updatedAt`]: serverTimestamp(),
    }),
    "posting someone else's board entry": (u) => ({
      ...u,
      [`leaderboards/${MONTH}_GLOBAL/${OTHER}/score`]: increment(2950),
    }),
    "a fake username on the board": (u) => ({ ...u, [`leaderboards/${MONTH}_GLOBAL/${UID}/username`]: "Legend" }),
  };

  for (const [name, tweak] of Object.entries(cheats)) {
    test(`rejects ${name}`, async () => {
      await createPlayer();
      await seedSession("s1");
      const res = result({ correct: 6, ballsFaced: 6, score: 2950, lifelines: { freeHit: 1 } });
      await assertFails(send(UID, settlement({ sid: "s1", res, wallet: starterWallet(), level: 1, tweak })));
      // The honest version of the same update goes through.
      await assertSucceeds(send(UID, settlement({ sid: "s1", res, wallet: starterWallet(), level: 1 })));
    });
  }

  const impossibleResults = {
    "more points than the mode allows": result({ correct: 6, ballsFaced: 6, score: 6001 }),
    "more correct answers than balls": result({ correct: 7, ballsFaced: 6, score: 2950 }),
    "more balls than an over": result({ correct: 6, ballsFaced: 7, score: 2950 }),
    "a pass with only 3 correct": { ...result({ correct: 3, ballsFaced: 6, score: 900 }), passed: true, stars: 1 },
    "wrong XP": { ...perfectOver(), xp: 2000 },
    "more than 3 lifelines": result({ correct: 6, ballsFaced: 6, score: 2950, lifelines: { freeHit: 2, fiftyFifty: 2 } }),
  };

  for (const [name, res] of Object.entries(impossibleResults)) {
    test(`rejects ${name}`, async () => {
      await createPlayer();
      await admin((db) => update(ref(db, `users/${UID}/wallet/inventory`), { freeHit: 5, fiftyFifty: 5 }));
      await seedSession("s1");
      const wallet = await read(`users/${UID}/wallet`);
      await assertFails(send(UID, settlement({ sid: "s1", res, wallet, level: 1 })));
    });
  }

  test("rejects answers faster than a human can read", async () => {
    await createPlayer();
    await seedSession("s1", { agoMs: 2_000 }); // 6 balls need at least 4.2 s
    await assertFails(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet: starterWallet(), level: 1 })));
  });
});

describe("lifeline shop", () => {
  const purchase = (type, quantity, coins, extra = {}) => ({
    [`users/${UID}/wallet/coins`]: increment(-coins),
    [`users/${UID}/wallet/inventory/${type}`]: increment(quantity),
    [`users/${UID}/wallet/lastPurchase`]: { type, quantity, at: serverTimestamp() },
    ...extra,
  });

  test("buying at the listed price works", async () => {
    await createPlayer();
    await assertSucceeds(send(UID, purchase("dugoutPoll", 2, 60)));
    const wallet = await read(`users/${UID}/wallet`);
    assert.equal(wallet.coins, 40);
    assert.equal(wallet.inventory.dugoutPoll, 3);
  });

  test("can't underpay, overdraw, or sneak in other changes", async () => {
    await createPlayer();
    await assertFails(send(UID, purchase("superSub", 1, 10)));
    await assertFails(send(UID, purchase("superSub", 2, 120)));
    await assertFails(send(UID, purchase("freeHit", 1, 50, { [`users/${UID}/wallet/xp`]: increment(500) })));
    await assertFails(send(UID, purchase("freeHit", 1, 50, { [`users/${UID}/wallet/inventory/superSub`]: increment(3) })));
  });
});

describe("account deletion", () => {
  test("a player can delete all of their data in one update", async () => {
    await createPlayer();
    await seedSession("s1");
    await assertSucceeds(send(UID, settlement({ sid: "s1", res: perfectOver(), wallet: starterWallet(), level: 1 })));
    const updates = { [`users/${UID}`]: null, [`sessions/${UID}`]: null };
    for (const board of BOARDS) updates[`leaderboards/${board}/${UID}`] = null;
    await assertSucceeds(send(UID, updates));
    assert.equal(await read(`users/${UID}`), null);
    assert.equal(await read(`leaderboards/${MONTH}_GLOBAL/${UID}`), null);
  });

  test("but not someone else's", async () => {
    await createPlayer(OTHER);
    await assertFails(remove(ref(dbFor(UID), `users/${OTHER}`)));
    await assertFails(remove(ref(dbFor(UID), `sessions/${OTHER}`)));
  });
});

describe("reads", () => {
  test("players read the bank and boards, and only their own record", async () => {
    await createPlayer();
    await createPlayer(OTHER);
    await assertSucceeds(get(ref(dbFor(UID), "questions")));
    await assertSucceeds(get(ref(dbFor(UID), `leaderboards/${MONTH}_GLOBAL`)));
    await assertSucceeds(get(ref(dbFor(UID), `users/${UID}`)));
    await assertFails(get(ref(dbFor(UID), `users/${OTHER}`)));
    await assertFails(get(ref(dbFor(UID), `sessions/${OTHER}`)));
    await assertFails(get(ref(dbFor(null), "questions")));
    await assertFails(get(ref(dbFor(UID), "users")));
  });
});

describe("live scores", () => {
  const match = { title: "India vs Pakistan", format: "T20", status: "live", statusText: "", startTime: 1, updatedAt: 1 };

  beforeEach(async () => {
    await admin((db) =>
      update(ref(db, "live"), {
        "matches/m1": match,
        "commentary/m1/c1": { kind: "four", runs: 4, text: "FOUR!", ball: "0.1", at: 1 },
      }),
    );
  });

  test("signed-in players can read matches and commentary", async () => {
    await assertSucceeds(get(ref(dbFor(UID), "live/matches")));
    await assertSucceeds(get(ref(dbFor(UID), "live/matches/m1")));
    await assertSucceeds(get(ref(dbFor(UID), "live/commentary/m1")));
  });

  test("signed-out users can't read", async () => {
    await assertFails(get(ref(dbFor(null), "live/matches")));
    await assertFails(get(ref(dbFor(null), "live/commentary/m1")));
  });

  test("clients can never write", async () => {
    const db = dbFor(UID);
    await assertFails(set(ref(db, "live/matches/m1/statusText"), "hacked"));
    await assertFails(set(ref(db, "live/matches/m2"), match));
    await assertFails(remove(ref(db, "live/matches/m1")));
    await assertFails(set(ref(db, "live/commentary/m1/c2"), { kind: "six", text: "fake", at: 2 }));
    await assertFails(remove(ref(db, "live/commentary/m1")));
    await assertFails(update(ref(db), { "live/matches/m1/title": "x" }));
    await assertFails(set(ref(dbFor(null), "live/matches/m3"), match));
    assert.equal(await read("live/matches/m1/statusText"), "");
  });

  test("scorecards: signed-in players read, nobody writes", async () => {
    const card = { team: "home", batting: { b01: { name: "Rohit", dismissal: "not out", runs: 4, balls: 2, fours: 1, sixes: 0 } } };
    await admin((db) => set(ref(db, "live/scorecards/m1/i1"), card));
    await assertSucceeds(get(ref(dbFor(UID), "live/scorecards/m1")));
    await assertFails(get(ref(dbFor(null), "live/scorecards/m1")));
    await assertFails(set(ref(dbFor(UID), "live/scorecards/m1/i1/batting/b01/runs"), 400));
    await assertFails(set(ref(dbFor(UID), "live/scorecards/m2/i1"), card));
    await assertFails(remove(ref(dbFor(UID), "live/scorecards/m1")));
    assert.equal(await read("live/scorecards/m1/i1/batting/b01/runs"), 4);
  });
});

describe("Ask the Dugout stats", () => {
  test("one vote at a time, on real questions only", async () => {
    const db = dbFor(UID);
    await assertSucceeds(set(ref(db, "questionStats/q_1/o2"), 1));
    await assertSucceeds(set(ref(db, "questionStats/q_1/o2"), increment(1)));
    await assertFails(set(ref(db, "questionStats/q_1/o2"), increment(10)));
    await assertFails(set(ref(db, "questionStats/q_1/o7"), 1));
    await assertFails(set(ref(db, "questionStats/nope/o1"), 1));
    assert.equal(await read("questionStats/q_1/o2"), 2);
  });
});
