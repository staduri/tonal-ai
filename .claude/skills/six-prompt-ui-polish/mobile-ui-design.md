# Mobile UI Design

One combined system for designing or cleaning up a mobile app screen, curated from Instagram design reels (spacing, typography, color, hierarchy, buttons, cards, dark mode, motion, and the anti-"AI slop" literature). Where creators agree, the rule is stated plainly. Where they disagree, both positions are named and a resolution is given. Sources are listed at the end.

## How to work

- Never ask an AI design or coding tool to "make it modern" and stop there. That produces the generic result everyone can spot in two seconds: purple gradients, random emojis, glassmorphism everywhere, three feature boxes in a row.

- Start from references. Screenshot 2–3 screens from apps whose feel you want (Mobbin is the usual source) and give them to the tool. References beat adjectives.

- Lock a style guide before generating screens: colors, fonts, spacing scale, radius scale, in one master prompt (copyable version at the end). Every later prompt reuses it, so screens stay consistent with each other.

- Prompt specifically: visual details, the reference to match, and what to avoid. "Clean minimal UI like Notion, lots of white space, light grey dividers, soft accent color, no gradients, no emojis as icons" beats "clean minimal UI".

- Keep the same app, data and features throughout a cleanup. Change only the design, one system at a time (hierarchy, then spacing, then type, then color, then components, then motion), checking the screen after each.

- Screenshot or render the before state first, so before/after comparisons use identical content.

## 1. Hierarchy first

- One thing per screen is the point. The number or fact the user needs first is the largest, clearest thing on the screen; everything else is visibly secondary. If everything looks important, nothing stands out.

- Users scan, they don't read. Design the order their eye travels: primary fact, supporting details, primary action.

- Almost-the-same size reads as a mistake. Two elements 1–2pt apart don't read as hierarchy; either make them clearly different or make them identical.

- Depth option (use sparingly, see Disagreements): design in three planes — big type in back, subject in the middle, controls on top. Overlap creates depth on flat screens. A full-bleed hero image with detail cards floated over it as blurred glass panels, lit by ambient gradients matching the image, is the same idea. It works for hero screens (flight, booking, media); it is not a default for lists, forms or settings.

## 2. Spacing

Everyone agrees on the core: random gaps are what make an app look cheap, and the fix is a system, not more space. Adding space without a system makes elements float and pushes the primary button off the screen.

- One scale. Every gap, padding and margin comes from 4, 8, 16, 24, 32, 48. No 13, no 15, no 19. (The 4 is for tight internal gaps only; see Disagreements on 4pt vs 8pt.)

- Three values per screen are enough: tight 8, default 16, section 32. Every additional gap value you invent looks like a mistake.

- Space groups things. 8 inside a group (label to its field, title to its subtitle), 24–32 between groups or sections. The eye sees the groups with no dividers needed. Proximity is the cheapest hierarchy there is.

- One margin. 16 on every side of the screen; every section starts on the same line. Nothing indents a few pixels for no reason. (20 is an acceptable alternative standard if used everywhere; see Disagreements.)

- Equal card padding. The same padding on all four sides of a card, including the bottom. 16 for compact cards, 24 for roomy ones — pick one per card type and never mix within a screen.

- Padding follows type. Bigger text needs proportionally more breathing room around it; a 16pt title wants roughly 32 of space below it before the next section.

- Standardize component heights. Rows, inputs and buttons of the same kind share one height (for example all inputs and list rows at 56). Mixed heights (56 here, 69 there) are a quiet source of "feels off".

- Audit before fixing: list every spacing value on the screen. The off-scale values are the mess; snap each to the nearest scale value.

- Forms specifically: 8 from header to caption, 8 from label to input, generous space between field groups, and never cram the form against the screen edge or into a tight container.

- Mobile layout basics: design for vertical scrolling, show less (hide secondary columns and side content), keep media flexible with room around the subject, and give sections breathing room instead of cramming.

## 3. Typography

- One type scale, four to five sizes per screen, no more. Mobile default: 14 (secondary), 16 (body), 20 (section title), 28 (screen title or hero number). A ratio-built scale (16 × 1.25 = 20, 25, 31, 39) is the alternative when you want more drama; either way, sizes come from the scale, never invented per element.

