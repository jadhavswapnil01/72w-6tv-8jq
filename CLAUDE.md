# Working in this repository

Saarthi: a travel-safety app (Flutter + a native Android plugin) with a FastAPI backend.
Work arrives from a phone: open a branch, make the change, open a pull request. Never push to `main`.

## Layout
- `Frontend/tourist_safety` Flutter app; `packages/saarthi_core` native Kotlin plugin (mesh, SOS, notifications).
- `Backend` FastAPI server, Celery worker, Docker compose files (`docker-compose.yml` for development,
  `docker-compose.prod.yml` for the server).
- `ops` pipeline helpers (`ci`, `deploy`, `gcp`, `handoff`) and their tests. `.github` workflows.
- `docs/superpowers` specs and plans.

## Commands
- App: `cd Frontend/tourist_safety && flutter pub get && flutter analyze && flutter test`.
  Known red tests are listed in `ops/ci/baseline-flutter-failures.txt`; CI fails only on failures not in it.
- Native: `cd Frontend/tourist_safety/android && ./gradlew :saarthi_core:testDebugUnitTest`.
- Backend: the tests are integration tests against a running stack. From `Backend`:
  `docker compose up -d --build db redis postgres ganache backend`, then
  `docker exec dtid_backend sh -c "pip install -q -r requirements-dev.txt && python -m pytest test -q"`.
- Pipeline helpers: `python -m pytest ops -q` (needs bash, git, openssl).

## Rules
- No emojis anywhere in the app UI: words and icons only. Screens are polished to a high standard.
- Never commit secrets, key files, `.env*`, `secrets.json`, model weights, databases or `Backend/storage`.
  Settings and keys live in GitHub secrets and on the server (`/opt/saarthi/data`).
- Do not add a README or a repository description.
- Do not rotate `MASTER_KEY` or `MOBILE_HASH_PEPPER` while data encrypted with them must survive.
- Keep current behaviour working when adding features; tests accompany risky changes.
- Do not change the release signing key. A different key makes Android refuse every update.

## How changes ship
- Pull requests run `ci` (backend, Flutter, Kotlin, ops). Merging to `main`:
  - backend or `ops/deploy` changes start `deploy` (waits for approval in the GitHub app);
    `ops/deploy/deploy.sh` rebuilds only what changed, backs up before schema or package changes,
    checks `/health` and rolls back by itself when the new version is unhealthy;
  - app changes start `app-release`: it builds the signed APK, publishes it to the server, and phones
    offer it in the app ("Update available"). Release notes are `title :: detail :: icon` lines.
- Manual controls (GitHub app > Actions): `deploy` (deploy, force, restart, rollback, status, logs),
  `app-release` (notes, minimum build to force an update), `provision` (settings, weights, database),
  `settings` (changed keys from the secrets SERVER_ENV_UPDATES, FIREBASE_KEY_JSON, GOOGLE_SEARCH_KEY_JSON),
  `fresh-start` (removes every traveller account and its data after a backup; type the phrase, then approve).
  Never run `fresh-start` from a session: only the owner starts it.

## Working preferences
- Read the surrounding code and research first, then implement. Add new tests only for risky changes;
  quality of the change itself does not drop.
- UI: every screen is polished to a high bar, Home first; chat behaves like a modern messenger.
  Show, then tell: a thing is an icon and a few words, numbers are tiles, steps are illustrated cards
  (`lib/core/ui/glance.dart`). Long text sits behind "Read more" (`InlineExpand`) or "View details" (a quick
  card); a screen never opens with a wall of text. Server text meant for the app comes short and structured
  (key points with icons, values without sentences) so the app can draw it.
- The phone used for on-device testing is also the development machine's internet connection:
  never turn on airplane mode, switch mobile data off or turn Wi-Fi off on it. Leave Location and
  Bluetooth as found. On-device checks (Bluetooth, mesh, notifications) cannot run in the cloud: list
  them as a short numbered checklist with the expected behaviour, for the owner to run after the update.
- After significant work, finish with how to test it and what should happen.
- Keep model weights, databases and keys out of git; settings come from GitHub secrets and the server.
- Never print or echo a secret value in logs, commits or messages.

## Looking at the running server
- Actions > `diagnose` (no approval; read-only): pick a service, minutes, a line limit and an optional search
  pattern, then read the run's log. Personal details and keys are hidden because the log is public.
- Actions > `deploy` > `status` or `logs`: versions, containers, memory, disk, recent problems.
- If a cloud session cannot start or read workflows, ask the owner to run `diagnose` and paste the output.
