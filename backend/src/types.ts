import type { GameRoom } from "./game-room";

/** A question as stored in D1 (snake_case columns). */
export interface QuestionRow {
  id: number;
  answer: string;
  /** JSON array of names. */
  choices: string;
  photo_key: string | null;
  photo_content_type: string | null;
}

/** A question as returned by the API. */
export interface Question {
  id: number;
  /** The right name. */
  answer: string;
  /** The other names offered (never the answer, at most 3). Empty: picked
   * at random from the other questions' names when a game starts. */
  choices: string[];
  /** The eye photo, at GET /photos/:photoId - null until one is uploaded. */
  photoId: string | null;
}

export interface Bindings {
  DB: D1Database;
  // The eye photos (see migrations/0002_questions.sql).
  PHOTOS: R2Bucket;
  // One Durable Object per game in progress (see src/game-room.ts).
  GAME_ROOMS: DurableObjectNamespace<GameRoom>;
  // Shared secret for the host's admin routes - see src/auth.ts. Players
  // never need it (see CLAUDE.md's "Auth model").
  API_PASSPHRASE: string;
}
