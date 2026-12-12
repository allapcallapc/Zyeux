import { Hono } from "hono";
import { cors } from "hono/cors";
import { requirePassphrase } from "./auth";
import {
  buildQuestions,
  CHARACTERS,
  type ChoiceGroup,
  GameError,
  MAX_CHOICES,
  normalizeName,
  photoIdFromKey,
  sameName,
} from "./game-logic";
import type { Bindings, EyeRect, Question, QuestionRow, Quiz } from "./types";

export { GameRoom } from "./game-room";

// Largest eye photo accepted: a cropped phone photo is far below this.
const MAX_PHOTO_BYTES = 8 * 1024 * 1024;
const MAX_QUESTION_SECONDS = 120;
// No I or O: they read like 1 and 0 on a TV across the room.
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ";
const CODE_LENGTH = 4;
const QUIZ_COLUMNS =
  "id, name, question_seconds as questionSeconds, (select count(*) from questions where quiz_id = quizzes.id) as questionCount";

function validSeconds(n: number): boolean {
  return Number.isInteger(n) && n >= 5 && n <= MAX_QUESTION_SECONDS;
}

const QUESTION_COLUMNS =
  "id, answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character, cutout_key, cutout_content_type, quiz_id, random_from";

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

// --- Quizzes: sets of questions played together --------------------------

admin.get("/quizzes", async (c) => {
  const { results } = await c.env.DB.prepare(
    `select ${QUIZ_COLUMNS} from quizzes order by id`,
  ).all<Quiz>();
  return c.json(results);
});

// Body: {name}.
admin.post("/quizzes", async (c) => {
  const name = cleanQuizName((await c.req.json().catch(() => null))?.name);
  if (!name) return c.json({ error: "The quiz needs a name.", code: "quiz_name_empty" }, 400);
  const quiz = await c.env.DB.prepare(`insert into quizzes (name) values (?) returning ${QUIZ_COLUMNS}`)
    .bind(name)
    .first<Quiz>();
  return c.json(quiz, 201);
});

// Body: {name?, questionSeconds?} - what's given changes.
admin.patch("/quizzes/:id", async (c) => {
  const body = (await c.req.json().catch(() => null)) ?? {};
  const sets: string[] = [];
  const values: (string | number)[] = [];
  if (body.name !== undefined) {
    const name = cleanQuizName(body.name);
    if (!name) return c.json({ error: "The quiz needs a name.", code: "quiz_name_empty" }, 400);
    sets.push("name = ?");
    values.push(name);
  }
  if (body.questionSeconds !== undefined) {
    const seconds = Number(body.questionSeconds);
    if (!validSeconds(seconds)) {
      return c.json({ error: `questionSeconds must be 5-${MAX_QUESTION_SECONDS}.`, code: "bad_settings" }, 400);
    }
    sets.push("question_seconds = ?");
    values.push(seconds);
  }
  if (!sets.length) return c.json({ error: "Nothing to change.", code: "nothing_to_change" }, 400);
  const quiz = await c.env.DB.prepare(`update quizzes set ${sets.join(", ")} where id = ? returning ${QUIZ_COLUMNS}`)
    .bind(...values, Number(c.req.param("id")))
    .first<Quiz>();
  if (!quiz) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  return c.json(quiz);
});

// Deletes a quiz with all its questions and their photos. The last quiz
// stays (there's always one to add questions to).
admin.delete("/quizzes/:id", async (c) => {
  const id = Number(c.req.param("id"));
  const count = await c.env.DB.prepare("select count(*) as n from quizzes").first<{ n: number }>();
  if ((count?.n ?? 0) <= 1) {
    return c.json({ error: "This is the only quiz.", code: "last_quiz" }, 409);
  }
  const quiz = await c.env.DB.prepare("delete from quizzes where id = ? returning id").bind(id).first();
  if (!quiz) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  const { results } = await c.env.DB.prepare(
    "delete from questions where quiz_id = ? returning photo_key, face_key, cutout_key",
  )
    .bind(id)
    .all<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  // A duplicated quiz shares its photos: only delete what nothing uses.
  c.executionCtx.waitUntil(deleteUnused(c.env, results.flatMap((r) => [r.photo_key, r.face_key, r.cutout_key])));
  return c.body(null, 204);
});

