# LHS Life — Architecture

How the app is put together, from the outside in. For what it must do, see
[REQUIREMENTS.md](REQUIREMENTS.md); for how it's checked, see [TESTS.md](TESTS.md).

---

## 1. The big picture

```
                CalendarWiz iCal feed (the school's public calendar)
                                 │  HTTPS, on launch / foreground / pull
                                 ▼
┌──────────────────────────── LHS Life (iPhone · iPad · Mac) ─────────────────────────────┐
│  CalendarStore ── events + bell schedules ──► ScheduleEngine ("what period is it?")     │
│       │                                            │                                     │
│       ├─► Events tab, header, Siri/Shortcuts       ├─► Live Activity (start / end)       │
│       ├─► NotificationService (all reminders, local)                                    │
│       └─► SharedStore (App Group) ──► widget extension                                  │
│                                                                                          │
│  Lunch · PowerSchool · Schoology ── embedded WKWebViews                                  │
└──────────────────────────────────────┬──────────────────────────────────────────────────┘
                                       │ bell times (no device ID) │ problem reports
                                       ▼                           ▼
                         Cloudflare Worker ("APNS Worker.json")  ── /status page
                                       │ one broadcast per bell
                                       ▼
                         Apple Push Notification service ──► every card on the channel
```

**The app is self-contained.** Everything a student sees is worked out on the
device from the public calendar. There are no accounts and no analytics. The
only server is the optional Cloudflare Worker, which exists because a Live
Activity can't wake itself at 8:55 to say "next period" — something has to
push to it.

Targets:

| Target | What it is |
|---|---|
| `LHS Life` | The app. iOS 17+; Live Activities need iOS 18. Runs on Apple silicon Macs as an iPad app. |
| `LHS WidgetsExtension` | The Live Activity UI (Lock Screen + Dynamic Island). Home Screen widgets and the control widget exist but are **switched off** in `LHS_WidgetsBundle.swift` — mixing them with the Live Activity once stopped it from appearing on device. |
| `LHS LifeTests` | Unit tests. See TESTS.md. |
| `APNS Worker.json` | The Cloudflare Worker. JavaScript, despite the extension. Not built by Xcode. |

---

## 2. Source layout

```
LHS Life/
├── LHS-LifeApp.swift          app entry; foreground hooks; notification delegate
├── AppConstants.swift         Worker URL + secret, broadcast channel IDs, App Store ID
├── Models/
│   ├── CalendarStore          the central store: events, bell schedules, refresh
│   ├── SchoolEvent            one calendar event + derived facts (category, home game, holiday…)
│   ├── BellSchedule           a day's periods + ScheduleType
│   ├── UserSettings           every preference; iCloud sync for identity, not alerts   [shared]
│   ├── PeriodConfig           a period's name, color, on/off                           [shared]
│   └── ScheduleActivityAttributes  the Live Activity's data contract                   [shared]
├── Services/
│   ├── ICalService / ICalParser        fetch + parse the feed (RFC 5545, no dependencies)
│   ├── BellScheduleParser              bell times from event text (three formats + finals tables)
│   ├── ScheduleImageParser             bell times from a posted PICTURE (Vision OCR)
│   ├── CacheService                    last good feed on disk, for instant launch
│   ├── NotificationService             every local reminder
│   ├── LiveActivityService             start / end / reconnect / preview
│   ├── BellReporter                    today's bell minutes to the Worker (no device ID)
│   ├── InstallInfo                     install ID, build, iOS version, APNs environment
│   ├── BellTransitionService           on-device fallback push at each bell (BGTask)
│   ├── IssueReporter                   once-a-day problem reports to the Worker
│   ├── EmbeddedWebState                WKWebView lifecycle for the three web tabs
│   ├── RemindersService                homework → Apple Reminders
│   ├── SystemCalendarService           "Save to Calendar" (write-only access)
│   ├── AppIconService                  holiday icons by date
│   ├── ReviewPrompter                  when to ask for a rating
│   └── DataResetService                Delete All Data, including web logins
├── Utilities/
│   ├── ScheduleEngine         pure "what period is it?" function            [shared]
│   ├── BellScheduleDetector   keyword rules: schedule type, holiday, etc.   [shared]
│   ├── PathwaysService, ServeAThonService, ClassOrientationService, APExamService
│   │                          special days that depend on the student's grade
│   ├── SharedStore            App Group bridge to the widget                [shared]
│   ├── ColorPalette, DateHelpers, HapticEngine, LHSLogger, DebugClock
├── AppIntents/                Siri phrases, Shortcuts actions, snippets
├── UI/
│   ├── AppTabContainer        root: picks iPhone or iPad layout; app-wide alerts and cards
│   ├── DesignSystem           every color, font, spacing (LS.*), animation
│   ├── iPhone/                PhoneLayout, PhoneTabDock, PhoneHeader
│   ├── iPad/                  iPadRootView, iPadRail
│   ├── Tabs/                  EventsTabView, MapTabView, thin web-tab wrappers
│   ├── Settings/              SettingsSheetView, PrivacyPolicyView
│   └── Shared/                header, banners, cards, sheets, overlays
├── Assets.xcassets            shared with the widget extension
├── IconPreviews.xcassets      app-only; GENERATED at build time (see §10)
└── Resources/PRIVACY.md       shown in the app and linked from the App Store

App Icons/                     the four Icon Composer files (Classic + holidays)
└── Artwork/                   source art (pumpkin, poinsettia, cornucopia); not built
Scripts/render-icon-previews.sh  renders the in-app icon pictures (build phase)
```

