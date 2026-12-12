// Pure game rules: no Workers APIs, no I/O, so every rule here is unit
// tested directly (test/game-logic.test.ts) without spinning up a Worker.
// src/game-room.ts (the Durable Object) owns the I/O around it: it loads
// the GameState from storage, calls these functions, saves, and broadcasts
// the per-role views built by hostView()/playerView().

/** "howto": the "how to play" slide; then a practice question (phases
 * question and reveal with GameState.practicing) before question 1. */
export type Phase = "lobby" | "howto" | "question" | "reveal" | "leaderboard" | "podium";

/** A question as the admin defined it (see migrations/0002_questions.sql). */
/** The Christmas characters the eyes can peek through. Drawn by the app
 * (lib/widgets/characters.dart); keep both lists in step. */
export const CHARACTERS = [
  "snowman",
  "gingerbread",
  "reindeer",
  "elf",
  "santa",
  "penguin",
  "turkey",
] as const;
export type Character = (typeof CHARACTERS)[number];

export interface QuestionDef {
  /** The cropped eyes. */
  photoKey: string;
  /** The full face, shown at the reveal (null: the reveal shows the eyes). */
  faceKey?: string | null;
  /** The face alone, background removed: pasted on the character at the
   * reveal (null: the reveal grows the face photo instead). */
  cutoutKey?: string | null;
  /** Null: a random character, picked when the game is built. */
  character?: string | null;
  /** "circles": one round hole per eye; anything else: one window. */
  eyeShape?: string;
  /** Circles mode: distance between the circles, fraction of the width. */
  eyeSpacing?: number;
  /** Where the eyes are in the face photo ({x, y, w, h, angle?,
   * faceAspect?}), for the reveal animation. */
  eyeBox?: object | null;
  answer: string;
  /** Other names to offer. Empty: picked at random (see randomFrom). */
  choices: string[];
  /** Where the random other names come from: "auto" (default) = everyone
   * sharing a group with this person, or everyone when they're in no
   * group; "all" = everyone; "ungrouped" = the people in no group. */
  randomFrom?: RandomFrom | null;
}

/** A question as played: the order of [choices] is the order of the
 * colored buttons. */
export interface Question {
  /** The R2 object id of the eyes, served at GET /photos/:photoId. */
  photoId: string;
  /** The full face - only ever sent at the reveal. */
  facePhotoId: string | null;
  /** The face cut out - only ever sent at the reveal. */
  cutoutPhotoId: string | null;
  character: Character;
  eyeShape: "pill" | "circles";
  eyeSpacing: number;
  /** Where the eyes are in the face photo - sent only at the reveal. */
  eyeBox: object | null;
  choices: string[];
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
  /** The "how to play" slide and the practice question before question 1. */
  tutorial: boolean;
}