- Body text is 15–16 minimum. Smaller text (12–13) is for captions, labels and metadata only, never paragraphs. Nothing below 12 anywhere. (See Disagreements: tiny-text systems vs 16pt-minimum systems.)

- Two weights are enough: regular (400) for reading, semibold or bold (600–700) for what leads. Making everything bold is not hierarchy.

- Line height shrinks as size grows: about 1.5 for body text, about 1.2 for headings and big titles.

- Left-align body text. Centered paragraphs are hard to read; center only short hero text, empty states and single-line labels.

- Grey for details, but readable: secondary text still meets 4.5:1 contrast against its background.

- Line length: on mobile this mostly takes care of itself, but don't let text run edge to edge without the screen margin; 60–70 characters per line is the readability ceiling on larger screens.

- Respect Dynamic Type / font scaling. A large share of iPhone users run enlarged text; test every screen at the biggest text sizes and let layouts grow instead of clipping.

- One font family per app, chosen deliberately. A distinctive font (Geist is the current fashion) is one of the fastest ways to not look like default AI output — but the system font with a real scale beats a custom font with random sizes. Mono for numbers that change or align in columns.

## 4. Color

- 60-30-10. 60% dominant (background/neutrals), 30% secondary (cards, nav, containers — usually a shade of the 60, a few steps lighter or darker, which is what creates depth), 10% one accent/brand color.

- The accent means "tap this". It goes on the primary button and key actions only — Spotify's green lives on the play button, Pinterest's red on save. If you squint at the screen and more than one thing stands out, you're using too much brand color.

- One signal color, everything else ink and paper. If users can't tell what to tap, the accent is spread too thin, not too weak.

- Same palette, different proportions is a different design. Most "messy color" is amounts, not hues: seven bright colors at equal strength reads chaotic; the same colors at 60-30-10 reads premium.

- Semantic colors (success, warning, error) are exempt from the ratio but not from restraint: use them for state, never decoration.

- Contrast: 4.5:1 minimum for body text (WCAG AA), 3:1 for large text and essential icons. Check grey-on-grey and accent-on-white specifically; those are where apps fail.

## 5. Buttons and actions

- One primary action per screen. Everything else is secondary (outlined/tonal) or ghost (text only). Multiple identical bright buttons destroy hierarchy and nobody knows where to click. The primary + ghost pairing covers auth, forms, confirmations and destructive flows.

- Thumb-sized: 48 tall minimum for any tappable element, 8 between adjacent targets. The tap target can be larger than the visible element; small icons get invisible padding to reach 48.

- Labels say what happens: "Create account", "Book Tue 8, 10:00", not "Submit" or "OK". Verb + object, and include the value when there is one ("Pay $24.90").

- Design every state: default, pressed, loading, disabled, and selected where applicable. Unclear selection states are a top "feels off" cause. Disabled must look disabled without becoming invisible.

- Pressed feedback: buttons shrink a tiny bit or darken on press, immediately. No feedback reads as broken.

- Destructive actions are never the primary-styled button in a confirmation; the safe action gets the weight, destruction gets the red text.

## 6. Cards, radius, shadow

- A card has one clear hierarchy: image, title, details — title leads, details quieter and greyer. One primary action per card, not three.

- Nested corner radius: inner radius = outer radius − padding − border width. A 36-radius card with 24 padding holds a 12-radius element; a 12-radius card with 4 padding and a 1px border holds a 7-radius button. Same radius inside and out makes the corner gap uneven, which is exactly the "slightly off" people feel. Floor: never go below half the outer radius; with very roomy padding the inner element just uses its own standard radius.

- Radius is personality and a system: pick a small radius scale (for example 8 / 12 / 16 / 24 / full) and assign by component size — bigger components, bigger radius. Random radii per component read as guessing.

- Shadows: one heavy dark shadow makes a card look stuck on; more blur makes it dirty. Stack three faint layers instead — tight, medium, wide-soft — each around 6% black. In dark mode, drop shadows entirely (see below).

