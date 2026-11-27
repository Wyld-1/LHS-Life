# LHS Life — Requirements

What the app must do and the rules every change is held to. For how it's
built, see [ARCHITECTURE.md](ARCHITECTURE.md).

---

## 1. Product

LHS Life is the student-built companion app for La Salle High School, Yakima.
It turns the school's public calendar into a live bell schedule, puts lunch
ordering, grades and Schoology a tap away, and reminds students about the
things that are easy to forget.

- **Who:** students first (personal iPhones, school iPads), then teachers and
  staff. Parents can use it as "Not a student".
- **How it's used:** opened many times a day, for a few seconds at a time —
  before class, in the hallway, at lunch. Every interaction has to be instant
  and need no thought.
- **Where:** iPhone and iPad on iOS 17+, and Apple silicon Macs from the App
  Store. Live Activities need iOS 18.
- **Distribution:** free on the App Store. Sign-in is a school email address
  check on the device; there are no accounts.

---

## 2. Principles

A change that breaks one of these is revised before it ships.

### Instant
- Every tap responds within a frame.
- Networking, parsing, OCR and notification scheduling never block the main
  thread or the first frame.
- Launch waits only for the calendar (from cache if necessary), never for the
  web tabs, and the launch screen appears only if loading is actually slow.
- Nothing redraws more often than what it shows can change: the header updates
  once a minute, on the minute.

### Glanceable
- "What period is it, and how long is left?" is answered without opening the
  app (Live Activity) and without tapping inside it (the header).
- The header's top line says how long is left. Its second line says what's
  next: the next class during school, otherwise the next event worth knowing
  about. The current class goes without saying.
- The next bell's clock time is one glance away on every device: the Dynamic
  Island on iPhone, the top of the rail on iPad.

### Right, or quiet
- A wrong schedule is worse than none, and the La Salle calendar is the
  source of truth. Schedules are read — from text or a posted picture — and
  never guessed. A school day whose posting can't be read, or reads as
  incomplete (missing periods it declares), shows "Can't read schedule" with
  a link to the La Salle calendar, starts no Live Activity, sends no reminder
  built from bell times, and is reported so the server's dashboard warns
  about it, days ahead when possible.
- Holidays come only from Schedules-category events, so an event title that
  merely mentions a holiday can't cancel school.
- The Live Activity never shows a confident lie. After a student's last
  class it says "Done for today"; if it can't start, the student is told why.
- A guard that can end something must never be able to loop with the thing
  that starts it.

### Effortless
- Anything reachable is at most one tap away.
- Homework entry needs no navigation: a popup over the current screen, focused
  text field, current class preselected.
- Defaults are the ones most students want: Live Activities Every Day, and
  Professional Dress, Late Start and Home Game reminders on.

### Respectful
- No accounts, analytics, tracking or ads.
- The only data that leaves the device is what Live Activities need (the
  day's bell times, with no device ID or token) and once-a-day problem
  reports (a random install ID, app and iOS version, and what failed) — never
  names, emails, classes or anything typed.
- Alert settings stay on each device; identity and classes sync through the
  student's own iCloud.
- Calendar and Reminders access is requested only when the student asks to
  save something, and Calendar access is write-only.
- Switching the app icon always asks; nothing changes the Home Screen
  silently.

### Plain words
- Labels are short and say what happens: "Preview Live Activities", "Use
  Christmas Icon", "Change anytime in Settings". No explanations where a
  label will do; at most two short paragraphs anywhere.
- No jokes in settings or alerts.

### Native
- iOS 26+: liquid glass, native TabView with minimize-on-scroll, glass effects.
  iOS 17–25: equivalent materials. Version checks live in the component that
  needs them, not in containers.
- Settings is a stock grouped list.
- iPad gets a slim rail of icons and labels, not a stretched phone. It stays
  visible, and nothing in it ever moves. The Mac runs the iPad app
  and hides what a Mac can't do (Lock Screen previews, icon switching).

### Maintainable
- Colors, fonts, spacing and animations come from `DesignSystem.swift`
  (`LS.*` spacing; no bare numbers in `.padding`/`.spacing`).
- `@Observable` only — no `ObservableObject` or `@Published` anywhere
  (enforced by `StaticAnalysisTests`).
- Comments explain *why*, especially when the obvious approach was tried and
  failed.
- Generated assets regenerate themselves (icon previews are rendered at build
  time).
- Nothing ships with placeholder art.

---

## 3. Features

### 3.1 Header
- A bar across the top of every screen, text left-aligned to the content, the
  screen's buttons on the right: Back in the web tabs (a spinner while a
  page loads), plus phone, map (if on) and Settings on iPhone. Web tabs keep it too, so
  nothing moves between tabs.