// Body: {name?}. A copy of the quiz with all its questions (to try changes
// on a test quiz, or start next year's from this one). The copies share
// the original's photos (R2 objects are only deleted once unused).
admin.post("/quizzes/:id/duplicate", async (c) => {
  const id = Number(c.req.param("id"));
  const source = await c.env.DB.prepare("select id, name from quizzes where id = ?")
    .bind(id)
    .first<{ id: number; name: string }>();
  if (!source) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  const name = cleanQuizName((await c.req.json().catch(() => null))?.name) || cleanQuizName(`${source.name} (copie)`);
  // The copy keeps the groups and the answer time too.
  const quiz = await c.env.DB.prepare(
    `insert into quizzes (name, choice_groups, question_seconds)
     select ?, choice_groups, question_seconds from quizzes where id = ? returning id, name, question_seconds`,
  )
    .bind(name, id)
    .first<{ id: number; name: string; question_seconds: number }>();
  const copied = await c.env.DB.prepare(
    `insert into questions
       (answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character,
        cutout_key, cutout_content_type, random_from, quiz_id)
     select answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character,
        cutout_key, cutout_content_type, random_from, ?
     from questions where quiz_id = ? order by id`,
  )
    .bind(quiz!.id, id)
    .run();
  return c.json(
    { id: quiz!.id, name: quiz!.name, questionSeconds: quiz!.question_seconds, questionCount: copied.meta.changes ?? 0 },
    201,
  );
});

// The quiz's choice groups: [{name, members: [names]}] (see
// migrations/0007_choice_groups.sql).
admin.get("/quizzes/:id/groups", async (c) => {
  const row = await c.env.DB.prepare("select choice_groups from quizzes where id = ?")
    .bind(Number(c.req.param("id")))
    .first<{ choice_groups: string }>();
  if (!row) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  return c.json(parseGroups(row.choice_groups));
});

// Body: [{name, members}] - replaces all the quiz's groups.
admin.put("/quizzes/:id/groups", async (c) => {
  const groups = cleanGroups(await c.req.json().catch(() => null));
  if ("error" in groups) return c.json(groups, 400);
  const row = await c.env.DB.prepare("update quizzes set choice_groups = ? where id = ? returning id")
    .bind(JSON.stringify(groups.groups), Number(c.req.param("id")))
    .first();
  if (!row) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  return c.json(groups.groups);
});

// --- Questions ------------------------------------------------------------

// ?quizId=N: only that quiz's questions.
admin.get("/questions", async (c) => {
  const quizId = c.req.query("quizId");
  const { results } = await (quizId === undefined
    ? c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions order by id`)
    : c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where quiz_id = ? order by id`).bind(Number(quizId))
  ).all<QuestionRow>();
  return c.json(results.map(toQuestion));
});

// Body: {quizId?, answer, choices?, eyeRect?, character?}. The photos are
// uploaded separately right after (PUT /questions/:id/face and /eyes). No
// quizId: the first quiz.
admin.post("/questions", async (c) => {
  const body = await c.req.json().catch(() => null);
  const parsed = parseQuestionBody(body);
  if ("error" in parsed) return c.json(parsed, 400);
  const quiz = await (body?.quizId === undefined || body?.quizId === null
    ? c.env.DB.prepare("select id from quizzes order by id limit 1")
    : c.env.DB.prepare("select id from quizzes where id = ?").bind(Number(body.quizId))
  ).first<{ id: number }>();
  if (!quiz) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  const row = await c.env.DB.prepare(
    `insert into questions (answer, choices, eye_rect, character, random_from, quiz_id)
     values (?, ?, ?, ?, ?, ?) returning ${QUESTION_COLUMNS}`,
  )
    .bind(parsed.answer, JSON.stringify(parsed.choices), parsed.eyeRect, parsed.character, parsed.randomFrom, quiz.id)
    .first<QuestionRow>();
  return c.json(toQuestion(row!), 201);
});

