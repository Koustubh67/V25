// Builds ../../database.rules.json — the Realtime Database security rules.
//
//   node rules/build.mjs           write the rules file
//   node rules/build.mjs --check   fail if the committed file is out of date
//
// There is no server code, so these rules are the only line of defence. Every write a client may make is
// one of the operations below; everything else is denied. The game constants here mirror the Swift models
// (ScoringRules.swift, MatchSession.swift, Lifeline.swift, MatchSettlement.swift) — change both together.
//
// Rules-engine facts these rules rely on (verified on the emulator):
//  • a multi-path update is checked against the combined final state (`newData` sees sibling paths);
//  • ServerValue.increment and ServerValue.TIMESTAMP are resolved before rules run, and equal `now`;
//  • an ancestor's .write sees the merged result of a deeper write;
//  • an error anywhere in an expression fails the whole rule, so every branch is guarded before it
//    dereferences anything that might be missing.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// ---------------------------------------------------------------------------------------------------
// Game constants (mirror the Swift models)
// ---------------------------------------------------------------------------------------------------

export const LIFELINES = { fiftyFifty: 40, dugoutPoll: 30, freeHit: 50, superSub: 60 };
export const STARTING_COINS = 100;
export const TOTAL_LEVELS = 50;
export const PASS_MARK = 4;
export const COINS_PER_CORRECT = 5;
export const CAREER_PASS_BONUS = 20;
export const FIRST_CLEAR_BONUS = 50;
export const MAX_LIFELINES_PER_MATCH = 3;
export const MAX_PURCHASE_QUANTITY = 10;
/** Fastest plausible pace, wall-clock, per counted ball (includes reading time). */
export const MIN_MS_PER_BALL = 700;

/** Per-mode caps. `maxPointsPerBall` is the best possible single ball under each mode's rules. */
export const MODES = {
  career: { maxBalls: 6, maxWickets: 3, maxPointsPerBall: 1000 }, // (100+150) × 4 (6-ball streak), no Powerplay
  superOver: { maxBalls: 80, maxWickets: 0, maxPointsPerBall: 1200 }, // (100+100) × 6
  testMatch: { maxBalls: 200, maxWickets: 3, maxPointsPerBall: 2000 }, // (100+150) × 4 × 2 Powerplay
  livePulse: { maxBalls: 10, maxWickets: 0, maxPointsPerBall: 2000 },
};

const LIFELINE_TYPES = Object.keys(LIFELINES);
const STATS = ["matchesPlayed", "correctAnswers", "bestStreak", "totalScore"];
const RESULT_FIELDS = ["score", "correct", "ballsFaced", "wicketsLost", "bestStreak", "stars", "passed", "coins", "xp", "lifelines"];
const BOARD_ID = "/^(S[0-9]{4}-[0-9]{2}_([A-Z]{2}|GLOBAL)|W[0-9]{4}-[0-9]{2}_GLOBAL)$/";

// ---------------------------------------------------------------------------------------------------
// Expression helpers
// ---------------------------------------------------------------------------------------------------

const all = (...parts) => parts.filter(Boolean).map((p) => `(${p})`).join(" && ");
const any = (...parts) => parts.filter(Boolean).map((p) => `(${p})`).join(" || ");
const list = (items) => `[${items.map((i) => `'${i}'`).join(", ")}]`;
const owner = "auth != null && auth.uid == $uid";

/** `node.child(path)` chain builder for readability. */
const at = (node, path) => `${node}.child('${path}')`;
const val = (node, path) => `${at(node, path)}.val()`;
const isInt = (expr) => `${expr}.isNumber() && ${expr}.val() % 1 == 0`;
const nonNegativeInt = `newData.isNumber() && newData.val() % 1 == 0 && newData.val() >= 0`;

/** Climb from a rule location to the post-write root. */
const newRootFrom = (depth) => `newData${".parent()".repeat(depth)}`;

// ---------------------------------------------------------------------------------------------------
// /users/$uid/wallet — coins, XP, lifelines, progress. Only three shapes of change are allowed.
// ---------------------------------------------------------------------------------------------------

const W = (p) => val("newData", p); // wallet after the write
const O = (p) => val("data", p); // wallet before the write
const walletNewRoot = newRootFrom(3); // wallet → $uid → users → root
const settledSession = `${walletNewRoot}.child('sessions').child($uid).child(newData.child('lastSession').val())`;
const R = (p) => val(settledSession, `result/${p}`);

