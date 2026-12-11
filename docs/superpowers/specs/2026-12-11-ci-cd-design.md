# CI/CD and remote development: design (2026-12-11)

## Intent
Change, build, release and deploy the whole project from a phone, with the laptop closed. Two repos' worth of
history is not needed: a new, clean, public repository (random name, no README or description) holds the code;
every secret lives in GitHub Actions secrets (CI) and GCP Secret Manager / a root-only env file on the VM (runtime).

## Decisions (user, 2026-12-11)
- New public repo from a history-free snapshot (`ops/export_clean_repo.py`). Public gives unlimited standard-runner
  minutes (20 concurrent jobs, 6 h per job); the user needs many app builds. Fork-PR workflows get no secrets.
- GCP: $300 / 90-day trial is activated on 14 Dec 2026; one Compute Engine VM running the existing docker compose
  stack. Everything not needing GCP is built and tested before then.
- Changes are requested through Claude Code on the web / Claude mobile app (cloud session clones the repo, pushes a
  branch, opens a PR). The laptop is optional; git is the only sync channel.
- User tests Bluetooth on phones after each update, installed through the in-app updater.

## Pipeline
1. PR: backend tests (pytest), Flutter analyze and tests, Kotlin unit tests. Required to merge.
2. Merge to `main`: backend deploy job (environment `production`, approved on the GitHub mobile app) -> VM runs
   `ops/deploy.sh`, which compares the commit range: Python-only = restart; requirements/Dockerfile = rebuild image;
   schema = backup then migrate; compose/env = recreate. Health check, automatic rollback to the previous image.
3. Tag `app-v<semver>+<build>`: build the signed release APK with dart-defines from secrets, upload to a PRIVATE
   bucket (not a public Release: the APK carries restricted client keys), update the version manifest.
4. App: `GET /app/version` -> "Update available" sheet -> download -> system installer. `min_build` forces an update.
5. Auth to GCP: Workload Identity Federation (no key files in GitHub).

## Constraints that shaped it
- Model weights (2 x 265 MB) exceed GitHub's 100 MB file limit: kept in a storage bucket, fetched at deploy.
- The release build is signed with a laptop debug key; CI needs one real release keystore (backed up offline), so the
  test phones are reinstalled once.
- The secrets in the old repo's history are compromised: rotate them. Do not rotate MASTER_KEY / MOBILE_HASH_PEPPER
  while data encrypted with them has to survive; a fresh VM database can start with new ones.
- The HuggingFace token in the app's dart-defines is extractable from any APK: use a read-only token or fetch it
  after login.

## Not decided yet
VM size (measure container memory first), domain vs keeping the ngrok domain on day one, bucket layout.
