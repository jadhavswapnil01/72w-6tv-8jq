# Saarthi knows your journey: research and design

Date: 2026-12-22. Status: **being built since 23 December 2026**, in the order of section 1.
Branch: `saarthi-3.2`.
Steps, tests and order of work: `docs/superpowers/plans/2026-12-22-saarthi-knows-your-journey.md`.

This file covers every point of the request of 22 December. Each part says what was asked, what the code does now,
what is possible today (with links in section 26), the ways considered, and the design chosen.

Contents

1. Read this first
2. Faults found, with their causes
3. One idea behind everything: the traveller's state
4. The understanding engine
5. Questions at the right moment
6. Trains, waitlists and "what works now"
7. The Trip page
8. Saarthi's answers
9. Near me
10. Exact position ("Use GPS")
11. The map
12. Directions that follow you
13. Risk zones worth showing
14. City guides
15. Best trip plans
16. Two preference profiles
17. Feedback on everything smart
18. Flex: pictures, videos and the trip book
19. Photo ideas for every stop
20. Chat screen details
21. Developer section and scheduled jobs
22. Databases: the right store for each kind of data
23. Models: which one does what
24. Privacy and India's data law
25. Costs
26. Sources
27. What cannot be promised
28. Plugins and skills for the work
29. What is needed from your side
30. Decisions waiting for you

---

## 1. Read this first

**The main finding.** The small faults (scanner, dot, icon, gaps) each have their own cause, listed in section 2. The
bigger ones share one root: each part of the app keeps its own small idea of the traveller. Home has one position, the map another, the chat a city name saved hours ago, the trip a ticket as it was
on the day it was imported. Nobody joins them, nobody notices when time passes, and nobody asks. So the plan is not
"more AI everywhere": it is **one shared, dated, explained record of where the traveller is and what is happening**,
and every screen, question and answer reads from it.

**Ten releases, each useful alone and safe to merge**

| Release | What you get | App version |
|---|---|---|
| R1 Repairs | Every fault you reported, fixed | 3.1 |
| R2 Answers you can trust | Right length, best model for the question, no false "done", real nearest places | 3.2 |
| R3 Foundations | Thumbs up/down everywhere, developer section, jobs with controls, safer storage | 3.3 |
| R4 Saarthi understands | State engine, questions with buttons, trains, charts and waitlists | 3.4 |
| R5 New Trip page | Now, today, tonight, coming up, earlier; tick, skip, move | 3.5 |
| R6 New map and live directions | Thin dashed roads, tappable places, day by day, rerouting | 3.6 |
| R7 Risk zones worth showing | Only real, dated, relevant ones; guides that fill up | 3.7 |
| R8 Saarthi knows your taste | The two profiles, used through the app | 3.8 |
| R9 Best trip plans | Ready plans per city with prices, contacts, versions | 3.9 |
| R10 Flex | Stories, posts, videos, map film, trip book, photo ideas | 4.0 |

**What makes this app different from the five you sent** (and from Google's Ask Maps, in India since March 2026 with
Hindi, live transit and Gmail since August): it works without internet, it is with you in trouble (SOS, check-in,
group over Bluetooth), it knows Indian trains, it asks before it changes anything, it gives you the phone number of
the person who can arrange the day, and it turns the trip into something you want to post.

**What we take from the apps you sent**

| App | Taken over, in our way | Where |
|---|---|---|
| Stippl | Map with numbered days and a sheet below; day chips with weather; nights per town with minus and plus; hold to move; paste a link or photo to add | Trip page, map |
| Wanderlog | Time and distance between stops; shortest order with Undo; tickets in one row with counts; places often named on the web | Trip page, best plans |
| Honge | Next actions from gaps in the plan; "why this plan"; budget with who owes whom | Questions, best plans, Money |
| VoiceMap | Stories that start by themselves at the spot, "Up next, 55 m", 15 second skips, works offline | Guide walks |
| Tripadvisor | Saved places on the map; rating, price level, call and website on each place | Place card, saved list |

Not taken: live hotel prices (they need a contract with a booking company) and a public review section.

---

## 2. Faults found, with their causes

"Proved" means read in the code or measured. "Likely" means not yet seen on a phone.

| You reported | Cause | Proof | Fix |
|---|---|---|---|
| "Will remind you", but nothing on the Reminders page | The reply claimed it; no reminder action ran. Nothing compares the words with what was done | Proved | Section 8, claim check |
| Nearer medical shops were missing | Near me reads only our own OpenStreetMap table, never Google; no cafe, hotel or shop kinds; the position is cut to 3 decimals and distances to 0.1 km | Proved | Section 9 |
| Scanner says the link is invalid | Both "Scan or join" buttons open the join page without a code; the scanner screen still exists but nothing opens it. **This came in with my change that moved Groups into Messages** | Proved | R1 |
| "No city guide on this phone" | Several causes together: the guides on the server are nearly empty, the builder keeps working on a village without data, the closed-app download fetches the old format that the list ignores, one badly typed value throws away a whole guide, and every failure is silent | Proved on server and in code; which one hit your phone is not | Section 14 |
| The dot stays on Saarthi | Only "new chat" clears it; opening the answer does not | Proved | R1 |
| Use GPS is not exact | One reading is taken, the first one wins; then the next change of cell tower replaces it with the rough estimate. Exact positions taken on the map never reach Home or Saarthi | Proved | Section 10 |
| Two badges for one fact on the map | "approx. · cell towers" bottom left and "Battery saver" top left are separate widgets | Proved | One pill |
| My journey card does not close | It closes only when bare map is tapped; a tap on a place name is a different event that nobody listens to | Proved | R1 |
| Trip icon jumps right | The filled icon uses the character U+0594, a Hebrew accent. Fonts give accents no width, so it is drawn half an icon to the right (measured: width 0 instead of 1024). The filled tick (U+0610) has the same fault in six places | Proved | Both drawn from their left edge, and a test for all icons |
| Sources stack too far away | The box is 60 high but needs 54, plus 8 below it, plus the bubble's own margin | Proved | 54 high, 2 below |
| Chat shows between header and switch | Bar and switch are two floating pieces with a clear strip between and around them | Proved | One block |
| Saarthi assumed the wrong town | The last estimate or a saved town name is sent as "the traveller is in X" without its age | Proved | Sections 4, 8 |
| Same cards under most answers | The best guide match always adds a card, asked for or not | Proved | Section 8 |
| Risk zones from unrelated stories | Two stories of the same kind within 1.5 km are always joined, and each newspaper then counts as a further confirmation | Proved | Section 13 |
| Waitlisted ticket never followed up | The status is what the ticket said on import day; nothing knows about charts | Proved | Section 6 |
| Nothing changes after a journey ends | Items have no "done" at all, and the late check looks only at timed visits | Proved | Sections 4, 7 |

Found on the way, not reported: three scheduled jobs go to queues that no worker reads, so they never run; the store
that keeps questions, import jobs and live positions may delete them when its memory is full. (An earlier version said
backups are not made every night. That was wrong: the server's start-up script makes one nightly at 02:17 UTC and copies
it to its own storage bucket.)

---

## 3. One idea behind everything: the traveller's state

```
 what happens                 what it means              what everyone uses
+----------------------+     +--------------------+     +------------------------------+
| position, movement   |     | small readers turn |     |  STATE  (about 2 KB)         |
| tickets, trip edits  | --> | each piece into    | --> |  where, doing what, since    |
| chat, answers        |     | dated claims with  |     |  when, how sure, why,        |
| reminders, photos    |     | a source and a     |     |  what is next, what is open  |
| time passing         |     | certainty          |     +------------------------------+
+----------------------+     +--------------------+       |     |      |      |     |
        ^                                                Trip  Map  Saarthi Home  Alerts
        |  one tap: "Not right"  /  answers to questions   (same facts on every screen)
        +----------------------------------------------------------------------------+
```

**Ways considered**

| Way | Good | Bad | |
|---|---|---|---|
| A. Give the whole history to a large model each time | Little to build | Slow, costly, forgets, cannot work offline, cannot say why, different answer each time | No |
| B. **One dated record; small readers and rules decide; language models only read and write language** | Fast, cheap, works offline, explains itself, each part can be changed alone | More to design now | **Yes** |
| C. A ready memory product (Zep, Mem0) | Good ideas about facts with validity dates | Built for chats, not positions and tickets; another server; makers' benchmark numbers contradict each other; not offline | Take the idea only |

---

## 4. The understanding engine

**Asked:** interpret chats, tickets, positions, speed and sequences of events; know position, next place, vehicle;
fill missing times; remember it, very detailed on the server and what is needed on the phone; easy to extend; not
only language models.

### 4.1 Three layers

1. **Observations**: everything that says something, added and never edited. Each has: when it was true, when we
   learned it, source, accuracy. Sources: exact GPS, cell estimate, movement (Android's own detector, already in the
   app), arrival at a place, ticket, trip edit, chat, answer to a question, reminder fired, photo time and place (only
   if allowed), and time itself.
