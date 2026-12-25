# Saarthi knows your journey: where the work stands

> Read this first when the work goes on in a new session or on another computer. The plan is
> `2026-12-22-saarthi-knows-your-journey.md`, the design is `../specs/2026-12-22-saarthi-knows-your-journey-design.md`.
> Personal details, keys and anything about open doors never go into this file: the repository is public.

## Where it stands

| Release | State |
|---|---|
| R1 Repairs (3.1.0) | Merged and live since 23 December 2026, pull request 22 |
| R2 Answers you can trust (3.2.0) | Merged and live since 23 December 2026, pull request 23; our own taught models (2.14) follow without a deploy |
| R3 Foundations (3.3) | 3.3.0 to 3.3.3 merged and live since 23 December 2026 (pull requests 24, 25, 26): flows, thumbs and what the owner asked for on the way. 3.3.4 (27) writes the whole answer first and its cards after it. The clock (28) and the server side of the developer section (29) are live since 24 December, its pages with 3.3.7 (30). 3.3.8 (31) brings the plan for a day, 3.3.9 (32) photos of sights, the numbered pins and the new judgement of areas |
| R4 Saarthi understands (3.4) | Built and tested, pull request 34, live since 24 December. Behind the switch `understanding` (first only the developer), except the train ticket card, which everybody gets. Days and times are read without internet since 4.0.1. The phone's own Reader (4.5) is built and waits, like the server's, for the upload of our models |
| R5 The new Trip page (3.5) | Done (5.1 to 5.6), merged with pull requests 35 to 37 on 24 December |
| R6 Map and live directions (3.6) | Done: roads by zoom and day (6.1), the one place card (6.2), the journey sheet (6.3), what the map shows (6.4) and the way you are on (6.5) merged with pull request 37; cell towers (6.6) in 3.6.0 came from country files, which hold none of India: back to town by town with 3.7.0 |
| R7 Risk zones and guides (3.7) | 7.1 live since 3.3.9; the same happening or another (7.2), for whom and the new card (7.3), judged once more and the page Risk (7.4), guides that fill up (7.5), walks that talk by themselves (7.6) are live since 25 December (pull request 38). The first step of 7.2, our own news judge, is built (branch `saarthi-4.1`) and waits behind the switch `own_news` for its pack |
| R8 Taste (3.8) | The numbers (8.1), what teaches them (8.2), where they are used (8.3), the page (8.4) and the search for more types (8.5) are live since 25 December (pull request 38) |
| R9 Best trip plans (3.9) | Done (9.1 to 9.6), branch `saarthi-3.7`, pull request 39. Tours from the web wait behind the switch `offers` for the owner's look; Viator waits for a key. Read by the real models (run 51679290949, ten invented pages, three posters): 3.5 and 3.1 Flash-Lite 16 of 16 prices, none that is not there, 38 of 42 stops ("Zoo" found no place: matching repaired); posters 3.1 Flash-Lite 3 of 3 prices; Gemma gave no answer to five of ten |
| R10 Flex and photo ideas (4.0) | Done (10.1 to 10.12), live since 25 December, pull request 40: scenes, pictures out, our own map, what a photo knows, fourteen families, a wish in plain words with three paces, photo ideas for every stop, the trip book, films with a song of their own, a small picture model on the phone (92 % of 310 photos right), a map or a free photo where one is missing, and a taste that learns from what is changed. The real models answer the wishes for it with 92 of 100 (run 51727204208), after two wrong ways of speaking were put right in pull request 41. Open: a look at all of it on a real phone (10.8 names what to watch) |

R2, task by task:

| Task | State | Commit |
|---|---|---|
| 2.1 Sixty situations | Done. Answers of 3.1: 85 of 100 | `94eb0a1` |
| 2.2 to 2.6 First look, lanes, instructions, cards, asking with buttons | Done, last fixes in 2.15 | `65971c4`, `fffb9a2`, `176f8ab` |
| 2.7 Near me | Done, also around a landmark that was named | `f90dbca`, `21c1eca`, `e96e805`, `1671aa8` |
| 2.8 Claims | Done | `1671aa8` |
| 2.9 Itinerary on the map, long press, Clear trip | Done | `866e42f` |
| 2.10 Home buttons | Done | `21c1eca` |
| 2.11 City guides | Done: downloads, filling, one list, only towns in use get work | `2162078`, `a4bed7f`, and the two after it |
| 2.12 New tour | Done: one run through Home, Chat, Trip and Map | the commit "A new tour" |
| 2.13 Small models on the server | Done, the measuring pipeline uses them too | `ba9567a` |
| 2.14 Teach our own models | Done: Reader, Checker, the phone's Reader and the news judge are taught and packed on the laptop (`pack.py bundle`); the archive is not on the server yet. The Checker finds 9 of 10 planted mistakes without a false alarm (design 23.3). The Reader, read by the server's own code it gives the same numbers as when it was taught, 15 ms a message. The Reader (learned from the four before it, 270 MB, 15 ms) alone is sure of 79 of 100 test messages and right on each of them, so the older part is asked only when it is not (3.4.0); it sees 23 of 26 dangers in plain words, 1 of 27 calm messages is taken for one. The server is ready for them (`small/reader.py`, `small/grounded.py`), at first only for the developer's accounts (3.7), and uses the ready-made ones for everybody else | `e96e805`, `ddee922` |
| 2.15 Fixes from the second measurement | Done | `4b1d78e` to `8cac788` |
| 2.16 Words as they are written | Done | the commit "Answers appear while they are written" |
| 2.17 The right passage first | Measured, not needed (design 23.5) | |
| Release 3.2.0 | Merged as pull request 23 | `a240fe1` |

R3, task by task:

