import { Hono, type Context } from "hono";
import { cors } from "hono/cors";
import { requirePassphrase } from "./auth";
import {
  buildQuestions,
  CHARACTERS,
  GameError,
  MAX_CHOICES,
  normalizeName,
  photoIdFromKey,
  sameName,
} from "./game-logic";
import type { Bindings, EyeRect, PhotoVersion, PhotoVersionRow, Question, QuestionRow, Quiz } from "./types";

export { GameRoom } from "./game-room";

// Largest eye photo accepted: a cropped phone photo is far below this.
const MAX_PHOTO_BYTES = 8 * 1024 * 1024;
const MAX_QUESTION_SECONDS = 120;
// No I or O: they read like 1 and 0 on a TV across the room.
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ";
const CODE_LENGTH = 4;
const QUESTION_COLUMNS =
  "id, answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character, cutout_key, cutout_content_type, photo_version_id, quiz_id";
const VERSION_COLUMNS =
  "id, question_id, photo_key, photo_content_type, face_key, face_content_type, cutout_key, cutout_content_type, eye_rect, created_at";
// Most photos kept in one question's history.
const MAX_VERSIONS = 20;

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
    `select id, name, (select count(*) from questions where quiz_id = quizzes.id) as questionCount
     from quizzes order by id`,
  ).all<Quiz>();
  return c.json(results);
});

// Body: {name}.
admin.post("/quizzes", async (c) => {
  const name = cleanQuizName((await c.req.json().catch(() => null))?.name);
  if (!name) return c.json({ error: "The quiz needs a name.", code: "quiz_name_empty" }, 400);
  const quiz = await c.env.DB.prepare("insert into quizzes (name) values (?) returning id, name")
    .bind(name)
    .first<{ id: number; name: string }>();
  return c.json({ ...quiz!, questionCount: 0 }, 201);
});

admin.patch("/quizzes/:id", async (c) => {
  const name = cleanQuizName((await c.req.json().catch(() => null))?.name);
  if (!name) return c.json({ error: "The quiz needs a name.", code: "quiz_name_empty" }, 400);
  const quiz = await c.env.DB.prepare(
    `update quizzes set name = ? where id = ?
     returning id, name, (select count(*) from questions where quiz_id = quizzes.id) as questionCount`,
  )
    .bind(name, Number(c.req.param("id")))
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
  // Its questions' photo histories first, while we can still find them.
  const { results: versions } = await c.env.DB.prepare(
    `delete from question_photos where question_id in (select id from questions where quiz_id = ?)
     returning photo_key, face_key, cutout_key`,
  )
    .bind(id)
    .all<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  const { results } = await c.env.DB.prepare(
    "delete from questions where quiz_id = ? returning photo_key, face_key, cutout_key",
  )
    .bind(id)
    .all<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  // A duplicated quiz shares its photos: only delete what nothing uses.
  c.executionCtx.waitUntil(
    deleteUnused(c.env, [...versions, ...results].flatMap((r) => [r.photo_key, r.face_key, r.cutout_key])),
  );
  return c.body(null, 204);
});