`[shared]` files compile into both the app and the widget extension (target
membership is set in the Xcode project). Code that only the app may run is
fenced with `#if !WIDGET_EXTENSION`.

---

## 3. State and observation

- Everything observable uses `@Observable`. Views read exactly the properties
  they use, so a change re-renders only the views that read it.
- `CalendarStore` and `UserSettings` are created once at the `App` level and
  passed down with `.environment(...)`. Each also has a `.shared` instance for
  services, App Intents and the widget — the same object, not a copy.
- Services are `@MainActor` singletons (`LiveActivityService.shared`,
  `AppIconService.shared`, …) or static enums (`NotificationService`,
  `IssueReporter`). Heavy work leaves the main actor explicitly: OCR runs
  `@concurrent`; network calls are `async`.
- Sheets re-inject the environment (`.environment(store)` …) because on macOS a
  sheet doesn't inherit it.

### Settings storage

`UserSettings` lives in the App Group's `UserDefaults` so the widget can read
it. Changes are held in memory and written by `save()`.

**iCloud sync is deliberately partial.** Identity follows the person — class
names and colors, graduation year, sign-in approval. **Alerts stay on each
device** — every reminder toggle and time, ASB days, and Live Activity mode —
because a reminder belongs on the phone in your pocket, not also on the Mac and
the iPad.

**One-time migrations** (`applyFeatureDefaultsOnce`, versioned) let an update
change a default for existing users exactly once — e.g. turning Live Activities
to Every Day — without overriding anyone who changes it back.

---

## 4. Calendar pipeline

```
launch ─► CacheService (instant)      ┐
foreground (30 s floor)               ├─► CalendarStore.refresh()
pull-to-refresh on the day view       ┘
        ICalService.fetch  (one retry after 3 s on a connection problem)
        ICalParser          → [SchoolEvent]
        applyEvents → ScheduleResolver → for every day, ONE of:
             trusted schedule     BellScheduleParser (posted text, any format)
                                  or a cached picture reading, passed by
                                  ScheduleValidator
             unreadable           a posting that couldn't be read → ScheduleProblem
             nothing              no posting (or a holiday)
             built in             the serving grade's Serve-a-thon day,
                                  Senior Presentation, per-grade finals
        applyImageSchedules → unreadable days posted as a picture: download,
                              OCR, validate; a good reading replaces the problem
        IssueReporter       → every unreadable day from today on
                              (schedule_unreadable) + anything else that failed
        NotificationService → reschedule every reminder from the new data
        SharedStore         → widget copy
```