const walletCreate = all(
  "!data.exists()",
  `${W("coins")} == ${STARTING_COINS}`,
  `${W("xp")} == 0`,
  `${W("unlockedLevel")} == 1`,
  ...LIFELINE_TYPES.map((t) => `${W(`inventory/${t}`)} == 1`),
  ...STATS.map((s) => `${W(`stats/${s}`)} == 0`),
  "!newData.child('lastSession').exists()",
  "!newData.child('lastPurchase').exists()",
  "!newData.child('levelStars').exists()",
);

const walletSettle = all(
  "data.exists()",
  "newData.child('lastSession').isString()",
  `${W("lastSession")} != ${O("lastSession")}`,
  `${val(settledSession, "status")} == 'completed'`,
  `${val(settledSession, "completedAt")} == now`,
  `${W("coins")} == ${O("coins")} + ${R("coins")}`,
  `${W("xp")} == ${O("xp")} + ${R("xp")}`,
  ...LIFELINE_TYPES.map((t) => `${W(`inventory/${t}`)} == ${O(`inventory/${t}`)} - ${R(`lifelines/${t}`)}`),
  `${W("stats/matchesPlayed")} == ${O("stats/matchesPlayed")} + 1`,
  `${W("stats/correctAnswers")} == ${O("stats/correctAnswers")} + ${R("correct")}`,
  `${W("stats/totalScore")} == ${O("stats/totalScore")} + ${R("score")}`,
  any(
    all(`${W("stats/bestStreak")} == ${O("stats/bestStreak")}`, `${O("stats/bestStreak")} >= ${R("bestStreak")}`),
    all(`${W("stats/bestStreak")} == ${R("bestStreak")}`, `${R("bestStreak")} > ${O("stats/bestStreak")}`),
  ),
  any(
    `${W("unlockedLevel")} == ${O("unlockedLevel")}`,
    all(
      `${val(settledSession, "mode")} == 'career'`,
      `${R("passed")} == true`,
      `${W("unlockedLevel")} == ${val(settledSession, "level")} + 1`,
      `${W("unlockedLevel")} > ${O("unlockedLevel")}`,
      `${W("unlockedLevel")} <= ${TOTAL_LEVELS}`,
    ),
  ),
  `${W("lastPurchase/at")} == ${O("lastPurchase/at")}`,
);

const quantity = W("lastPurchase/quantity");
const walletPurchase = all(
  "data.exists()",
  `${W("lastSession")} == ${O("lastSession")}`,
  `${W("lastPurchase/at")} == now`,
  isInt("newData.child('lastPurchase/quantity')"),
  `${quantity} >= 1 && ${quantity} <= ${MAX_PURCHASE_QUANTITY}`,
  `${W("coins")} >= 0`,
  `${W("xp")} == ${O("xp")}`,
  `${W("unlockedLevel")} == ${O("unlockedLevel")}`,
  ...STATS.map((s) => `${W(`stats/${s}`)} == ${O(`stats/${s}`)}`),
  any(
    ...LIFELINE_TYPES.map((type) =>
      all(
        `${W("lastPurchase/type")} == '${type}'`,
        `${W("coins")} == ${O("coins")} - ${LIFELINES[type]} * ${quantity}`,
        `${W(`inventory/${type}`)} == ${O(`inventory/${type}`)} + ${quantity}`,
        ...LIFELINE_TYPES.filter((t) => t !== type).map((t) => `${W(`inventory/${t}`)} == ${O(`inventory/${t}`)}`),
      ),
    ),
  ),
);

// Stars can only change as part of settling that Career level, and only upwards.
const starsNewRoot = newRootFrom(5); // $key → levelStars → wallet → $uid → users → root
const starsLastSession = "newData.parent().parent().child('lastSession')";
const starsSession = `${starsNewRoot}.child('sessions').child($uid).child(${starsLastSession}.val())`;
const levelStarsValidate = all(
  "newData.isNumber() && newData.val() % 1 == 0 && newData.val() >= 1 && newData.val() <= 3",
  any(
    "newData.val() == data.val()",
    all(
      `${starsLastSession}.isString()`,
      `${val(starsSession, "completedAt")} == now`,
      `${val(starsSession, "mode")} == 'career'`,
      `$key == 'L' + ${val(starsSession, "level")}`,
      `newData.val() == ${val(starsSession, "result/stars")}`,
      "!data.exists() || newData.val() > data.val()",
    ),
  ),
);

