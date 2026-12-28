---
name: six-prompt-ui-polish
description: Design or clean up a mobile screen with one system for hierarchy, spacing, type, colour, buttons, cards, dark mode, motion and avoiding generic AI looks, plus six ordered polish prompts and five spacing rules, without changing its data or features. Use whenever a Lilac screen, sheet or flow is designed, restyled or reviewed, or someone asks to make a UI look better, modern, premium or less flat, or to fix spacing, type, colour, buttons, cards, dark mode or motion.
---

# Six-Prompt UI Polish

**Read [mobile-ui-design.md](mobile-ui-design.md) in this folder first, every time.** It is the owner's newest and widest set of rules. Where it differs from the prompts and rules below, it wins. Finish with its audit checklist.

## Use this instead of "make it modern"

- Never ask an AI design or coding tool to "make it modern" and stop there. That produces a generic result.

- Apply the six prompts below in order, one at a time, and check the screen after each one before moving to the next.

- Keep the same app, the same data and the same features throughout. Change only the design.

- Adapt each prompt to the screen in front of you. Name the actual hero number, image and details for that screen instead of copying the flight example word for word.

## The six prompts

- Prompt 1, visual hierarchy. "Apply visual hierarchy so the one number or fact the user needs first is the largest and clearest thing on the screen, and everything else is visibly secondary to it."

- Prompt 2, 8-point grid. "Put all spacing, padding and margins on an 8-point grid so every element has room to breathe and nothing sits at a random distance from anything else."

- Prompt 3, type scale. "Replace the current font sizes with a strict type scale of four sizes only, and assign every text element to one of those four sizes."

- Prompt 4, full-bleed hero. "Add a full-bleed hero image that fills the top of the screen edge to edge and puts the user right inside the scene, instead of a small boxed image or a flat header."

- Prompt 5, layered glass. "Float the detail cards and secondary information on top of the hero as layered glass panels with a soft blur, so the details sit above the image instead of beside it."

- Prompt 6, ambient light. "Add ambient light and soft gradients that match the hero image, so the screen feels lit by the scene itself instead of flatly lit."

## Apply them well

- Start from the existing screen and screenshot or render it first, so the before state is on record.

- Run prompt 1 first and confirm the hero number or fact reads first at a glance, before touching spacing or type.

- Run prompts 2 and 3 together only after hierarchy is settled, since grid and type changes can undo a hierarchy that was working.

- Add the hero, glass and ambient light last. They fix flatness, and they hide spacing and type problems if they go in first.

- Keep text on glass panels readable. Raise the blur or darken the panel behind text before reducing the text size.

- Check that no data was lost, renamed or reordered in a way that changes its meaning, and that every button and value from the original screen is still present.

## Present the result

- Show the before and after side by side with the same data in both.

- Name which of the six prompts changed what, in one short line each.

- Call out any prompt that did not fit the screen and what you did instead, rather than forcing it.

## Worked example

- A flight tracker screen started flat, with the time left buried among speed, altitude, temperature, seat and baggage details.

- Visual hierarchy put "London in 2h 14m" first. The 8-point grid and the four-size type scale cleaned up the detail rows.

- A full-bleed hero put the user behind the plane, layered glass floated the flight details on top, and ambient light made the screen feel like a window seat.

- Source reel by @zeeuiux on Instagram, https://www.instagram.com/reel/DhbUZHMgvhZ/

# UI Spacing Rules

## Use this instead of "add more space"

- Never fix a messy screen by just adding more space. Elements end up floating and the primary button can fall off the screen.

- Apply the five rules below in order, then check the screen. Keep the same content, colours and features throughout. Change only the spacing.

- Adapt the numbers to the platform's units (px, pt or dp), but keep the ratios. On a denser or larger screen the scale can shift (for example 12, 24, 36); what matters is that there is one scale and nothing sits off it.

## The five rules

- Rule 1, one scale. "Put every spacing, padding and margin value on one scale of 8, 16 and 24. No random numbers anywhere on the screen."

- Rule 2, group things. "Use 8 inside a group of related elements and 24 between groups, so related things read as one unit and separate groups read as separate."

- Rule 3, one margin. "Give the screen one margin, 16 on every side, so every section starts on the same line."

- Rule 4, equal padding. "Give every card the same padding on all four sides, 16, instead of different values top, bottom and sides."

