import type { GameRoom } from "./game-room";

/** A guest as stored in D1 (snake_case columns). */
export interface PersonRow {
  id: number;
  name: string;
  photo_key: string | null;
  photo_content_type: string | null;
}

/** A guest as returned by the API. */
export interface Person {
  id: number;
  name: string;
  /** The eye photo, at GET /photos/:photoId - null until one is uploaded. */
  photoId: string | null;
}

export interface Bindings {
  DB: D1Database;
  // The eye photos (see migrations/0001_initial_schema.sql).
  PHOTOS: R2Bucket;
  // One Durable Object per game in progress (see src/game-room.ts).
  GAME_ROOMS: DurableObjectNamespace<GameRoom>;
  // Shared secret for the host's admin routes - see src/auth.ts. Players
  // never need it (see CLAUDE.md's "Auth model").
  API_PASSPHRASE: string;
}
