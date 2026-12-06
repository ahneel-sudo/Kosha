# Kosha design system

Kosha is a quiet backup companion. It should look like part of macOS, feel calm
when everything is fine, and be plain about the one thing that needs attention.
Values live in `design-tokens.json`; the Swift source of truth is
`Sources/Kosha/UI/KoshaStyle.swift` (colours, marks, cards) and
`Sources/Kosha/UI/Space.swift` (spacing, radii). `design-preview.html` shows the
tokens and components in light and dark mode.

## Principles

1. **Calm by default.** Most of the time the answer is "up to date". The screen
   says that once, in green, and gets out of the way.
2. **One colour per meaning.** Green means healthy. Amber means look at this. Red
   appears only in History for a failed backup. Blue is the OneDrive cloud. The
   Mac's own accent colour is for actions (Back Up Now), so buttons feel native.
3. **Words, not just colour.** Every status has a label ("Up to date", "Needs
   attention"), so colour is never the only signal.
4. **Mac-native.** System font and text styles, system controls, SF Symbols,
   Finder's own folder icons. Kosha adds a warm surface, one green and the logo.

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| surface | #FAF8F4 | #1F1F21 | Window and popover background. Warm off-white instead of grey, so Kosha feels gentler than a settings pane. |
| card | #FFFFFF | #2A2A2D | Cards on the surface. |
| line | #E7E3DC | #3A3A3E | Card borders and dividers. Cards are told apart by this line, not by shadow. |
| green | #017A53 | #3CC48F | Healthy status, logo, selected settings page. |
| greenSoft | #E3F2EB | #173328 | Privacy note and healthy tints. |
| onGreen | #FFFFFF | #0B2A1E | Symbol on a green fill (the big check). |
| amber | #9C5A00 | #F2A93B | Needs attention, warnings, text that explains a problem. |
| amberSoft | #FBF0DE | #3A2C14 | Warning panels. |
| onAmber | #FFFFFF | #2A1A00 | Symbol on an amber fill. |

Text uses the system label colours (primary, secondary, tertiary), which already
meet contrast on both surfaces and follow Increase Contrast.

The logo keeps its own two greens (cloud #015A37, folder #019365). The UI green is
a little deeper than the folder so it passes contrast as text. In dark mode the
mark uses lighter greens (cloud #2F8F65, folder #67D9A6) so the cloud doesn't
vanish on the dark surface: `Resources/KoshaMark-dark.png`, drawn by
`design/kosha-mark.py --dark`.

**Changed in 1.1** (contrast, WCAG 2.2 AA):

- green light #01875C → #017A53. Old: 4.28:1 on the surface and 3.93:1 on
  greenSoft, below 4.5:1 for text. New: 5.06:1 and 4.65:1.
- amber light #B86A00 → #9C5A00. Old: 3.88:1 on the surface, 3.65:1 on
  amberSoft. New: 5.11:1 and 4.80:1.
- New onGreen and onAmber for dark mode. White on the dark-mode green is 2.21:1
  and on the dark-mode amber 2.00:1, too faint for the check and "!" marks. Dark
  ink gives 6.95:1 and 8.44:1.
- System `.orange` text (folder rows, dashboard warnings) was 2.2:1 on white.
  It now uses `amber`.

## Type

System font, system text styles only, so Kosha matches every other Mac app and
respects the person's text settings.

| Style | Size | Use |
|---|---|---|
| largeTitle, bold | 26 | Dashboard headline |
| title, bold | 22 | Setup step titles |
| title2, semibold | 17 | Popover status, section titles |
| headline | 13 semibold | Card titles, folder names |
| body | 13 | Running text |
| callout | 12 | Status lines, paths, times |
| caption | 10 | Fine print under controls |

Fixed sizes (`.system(size:)`) are kept for drawn marks only: the wordmark and the
symbols inside the status circle, which scale with the mark.

## Spacing and shape

A 4 pt grid: 4, 8, 12, 16, 20, 24, 32. `tools/grid-lint.sh` fails the build check
on any other number in layout code; drawing code is marked `// grid: ok`.

Two radii: 8 for small things (choice rows, the privacy note), 12 for cards.
Continuous corners everywhere, as macOS draws them.

## Components

- **KoshaWordmark**: the logo mark beside "Kosha" in bold, primary colour. Setup
  header and popover header.
- **OverallMark**: the round status mark. Green with a check (up to date), a
  filling ring (copying), amber with "!" (attention), grey with pause bars
  (paused), dashed green with an up arrow (not backed up yet).
- **StatusBadge**: small symbol plus words, for a folder's state.
- **FolderIcon**: Finder's own icon for the folder, so Desktop and Documents look
  the way they do in Finder.
- **KoshaCard**: white card, 1 pt line, radius 12, padding 16.
- **PrivacyNote**: shield symbol and the one-line promise, on greenSoft.
- **ProgressRing**: green ring filling with progress; a turning quarter when the
  amount isn't known yet.
- **Menu-bar icon**: a template image drawn in code (folder with check, ring,
  "!", or pause bars), so macOS tints it for light, dark and tinted menu bars.

## Motion

Only to show work happening: the ring fills (ease out, 0.3 s) and turns while
counting. Nothing animates on appear. With Reduce Motion on, the ring stands
still and fills without animating.

## Voice

Short, calm, specific. "Your folders are up to date." "Next backup: Today at
6:00 PM." "Copied 12 changed files." "OneDrive will upload these files."
"Kosha couldn't copy this file. Try again." No exclamation marks, no jargon.

## Audit (5 December 2026)

Scores out of 10 before the fixes, with the fix for each finding. Status after the
fixes is in the table that follows.

| # | Area | Score | Findings and fixes |
|---|---|---|---|
| 1 | Colour consistency | 6 | System `.orange` in `FolderRow.swift:29`, `DashboardPage.swift:223, 241, 257, 268`, `HistoryPage.swift:108, 194`; system `.green` in `HistoryPage.swift:193`. The notice bar uses the old accent `Palette.accent` (`MainView.swift:88, 102`). Use KoshaColor.amber, KoshaColor.green and KoshaColor tints. |
| 2 | Type hierarchy | 8 | System styles throughout. Fixed sizes only in drawn marks. No change needed. |
| 3 | Spacing rhythm | 9 | 4 pt grid enforced by lint. `AppearanceSettings.swift:33, 76` hard-code radii 12 and 8: use `Radius.card` and `Radius.small`. |
| 4 | Component consistency | 6 | Two card components: `KoshaCard` (new screens) and `Card` (`MainView.swift:107`, used by History), so History still looks like Kosha 1.0. Warnings use orange-tinted panels while the privacy note uses greenSoft. Make `Card` an alias of `KoshaCard` and give warnings amberSoft. |
| 5 | Responsive layout | 7 | The setup window is a fixed 560 × 640 with no scrolling. Step 3 with the OneDrive warning and several accounts can run past the bottom. Wrap each step's body in a ScrollView. |
| 6 | Dark mode | 6 | Every token has a dark value, but white symbols on the dark green and amber fills are 2.21:1 and 2.00:1: use onGreen and onAmber. The logo's dark cloud (#015A37) almost disappears on the dark surface, so the mark in the popover and setup header reads as a lone folder. Ship a dark-mode mark with a lighter cloud (`KoshaMark-dark.png`) and pick it by colour scheme. |
| 7 | Motion | 7 | Purposeful, but `ProgressRing` turns forever regardless of Reduce Motion (`KoshaStyle.swift`, ProgressRing). Read `accessibilityReduceMotion` and hold still. |
| 8 | Accessibility | 5 | Contrast failures above. The setup schedule choices use `.buttonStyle(.plain)` (`SetupView.swift`, `choice`), which removes the keyboard focus ring. Add a focus ring or use radio buttons. |
| 9 | Information density | 8 | Popover and cards say one thing each. Dashboard folder cards could drop "Last time:" when nothing was copied. |
| 10 | Polish | 7 | Empty states and "counting…" exist. Custom choice rows have no hover state. The Appearance setting still offers 11 accent colours, which now fight with the green brand; keep "System" and drop the rest, or hide the setting. |

**Generic-design check:** clean. No gradients in the interface (only a faint warm
gradient on the app-icon tile), no glass, no purple defaults, no decorative
animation. The accent list in Appearance is the one leftover from a template and
is covered in row 10.

### Fixed

| # | Fix |
|---|---|
| 1 | Orange, green and the old accent replaced with KoshaColor amber, green, amberSoft and a neutral notice bar. Red stays for a failed backup in History. |
| 3 | AppearanceSettings removed, with its hard-coded radii. |
| 4 | `Card` now draws `KoshaCard`, so History matches the dashboard. Warnings use amberSoft. |
| 5 | Each setup step scrolls inside the fixed window. |
| 6 | onGreen and onAmber on the status marks; dark-mode logo with lighter greens. |
| 7 | ProgressRing holds still and fills without animation under Reduce Motion. |
| 8 | Contrast fixed (green #017A53, amber #9C5A00). Setup schedule choices are focusable with the system focus ring, picked with Space or Return, and read as selected buttons by VoiceOver. |
| 10 | The accent picker is gone: Kosha is green, buttons follow the Mac's accent. Setup choices darken their border on hover. |

Left as is: row 9 (density) is a wording choice, not a defect.