// Body: {name?}. A copy of the quiz with all its questions (to try changes
// on a test quiz, or start next year's from this one). The copies keep
// their photo history, and share the original's photos (R2 objects are
// only deleted once unused).
admin.post("/quizzes/:id/duplicate", async (c) => {
  const id = Number(c.req.param("id"));
  const source = await c.env.DB.prepare("select id, name from quizzes where id = ?")
    .bind(id)
    .first<{ id: number; name: string }>();
  if (!source) return c.json({ error: "Quiz not found.", code: "quiz_not_found" }, 404);
  const name = cleanQuizName((await c.req.json().catch(() => null))?.name) || cleanQuizName(`${source.name} (copie)`);
  const quiz = await c.env.DB.prepare("insert into quizzes (name) values (?) returning id, name")
    .bind(name)
    .first<{ id: number; name: string }>();
  // Each question with its photo history, the photo in use still in use.
  const { results: questions } = await c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where quiz_id = ? order by id`)
    .bind(id)
    .all<QuestionRow>();
  for (const q of questions) {
    const copy = await c.env.DB.prepare(
      `insert into questions
         (answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character,
          cutout_key, cutout_content_type, quiz_id)
       select answer, choices, photo_key, photo_content_type, face_key, face_content_type, eye_rect, character,
          cutout_key, cutout_content_type, ?
       from questions where id = ? returning id`,
    )
      .bind(quiz!.id, q.id)
      .first<{ id: number }>();
    const { results: versions } = await c.env.DB.prepare(
      `insert into question_photos
         (question_id, photo_key, photo_content_type, face_key, face_content_type, cutout_key, cutout_content_type, eye_rect)
       select ?, photo_key, photo_content_type, face_key, face_content_type, cutout_key, cutout_content_type, eye_rect
       from question_photos where question_id = ? order by id returning id`,
    )
      .bind(copy!.id, q.id)
      .all<{ id: number }>();
    if (q.photo_version_id !== null) {
      const { results: originals } = await c.env.DB.prepare("select id from question_photos where question_id = ? order by id")
        .bind(q.id)
        .all<{ id: number }>();
      const inUse = versions[originals.findIndex((v) => v.id === q.photo_version_id)];
      if (inUse) {
        await c.env.DB.prepare("update questions set photo_version_id = ? where id = ?").bind(inUse.id, copy!.id).run();
      }
    }
  }
  return c.json({ ...quiz!, questionCount: questions.length }, 201);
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
    `insert into questions (answer, choices, eye_rect, character, quiz_id) values (?, ?, ?, ?, ?) returning ${QUESTION_COLUMNS}`,
  )
    .bind(parsed.answer, JSON.stringify(parsed.choices), parsed.eyeRect ?? null, parsed.character, quiz.id)
    .first<QuestionRow>();
  return c.json(toQuestion(row!), 201);
});

admin.patch("/questions/:id", async (c) => {
  const parsed = parseQuestionBody(await c.req.json().catch(() => null));
  if ("error" in parsed) return c.json(parsed, 400);
  const id = Number(c.req.param("id"));
  // No eyeRect in the body: the eye box is left alone (the editor saves it
  // with each photo of the history instead).
  const row = await c.env.DB.prepare(
    parsed.eyeRect === undefined
      ? `update questions set answer = ?, choices = ?, character = ? where id = ? returning ${QUESTION_COLUMNS}`
      : `update questions set answer = ?, choices = ?, character = ?, eye_rect = ? where id = ? returning ${QUESTION_COLUMNS}`,
  )
    .bind(
      ...[parsed.answer, JSON.stringify(parsed.choices), parsed.character],
      ...(parsed.eyeRect === undefined ? [] : [parsed.eyeRect]),
      id,
    )
    .first<QuestionRow>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  // The eye box belongs to the photo in use too.
  if (parsed.eyeRect !== undefined && row.photo_version_id !== null) {
    await c.env.DB.prepare("update question_photos set eye_rect = ? where id = ?")
      .bind(parsed.eyeRect, row.photo_version_id)
      .run();
  }
  return c.json(toQuestion(row));
});

admin.delete("/questions/:id", async (c) => {
  const id = Number(c.req.param("id"));
  const row = await c.env.DB.prepare("delete from questions where id = ? returning photo_key, face_key, cutout_key")
    .bind(id)
    .first<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  if (!row) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  const { results: versions } = await c.env.DB.prepare(
    "delete from question_photos where question_id = ? returning photo_key, face_key, cutout_key",
  )
    .bind(id)
    .all<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  c.executionCtx.waitUntil(
    deleteUnused(c.env, [row, ...versions].flatMap((r) => [r.photo_key, r.face_key, r.cutout_key])),
  );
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

// Uploads to the photo in use (made if the question has none yet).
admin.put("/questions/:id/:which{face|eyes|cutout}", async (c) => {
  const id = Number(c.req.param("id"));
  const question = await c.env.DB.prepare("select photo_version_id, eye_rect from questions where id = ?")
    .bind(id)
    .first<{ photo_version_id: number | null; eye_rect: string | null }>();
  if (!question) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  let versionId = question.photo_version_id;
  if (versionId === null) {
    const version = await c.env.DB.prepare(
      "insert into question_photos (question_id, eye_rect) values (?, ?) returning id",
    )
      .bind(id, question.eye_rect)
      .first<{ id: number }>();
    versionId = version!.id;
  }
  const result = await uploadToVersion(c, id, versionId, c.req.param("which") as keyof typeof PHOTO_COLUMNS);
  if (result instanceof Response) return result;
  return c.json(toQuestion(await useVersion(c.env, id, versionId)));
});

// --- A question's photo history ------------------------------------------
// The admin can keep several photos per question to compare them (each
// with its own eye box). Only the one in use (questions.photo_version_id)
// is played; its keys and eye box are copied onto the question.

admin.get("/questions/:id/photos", async (c) => {
  const { results } = await c.env.DB.prepare(
    `select ${VERSION_COLUMNS} from question_photos where question_id = ? order by id`,
  )
    .bind(Number(c.req.param("id")))
    .all<PhotoVersionRow>();
  return c.json(results.map(toPhotoVersion));
});

// Body: {eyeRect?}. A new, empty photo of the history (not in use yet);
// its images are uploaded right after (PUT .../photos/:versionId/face...).
admin.post("/questions/:id/photos", async (c) => {
  const id = Number(c.req.param("id"));
  const eyeRect = parseEyeRectBody(await c.req.json().catch(() => null));
  if (typeof eyeRect === "object" && eyeRect !== null) return c.json(eyeRect, 400);
  const question = await c.env.DB.prepare("select id from questions where id = ?").bind(id).first();
  if (!question) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  const count = await c.env.DB.prepare("select count(*) as n from question_photos where question_id = ?")
    .bind(id)
    .first<{ n: number }>();
  if ((count?.n ?? 0) >= MAX_VERSIONS) {
    return c.json({ error: `At most ${MAX_VERSIONS} photos per question.`, code: "too_many_photos" }, 400);
  }
  const row = await c.env.DB.prepare(
    `insert into question_photos (question_id, eye_rect) values (?, ?) returning ${VERSION_COLUMNS}`,
  )
    .bind(id, eyeRect ?? null)
    .first<PhotoVersionRow>();
  return c.json(toPhotoVersion(row!), 201);
});

// Body: {eyeRect}. Moves the eye box of one photo of the history.
admin.patch("/questions/:id/photos/:versionId", async (c) => {
  const id = Number(c.req.param("id"));
  const versionId = Number(c.req.param("versionId"));
  const eyeRect = parseEyeRectBody(await c.req.json().catch(() => null));
  if (typeof eyeRect === "object" && eyeRect !== null) return c.json(eyeRect, 400);
  const row = await c.env.DB.prepare(
    `update question_photos set eye_rect = ? where id = ? and question_id = ? returning ${VERSION_COLUMNS}`,
  )
    .bind(eyeRect ?? null, versionId, id)
    .first<PhotoVersionRow>();
  if (!row) return c.json({ error: "Photo not found.", code: "photo_not_found" }, 404);
  await syncIfInUse(c.env, id, versionId);
  return c.json(toPhotoVersion(row));
});

admin.put("/questions/:id/photos/:versionId/:which{face|eyes|cutout}", async (c) => {
  const result = await uploadToVersion(
    c,
    Number(c.req.param("id")),
    Number(c.req.param("versionId")),
    c.req.param("which") as keyof typeof PHOTO_COLUMNS,
  );
  if (result instanceof Response) return result;
  return c.json(toPhotoVersion(result));
});

// Makes this photo of the history the one played. Returns the question.
admin.post("/questions/:id/photos/:versionId/use", async (c) => {
  const id = Number(c.req.param("id"));
  const versionId = Number(c.req.param("versionId"));
  const version = await c.env.DB.prepare("select id from question_photos where id = ? and question_id = ?")
    .bind(versionId, id)
    .first();
  if (!version) return c.json({ error: "Photo not found.", code: "photo_not_found" }, 404);
  return c.json(toQuestion(await useVersion(c.env, id, versionId)));
});

// Removes an old photo from the history (never the one in use).
admin.delete("/questions/:id/photos/:versionId", async (c) => {
  const id = Number(c.req.param("id"));
  const versionId = Number(c.req.param("versionId"));
  const question = await c.env.DB.prepare("select photo_version_id from questions where id = ?")
    .bind(id)
    .first<{ photo_version_id: number | null }>();
  if (!question) return c.json({ error: "Question not found.", code: "question_not_found" }, 404);
  if (question.photo_version_id === versionId) {
    return c.json({ error: "This photo is the one in use.", code: "photo_in_use" }, 409);
  }
  const row = await c.env.DB.prepare(
    "delete from question_photos where id = ? and question_id = ? returning photo_key, face_key, cutout_key",
  )
    .bind(versionId, id)
    .first<{ photo_key: string | null; face_key: string | null; cutout_key: string | null }>();
  if (!row) return c.json({ error: "Photo not found.", code: "photo_not_found" }, 404);
  c.executionCtx.waitUntil(deleteUnused(c.env, [row.photo_key, row.face_key, row.cutout_key]));
  return c.body(null, 204);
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

  // quizId: play that quiz's questions (all of them when missing).
  const { results } = await (body.quizId === undefined || body.quizId === null
    ? c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where photo_key is not null`)
    : c.env.DB.prepare(`select ${QUESTION_COLUMNS} from questions where photo_key is not null and quiz_id = ?`).bind(
        Number(body.quizId),
      )
  ).all<QuestionRow>();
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
      })),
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

