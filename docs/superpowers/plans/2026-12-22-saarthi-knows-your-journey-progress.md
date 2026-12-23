# Saarthi knows your journey: where the work stands

> Read this first when the work goes on in a new session or on another computer. The plan is
> `2026-12-22-saarthi-knows-your-journey.md`, the design is `../specs/2026-12-22-saarthi-knows-your-journey-design.md`.
> Personal details, keys and anything about open doors never go into this file: the repository is public.

## Where it stands

| Release | State |
|---|---|
| R1 Repairs (3.1.0) | Merged and live since 23 December 2026, pull request 22 |
| R2 Answers you can trust (3.2.0) | Under way on `claude/tourist-app-backend-upgrade-u4511m`, see below |
| R3 to R10 | Not started; each task is read again against the code before it begins |

R2, task by task:

| Task | State | Commit |
|---|---|---|
| 2.1 Sixty situations | Done. Answers of 3.1: 85 of 100 | `94eb0a1` |
| 2.2 to 2.6 First look, lanes, instructions, cards, asking with buttons | Done, last fixes in 2.15 | `65971c4`, `fffb9a2`, `176f8ab` |
| 2.7 Near me | Done, short tests missing | `f90dbca`, `21c1eca` |
| 2.8 Claims | Saved preferences missing | |
| 2.9 Itinerary on the map, long press, Clear trip | Done | `866e42f` |
| 2.10 Home buttons | Done | `21c1eca` |
| 2.11 City guides | Downloads repaired (`2162078`); filling and one list missing | |
| 2.12 New tour | Not started | |
| 2.13 Small models on the server | Done; the measuring pipeline does not fetch them yet | `ba9567a` |
| 2.14 Teach our own models | Data builders and scripts in `training/`; teaching waits for the laptop | |
| 2.15 Fixes from the second measurement | Not started | |
| Release 3.2.0 | Version, notes and pull request missing | |

Answers measured: 85 of 100 (3.1), 93 of 100 (first R2 run, 60 situations), 82 on the 16 weakest. Weak ones left: a PNR
question that hung, code asked for, adding a ticket, thanks, calling a relative.

## Decisions taken on the way

Each line: what was decided, why, and what it costs if it was wrong.

### Everywhere

- Tests only for risky logic: the owner asked for it. A small visual slip can reach the phone check.
- No subagents: the owner did not ask for them; the review of a release is a second look by the same author.
- Jobs moved to queues the worker already reads instead of new queues in the production file: a changed file would
  restart every container.

### R1

- Invites stay for one person; the card makes a new code after someone joined. A link sent to a group works once.
- Closing a map card no longer zooms out to the whole trip; "Show everything" does.
- "Use GPS": a rough first reading does not end the search early; a kept fix is confirmed with grown doubt. The limits may
  need tuning. An SOS never waits for a better position.
- The phone sends ages in seconds, not clock times: phones have wrong clocks.
- A position counts as "here" for up to 1 hour, a town for up to 3 hours, then the stop of the day is used.
- Promises are read in English, Hindi, Hinglish and Marathi only; a wrong "shared" in Tamil is not caught.
- A reminder is set at once only when it was asked for; an unsure place stays a button.
- Guides: waiting times of 1, 6, 24 and 72 hours after a step that brought nothing; a town without places rests a week; a
  town is looked at in a box of at least 9 km.
- An event known only by its town makes no zone, except a confirmed strike, weather or health notice for the whole town,
  which is kept as an alert and never drawn. Named areas above 8 square km count as a town.
- Jobs that could not run in time are dropped after twice their rhythm.
- Days more than two empty days apart are different trips.

### R2, server

- The first look names what to look up; those lookups run before the answer is written: one model call instead of three.
- Near me: one Google call with the widest circle, sorted by distance; own places always joined; food, stays and sights
  sorted by rating less distance unless "closest" was asked; real walking times for the first six within 3.5 km. Daily
  limits stay inside the free amounts. Google's texts are never stored.
- "Help me plan a day" is no emergency; the emergency words are strict.
- Asking the same question again replaces the last exchange. A shared answer is stored only when no trip was in the facts.
- Platform, seat and phone numbers nobody gave are cut from answers. A sentence about a button that is not there gets the
  button or is dropped.
- At most three rounds of lookups, none after 30 seconds, never an empty answer.
- "Exact" sharing sends about 11 m, and only when the traveller chose it.

### R2, app

- After "Add it directly" the app writes "I added it to my trip" as the traveller's own message.
- Shorter and More work once per answer and are not shown for small talk or emergencies; the wanted length is learned
  slowly (nine tenths old, one tenth new).
- Photos go to the server when there is internet and say so; offline a photo needs a model that sees.
- Places from the map join the trip through the plan itself, so one Undo brings everything back.
- Removing or clearing asks nothing and offers Undo for 8 seconds; a cleared trip is kept on the phone for a day.
- Everything personal on the phone is wiped at sign-out, the trip copy included.
- The camera fits the way from here only within 40 km. Back closes an open card before it leaves the map.

### R2, small models

- One meaning model for server and phone: EmbeddingGemma 2, text part, 4 bit (207 MB).
- Deciding parts are learned on the server from sentences in the repository (about 40 seconds at the first start), so no
  weights are in git. Our own look counts from 0.8 certainty, the kind of place from 0.55; else Google's free model.
- A message that points back ("and is it open?") goes to the Google model.
- Doubts of the checker count only for prices, times, distances, long numbers and open, closed, free, allowed. Estimates,
  durations and helplines never count. A doubted shop name is not acted on yet.
- Two processor threads per model, not loaded when memory is short, freed after an idle hour (a worker: a minute).
- Alike questions share an answer only when towns, their order, days, numbers and people are the same.

## Small things left for later

- "I will keep an eye on the weather" is not caught as a promise.
- The offline assistant's own claims are not checked.
- One crash told in two very different ways can stay two events until R7.
- Travel-style picks not yet sent stay on a shared phone after sign-out until R8.
- "@saarthi" in groups still uses the old router.
- For R7: Google News can carry a wrong article date; many headlines do not concern travellers.

## Working on another computer

1. Check out `claude/tourist-app-backend-upgrade-u4511m`.
2. App: `cd Frontend/tourist_safety && flutter pub get && flutter analyze lib test && flutter test`. Pictures of any screen
   without a phone: `python tool/shots/run.py tool/shots/example_chat.dart`, results in `build/shots`.
3. Server: `cd Backend`, `docker compose up -d --build db redis postgres ganache backend`, then the tests as in `CLAUDE.md`.
4. Teaching our own models: `training/run.py` explains itself with `--help`; start with `check`.
