// Pure game rules: no Workers APIs, no I/O, so every rule here is unit
// tested directly (test/game-logic.test.ts) without spinning up a Worker.
// src/game-room.ts (the Durable Object) owns the I/O around it: it loads
// the GameState from storage, calls these functions, saves, and broadcasts
// the per-role views built by hostView()/playerView().

export type Phase = "lobby" | "question" | "reveal" | "leaderboard" | "podium";

/** A guest as the quiz sees them: everyone can be an answer choice, only
 * people with an eye photo can be a question. */
export interface QuizPerson {
  id: number;
  name: string;
  photoKey: string | null;
}

export interface Choice {
  personId: number;
  name: string;
}

export interface Question {
  personId: number;
  /** The R2 object id of the eye photo, served at GET /photos/:photoId. */
  photoId: string;
  choices: Choice[];
  correctIndex: number;
}

export interface Player {
  id: string;
  /** Secret the player's device keeps so it can rejoin after a reload or a
   * dropped connection without taking a new name. Never sent to others. */
  token: string;
  name: string;
  score: number;
  streak: number;
  /** Points won on the last closed question, for the leaderboard's "+N". */
  lastPoints: number;
}

export interface Answer {
  choice: number;
  points: number;
  correct: boolean;
}

export interface GameSettings {
  questionSeconds: number;
}

export interface GameState {
  code: string;
  hostKey: string;
  createdAt: number;
  settings: GameSettings;
  questions: Question[];
  phase: Phase;
  /** -1 while in the lobby. */
  questionIndex: number;
  questionStartedAt: number | null;
  questionEndsAt: number | null;
  players: Record<string, Player>;
  /** Answers to the current question, by player id. */
  answers: Record<string, Answer>;
}

export const MAX_PLAYERS = 100;
export const MAX_NAME_LENGTH = 20;
export const MAX_POINTS = 1000;
export const DEFAULT_CHOICES = 4;
export const DEFAULT_QUESTION_SECONDS = 20;

export class GameError extends Error {
  readonly code: string;

  constructor(message: string, code: string) {
    super(message);
    this.code = code;
  }
}

// --- Setup ---------------------------------------------------------------

export function shuffle<T>(items: readonly T[], random: () => number = Math.random): T[] {
  const copy = [...items];
  for (let i = copy.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1));
    [copy[i], copy[j]] = [copy[j], copy[i]];
  }
  return copy;
}

/** One question per guest with a photo (or [count] of them, picked at
 * random), each with the right name plus random other guests' names. */
export function buildQuestions(
  people: readonly QuizPerson[],
  options: { count?: number; choiceCount?: number } = {},
  random: () => number = Math.random,
): Question[] {
  const withPhotos = people.filter((p) => p.photoKey);
  if (withPhotos.length < 1 || people.length < 2) {
    throw new GameError(
      "A game needs at least 2 guests, one of them with an eye photo.",
      "not_enough_people",
    );
  }
  const choiceCount = Math.min(options.choiceCount ?? DEFAULT_CHOICES, people.length);
  const subjects = shuffle(withPhotos, random).slice(0, options.count ?? withPhotos.length);
  return subjects.map((subject) => {
    const others = shuffle(
      people.filter((p) => p.id !== subject.id),
      random,
    ).slice(0, choiceCount - 1);
    const choices = shuffle([subject, ...others], random);
    return {
      personId: subject.id,
      photoId: photoIdFromKey(subject.photoKey!),
      choices: choices.map((p) => ({ personId: p.id, name: p.name })),
      correctIndex: choices.findIndex((p) => p.id === subject.id),
    };
  });
}

/** R2 keys are "eyes/<uuid>"; URLs only carry the uuid. */
export function photoIdFromKey(key: string): string {
  return key.slice(key.lastIndexOf("/") + 1);
}

