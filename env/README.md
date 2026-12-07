Build-time config, passed with `--dart-define-from-file=env/<name>.json`.

- `local.json` - `pnpm dev` on this machine.
- `staging.json` - PR previews (`/pr-<n>/`).
- `prod.json` - `main` (production).

`BACKEND_URL` is used directly by players' phones (see CLAUDE.md's "Auth
model"). Never put the passphrase here.
