# Lilac learnings

Read this before changing or testing the iOS app. Add to it in the same PR as the fix. One line each: what went wrong, then what to do.

## Look at it running, not just at a passing build
- The app icon and logo were solid black through 39 passing tests, a release build and two code reviews. Open every generated image before using it.
- AppKit can't draw into a 24-bit `NSBitmapImageRep`; it silently gives black. Flatten with a `CGContext` using `noneSkipLast`.
- `.foregroundStyle(...)` on the root view overrides the tint, so every text button looks like plain text. Set colours on the text itself.
- "It compiles" was never enough. Do the first simulator run as soon as one screen exists, not after everything is built.

## SwiftUI
- `TextField(value:format:)` saves only when the keyboard closes, and the decimal pad has no return key. Use `DecimalField`.
- A sheet or alert asked for while a file or photo picker is closing never appears. Use one sheet with inner steps, or wait about 0.7 s.
- Remember the day a sheet was opened on, or it writes to the wrong day after midnight.
- Bound typed numbers at both ends. Height accepted a seven-digit number.
- A `Menu` in a list row only responds on its label. Give the label the full width and `contentShape(.rect)`.
- `chartYScale(domain: .automatic(includesZero: false))` drew upside down with one value. Set the range, and draw no chart for one reading.
- A Form row's rounded corners clip big text in its header row. Put page titles in a section `header` with `fixedSize(vertical)`.
- Pages that swap with a transition overlap for a moment. Use a `ZStack`, or both squeeze into the height.
- `.task` on an empty `Group` never runs. An alert on the root view may stay hidden under a sheet. Pushing a page fires `onDisappear`, so don't cancel work there.


- When a card is replaced by another with its button in the same place, ignore taps for a moment and offer Undo.
- The same goes for a pushed page: "Use this amount" sat where "Add and fit" appears after it closes. Only GitHub's slower simulator caught the double tap, so treat a green local tour as half the answer.
- A tour that scrolls before tapping a 10-second Undo fails on a slow simulator. Tap time-limited things first.
- Anything Lilac changes in one tap (fitting amounts, planning meals) gets Undo for 10 seconds, and Undo does nothing once those meals changed again.