admin.patch("/questions/:id", async (c) => {
  const parsed = parseQuestionBody(await c.req.json().catch(() => null));
  if ("error" in parsed) return c.json(parsed, 400);
  const row = await c.env.DB.prepare(
    `update questions set answer = ?, choices = ?, eye_rect = ?, character = ?, random_from = ?
     where id = ? returning ${QUESTION_COLUMNS}`,
  )
    .bind(
      parsed.answer,
      JSON.stringify(parsed.choices),
      parsed.eyeRect,
      parsed.character,
      parsed.randomFrom,
      Number(c.req.param("id")),
    )
    .first<QuestionRow>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  return c.json(toQuestion(row));
});

admin.delete("/questions/:id", async (c) => {
  const row = await c.env.DB.prepare("delete from questions where id = ? returning photo_key, face_key, cutout_key")
    .bind(Number(c.req.param("id")))
    .first<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  c.executionCtx.waitUntil(deleteUnused(c.env, [row.photo_key, row.face_key, row.cutout_key]));
  return c.body(null, 204);
});

// The body is the image file itself (JPEG/PNG/WebP):
//   /face   = the full face photo
//   /eyes   = the eyes cropped out of it (shown during the question)
//   /cutout = the face alone, background removed (pasted on the character
//             at the reveal)
const PHOTO_COLUMNS = {
  face: ["face_key", "face_content_type"],
  eyes: ["photo_key", "photo_content_type"],
  cutout: ["cutout_key", "cutout_content_type"],
} as const;

admin.put("/questions/:id/:which{face|eyes|cutout}", async (c) => {
  const id = Number(c.req.param("id"));
  const [keyColumn, typeColumn] = PHOTO_COLUMNS[c.req.param("which") as keyof typeof PHOTO_COLUMNS];
  const bytes = new Uint8Array(await c.req.arrayBuffer());
  if (bytes.length === 0) return c.json({ error: "The photo is empty.", code: "photo_empty" }, 400);
  if (bytes.length > MAX_PHOTO_BYTES) {
    return c.json({ error: "The photo is too large.", code: "photo_too_large" }, 413);
  }
  const contentType = sniffImageType(bytes);
  if (!contentType) {
    return c.json({ error: "Use a JPEG, PNG or WebP image.", code: "photo_unsupported" }, 400);
  }
  const current = await c.env.DB.prepare("select photo_key, face_key, cutout_key from questions where id = ?")
    .bind(id)
    .first<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  if (!current) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);

  const key = `eyes/${crypto.randomUUID()}`;
  await c.env.PHOTOS.put(key, bytes, { httpMetadata: { contentType } });
  const row = await c.env.DB.prepare(
    `update questions set ${keyColumn} = ?, ${typeColumn} = ? where id = ? returning ${QUESTION_COLUMNS}`,
  )
    .bind(key, contentType, id)
    .first<QuestionRow>();
  // Older questions share one object between the face and the eyes, and
  // duplicated quizzes share their photos: only delete what nothing uses.
  c.executionCtx.waitUntil(deleteUnused(c.env, [current[keyColumn]]));
  return c.json(toQuestion(row!));
});

