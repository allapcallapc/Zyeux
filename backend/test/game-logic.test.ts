import { describe, expect, test } from "vitest";
import {
  addPlayer,
  advance,
  buildQuestions,
  CHARACTERS,
  closeQuestion,
  everyoneAnswered,
  findByToken,
  GameError,
  hostView,
  newGame,
  PRACTICE_ANSWER,
  PRACTICE_PHOTO_ID,
  randomPool,
  weightedPool,
  weightedShuffle,
  playerView,
  scoreFor,
  submitAnswer,
  type GameState,
  type QuestionDef,
} from "../src/game-logic";

const DEFS: QuestionDef[] = [
  {
    photoKey: "eyes/00000000-0000-0000-0000-000000000001",
    faceKey: "eyes/face-0000-0000-0000-000000000001",
    cutoutKey: "eyes/cut-0000-0000-0000-000000000001",
    answer: "Mamie",
    choices: [],
    character: "snowman",
    eyeShape: "circles",
    eyeSpacing: 0.6,
    eyeBox: { x: 0.2, y: 0.3, w: 0.6, h: 0.1, faceAspect: 0.75 },
  },
  { photoKey: "eyes/00000000-0000-0000-0000-000000000002", answer: "Papi", choices: [] },
  { photoKey: "eyes/00000000-0000-0000-0000-000000000003", answer: "Mamie", choices: ["Rudolph", "Tante Lise", "mamie "] },
  { photoKey: "eyes/00000000-0000-0000-0000-000000000004", answer: "Oncle Jo", choices: ["Cam", "Dom"] },
];

function seeded(seed = 1) {
  return () => {
    seed = (seed * 16807) % 2147483647;
    return (seed - 1) / 2147483646;
  };
}

function game(): GameState {
  return newGame({
    code: "ABCD",
    hostKey: "host",
    questions: buildQuestions(DEFS, { count: 2 }, seeded()),
    settings: { questionSeconds: 10, tutorial: false },
    now: 0,
  });
}

describe("buildQuestions", () => {
  const byPhoto = (qs: ReturnType<typeof buildQuestions>, n: number) =>
    qs.find((q) => q.photoId.endsWith(String(n)))!;

  test("one question per photo; the same person can be in several", () => {
    const questions = buildQuestions(DEFS, {}, seeded());
    expect(questions).toHaveLength(4);
    for (const q of questions) expect(q.choices[q.correctIndex]).toBeTruthy();
    expect(byPhoto(questions, 1).choices[byPhoto(questions, 1).correctIndex]).toBe("Mamie");
    expect(byPhoto(questions, 3).choices[byPhoto(questions, 3).correctIndex]).toBe("Mamie");
  });

  test("typed names are the choices, without repeating the answer", () => {
    const q = byPhoto(buildQuestions(DEFS, {}, seeded()), 3);
    expect([...q.choices].sort().join(",")).toBe("Mamie,Rudolph,Tante Lise");
    const q4 = byPhoto(buildQuestions(DEFS, {}, seeded()), 4);
    expect(q4.choices).toHaveLength(3);
  });

  test("no typed names: 4 random names from the other questions", () => {
    const q = byPhoto(buildQuestions(DEFS, {}, seeded()), 1);
    expect(q.choices).toHaveLength(4);
    expect(new Set(q.choices.map((c) => c.toLowerCase())).size).toBe(4);
  });

  test("count limits the number of questions", () => {
    expect(buildQuestions(DEFS, { count: 2 }, seeded())).toHaveLength(2);
  });

  test("needs something to choose from", () => {
    expect(() => buildQuestions([{ photoKey: "eyes/x", answer: "Seul", choices: [] }])).toThrow(GameError);
  });
});

describe("scoring", () => {
  test("1000 when instant, 500 at the buzzer", () => {
    expect(scoreFor(0, 10_000)).toBe(1000);
    expect(scoreFor(5_000, 10_000)).toBe(750);
    expect(scoreFor(10_000, 10_000)).toBe(500);
    expect(scoreFor(99_000, 10_000)).toBe(500);
  });
});