- Primary line: "22 min left", "Starts in 3 min" (passing), "School at 8:00
  AM", "Happy Friday!", "No school today", "Internship Day", and the AP exam
  name on a student's exam day.
- Secondary line: "Next: Chemistry" during school; "Last class" in the day's
  last period; otherwise the next relevant event (home games, Mass, assemblies;
  away games excluded). Siri says it as one sentence, "22 min left in
  Chemistry".
- A thin line under the bar fills through the current period in that period's
  color. It's gray during passing and absent when nothing is running. On iPad
  the bar also takes a light tint of that color; iPhone stays plain, because
  the tint would fill the tall area around the Dynamic Island.
- Updates on each minute and on returning to the app.
- Holding its text for five seconds on a no-school day shows an easter egg.

### 3.1a iPad rail
- Top to bottom: the next bell, the tabs, Settings. Icons with labels.
- Add Homework is a LaSalle Blue glass circle in the bottom-right corner, over
  every tab, with the homework icon in white. Hidden while the popup is open.
- The next bell is a fixed slot, so the tabs under it never move. It shows the
  Dynamic Island's bell and short time ("10:50") over "Next bell". After the
  day's last bell, if school meets tomorrow, the first bell over "Tomorrow".
  Otherwise (Friday night, weekends, breaks, an unreadable day) the school's
  logo holds the slot: nothing is promised more than a day out.
- Tapping the bell goes to today. ⌘1–5 switch tabs, ⌘N adds homework, ⌘, opens
  Settings.

### 3.2 Events tab
- Week strip over a day timeline: classes and events side by side, up to four
  overlapping columns.
- Zoom out to month by tapping the week label row ("This Week ... November ›")
  or pinching; tapping a day in the month zooms back in.
- Schedule type shown for non-regular days.
- A day is never just blank. A centered message (plain, never a card) says
  why: "No school" with the holiday's name, a rotating "No events today" on a
  day with nothing on it, or "Couldn't read the bell schedule" with a button
  to the La Salle calendar. Centered on the screen. It slides with the day when swiping
  between days and stays centered while the hours scroll.
- A day whose schedule couldn't be read is pass/fail: it shows only that
  message — no events, timed or all-day, in the day view or the month view.
  The app doesn't flag those days ahead of time; the server's dashboard does.
- Holidays show as an all-day event, as on the school website, and are grayed
  like weekends in the week strip and month view.
- Event details: time (parsed from the title when an "all day" game names
  one), location, description, student-section theme, Save to Calendar.
- Pull to refresh on the day view; the calendar also refreshes on every
  return to the app.

### 3.3 Web tabs — Order, Grades, Schoology
- Lunch ordering, PowerSchool and Schoology, embedded and kept signed in.
- All three begin loading at launch; tapping a tab shows a page already loaded
  or its own progress, never a full-screen blocker.
- Tapping the active tab again returns it to its home page.
- Lunch gets a dark theme injected to match the app.

### 3.4 Homework
- Floating button (iOS 17–25), tab-bar button (iOS 26+), or the rail on iPad
  opens a popup over the current screen.