/** Stores one image of a photo of the history; returns the updated row
 * or an error response. */
async function uploadToVersion(
  c: Context<{ Bindings: Bindings }>,
  questionId: number,
  versionId: number,
  which: keyof typeof PHOTO_COLUMNS,
): Promise<PhotoVersionRow | Response> {
  const [keyColumn, typeColumn] = PHOTO_COLUMNS[which];
  const bytes = new Uint8Array(await c.req.arrayBuffer());
  if (bytes.length === 0) return c.json({ error: "The photo is empty.", code: "photo_empty" }, 400);
  if (bytes.length > MAX_PHOTO_BYTES) {
    return c.json({ error: "The photo is too large.", code: "photo_too_large" }, 413);
  }
  const contentType = sniffImageType(bytes);
  if (!contentType) {
    return c.json({ error: "Use a JPEG, PNG or WebP image.", code: "photo_unsupported" }, 400);
  }
  const current = await c.env.DB.prepare(`select ${VERSION_COLUMNS} from question_photos where id = ? and question_id = ?`)
    .bind(versionId, questionId)
    .first<PhotoVersionRow>();
  if (!current) return c.json({ error: "Photo not found.", code: "photo_not_found" }, 404);

  const key = `eyes/${crypto.randomUUID()}`;
  await c.env.PHOTOS.put(key, bytes, { httpMetadata: { contentType } });
  const row = await c.env.DB.prepare(
    `update question_photos set ${keyColumn} = ?, ${typeColumn} = ? where id = ? returning ${VERSION_COLUMNS}`,
  )
    .bind(key, contentType, versionId)
    .first<PhotoVersionRow>();
  await syncIfInUse(c.env, questionId, versionId);
  c.executionCtx.waitUntil(deleteUnused(c.env, [current[keyColumn]]));
  return row!;
}

