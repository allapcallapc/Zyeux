import { Hono } from "hono";
import { cors } from "hono/cors";
import { requirePassphrase } from "./auth";
import { buildQuestions, GameError, MAX_CHOICES, normalizeName, photoIdFromKey, sameName } from "./game-logic";
import type { Bindings, Question, QuestionRow } from "./types";

export { GameRoom } from "./game-room";

// Largest eye photo accepted: a cropped phone photo is far below this.
const MAX_PHOTO_BYTES = 8 * 1024 * 1024;
const MAX_QUESTION_SECONDS = 120;
// No I or O: they read like 1 and 0 on a TV across the room.
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ";
const CODE_LENGTH = 4;
const QUESTION_COLUMNS = "id, answer, choices, photo_key, photo_content_type";

const app = new Hono<{ Bindings: Bindings }>();

// --- Public: what players' phones use (no passphrase) ---------------------

// Registered BEFORE the cors middleware on purpose: Hono runs handlers in
// registration order, and cors() would try to add headers to the 101
// Switching Protocols response, whose headers are immutable.
app.get("/games/:code/ws", async (c) => {
  const code = normalizeCode(c.req.param("code"));
  if (!code) return c.json({ error: "Game not found.", code: "game_not_found" }, 404);
  const room = c.env.GAME_ROOMS.get(c.env.GAME_ROOMS.idFromName(code));
  return room.fetch(c.req.raw);
});

// The app is served from GitHub Pages, a different origin from this Worker.
// `origin: "*"` is safe: auth is a header, not a cookie.
app.use(
  "*",
  cors({
    origin: "*",
    allowHeaders: ["Content-Type", "Authorization"],
    allowMethods: ["GET", "POST", "PATCH", "PUT", "DELETE", "OPTIONS"],
  }),
);

app.get("/games/:code", async (c) => {
  const code = normalizeCode(c.req.param("code"));
  const info = code
    ? await c.env.GAME_ROOMS.get(c.env.GAME_ROOMS.idFromName(code)).info()
    : { exists: false };
  if (!info.exists) return c.json({ error: "Game not found.", code: "game_not_found" }, 404);
  return c.json({ code, phase: info.phase });
});

// Photo URLs are unguessable UUIDs that change with every upload, so they
// can be public (players' phones show them) and cached forever.
app.get("/photos/:photoId", async (c) => {
  const photoId = c.req.param("photoId");
  if (!/^[0-9a-f-]{36}$/.test(photoId)) return c.notFound();
  const object = await c.env.PHOTOS.get(`eyes/${photoId}`);
  if (!object) return c.notFound();
  return c.body(object.body, 200, {
    "Content-Type": object.httpMetadata?.contentType ?? "application/octet-stream",
    "Cache-Control": "public, max-age=31536000, immutable",
  });
});

// --- Admin: the host's setup screens (passphrase required) ----------------

const admin = new Hono<{ Bindings: Bindings }>();
admin.use("*", requirePassphrase);

admin.get("/health", (c) => c.json({ ok: true, app: "zyeux" }));

admin.get("/questions", async (c) => {
  const { results } = await c.env.DB.prepare(
    `select ${QUESTION_COLUMNS} from questions order by id`,
  ).all<QuestionRow>();
  return c.json(results.map(toQuestion));
});

// Body: {answer, choices?}. The photo is uploaded separately (PUT
// /questions/:id/photo), right after.
admin.post("/questions", async (c) => {
  const parsed = parseQuestionBody(await c.req.json().catch(() => null));
  if ("error" in parsed) return c.json(parsed, 400);
  const row = await c.env.DB.prepare(
    `insert into questions (answer, choices) values (?, ?) returning ${QUESTION_COLUMNS}`,
  )
    .bind(parsed.answer, JSON.stringify(parsed.choices))
    .first<QuestionRow>();
  return c.json(toQuestion(row!), 201);
});

admin.patch("/questions/:id", async (c) => {
  const parsed = parseQuestionBody(await c.req.json().catch(() => null));
  if ("error" in parsed) return c.json(parsed, 400);
  const row = await c.env.DB.prepare(
    `update questions set answer = ?, choices = ? where id = ? returning ${QUESTION_COLUMNS}`,
  )
    .bind(parsed.answer, JSON.stringify(parsed.choices), Number(c.req.param("id")))
    .first<QuestionRow>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  return c.json(toQuestion(row));
});

admin.delete("/questions/:id", async (c) => {
  const row = await c.env.DB.prepare("delete from questions where id = ? returning photo_key")
    .bind(Number(c.req.param("id")))
    .first<{ photo_key: string | null }>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  if (row.photo_key) c.executionCtx.waitUntil(c.env.PHOTOS.delete(row.photo_key));
  return c.body(null, 204);
});