- Class defaults to the current or next class; due date menu offers Next
  class, Tomorrow, Next Monday, or a picked date. Next class is the next
  school day that class appears on the posted bell schedule: block days
  (Wednesday odd, Thursday even), weekends, holidays and the student's
  Pathways days are skipped.
- Saves to Apple Reminders, in a list per class.

### 3.5 Live Activities
- Lock Screen card and Dynamic Island: class name and color, minutes to the
  next bell, the bell time, next class, and a progress bar. Before school: the
  first bell and the day's schedule as colored bands.
- Compact island: progress arc, and a gray bell with the next bell time
  ("8:55").
- Modes: Every Day (default), Abnormal Days, Off. Abnormal Days is any day
  that isn't one of the weekly patterns (Regular, Odd Block, Even Block,
  Thursday's "Late Start/…/Even Block" included): liturgies, early releases,
  assemblies, extended lunch, finals, special schedules.
- Starts when the student opens the app on a school day; a morning reminder
  offers to start it on days they haven't.
- Days with no school left for this student (after school, holidays, their
  Pathways day) never start a card.
- **Preview:** "Preview Live Activities" in Settings shows a frozen sample
  card marked PREVIEW. It works any
  time, never contacts the server, and ends from End Preview (red) or a
  swipe.
- **After the last bell** the card shows "Done for today" until the app
  ends it or the server's end broadcast at the day's last bell clears it.
- **iOS 18** is required for the card (broadcast channels); on iOS 17 none
  starts, and trying says "Needs iOS 18".
- **No phone limit.** One broadcast per bell serves the whole school, so no
  student is ever turned away.

### 3.6 Reminders

| Reminder | Default | Timing |
|---|---|---|
| Professional Dress | On, 9:00 PM | Night before if the time is noon or later, otherwise morning of |
| Late Start | On, 9:00 PM | Same rule; says when the first class starts |
| Home Games | On, 7:30 AM | Same rule; includes the student-section theme when posted |
| ASB | Off; ASB members choose days | Announcements before first period; Student Store before Break and Lunch |
| Start Live Activity | With Live Activities on | Morning of school days |
| Abnormal schedule | Only with Live Activities off | Morning of a day that isn't Regular, Odd Block or Even Block (the same rule as Abnormal Days) |

Settings shows each reminder as a row with its time ("9:00 PM") that opens a
screen with Remind Me, Time, and Arrives ("Night before" / "Morning of").

### 3.7 Settings
In order: My Info (a Class Of menu: Enter Year…, the four classes in school,
seniors first, then Not a Student; the current choice is checked), My Classes
(name and on/off for periods 0–8, each led by its number on the period's
color), Reminders, ASB (members choose work days as glass capsules that flow
together), Lock Screen (Live Activities mode, Preview Live Activities; footer
"Pin your live bell schedule to your Lock Screen and Dynamic Island", Lock
Screen only on iPad), App Icon (holiday windows only), Map, Sign Out, Privacy
Policy, Rate LHS Life. Footer: "LHS Life 2.0.1 · La Salle High School ·
Yakima".

Rows with an icon use one of our own (cap, pro dress, clock, trophy,
megaphone, bell, pin, map) in white, with a dark grey slant behind its right
half, echoing the icons' filled right sides. No SF Symbols: Preview Live
Activities keeps the icon's space empty so it lines up under Live
Activities, and the About links have none. No circles: the ASB legend marks
are small slants too.

### 3.8 Holiday app icons
- Classic is the main icon. Halloween (October), Thanksgiving (Nov 1 through
  the Sunday after Thanksgiving) and Christmas (Dec 1 – Jan 6) are offered in
  their windows.
- First open in a window: a card with Classic and the holiday icon, holiday
  selected, button "Use Halloween Icon", subtitle "Change anytime in
  Settings." Once per holiday per year.
- Outside every window the App Icon section hides, unless a holiday icon is
  still on — then it stays so Classic is one tap away. Keeping a holiday icon
  all year is allowed.
- Never say when a holiday icon stops being offered: no "Available through",
  no countdown. The App Icon section has no footer.