| Task | State | Commit |
|---|---|---|
| 3.1 Flows | Done for chat, places nearby and plan import | `4701efa` |
| 3.2 Thumbs everywhere | Done under answers, places nearby, zones, the score, "right now", guide parts, ways on the map and read trips | `f898780` |
| 3.3 Jobs with history and controls | Done on the server: a clock of our own in place of Celery's beat. The developer's page for it comes with 3.4 | the commit "A clock that remembers" |
| 3.4 Developer section | Done: Settings > Developer shows answers with a timeline, what people said, jobs, models and errors, only to the accounts the server names | `b69002e`, `e160e87`, `4e7fb9e` |
| 3.5 City guides in the developer section | Done: how far each town is, what is built next and why, every step with its time, models and gain, all that is kept with its sources; build now, pause, hide, one section again, delete | the commit "City guides in the developer section" |
| 3.6 Safer storage | Done: questions of Saarthi's and trips being read stand encrypted in Postgres and go on after a restart, Redis is split into what keeps and what may be dropped, the overview says how old the last backup is | `3a53c47`, `ca98ccb` |
| 3.7 Switches | Done: what is not finished is only there for the developer's accounts until it is switched on for everyone. The first two: our own Reader and Checker | the commit "Switches for what is not finished" |
| 3.8 A plan from the chat goes into the trip | Done: worked out by code before the answer is written, drawn as a card with a map, put into the trip with one tap, changed by hand or in words, also in the middle of the day | `56bf849`, `0fc0366`, `1ad1a3c`, `91bb7f7`, `d1db27b`, `f0d77b8` |
| Found on the way: what a guide takes for a sight, and photos that cost nothing | Done: offices and car hires are out, no sight is there twice, and the known ones have a free photo with its author, in the guide, the chat, the day plan and the tour | `8d61b16`, `50349ae`, the commit "See it before you go" |
| Asked for: more room to read | Done: slimmer bars, and the chat's top bar steps aside while somebody reads | `a5aaaa0` |
| Asked for: the numbered pins on every map, photos in a place's card, the dot where the phone was last | Done | `612c9cb` |
| Found on the way: notes about a town undid each other | Done: the guide's steps, the news and the enrichment each wrote the whole state of a town back from their own copy; now each note is merged in the database | the commit "Notes about a town are merged" |
| 7.1 Does it deserve a place on the map? | Done (reported: two areas that were none): a model reads each story once, code decides what it is worth | `20b9ef3`, `9a83bc2`, `b3af6c0`, `238ccf0` |
| Reported: the safety card closed out of sight in the tour, "Map" with nothing happening | Done: what folds comes back into view, the tour makes room and says what is loading, the map is made ready ahead | `070f5ad` |
| Quick also when Google is busy | A silent model gets a resting one beside it at once, nobody is waited for longer than 8 s, and the models stand in the order of how often they answer. To be measured after the next free allowance | `56d3250` |
| Alerts from the worker | They never left the server: the worker had no key for pushes. Done | `b2f359a` |
| Reported: an answer that never ended | Done: the last words of an answer that came in one piece were lost, a mistake of `4701efa` | `3e1e7d0` |
| Reported: "near" that was far away | Done: words and cards come from one search around the traveller, and the app is asked for the position when an answer has to know it | `1195aa9`, `a1c7c2a` |
| Public logs | Positions and account numbers are hidden in what `diagnose` prints | `f093fcd` |
| Reported: a few words, a pause, then a card and the rest at once | Done: sentences are checked beside each other, the models stay loaded, and the cards build after the last word | `7a8607c`, `aaac0ce`, `2861672` |
| Asked for: words that were shown stay | Done | `4701efa` |
| Asked for: Home with photos, more to swipe, folding time button | Done | `8182ed5` |
| Asked for: directions on our own map first | Done | `74e70e7` |
| Asked for: the tour shows things by itself, tips later | Done | `0415940` |
| Asked for: a crime that happened once is information (first part of 7.1) | Done | `c3a4d20` |

Answers measured: 85 of 100 (3.1), 93 (first run of R2), 95 (second, all situations), 96 on the twenty plans and places nearby.

Our own models need no deploy: `python training/pack.py bundle` makes `own-models.tar`, it goes to the release `bundle` of
the private storage repository, then Actions > provision > "models". The next message uses them; Actions > diagnose says
which are there.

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