- **Bell schedule formats.** CalendarWiz descriptions arrive as stacked tables
  (one value per line), one-row-per-line text (`8:00 — 8:40 ..... First
  Period`), HTML finals tables covering several days, or just an image.
  `BellScheduleParser.read` returns `[BellSchedule]` because one finals
  event fills in several days, plus the days it could tell it read wrong.
  A finals table is read whole: every period it names must come out with
  times on some day, or every day of the table is unreadable
  (`FinalExamParser.TableResult`). A header's weekday corrects a typo'd
  date.
- **Read, never guess.** `ScheduleResolver` (pure, so a whole year of the
  real feed runs through it in a test) never fills a day with a stand-in. A
  posting is checked by `ScheduleValidator` before anything uses it: every
  period it declares ("Regular Schedule (1-7)", "(1,3,5,7)", "(2,4,6)") must
  be there — or, without a declaration, the usual set for its type — and no
  block may end before it starts, repeat, fall outside 5 AM–6 PM, start
  before the row above it ends, or run long (a class over 3 hours, lunch or
  break over 75 minutes). A day
  that fails is **unreadable**: `ScheduleEngine.DayState.unreadable`, which
  every switch over day states must handle. The header says "Can't read
  schedule" and opens the La Salle calendar (`AppConstants.schoolCalendarURL`,
  lasalleyakima.org/events); the day view shows the same, with a link; no
  Live Activity starts; reminders built from bell times (late start, school
  starts, Live Activity nudges, different-schedule) skip the day because it
  has no schedule; Siri says so; the time Shortcuts actions stop with an
  error rather than return nothing (an alarm automation would read "nothing"
  as no school); "Next class" homework counts the day as a possible meeting.
  This replaced "floor rules" that filled such days with the standard
  Regular, Odd or Even Block times, Regular on Professional Dress days and
  for grades not serving at Serve-a-thon, and last year's Mass of the Holy
  Spirit times.
- **Postings vs. mentions.** `SchoolEvent.hasBellSchedule` matches any mention
  of "schedule" or "period" and decides what's worth trying to parse; only a
  real posting (Schedules category, a schedule title, or four or more times in
  the description) can make a day unreadable.
- **Picture schedules.** `ScheduleImageParser` runs Vision text recognition on
  the CPU, off the main actor, only for days still unreadable from text.
  Readings are validated like any parse and cached per image.