describe("a full game", () => {
  test("lobby -> question -> reveal -> leaderboard -> ... -> podium", () => {
    const state = game();
    const a = addPlayer(state, "  Papa  Noël ", { id: "a", token: "ta" });
    const b = addPlayer(state, "Rudolph", { id: "b", token: "tb" });
    expect(a.name).toBe("Papa Noël");
    expect(() => addPlayer(state, "rudolph", { id: "c", token: "tc" })).toThrow("already");

    advance(state, 1_000);
    expect(state.phase).toBe("question");
    const right = state.questions[0].correctIndex;
    const wrong = (right + 1) % state.questions[0].choices.length;
    submitAnswer(state, "a", right, 1_000);
    submitAnswer(state, "b", wrong, 2_000);
    expect(() => submitAnswer(state, "a", right, 2_000)).toThrow("already");

    // Scores stay hidden until the question closes.
    expect(state.players.a.score).toBe(0);
    expect(everyoneAnswered(state, new Set(["a", "b"]))).toBe(true);
    closeQuestion(state);
    expect(state.phase).toBe("reveal");
    expect(state.players.a.score).toBe(1000);
    expect(state.players.b.score).toBe(0);
    expect(state.players.a.streak).toBe(1);

    advance(state, 5_000);
    expect(state.phase).toBe("leaderboard");
    advance(state, 6_000);
    expect(state.phase).toBe("question");
    advance(state, 7_000); // host skips the timer
    expect(state.phase).toBe("reveal");
    advance(state, 8_000);
    expect(state.phase).toBe("podium");
    expect(b.score).toBe(0);
  });

  test("can start with no players, who can still join later", () => {
    const state = game();
    advance(state, 0);
    expect(state.phase).toBe("question");
    // Nobody connected: the question waits for its timer, not for answers.
    expect(everyoneAnswered(state, new Set())).toBe(false);
    addPlayer(state, "Tard", { id: "t", token: "tt" });
    submitAnswer(state, "t", 0, 1_000);
    expect(everyoneAnswered(state, new Set(["t"]))).toBe(true);
  });

  test("too late after the buzzer", () => {
    const state = game();
    addPlayer(state, "A", { id: "a", token: "ta" });
    advance(state, 0);
    expect(() => submitAnswer(state, "a", 0, 11_000)).toThrow("Too late");
  });

  test("rejoin by token", () => {
    const state = game();
    addPlayer(state, "A", { id: "a", token: "ta" });
    expect(findByToken(state, "ta")?.id).toBe("a");
    expect(findByToken(state, "nope")).toBeNull();
  });
});

describe("characters", () => {
  test("the chosen character, or a random one", () => {
    const questions = buildQuestions(DEFS, {}, seeded());
    const q1 = questions.find((q) => q.photoId.endsWith("1"))!;
    expect(q1.character).toBe("snowman");
    expect(q1.eyeShape).toBe("circles");
    expect(q1.eyeSpacing).toBe(0.6);
    expect(questions.find((q) => q.photoId.endsWith("2"))!.eyeShape).toBe("pill");
    for (const q of questions) expect(CHARACTERS.includes(q.character)).toBe(true);
  });
});

describe("views", () => {
  test("the full face is only sent at the reveal", () => {
    const withFace = buildQuestions([DEFS[0], DEFS[1]], {}, seeded()).filter((q) => q.facePhotoId);
    const state = newGame({ code: "ABCD", hostKey: "host", questions: withFace, settings: { tutorial: false }, now: 0 });
    addPlayer(state, "A", { id: "a", token: "ta" });
    advance(state, 0);
    expect(JSON.stringify(playerView(state, "a", 0))).not.toContain("face-");
    expect(JSON.stringify(hostView(state, 0, new Set()))).not.toContain("face-");
    expect(JSON.stringify(playerView(state, "a", 0))).not.toContain("cut-");
    expect(JSON.stringify(hostView(state, 0, new Set()))).not.toContain("cut-");
    expect(JSON.stringify(playerView(state, "a", 0))).not.toContain("faceAspect");
    advance(state, 1); // reveal
    expect(playerView(state, "a", 1).reveal?.facePhotoId).toBe("face-0000-0000-0000-000000000001");
    expect(playerView(state, "a", 1).reveal?.cutoutPhotoId).toBe("cut-0000-0000-0000-000000000001");
    expect(hostView(state, 1, new Set()).reveal?.facePhotoId).toBe("face-0000-0000-0000-000000000001");
    expect(JSON.stringify(hostView(state, 1, new Set()).reveal?.faceBox)).toContain("faceAspect");
  });

  test("players with the same score share a place", () => {
    const state = game();
    for (const id of ["a", "b", "c", "d"]) addPlayer(state, id.toUpperCase(), { id, token: `t${id}` });
    state.players.a.score = 900;
    state.players.b.score = 700;
    state.players.c.score = 700;
    state.players.d.score = 100;
    expect(["a", "b", "c", "d"].map((id) => playerView(state, id, 0).me.rank)).toEqual([1, 2, 2, 4]);
  });

  test("players never see the answer before the reveal", () => {
    const state = game();
    addPlayer(state, "A", { id: "a", token: "secret-token" });
    advance(state, 0);
    const view = playerView(state, "a", 4_000);
    expect(view.reveal).toBeNull();
    expect(view.question?.remainingMs).toBe(6_000);
    expect(JSON.stringify(view)).not.toContain("correctIndex");
    expect(JSON.stringify(hostView(state, 0, new Set()))).not.toContain("hostKey");
    expect(JSON.stringify(view)).not.toContain("secret-token");
  });
});