- Rule 5, thumb room. "Make buttons 48 tall with 8 between them, so every tap target is comfortable and nothing is crowded."

## Apply them well

- Start from the existing screen and screenshot or render it first, so the before state is on record.

- Audit before changing: list every spacing value currently on the screen. The off-scale values (10, 14, 18, 22) are the mess; snap each one to the nearest scale value.

- Grouping does the visual hierarchy work. If two elements belong together, 8 between them; if a new section starts, 24. When in doubt, ask whether the elements answer the same question.

- One margin means one left edge. Headings, cards, lists and buttons all start on it; nothing indents by a few pixels for no reason.

- Equal card padding includes the bottom. Cards that are tight at the bottom and roomy at the top look broken even when nobody can say why.

- Thumb room is a minimum, not a target. 48 tall is the floor for anything tappable; primary actions can be taller, never shorter.

- Check that nothing overflowed: the primary button must still be visible without scrolling where it was visible before, and no text may clip or wrap worse than before.

## Present the result

- Show the before and after side by side with the same content in both.

- Name which of the five rules changed what, in one short line each.

- Call out any rule that did not fit the screen and what you did instead, rather than forcing it.

## Worked example

- A "Book a visit" screen for a dentist started messy: random gaps, elements floating, the booking button pushed off the bottom.

- Snapping to 8, 16, 24, grouping the date and time pickers with 8 inside and 24 between, one 16 margin, equal 16 card padding, and 48-tall buttons with 8 between them made the same content read clean, with the button back on screen.

- Source reel by @ale.uiux on Instagram, https://www.instagram.com/reel/Dgig3Y7J2PI/

# On Lilac

Use all three parts together. How they meet on Lilac:

- **No hero, glass or ambient light (prompts 4 to 6).** Lilac has no photos, and "if there's no real image, there's no hero". A drawn sky with glass cards and a lavender tint is the purple-gradient look the avoid-list names.
- **Spacing:** 8 inside a group, 16 at the margin and inside cards, 24 between groups. 4 only for tight gaps such as icon to label.
- **Text:** `Font.hero`, `.heading`, body and `.small` in `ios/Lilac/UI/Style.swift`. They follow Dynamic Type. `.small` is for captions and details, never a paragraph.
- **Lavender means "tap this".** Icons, dates and counts that do nothing are ink or grey. One filled button per screen.

## Learned on Lilac

One line each: what went wrong, then what to do. A hook (`.claude/hooks/skill-after-pr.sh`) asks for this after every pull request. The prompts, the rules and `mobile-ui-design.md` are the owner's words, so add here and leave those alone.

- Before the first pass, Lilac's screens had about 40 different font settings, and gaps of 5, 7, 10, 14 and 18. List them with `grep -rhoE '\.font\([^)]*\)*' ios/Lilac/UI | sort | uniq -c` before prompts 2 and 3, and again after.
- A drawn sky, glass cards and tinted tabs were built and thrown away unseen, because the prompts were applied without asking whether a real image existed. Ask that before prompt 4.
- Snapping a calendar's spacing made a `LazyVGrid` spill out of its card. Use `Grid` for anything small enough to draw at once, and look at every screen after a spacing pass, not only the ones you meant to change.
- iOS's form rows are neutral grey in dark mode and clash with tinted cards. Use `CardForm` and `CardList`.
- A title beside a number splits ("Din-ner") at large text. Stack them when `dynamicTypeSize.isAccessibilitySize`.
- "Today" in lavender looked selected and competed with real taps. Mark today with a bold ink number on a neutral fill.
- A filled "Skip" on an empty setup step was the loudest thing on screen. Skipping is a soft button; the fill is for going on with an answer.
- A sheet's main action as a grey form row ("Connect") read as a setting. Put the sheet's one filled button at the bottom, as the weight sheet does.
- A finding with no change drew a full chart and two identical numbers. Show it as one row that opens the chart.
- A sheet with a blank title still keeps its navigation bar row, so "Done" sat alone above the content. Make the content's name the title and let Done share that row.
- A whole page with a spinner while loading reads as stuck. Draw the real cards or rows with `.redacted(reason: .placeholder)` and a gentle pulse (`.skeleton("label")`), still under Reduce Motion.