- **Event facts** are derived, not stored: `SchoolEvent` computes category,
  `isHomeGame`, `sport`, a time parsed from the title for "all day" games, and
  `isHoliday` (Schedules-category events only — an event titled "Christmas
  Wreaths" once made a school day a holiday).

---

## 5. Schedule engine

`ScheduleEngine.state(for:schedule:settings:isPathwaysDay:isHoliday:)` is a pure
function: a date, a day's schedule and the student's settings in; a
`ScheduleState` out — `dayState` (`beforeSchool`, `inSession`,
`betweenPeriods`, `afterSchool`, `noSchedule`, `pathwaysDay`, `holiday`), the
current and next slot, progress and time remaining. Disabled periods are
skipped; Break and Lunch always show.

`CalendarStore.todayState(at:)` memoizes the day-level flags (holiday,
Pathways) per day key, so the per-tick cost is just the pure function.

`CalendarStore.schoolDay(on:)` answers "when does school start and end for
this student on this date?" — used by the Shortcuts value actions so a shortcut
and the app can't disagree.

---

## 6. UI structure

`AppTabContainer` branches once on width class, not device: regular width
(iPad, and an unfolded iPhone Duo if its inner display reports regular) gets
the rail, compact gets the phone layout. It publishes the choice as
`\.usesRailLayout` and the screen's top safe area as `\.screenTopInset` (near
0 on iPhone Duo's outer display, whose status bar runs down the side), so
views follow the layout on screen rather than `userInterfaceIdiom`:

```
Compact: PhoneLayout                        Regular: iPadRootView
  PhoneHeader: ScheduleHeader + back,         iPadRail: next bell, tabs,
    phone, map, settings                        Settings; Homework floats
  PhoneTabDock: native TabView (iOS 26+)      ScheduleHeader + back over
    or custom capsule (17–25)                   the selected tab
```

App-wide layers on top of either layout: the launch screen, the holiday icon
card (`AppIconIntroOverlay`), the homework
popup, the easter egg, and the confirmation overlay.

**Header** (`ScheduleHeader`): a bar in a top safe-area inset, shared by both
layouts. Time left on top ("22 min left"), the next class underneath ("Next:
Chemistry"), the screen's buttons on the right, and a line filling through the
period in its color. Updates **once a minute, on the minute** — bells land on
whole minutes, so it flips the moment the bell rings — and immediately on
foreground. Debug builds under `-demoClock` tick every second for screen
recordings.

**iPad rail** (`iPadRail`): always visible. Its bell comes from
`ScheduleEngine.nextBell`, a pure function of today's and tomorrow's state: the
next bell today, tomorrow's first if today is done, and otherwise nothing, so a
weekend never shows a bell that could be read as today's.

**Events tab** (`EventsTabView`): a week strip over a day timeline (periods and
events side by side, up to four overlap columns), and a month view one tap
away. Pull to refresh on the day view.

**Web tabs**: `EmbeddedWebState` owns each `WKWebView` and its delegate, so
pages keep loading while their tab is hidden. All three start loading at
launch, after the first frame. Insets use `obscuredContentInsets`
(iOS 26) / viewport insets, never `scrollView.contentInset`.

**Settings** (`SettingsSheetView`): a stock grouped `List` — My Info, My
Classes, App Icon (holidays only), Lock Screen, Reminders (rows that push to a
detail screen), ASB, Map, Sign Out, About.

---

## 7. Live Activities

The card is a `ScheduleActivityAttributes` activity. Its **attributes** hold
the whole day's schedule (fixed at start); its **content state** holds only
`slotStartMinutes`, the minute of the bell the latest push was sent for.

```
foreground ─► LiveActivityService.startIfNeeded
               reconnect to a running card (re-report its bells)
               guards: Live Activities allowed, mode allows today
                       (Every Day / Abnormal Days / Off), iOS 18,
                       school left today, app in the foreground
               Activity.request(pushType: .channel(AppConstants.broadcastChannel))
               BellReporter.report ─► Worker POST /bells
                    {day, minutes: every start and end, environment}
               scheduleEndCheck(at: last bell)
```

- **Broadcast, not per-device.** Every card subscribes to one APNs broadcast
  channel (production or sandbox, picked by `InstallInfo.apnsEnvironment`
  from the provisioning profile). The Worker broadcasts once at every minute
  anyone reported, so a push may be for another student's bell. The widget
  uses the pushed minute when it matches one of its own slots and otherwise
  falls back to the clock, so a stranger's bell just redraws the card
  unchanged. The Worker never learns who is listening: no token, no device ID.
- **iOS 18 only.** Broadcast channels need iOS 18, as does the widget
  extension, so on iOS 17 no card starts and the morning reminder isn't sent.
- **One card per device.** A device can't hold two activities on the same
  channel. The debug dummy, the screenshot demo and the preview start with
  `pushType: nil`.
- **Who moves the card.** The Worker's broadcasts. iOS does not redraw a Live
  Activity at its own scheduled times — a card cut off from pushes keeps
  showing the last slot. `BellTransitionService` is a best-effort on-device
  fallback (`BGProcessingTask` at each bell).
- **Rendering** (`LHS_WidgetsLiveActivity.swift`): `resolveSlot` prefers the
  pushed slot and falls back to the clock. A `TimelineView(.explicit)` holds a
  date 12 h before the first bell, every start, and the last end — the last end
  stops the card from falling back to the before-school view during the final
  class. Countdowns use `Text(timer:)` and `ProgressView(timerInterval:)`,
  which iOS animates for free.
- **Ending.** A broadcast can't end one student's card at their own last
  bell, so from then the widget shows **Done for today** (lightning in LaSalle
  blue, schedule type underneath; "Done" in the Dynamic Island). On device,
  `checkSchoolOver` runs at the last bell (if the app is open) and on every
  foreground — never on a timer, which is what once turned a misread holiday
  into a start/end loop.
- **Schedule changes** (a picture finishing OCR, a calendar edit) replace the
  card, but only from the foreground, since a new card can't start from the
  background.
- **Preview.** A frozen sample card (`attributes.preview`, PREVIEW badge) for
  students who don't know what a Live Activity is. It isn't on the broadcast
  channel and is filtered out of every real-card code path
  (`ScheduleActivityAttributes.realActivities`).

---

## 8. Reminders (local notifications)

All scheduled on device by `NotificationService` after each refresh. Each
function clears its own queue first and checks its setting second, so turning
a reminder off also removes what was already queued. iOS allows 64 pending
notifications per app, so lookahead windows are short (about two weeks).

| Reminder | When |
|---|---|
| Professional Dress | Chosen time; noon or later fires the evening before |
| Late Start | Chosen time, same rule; includes the first class time |
| Home Games | Chosen time; includes the student-section theme when posted |
| ASB | Announcements before first period; Student Store before Break and Lunch, on the student's work days |
| Start Live Activity | Morning nudge on days the card should run; cancelled once it starts, never sent on iOS 17 |
| Abnormal schedule | Morning of an unusual day (`ScheduleType.isUnusual`: not Regular, Odd Block or Even Block), only for students with Live Activities off |
| Class Orientation | Before the student's grade-specific orientation window |

---

## 9. The server (Cloudflare Worker)

One file, `APNS Worker.json`, with KV binding `TOKENS` and a cron trigger
every minute. The Worker acts only Monday to Friday, 6 AM–5 PM Pacific. Its
header comment documents every page and variable. To deploy, paste the file
into the Worker's editor in the Cloudflare dashboard and click Deploy; the
binding, cron and variables are kept.

```
phone ─► POST /bells {day, minutes, environment}
          stored once per DISTINCT schedule: bells:{day}:{hash}  (3 days)
cron, every minute ─► union of today's schedules
          at each bell: ONE update ─► production channel + sandbox channel
          at the day's last bell: ONE end ─► both channels
Apple ─► every card on the channel; each works out its own class
```

- **Bells.** `POST /bells` takes today's or tomorrow's bell minutes. Phones on
  the same schedule send the same list, so it lands on the same key
  (`bells:{day}:{hash}`, a hash of the sorted minutes) and costs no write after
  the first. The minutes ride in KV metadata, so the cron reads every schedule
  with one `list()`. No device ID or token is sent or stored. `environment` is
  accepted and ignored, since every bell goes to both channels. At most 30
  distinct schedules a day are accepted.
- **Broadcast.** Each bell in the union of today's schedules goes out once, to
  production (App Store and TestFlight builds) and to sandbox (Xcode builds).
  A bell counts as sent when production accepts it; a failed one is retried
  for up to two minutes. One "end" at the day's last bell dismisses every
  card. If a schedule runs past 5 PM, no end is sent and the cards retire on
  their own clock. What was sent and Apple's answers are kept in
  `broadcast:{day}` (3 days).
- **No phone limit.** The cost is one push per bell per channel, whatever the
  number of phones, so a whole school fits Cloudflare's free plan.
- **Channels.** Production `JJ+34svREfEAAGpsYJ+BOQ==`, sandbox
  `oikr1cvOEfEAAPYv+t4beg==`. Not secrets; they are in both
  `AppConstants.swift` and the Worker. They don't expire. The **Broadcast
  Capability** is on for the App ID in Apple Developer. **Turning it off
  deletes every channel permanently**; new channels would need an app update.
- **Who is listening.** Apple's Push Notifications Console (Overview →
  subscriptions), production builds only. The Worker stores nothing about
  phones for broadcast.
- **Problem reports.** `IssueReporter` sends `POST /report` at most once per
  device, per problem, per day — only for things the school can fix (calendar
  unreachable, a school day's schedule unreadable, a school site down, a bell
  report refused). Unreadable schedules (`schedule_unreadable`, subject = the
  day) are sent for upcoming days too, and the Worker keeps ONE record per day
  school-wide, written only if absent — one per phone would be thousands of
  KV writes a day. The dashboard marks them on its calendar: every
  unreadable day from today on that phones reported in the last 48 hours,
  with the reason; fixing the posting, or the day on the dashboard, clears
  it. Each report carries the anonymous install ID, app and iOS version
  and a short description. A student's own bad connection is classed as
  `network`, not `server`. Reports expire after 7 days.
- **Pages.** `/health` (open): `broadcast: ok, last 08:55` or
  `broadcast: FAILED …`; watch it with an uptime monitor and alert on FAILED.
  `/status` (and `/`): the dashboard, one self-contained page (no outside
  scripts) in the app's look. Health first, as four tiles: today's bells,
  unreadable days, other problem reports, day fixes; each opens its detail
  on demand. Then a month calendar built from the La Salle calendar, which
  the page loads through `/feed.ics` (the feed streamed through, since
  CalendarWiz sends no CORS headers; the browser parses it, so the Worker
  stays inside the free plan's CPU limit), with unreadable days in red and
  fixed days in blue. Picking a day shows its postings and events and the
  day editor (see Day fixes below). Phone-supplied text is only ever set as
  text. `/status.json?day=` is the same data for scripts.
  `/test-broadcast?env=sandbox|production|both`
  sends one broadcast now and explains Apple's answer; `&minutes=` picks the
  bell, `&end=1` sends an end, which on production also needs `&confirm=yes`.
  Two keys, and neither opens the other's routes. The app's routes
  (`POST /bells`, `/report`, `GET /league.json`, `/overrides.json`, and the
  retired `/register`, `/unregister`) take
  `CLIENT_SECRET`, which ships in the app as `AppConstants.workerSecret`, so
  changing it means an app update. Everything a person opens takes
  `DASHBOARD_PASSWORD` (falling back to `CLIENT_SECRET` until it's set): a
  browser signs in once at `/login` and gets a signed, HttpOnly,
  SameSite=Strict cookie (`__Host-lhs_session`, HMAC of its expiry keyed by
  the dashboard password, so changing that password signs everyone out) that
  is good for a year and only ever authorizes GET requests that another site
  didn't start, plus the League form and day editor posting from the
  Worker's own pages (Sec-Fetch-Site and Origin both checked). Scripts can send the dashboard password as Basic auth or
  `X-LHS-Auth`.
- **Day fixes (app 2.0.1 and later).** When a posting reads wrong or not at
  all, someone opens the day on the dashboard: From the calendar, or Fix
  here, which starts with a "Classes today" switch (off means no bell
  schedule). With classes on, a day that reads fine keeps the calendar's
  bells until someone taps Edit bells; an unreadable day opens straight to
  the editor. Fixed bells are always for everyone: the dashboard patches
  days, it doesn't build per-class schedules. Below that, any
  day can add events the calendar is missing or hide calendar events from
  students (by iCal UID, that day only, display only: bells are still read
  from every posting, and hidden events get no reminders). One KV key, `overrides`; the editor saves with `POST /overrides`
  (signed-in browser on the Worker's own page, or the dashboard password),
  checked with the app's own `ScheduleValidator` rules so a saved fix is one
  the app trusts. The app reads `GET /overrides.json` (its secret) in
  `DayOverrideStore` alongside every calendar refresh, caches it, and
  `ScheduleResolver.resolve(overrides:)` lets a fix beat whatever was parsed;
  added events join `CalendarStore.events` after the schedules are read.
  The editor can fill a day from its posting (a best guess in the page's
  script, to be checked), the usual Regular, Odd and Even times, or another
  fixed day. Days more than 30 days past drop off on the next save.
- **Retired: one push per phone (1.2.0 and earlier).** Those versions
  registered a push token per phone and the cron pushed each at its own bells,
  about 35 phones at most on the free plan. Removed in October 2026 once the
  dashboard showed none left. `/register` and `/unregister` now answer 410, so
  a phone that never updated files a problem report instead of failing
  silently; its card still counts down on its own clock. Its KV keys
  (`token:*`, `registry:devices`, `capacity:observed`) and the variables
  `SUBREQUEST_BUDGET` and `MAX_DEVICES` were deleted in November 2026. The
  namespace itself (LHS_TOKENS, bound as `TOKENS`) is still the Worker's only
  store: `bells:`, `broadcast:` and `issue:` keys, `league` and `overrides`.
- **KV budget.** The cron lists today's schedules on odd minutes only, and
  stops once the day's end has gone out: about 280 of the 1,000 daily lists.
  Each dashboard load spends 1 more.

The Worker URL lives in `AppConstants.workerURL`. Moving the server means
changing it there and shipping an update.

---

## 10. App icons

Classic is the **primary** icon. Holiday icons (Halloween, Thanksgiving,
Christmas) are **alternates**, listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
`AppIconService.holidays` defines each date window; inside a window the App
Icon section appears in Settings and a card offers the icon once per holiday
per year. Switching shows iOS's own confirmation alert — there is no approved
way to switch silently.

**The picker can't show the real icons** — `UIImage(named:)` returns nil for
compiled `.icon` files — so it shows rendered copies. The **Render Icon
Previews** build phase runs `Scripts/render-icon-previews.sh` first in every
build; it re-renders a preview only when its `.icon` changed. It writes to the
app-only `IconPreviews.xcassets` (writing to the shared `Assets.xcassets` would
make the app and widget targets depend on each other), and script sandboxing is
off for the app target so it can read inside `.icon` folders.

**Adding a holiday:** the `.icon` file in `App Icons/` and the app target, its name in the
alternate list, a line in the script's `ICONS` and the phase's inputs and
outputs, and an entry in `AppIconService.holidays`.

---

## 11. Siri and Shortcuts

`LHSAppShortcuts` registers spoken phrases ("What's my next class in LHS
Life?"). Two kinds of intents:

- **Spoken** (`NextClassIntent`, `NextBellIntent`, `TodayScheduleIntent`, …)
  answer with a dialog and a snippet card.
- **Value-returning** (`SchoolDayValueIntents`: start time, end time, schedule
  type, is there school) return a plain `Date`/`String`/`Bool` for automations
  and say nothing.

Navigation intents (`OpenLunchIntent`, …) go through `AppNavigationCoordinator`.

---

## 12. Timers and background work

| What | Cadence | Owner |
|---|---|---|
| Header, rail bell | On each minute | `ScheduleHeader`, `iPadRail` |
| Live Activity end check | Last bell + every foreground | `LiveActivityService` |
| Calendar refresh | Launch, foreground (30 s floor), pull | `CalendarStore` |
| Bell broadcasts | Every minute, Mon–Fri 6 AM–5 PM Pacific | Worker cron |
| On-device bell fallback | One `BGProcessingTask` per bell | `BellTransitionService` |
| Reminder lookahead | ~2 weeks, rebuilt each refresh | `NotificationService` |
| Problem reports | ≤ once per device per problem per day | `IssueReporter` |

---

## 13. Debugging aids

Debug builds only:

| | |
|---|---|
| `-demoClock "yyyy-MM-dd HH:mm"` | Runs the app on a fake, moving clock |
| `-screenshotDemo` | A believable mid-class Live Activity, no server |
| Settings → Debug | Force header text, start dummy/real/demo cards, end cards |

Logging goes through `LHSLogger` (subsystem `lhslife`; categories such as
`liveActivity`, `ical`, `notifications`, `appIcon`). Use `.notice` or `.error`
for anything that must survive into a TestFlight or App Store build's logs.