// Starts a new game from the questions that have a photo. Returns the join code
// (shown on the TV) and the hostKey the host screen connects with.
admin.post("/games", async (c) => {
  const body = (await c.req.json().catch(() => null)) ?? {};
  // The quiz's own answer time, unless the request says otherwise.
  const quizSeconds =
    body.quizId === undefined || body.quizId === null
      ? undefined
      : (
          await c.env.DB.prepare("select question_seconds from quizzes where id = ?")
            .bind(Number(body.quizId))
            .first<{ question_seconds: number }>()
        )?.question_seconds;
  const questionSeconds = Number(body.questionSeconds ?? quizSeconds ?? 20);
  if (!validSeconds(questionSeconds)) {
    return c.json({ error: `questionSeconds must be 5-${MAX_QUESTION_SECONDS}.`, code: "bad_settings" }, 400);
  }
  const count = body.questionCount === undefined ? undefined : Number(body.questionCount);
  // The "how to play" slide and a practice question first (default on).
  const tutorial = body.tutorial !== false;

  // quizId: play that quiz's questions (all of them when missing).
  const { results } = await (body.quizId === undefined || body.quizId === null
    ? c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where photo_key is not null`)
    : c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where photo_key is not null and quiz_id = ?`).bind(
        Number(body.quizId),
      )
  ).all<QuestionRow>();
  const groups =
    body.quizId === undefined || body.quizId === null
      ? []
      : parseGroups(
          (
            await c.env.DB.prepare("select choice_groups from quizzes where id = ?")
              .bind(Number(body.quizId))
              .first<{ choice_groups: string }>()
          )?.choice_groups,
        );
  let questions;
  try {
    questions = buildQuestions(
      results.map((r) => ({
        photoKey: r.photo_key!,
        faceKey: r.face_key,
        cutoutKey: r.cutout_key,
        answer: r.answer,
        choices: parseChoices(r.choices),
        character: r.character,
        eyeShape: parseEyeRect(r.eye_rect)?.shape ?? "pill",
        eyeSpacing: parseEyeRect(r.eye_rect)?.spacing,
        eyeBox: parseEyeRect(r.eye_rect),
        randomFrom: r.random_from === "all" || r.random_from === "ungrouped" ? r.random_from : "auto",
      })),
      { count, groups },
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
    const result = await room.init({ code, hostKey, questions, settings: { questionSeconds, tutorial } });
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
    facePhotoId: row.face_key ? photoIdFromKey(row.face_key) : null,
    cutoutPhotoId: row.cutout_key ? photoIdFromKey(row.cutout_key) : null,
    eyeRect: parseEyeRect(row.eye_rect),
    character: row.character,
    quizId: row.quiz_id,
    randomFrom: row.random_from === "all" || row.random_from === "ungrouped" ? row.random_from : null,
  };
}

function parseEyeRect(raw: unknown): EyeRect | null {
  let value = raw;
  if (typeof raw === "string") {
    try {
      value = JSON.parse(raw);
    } catch {
      return null;
    }
  }
  if (!value || typeof value !== "object") return null;
  const { x, y, w, h, angle } = value as Record<string, unknown>;
  if (angle !== undefined && (typeof angle !== "number" || !Number.isFinite(angle) || Math.abs(angle) > 45)) {
    return null;
  }
  const ok = [x, y, w, h].every((n) => typeof n === "number" && Number.isFinite(n) && n >= 0 && n <= 1);
  if (!ok || (w as number) <= 0 || (h as number) <= 0) return null;
  if ((x as number) + (w as number) > 1.001 || (y as number) + (h as number) > 1.001) return null;
  const rect: EyeRect = { x: x as number, y: y as number, w: w as number, h: h as number };
  if (typeof angle === "number" && angle !== 0) rect.angle = angle;
  if ((value as Record<string, unknown>).shape === "circles") rect.shape = "circles";
  const faceAspect = (value as Record<string, unknown>).faceAspect;
  if (typeof faceAspect === "number" && Number.isFinite(faceAspect) && faceAspect > 0.1 && faceAspect < 10) {
    rect.faceAspect = faceAspect;
  }
  const cutoutAspect = (value as Record<string, unknown>).cutoutAspect;
  if (typeof cutoutAspect === "number" && Number.isFinite(cutoutAspect) && cutoutAspect > 0.1 && cutoutAspect < 10) {
    rect.cutoutAspect = cutoutAspect;
  }
  for (const key of ["nose", "lip"] as const) {
    const p = (value as Record<string, unknown>)[key];
    if (
      Array.isArray(p) &&
      p.length === 2 &&
      p.every((n) => typeof n === "number" && Number.isFinite(n) && n >= -1 && n <= 2)
    ) {
      rect[key] = [p[0], p[1]];
    }
  }
  const spacing = (value as Record<string, unknown>).spacing;
  if (typeof spacing === "number" && Number.isFinite(spacing) && spacing >= 0.2 && spacing <= 0.9) {
    rect.spacing = spacing;
  }
  return rect;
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
):
  | { answer: string; choices: string[]; eyeRect: string | null; character: string | null; randomFrom: string | null }
  | { error: string; code: string } {
  const b = (body ?? {}) as {
    answer?: unknown;
    choices?: unknown;
    eyeRect?: unknown;
    character?: unknown;
    randomFrom?: unknown;
  };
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
  let eyeRect: string | null = null;
  if (b.eyeRect !== undefined && b.eyeRect !== null) {
    const rect = parseEyeRect(b.eyeRect);
    if (!rect) return { error: "eyeRect must be {x, y, w, h} fractions of the photo (+ angle, -45..45).", code: "bad_eye_rect" };
    eyeRect = JSON.stringify(rect);
  }
  const character = b.character ?? null;
  if (character !== null && !(CHARACTERS as readonly unknown[]).includes(character)) {
    return { error: `character must be one of ${CHARACTERS.join(", ")}.`, code: "bad_character" };
  }
  const randomFrom = b.randomFrom ?? null;
  if (randomFrom !== null && randomFrom !== "auto" && randomFrom !== "all" && randomFrom !== "ungrouped") {
    return { error: "randomFrom must be auto, all or ungrouped.", code: "bad_random_from" };
  }
  return {
    answer,
    choices,
    eyeRect,
    character: character as string | null,
    randomFrom: randomFrom === "auto" ? null : (randomFrom as string | null),
  };
}

const MAX_GROUPS = 20;
const MAX_GROUP_MEMBERS = 100;

/** Stored groups (JSON) -> groups; anything unreadable -> none. */
function parseGroups(raw: unknown): ChoiceGroup[] {
  try {
    const value = typeof raw === "string" ? JSON.parse(raw) : raw;
    const cleaned = cleanGroups(value);
    return "error" in cleaned ? [] : cleaned.groups;
  } catch {
    return [];
  }
}

/** A request's groups -> trimmed names, no duplicates, or an error body. */
function cleanGroups(value: unknown): { groups: ChoiceGroup[] } | { error: string; code: string } {
  const bad = { error: "Groups must be [{name, members: [names]}].", code: "bad_groups" };
  if (!Array.isArray(value) || value.length > MAX_GROUPS) return bad;
  const groups: ChoiceGroup[] = [];
  for (const g of value) {
    if (typeof g !== "object" || g === null) return bad;
    const { name, members } = g as { name?: unknown; members?: unknown };
    const cleanedName = cleanQuizName(name);
    if (!cleanedName) return { error: "A group needs a name.", code: "group_name_empty" };
    if (!Array.isArray(members) || members.length > MAX_GROUP_MEMBERS) return bad;
    const names: string[] = [];
    for (const m of members) {
      const n = cleanName(m);
      if (n && !names.some((x) => sameName(x, n))) names.push(n);
    }
    groups.push({ name: cleanedName, members: names });
  }
  return { groups };
}

/** Deletes R2 objects no question points at any more. */
async function deleteUnused(env: Bindings, keys: (string | null)[]) {
  const unused: string[] = [];
  for (const key of new Set(keys)) {
    if (!key) continue;
    const used = await env.DB.prepare(
      "select count(*) as n from questions where ?1 in (photo_key, face_key, cutout_key)",
    )
      .bind(key)
      .first<{ n: number }>();
    if (!used?.n) unused.push(key);
  }
  if (unused.length) await env.PHOTOS.delete(unused);
}

function cleanQuizName(raw: unknown): string {
  return typeof raw === "string" ? raw.trim().replace(/\s+/g, " ").slice(0, 40) : "";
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