- Borders vs shadow vs background shift: pick one separation method per surface type and stay with it. Hairline borders in alpha (black or white at low opacity) adapt across backgrounds; fixed grey hexes don't.

## 7. Dark mode

Dark mode is not inverted light mode. Inverting gives glowing shadows, pure black and neon colors.

- Skip pure black; start near-black (for example #121417). Pure black saves OLED battery but kills depth — nothing sits lower than black, so every surface fights for one plane. (See Disagreements.)

- Lightness is elevation: higher surfaces are lighter (#1C1F24 → #262A31), not shadowed. Sheets and popovers get the brightest background because they're closest.

- Soften text: off-white (#E6E8EB) for titles, grey (#A0A6AE) for the rest, in about three tiers. Pure white on near-black burns after one paragraph. Still check 4.5:1.

- Desaturate the brand color (roughly 76% → 45% saturation, same hue, lighter) so it stops vibrating/glowing past its edges.

- Dim photos slightly in dark mode so they don't steal attention; redraw illustrations rather than dimming them.

- No white flash: launch screen and loading states match the theme.

## 8. Motion and premium feel

Motion is the biggest premium lever after the static system is right — and the easiest to overdo.

- Anything that changes should move, not jump: numbers roll to their new value, lists animate insertions, toggles slide.

- Keep animations around 0.2 seconds. Fast enough to never feel slow, slow enough to be seen.

- Save the biggest animation for the app's biggest moment (one celebration, with haptics, for the one achievement that matters). Celebration everywhere is noise.

- Skeleton loaders instead of spinners: a soft pulsing outline of the screen feels faster because users can see where everything goes.

- Haptics matched to meaning: soft tap on reorder/selection, success pattern on success, error pattern on error. Buttons shrink slightly on press.

- Ambient background motion (slow shader, gradient drift) can make an app feel alive; pause it in Low Power Mode and honor Reduce Motion. Stillness for people who asked for stillness.

- Start with the spot people touch most. You don't need all of this at once.

## 9. Anti-slop checklist

The tells of default AI design, all to avoid unless deliberately chosen:

- Purple/blue gradients as the brand, glowing buttons, glassmorphism on every surface.
- Emojis as icons or on every label. Use one real icon set (Lucide, Hugeicons, SF Symbols) at one stroke weight and size system.
- Default component-library look left uncustomized (stock shadcn/Tailwind defaults, default fonts).
- Three identical feature boxes, generic dashboard cards, copycat layouts with no reference behind them.
- Random spacing, seven font sizes, ten colors at equal strength — the systems above are the antidote.

The fix is never "more decoration". It's references, a locked style guide, specific prompts with an avoid-list, and the systems in sections 1–8.

## Where creators disagree, and the resolution

- **8pt grid vs 4pt grid.** Most spacing reels teach 8pt (8/16/24); a minority teach a 4pt grid; the most detailed system uses 4, 8, 16, 24, 32, 48. Resolution: 8-based scale with 4 allowed only for tight internal gaps (icon-to-label, chip padding). Pure 4pt invites the random-looking values the system exists to kill.

- **Screen margin 16 vs 20; card padding 16 vs 24.** Ale's spacing reel uses a 16 margin and 16 card padding; the same creator's card reel uses 24 card padding; Matt D. Smith standardizes on 20 with strategic 16. Resolution: any of these works; inconsistency doesn't. Default 16 margin, 16 padding for compact cards, 24 for hero/roomy cards, and never mix within a screen.

- **How small text may go.** Zander Whitehurst shows Apple/Netflix tiny-text systems (12 smallest, 13 captions, 15 body); others insist body text starts at 16 and 16–18 is the comfortable minimum. Resolution: 15–16 body, 12–13 only for captions/metadata, nothing under 12, and Dynamic Type support decides ties — if it breaks at large text sizes, it's too small.

- **Type scale shape.** Four fixed sizes (14/16/20/28) vs ratio scale (×1.25: 16/20/25/31/39) vs six-step desktop scale (16–64). Resolution: four sizes for utility screens, ratio scale when the screen has a hero number or editorial feel. The agreement underneath: sizes come from a scale, 4–5 per screen max.

- **Bold vs semibold for emphasis.** Ale: regular + bold. DesignMotion: regular + semibold. Resolution: semibold for UI labels and titles (bold gets heavy at small sizes), bold reserved for hero numbers. Two weights either way.

- **What the 30 in 60-30-10 is.** DesignMotion: same hue, slightly lighter (cards/nav). Ayzz: 30% accent colors, 10% primary. Charles Liu: 30 is a shade of the 60. Resolution: 30 = surfaces derived from the background (shades of the 60); true accent color stays at 10 and means "tap". The Ayzz version risks accent overload on mobile.

- **Extreme hierarchy vs systematic hierarchy.** Ayo Ships: skip the middle sizes, one thing huge, everything else tiny, three planes with overlap. The systems creators: gradual scales everywhere. Resolution: extreme hierarchy for hero/marketing/celebration screens; systematic scale for utility screens people use daily. Mixing both on one screen is the mess.

- **Glass, heroes and ambient light vs flat minimalism.** Zee UIUX's six prompts add full-bleed hero, layered glass, ambient gradients; the anti-slop creators name glassmorphism and gradients as the #1 AI tell. Resolution: glass/hero is a deliberate style for media-rich screens with real imagery; as a default skin over lists and forms it's slop. If there's no real image, there's no hero.

- **Pure black dark mode.** OLED battery and true-black aesthetics vs depth and readability. Resolution: near-black default; pure black only as a user-selectable option or for media-viewing screens.

- **Radius formula.** Simple version: outer = inner + padding. Ariakit's correction: subtract border too, floor at half the outer radius, and the subtraction stops applying at large padding. Resolution: use the corrected formula; the simple one is close enough only when there's no border and padding is small.

- **Custom font vs system font.** Saban: Geist, never defaults. Cecilia/Apple-platform creators: system type with Dynamic Type done properly. Resolution: custom font for brand surfaces and headings if you must; body text in a highly legible font with full Dynamic Type support. A custom font that breaks text scaling loses.

- **Copy premium apps vs find your own look.** "Great designers steal" (copy Mobbin references closely) vs lock your own style guide. Resolution: steal structure, spacing and interaction patterns; make color, type and iconography your own. Copied structure reads premium; copied identity reads clone.

## Copyable master prompt

Paste this into an AI design/coding tool, fill the brackets, and reuse it for every screen:

```
Design this mobile screen using my locked style guide. Keep the same
content, data and features; change only the design.

Reference feel: [app/screen names]. Avoid: purple gradients, glassmorphism,
emojis as icons, glowing buttons, default component-library look.

Hierarchy: one primary fact, largest on screen; details visibly secondary;
one primary action. No two elements almost-the-same size.

Spacing: one scale only — 4, 8, 16, 24, 32, 48. 16 screen margin,
everything starts on the same line. 8 inside groups, 24-32 between
sections. Equal padding on all sides of every card. Same-kind components
share one height.

Typography: four sizes only — 14 secondary, 16 body, 20 section title,
28 hero. Regular for reading, semibold for what leads. Line height 1.5
body, 1.2 headings. Left-aligned. Secondary text still 4.5:1 contrast.
Nothing below 12. Support Dynamic Type.

Color: 60% [background], 30% [surface shade of background], 10% [accent]
on the primary action and key taps only. Accent means "tap this".
Squint test: only one thing stands out.

Buttons: one primary per screen, rest secondary/ghost. 48 tall minimum,
8 between targets. Labels say what happens, with values ("Pay $24.90").
Pressed, loading, disabled and selected states designed.

Cards: image, title, details hierarchy; one action. Inner radius =
outer radius - padding - border. Radius from one scale: 8/12/16/24.
Shadows: three faint stacked layers, ~6% black each, or hairline alpha
borders — one method only.

Dark mode (if applicable): near-black #121417, elevation by lighter
surfaces not shadow, off-white text in three tiers, desaturated accent,
dimmed photos, 4.5:1 contrast.

Motion: changes animate, ~0.2s; numbers roll; skeleton loaders, not
spinners; haptics matched to success/error; honor Reduce Motion.
```

## Audit checklist

Run down a finished screen and count:

- Spacing values used: all on the 4/8/16/24/32/48 scale? Three or fewer per screen?
- Font sizes used: four or fewer? Weights: two or fewer? Anything under 12?
- Colors: does the squint test show one standout? Is the accent only on taps?
- Primary buttons: exactly one? All targets 48+ with 8 between?
- Margins: does everything start on the same line? Card padding equal on all sides?
- Nested radii: inner = outer − padding − border?
- States: pressed, loading, disabled, selected all designed and distinguishable?
- Contrast: body and secondary text at 4.5:1 in light and dark?
- Dark mode: near-black, lightness elevation, desaturated accent, no glowing shadows?
- Largest text size: does the layout survive Dynamic Type at maximum?
- Slop tells: gradients, glass, emoji icons, default components — present only if chosen?

## Sources

Curated from Instagram reels, December 2026 research. The rules above are synthesized, not quoted; watch the originals for the before/after demos.

Spacing and layout:
- @ale.uiux, 5 spacing rules — https://www.instagram.com/reel/Dgig3Y7J2PI/
- @designmotionhq, snap it to 8 — https://www.instagram.com/reel/DgVo33kB_Tt/
- @zanderwhitehurst, form spacing system — https://www.instagram.com/reel/DfFFnkBOllG/
- @mds (Matt D. Smith), spacing and component heights — https://www.instagram.com/reel/DOYbdIDgIJl/
- @sa3duix, 4pt grid (the dissent) — https://www.instagram.com/reel/DhTG2jxip_8/
- @zachex, 5 rules for clean mobile design — https://www.instagram.com/reel/DaWF-WDMIor/

Typography:
- @ale.uiux, 5 type rules — https://www.instagram.com/reel/DgrhpdCpN7m/
- @designmotionhq, one ratio type scale — https://www.instagram.com/reel/DgIx_3JAIKg/
- @zanderwhitehurst, tiny text done right — https://www.instagram.com/reel/DQ6k5IGCMnk/
- @ayzz.thedesigner, typography rules — https://www.instagram.com/reel/DVq1B21iNSk/

Color:
- @designmotionhq, 60-30-10 — https://www.instagram.com/reel/DVLUTTWDHpz/
- @charles.unemployed, 4 color rules — https://www.instagram.com/reel/DgF87sHR-mS/
- @ayzz.thedesigner, same palette, different proportions — https://www.instagram.com/reel/DXa4I7jgnFT/

Hierarchy and buttons:
- @ayoships, three planes and signal color — https://www.instagram.com/reel/Dd-o8qwRHYh/
- @ale.uiux, 4 button rules — https://www.instagram.com/reel/Df8GpU_JRPy/
- @zanderwhitehurst, stop overusing primary buttons — https://www.instagram.com/reel/DW3nH1YCIRC/
- @zeeuiux, six prompts instead of "make it modern" — https://www.instagram.com/reel/DhbUZHMgvhZ/

Cards, radius, shadow:
- @ale.uiux, 5 card rules — https://www.instagram.com/reel/DgHedlfpcUY/
- @ariakitjs, nested corner radius math — https://www.instagram.com/reel/DgVq7kDSK1N/
- @cielowebdesign, stacked shadows — https://www.instagram.com/reel/DgjKFckxvpO/

Dark mode:
- @ale.uiux, light to dark the right way — https://www.instagram.com/reel/Dgayat5pgPa/
- @designmotionhq, dark mode is a system — https://www.instagram.com/reel/DctFPo-tTQO/
- @charles.unemployed, elevation in dark mode — https://www.instagram.com/reel/Dg5UGwhymZ4/

Motion, premium, anti-slop:
- @ceciliakimdesign, motion that feels premium — https://www.instagram.com/reel/DfF2EGqSuGI/
- @janustiu, spotting and fixing vibe-coded design — https://www.instagram.com/reel/DeF_n47Ob6B/
- @saban.talks, fonts, icons and components vs AI slop — https://www.instagram.com/reel/Dcu7QIHPV0A/
