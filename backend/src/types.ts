import type { GameRoom } from "./game-room";

/** A question as stored in D1 (snake_case columns). */
export interface QuestionRow {
  id: number;
  answer: string;
  /** JSON array of names. */
  choices: string;
  photo_key: string | null;
  photo_content_type: string | null;
  face_key: string | null;
  face_content_type: string | null;
  /** JSON EyeRect, or null. */
  eye_rect: string | null;
  character: string | null;
  cutout_key: string | null;
  cutout_content_type: string | null;
  /** The question_photos row in use (see migrations/0005_photo_history.sql). */
  photo_version_id: number | null;
  /** The quiz it belongs to (see migrations/0006_quizzes.sql). */
  quiz_id: number | null;
}

/** One photo in a question's history (D1 row). */
export interface PhotoVersionRow {
  id: number;
  question_id: number;
  photo_key: string | null;
  photo_content_type: string | null;
  face_key: string | null;
  face_content_type: string | null;
  cutout_key: string | null;
  cutout_content_type: string | null;
  eye_rect: string | null;
  created_at: string;
}

/** One photo in a question's history, as returned by the API. */
export interface PhotoVersion {
  id: number;
  photoId: string | null;
  facePhotoId: string | null;
  cutoutPhotoId: string | null;
  eyeRect: EyeRect | null;
  createdAt: string;
}

/** A set of questions played together (the party's, a test one...). */
export interface Quiz {
  id: number;
  name: string;
  questionCount: number;
}

/** Where the eyes are in the face photo, in fractions of its size. */
export interface EyeRect {
  x: number;
  y: number;
  w: number;
  h: number;
  /** Tilt of the box in degrees, clockwise, turning around its center
   * (for tilted heads). Missing = 0. */
  angle?: number;
  /** "circles": one round hole per eye instead of one window. */
  shape?: "circles";
  /** Circles mode: distance between the circles' centers, fraction of
   * the box width. Missing = 0.5. */
  spacing?: number;
  /** The face photo's width / height, so the reveal can place the face
   * around the eyes. Missing on questions saved before it existed. */
  faceAspect?: number;
  /** The cut-out face's width / height. */
  cutoutAspect?: number;
  /** Nose tip and top of the upper lip in the cut-out, [x, y] fractions:
   * where the reveal puts Rudolph's nose, Santa's moustache... */
  nose?: [number, number];
  lip?: [number, number];
}

/** A question as returned by the API. */
export interface Question {
  id: number;
  /** The right name. */
  answer: string;
  /** The other names offered (never the answer, at most 3). Empty: picked
   * at random from the other questions' names when a game starts. */
  choices: string[];
  /** The cropped eyes, at GET /photos/:photoId - null until uploaded. */
  photoId: string | null;
  /** The full face photo - null until uploaded. */
  facePhotoId: string | null;
  /** The face alone, background removed (PNG) - shown at the reveal. */
  cutoutPhotoId: string | null;
  /** Where [photoId] was cut from the face photo; null = not cropped yet. */
  eyeRect: EyeRect | null;
  /** The Christmas character; null = a random one each game. */
  character: string | null;
  /** The photo of the history in use (the fields above are its copy). */
  photoVersionId: number | null;
  quizId: number | null;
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
