# CLAUDE.md

Guidance for Claude Code when working in this repository.

## What this is

Zyeux: a Kahoot-style party game for Christmas. The TV shows a close-up of
someone's eyes; everyone answers "whose eyes are these?" on their phone
from up to 4 names.

The admin defines **quizzes** of **questions** (e.g. the party's real quiz
and a test one; a game plays one quiz), not a guest list: each question is a full
face photo + a box over the eyes + a Christmas character + the right name +
up to 3 other names to offer (typed freely, with suggestions from the other
questions). During the question the eyes peek through the character
(`lib/widgets/characters.dart`, drawn in code); the full face is only sent
at the reveal. The browser cuts the eyes out of the face
(`lib/services/photo_prep.dart`) and uploads both, so players can't peek.
At the reveal, the face alone (background removed) is pasted on the
character's head, under its hat and accessories: the editor finds the face
outline with MediaPipe's Face Landmarker in the browser (`web/face_cutout.js`,
loaded from jsDelivr on first use; `lib/services/face_cutout.dart`), or
falls back to an oval around the eyes (dogs...). A question with no other names gets
random ones: by default from the people sharing a **choice group** with
that person (groups per quiz, overlapping like a Venn diagram: the kids,
the dogs...; edited in `lib/screens/groups_screen.dart`, rule in
`randomPool()` in game-logic.ts), weighted by how many groups they share (2 shared groups = twice as likely), or everyone when they're in none; a
question can say "everyone" or "the people in no group" instead. The person in a
photo doesn't have to be at the party, and can be in several questions.
Players are separate: they just type a name when they join a game. Fast right answers score more; leaderboard between questions,
podium at the end.

Built on the same stack as Frawly/Imprimur (Flutter + Hono Worker + D1 +
R2), with three deliberate differences:

1. **Web only.** No android/, no APK, no update_service.
2. **No releases.** No release-please; `main` IS production. Every push to
   `main` deploys the web app (gh-pages root) and the Worker's
   `production` env. PRs deploy to `/pr-<n>/` + the Worker's `staging` env.
3. **Real-time.** A game in progress lives in a Durable Object
   (`backend/src/game-room.ts`), one per game code, with a WebSocket to
   every screen. D1 only holds the quizzes and their questions.

PR titles still use Conventional Commits (`feat:`, `fix:`...), for a
readable history - there's just no version bump attached.

## Architecture

```
 Phones (players) ─┐                       ┌─ D1: questions
                   ├─ WebSocket ─ Worker ──┼─ R2: face photos, cropped eyes, cut-out faces
 TV (host) ────────┘   + REST     (Hono)   └─ Durable Object GameRoom (1 per code)
```

- `backend/src/game-logic.ts` - **all game rules**, pure functions, unit
  tested. Phases, scoring, what each screen is allowed to see.
- `backend/src/game-room.ts` - the Durable Object: storage, sockets,
  timer (alarm). No rules of its own.
- `backend/src/index.ts` - REST routes + forwarding `/games/:code/ws` to the
  right GameRoom.
- `lib/services/api.dart` - the only REST client.
- `lib/services/game_socket.dart` - the only WebSocket client; reconnects
  by itself.
- The character list exists twice: `CHARACTERS` in game-logic.ts and
  `ChristmasCharacter` in characters.dart. Keep them in step.
- `lib/models/game_views.dart` - Dart mirror of `hostView()`/`playerView()`.
  Change both sides together (`test/models/game_views_test.dart` guards it).

### The server is the only source of truth

Screens never compute game state: after every change the GameRoom sends
each socket a full snapshot of *its own* view (never a diff), and the
screen rebuilds from it. A reconnecting phone is correct from its first
message. Never put the correct answer in `playerView` before the reveal,
and never put `hostKey` or another player's `token` in any view (tested).

### Auth model

- **Host/admin** (questions, photos, starting a game): the single shared
  passphrase (`API_PASSPHRASE` Wrangler secret), as in Frawly/Imprimur.
- **The TV** connects with the random `hostKey` that `POST /games` returns
  (kept in the browser's storage under `zyeux_host_key_<code>`), so the
  passphrase never ends up in a WebSocket URL.
- **Players** need nothing: a game code and a name. Their device keeps a
  per-game `token` to rejoin as the same player after a reload.
- Because players can't be asked for a backend URL, `env/*.json`'s
  `BACKEND_URL` IS used directly here (unlike Frawly, where it only
  pre-fills the connect screen).

### Routing

Hash URLs (`#/join/ABCD`) so a reload or a scanned QR code always works on
GitHub Pages. See `lib/main.dart` for the route list.

## Game flow

`lobby -> howto -> question (practice) -> reveal -> question -> reveal -> leaderboard -> question ... -> reveal -> podium`

The tutorial (on by default, `tutorial: false` in `POST /games` turns it
off): a "how to play" slide, then a built-in practice question - Santa's
eyes drawn in code (`lib/widgets/practice_eyes.dart`, photoId `practice`)
peeking through the penguin, 30 s, scored for nobody - then question 1.

The host has one button ("Next", or the space bar), and can start with no
players at all (the game then runs on the TV on its timer; phones can join
at any time). A question closes on
its timer, as soon as every connected player has answered, or when the host
skips. The answer time is a setting of the quiz (`question_seconds`, picked next to "Lancer"). Points: 1000 for an instant right answer, sliding to 500 at the
buzzer; 0 when wrong. Scores are only added when the question closes.

## Ideas not built yet

- Sound effects / music on the TV.
- Streak bonus points (streaks are already tracked).
- Expiring old GameRooms (they're tiny; not needed for one party).
