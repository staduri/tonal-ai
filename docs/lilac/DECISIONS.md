# Lilac decisions

Questions the reviewers settled so work could continue. Newest first. The owner can overturn any of them.

| Date | Question | Decision | By |
|---|---|---|---|
| 2026-12-24 | May the DeepSeek key ship inside the app? | Yes. It comes from a file outside git, only the exact key may be in the package, and it must be a Lilac-only key with a small balance because anyone with the app can extract it | owner |
| 2026-12-24 | Can Claude replace DeepSeek? | Not usefully: signing in with Claude doesn't let an app use the person's plan, so it would need its own paid key with the same exposure | main session |
| 2026-12-24 | How are targets worked out? | Mifflin-St Jeor times activity; lose 0.5% of body weight a week, deficit at most 20%, floors 1,500 and 1,200; protein 1.8 g/kg losing, else 1.6; fat 30%; carbs the rest. Everything editable, nothing changes silently | lilac-pm |
| 2026-12-24 | Whose version wins when a week is planned automatically? | The person's. Only empty, usual or untouched automatic items may be replaced, and a day that changed since the draft is skipped | both |
| 2026-12-24 | Can Lilac enroll someone in a Tonal program? | Not yet: no enroll call is known and we don't guess writes to a real account. Follow it in Lilac, join in the Tonal app | both |
| 2026-12-24 | Where do automatic backups go? | Lilac's own iCloud Drive folder, weekly. On this iPhone only when iCloud is off, and the app says so | owner, both |
| 2026-12-24 | What does an ignored day mean? | It had something to log and nothing was. Days the Watch or Tonal ticked off don't count, so workouts-only people aren't nudged | builder |
| 2026-12-24 | More than six reminders in a day? | Meals give way first, then the evening log, then planning. Only a person's own activities can go past six | builder |
| 2026-12-24 | A persistent weekly warning, counted from when? | Four weeks from the last warning. One that gets clearly worse warns at once and restarts the count | builder |
| 2026-12-24 | Does "No reminders" in setup still show the notice on Today? | No. They just answered; Settings keeps the switch | main session |
| 2026-12-24 | Tonal's titles can't be checked before a send? | Nothing new is sent, and each workout says why | lilac-engineer |
| 2026-12-24 | Where does each view belong? | Progress is me against my goal, Trends is what changed, History is one day, the weekly summary opens from Progress. No sixth tab | lilac-pm |
| 2026-12-24 | When is a change a trend? | Last 4 weeks against the 12 before (tape and VO2 max 8 against 24), past a minimum size and clear of normal ups and downs | builder |
| 2026-12-24 | May a one-tap suggestion come from old habits? | Only if the latest entries agree; the app fills names and counts, the model only orders facts | builder |
| 2026-12-24 | Where are progress photos backed up? | Nowhere. Encrypted on that phone only, and the app says so | owner asked for this phone and app only |
| 2026-12-24 | How often to ask for tape measurements? | Sunday 9:30, every 2 weeks; weekly or every 4 weeks in Settings | builder |
| 2026-12-24 | When is a source quiet? | Scale 7 days, Watch 3, Tonal 7. One reminder per silence, none for a source that never sent anything | builder |
| 2026-12-24 | What if a whole stretch goes unlogged? | After 3 days stop meal and evening reminders, send one note, and start again at the first tick. Activities, asked for by name, keep coming | lilac-pm |
| 2026-12-24 | Which warnings, how often? | At most 2 a week, from the last day of the week. One that keeps being true returns every 4th week. Never for eating over target or for unlogged days | owner asked for weekly warnings |
| 2026-12-24 | What is on a share card by default? | Activity and logging facts. Weight and calories start off | builder |
| 2026-12-24 | Drop sets on Tonal? | Left out until we know how Tonal takes them | builder |
| 2026-12-24 | Tapping a finished workout that synced? | Never unticks it. "Didn't do this" is in the long-press menu | lilac-pm |
| 2026-12-24 | How do nine features become pull requests? | One each, stacked in the order they were combined, merged in order | main session |
| 2026-12-24 | Which engineering findings must be fixed before the first install? | All seven: double send to Tonal, alerts lost behind the file picker, Tonal sign-in lost on suspend, one bad history row, locked-phone widget, huge numbers, double scan | lilac-engineer |
| 2026-12-24 | A meal added on one day vanishes the next. How should it stick? | Show "Make this my usual" under any meal whose slot has no usual yet | lilac-pm |
| 2026-12-24 | What does Today say on a day with nothing planned? | "Set up your day" only when there is no usual week; otherwise "Nothing planned today". Never "everything is logged" unless it is | lilac-pm |
| 2026-12-24 | "Eat early" logged a whole meal in one tap | Now "Already ate it", which opens the meal | lilac-pm |
| 2026-12-24 | Rows with nothing planned on Progress | Hidden; "0 of 0" reads like a failure | lilac-pm |
| 2026-12-24 | What opens after setup? | The planner, for this week if 3 days are left, otherwise the next | lilac-pm |
| 2026-12-24 | Does the planner touch days already planned? | No, unless "Replace unlogged days" is tapped; logged or hand-made things always stay. Usual meals stay too, from 2026-12-28 | lilac-pm |
| 2026-12-24 | Who gets a calorie deficit? | Nobody until the year they turn 19 | builder |
| 2026-12-24 | What is kept from Apple Health at setup? | Height, birth year and sex, once confirmed. Weight and activity readings never | builder |
| 2026-12-24 | When do weekly backups run? | On leaving the app when due; a late or failed one retries on opening | builder |
| 2026-12-24 | Someone says a muscle is sore? | It is left out, and the app says it can't judge injuries. It doesn't block | main session |
| 2026-12-24 | How do people from the first setup set activity and goal? | A link at the top of the planner's questions | main session |
| 2026-12-24 | Join a Tonal program from Lilac? | No known way, so "Follow in Lilac" or "Join in the Tonal app". Never guess a write | lilac-engineer |
| 2026-12-24 | Ship Claude instead of DeepSeek? | No. It would need its own paid key with the same exposure | main session |
| 2026-12-24 | Creating a workout on a day just swapped in a draft? | Not until the week is used. The creator works on the saved day, which doesn't have the swap | main session, after the engineer's review |
| 2026-12-24 | The creator's draft and the day's workout differ? | The day's version wins | main session, after the engineer's review |
| 2026-12-24 | How strict is an allergy? | Any food named in it is left out, even if that leaves out too much | main session, after the engineer's review |
| 2026-12-24 | How many copies from before a restore are kept? | The last 10, listed by date | main session, after the engineer's review |
| 2026-12-27 | How do the six polish prompts fit Lilac? | Drawn sky behind Today, Welcome, Week done and the weekly summary; a faint tint on the other tabs; forms get only hierarchy, grid and type | lilac-pm |
| 2026-12-27 | Photos for the hero? | No. Drawn in SwiftUI, so it works offline and never shows food or workouts that aren't theirs | lilac-pm |
| 2026-12-27 | Which text sizes? | Four: title (one per screen), title3, body, footnote. The share picture, widget, symbols, charts and system controls stay outside | lilac-pm |
| 2026-12-27 | A tap on Next up logs the wrong thing? | "Undo" sits under the card for 10 seconds, and a new card ignores taps for 0.7 seconds | lilac-pm |
| 2026-12-28 | Which spacing? | 8, 16 and 24 only: 8 inside a group, 24 between groups, one 16 margin, 16 card padding, and at least 48 tall for anything tapped. This replaces 44 and any 4 or 32 | owner, in the skill |
| 2026-12-28 | The drawn sky, glass and tint, now that the owner added a wider design system? | Dropped. "If there's no real image, there's no hero", and Lilac has none. This replaces the first two rows from 2026-12-27 | owner, in the skill |
| 2026-12-28 | What is lavender for? | Things to tap, the state of something ticked, and data in charts. Everything else is ink or grey | owner, in the skill |
| 2026-12-28 | One pull request per tab, or one for the whole restyle? | One, with a commit per group. The shared sizes and colours change every screen at once, so the simulator run only means something for all of them together | main session |
| 2026-12-28 | A tick on the shopping list when the plan changes later? | It counts for the amount that was ticked. Needing more brings the item back | lilac-engineer |
| 2026-12-28 | What leads the weekly summary? | The first good thing, otherwise the first thing worth a look. Never a grade | lilac-pm |
| 2026-12-28 | Skeletons or spinners while loading? | A greyed-out copy of the page's own cards only where a whole page waits (Trends, weekly summary, Tonal lists, the three workout options). Busy buttons and rows keep a spinner | lilac-pm |
| 2026-12-28 | How is "today" marked in Week and the History calendar? | Bold ink number on a neutral fill. Lavender stays for taps, ticks and what was selected | lilac-pm |
| 2026-12-28 | What does "Fit amounts" change? | Only amounts. The person's foods stay; nothing is added, removed or swapped | lilac-pm |
| 2026-12-28 | What does a meal fit to? | The slot's fixed share of the day's target (breakfast 25%, lunch 30%, snack 10%, dinner 35%), not what is left today, so the same meal gets the same amounts every day and can be made a usual | lilac-pm |
| 2026-12-28 | May the planner replace usual meals? | No. Their amounts are the owner's deliberate choice, so "Replace unlogged days" plans only the other slots. This updates the 2026-12-24 rows on automatic plans | lilac-pm |
| 2026-12-28 | "Plan the empty meals" on the Meals tab? | In, though lilac-pm cut it: the owner asked for meals to be generated. It fills only empty slots from the person's foods and can be undone | main session |
| 2026-12-28 | How far may "Fit amounts" move a food? | Within half and double, only the way the meal needs (over on calories, only a protein food grows, and only while protein is short), never cutting a vegetable. A meal that can't fit within that keeps its amounts and says "Closest" | lilac-pm, lilac-engineer |
