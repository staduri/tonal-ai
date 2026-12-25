# Lilac: plan

Reviewed before the build by the Plateful product and engineering reviewers. This version includes the changes that came out of it.

Personal iPhone app for two people. Working name "Lilac". It replaces a tracking spreadsheet.

## Owner's directives (these win)
- "fully mobile only app -- no server, just for two people"
- "Every week, I want to plan my workouts (on tonal) + cardio (swimming/running/biking) + walks with the dog + meals + track meals (just check off what ingredients I actually consumed from my meal plan the way it is written in the spreadsheet) + any excess."
- "local database + backups + apple login + only network calls will be to deepseek for AI stuff" and "You can make network calls to nuven, tonal and apple health from the phone directly"
- "I don't want a chat interface, but I want notifications, reminders, and the home screen should tell me what to do next."
- "Use lavender theme, only ios app, fully native."
- "Onboarding should have me connect apple health, tonal, and Nuven."
- Devices: Hume scale, Apple Watch, Tonal.

Added 2026-12-24 (each its own pull request):
- "improve the product so it's highly flexible and allows all kinds of combinations and workouts on tonal"
- "Send push notifications when a scheduled activity is up, send notification to log for the day, send notification to enter full body measurements"
- "Send notifications when data from a place has not been received in a while as a reminder to go measure. Apple health should give you hume data"
- "Usuals can be summarized and use model to pull up history over last 1 month, 2 weeks, and 1 week"
- "Spot trends and have a tab for that, kinda like what apple health does"
- Barcode scanner "with product image fallback"
- "add a share activity with a nice summary card to share over whatsapp. Summary card should include progress stats"
- "Allow taking photos during measurements, and store those on the phone privately so only this app can access it"
- "Have scheduled checks for trends and reward / warn weekly, have a weekly summary notification as well with a landing page"
- "I should have a way to check history"

Added after the first TestFlight build (each its own pull request):
- "For nuven, I use google sign in."
- "don't ask the user for api key, I will provide one you can ship with the package"
- "connect apple health first and import info from it (like height weight, etc.). Collect activity levels etc. and suggest a calorie limit + split of protein/carb/fat, and then allow the user to change it"
- "Make the UI more dynamic with animations and pop out"
- "Don't make me select a backup folder, choose it yourself and setup a weekly cadence to start, with an option to change in settings"
- "Categorize settings better -- like notifications can be it's own screen"
- "auto create some plan for the week based on the selected activity level, recommended steps, and goals (weight, calories, etc.)"; for meals, a database of products used at home, "use deepseek live to look that up and match the text and suggest"
- "pull suggested workouts from tonal, and give me some options to create these workouts ... describe in words what I want, and the outcome should be a tonal workout I can curate -- make this an onboarding style thing", and enroll in Tonal programs
- App icon: the Nuven avocado in lilac, lifting a dumbbell, "intense like it's having a good workout"

## What the sheet did
A repeated daily meal plan with an amount per ingredient, a weekly split of strength, cardio and dog walks, tape measurements with Navy body fat, and a food reference table with calorie and macro targets. The personal numbers stay out of this public repo.

## Product shape: 5 tabs, no chat
1. **Today**: one "Next up" card with one primary action, then the day's timeline, then a compact macro bar (eaten vs target).
2. **Week**: 7 day rows (strength, cardio, dog walk, meals). A "Plan week" flow: start from the usual week, tweak, build Tonal workouts, confirm. Reminder on Sunday.
3. **Meals**: day picker, breakfast, lunch, snack and dinner. Each ingredient is one row with a checkbox, grams, kcal. "Ate all" per slot. Change the amount eaten. "Extras" at the bottom: type "2 samosas and chai", DeepSeek estimates macros, user confirms or edits. Manual entry works offline.
   **Adding a food**: scan a barcode, photograph the product, photograph a label, type it in, or pick a saved one. The barcode is read on the phone and looked up in Open Food Facts (how pantry.support does it, by its privacy policy). If the barcode isn't there, a photo of the front of the pack finds the product: a barcode in the photo is tried first, otherwise DeepSeek reads the brand, name, variant and size, Open Food Facts is searched for them, and the person picks from up to 5 matches or says none fit. The model only reads words; numbers come from the picked entry or the label. A name can also be typed, without DeepSeek. If nothing fits, a number is missing, or the calories don't fit the macros, it goes to the label photo. Food without a package is offered an estimate, marked as one. DeepSeek reads up to 4 photos of one package; code checks the result and asks for another photo, naming what it couldn't read. Every path ends on a review screen, and scanned foods are remembered by barcode, including one that had to be found by photo.
4. **Progress**: weight trend (7-day average) to goal, body fat (Hume and Navy kept as separate series), measurements, private photos, adherence, and the way into History and the weekly summary.
5. **Trends**: what has clearly changed over the last 4 weeks against the 12 before, what hasn't, and what needs more data.

**Strength sessions** take any mix of muscles and a style, or a hand-made workout: search, order, supersets and circuits, sets, reps or seconds, set type. Workouts can be saved and reused. Drop sets are left out until we know how Tonal takes them.

**Usuals** sum up the last week, 2 weeks or month and suggest usual meals to accept. The model orders numbered facts; code writes every name and count.

**Weekly summary**: up to 3 rewards and 2 warnings with their numbers, activity, food, trends and the week before. No scores.