// ---------------------------------------------------------------------------------------------------
// /sessions/$uid/$sid — a match. Created `active`, settled once to `completed`.
// ---------------------------------------------------------------------------------------------------

const r = (p) => val("newData", `result/${p}`);
const previousStars = "root.child('users').child($uid).child('wallet/levelStars').child('L' + data.child('level').val())";
const nonCareerRewards = all(`${r("passed")} == true`, `${r("stars")} == 0`, `${r("coins")} == ${r("correct")} * ${COINS_PER_CORRECT}`);

const modeChecks = Object.entries(MODES).map(([mode, caps]) =>
  all(
    `data.child('mode').val() == '${mode}'`,
    `${r("ballsFaced")} <= ${caps.maxBalls}`,
    `${r("wicketsLost")} <= ${caps.maxWickets}`,
    `${r("score")} <= ${r("correct")} * ${caps.maxPointsPerBall}`,
    mode === "career"
      ? all(
          any(
            all(`${r("correct")} >= ${PASS_MARK}`, `${r("passed")} == true`, `${r("stars")} == ${r("correct")} - ${PASS_MARK - 1}`),
            all(`${r("correct")} < ${PASS_MARK}`, `${r("passed")} == false`, `${r("stars")} == 0`),
          ),
          any(
            all(`${r("correct")} < ${PASS_MARK}`, `${r("coins")} == ${r("correct")} * ${COINS_PER_CORRECT}`),
            all(
              `${r("correct")} >= ${PASS_MARK}`,
              `${previousStars}.exists()`,
              `${r("coins")} == ${r("correct")} * ${COINS_PER_CORRECT} + ${CAREER_PASS_BONUS}`,
            ),
            all(
              `${r("correct")} >= ${PASS_MARK}`,
              `!${previousStars}.exists()`,
              `${r("coins")} == ${r("correct")} * ${COINS_PER_CORRECT} + ${CAREER_PASS_BONUS + FIRST_CLEAR_BONUS}`,
            ),
          ),
        )
      : nonCareerRewards,
  ),
);

const unlockedLevel = "root.child('users').child($uid).child('wallet/unlockedLevel')";
const sessionCreate = all(
  "!data.exists()",
  "newData.child('status').val() == 'active'",
  "newData.child('startedAt').val() == now",
  "!newData.child('completedAt').exists()",
  "!newData.child('result').exists()",
  "!newData.child('balls').exists()",
  any(
    "newData.child('mode').val() != 'career'",
    all(isInt("newData.child('level')"), `${unlockedLevel}.isNumber()`, `newData.child('level').val() <= ${unlockedLevel}.val()`),
  ),
  any("newData.child('mode').val() != 'livePulse'", "newData.child('challengeId').isString()"),
);

const sessionSettle = all(
  "data.exists()",
  "data.child('status').val() == 'active'",
  "newData.child('status').val() == 'completed'",
  "newData.child('completedAt').val() == now",
  ...["mode", "level", "challengeId", "startedAt"].map((f) => `${val("newData", f)} == ${val("data", f)}`),
  `newData.child('result').hasChildren(${list(RESULT_FIELDS)})`,
  `newData.child('result/lifelines').hasChildren(${list(LIFELINE_TYPES)})`,
  `${r("correct")} <= ${r("ballsFaced")}`,
  `${r("bestStreak")} <= ${r("correct")}`,
  `${r("xp")} * 10 <= ${r("score")} && ${r("xp")} * 10 > ${r("score")} - 10`,
  `${LIFELINE_TYPES.map((t) => r(`lifelines/${t}`)).join(" + ")} <= ${MAX_LIFELINES_PER_MATCH}`,
  `now - data.child('startedAt').val() >= ${r("ballsFaced")} * ${MIN_MS_PER_BALL}`,
  any(...modeChecks),
);

// ---------------------------------------------------------------------------------------------------
// /leaderboards/$boardId/$uid — cumulative score, only raised by the session settled in the same write.
// ---------------------------------------------------------------------------------------------------

