import { describe, expect, test } from "vitest";
import {
  addPlayer,
  advance,
  buildQuestions,
  closeQuestion,
  everyoneAnswered,
  findByToken,
  GameError,
  hostView,
  newGame,
  playerView,
  scoreFor,
  submitAnswer,
  type GameState,
  type QuizPerson,
} from "../src/game-logic";

const PEOPLE: QuizPerson[] = [
  { id: 1, name: "Alex", photoKey: "eyes/00000000-0000-0000-0000-000000000001" },
  { id: 2, name: "Bea", photoKey: "eyes/00000000-0000-0000-0000-000000000002" },
  { id: 3, name: "Cam", photoKey: null },
  { id: 4, name: "Dom", photoKey: null },
  { id: 5, name: "Eve", photoKey: null },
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
    questions: buildQuestions(PEOPLE, {}, seeded()),
    settings: { questionSeconds: 10 },
    now: 0,
  });
}

describe("buildQuestions", () => {
  test("one question per guest with a photo, 4 choices including the right one", () => {
    const questions = buildQuestions(PEOPLE, {}, seeded());
    expect(questions).toHaveLength(2);
    for (const q of questions) {
      expect(q.choices).toHaveLength(4);
      expect(q.choices[q.correctIndex].personId).toBe(q.personId);
      expect(new Set(q.choices.map((c) => c.personId)).size).toBe(4);
    }
  });

  test("fewer guests than choices: every guest is a choice", () => {
    const questions = buildQuestions(PEOPLE.slice(0, 3), {}, seeded());
    expect(questions[0].choices).toHaveLength(3);
  });

  test("needs a photo", () => {
    expect(() => buildQuestions(PEOPLE.slice(2))).toThrow(GameError);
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
    submitAnswer(state, "a", right, 1_000);
    submitAnswer(state, "b", (right + 1) % 4, 2_000);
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

  test("no question without players", () => {
    expect(() => advance(game(), 0)).toThrow("at least one player");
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

describe("views", () => {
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