2. **Claims**: a reader turns observations into statements with a start, an end, a certainty and the observations
   behind them ("at Lake House since 20:40, 0.86, because the phone has been still there for 50 minutes and it is on
   your plan"). New claims never delete old ones; they end them. So "where was I on Tuesday" always has an answer.
3. **State**: one small summary, recomputed when something changes and every few minutes during a journey.

### 4.2 The readers (each one a small file; a new one can be added without touching the others)

| Reader | Uses | Method (not a language model unless said) |
|---|---|---|
| Movement | speed, activity, distance from railway and road lines | A small state model over time (still, walking, two-wheeler, car, bus, train). Train against bus is settled by the railway line and the ticket, the known weak spot of speed alone |
| Stays | positions | Distance and time rule: at least 10 minutes within 80 to 150 m, wider for rough positions |
| Place | a stay plus the plan, nearby places, opening hours, time of day | Points for each candidate, turned into probabilities; under 0.6 it stays "near X" |
| Night | stays after 21:00 | Still for 45 minutes at one spot, or the booked hotel is there |
| Ticket | tickets, chart times, timetable | Rules |
| Plan | trip items and the clock | Rules: what should be happening now |
| Talk | chat sentences | A small language model with a fixed form ("reached", "leaving", "trip is over", "staying with a friend"); offline: a phrase list |
| Answers | taps on question buttons | Direct, strongest |

### 4.3 How certain, and for how long

Certainty falls with age, at a speed that depends on the source and on movement.

| Source | Start | Halves after |
|---|---|---|
| You said it, or tapped it | 0.98 | 12 h for a town, 2 h for a place |
| Exact GPS (50 m or better) | 0.99 | 3 h while still, 15 min while moving |
| Arrival event at a place | 0.90 | until the leaving event |
| Ticket, between departure and arrival | 0.80 | at arrival, then 6 h for the destination |
| Trip plan alone | 0.50 | end of the item |
| Cell towers | 0.60 (0.85 for the town) | 1 h |
| A saved town name | 0 | never used as "you are in"; only "last seen in" |

If two strong claims disagree, the newer wins; if they are close, Saarthi asks (section 5).

### 4.4 The state

`phase` is one of: before trip, going to station, waiting to board, on a journey, arriving, exploring the town, at a
place, resting for the night, trip over, at home. Next to it: town, place, position with age and accuracy, mode and
speed, current leg with progress and arrival time, tonight's stay, next item with "leave by", today's done, left and
missed items, open questions, overall certainty, and **reasons in plain words**.

"How Saarthi knows" (a small link wherever the state is shown) lists the reasons with times, and "Not right" lets the
traveller correct it. A correction is an observation like any other, so nothing is overruled secretly.

### 4.5 Filling what is missing

- A visit with no time: the arrival and leaving times are written as **actual** times by themselves, with Undo.
- A plan time that is missing is offered, not written: "You usually start at 9:30. Botanical garden at 10?"
- "We are leaving in half an hour" moves the next item; "train is at 4" fills the leg's time if the ticket is absent.

### 4.6 Server and phone

| | Server | Phone |
|---|---|---|
| Observations | All, by month; raw positions 30 days, the rest 90 days | Waiting ones, until sent |
| Claims | All, until deleted by the traveller | This trip and the last 14 days |
| State | Current, plus one per change | Current; **the phone recomputes it itself without internet** from its position, the plan and the clock |
| Taste profile | Full | Summary for sorting and offline answers |
| Reasons | Full chain | Top three |

### 4.7 Built to change

Readers register themselves; the state has a version; recorded days can be replayed after any change to see what
would have been different. The first recorded days are invented ones that copy the situations in your screenshots:
ticket waitlisted then the journey day passes; old town name against a fresh position; "the trip is over"; phone off
during the train; two people swapping plans.

---

## 5. Questions at the right moment

**Asked:** after 1 pm or 6 pm ask where they stay, at 9 or 10 pm "is this the place", with common answers as buttons.

Research: people accept interruptions more at natural breaks (arriving, a stop, end of a ride) and less after recent
interruptions; badly timed help is ignored. So the question is chosen by **value minus disturbance**, not by a timer
alone.

| Question | When | Answers |
|---|---|---|
| Where are you staying tonight? | 13:00, only if unknown; again 18:00 | Pick on map · Show good stays · With family or friends · Not decided |
| Is this where you are staying tonight? | 21:30, still for 45 min | Yes · It's elsewhere · Still out · Travelling tonight |
| Are you travelling to X now? | Moving towards the next stop at vehicle speed | Yes, guide me · Just roaming |
| Did your ticket confirm? | 10 min after the chart | Confirmed · RAC · Still waiting · Check for me |
| Reached X? | 45 min after arrival time with no position | Yes · Running late · I didn't take it |
| Did you go to X? | Leaving the area, item not ticked | Yes · Skipped · Later today |
| Is the trip over? | Back home, or last item passed 12 h ago | Yes · Still travelling |
| What time is X? | Item without time, evening before | Suggested times · Any time |

Rules: one open question at a time; at most four a day and one after 22:00; none while driving, during SOS or in quiet
hours; never when the answer is already 0.8 certain; ignored twice means that kind rests for the trip. The same
question appears in the notification, on Home, on the Trip page and in the chat, and disappears everywhere once
answered. Every answer changes the plan with Undo.

---

## 6. Trains, waitlists and "what works now"

**What is true today** (sources in section 26)

- First chart: trains leaving 05:01 to 14:00 by 20:00 the evening before; all others at least 10 hours before
  (circular of December 2025). Final chart about 30 minutes before.
- A fully waitlisted e-ticket is cancelled by itself after the chart; the money comes back minus ₹60 a person (plus
  GST in AC); it does not allow boarding. If only some passengers are confirmed it is not cancelled.
- Refunds since April 2026: more than 72 h flat charge, 72 to 24 h 25 %, 24 to 8 h 50 %, under 8 h nothing.
- Empty seats can be booked until 15 minutes before departure (since July 2026). Boarding station can be changed until
  30 minutes before. Vikalp must be chosen before the chart.
- There is **no official public service for ticket status**. RailOne shows it (and predicts waitlists, by the
  government's figures 94 % right). SMS `PNR <number>` to 139 works without internet. RailRadar, a private service,
  offers live running, delays, trains between stations and PNR ("not authoritative"): free for 500 calls a month,
  ₹999 a month for 30,000.

**Design**

1. Every train leg knows its two chart times. The rules sit in a server setting, because they changed twice in a year.
2. *Before the chart*: "Waitlist 12. Chart by 8 pm tomorrow." With low chances, alternatives are prepared quietly.
3. *At the chart*: if a data service is switched on, Saarthi checks. If not, it asks with four buttons; "Check for me"
   opens RailOne, or a ready SMS to 139 whose reply can be shared into Saarthi, or reads a screenshot.
4. *Not confirmed*: one card in plain words (ticket cancelled by itself, refund amount, do not board) and **options
   that work now**, each with time, price and a button:

| Option | Shown when |
|---|---|
| Other trains today with seats after the chart | More than 15 min to departure |
| Tatkal tomorrow | The day can move |
| Bus, same evening | Up to about 700 km; opens the booking site filled in |
| Shared or private cab | Up to about 300 km |
| Flight | From about 500 km |
| Stay one more night | Tomorrow's plan allows; moves the plan with a preview |

5. *On the way*: "leave by" from live traffic; then progress on the train from the timetable and the phone's own
   position; "wake me before my station".
6. *After arrival*: the leg ticks itself off with the real time ("Arrived 7:40, 35 min late"). Without any position it
   asks once. The plan then moves on: next is the stay, then the first visit.

The same steps serve buses and flights, without charts.

---

## 7. The Trip page

**Asked:** complete redesign; reads the way a person reads; changes with time and date; what is happening now first,
previous below; mark as done; easy to manage.

**What is wrong today:** dates, towns, four number tiles, warnings, and then every day from the first one. On day
four, three finished days stand before today. Nothing can be ticked off.

Learned from the apps you sent and from Flighty (Apple design award): one line per thing like an airport board, the
key fact in front, the rest on tap; the page must feel "boringly obvious".

```
+------------------------------------------+
| Hills in December            Day 3 of 5  |   title, progress; menu: edit, share, people
| o-----o-----*- - - o- - - o              |   days: done, today, coming
+------------------------------------------+
| NOW                                      |
| Botanical Garden            since 10:20  |   one card, changes with the state
| Leave by 11:45 for lunch   [Directions]  |
| [Done]  [Stay longer]        How we know |
+------------------------------------------+
| TODAY                              4 left |
| ( ) 12:15  Lunch, Main Bazaar   9 min    |   tap circle: done. Swipe: skip, move
|     - - - 14 min by cab - - -            |
| ( ) 14:00  Doddabetta Peak   clear sky   |
| ( ) 16:30  Tea factory      open till 6  |
| Tonight    Lake House, booked            |   or "Not decided yet: Pick"
+------------------------------------------+
| Did you go to the Rose Garden?           |   the one open question, if any
| [Yes]  [Skipped]  [Later today]          |
+------------------------------------------+
| COMING UP                                |
| Sat 26   Pykara, 3 places            >   |   one line per day
| Sun 27   Train home  Waitlist 12     >   |
+------------------------------------------+
| EARLIER                                  |
| Yesterday   5 done, 1 skipped, 14 photos>|   closed; real times inside
+------------------------------------------+
|  Plan     Tickets     Money     Memories |
```

**The Now card has a face for each phase**

| Phase | What it says first |
|---|---|
| Before the trip | Days to go, what is missing (ticket waiting, no stay on the 26th) |
| Going to the station | Leave by, platform if known, chart result |
| On a train, bus, flight, car | Where you are on the way, arrival, next stop, wake me |
| Arriving | How to get to the stay, usual fare |
| In town, nothing planned now | Two good things nearby that fit the time left |
| At a place | Highlights, how long people stay, photo idea, next |
| Evening | Tonight's stay, first thing tomorrow |
| Trip over | "5 days, 312 km, 14 places": make a story, see memories, plan again |

**Managing it.** Tick, skip, move to another day, change time, all from the list; hold to reorder; one Undo bar for
everything; "Replan the rest of today" when late. Ticks by Saarthi say so and can be undone.

**Several trips.** Today there is one endless plan. Trips become separate: current, coming, earlier. A trip closes
itself 12 hours after its last item or when you say so, and stays readable. The stored plan is split by gaps of more
than two days; old app versions keep seeing the current trip.

**Tickets**: all tickets with chart state. **Money**: budget, spent, who owes whom; UPI apps no longer allow asking a
friend for money, so settling shows the amount and opens the payment app. **Memories**: earlier days and Flex.

---

## 8. Saarthi's answers

**Asked:** good answers; the backend decides how detailed; the best models; buttons to share a ticket or add it
directly.

**Why they are weak today:** one fixed instruction ("two to five sentences"), the smallest free models first (they
were overloaded 47 times in one day), thinking switched off, and a context of one town name and five stops.

**Ways considered:** one strong model for everything (best quality, about four times the cost, slower for "ok"); small
models with longer instructions (what we have; the ceiling is low); **a quick first look that chooses length, tools
and model** (chosen; one study reports 40 to 85 % lower cost while keeping 96 % or more of the quality).

**Step 1, first look** (aim: under half a second): intent, what it needs (place, time, trip, live news), how long the answer should
be, whether something must be asked first, how sure. Lengths: *line*, *short*, *normal*, *detailed*, *plan*. On the
move or in danger it is shorter; "why", "explain" and "plan" longer. "Shorter" and "More" under the answer correct it
and teach the profile.

**Step 2, right model**

| Lane | For | First choice | If busy |
|---|---|---|---|
| Quick | Greetings, one fact, near me, app help | Gemini 3.5 Flash-Lite | Gemini 3.1 Flash-Lite |
| Smart | Most questions, trip changes, tickets | Gemini 3.8 Flash or 4 Hydrogen, decided by our own test | Flash-Lite |
| Best | Day plans, "what now" when a train is lost, unclear cases | Gemini 4 Neon | Smart lane |
| Offline | No internet | The phone's model with the phone's state | Fixed answers |

The free tier allows only about 20 Flash calls a day, and Google may use free-tier text to improve its products. Good
answers therefore need the paid lane with a monthly limit (section 25). The free Gemma models keep doing the
background reading of public text (news, guides).

**Step 3, facts first.** The state from section 4 with ages ("position 4 minutes old, 15 m"), today's items, taste
summary, what the screen shows. Never a town without its age.

**Step 4, claim check.** After writing, every sentence that says something was done ("I've set a reminder", "added",
"shared", "booked") is compared with what really ran. Not run and harmless (a reminder in your own list): it is done
now, with Undo. Not run and not harmless: the sentence is rewritten as an offer with a button. A study of
2026 found that over half of otherwise good assistant runs contain an action that was claimed but not done, or done
but not told, so this check is code, not a request to the model.

**Step 5, cards that belong.** A card must answer the question; the same card is not shown again within ten messages;
at most three.

**Asking with buttons.** A tool lets Saarthi show choices: "Share the ticket · Add it directly · Type the details".
Tapping does the thing.

**How we know it is better:** 60 questions from real use (names and places changed), judged by you and by a second
model on: right, right length, uses my situation, no false claim. A new model or instruction goes live only if it
wins. Thumbs down cases join the set.

---

## 9. Near me

**Asked:** the really nearest places, for every near-me feature.

**Choices:** our own table only (today; gaps), Google only (best data in India, not storable, needs internet), **both**.

- Fresh exact position first (at most 60 s old, 50 m), not rounded.
- Google Places Nearby Search sorted by distance: 500 m, then 1.5 km, then 5 km until there are at least five. Names,
  type and position are free up to 35,000 searches a month. Kinds where "open now" decides (medical shop, food) ask
  for hours too (7,000 a month free, with a daily limit). Phone, rating and photos load when a place is tapped.
- Our own places fill toilets, water, ATMs and, offline, everything. Same place twice is joined by name and distance.
- Real walking time for the first five. "180 m, 3 min walk", never "0.2 km".
- 24 kinds instead of 9: medical shop, hospital with emergency, clinic, police, ATM, toilets, water, petrol, EV
  charging, cafe, restaurant, vegetarian food, tea stall, bakery, supermarket, mobile shop, hotel, hostel, luggage
  storage, laundry, bus stop, auto stand, station, sights.
- One service used by chat, map, Home, SOS and Trip. "Medical shop near me" no longer sends health data.

---

## 10. Exact position ("Use GPS")

- Pressing it listens for up to 20 s and shows the circle shrinking ("35 m, getting better"); it stops at 15 m or when
  it no longer improves, and keeps the best reading, not the first.
- **One rule for replacing a position**: the uncertainty of the old one grows with time and movement (still 0.1 m/s,
  walking 1.5, vehicle 15). A new one replaces it only if it is more certain *now*. So a tower change can no longer
  destroy an exact fix, and an old fix cannot stay for ever.
- One keeper of the position for Home, map, chat, zones and notifications.
- One pill on the map: "Exact, 12 m" or "About 800 m, cell towers"; a small battery sign when saving. Tap for details
  and Use GPS.
- If only approximate location is allowed, the app explains it and asks for exact. (Android 17's own location button
  exists, but its library is still a first test version.)
- Cell tower data: the server uses 8 to 10 times OpenCelliD's standard daily allowance (1,000 credits) because it asks
  area by area. Whole-country files were to replace that, but they hold no tower of India (seen on
  25 December), so it stays area by area, and a tower a phone asks about is looked up at once.

---

## 11. The map

**Roads.** Width one third of today (3 instead of 9), dashed, rounded, no white border, in the colour of the day;
today strong, other days faint, done legs grey. Lines end at the pin, not under it.

| Zoomed | Shown |
|---|---|
| Whole trip | Towns with day numbers; one simple line between towns; no small roads |
| Town | Today's stops and roads; other days as faint dots |
| Street | Names, walking parts dotted, entrances |

Roads used twice are drawn once; two legs side by side are shifted; trains follow the railway line, flights are an
arc, short hops are walks. The order comes from time, then from the nearest sensible order. A strip of days at the
bottom ("All, Thu 24, Fri 25, Sat 26") picks what is shown.

**Tapping any place.** The map package already in the app can report taps on Google's own place names since October
(it returns the place's id). One place card for everything: photo, type, open now, price level, rating, distance and
time from you, best time of day, phone, website; then what only Saarthi knows: guide highlights, usual time spent,
risk note, photo idea, whether it fits today. Buttons: Directions, Add to trip, Remind me here, Ask, Call, Save. A
trip stop shows the same card with its trip part on top (time, tickets, Done). Google's names and photos are shown
live and not stored, as its rules require.

**My journey card.** A sheet with three heights: *small* (now, next, minutes), *half* (today's list with ticks,
weather, tonight's stay), *full* (all days, distances, money). It closes on any tap outside, on a place name, or by
pulling down.

**Show on map.** Groups with counts: My trip (stops, roads, done, photos) · Help (hospital, medical shop, police,
toilets, ATM, water, petrol, charging) · Explore (sights, viewpoints, food, cafes, stays, markets, photo spots) ·
Safety (zones now, tonight) · People (group) · Look (traffic, satellite, hills).

---

## 12. Directions that follow you

**Choices**

| Way | Verdict |
|---|---|
| Google's Navigation kit for Flutter | Real turn by turn, free reroutes, 7,000 destinations a month free. But "beta until 1.0", its makers advise against using it with the map package we have, own terms screen, no walking routes by token. Look again at 1.0 |
| **The way on our map, with what only we know** | Safest and fastest way, how much is left, the risk zone ahead, arrival; walking and car; 70,000 plain and 35,000 traffic routes free a month. **Chosen** |
| Hand over to Google Maps | One button for turns and voice. Part of the design, not an extra: [Google's terms](https://cloud.google.com/maps-platform/terms) (3.2.3) keep turn by turn on its Android map, and its times read aloud, for its own apps |

The phone compares each position with the way: outside 35 m (or twice the accuracy) for three readings in a row, or 15 seconds, while
they move, means another road was taken. If it is one of the ways offered, that one is taken over at once; otherwise the bar says "Off
this way" and a tap brings a new one from there. Without internet the last way stays.

Nobody is asked whether they travel: "Way to next" stands on Home and Trip, and "Start" begins it. Strolling beside the way for five
minutes, or fifteen minutes in one place, pauses it; the position is only read while the map shows.

---

## 13. Risk zones worth showing

**Asked:** check the date, the kind, whether it deserves a zone, and whether it matters to a traveller and to me.

Five tests; a story must pass all to become a zone.

1. **Did something happen, or is there a proven pattern?** Opinion, court news, politics and general statistics fail.
2. **Is the place exact enough?** Within 500 m, or a named stretch of road or area. Only "Bengaluru": never a zone.
3. **Is it still true?** The date of the event, not of the article. Limits by kind: crash 24 h, protest until it ends,
   roadworks until finished. **A crime that happened once is over: it is told, never drawn as an area to avoid** ("Good to
   know", a small grey mark, seven days, no notification, no effect on the score or on routes). Only the hours right after
   violence count as an area to mind (6 h, 24 h when it was grave). A pattern needs three different incidents in 90 days in
   one place; a crime is red only when an authority says so. (Asked by the owner on 23 December; the first rules are in
   since 3.3: `signals/worth.py`.)
4. **Can a visitor meet it?** A credit card fraud against a resident fails; fake taxi touts at the station pass.
5. **Can the traveller do something?** Avoid, wait, or be careful in a certain way.

A small model reads each story once and only answers questions: does it go on, come back or is it over; is it tied to the
spot; could a visitor meet it; what can be done; whom it concerns. Code draws the conclusion, and three things no model can
change: an authority has the last word, one theft is no pattern, and the hours right after violence stay an area.

Outcomes (since 3.3.9): *zone*; *past*, what is over, told with its place; *note*, good to know without a place to keep away
from (a scam by phone, an illness going round, buses that leave from another stand), in no map, score, route or notification;
or *nothing*.

**Same story or not?** Meaning, place and date must agree, and a small model answers yes or no for close pairs.
Different thefts are not "7 sources confirm": they become "3 thefts reported here since October".

**For whom:** who is affected (night, alone, woman, foreigner, two-wheeler, children) is stored with the zone and
compared with the traveller; shown in plain words ("matters after dark").

**The card** shows what happened, when, where and what to do, with the real newspaper names and dates.

All zones on the server are judged again once; most of today's news zones should disappear. Target: you call at least
8 of 10 useful in a sample of 50. News search gets one shared speed limit, because the main source refused over 100
requests in a day.

---

## 14. City guides

- **Never empty.** Level 1 in minutes for any town: sights, help nearby, getting around, essentials from open data.
  Level 2 with facts, tips and scams. Level 3 with videos and audio stops. The list shows level and progress.
  Level 1 needs no model: two sentences for each sight from Wikipedia or Wikivoyage, the chapters of the travel guide as
  first sections, stations and help from the map, each with its source and licence beside it. What is written from facts
  takes its place section by section. When the map service is down, the sights of Wikidata and Wikivoyage come first.
- **Official pages are linked, never copied.** The ministry's site forbids copies and adaptations without its written
  consent (incredibleindia.gov.in/en/terms-of-use); its page of a town or sight is one tap away.
- **A hospital is a hospital.** Scan centres, laboratories, blood banks, chemists and vets are none; eye, dental and
  ayurveda houses are clinics. The nearest 25 of a town are looked up at Google (place ids only), and one with an
  emergency ward comes before one that only the map knows.
- **Only towns in use get work** (decided by the owner on 23 December 2026). A town is in use while it is on somebody's
  itinerary and that stop is not over, or while a traveller is there. Only then its guide is written, filled and
  refreshed, and its news, zones, history and phone towers are read. Every other town is on hold: what is known stays and
  can still be downloaded, old warnings fade, nothing new is fetched. Adding it to a trip, or arriving, wakes it. The first
  towns (`PILOTS`) are no exception. In the code: `cities.in_use`. The background worker has a quarter of the processor
  weight of the app, so building never slows an answer.
- **Fair builder.** Points for travellers arriving soon and for progress made; a town without data is set aside after
  two tries and uses the nearest bigger guide ("Around Masinagudi: Ooty guide"). Villages passed on the road are not
  registered.
- **One format, tolerant reading.** One bad value drops one fact, not the guide. The closed-app download fetches the
  same format. Every failure has a sentence and a button.
- **One list of guides** in both places: on this phone, your trip, near you, others; one being written has no button.
  Another town gets a guide by being added to a trip.
- **Walks with stories.** Sights that lie close together become a walk, found from the guide itself. Before the start: time, distance,
  "Bring headphones", and a risk area that holds now at one of the stops. Each story begins by itself when its stop is reached, once, with the
  phone in the pocket and without internet; then "Up next" with the distance. Back and forward 15 seconds, speed, and it waits during a
  call. At home the same stories are told in order. The tour of one sight works the same way where the map knows its stops.
- **Better content**: no "CT scan centre" as hospital; emergency hospitals checked; at least 40 places and 8 of 12
  sections before "ready". Videos need the YouTube key.

---

## 15. Best trip plans

**Asked:** ready plans for a chosen town like the two posters from the stay owner; researched from the web; phone
numbers to arrange it; kept apart from the own trip; editable; versions by budget, time, season, what is on.

**Is it possible?** Yes. For the example town the search found within minutes a state tourism bus day at ₹1,000 with
lunch, a local operator's price list per car (₹3,500 to ₹5,000 by size), group tours at ₹300 to ₹350 a head and a
marketplace day at ₹899. What is almost always missing: times per stop, date of the price, what is excluded, pick-up
point. That is what Saarthi adds.

**How a plan is made**

1. *Find*: state tourism, operators, stays, travel sites, videos; and **posters**: any traveller can photograph a plan
   card, as you did, and it is read into the same form.
2. *Read* into a fixed form: stops in order, price per person or per car, what is included, contact, source, date.
3. *Match* stops to real places; drop those that are closed.
4. *Calculate*, not guess: a route solver builds the day from opening hours, real travel times, meals and sunset.
   Language models alone solved only 4 % of a known travel planning test; with a solver the rules always hold.
5. *Versions*: half day, one day, two days; saver, comfortable, premium; own vehicle, bus tour, cab; rain; with
   parents or children; for photos.
6. *Check for today*: weather, weekly closing days, holidays, risk zones, festivals: "Good today", "Better tomorrow".

**What the traveller sees.** Cards by theme with photo, hours, price per person and "why this". Inside: map and
timeline, cost list, **How to arrange it** (call, WhatsApp, book, do it yourself) with where the number was found and
when. Buttons: change it (remove, add, reorder, start time, budget slider), save, or **Add to my trip** on a chosen
day with a preview of clashes. A plan stays a separate draft until then.

**As built (25 December 2026).**

- *Two sources, kept apart.* The days themselves are worked out from our own guide of a town (its best, one theme, a rainy
  day) and are there for everyone. What is sold there (tours, cars by the day) is read from the web and stands behind the
  switch "Tours and cars from the web", first only for the developer, until the owner has looked at real ones.
- *Read by a model, believed by rules.* A small model fills the form; an amount, a phone number and a business name count
  only when they stand on the page. Per person or per car is told by the words beside the amount. A page whose newest year
  is older than last year is left out. Robots rules hold; kept are facts and the link, never the words of a page.
- *What goes live by itself:* an offer that passes every check. A doubtful one, and everything from a poster, waits under
  Developer > Trip plans.
- *Versions:* half a day, one day, two days; everyone, parents, children; a rainy day is a plan of its own. Instead of
  saver, comfortable and premium there is the number of people and the way of going: a car for ₹2,800 is ₹1,400 each for two.
- *A theme holds what is mainly that:* gardens and treks take no place that is only "also" a garden.
- *Is it a day for it?* Rain, closing days, holidays and areas to avoid, for each of the next seven days; the better day is
  one tap away.
- *Wrong* after two different travellers say so: hidden for everyone and shown to the developer.
- *A poster's photo is read and not kept.* Its offer becomes a day of one's own at once; others see it only after the
  traveller's yes and the developer's.
- *Left out:* how busy a place is by the hour (Chronos-2 needs a history we do not have yet); Viator until there is a key.

**Honesty.** Prices carry their date; only numbers that businesses publish for bookings; "wrong number" can be
reported; Saarthi takes no money. Viator's basic partner access is free and immediate (tours
and availability; booking on its site). Booking.com asks for a managed partner contract first; for redBus no open
programme was found.

---

## 16. Two preference profiles

**1. By type of person.** Starts with boy and girl from the filled profile; more types are found later from groups of
similar travellers (for example student group, family with children, temple traveller, photographer, workation), once
there are about 200 people.

What research supports: I found no sound study showing that men and women in India like different *sights*. What is
well supported is that safety and comfort of the stay weigh more for women (1,214 women in 14 Indian cities,
2024: nearly 90 % put safety first when choosing where to go, 59 % report harassment). So safety, stay, evening and transport differ clearly. The owner decided on 22 December that
taste starts differently as well: those steps are the smallest, and a few own signs outweigh them. Also: a wrong guess about a person is
annoying, so the type counts at most 30 % at the start and fades to 5 % after about 20 own signals, and Saarthi never
says "because you are a girl".

**2. Personal.** For each of about 40 interests and habits a value with its certainty, moved by what the person does:

| Signal | Weight |
|---|---|
| Said it, or changed it on the profile page | 5 |
| Stayed at such a place; added it to the trip | 3; 2 |
| Thumbs up; thumbs down because "not my kind" | 2; -3 |
| Asked about it; opened details | 0.7; 0.3 |
| Skipped; dismissed a suggestion | -1; -0.5 |

Signals lose half their weight in 120 days. Diet, allergies and mobility are rules, never guessed. One suggestion in
eight is deliberately something new, so the profile does not become a cage.

**Where it is used**

| Place | Effect |
|---|---|
| Saarthi | Length, tone, examples, which option first |
| Trip and best plans | Pace, start time, version shown first, walking distances |
| Near me, Explore, place card | Order and "fits you" reason |
| Questions and alerts | How many, at what time, how cautious |
| Flex and photo ideas | Template order, shots with or without the person |
| Stays and food | Kind, budget, vegetarian first |

**In the open.** A page "What Saarthi thinks you like": each item with its reason, a slider and a cross; pause
learning; delete all. Learning is off for anyone under 18 (the law forbids tracking children).

---

## 17. Feedback on everything smart

- Two small thumbs, always in the same style: answers, cards, near-me lists, Now card, questions, trip import, replan,
  best plans, guide parts, zones, safety score, directions, photo ideas, videos.
- Thumbs down opens four to six reasons that fit the place ("Wrong place", "Too long", "Already closed", "Not my
  kind", "Didn't do it") and an optional line. One tap is enough.
- **The whole flow goes with it**: what was asked, state, tools and their results, model and version, what was shown.
  Kept 30 days without feedback and one year with it. The first time, a sentence says so. Offline answers keep their
  flow on the phone and send it later.
- Quiet signals count too: undo, asking the same again, editing right after.
- Every morning similar complaints are grouped; the developer section shows the top ones with examples, and each can
  become a test so it does not come back.
- A ready product (Langfuse) needs a machine as big as our whole server, so this is two tables of our own.

---

## 18. Flex: pictures, videos and the trip book

**Where:** the Trip page when a trip ends, the Memories tab, a small share sign on every finished day and place, Home
the next morning.

**What**

| Product | Size | Notes |
|---|---|---|
| Story picture | 1080 x 1920 | Text stays clear of the top and bottom 250 px |
| Post, one or a set of up to 10 | 1080 x 1440 or 1350 | One shape for the whole set, or Instagram crops |
| Story video | 15 to 20 s | Instagram accepts at most 20 s from other apps |
| Reel | 30 to 45 s | Saved and shared through the normal share sheet |
| Map film | 15 to 40 s | The route draws itself, vehicle moves, photos pop up |
| Trip book | Pages and PDF | Cover, map, one page a day, numbers; four looks; A4, one picture of about 200 dpi a page, no name or date inside; share, print, save |

**Templates that people would really post**: large photo, few words, hand-written accents, small place name, true
numbers. Fourteen families, each with several looks: Clean photo, Four frames ("Travel dump" stands at 1.9 million on
CapCut's travel page), Film strip, Polaroid pile, Boarding pass, Ticket wall, Passport stamps,
Magazine cover, Postcard, Route line, Numbers, Scrapbook, Beat cut (video), Map film (video).

**Asking for the right picture.** Each template names its empty places: "a wide view", "you, from behind", "food",
"on the road". The app proposes the best matches from the trip days and shows a small drawing of what fits. Choosing
runs on the phone: two small picture-quality models (6.4 MB each, 0.2 s), smile and open-eyes check, label ("lake",
"food"), sharpness, no duplicates. Photos stay on the phone.

**What every photo knows about itself.** The phone keeps the full facts of each photo and video of a trip: when and where
it was taken, which stop and day it belongs to, its shape, how it was held, camera and light settings, length and sound of a
video, whether it is a selfie, a screenshot, one of a burst, or already edited; and what the small models saw in it. Every
wish for a picture is answered from these facts first. The server gets only a short sealed description, never the picture or
the exact point. An exported file carries none of it.

**Looking instead of guessing.** What is on a picture is seen by a small model, with a certainty, and "not sure" is allowed.
Which model does which job is measured on our own marked photos before one is taken (23.6).

**Now, or the best there is.** Who is in a hurry gets one good result in seconds from what is already known. Who can wait
gets a planned story: every photo looked at, several versions made and compared, weak ones made again, with a note when it
is ready. No copy of a photo leaves the phone for it: the free model service we use forbids personal content, so only words
about the photos go out.

**If a picture is missing:** the drawn map, an illustration, or a free stock photo clearly marked in the editor. As built: a tap on the
place offers the gallery, a map of that very stop in the shape of the place, or "Free photo": pictures from Wikimedia Commons whose
owners gave them away without any condition (CC0), found by the stop's name, the town or their own word. Saarthi never puts one in.

**How it is made.** One scene description drives preview, picture and video, so new templates are data, not new
screens. Video is made on the phone by a very new package that turns app drawings into MP4 with music; behind our own
interface, with an older package as plan B.

**Rules kept:** Google's terms do not allow taking its map content out for use elsewhere, so the map is drawn from
OpenStreetMap data in our own style, with its credit readable in a corner of the map. Music only with a licence that lets users publish it, plus "no sound". No ticket
numbers, no exact home or stay. While the trip is running the app suggests posting a place after leaving it.

**As built (25 December 2026).**

- **Scenes.** `lib/features/flex/scene.dart`: a scene is a list of layers with moments in it; the same painter draws the
  preview, the picture and every frame of a film. The fourteen families stand in `templates/`, each in three to five looks,
  as story and post, still or moving. A template that a trip cannot fill (one place has no route) is not offered.
- **Maps.** The phone carries one small drawing of the country (Natural Earth, public domain, 126 KB); the streets of a town
  come from OpenStreetMap through `GET /v2/flex/map` with its credit on the picture. No border of a country or state is
  drawn. Lines of Google's routes never stand on it: ways are slightly bent lines from place to place.
- **What a photo knows** is read once by the phone (`packages/saarthi_core`, media/) and kept in its own small database that
  goes with the account. A place is "measured" only when the camera wrote it down; otherwise it is "worked out" from where
  the trip was. A camera whose clock is hours off is noticed and corrected.
- **What is on it** is seen on the phone: sharpness, light and colours by our own measures, faces with eyes and smile and
  about 400 labels by the two small ML Kit models that Google Play services keep. Without them the plain facts choose.
- **The choice** can be explained ("Sharp, eyes open, golden light") and changed with a tap. Papers, screens, blurred twins
  and closed eyes are never taken by themselves.
- **Out.** A file is painted anew from pixels; its name says nothing. A test holds that (`an exported file carries no
  place`). Films are written by an encoder of our own on Android's MediaCodec, because the two packages looked at were
  either two years or eight days old. Instagram's own story button wants a Facebook app id, which is left out on purpose:
  pictures go through Android's normal share.
- **A wish in plain words.** "A 15 second film of today, no faces": the chat's tool `make_media` works out which trip, day,
  town or place is meant, and a card under the answer says what it understood. Three tiles ask how long they can wait: now
  (36 photos, 6 seconds), look closer (240 photos, a minute or two), the best (every photo, then three ways to tell it). One
  tap answers and starts. While it looks, the good photos land on a pile; "Show me now" ends it. It goes on when the page is
  left, and says when it is ready. "No faces" means that a photo nobody looked at yet does not count either.
- **Three ways to tell it.** The model gets a line about each good photo and answers with a look, an order, a name and one
  line. What it writes is checked: unknown numbers or names, hashtags and emojis are thrown away, and without an answer the
  phone's own ranking stands.
- **Length.** The two templates that are always films keep to 10, 15, 20 or 30 seconds, or to what was asked for (6 to 30):
  the beat cut by fewer photos and a slower beat, the map film by a slower way.
- **Sound.** None, or a song from the phone. Kotlin decodes it into three loudness curves (low, middle, high tones, a hundred
  values a second); Dart finds the pace and the beats in them (dynamic programming after Ellis, 2007) and the part to take: loud,
  just where it opens up, on the first beat of a bar. Photos change on the beats themselves, not on an even count, so a band that
  plays by hand is followed too; for a longer film each photo stays for two beats. On seven free songs our beats and those of
  librosa agree in five; in the other two the song's own bar is divided evenly by ours. The song never leaves the phone, only the
  piece goes into the film, and it fades out at the end. Whether a song may be shared is the person's to know; the card says so.
- **Photo permission.** Optional: without it one picks photos by hand. "Selected photos only" works. If the app is ever
  published in Google Play, its photo policy asks for a declaration why it needs to see the gallery.

---

## 19. Photo ideas for every stop

For each stop on the plan three to five ideas: what kind (wide, you, detail, food, people at work, night), where to
stand, the best light **for the hour you will be there**, a small drawing of the framing, whether someone is needed to
take it, fees or bans on cameras, and edges to keep away from.

They follow the plan: move the viewpoint from 5 pm to noon and the ideas change from sunset to patterns and
portraits; rain brings mist and reflections. Ideas come from the guide's facts, from where public Wikimedia Commons
photos cluster, from the sun's position, and from patterns per kind of place.

They feed Flex: "For your Route line story you still need one wide view and one of you." At the place the camera can
show the framing as a faint outline.

**As built (25 December 2026).** No model is asked: everything is worked out, so it costs nothing and is the same twice.

- **Light.** `intel/photo_ideas.py` works out where the sun stands (`sun`) and names the light: first light, golden,
  soft, clear, strong from above, blue, night; rain and grey skies from the forecast change it. A stop without an hour
  gets the best hour of such a place.
- **Ideas.** About 37 patterns, each with the kinds of place and the light it needs. Of every stop at most five, each built
  differently: one wide, one of you, and what the place is known for; what they like (R8) moves the order a little. A
  sentence of the guide that forbids cameras comes before everything, and then only pictures from outside are named.
- **Where to stand.** `intel/photo_spots.py` asks Wikimedia Commons for the camera positions of free photos and takes
  where most *different people* stood (at least three, at least 40 m away). Only the position of the sight is sent,
  never the traveller's. Kept 60 days.
- **With somebody or on my own.** The profile's "Individual" may also be two friends, so both ways come along and one
  tap changes all ideas.
- **In the app.** `lib/features/photo_ideas/`: a drawing for every framing (29, coloured by the light and by the kind of
  place), the day's light as a band with the visit in it, and a camera that lays the same drawing over the picture as a
  faint outline, with a timer. Its pictures go into the gallery and nowhere else. Opened from a stop, from a day and from
  a place of the guide on the map; kept on the phone for places without internet.
- **"Your story still needs one"** looks at the trip's photos only when access was given before, and never asks for it.

---

## 20. Chat screen details

- The header is one row on a solid block: the switch Saarthi | Messages says where one is, the page's signs stand beside it.
  Messages slide under its lower edge. While somebody reads on, the row goes out of the way with their finger, and it is
  back as soon as they scroll back, ask something, change the section or come to the tab. A screen reader keeps it.
- The bottom bar is as low as thumbs allow (54, with a rise of 8 around SOS) and never goes away: SOS stays one tap away.
  Every page takes its room from one number, `AppBars.bottomSpace`.
- Models, new chat and the menu become one small group of 36 px signs with full-size touch areas; the same in Messages.
- Sources stack at most 8 px above the reply.
- Offline: a slim strip joined to the top of the text bar, "No internet. Set up offline Saarthi", with a cross. It
  hides while typing and returns after; the cross hides it for a week. If the model is there it says "Answering from
  your phone".
- "Your answer is ready" clears as soon as Saarthi is in front.

---

## 21. Developer section and scheduled jobs

Only for accounts named in a server setting; the server decides, the app only shows. No number is written in the code.

| Page | Shows | Controls |
|---|---|---|
| Overview | Health, queues, memory, model use today, errors | |
| City guides | Each town: level, 12 sections, places, facts, next step, what it was made from, model and cost per step, **raw content** | Build now, pause, redo a section, hide, delete |
| Jobs | Every job: next run, last result, duration, history | On/off, run now, change time |
| Feedback | Groups, single cases with the whole flow | Fixed, make a test |
| Understanding | My own state, claims, reasons, replay of a day | Correct |
| Risk | Stories seen, which test they failed | Show, hide |
| Best plans | Drafts, sources, prices | Publish, edit |
| Switches | Unfinished features | On for developers only |

**Jobs.** Today the timetable is fixed in the code, forgets its last runs on restart and has no history. New: one
table of jobs and one of runs. A job declares itself in the code; a new one therefore appears in the list by itself.
A small scheduler reads the table every 20 seconds. Ready packages keep the timetable but none has pause, run-now and
history, so those are built.

"All things I say to show to dev": one marker in code hides a feature from everyone else until it is ready.

---

## 22. Databases: the right store for each kind of data

| Data | Store | Why | Change |
|---|---|---|---|
| Accounts, groups, messages, SOS | MySQL | Works; moving it now risks sign-ins for little gain | Stay |
| Trips | Postgres, encrypted per person | Several trips, history, queries by date | Move from the profile |
| State, claims, observations | Postgres, observations split by month | Dated facts, joins with places, easy deletion | New |
| Positions, zones, places | PostGIS | Distance and area questions | Stay |
| Meaning search (guide, chat, feedback groups) | pgvector | Already there | Stay |
| Flows, job runs | Postgres JSON, split by month | Small, searchable | New |
| Questions, decisions, imports | Postgres, encrypted | They stood in a cache that may drop them | Moved with 3.3.10 |
| Live positions, locks, counters, the worker's queue | Redis that never drops anything | Speed | Since 3.3.10 |
| Cached results | A second Redis, 256 MB, nothing on disk | May be dropped | Since 3.3.10 |
| Facts about photos | SQLite on the phone; a short sealed description in Postgres | Finding the right one without sending it | New |
| Personal photos | On the phone; shared ones in normal file storage | Must be deletable; IPFS copies are not made for that | Move |
| Test blockchain | none | Keeps nothing of lasting use, takes memory | Retire later |
| News history | BigQuery | Large, rare | Stay |
| Phone | SQLite for state, claims, outbox, messages; guides as packs | Works offline | Extend |

A time-series database and a separate vector or graph database were considered and are not needed at this size.
Backups already run every night and go to a storage bucket outside the server; the developer section will show the age
of the last one.

---

## 23. Models: which one does what

"Model" here means a machine-learning model of any kind: one that decides, finds, checks, reads, sees, hears or predicts.
Five rules decide what goes in:

1. **Free for an app like this**: Apache-2.0, MIT, BSD, CC0. Left out for their licence: OpenJev, Crivo and the fastText
   language finder (not for business use), DINOv3, FastVLM, MobileCLIP and LFM2.5-VL (own licences).
2. **Small enough**: it runs on our server without a graphics card, or on the phone.
3. **Measured on our own sentences first.** A famous name does not count.
4. **It says when it is not sure.** Then the free Google model decides, as before.
5. **Exact files**: pinned version and checksum, never in git, each one can be switched off.

### 23.1 Decision models: what was tried

Jev (TypeSafe AI, September 2026) made "decision models" known: you give it a question with fixed answers and it returns
the chance of each answer instead of text. Jev itself is a paid service with closed weights, so it is not used. Open ones
were tried on 179 messages in nine languages that were labelled by hand:

| Way | Right | Time on our kind of server |
|---|---|---|
| Laya multilingual, ready made | 44 % | 0.34 s |
| Reranker small, ready made | 47 % | 0.18 s |
| Granite embeddings 97M, ready made | 41 % | short |
| d3-edge 0.6B (vLLM project, made for decisions), ready made | 59 % (29 % on 124 harder ones) | 1.3 s |
| GLiNER2.5 multi Decide 0.3B, ready made, with telling label names | 55 % (37 % on the harder ones) | 0.26 s |
| **EmbeddingGemma 2 and our own small deciding part, taught with 584 sentences** | **94 %** (99 % when it is sure, which is 82 % of the time) | **0.05 s** (86 % on the harder ones) |

So the way of Jev is used (fixed answers with chances), taught with Saarthi's own sentences. Larger open decision models
(27B) need a graphics card we do not have.

### 23.2 One model for each job

| Job | Model | Licence | Runs on | Since or planned |
|---|---|---|---|---|
| Decide: what a message asks, how long an answer, what to look up, which kind of place | EmbeddingGemma 2 + own deciding part; later our own Reader (23.3) | Apache-2.0 | Server, then phone | 3.2, phone 3.4 |
| Find: guide passages in any language, same question asked before | EmbeddingGemma 2 | Apache-2.0 | Server (the phone uses it already) | 3.2 |
| Check: words of an answer the facts do not support | Groundedness Guard small; later our own | Apache-2.0 | Server | 3.2 |
| Find a town in a sentence | A table from Wikidata, no model | CC0 | Server | 3.2 |
| Answer | Free Google models in three lanes (section 8) | | Server | 3.2 |
| Read names, dates, places offline | ML Kit entities (5.6 MB), own Reader | Google, own | Phone | 3.4 |
| Ask a yes or no question on newer phones | ML Kit Decisions with Gemini Nano, where the phone has it, never needed | Google | Phone | 3.4, optional |
| Hide names and numbers before anything is logged | GLiNER2.5 PII multilingual | Apache-2.0 | Server | 3.3 |
| Same kind of feedback | EmbeddingGemma 2, groups | Apache-2.0 | Server | 3.3 |
| Is this news worth a zone, same event, how bad | Our own news judge on the Reader's base | own | Server | 3.7 |
| What is on a photo: monument, dish, ticket, sign | SigLIP 2 base + own list of Indian sights and dishes | Apache-2.0 | Server, then phone | 3.4 and 4.0 |
| Text on tickets, menus and signs offline | ML Kit text (Latin, Devanagari), PP-OCRv6 as second | Google, Apache-2.0 | Phone, server | 3.4 |
| Best photos | NIMA (6.4 MB), ML Kit faces and labels | Apache-2.0, Google | Phone | 4.0 |
| Hear | Whisper large v3 turbo as today; IndicConformer compared on Indian languages | MIT | Server | 3.4 |
| Speak | Phone voice as today; Kokoro and Indic Parler compared for guide stories | Apache-2.0 | Server | 3.7 |
| Unusual sound during a walk home (scream, crash) | YAMNet (4 MB), only while the timer runs | Apache-2.0 | Phone | 3.4, asks first |
| How busy, how late: numbers over time | Chronos-2 | Apache-2.0 | Server | 3.9 |
| Plan a day | Route solver (OR-Tools) | Apache-2.0 | Server | 3.9 |
| Taste | Counted signals with certainty; closeness by EmbeddingGemma 2 | | Both | 3.8 |
| Offline answers | The phone's language model, chosen by the traveller as today | | Phone | |

NVIDIA's own: Nemotron 3.5 decision (8B) and cuOpt need an NVIDIA card in the server; their small speech and personal-data
models are on the list to compare when that job is built.

### 23.3 Our own trained models

The owner's laptop has a graphics card (RTX 4050, 6 GB). Four models are trained there; `training/` holds the data
builders, the training and the tests, so any computer with such a card can do it again.

| Model | Learns from | Replaces | Goes in when |
|---|---|---|---|
| **Reader**: one pass gives what is asked, length, lookups, kind of place, town, dates, feeling, "we arrived", likes | Our sentences; sentences made from patterns with 1,500 towns; MASSIVE and CLINC150; sentences written by a free model on the laptop in 13 languages and checked by a second pass | The deciding part above | Better on the hand-labelled messages in every language, and as fast |
| **Checker**: marks words the facts do not support | RAGTruth, PsiloQA (14 languages), and our own facts with planted mistakes: wrong price, time, day, name, platform | Groundedness Guard | More mistakes found with no more false alarms |
| **News judge**: worth a zone or not, what to do, for whom | Invented stories of 91 descriptions, written by a free model and sorted by a second reading; no real news | Most of the Google calls in R7 | Right on stories labelled by hand and never taught, and surer where it says so |
| **Eyes**: monuments, dishes, tickets, signs | Free photos of Indian sights and dishes | Nothing, new | Right on photos it never saw, and says "not sure" for others |

Rules: a sentence used for testing is never used for teaching; the test sets are large and split by language; the
certainty is tested too, not only the answers; nothing from travellers is used. The trained files go to the owner's private
storage and from there to the server, never into git.

Measured on 25 December through the server's own code, on what was never taught:

| Model | Result | Before |
|---|---|---|
| Checker (135 MB) | 9 of 10 planted mistakes found, 0 of 10 right answers doubted; 40 of 48 false claims in 13 languages, 5 of 63 right ones doubted | The ready-made one: 31 of 48 and 15 of 63 |
| News judge (323 MB, 0.05 to 0.07 s a story) | 147 of the 151 stories of the server's test; 72 of 73 written by hand afterwards and only opened at the end. From 0.9 sure: 193 of 195 right, nine stories in ten | The word lists: 131 and 44. Google's Flash-Lite: 149 of 151 |

What made the difference: the Checker got three times the examples and, from right answers, twins with another day, "closed"
for "open" and "free" for a price. The news judge got a better second reading: a small model is unsure whether a story is
"over" or "no event", but finds the description a story was written after among all of its kind. It is asked for what the app
would do with a story now, in two and in twelve days; answers that lead to the same count together. Shrinking the weights in
blocks (`MatMulNBits`) halves both without a change; the usual way (`quantize_dynamic`) cost the news judge 3 in 100. A larger
base (mmBERT-base for -small) took the news judge from 66 to 71 of the 73 new stories, but the Checker found the same 41 of 48
claims and 9 of 10 planted mistakes with it: it stays small, and more examples are what would help it. More memory on the server
would not make any of them more accurate; 12 of 16 GB are free.

### 23.4 Fast or careful: every moment has its budget

Speed where a wrong guess costs little and can be undone (a card, a button, a length). Care where it costs money, a train
or safety. Where both can be had, both: a small model trained for one job is fast and right at once.

| Moment | Budget | Who does it | The careful part |
|---|---|---|---|
| A tap: buttons, screens, SOS | under 0.1 s | The phone's own rules | No model ever stands between a tap and SOS |
| Reading a message: what is asked, how long, what to look up | under 0.1 s | Our Reader on the server, later on the phone | A Google model only when the Reader is unsure |
| Finding facts: guides, places, the trip, a question asked before | under 0.5 s | EmbeddingGemma 2, a reranker, the database, side by side | A shared answer only for alike towns, days, numbers |
| First words of an answer | under 2 s quick, 4 s smart | A free Google model, shown sentence by sentence as it writes; the next one starts beside it after a silence | Each sentence is checked before it is shown |
| The whole answer | quick 4 s, smart 10 s, best 25 s | The lane the first look chose | Number and claim rules, our Checker; a doubted part is written again |
| Behind the scenes: news, zones, guides, learning | minutes | Free models in batches, small models | Nobody waits, so the better model and a second check |
| Money, tickets, trains, safety | as above | Never from the cache | Always checked; says what it does not know |

Measured on 23 December, twenty situations of plans and places nearby, on a day when Google's better models were often
full: 96 of 100, nothing made up, first words after 4.9 s in the middle; quick answers begin 1.2 s after the message is
understood, careful ones after about 11 s, most of which is the model thinking. Our own first look takes 0.05 s, the
Reader 0.01 s, Google's 1 to 3 s.

What keeps the waiting short when free models are full:

- An answer is shown sentence by sentence while it is written; each sentence passes the same checks as the whole.
- A model that says it is overloaded rests 40 seconds, each further time within a quarter of an hour twice as long.
- After a silence the next model is asked beside the first. One that is seen thinking is waited for, up to a limit for the
  first words (6, 11 and 20 seconds in the three lanes); then a sure, quick model is asked too, even one that rests:
  a full model may answer, one that hangs does not.
- Each lane has an end: 40, 55 and 70 seconds for all of it, 9, 16 and 28 for looking things up.
- When nobody could read the message for sure, our own best guess is used and no tool is ruled out.

### 23.5 What the second look at new models found (23 December)

Read from the model pages on Hugging Face; nothing here is taken on a maker's word without our own measurement.

| Job | Looked at | Verdict |
|---|---|---|
| Hearing speech | Cohere Transcribe 2.0 and its nano, Parakeet (new ones) | No Indian language but English: not for us |
| | SraVaani 1.5 (IISc, MIT, 23 Indian languages, 0.9 GB) | Compare with Whisper on Indian voices; its terms must be accepted with a Hugging Face account |
| | Nemotron 3.5 Hindi fine-tune | One language only |
| Finding a passage | Horizon multilingual reranker small (Apache-2.0, 141M, 48 languages) | Measured: no better than the search by meaning and words together (the right passage first in 84 %, among three in 89 %, among six in 98 %), and slower. Not used |
| Offline answers on the phone | Nemotron 3.5 Bolt E2B (OpenMDW, 4 GB, English and Hindi), Gemma 4 E2B (offered today), MiniCPM5 2B (English) | Compare on the phone before adding |
| | LiquidAI LFM3 | Its own licence: left out |
| Translation for offline guides | Hy-MT3 1.8B (Apache-2.0), IndicTrans2 (MIT) | For a later release |
| Hiding names in records | GLiNER2 PII (no Hindi listed), OpenAI privacy filter (Apache-2.0, 1.4B) | Measured when flows are built (3.3) |
| Reading tickets and signs | Nemotron 3.5 Parse, GLM-OCR, Granite Docling, MiniCPM OCR | Mostly English; tickets stay with Gemini, Tesseract behind it |
| Deciding | d3-edge, GLiNER2.5 multi Decide | Measured: 59 and 55 % on our messages, see 23.1. Not used |
| | pplx-decider-flash (5 GB), jina-decision (26B), Nemotron 3.5 Decision (8B) | Too large for a server without a graphics card |
| Hiding names in records | Kavach v1 (Apache-2.0: Aadhaar, PAN, UPI, names in 22 Indian languages) | First choice to measure for 3.3 |
| Photos | MiniCPM-V 4.7 1B (Apache-2.0), SigLIP 2 | For 3.4 and 4.0 |

---

### 23.6 Models that look at pictures (measured on 25 December 2026)

Free to use are SigLIP 2 (Apache-2.0), PE-Core (Apache-2.0), TinyCLIP (MIT), SmolVLM2, VisionPsy2, Qwen3.5 0.8B (Apache-2.0).
MobileCLIP2, FastVLM and LFM2.5-VL have licences of their own and stay out.

Measured on 310 free photos from Wikimedia Commons, marked by eye with one or more of 23 kinds (view, water, waterfall, sunset,
monument, temple, street, market, flower, food, drink, people, crowd, train, road, boat, animal, room, night, paper, sign, screen,
craft). "Kind": the first answer is right. "Place": it would stand in a right place of a template. "Papers": of 32 papers and screens
found, and photos wrongly taken for one.

| Model | Kind | Place | Papers | A photo, on the laptop's graphics card |
|---|---|---|---|---|
| SigLIP 2 b16, 224 | 93 % | 95 % | 30, 0 wrongly | 11 ms |
| SigLIP 2 b32, 256 | 92 % | 95 % | 30, 1 | 9 ms |
| TinyCLIP 40M | 90 % | 94 % | 28, 2 | 5 ms |
| PE-Core s16, 384 | 89 % | 93 % | 29, 1 | 13 ms |
| TinyCLIP 8M | 86 % | 92 % | 28, 2 | 6 ms |
| PE-Core t16, 384 | 86 % | 92 % | 28, 2 | 9 ms |
| Qwen3.5 0.8B (asked in words) | 78 % | 79 % | 12, 1 | 623 ms |
| VisionPsy2 490M (asked) | 33 % | 44 % | 2 | 672 ms |
| SmolVLM2 500M (asked) | 32 % | 43 % | 3 | 332 ms |
| SmolVLM2 256M (asked) | 26 % | 33 % | 1 | 1,119 ms |

Models that talk are fifty times slower and see worse at this size. Packed for a phone: SigLIP 2 b32 in 58 MB keeps 91 % (81 ms on
four processor threads, 73 % when packed to whole numbers); **TinyCLIP 8M in 24 MB keeps 85 % at 25 ms and is taken.**

What it is asked with counts more than its size. Tried with 942 photos of Open Images (labels checked by people) to learn from, always
measured on the 310 it never learned from:

| TinyCLIP 8M, 24 MB, as the phone runs it | Kind | Place | Papers |
|---|---|---|---|
| One set of phrases | 83 % | 91 % | 29, 3 wrongly |
| The same, with a start value for each kind | 88 % | 93 % | 29, 3 |
| **273 phrases and a start value for each kind (taken)** | **92 %** | **95 %** | **30, 3** |
| Only the phrases that did best on the learning photos | 89 % | 93 % | 31, 3 |
| A taught layer of our own | 90 % | 93 % | 31, 10 |

So the smallest one is as good as the large ones, and nothing of ours has to be taught or delivered: the app holds words and 24
numbers, and the phone turns the words into vectors with the model's other half, once. The choice among these five rows was made on
the same 310 photos, so the 92 % may flatter by a point or two.

Two photos of the same scene lie at 0.94 to 0.97 (a burst) or 0.89 to 0.94 (a step aside); 99 of 100 pairs of different photos of the
same kind stay below 0.90. From 0.93 on they count as twins, and from 0.78 on the second one has to be clearly better.

Not measured: how good a picture is by a model (the plain sums for sharpness, light and faces stay), MiniCPM-V, Gemma 4 E2B and
Florence-2, films, and what it takes on a real phone.

| Moment | Budget | Who does it |
|---|---|---|
| A story now | a few seconds | Facts and scores already on the phone |
| In a few minutes | 1 to 2 minutes | Small models on the best thirty candidates |
| The best there is | as long as it takes, in the background | Everything looked at, versions compared, the server plans the story |

---

## 24. Privacy and India's data law

The data law's main duties start about 13 May 2027. Built in from the beginning:

- One plain question before learning starts, listing what is kept and why; off as easily as on.
- Raw positions 30 days, coarse history until deleted. "Delete my history" removes observations, claims, taste and
  flows within a day.
- Under 18: no learning, no behaviour tracking.
- Personal text goes only to the paid lane, which Google does not use for improving its products.
- Encryption, access log kept one year, breach steps written down.
- The type profile uses only what the person filled in and can be switched off.

---

## 25. Costs

Rough sums at ₹90 to a dollar.

| | One traveller (testing) | 100 a month | 1,000 a month |
|---|---|---|---|
| Answers (70 % quick, 25 % smart, 5 % best; about ₹0.50 each) | ₹500 for 1,000 questions | ₹7,500 | ₹75,000 |
| Google Maps (places, routes, map) | Free | under ₹500 | ₹10,000 to 28,000; photos and opening hours are the costly part, daily limits hold it |
| Train data (optional) | Free, 500 calls | ₹999 | ₹2,999 |
| Backups and shared files | under ₹100 | ₹200 | ₹1,000 |
| Server | as today | as today | larger one |

One answer: about 9,000 tokens in (two thirds reused from cache) and 800 out; quick ₹0.27, smart ₹1.00 (after
Google's price change on 1 January), best ₹1.90. Suggested limit to begin: **₹1,000 a month**. When it is reached,
general questions go on in the free lane without personal details, and the rest is answered by the phone's model.

---

## 26. Sources

Looked up on 22 December 2026. Pages marked (s) were seen through a search summary only, not read in full.

**Trains.** Charts: [oneindia, 17 Dec 2025](https://www.oneindia.com/india/railways-brings-relief-to-passengers-reservation-charts-to-be-released-10-hours-early-7945009.html), [The Hitavada, 27 Dec 2025](https://www.thehitavada.com/Encyc/2025/12/27/now-railway-reservation-charts-to-be-ready-one-day-in-advance.html), [Republic World, Apr 2026](https://www.republicworld.com/india/indian-railways-reservation-chart-process-ticket-confirmation-timings). Refunds: [Business Today](https://www.businesstoday.in/india/story/indian-railways-revises-cancellation-charges-rules-heres-what-travellers-should-know-522104-2026-03-24), [ETV Bharat](https://www.etvbharat.com/en/bharat/indian-railways-revises-rules-for-refunds-on-cancellation-of-tickets-enn26032402810), [Upstox](https://upstox.com/news/business-news/latest-updates/new-refund-rules-no-tdr-for-e-tickets-flexible-train-boarding-what-passengers-should-know/article-191221). Waitlist: [DeshGujarat, 3 Dec 2026](https://deshgujarat.com/2026/12/03/still-waitlisted-after-chart-preparation-what-happens-to-your-e-ticket-and-money/). Late booking: [Business Today, Jul 2026](https://www.businesstoday.in/india/story/indian-railways-lets-you-book-vande-bharat-seats-up-to-15-minutes-before-departure-now-heres-how-to-do-it-540209-2026-07-01). New system and RailOne: [PIB, 6 Aug 2026](https://static.pib.gov.in/WriteReadData/specificdocs/documents/2026/aug/doc202686945401.pdf). Data: [RailRadar docs](https://railradar.in/docs), [prices](https://railradar.in/pricing), [terms](https://railradar.in/terms); [community timetable](https://mobilitydatabase.org/feeds/gtfs/mdb-2867); [PNR by SMS](https://www.ixigo.com/travel-stories/how-to-check-pnr-status-via-sms-story-1174741) (s).

**Position and map.** [Current location](https://developer.android.com/training/location/retrieve-current) (s), [LocationRequest](https://developers.google.com/android/reference/com/google/android/gms/location/LocationRequest.Builder), [permissions](https://developer.android.com/develop/sensors-and-location/location/permissions/runtime), [Android 17 location](https://developer.android.com/blog/posts/redefining-location-privacy-new-tools-and-improvements-for-android-17), [activity transitions](https://developer.android.com/guide/topics/location/transitions) (s), [geofences](https://developer.android.com/training/location/geofencing) (s), [India prices](https://developers.google.com/maps/billing-and-pricing/pricing-india), [Places rules](https://developers.google.com/maps/documentation/places/web-service/policies), [map package changes](https://pub.dev/packages/google_maps_flutter/changelog), [Navigation billing](https://developers.google.com/maps/documentation/navigation/android-sdk/pricing), [Navigation package](https://github.com/googlemaps/flutter-navigation-sdk), [Ferrostar off-route check](https://docs.rs/crate/ferrostar/0.51.0/source/src/deviation_detection.rs) (s), [OpenCelliD limits](https://wiki.opencellid.org/docs/getting-started/access-and-limits).

**Understanding and answers.** [Dated facts, Zep](https://arxiv.org/abs/2501.13956) (s), [stay points](https://arxiv.org/pdf/2507.09137) (s), [travel mode from speed](https://arxiv.org/abs/2603.00340) (s), [low-energy travel mode](https://arxiv.org/html/2404.15323v1) (s), [interruptions survey](https://arxiv.org/pdf/1711.10171) (s), [well-timed help](https://arxiv.org/pdf/2507.21378) (s), [claimed but not done](https://neurips.cc/virtual/2026/173318), [routing with a small classifier](https://arxiv.org/html/2604.23577) (s), [routing survey](https://arxiv.org/pdf/2502.00409) (s), [Gemini prices](https://ai.google.dev/gemini-api/docs/pricing), [GLiNER2](https://arxiv.org/abs/2507.18546) (s), [Granite embeddings](https://huggingface.co/blog/ibm-granite/granite-embedding-multilingual-r2) (s), [ML Kit entities](https://developers.google.com/ml-kit/language/entity-extraction/android), [NIMA for phones](https://huggingface.co/litert-community/NIMA-LiteRT) (s).

**Models of every kind (looked up on 23 December 2026).** [Open decision models compared](https://hackernoon.com/20-best-open-source-ai-decision-models-you-can-run-locally-in-2026) (s), [decision models, papers](https://arxiv.org/abs/2610.17205) (s) and [a second](https://arxiv.org/html/2610.33775v1) (s), [Laya multilingual](https://huggingface.co/convaiinnovations/laya-multilingual), [GLiNER2.5 Decide](https://huggingface.co/fastino/GLiNER2.5-multi-Decide), [OneJev](https://huggingface.co/OmniJev/OneJev1.6-0.8B), [vLLM decision edge](https://huggingface.co/vllm-sr/d3-edge), [Laya for phones](https://huggingface.co/litert-community/MediaPipe-DecisionMaker-Laya), [EmbeddingGemma 2](https://huggingface.co/google/embeddinggemma-2), [Groundedness Guard](https://huggingface.co/Tamarillo/groundedness-guard-small), [NVIDIA's models](https://huggingface.co/nvidia/models), [small picture models](https://roboflow.com/blog/best-small-vision-language-models) (s), [Indian speech, Vaani](https://vaani.iisc.ac.in/models) (s). Training sets: [MASSIVE](https://huggingface.co/datasets/mteb/amazon_massive_intent) (CC BY 4.0), [CLINC150](https://huggingface.co/datasets/clinc/clinc_oos) (CC BY 3.0), [PsiloQA](https://huggingface.co/datasets/s-nlp/PsiloQA) (CC BY 4.0), [RAGTruth](https://huggingface.co/datasets/jakobsnel/RAGTruth_Xtended) (MIT), [Times of India headlines](https://huggingface.co/datasets/community-datasets/times_of_india_news_headlines) (CC0), [Indian dishes](https://huggingface.co/datasets/bharat-raghunathan/indian-foods-dataset) (CC0); base models [mmBERT](https://huggingface.co/jhu-clsp/mmBERT-small) (MIT) and [Gemma 4](https://huggingface.co/google/gemma-4-E4B-it) (Apache-2.0) as the writer of sentences.

**Preferences, feedback, law.** [Editable text profiles](https://aclanthology.org/2024.acl-long.753) (s), [starting values in learning systems](https://arxiv.org/abs/2602.00943) (s), [cold start in travel](https://arxiv.org/pdf/1607.07904) (s), [women travellers survey](https://www.outlooktraveller.com/celebrating-people/what-women-want-survey-decoding-the-woman-traveller), [gender guessed from ratings](https://arxiv.org/abs/2501.04420) (s), [feedback patterns](https://latitude.so/blog/feedback-collection-ux-patterns-for-llms) (s), [Langfuse needs](https://langfuse.com/self-hosting/deployment/docker-compose), [data law timeline](https://www.taxmann.com/post/blog/analysis-indias-dpdp-act-and-rules/).

**Risk and plans.** [Joining news about one event](https://arxiv.org/pdf/2509.04523) (s), [news clustering](https://arxiv.org/abs/2406.10552) (s), [official alerts feed](https://sachet.ndma.gov.in/cap_public_website/rss/rss_india.xml) (s), [state tourism day tour](https://curlytales.com/ooty-in-ttdc-launches-one-day-tour-covering-botanical-gardens-chocolate-factory-more), [marketplace day tour](https://www.thrillophilia.com/tours/ooty-and-coonoor-day-tour), [planner with guarantees](https://ar5iv.labs.arxiv.org/html/2406.10196) (s), [planning test](https://arxiv.org/html/2510.09011v1) (s), [OR-Tools time windows](https://developers.google.com/optimization/routing/vrptw) (s), [Viator access](https://partnerresources.viator.com/travel-commerce/affiliate/), [Booking.com access](https://developers.booking.com/demand/docs/getting-started/prerequisites).

**Sharing.** [Instagram stories](https://developers.facebook.com/docs/instagram-platform/sharing-to-stories/), [feed](https://developers.facebook.com/docs/instagram-platform/sharing-to-feed/), [sizes](https://buffer.com/resources/instagram-image-size/) (s), [popular travel templates](https://www.capcut.com/explore/travel), [clipforge](https://pub.dev/packages/clipforge), [quick video encoder](https://pub.dev/packages/flutter_quick_video_encoder), [Google map picture rules](https://developers.google.com/maps/documentation/tile/policies), [Protomaps](https://docs.protomaps.com/pmtiles/) (s), [Commons photo search](https://www.mediawiki.org/wiki/API:Geosearch), [reusing Commons photos](https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia), [Pexels](https://www.pexels.com/api/documentation/), [music in user videos](https://www.soundstripe.com/blogs/music-licensing-for-apps) (s).

**Other apps.** [Stippl and Wanderlog](https://www.stippl.io/blog/stippl-vs-wanderlog) (s), [Wanderlog review](https://www.endlesstravelplans.com/guides/planning-tools/wanderlog-review) (s), [Polarsteps summer 2026](https://www.polarsteps.com/news/polarsteps-launches-summer-2026-release-new-tools-for-planning-privacy-and-sharing) (s), [Ask Maps in India](https://blog.google/intl/en-in/products/ask-maps-gets-more-helpful-in-india/), [Flighty at Apple](https://developer.apple.com/news/?id=970ncww4). The store screens you sent were the source for Tripadvisor, VoiceMap and Honge.

**Photos and what they carry (24 December 2026).** [Place of a photo needs its own permission](https://developer.android.com/training/data-storage/shared/media),
[photo picker](https://developer.android.com/training/data-storage/shared/photo-picker), [SigLIP 2](https://huggingface.co/google/siglip2-base-patch16-224),
[SmolVLM2](https://huggingface.co/HuggingFaceTB/SmolVLM2-500M-Video-Instruct), [VisionPsy2](https://huggingface.co/qvac/VisionPsy2-850M),
[MiniCPM-V 4.7 1B](https://huggingface.co/openbmb/MiniCPM-V-4.7-1B), [Qwen3.5 0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B),
[Florence-2](https://huggingface.co/microsoft/Florence-2-base), [MobileCLIP2 licence](https://github.com/apple/ml-mobileclip).

---

## 27. What cannot be promised

- **Ticket status by itself** needs either a private data service or one tap from you; the railways offer no open one.
- The chart times come from newspapers quoting the circular; the circular itself could not be opened.
- **Position with everything switched off** cannot be known; then Saarthi asks once.
- Prices and phone numbers from the web are as good as their date; they are always shown with it.
- Instagram takes at most 20 seconds as a story from another app.
- One music licence page could not be opened; each track's licence is read before it goes in.
- Train against bus from speed alone is uncertain without a ticket or a railway line nearby.
- Bluetooth, notifications, camera and video speed can only be tried on your phone.

---

## 28. Plugins and skills for the work

Already there and enough for most of it: Flutter, Dart and Flutter, Superpowers, VectorLab UX, Design Superpowers, UX
Superpowers, Firebase, Playwright, Context7, Figma.

| Add | From | Why | How |
|---|---|---|---|
| **Sentry** (plugin and connector) | Sentry, official | I can see crashes and server errors from real phones myself instead of asking you for logs. Needs a free Sentry account | claude.ai, Plugins |
| **Frontend Design** | Anthropic, official | One skill, no hooks; better mock screens and pages for you | claude.ai, Plugins |
| **Design** | Anthropic, official | Critique, interface wording, accessibility check. Its extra connectors can stay off | claude.ai, Plugins |
| **Google Maps Code Assist** | Google, official | Current Maps documentation while I build the map | claude.ai, Connectors, custom: `https://mapscodeassist.googleapis.com/mcp` |
| **Android skills** | Google, official, Apache 2.0 | Performance, profiling, camera and build upgrades. Nothing for location or notifications | I can switch it on in the repository's settings if you agree |
| Backend Performance Review | Community | One skill, no hooks; useful when many people use the server | claude.ai, Plugins, optional |

Not worth it: Security Guidance (good, but works only through forced hooks, which you did not want; a security review
is built in), Code Review (built in), Android Emulator QA (no emulator in the cloud), Google Cloud Storage (only if
files move there), Kotlin language server (small gain).

---

## 29. What is needed from your side

| What | For | Cost | When |
|---|---|---|---|
| Your word to start | Everything | | Now |
| `GOOGLE_MAPS_SERVER_KEY` with Places (New) and Routes switched on | Near me, place card, directions | Free amounts are enough | R1 |
| A Gemini key from a project with billing, as `GEMINI_PAID_KEY`, and the monthly limit | Good answers | Suggested ₹1,000 a month | R2 |
| `DEV_ACCOUNTS` in the server settings | Developer section only for you | | R3 |
| Yes or no to RailRadar, `RAILRADAR_KEY` | Automatic ticket and train status | Free for 500 calls a month (non-commercial use only), then ₹999 a month | R4 |
| `YOUTUBE_API_KEY` | Videos in guides | Free | R7 |
| 15 minutes: mark 50 zones and 60 answers right or wrong | Measuring instead of guessing | | R2, R7 |
| Facebook App ID (from developers.facebook.com) | Opening Instagram stories directly; without it the normal share menu is used | Free | R10 |
| `VIATOR_KEY` | Bookable tours | Free | R9, optional |
| A few of your own trip photos | Judging the templates | | R10, optional |
| The phone checks after each release | Bluetooth, camera, notifications, speed cannot be tested in the cloud | | Each release |

All keys go into GitHub secrets and the `settings` workflow as before, never into chat or code.

---

## 30. Decisions taken by the owner (23 December 2026)

1. **Order**: as listed.
2. **Answers**: free models only. The three lanes stay, filled with the free models that do each job best; there is no
   paid lane and no monthly limit.
3. **RailRadar**: use the free 500 calls a month, then decide. The server counts them and stops before the limit.
4. **Learning**: always on, without a question at the start. The page "What Saarthi thinks you like" with pause and
   delete stays, and nothing is learned about anyone under 18, because the law forbids it.
5. **Girl and boy profile**: different from the start, in taste as well. The first values are small steps, fade as the
   person's own signals come in, and Saarthi never says "because you are a girl".
6. **Raw positions**: 30 days on the server, then only places and times.
7. No Facebook App ID: pictures and videos go through the phone's normal share menu.
8. No Google Maps Code Assist connector.

Wishes added the same day, all part of 3.2: the itinerary on the map by day with a long press to add any point and
"Clear trip" with Undo; Home buttons that do what they say; one tidy list of city guides that are really filled; a new
tour that points at the right thing and lets people try the swipe; free models of every kind (section 23), trained and
tested on large data on the owner's laptop (23.3).

---

### 30.1 When a trip slips (26 December 2026)

A missed train, a closed road, a day more somewhere: the whole plan moves by days, in one step.

| Where | How |
|---|---|
| Trip page, menu, "Move the dates" | How many days later or earlier, everything ahead or from a day on, with Undo |
| Chat | "Postpone the trip by two days", "we stay one day more here": one proposal with every change, kept with one tap |

The same rules on both sides (`trips/plan.py shift`, `shift_sheet.dart shifted`): times stay; what is over stays; the stay and the town
they are in get longer or shorter instead of moving; tickets and other bookings keep their date until they say it was changed, and the
chat names them; nothing moves into the past.

### 30.2 Where the phone is, and when a score is an alarm (26 December 2026)

- **A radio tower out of reach is refused.** A tower at least 20 km from an exact position (100 m or better), and farther than anybody could
  have come since then (250 m a second), says nothing about where they are: its entry is wrong or old. It neither moves them nor makes the old
  position look fresh. This is asked first, before the size of the circles is compared.
- **An estimate is no alarm.** Without internet the phone goes on with its own estimate, starting from the server's last score (at most 3
  hours old, at most 10 km away; it survives a restart). When the number falls because it is now an estimate, nothing rings. It rings when a
  danger zone is the reason.

## 31. Asking the guide without internet: found by meaning (26 December 2026)

Word search over long passages gave wrong answers ("is it cold there in December" brought a passage about another town). The guide
on the phone, its pages and its map stay as they are; a second small file comes along with it.

**How it works**

| Step | Where | What |
|---|---|---|
| Cut | Server, `kb/vectors.py`, whenever a guide is published | Every guide becomes single statements that stand by themselves: key points, sentences, tickets, hours, tour facts, manners, arrival, fares. Lists and distances no sentence says are written from the data |
| File | Server | Each statement, under "town, place or part", becomes 256 whole numbers with EmbeddingGemma 2 (270M, Apache 2.0). What did not change is taken over from the last file |
| Try | Server | The file is asked for its own prices, hours and ways; below 60 % found it is kept back and the last one stays |
| Fetch | Phone, `guide_sync.dart` | `GET /v2/cities/{id}/kb/vectors`, 3 to 280 KB a town |
| Ask | Phone, `guide_vectors.dart` | The same model (165 MB, "Guide search") turns only the question into numbers; all statements are compared, some milliseconds |
| Choose | Phone, `guide_answer.dart` | Towns named in the question only; else where they are and where the trip goes come first |
| Say | Phone, `alone.dart`, `local_llm.dart` | See below |

**What is shown.** A phone whose model writes at least 8 pieces a second with the first word within 4 seconds lets it write from
the statements found. A slower one shows the guide's own statements at once. Under every answer from the guide stand "Write an
answer" (the model, from the statements found) and "More from the guide" (what else came close). Where the match is not sure, the
closest statements stand there at once and the model then writes below them without being asked: it reads the question better than
the search does. What stands there never changes. An answer of the model says that it is one.

**What a small model may say.** Only sentences that hold no number the statements do not have, and that do not claim something about
a word of the question the statements never mention. "The guide does not say this" ends the answer. The same sentence twice ends it too.

**What holds everywhere.** About a hundred statements for travelling in India (health, first aid, water, money, manners, trains,
rules, helplines), each checked by hand against its source, come as a guide of their own (`kb/basics.py`, city number 0). They are
filed under the questions people ask, may answer beside any town, and only when they fit well. What changes by the hour (scores,
running trains) says that it needs internet. First aid also stands under the answer that shows 112. With internet the chat gets the same
statements (`kb/everywhere.py`): found beside the first look at a message, at most three, only sure ones. Before, the phone knew that
nothing comes back for a missed train and the server's model guessed.

**Help in a town ahead.** "ATM near the railway station of Jaipur" is answered from the guide of that town: its services, counted from
the place they name (a sight, the station, the bus stand) or from its middle. The guides hold no places to stay: then the phone says
so in one line, with what is booked there.

**When it is sure.** Asked through the phone's own code, standing in one of the towns and with no trip: 119 questions in English,
Hinglish, Hindi and Marathi the rules were made with, then 40 new ones read by hand. A statement can be about the right place and
still not say what was asked ("are dogs allowed in the park"). How close it is tells that better than its lead over other
statements or over the bare name of the place.

| Closeness of the first | Rule |
|---|---|
| 0.83 and more | Shown as the answer: 80 questions, all right |
| 0.74 to 0.83 | "The closest the guide comes to this": 55 questions, 43 right. A town they neither named nor are in nor go to needs 0.76 |
| below | "I found nothing about this in the guides on your phone", or the model from what it knows: all 14 questions of the first set no guide can answer end here |

**What was compared** (105 questions a guide can answer, about twelve guides)

| Way | Right first | Among three |
|---|---|---|
| EmbeddingGemma 2 on single statements, 256 numbers (3,700 statements) | 90 | 101 |
| Words (BM25) | 62 | 70 |
| Words and meaning mixed by rank | 82 | 92 |
| BGE-M3, 2.2 GB | 77 | 89 |
| The best twenty read again by a reranker, 2.3 GB | 86 | 98 |
| Lists filed only under what people ask | 82 | 93 |
| **The same with manners, what to look for, time needed and the rest of the tours and arrivals (4,200 statements)** | **92** | **103** |
| That, with questions written ahead and filed as well | 92 to 95 | 102 to 103 |

A sentence of a section that speaks of exactly one sight is filed under that sight as well ("Adult admission: 100" said under
"Tickets" of the town is the price of its palace, about 120 sentences in twelve guides). The 105 questions stay where they were (90 / 102);
questions that name a sight now find its price, its hours or that it is closed first, and as sure ones (16 tried).

So there is no word search, no reranker and no second model: what was missing was not a better search but the rest of the guide. Read for it: headings added to each piece help most
(arXiv 2504.19754); questions written ahead help long dry passages and not short ones (2607.29402); told to say "I do not know",
a model of 1B does it 2 % of the time (2606.00683) and answers from wrong notes in most cases (2608.22228), which is why the
search decides what is unknown and weak matches never reach the model.

**"This temple" and "the toy train".** What they stand at gets its name put into the question ("yeh mandir kisne banaya" is asked as
"<the temple> kisne banaya"); only "tell me about it" shows its card. When a train, bus or flight goes is answered from the plan when it
holds such a ride: a named town means the ride there, "from" the one from there, the toy train is the one between two towns of a mountain
railway. "Where do we go tomorrow", "Sunday ka plan" or "29 Dec" tell that day: by the clock, what can be done at any time, the bed.

**Names a small model adds.** A name that stands neither in the statements nor in the question ends the sentence before it, at the last
part that is whole ("sacked by the Portuguese"). In about 900 kept answers of fifteen models this touched three.

**Danger comes before all of it.** "A snake bit my friend what to do" once brought a day plan: the emergency words knew neither
bites nor fainting, breath, drowning, fire or a missing child, and every "what to do" was a wish for ideas. The words now stand in
one list on both sides (`intel/chat/danger.py`, `danger.dart`) and are tried with the same sentences (`Backend/test/danger.json`:
English, Hinglish, Hindi, Marathi; words about avoiding, history or other people are no emergency). Without internet the answer
shows 112, where they are to say it on the phone (place, town and coordinates when they are exact), and first aid from the travel
basics. "What to do" is a wish for ideas by itself or for a place or time; behind something that has happened it asks for advice.

**The safety score without internet** goes on from what the server said last (three hours, ten kilometres) and counts only the
zones that are different where they are now. Losing the signal makes no place more dangerous, and neither does the night alone. The
server's last score is kept on the phone, so this also holds after Android has started the guardian anew.

### 31.0 What is seen while the phone answers (26 December 2026)

A model on a slow phone needs ten to forty seconds: it is loaded, reads the statements, then writes. Three dots do not say whether that is
still going on. So one quiet line says it, with a small breathing icon and a few words that change softly:

| What happens | The line |
|---|---|
| The plan and the guides are searched | Looking on your phone |
| The model is taken into memory (first question only) | Waking the model on your phone |
| It reads what it was given | Reading the guide, about 15 s |
| It writes | Writing |

- The seconds are those measured on this phone with this model, rounded up to five; below five seconds none are named.
- What is found within half a second shows no line at all. Under the guide's statements the line stands where the model's words will come,
  below the same thin rule, so nothing jumps when they arrive.
- Where words come from ("From the ... guide on your phone") is a small caption with an icon, not a sentence of the answer. The model's part
  is set off by the rule and its own caption: "By the model on your phone, may be wrong".
- Without animations the icon stands still; a screen reader is told each step.
- "This temple" and "this place" are replaced by the name of the sight somebody stands at, once for all: for the statements shown, for
  "More from the guide" and for what the model reads. A model is given no statement about another sight.

### 31.0.1 How long a model stays in memory (26 December 2026)

Opening a model takes a slow phone five to ten seconds; a new conversation with an open one takes next to nothing. The library and LiteRT-LM
both say: open it once, start a session per question, close it when the feature is no longer used, never while it writes. One place decides
that for the model that writes and the one that searches the guides (`engine/model_lifecycle.dart`):

| Where somebody is | What happens |
|---|---|
| Enters the chat without internet | The search model opens (165 MB, about a second): nearly every question needs it |
| Types or speaks the first letters | The writing model opens, so it is ready when the question is sent. Not in battery saver, nor after it failed |
| Stays in the chat | Both stay. After ten minutes without a question they go |
| Goes to another page, or the internet is back | They go after one minute: looking at the map and coming back costs nothing |
| Goes to another app, or the screen goes dark | They go after thirty seconds, an answer being written is finished first |
| Android says memory is low | Outside the chat they go at once. In the chat they stay: opening the model causes that note itself |
| Chooses, removes or frees a model by hand | The running answer is ended, then the model is closed |

- Only entering the chat does not load the writing model. The plan, the fixed phrases and sure statements answer most questions without it,
  and it takes up to 2 GB beside the guardian and the SOS mesh, which run in the same process.
- Android no longer sends the running memory notes since version 14 and calls them ineffective. While a foreground service runs in the
  process it does not say either that the app left the screen, so the app goes by its own clock.
- Before, any such note freed the model, on phones up to Android 13 after nearly every answer; and a second watcher did not know when an
  answer was being written.

### 31.1 The models the phone may choose from (26 December 2026)

The engine's catalogue offered some thirty builds, many of them a year old. Sixteen models were tried on a laptop with the engine's own
runtime, thirteen of them with 53 questions of travellers: 26 the guide's statements answer (asked once as a sure match and once as an unsure one), 10 the
statements do not answer, 17 about India without any statements. An answer counts when it names what the statement says and nothing else.

| Model | Size | Guide, sure | Guide, unsure | Says it does not know (of 20) | General (of 17) | First word, pieces a second |
|---|---|---|---|---|---|---|
| LFM2.5 350M | 248 MB | 19 | 9 | 13 | 6 | 0.5 s, 43 |
| Qwen3 0.6B, no thinking | 347 MB | 23 | 21 | 17 | 7 | 1.1 s, 23 |
| **Qwen3.5 0.8B, mixed 4 and 8 bit** | 487 MB | 23 | 19 | 15 | 7 | 0.7 s, 64 |
| **LFM2.5 1.2B** | 736 MB | 23 | 16 | 16 | 8 | 1.0 s, 38 |
| Qwen3 1.7B | 977 MB | 23 | 21 | 17 | 9 | 2.3 s, 13 |
| **MiniCPM 1B** | 1.2 GB | 25 | 25 | 15 | 10 | 2.3 s, 21 |
| **LFM3 1.7B** | 1.4 GB | 25 | 23 | 18 | 10 | 1.7 s, 17 |
| **Gemma 4 E2B** | 2.5 GB | 25 | 26 | 20 | 11 | 0.9 s, 20 |
| *Left out:* Bonsai 1.7B | 766 MB | 22 | 16 | 13 | 8 | 2.6 s, 8 |
| *Left out:* Qwen2.5 1.5B | 1.6 GB | 24 | 18 | 14 | 8 | 1.9 s, 14 |
| *Left out:* LFM2.5 2.6B | 1.7 GB | 4 | 1 | 20 | 7 | 11.4 s |
| *Left out:* SmolLM3 3B | 2.0 GB | 22 | 17 | 18 | 13 | 4.3 s, 7 |
| *Left out:* Qwen3.5 2B | 2.1 GB | 24 | 20 | 17 | 11 | 2.8 s, 14 |

Out before the last round: Gemma 3 1B (invents most of all), LFM2 700M, LFM2.5 230M. Gemma 4 E4B is too large for that laptop; it is
offered to phones with 12 GB and more and rated a little above its sister. The numbers stand with each model (`measured_models.dart`), so
the app chooses by what was measured and not by what a name promises.

- **Levels.** From the strongest a phone can run downwards, each level weaker than the one above and better than the fastest; a level
  nothing is left for is not shown. Suggested is the strongest that takes at most a third of the memory and writes six pieces a second.
- **What a small model is not asked.** Without statements the small ones are right in 6 to 10 of 17 questions. So where no guide on the
  phone speaks of it, the phone says so and "Let the model try" stands below. Jokes and small talk it may do by itself.
- **Languages.** Asked in Hindi, Hinglish or Marathi with the right statements before them, the models below two billion wrote wrong
  prices and hours when they answered in that language, and right ones in English (9 to 11 of 12). So they answer in English there. The
  smallest does not understand such questions and is not asked. The phone's own words, dangers and phrases stay in the language asked.
  Gemma 4 E2B got 12 of 12 in either way, so it answers in the language of the question.
- **Photos.** Eighteen questions about free pictures and drawn signs: nine to read (a sign, a ticket board, a menu, a timetable, temple
  rules, a milestone), nine to see. SmolVLM2 500M (363 MB) read 6 and saw 7, and said "Yes, you can take photos inside" to a board that
  forbids it: left out. **Qwen3.5 0.8B with eyes** (1.3 GB) got 9 and 9, **MiniCPM 1B with eyes** (1.7 GB) 8 and 9, Gemma 4 E2B 9 and 8.
  So there is a model that looks at photos for phones on which Gemma 4 does not fit. A small one is told less: with the long instructions
  it added lists nobody asked for.
- **Licences.** Apache 2.0, and the LFM Open License (free below ten million dollars of yearly revenue). The app points to the makers'
  files and hands out none itself.

### 31.2 A chat that has grown long (26 December 2026)

One chat can hold answers of the server and of the phone. A model on the phone reads 1,000 to 4,000 tokens at a time, takes seconds for each
thousand, and is put off by what does not matter. So nothing is summed up and nothing is simply cut: what was said is **found again by its
meaning**, and as little as possible of it is read.

**What others found.** Models given only the exchange that matters answered 70 % right, given the whole history 54 %; unrelated history alone
cost 16 points (https://arxiv.org/html/2610.14952v1). A question together with its answer is the best unit to file
(https://arxiv.org/html/2604.11628v1, https://arxiv.org/html/2410.10813v2). None of them tested models as small as ours, so it was measured
here: an invented chat of 40 exchanges, 42 questions that look back (English, Hinglish), 30 new ones, 10 about things never said.

| Finding the exchange | right first | among three |
|---|---|---|
| Words only | 29 | 33 |
| Meaning, one filing per exchange | 35 | 41 |
| Meaning plus a tenth for rare words in common (built) | 39 | 42 |

| Answering from it | right of 42 | says "not talked about" when so, of 10 |
|---|---|---|
| Saying it again, word for word (built) | 38 | |
| Gemma 4 E2B | 34 to 36 | 6 to 10 |
| LFM2.5 1.2B: one exchange, two, three | 27, 21, 20 | 10 |
| Qwen3.5 0.8B | 16 to 19 | 6 to 9 |
| Gemma 3 1B | 7 to 12 | 9 to 10 |

**On the phone** (`chat_memory.dart`, `known.dart`, `follow_up.dart`):

- When a chat is opened and after each answer, while nobody types and no model writes, each exchange is filed by the model that already
  searches the guides: 256 bytes in the chat's own database, deleted with the message. Until then its words find it. On a slow phone of 2020
  one exchange is filed in half a second, a question in 0.6 s, and the search itself takes under a millisecond (0.1 s for 300 exchanges the
  first time).
- What is no answer ("with internet I can look it up", "nothing in the guides") is not filed, not quoted and not handed to the server.
- "Which hotel did you suggest?" gets what was said about it, in the same words, as a plain answer. Which part of the chat it was taken from is
  not shown: no quote, no time, no "from this chat" (the owner, 26 December: the traveller does not need to see it). Only when it is not in this
  chat are the other chats of the phone looked through. Not found is said plainly, also when they name a place the chat never spoke of ("which
  museum in Delhi" after a talk about Udaipur). Under 0.80 the answer begins with "I think you mean this:".
- Below such an answer a small model writes only when it is asked to ("Write an answer"): from the same lines it was right less often.
- A short question that leans on what came before ("ticket price?", "and in Shimla?") is made whole from the last question that stood by
  itself, before anything is searched. One that has its own subject ("nearest ATM") stays as it is: glued together, two of eight still found
  their place, alone six did. The same short question asked earlier about another place is not taken for an answer to it.
- Of a text of more than 60 words only its question is compared with anything (the last sentence with a question mark, else the last one);
  the whole text goes to the model. A page of a diary that mentioned "a small shop" had been answered with the nearest chemist.
- A new question is answered by the guide, not by the chat, unless the chat surely has it (0.80) and the guide does not.
- What a small model writes is shown sentence by sentence, without prices, hours and names no note holds. A sentence that only leads on to one
  that was taken out ("Two fit your budget:", "Udaipur?") is taken out with it; if nothing is left, the app says that the model has nothing to
  add.
- A small model reads one old exchange at most. A larger one gets the last six messages and what was found further up.

**How much a model reads** (`local_llm.dart`). The model's own tokenizer counts it. There are several prompts from full to lean; the first
one is taken that leaves room for the answer and can be read within 25 seconds at the speed measured on this phone. The question itself is
shortened last, in its middle, and the answer says so. If the model still refuses, the next leaner prompt is tried, not the error shown.

**The page itself.** A list that opens at its end built every message above it first: 11 seconds for 80 messages in a debug build, growing
with each one. The chat is now two lists that meet above the last screenful, so only what is seen is built, however long the chat. It ends
where its last answer ends; no room is kept below for the next one (the owner, 26 December). While an answer is written the chat follows it
line by line until its question reaches the top, then it stands still and the arrow leads on. Only an answer that begins with buttons for an
emergency gets free room below: its words must not push "Open SOS" away under a finger.

**Going between phone and server** (`hand_over.dart`). What the phone answered goes along with the next question asked online, but not when
the answer holds something they keep to the phone (contacts never; trip, position and the like only when they always share it). The server
then knows only that something was answered there.

**Memory** (`memory_room.dart`). Before a model is opened, the free memory is compared with what it needs (measured: a 0.8B model 750 to
960 MB, a 1.2B 850 to 1,320; what is read costs more than the size of the window):

| Free memory | What happens |
|---|---|
| Enough | Full window, loaded while the question is typed |
| Tight | Window of 1,024 tokens, loaded only when it is needed |
| Too little | Pictures and the search model are let go and it is looked at again; if that does not help, the phone says that it is short of memory and answers from guides, plan and phrases |

If Android had to end the app for want of memory while a model was open, it says so at the next start (`ApplicationExitInfo`,
https://developer.android.com/reference/android/app/ApplicationExitInfo ); that model then keeps to the small window. The guardian and the SOS
mesh live in the same process, so a model must never be what ends it.

**On the server** (`chat/recall.py`): the last 10 messages word for word, a running summary, and up to three old exchanges found by meaning
(before: by words only). The same exam through it and a real database: 37 first, 42 of 42 among three, 0.05 s each. The phone hands in what
it answered without internet with the next message, once; from then on it is part of the chat there too. For "which hotel did you tell me
about last week" the other chats are searched as well.