### 3.9 Special days
- **Pathways:** juniors and seniors are off campus; the header says
  "Internship Day" and no schedule shows.
- **Serve-a-thon:** each grade serves 8:00–3:00 on its day, inferred from any
  one posted grade's event.
- **Class Orientation:** a grade-specific window replaces the generic all-day
  event.
- **Finals:** one finals event fills in every day of the finals table. If
  any period the table names can't be read, every day of it shows as
  unreadable rather than part of the day.
- **AP exams:** on an exam day a Settings banner offers AP Mode, which puts the exam in the header in place of the class schedule.

### 3.10 Siri and Shortcuts
- Spoken: next class, next bell, today's schedule, tonight's events, next
  Professional Dress day; open Lunch, Grades, Schoology; add homework.
- Values for automations: school start time, end time, schedule type, is there
  school — for today or any date; nothing on days without school.

### 3.11 Other
- iPhone call sheet: main office and support lines (Upper Room, Teen Link, 988).
- Campus map with pinch zoom.
- Rating prompt only after real use (5 different days over 10+ days), never on
  a day something broke; plus a permanent Rate LHS Life row.
- Delete All Data clears settings, iCloud data, web logins and the calendar
  cache, ends the Live Activity, and gives the device a new random ID for
  problem reports. The server holds nothing about the device to delete.

---

## 4. Server requirements

- Store only bell times from phones: each distinct schedule once, no device
  ID or push token, expiring after 3 days.
- Broadcast once per bell in the union of today's schedules, to both the
  production and sandbox channels, within two minutes of the bell; one end at
  the day's last bell.
- No phone limit, inside Cloudflare's free plan.
- `/health` says whether the latest bell went out ("ok" or "FAILED") so an
  uptime monitor can alert.
- A dashboard an administrator can read without help, in the app's look:
  health first (today's bells, unreadable days, problem reports, day fixes),
  details only on demand, then a calendar of the La Salle calendar with
  unreadable and fixed days marked. The same data as JSON at `/status.json`.
- Any day can be fixed from the dashboard: classes that day or not, and if
  so its bells, always for everyone; events can be added, or hidden from
  students. The dashboard keeps its words few. The app (2.0.1 and later) uses a fix in
  place of what it read, on its next refresh. Fixes pass the app's own
  schedule checks before they're saved.
- A one-click test (`/test-broadcast`) that explains Apple's answer; ending
  every production card needs an explicit confirm.
- Problem reports expire after 7 days.
- Every page but `/health` behind the shared secret.
- The Broadcast Capability stays on for the App ID; turning it off deletes
  every channel permanently.
- Inside the free plan's daily KV limits with room to spare: a school day
  costs about 280 of the 1,000 lists, so Cloudflare's 50% warning stays quiet.
- Before release, the app's Worker URL must point somewhere the school can
  keep running.

---

## 5. Reference

### Color palette

| # | Name | Hex |
|---|---|---|
| 0 | Crimson | #B3202E |
| 1 | Coral | #FF6B6B |
| 2 | Peach | #FB923C |
| 3 | Gold | #F5B800 |
| 4 | Mint | #34C78A |
| 5 | Sky | #38BDF8 |
| 6 | LaSalle Blue | #3A6FD8 |
| 7 | Lavender | #A78BFA |
| 8 | Rose | #F472B6 |
| 9 | Teal | #2DD4BF |

Class colors are fixed by period number and can't be changed: 0 Crimson, then
the rainbow from period 1 (Coral, Peach, Gold, Mint, Sky, LaSalle Blue,
Lavender), 8 Rose. Teal is unused. Period numbers are black on their color,
white on the dark ones (Crimson, LaSalle Blue). Periods 0 and 8 start off.

### Haptics (`HapticEngine.shared`)

| Method | Use |
|---|---|
| `tap()` light impact | Toggles, buttons |
| `bump()` medium impact | Header, larger actions |
| `tick()` selection | Picking classes, icons, menu values |
| `success()` | Homework saved, confirmations |
