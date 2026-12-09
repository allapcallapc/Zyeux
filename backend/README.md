# Zyeux backend

Cloudflare Worker (Hono) with three bindings:

| Binding      | What                                   | Why                                              |
|--------------|----------------------------------------|--------------------------------------------------|
| `DB` (D1)    | `questions` table: photo + right name + other names | Survives between games; edited before the party |
| `PHOTOS` (R2)| The eye photos                         | Same pattern as Imprimur's frame photos          |
| `GAME_ROOMS` (Durable Object) | One `GameRoom` per game code | Live game state + WebSockets to every screen |

## Routes

Public (players' phones, no passphrase):

- `GET /games/:code` - does this game exist? (join screen)
- `GET /games/:code/ws` - WebSocket to the game (`?role=host&hostKey=...` for the TV)
- `GET /photos/:photoId` - an eye photo

Admin (`Authorization: Bearer <API_PASSPHRASE>`):

- `GET /health`
- `GET/POST /quizzes` `{name}`, `PATCH/DELETE /quizzes/:id` (deletes its questions; never the last quiz), `POST /quizzes/:id/duplicate` `{name?}` (copies its questions, sharing their photos)
- `GET/POST /questions` (`?quizId=`, body `quizId`) `{answer, choices?, eyeRect?, character?}`, `PATCH/DELETE /questions/:id` (no `eyeRect` = keep it), `PUT /questions/:id/face`, `/eyes` and `/cutout` (image body, into the photo in use)
- A question's photo history (to compare photos; only one is played): `GET/POST /questions/:id/photos` `{eyeRect?}`, `PATCH/DELETE /questions/:id/photos/:versionId` (never the one in use), `PUT /questions/:id/photos/:versionId/face|eyes|cutout`, `POST /questions/:id/photos/:versionId/use`
- `POST /games` (`quizId`) `{questionSeconds?, questionCount?}` -> `{code, hostKey, questionCount}`

## WebSocket protocol

Client -> server (JSON):

| From   | Message                              |
|--------|--------------------------------------|
| host   | `{"type":"next"}` - one button drives the whole game |
| anyone | `{"type":"join","name":"Alex"}` or `{"type":"join","token":"..."}` (rejoin) |
| player | `{"type":"answer","choice":2}`       |

Server -> client:

- `{"type":"state","view":{...}}` after every change: a full snapshot
  (`hostView`/`playerView` in `src/game-logic.ts`), never a diff.
- `{"type":"joined","token":"...","name":"..."}` - keep the token to rejoin.
- `{"type":"error","code":"name_taken","message":"..."}`

Phases: `lobby -> question -> reveal -> leaderboard -> question ... -> podium`.
A question closes on its timer (DO alarm), when everyone connected has
answered, or when the host presses Next.

## Local dev

```sh
cp wrangler.toml.example wrangler.toml
echo 'API_PASSPHRASE="dev"' > .dev.vars
pnpm install
pnpm migrate:local
pnpm dev            # http://127.0.0.1:8787
pnpm test
```

## One-time Cloudflare setup

Run the commands at the top of `wrangler.toml.example`, then add these repo
secrets: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`,
`D1_STAGING_DATABASE_ID`, `D1_PRODUCTION_DATABASE_ID`.
