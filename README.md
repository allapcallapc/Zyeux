# Zyeux 👀🎄

*À qui sont ces yeux?* A Kahoot-style Christmas party game: the TV shows
someone's eyes, everyone guesses whose they are on their phone.

- `lib/` - Flutter **web** app: player phones, the TV host screen, the
  admin screens (questions: eye photo + right name + other names).
- `backend/` - Cloudflare Worker (Hono) + D1 + R2 + a Durable Object per
  game. See [backend/README.md](backend/README.md).

See [CLAUDE.md](CLAUDE.md) for the architecture and the rules of the game.

## Running locally

```sh
# Backend
cd backend
cp wrangler.toml.example wrangler.toml
echo 'API_PASSPHRASE="dev"' > .dev.vars
pnpm install && pnpm migrate:local && pnpm dev

# App (another terminal)
flutter pub get
flutter run -d chrome --dart-define-from-file=env/local.json
```

To try with real phones on your Wi-Fi, run the backend with
`pnpm dev --ip 0.0.0.0` and point `env/local.json` at your PC's LAN IP.

## Party night

1. Before: open `#/admin` and add questions: a cropped photo of someone's
   eyes, the right name, and (optionally) up to 3 other names to offer.
2. On the TV laptop: `#/admin` -> **Lancer**. The TV shows a QR code + code.
3. Guests scan, type their name, play. Space bar = next.

## Deploying

- Push to `main` -> production (web at the gh-pages root + Worker
  `production`).
- Open a PR -> preview at `/pr-<n>/` + Worker `staging`.

One-time: Cloudflare setup in [backend/README.md](backend/README.md), then
set the real Worker URLs in `env/prod.json`/`env/staging.json`, and turn on
GitHub Pages from the `gh-pages` branch.