**History**: a calendar, one day in full, and search.

**Share card**: a picture of an activity or week for the iOS share sheet. Weight and calories start off.

### Next up engine (pure, deterministic, tested; not AI)
Input: time, today's plan, checks, last weigh-in and measurements. Output: one action. Order: the due session or current meal, whichever started last; weigh-in on mornings before breakfast; plan next week (Sunday after 16:00); measurements on weekend mornings; close the day; then what's coming up. It never says "done" while something is left. "Later" moves an item back for today, "Skip" settles it.
The usual week is applied to every day automatically, so planning is a review and never a gate.

### Notifications (local only)
Lunch, dinner, an activity when it starts (or 5 to 60 min before), "Log your day" in the evening, full body measurements, one note when the scale, Watch or Tonal goes quiet, Sunday planning, and the weekly summary. Breakfast and snack stay silent. Actions on the notification: "Ate all", "Done", "Remind me in 30 min". Rebuilt for the next 7 days after every change, dropped when the thing is already done, about 6 a day (lunch gives way first), under the iOS cap of 64 pending. After 3 days with nothing logged, meal and evening reminders stop until the next tick. Each type can be turned off.
Home Screen and Lock Screen widget: the same Next up card.

### Onboarding
Welcome, with Sign in with Apple (can be skipped; only fills in the name) or restore a backup; about you (typed by each person, never prefilled); Apple Health, Tonal, Nuven, DeepSeek; backup folder and recovery key; reminders. Everyone starts from scratch: no sheet meals, foods or workouts are filled in. A plan file from the other iPhone can still be opened in Settings.

### Two people, no server
Each phone has its own database. A plan file (meal template and week, no personal data) can be sent by AirDrop. Nothing else is shared.

## Architecture
- `ios/` in this repo. XcodeGen project. SwiftUI, iOS 18+, no third-party dependencies.
- `LilacCore` local Swift package: pure types and logic (macros, barcodes and labels, next-up engine, week planner, Tonal set conversion and builder, Navy body fat, health matching, backup format, AI response parsing). Unit tests with `swift test`.
- App target: a small SQLite document store, services (Tonal, Nuven, DeepSeek, HealthKit, notifications, backup, keychain), screens. The widget extension reads a small JSON snapshot from an App Group.
- Days are keyed "yyyy-MM-dd" strings in local time.
- Checks are stored on the day's own copy of the plan, so editing the template never rewrites history.

### Integrations
- **Apple Health**: read weight, body fat, lean mass (Hume syncs through its app), steps, active energy, sleep, resting HR, workouts. Write nothing in v1. Workouts auto-complete a matching planned item on the same day.
- **Tonal** (unofficial API, same as the existing `src/`): Auth0 password grant once, keep only the refresh token in Keychain, never the password. Movements (cached), muscle readiness, activities, estimate, create workout. Create happens only after the user confirms a preview.
- **Nuven**: `POST /api/auth/login`, 30-day token in Keychain, no refresh, so re-prompt when it expires. Read `GET /api/v2/meal-plan/page`; import a planned meal's recipe ingredients into a slot. Read only. Accounts that use Sign in with Apple cannot connect until the server accepts this bundle id (`APPLE_EXTRA_CLIENT_IDS`), a server change left to the owner.
- **DeepSeek** `deepseek-flash`, JSON mode, thinking off. Jobs: extras to macros, a food's numbers from its name, reading product and label photos (the model takes images), build a Tonal workout from candidate movements, weekly review. Every result is validated in code and has a non-AI fallback. These photos are shrunk and redrawn first, which drops their location.
- **DeepSeek key**: a key inside an app can be pulled out by anyone with the file, however it is hidden, so none is built in. Each person types it once. It is stored in the Keychain for this device only and readable only while unlocked, never in backups, plan files or logs, and requests carrying it refuse redirects to another host. `release.sh` stops if anything like a key is in the app. The remaining risk is a compromised phone, so keep a small balance on the key.
- **Open Food Facts**: `GET /api/v2/product/{barcode}`, read only, no key; the barcode is sent. `POST https://search.openfoodfacts.org/search` with the product's brand and name when searching by photo or by typed words, at most 10 a minute and never while typing. Pictures load from Open Food Facts only for the matches on screen. Photos never go there. Data is under the ODbL and pictures under CC BY-SA, credited on the matches and review screens.

### Backups
Automatic encrypted (AES-GCM) file of the whole database to a folder the user picks in Files, keep 14. Key in the Keychain plus a recovery key the user can save. Data read from Apple Health is left out (it re-syncs), because App Review 5.1.3(ii) bars personal health information in iCloud and the chosen folder may be iCloud Drive. Restore: pick file, enter the recovery key if needed.

### Distribution
TestFlight internal testing for two people. A public App Store listing is risky: private two-person app, unofficial Tonal API.

TestFlight builds stop working after 90 days, so a new build is needed each quarter. The app shows the date in Settings.

## Borrowed from other apps
- Shopping list added up from the week's meals (Eat This Much, Plan to Eat).
- Calorie target checked against logged food and the real weight trend, no scolding for going over (MacroFactor).
- Rest days count as on plan; short sleep suggests a lighter session (Gentler Streak).
- Muscle readiness shapes the workout (Fitbod's idea, with Tonal's own readiness numbers).
- Left out on purpose: social feeds, scores, AI coach chat.