export interface GameState {
  code: string;
  hostKey: string;
  createdAt: number;
  settings: GameSettings;
  questions: Question[];
  phase: Phase;
  /** -1 while in the lobby (and the tutorial). */
  questionIndex: number;
  /** The built-in practice question (see PRACTICE_*), when the game has
   * the tutorial. Optional: games stored before it existed lack it. */
  practice?: Question | null;
  /** True while the practice question is on (phases question/reveal). */
  practicing?: boolean;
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
/** Four colored answer buttons, Kahoot-style. */
export const MAX_CHOICES = 4;
export const DEFAULT_QUESTION_SECONDS = 20;

/** The practice question: drawn eyes (the app draws them for this photoId,
 * lib/widgets/practice_eyes.dart), peeking through the penguin. Not scored. */
export const PRACTICE_PHOTO_ID = "practice";
export const PRACTICE_ANSWER = "Le Père Noël";
export const PRACTICE_CHOICES = [PRACTICE_ANSWER, "La Mère Noël", "Un lutin", "Un renne"];
export const PRACTICE_SECONDS = 30;

export function practiceQuestion(random: () => number = Math.random): Question {
  const choices = shuffle(PRACTICE_CHOICES, random);
  return {
    photoId: PRACTICE_PHOTO_ID,
    facePhotoId: null,
    cutoutPhotoId: null,
    character: "penguin",
    eyeShape: "circles",
    eyeSpacing: 0.5,
    eyeBox: null,
    choices,
    correctIndex: choices.indexOf(PRACTICE_ANSWER),
  };
}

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

/** Names compare case- and space-insensitively: "Mamie" = "mamie ". */
export function sameName(a: string, b: string): boolean {
  return normalizeName(a).toLowerCase() === normalizeName(b).toLowerCase();
}

export function normalizeName(name: string): string {
  return name.trim().replace(/\s+/g, " ");
}

/** Every distinct name used across [defs] (answers and choices). */
export function namePool(defs: readonly QuestionDef[]): string[] {
  const pool: string[] = [];
  for (const name of defs.flatMap((d) => [d.answer, ...d.choices])) {
    const clean = normalizeName(name);
    if (clean && !pool.some((n) => sameName(n, clean))) pool.push(clean);
  }
  return pool;
}

export type RandomFrom = "auto" | "all" | "ungrouped";
export const RANDOM_FROM: readonly RandomFrom[] = ["auto", "all", "ungrouped"];

/** People whose names can be offered as wrong choices for each other. */
export interface ChoiceGroup {
  name: string;
  members: string[];
}

/**
 * The names a question's random wrong choices are drawn from (never the
 * answer itself), each weighted by how many groups it shares with the
 * answer: someone sharing 2 groups is twice as likely to be offered as
 * someone sharing 1. See QuestionDef.randomFrom. [everyone] is every name
 * in the quiz; outside groups, every name weighs 1.
 */
export function weightedPool(
  answer: string,
  randomFrom: RandomFrom | null | undefined,
  everyone: readonly string[],
  groups: readonly ChoiceGroup[],
): { name: string; weight: number }[] {
  const inGroup = (g: ChoiceGroup, name: string) => g.members.some((m) => sameName(m, name));
  const mine = groups.filter((g) => inGroup(g, answer));
  const out: { name: string; weight: number }[] = [];
  const add = (raw: string) => {
    const n = normalizeName(raw);
    if (!n || sameName(n, answer)) return;
    const seen = out.find((o) => sameName(o.name, n));
    if (seen) seen.weight += 1;
    else out.push({ name: n, weight: 1 });
  };
  switch (randomFrom ?? "auto") {
    case "all":
      everyone.forEach(add);
      break;
    case "ungrouped":
      everyone.filter((n) => !groups.some((g) => inGroup(g, n))).forEach(add);
      break;
    default:
      if (mine.length) {
        // A group lists each person once: counting them per group gives the
        // number of groups they share with the answer.
        for (const g of mine) {
          const once: string[] = [];
          for (const m of g.members) if (!once.some((o) => sameName(o, m))) once.push(m);
          once.forEach(add);
        }
      } else {
        everyone.forEach(add);
      }
  }
  return out;
}

/** The names of weightedPool, without the weights. */
export function randomPool(
  answer: string,
  randomFrom: RandomFrom | null | undefined,
  everyone: readonly string[],
  groups: readonly ChoiceGroup[],
): string[] {
  return weightedPool(answer, randomFrom, everyone, groups).map((p) => p.name);
}

/** A random order where heavier items tend to come first (weighted
 * sampling without replacement, Efraimidis-Spirakis). */
export function weightedShuffle(items: readonly { name: string; weight: number }[], random: () => number): string[] {
  return items
    .map((it) => ({ name: it.name, key: Math.pow(Math.max(random(), 1e-12), 1 / Math.max(it.weight, 1e-6)) }))
    .sort((a, b) => b.key - a.key)
    .map((it) => it.name);
}

/** The game's questions, in random order (or [count] of them): each with
 * its right name plus the names the admin typed for it, or - when it has
 * none - random names (randomPool). Choices are shuffled. */
export function buildQuestions(
  defs: readonly QuestionDef[],
  options: { count?: number; choiceCount?: number; groups?: readonly ChoiceGroup[] } = {},
  random: () => number = Math.random,
): Question[] {
  const pool = namePool(defs);
  const groups = options.groups ?? [];
  const choiceCount = Math.min(options.choiceCount ?? DEFAULT_CHOICES, MAX_CHOICES);
  const questions = shuffle(defs, random)
    .map((def) => {
      const answer = normalizeName(def.answer);
      const typed: string[] = [];
      for (const name of def.choices.map(normalizeName)) {
        if (name && !sameName(name, answer) && !typed.some((n) => sameName(n, name))) typed.push(name);
      }
      // Random names from the question's pool; a too small pool (a group of
      // 2 dogs) is topped up from everyone so there are still enough choices.
      const preferred = weightedShuffle(weightedPool(answer, def.randomFrom, pool, groups), random);
      const topUp = shuffle(
        pool.filter((n) => !sameName(n, answer) && !preferred.some((p) => sameName(p, n))),
        random,
      );
      const others = typed.length
        ? typed.slice(0, MAX_CHOICES - 1)
        : [...preferred, ...topUp].slice(0, choiceCount - 1);
      const choices = shuffle([answer, ...others], random);
      const character = (CHARACTERS as readonly string[]).includes(def.character ?? "")
        ? (def.character as Character)
        : CHARACTERS[Math.floor(random() * CHARACTERS.length)];
      return {
        photoId: photoIdFromKey(def.photoKey),
        facePhotoId: def.faceKey ? photoIdFromKey(def.faceKey) : null,
        cutoutPhotoId: def.cutoutKey ? photoIdFromKey(def.cutoutKey) : null,
        character,
        eyeShape: def.eyeShape === "circles" ? ("circles" as const) : ("pill" as const),
        eyeSpacing: def.eyeSpacing ?? 0.5,
        eyeBox: def.eyeBox ?? null,
        choices,
        correctIndex: choices.indexOf(answer),
      };
    })
    // A question with nothing to choose from (no typed names, and no other
    // names anywhere) can't be played.
    .filter((q) => q.choices.length >= 2)
    .slice(0, options.count);
  if (questions.length === 0) {
    throw new GameError(
      "A game needs at least one question with a photo and at least 2 names to choose from.",
      "not_enough_questions",
    );
  }
  return questions;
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
  random?: () => number;
}): GameState {
  return {
    code: args.code,
    hostKey: args.hostKey,
    createdAt: args.now,
    settings: {
      questionSeconds: args.settings?.questionSeconds ?? DEFAULT_QUESTION_SECONDS,
      tutorial: args.settings?.tutorial ?? true,
    },
    questions: args.questions,
    phase: "lobby",
    questionIndex: -1,
    practice: (args.settings?.tutorial ?? true) ? practiceQuestion(args.random) : null,
    practicing: false,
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

/** The question on screen: the practice one while practicing. */
export function currentQuestion(state: GameState): Question | undefined {
  return state.practicing ? (state.practice ?? undefined) : state.questions[state.questionIndex];
}

function secondsFor(state: GameState): number {
  return state.practicing ? PRACTICE_SECONDS : state.settings.questionSeconds;
}

/** The host's single "Next" button: moves the game one step forward. */
export function advance(state: GameState, now: number): void {
  switch (state.phase) {
    case "lobby":
      if (state.practice) state.phase = "howto";
      else startQuestion(state, now);
      return;
    case "howto":
      startPractice(state, now);
      return;
    case "leaderboard":
      startQuestion(state, now);
      return;
    case "question":
      closeQuestion(state);
      return;
    case "reveal":
      // After the practice: straight to the real question 1 (nothing to rank).
      if (state.practicing) {
        state.practicing = false;
        startQuestion(state, now);
        return;
      }
      state.phase = isLastQuestion(state) ? "podium" : "leaderboard";
      return;
    case "podium":
      return;
  }
}

/** The practice question: played like a real one, scored for nobody. */
export function startPractice(state: GameState, now: number): void {
  if (!state.practice) return startQuestion(state, now);
  state.practicing = true;
  openQuestion(state, now);
}

function openQuestion(state: GameState, now: number): void {
  state.phase = "question";
  state.answers = {};
  state.questionStartedAt = now;
  state.questionEndsAt = now + secondsFor(state) * 1000;
}

export function startQuestion(state: GameState, now: number): void {
  // No player check: the host can run the game on the TV alone (people
  // shout their answers), and phones can still join at any time.
  if (isLastQuestion(state)) {
    state.phase = "podium";
    return;
  }
  state.practicing = false;
  state.questionIndex += 1;
  openQuestion(state, now);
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
  const question = currentQuestion(state)!;
  if (
    typeof choice !== "number" ||
    !Number.isInteger(choice) ||
    choice < 0 ||
    choice >= question.choices.length
  ) {
    throw new GameError("Invalid choice.", "invalid_choice");
  }
  const limitMs = secondsFor(state) * 1000;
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
  // The practice counts for nothing: each player still sees how they did
  // (their Answer), but scores and streaks don't move.
  if (state.practicing) {
    state.phase = "reveal";
    state.questionEndsAt = null;
    return;
  }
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
  /** 0 for the practice question. */
  number: number;
  practice: boolean;
  count: number;
  photoId: string;
  character: Character;
  eyeShape: "pill" | "circles";
  eyeSpacing: number;
  choices: string[];
  remainingMs: number;
}

export function hostView(state: GameState, now: number, connectedIds: ReadonlySet<string>) {
  const question = currentQuestion(state);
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
            facePhotoId: question.facePhotoId,
            cutoutPhotoId: question.cutoutPhotoId,
            faceBox: question.eyeBox,
            counts: question.choices.map((_, i) => answers.filter((a) => a.choice === i).length),
          }
        : null,
  };
}

export function playerView(state: GameState, playerId: string, now: number) {
  const player = state.players[playerId];
  const question = currentQuestion(state);
  const answer = state.answers[playerId] ?? null;
  // Ties share a place: 1st, 2nd, 2nd, 4th...
  const rank = 1 + Object.values(state.players).filter((p) => p.score > player.score).length;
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
            facePhotoId: question.facePhotoId,
            cutoutPhotoId: question.cutoutPhotoId,
            faceBox: question.eyeBox,
            correct: answer?.correct ?? false,
            points: answer?.points ?? 0,
          }
        : null,
  };
}

function questionView(state: GameState, question: Question, now: number): QuestionView {
  return {
    number: state.practicing ? 0 : state.questionIndex + 1,
    practice: state.practicing === true,
    count: state.questions.length,
    photoId: question.photoId,
    character: question.character,
    eyeShape: question.eyeShape,
    eyeSpacing: question.eyeSpacing,
    choices: question.choices,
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