describe("tutorial", () => {
  function tutorialGame(): GameState {
    const state = newGame({
      code: "ABCD",
      hostKey: "host",
      questions: buildQuestions(DEFS, { count: 2 }, seeded()),
      settings: { questionSeconds: 10 },
      now: 0,
      random: seeded(3),
    });
    addPlayer(state, "A", { id: "a", token: "ta" });
    addPlayer(state, "B", { id: "b", token: "tb" });
    return state;
  }

  test("is on by default: lobby, how to play, practice, then question 1", () => {
    const state = tutorialGame();
    advance(state, 0);
    expect(state.phase).toBe("howto");
    expect(hostView(state, 0, new Set()).question).toBeNull();
    advance(state, 1_000);
    expect(state.phase).toBe("question");
    const practice = hostView(state, 1_000, new Set()).question!;
    expect(practice).toMatchObject({ number: 0, practice: true, photoId: PRACTICE_PHOTO_ID, character: "penguin" });
    expect(practice.choices).toContain(PRACTICE_ANSWER);
    // A longer timer to discover the phone.
    expect(practice.remainingMs).toBe(30_000);
    advance(state, 2_000); // reveal
    expect(state.phase).toBe("reveal");
    advance(state, 3_000); // straight to question 1, no leaderboard
    expect(state.phase).toBe("question");
    expect(hostView(state, 3_000, new Set()).question).toMatchObject({ number: 1, practice: false, count: 2 });
  });

  test("the practice scores nothing, but players see how they did", () => {
    const state = tutorialGame();
    advance(state, 0);
    advance(state, 0);
    const right = state.practice!.correctIndex;
    expect(playerView(state, "a", 0).reveal).toBeNull();
    submitAnswer(state, "a", right, 1_000);
    submitAnswer(state, "b", (right + 1) % 4, 1_000);
    advance(state, 2_000);
    expect(playerView(state, "a", 2_000).reveal).toMatchObject({ correct: true });
    expect(playerView(state, "a", 2_000).reveal!.points).toBeGreaterThan(0);
    expect(playerView(state, "b", 2_000).reveal).toMatchObject({ correct: false, points: 0 });
    expect(state.players.a).toMatchObject({ score: 0, streak: 0, lastPoints: 0 });
    expect(hostView(state, 2_000, new Set()).reveal!.counts.reduce((x, y) => x + y)).toBe(2);
  });

  test("can be turned off", () => {
    const state = game();
    advance(state, 0);
    expect(state.phase).toBe("question");
    expect(hostView(state, 0, new Set()).question).toMatchObject({ number: 1, practice: false });
  });

  test("the last question still ends on the podium", () => {
    const state = tutorialGame();
    for (let t = 0; t < 7; t++) advance(state, t * 1_000);
    // howto, practice, practice reveal, q1, q1 reveal, leaderboard, q2
    expect(hostView(state, 7_000, new Set()).question).toMatchObject({ number: 2 });
    advance(state, 8_000);
    advance(state, 9_000);
    expect(state.phase).toBe("podium");
  });
});