// The body is the image file itself (JPEG/PNG/WebP).
admin.put("/questions/:id/photo", async (c) => {
  const id = Number(c.req.param("id"));
  const bytes = new Uint8Array(await c.req.arrayBuffer());
  if (bytes.length === 0) return c.json({ error: "The photo is empty.", code: "photo_empty" }, 400);
  if (bytes.length > MAX_PHOTO_BYTES) {
    return c.json({ error: "The photo is too large.", code: "photo_too_large" }, 413);
  }
  const contentType = sniffImageType(bytes);
  if (!contentType) {
    return c.json({ error: "Use a JPEG, PNG or WebP image.", code: "photo_unsupported" }, 400);
  }
  const current = await c.env.DB.prepare("select photo_key from questions where id = ?")
    .bind(id)
    .first<{ photo_key: string | null }>();
  if (!current) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);

  const key = `eyes/${crypto.randomUUID()}`;
  await c.env.PHOTOS.put(key, bytes, { httpMetadata: { contentType } });
  const row = await c.env.DB.prepare(
    `update questions set photo_key = ?, photo_content_type = ? where id = ? returning ${QUESTION_COLUMNS}`,
  )
    .bind(key, contentType, id)
    .first<QuestionRow>();
  if (current.photo_key) c.executionCtx.waitUntil(c.env.PHOTOS.delete(current.photo_key));
  return c.json(toQuestion(row!));
});

// Starts a new game from the questions that have a photo. Returns the join code
// (shown on the TV) and the hostKey the host screen connects with.
admin.post("/games", async (c) => {
  const body = (await c.req.json().catch(() => null)) ?? {};
  const questionSeconds = Number(body.questionSeconds ?? 20);
  if (!Number.isInteger(questionSeconds) || questionSeconds < 5 || questionSeconds > MAX_QUESTION_SECONDS) {
    return c.json({ error: "questionSeconds must be 5-120.", code: "bad_settings" }, 400);
  }
  const count = body.questionCount === undefined ? undefined : Number(body.questionCount);

  const { results } = await c.env.DB.prepare(
    `select ${QUESTION_COLUMNS} from questions where photo_key is not null`,
  ).all<QuestionRow>();
  let questions;
  try {
    questions = buildQuestions(
      results.map((r) => ({ photoKey: r.photo_key!, answer: r.answer, choices: parseChoices(r.choices) })),
      { count },
    );
  } catch (e) {
    if (e instanceof GameError) return c.json({ error: e.message, code: e.code }, 400);
    throw e;
  }

  const hostKey = crypto.randomUUID();
  // A few retries in the (unlikely, 330k codes) case a code is taken.
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = randomCode();
    const room = c.env.GAME_ROOMS.get(c.env.GAME_ROOMS.idFromName(code));
    const result = await room.init({ code, hostKey, questions, settings: { questionSeconds } });
    if (result.ok) return c.json({ code, hostKey, questionCount: questions.length }, 201);
  }
  return c.json({ error: "Could not pick a game code. Try again." }, 503);
});

app.route("/", admin);

// --- helpers --------------------------------------------------------------

function toQuestion(row: QuestionRow): Question {
  return {
    id: row.id,
    answer: row.answer,
    choices: parseChoices(row.choices),
    photoId: row.photo_key ? photoIdFromKey(row.photo_key) : null,
  };
}

function parseChoices(raw: string): string[] {
  try {
    const value = JSON.parse(raw);
    return Array.isArray(value) ? value.filter((v): v is string => typeof v === "string") : [];
  } catch {
    return [];
  }
}

/** {answer, choices?} -> cleaned names, or an error body. */
function parseQuestionBody(
  body: unknown,
): { answer: string; choices: string[] } | { error: string; code: string } {
  const b = (body ?? {}) as { answer?: unknown; choices?: unknown };
  const answer = cleanName(b.answer);
  if (!answer) return { error: "The right name must not be empty.", code: "answer_empty" };
  if (b.choices !== undefined && (!Array.isArray(b.choices) || !b.choices.every((v) => typeof v === "string"))) {
    return { error: "choices must be a list of names.", code: "bad_choices" };
  }
  const choices: string[] = [];
  for (const name of ((b.choices as string[] | undefined) ?? []).map(cleanName)) {
    if (name && !sameName(name, answer) && !choices.some((n) => sameName(n, name))) choices.push(name);
  }
  if (choices.length > MAX_CHOICES - 1) {
    return { error: `At most ${MAX_CHOICES - 1} other names.`, code: "too_many_choices" };
  }
  return { answer, choices };
}

function cleanName(raw: unknown): string {
  return typeof raw === "string" ? normalizeName(raw).slice(0, 40) : "";
}

function normalizeCode(raw: string): string | null {
  const code = raw.toUpperCase();
  return code.length === CODE_LENGTH && [...code].every((ch) => CODE_ALPHABET.includes(ch))
    ? code
    : null;
}

function randomCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(CODE_LENGTH));
  return [...bytes].map((b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join("");
}

function sniffImageType(bytes: Uint8Array): string | null {
  const ascii = (start: number, end: number) => String.fromCharCode(...bytes.subarray(start, end));
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return "image/jpeg";
  if (ascii(0, 8) === "\x89PNG\r\n\x1a\n") return "image/png";
  if (ascii(0, 4) === "RIFF" && ascii(8, 12) === "WEBP") return "image/webp";
  return null;
}

export default app;