const boardNewRoot = newRootFrom(3); // $uid → $boardId → leaderboards → root
const boardWalletSession = `${boardNewRoot}.child('users').child($uid).child('wallet/lastSession')`;
const boardSession = `${boardNewRoot}.child('sessions').child($uid).child(${boardWalletSession}.val())`;
const boardProfile = (p) => `${boardNewRoot}.child('users').child($uid).child('profile/${p}').val()`;
const boardSettle = all(
  `$boardId.matches(${BOARD_ID})`,
  `${boardWalletSession}.isString()`,
  `newData.child('lastSession').val() == ${boardWalletSession}.val()`,
  "newData.child('lastSession').val() != data.child('lastSession').val()",
  `${val(boardSession, "completedAt")} == now`,
  `${at(boardSession, "result/score")}.isNumber()`,
  any(
    all("data.child('score').exists()", `newData.child('score').val() == data.child('score').val() + ${val(boardSession, "result/score")}`),
    all("!data.child('score').exists()", `newData.child('score').val() == ${val(boardSession, "result/score")}`),
  ),
  "newData.child('username').isString() && newData.child('countryCode').isString()",
  `newData.child('username').val() == ${boardProfile("username")}`,
  `newData.child('countryCode').val() == ${boardProfile("countryCode")}`,
  "newData.child('updatedAt').val() == now",
  any("$boardId.endsWith('_GLOBAL')", "$boardId.endsWith('_' + newData.child('countryCode').val())"),
);

// ---------------------------------------------------------------------------------------------------
// The rules tree
// ---------------------------------------------------------------------------------------------------

const noOtherChildren = { $other: { ".validate": false } };
const lifelineCounts = (validate) => ({
  ...Object.fromEntries(LIFELINE_TYPES.map((t) => [t, { ".validate": validate }])),
  ...noOtherChildren,
});