/** Makes a photo of the history the one played: copies it onto the question. */
async function useVersion(env: Bindings, questionId: number, versionId: number): Promise<QuestionRow> {
  const row = await env.DB.prepare(
    `update questions set photo_version_id = ?1,
       photo_key = (select photo_key from question_photos where id = ?1),
       photo_content_type = (select photo_content_type from question_photos where id = ?1),
       face_key = (select face_key from question_photos where id = ?1),
       face_content_type = (select face_content_type from question_photos where id = ?1),
       cutout_key = (select cutout_key from question_photos where id = ?1),
       cutout_content_type = (select cutout_content_type from question_photos where id = ?1),
       eye_rect = (select eye_rect from question_photos where id = ?1)
     where id = ?2 returning ${QUESTION_COLUMNS}`,
  )
    .bind(versionId, questionId)
    .first<QuestionRow>();
  return row!;
}

async function syncIfInUse(env: Bindings, questionId: number, versionId: number) {
  const q = await env.DB.prepare("select photo_version_id from questions where id = ?")
    .bind(questionId)
    .first<{ photo_version_id: number | null }>();
  if (q?.photo_version_id === versionId) await useVersion(env, questionId, versionId);
}

/** Deletes R2 objects nothing points at any more (older questions share
 * one object between the face and the eyes). */