export function newGame(args: {
  code: string;
  hostKey: string;
  questions: Question[];
  settings?: Partial<GameSettings>;
  now: number;
}): GameState {
  return {
    code: args.code,
    hostKey: args.hostKey,
    createdAt: args.now,
    settings: {
      questionSeconds: args.settings?.questionSeconds ?? DEFAULT_QUESTION_SECONDS,
    },
    questions: args.questions,
    phase: "lobby",
    questionIndex: -1,
    questionStartedAt: null,
    questionEndsAt: null,
    players: {},
    answers: {},
  };
}

// --- Players -------------------------------------------------------------

export function addPlayer(
  state: GameState,
  rawName: unknown,
  ids: { id: string; token: string },
): Player {
  const name = typeof rawName === "string" ? rawName.trim().replace(/\s+/g, " ") : "";
  if (!name) throw new GameError("Choose a name.", "name_empty");
  if (name.length > MAX_NAME_LENGTH) {
    throw new GameError(`Names are at most ${MAX_NAME_LENGTH} characters.`, "name_too_long");
  }
  const players = Object.values(state.players);
  if (players.some((p) => p.name.toLowerCase() === name.toLowerCase())) {
    throw new GameError("Someone already has that name.", "name_taken");
  }
  if (players.length >= MAX_PLAYERS) throw new GameError("The game is full.", "game_full");
  // Late joiners are welcome: they just start at 0 points.
  if (state.phase === "podium") throw new GameError("The game is over.", "game_over");
  const player: Player = { ...ids, name, score: 0, streak: 0, lastPoints: 0 };
  state.players[player.id] = player;
  return player;
}

export function findByToken(state: GameState, token: unknown): Player | null {
  if (typeof token !== "string" || !token) return null;
  return Object.values(state.players).find((p) => p.token === token) ?? null;
}

// --- Flow ----------------------------------------------------------------

/** Kahoot-style: a right answer is worth 1000 points when instant, sliding
 * to 500 at the buzzer. A wrong answer is worth 0. */
export function scoreFor(elapsedMs: number, limitMs: number): number {
  const t = Math.min(Math.max(elapsedMs, 0), limitMs) / limitMs;
  return Math.round(MAX_POINTS * (1 - t / 2));
}

export function isLastQuestion(state: GameState): boolean {
  return state.questionIndex >= state.questions.length - 1;
}

/** The host's single "Next" button: moves the game one step forward. */
export function advance(state: GameState, now: number): void {
  switch (state.phase) {
    case "lobby":
    case "leaderboard":
      startQuestion(state, now);
      return;
    case "question":
      closeQuestion(state);
      return;
    case "reveal":
      state.phase = isLastQuestion(state) ? "podium" : "leaderboard";
      return;
    case "podium":
      return;
  }
}

export function startQuestion(state: GameState, now: number): void {
  if (Object.keys(state.players).length === 0) {
    throw new GameError("Wait for at least one player.", "no_players");
  }
  if (isLastQuestion(state)) {
    state.phase = "podium";
    return;
  }
  state.questionIndex += 1;
  state.phase = "question";
  state.answers = {};
  state.questionStartedAt = now;
  state.questionEndsAt = now + state.settings.questionSeconds * 1000;
}

export function submitAnswer(
  state: GameState,
  playerId: string,
  choice: unknown,
  now: number,
): Answer {
  if (state.phase !== "question" || state.questionStartedAt === null) {
    throw new GameError("No question is open.", "no_question");
  }
  if (!state.players[playerId]) throw new GameError("Unknown player.", "unknown_player");
  if (state.answers[playerId]) throw new GameError("You already answered.", "already_answered");
  const question = state.questions[state.questionIndex];
  if (
    typeof choice !== "number" ||
    !Number.isInteger(choice) ||
    choice < 0 ||
    choice >= question.choices.length
  ) {
    throw new GameError("Invalid choice.", "invalid_choice");
  }
  const limitMs = state.settings.questionSeconds * 1000;
  const elapsed = now - state.questionStartedAt;
  // A small grace period covers network latency at the buzzer.
  if (elapsed > limitMs + 500) throw new GameError("Too late!", "too_late");
  const correct = choice === question.correctIndex;
  const answer: Answer = { choice, correct, points: correct ? scoreFor(elapsed, limitMs) : 0 };
  state.answers[playerId] = answer;
  return answer;
}