## Data
- Days before the first saved day are not missed days. Summaries use saved days only.
- Never write or back up until the database has opened. An empty store must not replace a good backup.
- Apple Health values never go to disk, including the widget file.
- Tonal's create call can succeed and still time out. Mark the workout as sending first, then look for it before sending again.
- New saved fields must be optional, with a test that decodes the old JSON.
- iCloud Keychain keeps one recovery key. Look for an earlier backup before making a new key, or old backups lock.
- Test an update with the previous build's stored JSON, not one written from memory.
- A draft that moves something between two saved days must save both or neither, and undo the move if either day changes.
- Copy-before-overwrite needs a new file each time. One fixed name loses the original on the second go.
- Two editors for one thing (creator draft, day's screen): keep what was last placed, and compare before writing.
- Undoing a plan change adds back only what it took. Rebuilding the day from the template erased a ticked walk.
- An undo keeps the record as it was and as it became, and does nothing once a sync has changed it.
- Before a write that replaces a whole meal or removes an activity, check whether it was already logged, and ask.


## Services
- DeepSeek `deepseek-flash` reads images (base64 `image_url`), so labels need no second provider. Its JSON mode can return blanks: retry once, then fall back.
- Open Food Facts values are per 100 g even when a serving exists, numbers can be strings, and some products lack macros. Leave gaps empty, never guess.
- An API key inside an app can always be extracted. Keys are typed on the phone and kept in the Keychain.

## Building and testing
- `-demo -demoMinute 765` opens a debug build with made-up data at 12:45, in a throwaway database. `LilacTour` taps through it and saves a picture of each screen: `TEST_RUNNER_SHOTS=<folder> xcodebuild test -scheme Lilac -destination 'id=<simulator>'`. Add new screens to it.
- Run `xcodegen generate` in `ios/` after adding a file; the project file isn't in git.
- `TARGETED_DEVICE_FAMILY` must be "1" on both targets, or the upload fails for a portrait-only app.
- `NSHealthUpdateUsageDescription` is required because of the HealthKit entitlement, even though Lilac only reads. A valid signature and export do not catch this; only the upload does (error 90683).
- The store name "Lilac" is taken, so the App Store Connect record is "Lilac: Week Planner". The phone still shows "Lilac".
- From April 2027 uploads need Xcode 27 or later.
- Attach the simulator first and pass its id on every call. Turn on the on-screen keyboard before judging a form.
- Tapping right after switching the keyboard mode can miss; check which field has focus before typing.
- For parallel work, one agent builds in its own derived data folder while the other tests the installed app. Split by file.
- Vision's current barcode reader finds nothing in the simulator (no Neural Engine, and the error is easy to swallow). Revision 2 with the compute device set to CPU works. Test with a small binary through `simctl spawn`, one fresh process per case.
- This repo is public. Keep names, body numbers and goals out of docs, tests and sample data; `ios/import/` is ignored for that reason.
- At accessibility text sizes a fixed-width column breaks words. Use `@ScaledMetric` for widths next to text, and check every tab once at `simctl ui <id> content_size accessibility-large`.
- `log show` inside the simulator may not show an app's `NSLog`. Write to the app's tmp folder and read that instead.
- To reset the test app, copy its data container aside first, then uninstall. That also resets notification permission.
- Retest from an empty install after every change to defaults. Sample data hid an empty week that claimed seven rest days and offered "Looks good".
- A widget needs `widgetURL`, or a tap reopens whatever tab was last used.
- Trace the app as a person who uses half of it (meals only, or workouts only). "Looks good" was unreachable for a meals-only week because emptiness checked activities alone.
- A `role: .destructive` swipe button takes the app's tint, so Delete looked like Edit. Add `.tint(.red)`.
- After changing stored data from inside a form (restore, undo), refresh the form's own copy or it saves the old values back.
- When a build value turns a feature on, look at that feature in the running app. The Google button was missing because the id came without its ending, and every test passed.
- Put a small made-up `tonal-movements.json` in the simulator's caches folder to test workout screens without an account.
- With the Mac's keyboard attached the simulator shows no on-screen keyboard. A tour test should accept a focused field as well.
- Fill rows from the bottom up in the simulator: rows above don't move when hints disappear.


## Many builders at once
- Combine the branches early in a test-only branch and compile. A new activity type in one branch broke a `switch` in another; both were green alone.
- Merging in order gives a stack for free: push each merge as its feature's branch, and every pull request shows only its own change.
- `project.yml` permission texts conflicted in four merges. Give one builder all of them, or settle the wording first.
- When two builders need the same private function opened up, make the edit identical in both branches.
- Review the combined app, not each branch. Most of the worst findings were one feature assuming something another had changed.

## History, trends and habits
- Judge trends on week averages. Daily readings make noise look like change.
- Apple Health stores nothing for a day with no exercise. It counts as zero only if other Watch readings show it was worn.
- A new Health type needs a new permission request on phones that already have the app.
- Count sessions only on days where something was logged, or a holiday reads as failure.
- Let the model place facts by number and let code fill in the words. It can't invent a count it never writes.
- Search distinct food names, not every meal.
- To know how long a problem has lasted, replay from the first saved week. A fixed look-back forgets.

## Reminders
- Put the due date in a notification's id: one per event, nothing else to store.
- "No reminder arrived" in the simulator usually means permission was never given. Check Settings in the app first.
- A stand-in reading (locked phone) must not cancel a real alert. Try it, wake, unlock, in that order.
- Notification text is written ahead of time, so claim only what is certain then.

- "Its time has passed" doesn't mean it was shown. Keep a record of what was really scheduled.
- Plan a pause ahead of time. The app may never run on the day it should start.
- Test the daily limit with every reminder type on at once. Five activities on a Sunday reached nine.

## Private photos and sharing
- A Face ID prompt makes the app inactive. Lock again on background, not on inactive, or it locks itself out.
- Check the saved bytes, the backup flag and the temp folder, not just the code.
- The simulator asks for the real passcode prompt, so viewing locked photos has to be tried on a phone.
- iOS writes an Exif block into a PNG even when given none. "Save Image" needs `NSPhotoLibraryAddUsageDescription`.

## Products and Tonal
- `try?` with `?? []` turns "couldn't check" into "nothing there". Before a write that can't be repeated, stop instead.
- The Watch's copy of a session often arrives before Tonal's. Test matching in both orders.
- A sheet that saves applies its edit to the stored record; it never writes back the copy it opened with.
- Open Food Facts search needs every word to match and returns 400 on stray quotes or colons. Join words with OR, then keep results that share words.
- Tonal resends are matched by title, so titles must be unique, and a failed title check must stop the send.
- `LabeledContent` drops its value to a new line when the label runs long. Use an `HStack` in lists that must line up.
- A muscle named with "sore" or "hurts" is one to avoid. Plain keyword matching trained it instead.
- Meals that only hit the numbers look silly. Never two of the same food in a meal, and cap dense ones.
- Save the placed session's id before sending, or a retry adds a second one.
- A planner that may swap foods is the wrong tool for "fit my meal". Reuse only its amount tuning, and widen each food's limits to the amount it starts at, or a big plate is cut down before tuning starts.
- The planner barely minds moving amounts it chose itself. On the person's own meal that cut potatoes from 300 g to 80 g and still missed. Move each food only the way the meal needs, within half and double, never cut a vegetable, and leave a meal that can't fit as it is.
- Fit amounts to a slot's fixed share, not to what is left today, or the same breakfast gets different amounts every day.
- Test allergy words as people type them: "tree nuts", "nut allergy", "allergic to nuts". An unknown extra word must never switch the filter off.


## Packaging
- Values that can't be in git go in `ios/Secrets.xcconfig` and `ios/private/`. New worktrees don't get them, so the app must build and run without them. XcodeGen's `optional: true` still adds the file, so copy it with a script, and test with the file moved away.
- `xcodebuild -allowProvisioningUpdates archive` creates an iCloud container by itself. Check the signed app's entitlements, not only the exit code.
- An icon that swaps artwork needs a look at 40 px as well as 1024.
- Scan `Info.plist` as text, not in its binary form. The byte after a string can look like one more letter, and the key check stopped a good build.
- Build once, inspect that package, then upload the same archive. Say "exit" from the script itself, not from a later `echo`.

## Screens
- `ios/Lilac/UI/Style.swift` holds the only gaps and text sizes. Buttons and highlights inside a card have a radius of 12, cards 24.
- A sheet that stays open keeps the day it was opened for. The screen behind it moves on at midnight.
- A sheet that stays open after saving must check `store.problem` before it says "added".
- A tick on a shopping list remembers how much was ticked, so needing more later brings the item back.
- `-demo -demoScreen <name>` opens any one screen with made-up data (Debug only). GitHub's simulator photographs all of them on every push to `claude/**` that touches `ios/`, onto the `lilac-screenshots` branch.
- `.frame(minHeight: Space.touch)` inside a Form row adds to the row's own insets, so Settings rows were 78 pt. `CardForm` and `CardList` set the 48 pt row minimum; rows add none. A custom-style button widens its tap area with padding, `contentShape`, then negative padding.
- Swift Charts' automatic date labels ("Oct 25") cut off as "De…", worse at large text. Give date axes a month stride sized to the data shown, doubled at accessibility sizes.
- A chart's legend comes from its colour scale, not from what was drawn: "Scale" was listed with no scale line. Build the scale from the sources that have points.
- A whole page waiting gets its own shape greyed out (`.skeleton()` in `UI/Skeleton.swift`), not a spinner. Busy buttons and rows keep theirs. `-demoScreen loading` and `loading-list` show them.
- Seven numbers across a calendar run together past `accessibility1`. Cap that grid with `.dynamicTypeSize(...DynamicTypeSize.accessibility1)`.