async function deleteUnused(env: Bindings, keys: (string | null)[]) {
  const unused: string[] = [];
  for (const key of new Set(keys)) {
    if (!key) continue;
    const used = await env.DB.prepare(
      `select (select count(*) from questions where ?1 in (photo_key, face_key, cutout_key))
            + (select count(*) from question_photos where ?1 in (photo_key, face_key, cutout_key)) as n`,
    )
      .bind(key)
      .first<{ n: number }>();
    if (!used?.n) unused.push(key);
  }
  if (unused.length) await env.PHOTOS.delete(unused);
}

function toPhotoVersion(row: PhotoVersionRow): PhotoVersion {
  return {
    id: row.id,
    photoId: row.photo_key ? photoIdFromKey(row.photo_key) : null,
    facePhotoId: row.face_key ? photoIdFromKey(row.face_key) : null,
    cutoutPhotoId: row.cutout_key ? photoIdFromKey(row.cutout_key) : null,
    eyeRect: parseEyeRect(row.eye_rect),
    createdAt: row.created_at,
  };
}

/** {eyeRect?} -> its JSON (null when missing), or an error body. */
function parseEyeRectBody(body: unknown): string | null | { error: string; code: string } {
  const raw = (body as { eyeRect?: unknown } | null)?.eyeRect;
  if (raw === undefined || raw === null) return null;
  const rect = parseEyeRect(raw);
  if (!rect) return { error: "eyeRect must be {x, y, w, h} fractions of the photo (+ angle, -45..45).", code: "bad_eye_rect" };
  return JSON.stringify(rect);
}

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
    photoVersionId: row.photo_version_id,
    quizId: row.quiz_id,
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
  | { answer: string; choices: string[]; eyeRect: string | null | undefined; character: string | null }
  | { error: string; code: string } {
  const b = (body ?? {}) as { answer?: unknown; choices?: unknown; eyeRect?: unknown; character?: unknown };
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
  // undefined = not in the body: leave the eye box as it is.
  let eyeRect: string | null | undefined = b.eyeRect === undefined ? undefined : null;
  if (b.eyeRect !== undefined && b.eyeRect !== null) {
    const rect = parseEyeRect(b.eyeRect);
    if (!rect) return { error: "eyeRect must be {x, y, w, h} fractions of the photo (+ angle, -45..45).", code: "bad_eye_rect" };
    eyeRect = JSON.stringify(rect);
  }
  const character = b.character ?? null;
  if (character !== null && !(CHARACTERS as readonly unknown[]).includes(character)) {
    return { error: `character must be one of ${CHARACTERS.join(", ")}.`, code: "bad_character" };
  }
  return { answer, choices, eyeRect, character: character as string | null };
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
