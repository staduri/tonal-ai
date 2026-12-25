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

## Data
- Days before the first saved day are not missed days. Summaries use saved days only.
- Never write or back up until the database has opened. An empty store must not replace a good backup.
- Apple Health values never go to disk, including the widget file.
- Tonal's create call can succeed and still time out. Mark the workout as sending first, then look for it before sending again.
- New saved fields must be optional, with a test that decodes the old JSON.

## Services
- DeepSeek `deepseek-flash` reads images (base64 `image_url`), so labels need no second provider. Its JSON mode can return blanks: retry once, then fall back.
- Open Food Facts values are per 100 g even when a serving exists, numbers can be strings, and some products lack macros. Leave gaps empty, never guess.
- An API key inside an app can always be extracted. Keys are typed on the phone and kept in the Keychain.

## Building and testing
- Run `xcodegen generate` in `ios/` after adding a file; the project file isn't in git.
- `TARGETED_DEVICE_FAMILY` must be "1" on both targets, or the upload fails for a portrait-only app.
- Attach the simulator first and pass its id on every call. Turn on the on-screen keyboard before judging a form.
- Tapping right after switching the keyboard mode can miss; check which field has focus before typing.
- For parallel work, one agent builds in its own derived data folder while the other tests the installed app. Split by file.
- Vision's current barcode reader finds nothing in the simulator (no Neural Engine, and the error is easy to swallow). Revision 2 with the compute device set to CPU works. Test with a small binary through `simctl spawn`, one fresh process per case.
- This repo is public. Keep names, body numbers and goals out of docs, tests and sample data; `ios/import/` is ignored for that reason.
- At accessibility text sizes a fixed-width column breaks words. Use `@ScaledMetric` for widths next to text, and check every tab once at `simctl ui <id> content_size accessibility-large`.
- `log show` inside the simulator may not show an app's `NSLog`. Write to the app's tmp folder and read that instead.
- Retest from an empty install after every change to defaults. Sample data hid an empty week that claimed seven rest days and offered "Looks good".
- A widget needs `widgetURL`, or a tap reopens whatever tab was last used.
- Trace the app as a person who uses half of it (meals only, or workouts only). "Looks good" was unreachable for a meals-only week because emptiness checked activities alone.
- A `role: .destructive` swipe button takes the app's tint, so Delete looked like Edit. Add `.tint(.red)`.
- After changing stored data from inside a form (restore, undo), refresh the form's own copy or it saves the old values back.