/** True once every connected player has answered, so the host doesn't
 * have to wait out the timer. */
export function everyoneAnswered(state: GameState, connectedIds: ReadonlySet<string>): boolean {
  const waiting = [...connectedIds].filter((id) => state.players[id] && !state.answers[id]);
  return connectedIds.size > 0 && waiting.length === 0;
}

/** Ends the current question: scores are only added now, so the
 * leaderboard never spoils who got it right while others are answering. */
export function closeQuestion(state: GameState): void {
  if (state.phase !== "question") return;
  for (const player of Object.values(state.players)) {
    const answer = state.answers[player.id];
    player.lastPoints = answer?.points ?? 0;
    player.score += player.lastPoints;
    player.streak = answer?.correct ? player.streak + 1 : 0;
  }
  state.phase = "reveal";
  state.questionEndsAt = null;
}

export function ranking(state: GameState): Player[] {
  return Object.values(state.players).sort(
    (a, b) => b.score - a.score || a.name.localeCompare(b.name),
  );
}

// --- Views ---------------------------------------------------------------
// What each screen is sent after every change. Each is a full snapshot (not
// a diff), so a reconnecting client is up to date from its first message.

interface QuestionView {
  number: number;
  count: number;
  photoId: string;
  choices: string[];
  remainingMs: number;
}

export function hostView(state: GameState, now: number, connectedIds: ReadonlySet<string>) {
  const question = state.questions[state.questionIndex];
  const answers = Object.values(state.answers);
  return {
    role: "host" as const,
    code: state.code,
    phase: state.phase,
    questionCount: state.questions.length,
    players: ranking(state).map((p) => ({
      name: p.name,
      score: p.score,
      lastPoints: p.lastPoints,
      streak: p.streak,
      connected: connectedIds.has(p.id),
    })),
    question: question ? questionView(state, question, now) : null,
    answeredCount: answers.length,
    reveal:
      state.phase === "reveal" && question
        ? {
            correctIndex: question.correctIndex,
            counts: question.choices.map((_, i) => answers.filter((a) => a.choice === i).length),
          }
        : null,
  };
}

export function playerView(state: GameState, playerId: string, now: number) {
  const player = state.players[playerId];
  const question = state.questions[state.questionIndex];
  const answer = state.answers[playerId] ?? null;
  const rank = ranking(state).findIndex((p) => p.id === playerId) + 1;
  return {
    role: "player" as const,
    code: state.code,
    phase: state.phase,
    me: { name: player.name, score: player.score, rank, streak: player.streak },
    playerCount: Object.keys(state.players).length,
    question: question ? questionView(state, question, now) : null,
    myChoice: answer?.choice ?? null,
    reveal:
      state.phase === "reveal" && question
        ? {
            correctIndex: question.correctIndex,
            correct: answer?.correct ?? false,
            points: answer?.points ?? 0,
          }
        : null,
  };
}

function questionView(state: GameState, question: Question, now: number): QuestionView {
  return {
    number: state.questionIndex + 1,
    count: state.questions.length,
    photoId: question.photoId,
    choices: question.choices.map((c) => c.name),
    // Relative, not a timestamp: phones' clocks don't agree with the
    // server's, but they all agree on "N ms from when this arrived".
    remainingMs:
      state.phase === "question" && state.questionEndsAt !== null
        ? Math.max(0, state.questionEndsAt - now)
        : 0,
  };
}

export type HostView = ReturnType<typeof hostView>;
export type PlayerView = ReturnType<typeof playerView>;