- Towns in use (the owner's rule): on an itinerary and not over, or a phone there in the last 36 hours. A stop without dates
  counts as over only when all dated stops of that trip are. When more itineraries cannot be read than can, the counts
  stay as they are, so a fault does not put every town on hold.

### R2, app

- After "Add it directly" the app writes "I added it to my trip" as the traveller's own message.
- Shorter and More work once per answer and are not shown for small talk or emergencies; the wanted length is learned
  slowly (nine tenths old, one tenth new).
- Photos go to the server when there is internet and say so; offline a photo needs a model that sees.
- Places from the map join the trip through the plan itself, so one Undo brings everything back.
- Removing or clearing asks nothing and offers Undo for 8 seconds; a cleared trip is kept on the phone for a day.
- Everything personal on the phone is wiped at sign-out, the trip copy included.
- The camera fits the way from here only within 40 km. Back closes an open card before it leaves the map.

- The tour: spots register themselves (`TourSpot`) instead of static global keys, so two copies of a screen cannot clash. Nine
  to eleven stops, not everything: what explains itself is left out. A dialog, page or SOS on top ends it at once and it is
  offered again half a minute later. During the swipe stop taps on the page are held back, only the swipe goes through.
- Under the bottom bar a light page fades into its own colour; over the map and in the dark theme it stays a shade.

### R2, small models

- One meaning model for server and phone: EmbeddingGemma 2, text part, 4 bit (207 MB).
- Deciding parts are learned on the server from sentences in the repository (about 40 seconds at the first start), so no
  weights are in git. Our own look counts from 0.8 certainty, the kind of place from 0.55; else Google's free model.
- A message that points back ("and is it open?") goes to the Google model.
- Doubts of the checker count only for prices, times, distances, long numbers and open, closed, free, allowed. Estimates,
  durations and helplines never count. A doubted shop name is not acted on yet.
- Two processor threads per model, not loaded when memory is short, freed after an idle hour (a worker: a minute).
- Ready-made free deciders (d3-edge, GLiNER Decide) are not used: 59 and 55 % right on our messages, our own 94 %.
- The Reader gets the last question and answer with the message. It is asked first; when it is under 0.8, names a town that
  is not in the table, or cannot tell whether a named place is looked for or looked around, Google's free model reads the
  message. When that is full, the unsure reading is used and nothing is ruled out.
- Times, limits and rests of the three lanes are in design 23.4. They were set on a day when the better models were full; if
  they are too short, an answer comes from a simpler model than needed.
- A step of a plan at a time the planner did not give is taken out, and so is a place close by that nobody named. If a
  model proposes something good at a time of its own, it is lost.
- Our own Checker is asked about each number, day and "open" by itself, also when the number stands in the facts.
- Alike questions share an answer only when towns, their order, days, numbers and people are the same.

### R3

- Flows are kept for what people see answered: chat, places nearby, plan import. Replanning, score and zones follow when a
  thumb can point at them (3.2). What the phone alone shows comes along with the thumb.
- One table, emptied every night of what is older than 30 days. Names and numbers are taken out by a small model on our
  server before anything is stored; while that model is not there, a flow keeps no words at all. Exact positions stay for the
  30 days. The server does not know anybody's age: leaving out travellers under 18 comes with R4.
- A flow names the conversation instead of repeating what was said before.
- Directions: the map tab draws the way, "Open in Google Maps" is one button further, SOS keeps its direct button. Areas
  drawn from years of old news are not told as lying on the way. A day plan is drawn with numbered stops.
- The tour does the swipe and the long press itself, touches are held back meanwhile; only the safety card can be used under
  the light. What was empty comes back as a single tip: three a day at most, three minutes apart, "No more tips" ends them,
  and nothing is explained that the traveller has already done.
- Zones: a crime counts as a pattern from three different ones of a kind within 500 m in 90 days. The hours right after
  violence are an area for 6 h, 24 h when it was grave; a crash for 24 h. A crime is red only with an official word. If the
  hours are too short, somebody walks into a place that is still unsafe; if the pattern is too strict, a bad corner is told
  too late.
- Thumbs: the phone gives each thumb its number, so a changed mind, a reason added later or a second try after no internet
  stays one row. They wait in the queue the app already has for things to send. Whoever deletes what Saarthi remembers, or
  the account, deletes them too, and "Download my data" now holds them, the chat and what is remembered.
- "Not for me" and "too careful" about an area mean fewer like it; every other reason sends the report to be checked again.
  A thumb down without a reason changes no alert: nobody is warned less because of a tap that could mean anything.
- Replanning, best plans, single questions, photo ideas and videos get their thumbs when they exist. Counting the quiet
  signals (undo, asked again) and putting alike complaints together belongs to the developer section (3.4).
- Photos of places come from Google through the app and are shown with their author; a phone loads one place's photo once a
  day and at most 60 a day. When the free amount is used up the coloured band is shown.
- An answer begins when 90 letters of it are checked, or when it is over. The first words come a moment later than they
  could, and then none stands alone. Three sentences are checked at a time. Hours that stand in the record of the very
  place are compared by code; a doubt of the small model about them does not count.
- The two models every answer needs are loaded when the server starts and stay while 3 GB of memory are free: loading one
  holds the whole server for one to two seconds. It costs about 1.4 GB. A worker still frees them after each task.
- In the chat the newest question stands at the top and the answer is written below it. Below a short answer there is empty
  room, as in other assistants; in exchange nothing moves while it is read. A chat that is opened again shows its end.
- Jobs: the clock is a process of its own (the scheduler's container), not an entry in Celery's beat. The worker has three
  slots and jobs of up to 50 minutes; the follow-up to an SOS waited behind them. That one, check-in timers and alerts are
  done by the clock itself, and go on by the times in the code when the table cannot be read. If that process hangs it ends
  itself after five minutes and Docker starts it again.
- Jobs: `at="02:17"` in India in place of cron lines; nothing we have needs more. The file is `intel/clock.py`, as there is a
  `common/jobs.py` for something else. Runs are kept for 14 days, those that found nothing to do for one.
- The hourly count of cache entries went with Celery's beat: the server does the same every six hours.
- What folds (`core/ui/fold.dart`) is brought back into view when it closes, everywhere and not only in the tour. A tab counts
  as loaded half a second after its other things are there; nothing waits for a thing that may not exist.
- A plan for a day: the day by code, the words by the model. The search keeps the best 120 half-made days at every step
  (a beam) instead of asking a solver: it always gives the same day, and in small days it was at most 1.7 % worse than the
  best of all orders. It runs in a thread, 50 to 120 ms. Paces are three, five and seven places besides the meals.
- The guide, the weather and the trip are read by the plan itself, so the card is there after one round and the model needs no
  tool call. "Swap", "longer at", "move lunch to two", a day alone ("No, on Sunday") are read by code; what is unclear goes
  to the model. A small change keeps the other places.
- Unknown opening hours are assumed by the kind of place and never shown; the card then only says "may be closed" or "dark by
  then". Towns without a guide are planned from Google's sights. Only free pictures.
- How long they want to stay is never changed; only a stretch that filled a gap gives way. Something booked that would be
  reached late keeps its own time and says so. A visit of theirs outdoors makes way only when they say that it rains.
- A day under way: what has begun keeps its place and time and only the rest is planned; the next step keeps its time as long
  as it stays the next, else it begins in a quarter of an hour. What is going on is told by the clock until R4 knows visits.
- A plan that moves to another day takes along what has not begun, and the old day leaves the trip when the new one goes in.
  "What about Sunday?" is one more day with other places; so is a new plan for a day the last one did not have.
- "Add to my trip" on the card adds at once, onto the trip as the phone has it, with Undo; only when something of their own
  would go or overlap comes the preview. "Add it to my trip" in words always shows the preview.
- The phone works a changed day out by itself, with the same rules and to the same minute as the server, and has the opening
  hours checked afterwards. The numbers on the small map are drawn by the app over Google's still picture.

- A sight is what the travel guide lists to see or do, not its address part (consulates, car hire, hospitals), and what has a
  name with letters in it. Two entries on the map with one name within 1.5 km are one sight, and so are two that are only spelt
  differently within 400 m. A fort and the hill it stands on are one visit of a day.
- Fame, the article and the photo hang on the number a sight has in Wikidata. Where the map gives none, it is found by name and
  spot in one question for the whole town: the same name within 2 km (temples, which stand side by side under one name, within
  500 m), and every word that differs brings the limit down. A missing photo is better than a wrong one. When Wikidata does
  not answer, what was found before stays and the town is asked for again the next day.
- Photos come from Wikimedia Commons, only with a licence that allows showing them, always with their author and licence. They
  are kept on our server in two small sizes, 60 a town, fetched one a second; when Commons says "slow down", the round is over.
  Black-and-white, tiny and very old ones are left out. A town's photos are looked at again after 90 days.
- In the app the free photo comes first and Google's follow behind it, so a photo of Google's, which costs, is loaded only when
  somebody swipes on. Rows and small cards never ask Google. On Wi-Fi the small photos of the 40 best known sights of a needed
  guide are fetched ahead (about 1 MB) and stay for 120 days, so they are there without internet.

- The bottom bar is 54 high and never hides, because SOS sits in it. The chat's top bar is 85 high and 33 while somebody reads
  on; scrolling back, a new question, the other section or the tab bring it back.
- Pins are the numbered pictures the owner gave, on every map alike, 28 to 44 wide by how close the stops stand. Where they
  would cover each other they lean apart, then stand off with a line to their spot; stops on one spot open like a fan, and
  only what no longer fits shares a pin with "+2". What is over is grey. A stop without a number gets a pin with its icon.
- With Location off the dot stands where the phone was last, with a small clock, and the card says how long ago that was. The
  card about the accuracy goes after three seconds; "My location" or a tap on the dot brings it back.
- Photos in a place's card: the free one, then every photo this phone has loaded before. Only when there is none, one is asked
  from Google, and the others on "More photos". Google does not allow keeping its photos on our server, so what all
  travellers share are the free ones.

- What a story is worth: a model reads it once and answers five questions (does it go on, come back, is it over; is it tied to
  the spot; could a visitor meet it; what can one do; whom it concerns), and code draws the conclusion. The answer is kept with
  the event and asked for again when the story goes on. Three things no model can change: one theft is no pattern, the
  hours right after violence stay an area, and a scam asks for care at most.
- Measured with the real models (24 December, 151 invented stories in `Backend/test/worth_stories.json`, 57 of them worded like
  real headlines, written after the question to the models and labelled before any model saw them): the word lists alone 131
  right and 13 areas too many; Gemini 3.5 Flash-Lite 149 right, 3.1 Flash-Lite 148, neither one area too many. They are asked
  in this order; Gemma answered 20 of 94, or none, in the time given. Real news will be harder than invented stories.
- Two faults the first measurement showed, both in our own code: a field the model left out counted as "goes on, stay away",
  and a news item it skipped counted as unimportant for good. Now an answer is whole or none, and what was skipped is asked again.
- "Good to know" has a second kind, `note`, for what has no place to keep away from: a scam by phone, an illness going round,
  buses that leave from another stand. It is told for a week on Home (three at a time) and in the chat, and is in no map, score,
  route, notification or list of areas. An app that does not know it never gets it.
- What is over still teaches where the place is as it was: after a drowning the advice about the water stays, after a theft it
  does not. A story that was closed and is told on is judged again.
- The search service that found a page had counted as the paper that wrote it, so one report looked like two. Videos and posts
  now count for little. Paid-for searches go only to stories that may become an area.
- Papers file a robbery under theft or under violence: both count together, and the newest of them carries the area.

### R4

- One place works the state out: `server/intel/me/state.py`, afresh each time (about 20 ms) from the observations of 36 hours, the
  plan and the clock. There is no table of states and none of open claims: nothing half true can stay behind, and a changed
  rule holds for the running day. Claims are only written for stays and ways, before the positions go after 30 days.
- Observations are one plain table, encrypted and tied to the person, not split by month: the nightly job removes what is old.
- The outbox is native (`me/Outbox.kt`), because positions come while no Dart runs. A bad item is skipped, the rest is kept. A phone
  with a wrong clock is put right in whole minutes.
- Older days are settled when the phone sends something, at most once an hour: a person's hash cannot be turned back, so a
  nightly job could not load their plan.
- `POST /v2/me/said` takes answers and corrections alike. What they say counts before what the phone thinks. Pause is its own small
  table, so it survives "delete everything".
- The phone works out the same state in Dart. Compared on 1,840 invented moments: none differ. This was a scratch run; no app
  test was added, as the owner asked.
- Measured on invented days (they also guided the tuning, real ones will be harder): the state right 97.9 % of the time with usual
  positions, 95.7 % in battery saver; where it says 0.7 or more it was right 97 to 99 % of the time.
- The chat uses the state only when both the trip and the position are shared with it.
- One card about now: on a day of the trip the card "Your trip" on Home makes room for the state's card. The other cards keep their
  places, since each shows only when it matters; cards that change places by phase would be looked for in vain.
- The phone's own name of the town (`city_context.dart`) stays: it works without internet and for everybody without the switch.
- Alerts of the area follow the phone while the app is closed, for whoever has them on.
- A question has no number: it is its kind, its plan item and its day. It travels with the state, so Home, the trip and the
  notification always show the same one. "Are you travelling to X now?" is not asked, the state sees it. In the chat it stands on
  the empty chat only.
- "Off under 18" cannot be kept yet: the app does not know anybody's age. It needs the profile question of R7 before the switch is
  opened for everybody.
- Trains: the rules come from news reports of 2025 and 2026, no official page was found that a program may read. Sources
  disagree on the last chart and on what a waitlisted ticket gives back. `RAIL_RULES` corrects single values without a release.
- What comes back is said in steps ("until Friday 9:15, 75 percent"), not in rupees: the plan holds no fare before 5.6.
- A ticket number is looked up only when somebody taps for it: with RailRadar when the server has a key (at most 480 a month
  for all, 6 a day each), else with an SMS to 139 whose reply is pasted or shared. The number is never logged.
- `httpx` wrote whole addresses into the server's log; now only its warnings are written.

### R5

- Only done, skipped and missed are stored on an item. "Now" belongs to the clock and the state, "cancelled" stays the state of a
  ticket, and planned is no mark at all. Marks do not raise the plan's number, so an edit begun before a tap still fits.
- Undo of a mark sends what it was, with its times and who set it. Saarthi ticks only where the traveller said nothing: also a mark
  they took away stays away.
- Several trips are one living plan that is cut when it is read, not several documents. The chat, the alerts, the guides and
  older apps go on seeing what is on and all that is to come; nothing vanishes for somebody who adds a ticket for next month.
- A new trip begins after more than two days without anything, or when they set out from home again after having come back. With only a
  ticket there and one back they are away all the while: that is one trip. Home is where the first ticket starts, unless a bed or a
  sight is planned there.
- What has no day goes with the trip to its town, else with the one that is on, else with the next one. It stays when that one closes.
- A trip has the identity most of its items carry, so its name stays whatever is added, moved or removed.
- 12 hours after its last thing a trip leaves the plan, but only for an app that says it can show trips that are over
  (`GET /v2/trip?trips=true`). It is written down first and taken from the plan after it. The trip of a groupmate that is followed is only
  written down. There is no month with an old copy: nothing is thrown away.
- Nights and ways between two trips are no gaps any more: they are at home then.
- A fresh start did not empty the tables of R4 (observations, claims, pauses, questions). It does now, and a test compares its
  list and that of "Delete account" with every table that is about a person.

- The page is good from the plan alone. What Saarthi saw counts before the clock where it is at least 0.6 sure, and then the card shows
  how sure it is and how it knows.
- Until four in the morning the page still shows the evening's day. The day strip, "Tomorrow" and tonight's bed go by the same rule.
- The open question stands right under the card, not below tonight: it is about now.
- "All done" is said only when everything was ticked or skipped. Places whose time went by without a tick read "1 of 3 done", and their
  circles stay clear.
- A warning about something of today stands on its own line and nowhere else; only what is about later days or the whole trip comes under
  "Needs a look".
- "To do around" and "Must see here" became one strip of pictures without what is on the plan already.
- Edits, moves and removals of the page go through `TripChanges`, so each has Undo; the question "Remove from the trip?" is gone.
- No app tests were written for the page (owner's rule); it was drawn at 412 and 320 px, light and dark, text 1.0 and 1.6, and the card
  in thirteen situations.

- Rows of the page get no swipes: the tabs change by sideways swipes. "Move" is on the card of a place, holding a place opens the editor.
- One editor for the plans of the chat and the days of the trip. What is taken out of a day goes to "Any day": nothing is lost.
- New times for the rest of today: another order comes before leaving something out, and what they added themselves is left out last. The
  phone has new times at once, the server's (hours, real ways) take their place.
- That a day runs late is only said from ticks or from what Saarthi saw, and not after four hours without either. Such a day may end half
  an hour later than planned.
- Free days between the days of the trip are shown, with "Plan this day".
- One switch for all downloads (models, guides, pictures, updates, the background service): off from the start, also for somebody who had
  the old one on, which was only about models. An update the app cannot go on without never waits. The phone's Data Saver still counts for
  models.
- Tickets, Money and Memories stand in a slim row that scrolls away with the page; no bar more over the view.
- What a trip costs is kept apart from the plan (`trip_money`, encrypted, deleted with the trip and the account). Every change can be sent
  twice without harm, so it is entered without internet too. The plan's shared copy carries no prices.
- Who owes whom is worked out on the phone: exact for up to twelve people (the most circles that settle among themselves), checked once
  with 400 random groups. No app tests were kept (owner's rule).
- An expense keeps the names of those who shared it, so somebody who joins later does not pay for an earlier lunch.
- "Pay" opens a payment app with the UPI ID copied and does not hand it a payment link: apps are reported to refuse links to private
  accounts. Who gets money shows a code with the amount. Only a tap says that something was paid.
- The phone shows Money once the server has sent purses: an app that is newer than its server would lose what is entered.
- Pictures under Memories are the free ones of our guides only.

### R6

**6.1 Roads by zoom and day**
- The trip's ways come from the plan, not from the row of pins: the way to the station, the train, the hotel. A day begins where they slept.
  Nothing leads to a place without a day while others have one.
- Trains follow their railway: Google's public transport routes with trains only, asked for the same hour of the week as on the ticket.
  Its pages do not say whether these lines follow the tracks, so this has to be looked at on the server ("rail line:" in the log). Where
  nothing is known, and for flights, a gentle bow is drawn.
- Google allows its route points to be kept for 30 days: the phone kept them without end, now 29 days, as an encoded line. A road that could
  not be drawn is asked for again the next day; before, it stayed missing for good.
- Long roads are thinned by their bends (600 points at most) instead of every n-th point: 20 m off instead of 137 m in the worst case tried.
- One colour. The picked day (or today) is strong, the others stand back, done is grey. A colour for each day would compete with the
  colours of the risk zones.
- The numbers on the pins stay those of the whole trip on every day, and the pins stay as they are from far away (the owner's wish).
- "Order without times is the shortest one" is left to Arrange and to the question "Is that your order?": the map draws the trip's order,
  else its numbers and lines would say something else than the Trip page.
- Two ways on one road are drawn once, so nothing has to be shifted.

**6.2 One place card**
- One card (`place_card.dart`) for a tapped name, a held point, a search result, a place near here and a stop of the trip; a tapped place that is
  a stop opens as that stop. The two old cards are gone.
- What Google says (open, stars, price, phone, page) is asked for through our server and only shown: nothing of it is stored, neither on the
  server nor on the phone. The guide on the phone answers first, also without internet.
- Google's fields for this cost more than the others, so the server stops at 220 a day (7,000 a month are free in India). A place from "Find near
  here" is not asked for again, its list said it already.
- "Directions" on the card shows the way on our own map; there "Open in Google Maps" leads on, and Back returns to the card.
- "Fits today" counts the way there, what is planned with a time, closing time and 9 pm as the end of the day; only on days of the trip.
- Rooms open Booking.com's own search page with the place and the nights without a stay. The form of that address is not documented
  officially; the hotel's own page stands beside it. Nothing about the traveller goes along.
- Saved places live sealed with the account (`intel/saved.py`), work offline and are sent later. They are reached from the map's search and
  from "See all" after saving; the switch among the other layers comes with 6.4.
- No new test files (the owner's rule); the two pinned tests of the old cards now read the new one.

**6.3 My journey sheet**
- It draws the parts of the Trip page (today with its ticks, the days, tonight's stay), so both always say the same. On the map a place carries
  the head of its numbered pin instead of its sign.
- Low it shows only what is on now with its buttons; its height follows the size of the letters instead of a fixed 0.18.
- Moving the map lowers the sheet instead of closing it; a tap on the map or a pull below the lowest height closes it.
- Opening a day shows that day on the map. Kilometres appear once every road of the day is known.

**6.4 Show on map**
- The button that found places near here opens it now. Two halves instead of six groups under each other: "Near here" (28 kinds in four
  groups, the last four used on top) and "Trip and map" (my trip, safety and people, look). The sheet stays open, the map behind follows
  each tap, and the nearest one of what was asked for stands in a row that opens its card.
- Kinds the app did not know before come from the server's list: doctor, money exchange, tourist office, market, mobile shop, laundry, hostel,
  viewpoints, charging, parking, repair, luggage. Viewpoints and markets are new on the server too (Google has types for both).
- Photo spots are the viewpoints until the photo ideas (10.11) know better ones; the trip's own photos come with 10.4.
- Remembered per trip on the phone: the trip's layers, saved places, people, traffic, look. Hidden risk zones come back with the next start,
  and the button with the colours brings them back at once. Kinds near here are not searched again by themselves (each costs a request); they
  stand under "Used lately".
- People: who shares their live location with one of the groups, asked again every minute while they are shown.

**6.5 The way you are on**
- Not built, because Google keeps it for its own apps on its Android map: turn by turn, voice, new ways that come by themselves, a map that
  turns with the traveller. "Turns and voice in Google Maps" is on the bar. Google's Navigation kit is looked at again at its 1.0.
- What is ours: the ways compared by risk zone, how far they are on it, the zone ahead with its distance, arrival, "Done".
- "Are you travelling to X?" is not asked: Home and Trip have "Way to next" already, and each question costs one of four a day.
- Tried with made-up walks and an inaccurate position: 300 of 300 along the way without a false word, 300 of 300 wrong turns noticed
  (middle 78 m after the turn), 300 of 300 took another way that was offered and were followed there. Sitting 50 m beside it for ten minutes: 3 of 100
  are told they left it.
- By car the time counts the traffic, 1,100 requests a day (35,000 a month are free in India), after that without.

**6.6 Cell towers: taken back on 25 December**

- The first run on the server showed it: OpenCelliD's daily files hold no tower of India. There is no file for 404 or 405, the one of the whole
  world has none in it, and a copy of June 2024 (source.coop) has none either. Their API has them, rounded to about a kilometre.
- So the loading town by town is back (`cells/seed.py`, 900 of the 1,000 free requests a day). New: a tower a phone asks about and nobody
  knows is looked up at once (at most four while it waits, 250 a day), one that is not there is not asked about again for two weeks, and a
  phone's pack for an area is made anew once a day while towers come in, not once a month.
- What follows here was built for the files and is gone with them.

**6.6 Cell towers from country files**
- Not in MySQL, as planned, but in a file of their own (`storage/cells/india.db`), built aside and put in place at once: hundreds of thousands
  of rows would be written anew each week and be in every nightly backup. What is gone from the files is gone here, without deleting.
- Once a week instead of daily: phones keep a tile for 30 days. A file with less than half of the towers known before is refused.
- A position rounded to two decimals never claims to be better than 800 m. A tracking area has one middle for the whole country; before, each
  tile had its own and the last one read won. Towers five travellers' measurements placed go before the files.
- Tried against a stand-in with 500,000 towers: 6 s, 47 MB; a tile of a big town 440 kB. A refused, cut or tiny file leaves the old one, and no
  message holds the key. The real answer for India's files is only seen on the server.

### R7

**7.2 The same happening or another**
- The question goes to Google's small models, not to one of our own: neither the meaning model nor a small reranker on the laptop told close
  pairs apart better than the words. Measured on 120 invented pairs, 24 of them written after the question: words 67 right and 11 joined
  wrongly, 3.5 Flash-Lite 111 and 5, 3.1 Flash-Lite 104 and 4. Gemma did not answer.
- Asked from 0.15 to 0.88 instead of 0.4 to 0.7: two reports of one accident often share hardly a word, two thefts at one temple nearly all.
- Our news judge reads every story first (`small/news.py`). Switch `own_news`: for developers it only reads along, and the worker's
  log says how often it agrees with Google (`news judge:`); for everyone it decides what it is sure of, about nine in ten, and its
  reading of the others counts until Google has answered. Without its pack everything is as before.
- Three accidents at one bend in 90 days make it a place to be careful for 60 days; one crash does not.

**7.3 For whom, and the new card**
- Whom a story concerns only makes an alert louder or quieter (1.25 or 0.5). The area stays on the map and in the inbox for everybody, and
  no text ever says who somebody is. The profile is opened when an alert is about to go out, and kept nowhere.
- What matters only after dark is no area by day and is told when it begins. Before, one that was found at noon was never told.
- Somebody riding past gets no push for what lies beside the way at that moment; it waits in the inbox.

**7.4 Judged once more**
- Areas were drawn anew by the rules of the day all along, also in towns on hold. What was missing there: a model that reads the stories.
  Each town is read once whenever `worth.RULE` is raised.
- Developer > Risk works with the same function that draws the map (`zones.judged`), so it cannot say something else than the app shows. The
  marks are kept with the story. It showed at once that "near the school gate" was read as a private matter by the word lists; mended.
- GDELT's files come every 15 minutes, English and all other languages, about 11 MB together, and are read in half a second. Kept is what names
  an Indian town, for four days, in a file of its own. Until two days are together (and for the first look at a new town) the old question is
  asked, in a queue that keeps 5.2 s between two askers on all workers and rests for a minute after a refusal.
- No test was added for the queue (the owner's rule); tried by hand: nine at once came 0.4 s apart, and one after a refusal waited.

**7.5 Guides that fill up**

- `kb/first.py` writes level 1 without a model, `kb/medical.py` decides what a hospital is, `kb/official.py` finds the page of
  the ministry. The job `new_guides` looks every three minutes for a town in use that has nothing yet. Tried with the real
  sources: Ooty 26 s (26 sights told, 6 topics), Coonoor 69 s, Karjat 92 s, Hampi without the map service 12 s (39 sights,
  20 told, 7 topics, 16 official pages). Nearly all of the time is the map service.
- Ruling: official tourism pages are only linked. Incredible India's terms and Tamil Nadu's forbid copies and adaptations;
  other states' sites were not read one by one. If one gives its consent, its texts can be read like Wikivoyage's.
- Ruling: prices and phone numbers are left out of first texts, because those pages rarely say of when they are.
- Ruling: when the map service is down on all mirrors, a new town starts from Wikidata and Wikivoyage and asks the map
  again a few hours later. A town that already has places waits instead.
- Ruling: "ready" is 8 sections and 40 places, but a small town whose map was read whole is ready with what there is.
- Not tried yet: the look-up of hospitals with the real Google key (it is on the server only).

**7.6 Walks that talk by themselves**
- `kb/walks.py` finds up to three walks of three to eight sights in a guide, the shortest way past them (exact, no model): Ooty 7 sights in
  4 km and 3 in 750 m, Hampi 3 in 800 m. `kb/spots.py` asks the map what stands inside a sight and gives the stops of its tour their place:
  at Shaniwar Wada all five gates it names were found under the names a guide uses ("Delhi Gate" is "Delhi Darwaja").
- On the phone: `tour_follow.dart` decides when a story begins, `guide_voice.dart` lets the phone's own voice read it into a sound file first,
  so that it can be wound back, made faster and waits during a call, `guide_walk.dart` keeps the walk going in the pocket.
- Ruling: a park, a fort or a lake is reached at its edge, not at the pin in its middle; a sight without a known size a little earlier than
  25 m. A position that may be 50 m off begins nothing.
- Ruling: a story is never cut off by the next stop. Paused, nothing begins by itself. After 25 minutes without a step it rests.
- Ruling: away from the walk "Listen in order" is the first button; a tour whose stops the map does not know is told in order, as before.
- Ruling: the distance spoken ("about 400 metres to the south") is our own straight line between two positions. Google's times are not
  spoken, as its terms ask.
- Ruling: no committed tests, as the owner asked. The five cases of the plan were walked through in a temporary test with real sights of Ooty.
- Not tried yet: the sound files, a call and the pocket on a real phone.

### R8

**8.5 More kinds of travellers** (`intel/me/kinds.py`)

- Any crowd can be split into groups, so a kind is only what stands out more than everything found when the same likes are dealt out to the same
  people at random. Tried on invented people: three real groups among 300 and among 750 are found, two among 3,200 as well; in 300 and 900
  people without groups, and with one group of 12, nothing.
- It looks every week instead of every month; what was used or refused is not proposed again. Developer > "Kinds of travellers" says how many
  people there are so far.
- After a yes, somebody with 3 to 19 signs that point the same way starts from the kind, by the same shrinking share as from girl or boy. It is
  never given as a reason.

**8.1 to 8.4 Taste**

- 40 tastes and habits from -1 to 1 (`intel/me/taste.py`), read anew each time from what somebody did (`intel/me/likes.py`), so a sign loses half
  its weight in 120 days without a job. One encrypted row for each account; it goes with the account and is in the copy of one's data.
- Girl and boy start differently in taste as well, as the owner decided. I found no study that says which sights men and women in India like, so
  these steps are the smallest (at most 0.09 of 1). They count 30 % at first, 5 % from 20 own signs, and are never given as a reason.
- What a place is for: a small model says it once for each sight while the guide is written, with words as the second choice. On 245 sights marked
  by hand: words are right in 92 % of what they say and find 55 % of what is there, 3.5 Flash-Lite 75 and 75, 3.1 Flash-Lite 83 and 74. On the sights
  marked after the words were fixed: 93 and 46, 82 and 72, 78 and 74. 3.1 is asked first.
- Order for 1,500 invented people after 2, 4 and 8 liked places (1 is perfect, 0.5 is chance): tastes alone 0.68, 0.74, 0.76; likeness by meaning
  alone 0.69, 0.75, 0.79; both 0.72, 0.78, 0.81. Both are used.
- Diet and "nothing to climb" are rules; no tap changes them. "Wrong place" on a thumb says nothing about taste, "Not my kind" does.
- The phone keeps a copy and orders Explore and "Around" with the same sum, so that works without internet. A sign-out clears it.
- No question before learning starts (the owner's decision 4). The page says what is learned, pauses and deletes it. Under 18 nothing is learned.
- By the owner's rule on tests these were tried by hand: scripts against a real Postgres, drawings of the page in both looks, empty, offline and
  with large text.
- Found on the way: every message with a button ("Undo") stayed until it was swiped away. It goes after six seconds now, and stays with a screen
  reader.

### The conversation (asked for on 24 December 2026)

- "Ok" after "let's figure out dinner" did nothing: the word was always small talk, so nothing could be looked up, and nothing knew what
  Saarthi had offered. Now what an answer leaves open at its end is read from its words (`chat/thread.py`), and a yes is read as the
  request it stands for. A no is accepted once. A nod to nothing stays a nod.
- Saarthi may not announce what it does not do in the same answer. It may offer one thing as a question that a yes answers.
- The places on the cards are known in the answers after them, by number and by name, with their exact points for ways, fares, reminders
  and the trip.
- Word for word go all messages the summary does not hold yet (10 to 20), so none falls in between. The phone's list says what belongs to
  the talk (edited, asked again, answered offline), the server has the full words and the cards.
- A new chat knows how the last one ended, for 36 hours, and only goes back to it when the message does. A chat deleted on the phone is
  deleted on the server too.
- What they tell about themselves is added to what is known; only pace, budget and language replace. When the answering model did not keep
  it, a small model reads the message afterwards, only when it says something in the first person, and only their own words count. Nothing
  about health is kept that way, and nothing while learning is paused.
- A tool the model picks by itself waits for a fresh position like one the first look picked: dinner "near you" had been measured from
  where the phone had been 24 minutes before.
- The big card "NOW, In Pune" left Home: the place or the way stands in the safety card under the risk, and "Your trip" is back on days of
  the trip.

## Small things left for later

- More than one free photo of a sight, and photos on the trip's own list, can follow.
- `cache._from_before` and `kept.from_redis` bring over what stood in the one Redis before 3.3.10. They can go in spring 2027.

- "I will keep an eye on the weather" is not caught as a promise.
- The offline assistant's own claims are not checked.
- One crash told in two very different ways can stay two events until R7.
- "@saarthi" in groups still uses the old router.
- For R7: Google News can carry a wrong article date; many headlines do not concern travellers.
- For 5.1: a plan under way goes by the clock; now that visits are known, what they really saw should count.
- Trains: live running and platforms from RailRadar on the journey card. Its free plan is described as for non-commercial use.

## Teaching our own models: how it is meant (Task 2.14)

`training/measure.py` already gives today's numbers; nothing that is worse goes in. On 23 December: what a message asks
94.4 % of 179 (99.3 % where it is sure, 82 % of messages), kind of place 90 %, guide search 84 % first and 89 % among
three, checker 9 of 10 planted mistakes without a false alarm. Weak: ideas asked in few words, "we missed it" said in
Hindi and Tamil, loneliness taken for trouble.

**Second round, evening of 23 December.** Both small models read a message together with the deciding parts on the server;
their chances are averaged. Right on the hand-labelled first messages (179), the harder ones (124) and the follow-ups (62):

| | first | harder | follow-up | plain danger seen, of 19 (false, of 36) |
|---|---|---|---|---|
| deciding parts alone (they never see what was said before) | 94.4 % | 79.8 % | 66.1 % | |
| mmBERT-small, first round | 93.9 % | 90.3 % | 90.3 % | 7 at 0.5, 6 at 0.95 |
| MuRIL, first round | 94.4 % | 89.5 % | 88.7 % | 8 at 0.5, 0 at 0.95 |
| mmBERT-small, with cries for help | 92.7 % | 94.4 % | 90.3 % | 16 at 0.5, 16 at 0.95 (1, 0) |
| MuRIL, with cries for help | 92.7 % | 90.3 % | 88.7 % | 18 at 0.5, 16 at 0.95 (2, 1) |
| both new ones and the deciding parts | 96.1 % | 93.5 % | 93.5 % | |

Today the server uses the deciding parts where they are sure and asks Google's free model about the rest. Where all three
together are sure (0.8 and more: 82, 60 and 50 % of the messages) every one was right. (The message of
`060d9ab` says 17 of 19 for MuRIL at the strict level; it is 16.) Still weak: being alone or lonely is taken for danger.

**Computer:** Windows laptop, RTX 4050 with 6 GB, 16 GB memory, 50 GB free. Own environment in `training/out/env` (git
ignores `training/out`). Versions on 23 December: torch 2.16 with CUDA 13.2 or 13.4 (`download.pytorch.org/whl/cu132`),
transformers 5.27, tokenizers 1.0, onnx 1.24, onnxscript 0.7, onnxruntime 1.32, pyarrow 27. Everything in Python, no
shell scripts, so it runs on Windows as well.

**One teacher for Reader, Checker and news judge** (`teach.py`): an encoder with several small outputs. An example may
know only some of them; what it does not know is left out of the loss, so public sets help where they can.

| Reader output | Labels |
|---|---|
| asks (one) | fact, idea, near, way, plan, trip, app, do, safety, trouble, chat, other, follow |
| length (one) | line, short, normal, detailed, plan |
| looks up (any) | guide, near, trip, weather, news, safety |
| kind (one) | the 26 kinds of `near.py`, other, none |
| flags (any) | hard, danger (a second net behind the emergency words) |
| feels (any) | tired, hungry, bored, afraid, ill, lonely, lost, angry, happy |
| said (any) | arrived, left, missed, late, finished, booked, cancelled, changed (for R4) |
| likes (any) | likes, dislikes, rule such as "I am vegetarian" (for R8) |
| marks in the text | town, place, when, vehicle, who, amount |

- **Base models to compare:** `jhu-clsp/mmBERT-small` (MIT, 140M, first choice: small enough for the phone), `mmBERT-base`,
  `google/muril-base-cased` (Apache-2.0, knows Indian languages in Latin letters), the text part of EmbeddingGemma 2.
- **Teaching data:** the sentences in `Backend/server/intel/small/examples`; sentences from patterns with the 1,500 towns
  (marks come for free); `mteb/amazon_massive_intent` (CC BY 4.0: en, hi, bn, kn, ml, ta, te, ur) and `clinc/clinc_oos` (CC
  BY 3.0), only labels that mean the same as ours; sentences written on the laptop by Gemma 4 E4B (Apache-2.0,
  `unsloth/gemma-4-E4B-it-GGUF`, Q4_K_M) through llama.cpp's server with a JSON schema and thinking off, for every heading,
  13 languages, different people and ways of writing (short, with typos, spoken, angry). A second pass reads each
  sentence without its label; only those where both agree stay. The writer first sits our own test: a language in which
  it reads fewer than nine in ten right is left out.
- **Never taught:** the hand-labelled messages, and every sentence too close to one of them (shared letter groups above
  0.6).
- **Tests:** the hand-labelled messages, to grow to 500; MASSIVE and CLINC test parts; written sentences judged by a second
  model. Reported per language and per label, with how true the certainty is.
- **Checker:** starts from `Tamarillo/groundedness-guard-small` (Apache-2.0, mmBERT-small inside); taught with RAGTruth
  (MIT), PsiloQA (CC BY 4.0, 14 languages) and our own facts with planted mistakes in 13 languages: another place's
  price, an hour off, am for pm, another weekday, platform, coach, shop name, open for closed. Tests:
  `training/tests/planted.json`, to grow to 300, and the 59 real answers in `training/tests/answers.jsonl` for false alarms.
- **Small for the phone:** keep only the word pieces of Indian languages and English (the vocabulary is most of the size),
  then 8 bit.
- **News judge** (`training/news.py`): 91 descriptions of news with their labels, 8,400 stories written by Gemma 4 E4B, 6,500 kept by the
  second reading, taught to mmBERT-base (MIT). `news.py exam <name>` measures on the server's 151 stories, `--new` on
  `training/tests/news.txt`, which nobody may tune with. **Eyes** were not needed (design 23.6).
- **Making them small:** `pack.py` tries the word table alone, blocks of 8 and of 4 bits and the usual way, and keeps the smallest one
  that answers as before.

## Working on another computer

The scratch files of the cloud session do not move. What was worth keeping is here: `training/measure.py` and its tests,
`training/towns` (how the table of towns was made), `Frontend/tourist_safety/tool/shots` (pictures without a phone).

1. Check out the branch named in the table above.
2. App: `cd Frontend/tourist_safety && flutter pub get && flutter analyze lib test && flutter test`. Pictures of any screen
   without a phone: `python tool/shots/run.py tool/shots/example_chat.dart`, results in `build/shots`.
3. Server: `cd Backend`, `docker compose up -d --build db redis postgres ganache backend`, then the tests as in `CLAUDE.md`.
4. Teaching our own models: the section above; `python training/measure.py` for today's numbers.