export const rules = {
  rules: {
    ".read": false,
    ".write": false,

    // Question bank: read-only for players; the owner uploads it with `npm run seed` (admin access).
    questions: {
      ".read": "auth != null",
    },

    // "Ask the Dugout" answer counts: anyone signed in may add exactly one to one option.
    questionStats: {
      ".read": "auth != null",
      $qid: {
        $option: {
          ".write": all(
            "auth != null",
            "$option.matches(/^o[0-3]$/)",
            "root.child('questions').child($qid).exists()",
            any("data.exists() && newData.val() == data.val() + 1", "!data.exists() && newData.val() == 1"),
          ),
        },
      },
    },

    // Optional hand-made Live Match Pulse challenges (written by the owner).
    dailyChallenges: {
      ".read": "auth != null",
      ".indexOn": ["expiresAt"],
    },

    // Live scores and ball-by-ball commentary. Written only by owner-run tools (tools/scorer.mjs,
    // tools/live-feed.mjs) with admin credentials; clients can never write here.
    live: {
      ".read": "auth != null",
      matches: {
        ".indexOn": ["startTime"],
      },
    },

    users: {
      $uid: {
        ".read": owner,
        // Account deletion: the owner may remove their whole record.
        ".write": `${owner} && !newData.exists()`,

        profile: {
          ".write": `${owner} && newData.exists()`,
          ".validate": "newData.hasChildren(['username', 'countryCode', 'createdAt'])",
          username: { ".validate": "newData.isString() && newData.val().matches(/^[A-Za-z0-9_]{3,20}$/)" },
          countryCode: { ".validate": "newData.isString() && newData.val().matches(/^[A-Z]{2}$/)" },
          createdAt: { ".validate": "newData.isNumber() && (newData.val() == data.val() || (!data.exists() && newData.val() == now))" },
          ...noOtherChildren,
        },

        wallet: {
          ".write": all(owner, any(walletCreate, walletSettle, walletPurchase)),
          ".validate": "newData.hasChildren(['coins', 'xp', 'unlockedLevel', 'inventory', 'stats'])",
          coins: { ".validate": nonNegativeInt },
          xp: { ".validate": nonNegativeInt },
          unlockedLevel: { ".validate": `${nonNegativeInt} && newData.val() >= 1 && newData.val() <= ${TOTAL_LEVELS}` },
          inventory: lifelineCounts(nonNegativeInt),
          stats: {
            ...Object.fromEntries(STATS.map((s) => [s, { ".validate": nonNegativeInt }])),
            ...noOtherChildren,
          },
          levelStars: {
            $key: { ".validate": all("$key.matches(/^L[0-9]{1,2}$/)", levelStarsValidate) },
          },
          lastSession: { ".validate": "newData.isString() && newData.val().length <= 64" },
          lastPurchase: {
            ".validate": "newData.hasChildren(['type', 'quantity', 'at'])",
            type: { ".validate": `newData.isString() && newData.val().matches(/^(${LIFELINE_TYPES.join("|")})$/)` },
            quantity: { ".validate": "newData.isNumber()" },
            at: { ".validate": "newData.isNumber()" },
            ...noOtherChildren,
          },
          ...noOtherChildren,
        },

        // Boards this player has scored on, so account deletion can find their entries.
        boards: {
          $boardId: {
            ".write": owner,
            ".validate": `newData.val() == true && $boardId.matches(${BOARD_ID})`,
          },
        },

        ...noOtherChildren,
      },
    },

    sessions: {
      $uid: {
        ".read": owner,
        ".write": `${owner} && !newData.exists()`,
        $sid: {
          ".write": all(owner, any(sessionCreate, sessionSettle)),
          ".validate": "$sid.length <= 64 && newData.hasChildren(['mode', 'status', 'startedAt'])",
          mode: { ".validate": `newData.isString() && newData.val().matches(/^(${Object.keys(MODES).join("|")})$/)` },
          level: { ".validate": `${nonNegativeInt} && newData.val() >= 1 && newData.val() <= ${TOTAL_LEVELS}` },
          challengeId: { ".validate": "newData.isString() && newData.val().length <= 64" },
          status: { ".validate": "newData.val() == 'active' || newData.val() == 'completed'" },
          startedAt: { ".validate": "newData.isNumber()" },
          completedAt: { ".validate": "newData.isNumber()" },
          result: {
            ...Object.fromEntries(
              RESULT_FIELDS.filter((f) => f !== "passed" && f !== "lifelines").map((f) => [f, { ".validate": nonNegativeInt }]),
            ),
            passed: { ".validate": "newData.isBoolean()" },
            lifelines: lifelineCounts(nonNegativeInt),
            ...noOtherChildren,
          },
          // Ball-by-ball log, kept for auditing: q = question id, a = chosen option, s = seconds left, l = lifelines.
          balls: {
            $i: {
              ".validate": "$i.matches(/^[0-9]{1,3}$/) && newData.hasChildren(['q', 's'])",
              q: { ".validate": "newData.isString() && newData.val().length <= 64" },
              a: { ".validate": `${nonNegativeInt} && newData.val() <= 3` },
              s: { ".validate": `${nonNegativeInt} && newData.val() <= 15` },
              l: lifelineCounts("newData.val() == true"),
              ...noOtherChildren,
            },
          },
          ...noOtherChildren,
        },
      },
    },

    leaderboards: {
      $boardId: {
        ".read": "auth != null",
        ".indexOn": ["score"],
        $uid: {
          ".write": all(owner, any("!newData.exists()", boardSettle)),
          ".validate": "newData.hasChildren(['username', 'countryCode', 'score', 'lastSession', 'updatedAt'])",
          username: { ".validate": "newData.isString()" },
          countryCode: { ".validate": "newData.isString()" },
          score: { ".validate": nonNegativeInt },
          lastSession: { ".validate": "newData.isString()" },
          updatedAt: { ".validate": "newData.isNumber()" },
          ...noOtherChildren,
        },
      },
    },
  },
};

// ---------------------------------------------------------------------------------------------------

const here = dirname(fileURLToPath(import.meta.url));
export const RULES_PATH = resolve(here, "../../database.rules.json");

export function renderRules() {
  return `${JSON.stringify(rules, null, 2)}\n`;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const output = renderRules();
  if (process.argv.includes("--check")) {
    let current = "";
    try {
      current = readFileSync(RULES_PATH, "utf8");
    } catch {}
    if (current !== output) {
      console.error("✖ database.rules.json is out of date. Run `npm run rules` in backend/.");
      process.exit(1);
    }
    console.log("✔ database.rules.json is up to date");
  } else {
    writeFileSync(RULES_PATH, output);
    console.log(`✔ Wrote ${RULES_PATH} (${output.length.toLocaleString()} bytes)`);
  }
}