describe("choice groups", () => {
  const everyone = ["Milan", "Éliott", "Henri", "Frimousse", "Lily", "Ald", "Môd", "Mamie"];
  const groups = [
    { name: "Enfants", members: ["Milan", "Éliott", "Henri"] },
    { name: "Chiens", members: ["Frimousse", "Lily"] },
    { name: "Famille Ald", members: ["Ald", "Môd", "milan", "Éliott", "Henri"] },
  ];

  test("auto: everyone sharing a group, across overlapping groups", () => {
    expect(randomPool("Milan", "auto", everyone, groups).sort()).toEqual(["Ald", "Éliott", "Henri", "Môd"].sort());
    expect(randomPool("Lily", null, everyone, groups)).toEqual(["Frimousse"]);
  });

  test("auto: someone in no group gets everyone", () => {
    expect(randomPool("Mamie", "auto", everyone, groups)).toHaveLength(everyone.length - 1);
  });

  test("all and ungrouped", () => {
    expect(randomPool("Milan", "all", everyone, groups)).toHaveLength(everyone.length - 1);
    expect(randomPool("Lily", "ungrouped", everyone, groups)).toEqual(["Mamie"]);
  });

  test("a game picks wrong choices from the groups, topped up when too few", () => {
    const defs: QuestionDef[] = everyone.map((answer, i) => ({ photoKey: `eyes/p${i}`, answer, choices: [] }));
    for (let seed = 1; seed < 20; seed++) {
      const questions = buildQuestions(defs, { groups }, seeded(seed));
      const henri = questions.find((q) => q.choices[q.correctIndex] === "Henri")!;
      expect(henri.choices).toHaveLength(4);
      for (const c of henri.choices) expect(["Milan", "Éliott", "Henri", "Ald", "Môd"]).toContain(c);
      // Lily's group has only Frimousse: 2 more from everyone.
      const lily = questions.find((q) => q.choices[q.correctIndex] === "Lily")!;
      expect(lily.choices).toHaveLength(4);
      expect(lily.choices).toContain("Frimousse");
    }
  });

  test("typed choices still win", () => {
    const defs: QuestionDef[] = [
      { photoKey: "eyes/a", answer: "Milan", choices: ["Mamie", "Lily", "Ald"] },
      { photoKey: "eyes/b", answer: "Henri", choices: [] },
    ];
    const [q] = buildQuestions(defs, { groups, count: 2 }, seeded()).filter((q) => q.choices.includes("Mamie"));
    expect(q.choices.sort()).toEqual(["Ald", "Lily", "Mamie", "Milan"]);
  });
});

describe("weighted wrong choices", () => {
  const groups = [
    { name: "Bruns", members: ["Jean", "Alex", "Alexis", "Guillaume", "Lorianne"] },
    { name: "Rides", members: ["Jean", "Alex", "Chantal", "Maude", "Mamie"] },
  ];
  const everyone = ["Jean", "Alex", "Alexis", "Guillaume", "Lorianne", "Chantal", "Maude", "Mamie", "Papi"];

  test("weight = number of groups shared with the answer", () => {
    const pool = weightedPool("Jean", "auto", everyone, groups);
    expect(pool.find((p) => p.name === "Alex")!.weight).toBe(2);
    expect(pool.find((p) => p.name === "Alexis")!.weight).toBe(1);
    expect(pool.some((p) => p.name === "Papi")).toBe(false);
    // Outside groups, everyone weighs 1.
    expect(weightedPool("Papi", "auto", everyone, groups).every((p) => p.weight === 1)).toBe(true);
  });

  test("people sharing more groups are offered more often", () => {
    const pool = weightedPool("Jean", "auto", everyone, groups);
    let alex = 0;
    let alexis = 0;
    const random = seeded(7);
    for (let i = 0; i < 4000; i++) {
      const picked = weightedShuffle(pool, random).slice(0, 3);
      if (picked.includes("Alex")) alex++;
      if (picked.includes("Alexis")) alexis++;
    }
    // Alex (weight 2) among 7 names, 3 picked: ~ 65%, each single ~ 39%.
    expect(alex / 4000).toBeGreaterThan(0.5);
    expect(alex).toBeGreaterThan(alexis * 1.4);
    // ...but never certain: still random.
    expect(alex).toBeLessThan(4000);
  });
});
