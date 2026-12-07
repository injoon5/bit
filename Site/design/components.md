# Components

Every component on bit.injoon5.com, with exact values and the Tailwind v4 classes that produce them.
The mockups (`pages/*.html` + `pages/site.css`) are the reference; where this file and the CSS disagree, the CSS wins.

Token names are from `tokens.css` (`@theme`). So `bg-paper`, `text-ink-2`, `text-lead`, `rounded-stage`, `ease-out`, `animate-rise`, `max-w-page`, `drop-shadow-window` are real utilities once the builder imports that file. Durations are plain custom properties: use `duration-(--duration-hover)`.

Rules that apply everywhere:

- **One accent.** Vermilion (`caret`) appears only as: the headline caret, the current-page marker in the nav and TOC, the focus ring, the link underline on hover, the text selection, the wordmark stem, and the caret in the live demo. Buttons are ink, never vermilion.
- **Fonts.** `font-sans` (Allo, then Pretendard) for display, headings, body and buttons in English. `font-small` (Pretendard) for everything under about 14px and for all Korean UI text. Korean headings fall through Allo to Pretendard automatically.
- **Korean.** `:lang(ko) { word-break: keep-all }`. Korean headings (h1–h3) are Pretendard throughout, Latin words included, because Allo beside Hangul reads small and tight: display `font-small font-[680] leading-[1.2] tracking-[-0.02em]`, title `font-[660] leading-[1.28] tracking-[-0.018em]`, heading `font-[650] leading-[1.4]`, lead `leading-[1.62]`.
- **Headings** use `text-balance`, paragraphs `text-pretty`. English headings and `.heading` set `font-variation-settings: "ROND" 100`.
- **Italic.** Neither font has one and `font-synthesis: none` is global. Only `<i>` in the live demo sets `font-synthesis: style`.
- **Order.** A section is heading, paragraph, picture, caption, in that order, everywhere. A caption sits directly under its picture (`mt-3`).
- **Focus.** `:focus-visible { outline: 2px solid var(--color-caret); outline-offset: 3px }`: `focus-visible:outline-2 focus-visible:outline-offset-3 focus-visible:outline-caret`.
- **Hover** styles sit behind `@media (hover: hover) and (pointer: fine)`. In Tailwind v4 `hover:` already does this.
- **No cards for text.** Lists are hairline-separated rows (`border-t border-line`). Boxes are only for things that are objects: the demo, code, tables, fields, captures.

## Layout

| | Value | Tailwind |
|---|---|---|
| Page container | max 1200px, side gutter 20px (≤760px) / 40px / 120px at 1440 | `mx-auto w-full max-w-page px-5 md:px-10` |
| Prose column | 39rem (62–72 characters) | `max-w-prose` |
| Section spacing | `clamp(88px, 12vw, 168px)` above each section | `pt-[clamp(88px,12vw,168px)]` |
| 12-column split | text 5 columns, media from column 7 (or 6 for `.b.wide`); stacks under 900px | `grid grid-cols-12 gap-x-6 gap-y-10` + `col-span-5` / `col-start-7 col-end-13` |
| Pair | 2 columns, 5fr / 7fr on the home page and 1fr / 1fr on Features, gap 48px. Each block is `grid grid-rows-subgrid row-span-3` (heading, paragraph, picture) so the two pictures start level. One column under 900px, blocks `clamp(72px,12vw,112px)` apart | `grid grid-cols-[5fr_7fr] gap-x-12 max-[900px]:grid-cols-1` |

## Type roles

| Role | Size / line / tracking / weight | Tailwind |
|---|---|---|
| Display (h1) | clamp(40px → 72px) / 1.04 / -0.032em / 640 | `text-display` |
| Title (h2) | clamp(28px → 40px) / 1.12 / -0.024em / 620 | `text-title` |
| Heading (h3) | 21px / 1.3 / -0.014em / 600 | `text-heading` |
| Lead | clamp(18px → 21px) / 1.45 / -0.01em / 440, `ink-2` | `text-lead text-ink-2` |
| Body | 17px / 1.55 | `text-body` |
| UI | 15px / 1.4 / 500 | `text-ui font-medium` |
| Small | 14px / 1.5, Pretendard | `font-small text-small` |
| Caption | 13px / 1.45, Pretendard, `ink-2` | `font-small text-caption text-ink-2` |
| Code | 13.5px / 1.6, mono | `font-mono text-code` |

The exact numbers are the `--text-*` tokens; this table is for orientation.

## Header

Sticky, 64px tall (56px ≤760px), paper at 92% opacity (no blur). A 1px `line` hairline appears once the page has scrolled 8px.

- Classes: `sticky top-0 z-20 h-16 max-md:h-14 bg-paper/92 border-b border-transparent transition-[border-color] duration-(--duration-swap) data-[stuck]:border-line`
- Wordmark: the SVG from `Branding/svg`, 21px tall, `text-ink` with the stem `fill-caret`. Links home.
- Nav links (Features, Download, Server, Changelog, GitHub ↗): `px-3 py-2 rounded-lg text-ui font-medium text-ink-2 hover:text-ink transition-colors duration-(--duration-hover)`.
- **Current page:** text `ink`, plus a 3×15px vermilion bar at the link's left edge (`before:absolute before:left-[3px] before:top-1/2 before:-mt-[7.5px] before:h-[15px] before:w-[3px] before:rounded-sm before:bg-caret`). No underline, no pill.
- Right side: language link (`한국어` / `English`, with `lang`), then a small ink button "Download" (hidden on the Download page, where the language link loses its right padding and ends on the container edge: `-mr-3`).
- **≤760px:** nav and language link hide; a 40px round menu button opens a `<details>` panel: `absolute right-0 top-12 min-w-[216px] p-2 bg-surface border border-line rounded-card shadow-[0_12px_32px_rgb(0_0_0/0.12)] origin-top-right`. Links are 44px tall rows; current page gets `bg-sunk`.
- States: default, hover (colour), focus-visible (ring), current, stuck.
- Motion: border colour 200ms `ease`. Menu panel enters `opacity 0 → 1`, `scale(0.96) → 1`, 200ms `ease-out`, from the top-right corner (its trigger). No exit animation (a `<details>` closes at once). Reduced motion: the panel appears without scale.

## Buttons

| Variant | Values | Tailwind |
|---|---|---|
| Primary | 46px tall, 22px side padding, pill, `ink` on `on-ink`, 16px / 560 | `inline-flex items-center justify-center gap-2 min-h-[46px] px-[22px] rounded-pill bg-ink text-on-ink font-[560] tracking-[-0.008em] whitespace-nowrap` |
| Quiet | same, `sunk` background, `ink` text | `bg-sunk text-ink` |
| Small | 36px tall, 15px padding, 15px text | `min-h-9 px-[15px] text-ui` |
| Text link | underlined, underline `ink-3`, turns vermilion on hover | `underline decoration-ink-3 underline-offset-[0.18em] decoration-from-font hover:decoration-caret` |

- Leading icon (download arrow) is 17px, stroke 1.8, `-ml-[3px]`.
- ≤520px the hero's two buttons stack, full width, primary on top.
- States: hover `bg-ink-hover` / `bg-sunk-hover`; active `scale-[0.97]`; focus-visible ring with pill radius. There is no disabled state on the site.
- Motion: `transition-[transform,background-color]`, transform 140ms `ease-out`, colour 160ms `ease`. Transitions, so a fast second press retargets. Nothing changes under reduced motion (a 3% scale is feedback, not travel).
- Korean buttons use Pretendard at weight 620.
- The **Deploy to Cloudflare** button is Cloudflare's own image (`pages/deploy-button.svg`, 40px tall), with the same press scale. Don't restyle it.

## Hero (home)

- h1 `text-display`, max 14.5em wide. A grey `#` hangs in the left margin (`absolute right-full mr-[0.26em] text-ink-3 font-[560]`, `aria-hidden`), the way bit shows a heading's marker on the caret's line. It is hidden at 1340px wide and below, where there is no margin to hang it in.
- **Caret** after the last word: `inline-block w-[0.115em] h-[0.92em] rounded-full bg-caret ml-[0.09em] align-[-0.1em] animate-caret` (`aria-hidden`).
- Lead: `text-lead text-ink-2 max-w-[34em] mt-6`. Buttons `mt-8`: primary "Download for Mac", quiet "Install on iPhone". Caption line `mt-[18px]`.
- Media: the real Mac window on a stage (see Captures), `mt-[clamp(48px,7vw,88px)]`, loaded eagerly. English shows "Writing in bit", Korean "올림픽이 남긴 것".
- Motion (the page's one entrance, played once on load). The headline leads and travels furthest; the text under it is one unit; the window settles last:

| Element | Role | Starts | Duration | Motion |
|---|---|---|---|---|
| h1 | lead | 0ms | 600ms `ease-out` | fade + 12px rise |
| lead, buttons, caption | support, together | 80ms | 520ms | fade + 8px rise |
| stage with the window | support | 150ms | 640ms | fade + 10px rise |
| caret | decoration | 900ms | 1.1s × 3, `steps(1)` | blinks three times, then stays lit |

  The rise distance is `--rise` on each element, read by the one `rise` keyframe. Everything is clickable from the first frame. Reduced motion: no rise, no blink; the caret is simply there.

## Captures

Every picture of bit is a real capture (see SPEC.md). Frames are used only where they help: the Mac window is its own frame, the phone gets an outline, and a crop gets a hairline.

| Pattern | What | Values |
|---|---|---|
| **Window** | a Mac window PNG with its own transparent corners | no border, no radius; `drop-shadow-window` (three stacked drop-shadows that follow the window's corners; in dark a half-pixel white ring keeps its edge) |
| **Stage** | a quiet `sunk` panel that holds a window, a phone or a sheet | `relative overflow-hidden rounded-stage bg-sunk`; hero stage `aspect-[1200/700] px-[5%] pt-[5%]` with the window running off the bottom |
| **Crop** | a rectangular crop of a capture, shown flat | `overflow-hidden rounded-card border border-line bg-surface` |
| **Phone** | an iPhone 17 outline around a Simulator capture | below |
| **Sheet** | a share page (inside a drawn browser window) or a print sheet standing on a stage | stage `aspect-[10/9] px-[10%] pt-[9%]`; image full width, `rounded-t-[5px]` (paper: `rounded-t-[2px] bg-white`), a 1px ring and one soft shadow; it runs off the bottom |

- Phone frame: `relative aspect-[431.4/903.4] bg-[#0B0B0C] rounded-[16.2%/7.75%] shadow-[inset_0_0_0_1.5px_#3A3A3E,0_0_0_1px_#1A1A1C] drop-shadow-window`. Screen: `absolute inset-[1.63%_3.41%]`, image `size-full object-cover rounded-[13.4%/6.15%]`. Island: `absolute left-1/2 top-[2.75%] w-[28.9%] aspect-[124.6/36.6] -translate-x-1/2 rounded-full bg-black`. Geometry is from the device-frames measurements for iPhone 17. It is an approximation and carries no logo.
- **Sync pair** (home): window at 89% width, phone 20.5% wide standing at the right edge, bottom-aligned. ≤760px the window is hidden and the phone stands alone on a square stage, 58% wide, `pt-[9%]`, running off the bottom.
- **Today** (home): a stage as tall as the crop beside it; the phone is `absolute top-[9%] left-[22%] w-[56%]` and runs off the bottom. ≤900px the stage is square.
- **Korean** (home): `crops/find` as a flat crop at full column width. ≤760px the crop is square and the image is 200% wide, so the search field and results stay readable and the right part is cut.
- **Browser window** (features, share): the one drawn frame, and only the frame is drawn; the page inside is a real share page. `overflow-hidden rounded-t-[10px] bg-surface` with the sheet's ring and shadow. Bar: `h-10 px-[14px] border-b border-line flex items-center gap-[7px]`, three 10px grey dots (not the coloured traffic lights), and a centred address `h-[26px] rounded-[7px] bg-sunk text-xs text-ink-2 truncate`, at most 62% wide, showing `notes.example.com/s/…`. `aria-hidden`.
- **Native** (home): a stage `aspect-[8/7]` with the phone `absolute top-[8%] left-[27%] w-[46%]`, running off the bottom; ≤900px square, phone 58% wide.
- **Light and dark:** each capture is a `<picture>` with a `(prefers-color-scheme: dark)` source, so the app's appearance follows the page's. Print sheets stay white: they are paper.
- **≤760px:** a whole Mac window is unreadable at phone width, so `.window` becomes a crop of the same file without the sidebar: `overflow-hidden rounded-xl aspect-5/4`, image `w-[185%] max-w-none -ml-[39.5%]`.
- Motion: an element with `data-reveal` that starts below the fold fades and rises 14px once as it enters the viewport: `opacity`, `transform`, 600ms `ease-out`, 12% inside the bottom edge. In the sync pair the phone follows the window: 18px, 700ms, 90ms later. Text never moves. Anything the reader jumps past is revealed at once. The class is added by script only when motion is allowed, so with no script or reduced motion the captures are simply there.

## Live markdown demo (home)

The one HTML demo. It must read as a demo, not as a screenshot: it sits in a plain box with the caption "Live demo. Click a line to edit it." and a Reset button, and has no window chrome.

- Box: `bg-surface border border-line rounded-card px-[26px] pt-[22px] pb-6`.
- Lines: `min-h-[1.9em] px-2 py-[3px] -mx-2 rounded-md text-[1.0625rem] leading-[1.6] cursor-text`. Heading line `text-2xl font-[640] tracking-[-0.02em]`.
- States per line: rendered (default); hover `bg-sunk/60`; **editing** `bg-sunk`, shows the markdown source as plain text, `caret-color: var(--color-caret)`.
- Rendering: `# ` heading, `- [ ]` / `- [x]` checkbox, `- ` bullet, `**bold**`, `*italic*` (synthesized slant), `` `code` ``, `==highlight==` (`bg-mark text-mark-ink`: `#FFE58A` on ink in light, `#5A4A12` with `#F3E7B0` text in dark).
- Checkbox: 0.95em, 1.5px `ink-3` border, 4px radius, with a 34px hit area. Checked: `ink` fill and a tick drawn as a mask in `paper`, so it shows in both themes; the text goes `ink-3` and struck through. A click ticks or unticks it without opening the line.
- Behaviour: click or focus a line to edit it; Enter and the arrow keys move between lines; leaving a line renders it. Composition events (`isComposing`) are ignored, so Korean input works. Reset restores the original lines.
- Motion: the swap between source and rendered text is instant, as in the app; animating it would make typing feel slow. A box that was just clicked scales from 0.88 over 180ms `ease-out`. Reset presses to 0.97.

## Native (home)

Between the demo and sync. A split: on the left the heading, a paragraph and three facts; on the right the Library on iPhone, a real capture of stock UIKit. Facts: `mt-8 max-w-[30em]`, each `grid gap-0.5 py-[14px] border-t border-line`, name 600, text `ink-2`. Facts only, no numbers: AppKit and UIKit, no web view, no Electron, TextKit 2, standard controls, Human Interface Guidelines.

## Sync modes (home)

The heading, the sync pair, then two equal columns, each a heading and one paragraph, each topped by a 1px **ink** rule (`border-t border-ink pt-6`), gap 48px; one column ≤760px. Left: nearby, with no internet. Right: from anywhere, through your own server, ending with a text link to the guide (`whitespace-nowrap`). No icons, no badges, no section lead.

## More in bit (home)

An index of the Features page, in place of a lone button. Head: h2 and a text link "See all features" on one baseline (`flex justify-between items-baseline`). List: three columns, gap 48px, closed by a bottom hairline; each item a link row `flex justify-between items-center py-[17px] border-t border-line font-[560]` with a 16px arrow in `ink-3`. Two columns ≤900px, one ≤520px.

- States: hover and active move the arrow 3px right and turn it `ink`, 160ms `ease-out`; focus-visible ring.

## Merge figure (features)

An animated HTML diagram, not a picture of the app. It follows bit's rules: bodies merge per paragraph, and a field keeps the value with the later clock.

- **Stage:** `relative rounded-stage bg-sunk p-6`, a 2-column grid, gap 16px (≤760px: `p-[14px]`, gap 10px, card text 13px, the field's label hidden).
- **Card** (a version of the page): `bg-surface rounded-card px-[18px] pt-[14px] pb-[18px]` with a 1px `line` ring. Inside: a caption ("Mac, offline"), the title (18px / 650), a field row (label `ink-3`, value 600, time `ink-3` tabular at the right, hairline under it), then paragraphs (15px / 1.5, `ink-2`).
- **Edit:** `bg-added text-added-ink rounded-[4px] px-[5px] py-[2px]` around the text, cloned per line.
- **Content:** Mac changes paragraph 2 and sets Status at 9:41. iPhone changes paragraph 3 and sets Status at 9:47. After sync: Mac's paragraph 2, iPhone's paragraph 3, iPhone's Status.
- **Merged card:** one card wide (`w-[calc(50%-var(--gap)/2)]`), centred between where the two cards stood, as tall as they are; caption "After sync".
- **Replay:** a text button under the stage, right-aligned, 13px / 560 `ink-2`; hover `bg-sunk text-ink`; press `scale-[0.97]`. Hidden and disabled until the page is merged.
- Without script the two versions and the merged page all stand in the grid, the merged one centred under them.

Timeline (starts when 60% of the figure is in view; Replay restarts it after the cards come apart):

| Element | Role | Starts | Duration | Motion |
|---|---|---|---|---|
| Mac's edits | support | 0ms | 320ms `ease` | highlight fades in |
| iPhone's edits | support | 180ms | 320ms `ease` | highlight fades in |
| The two cards | lead | 1250ms | 640ms `cubic-bezier(0.77,0,0.175,1)` | each travels half its width and half the gap toward the centre, so they meet there; fade out 200ms from 1690ms |
| Merged card | support | 1670ms | 220ms `ease` | fade in where the cards meet, no movement |
| Replay | decoration | 2200ms | 240ms `ease` | fade in |

The cards cross-fade into the merged page only as they land, so moving text never shows over still text. Coming apart (Replay) is 300ms with no delays. Timers are cleared on every run, so a second click cannot stack two runs. Reduced motion: nothing slides; the cards and the merged page cross-fade in 200ms.

## Code and terminal

- Block: `relative bg-surface border border-line rounded-field`, `pre` `px-[18px] py-4 overflow-x-auto font-mono text-code`. Prompt `$` and comments are `ink-3` / `ink-2`; the prompt is `select-none`.
- Copy button: `absolute top-2 right-2 h-8 min-w-[58px] px-2.5 rounded-lg bg-sunk font-small text-caption font-[550]`; ≤520px the `pre` gets 48px top padding so the button has its own row.
- **Copied state:** the label fades and blurs 2px out in 110ms, changes to "Copied", comes back in 200ms, and returns to "Copy" after 1.6s. A second click restarts the timer. Active `scale-[0.97]`.
- Inline `code`: `text-[0.86em] bg-sunk rounded-chip px-[0.36em] py-[0.12em] whitespace-nowrap`. `kbd`: Pretendard `text-[0.8em] font-[550] bg-sunk rounded-chip` with a 1px inset bottom line.

## "Leaves out" list and "Get bit" rows (home, features)

- Leaves out: two columns of rows, `grid grid-cols-[11.5em_minmax(0,1fr)] gap-4 py-4 border-t border-line`; label weight 600, text `ink-2`. One column ≤900px; label above text ≤480px.
- Get bit: three rows, `grid grid-cols-[11rem_minmax(0,1fr)_auto] items-center gap-x-8 py-[26px] border-t border-line`, the list closed by a bottom border. Name (`text-heading`), one line (`ink-2`), button at the right (primary for Mac, quiet for the others). ≤900px the row stacks and the button sits left.

## Footer

`mt-[clamp(96px,12vw,168px)] border-t border-line pt-10 pb-14`; grid `auto / 1fr / auto`: wordmark (26px), links (`font-small text-small font-medium text-ink-2 hover:text-ink`), language switch. The current language has `bg-sunk text-ink` and `aria-current`. The licence line and the Apple trademark line (`text-caption text-ink-2`) sit under the links. One column ≤760px, where the language pills start on the gutter.

## Document pages (Download, Self-host, Privacy)

- Head: h1 `text-display`, lead, `max-w-[46rem]`, `pt-[clamp(40px,8vw,96px)]`.
- Body: `grid grid-cols-[13rem_minmax(0,var(--container-prose))] gap-x-[72px]`. Left: a sticky table of contents (`sticky top-24`, `font-small text-small`), hidden ≤900px.
- **TOC current item:** `ink` text, and one 3×15px vermilion bar (`.toc-mark`, the first `<li>`, `aria-hidden`) that slides to it: `translateY(var(--y))`, 200ms `ease-out`. It follows the section in view (IntersectionObserver, `rootMargin: -96px 0 -70% 0`). Without script it sits on the first item.
- Prose: h2 28px / 1.18 / 620; h3 18px / 620, `mt-9`; blocks 16px apart; sections 72px apart.
- **Steps:** an ordered list with real numbers because the content is a sequence. Number: 26px `sunk` circle, Pretendard 13px / 650, tabular; one continuous 1px `line` runs from under each circle to the next (`top-[31px] -bottom-px`). Step title bold, text after it; a step may be a title alone.
- **Note:** `bg-sunk rounded-field px-[18px] py-[14px]`. No icon, no coloured edge. Used once per page at most.
- **Table:** `border border-line rounded-card bg-surface overflow-x-auto`; cells `px-4 py-[11px] font-small text-small`; header `text-ink-2 font-semibold`; numbers right-aligned with `tabular-nums`; first column weight 550.
- **Field** (the SideStore address): `flex items-center gap-2.5 bg-surface border border-line rounded-field pl-4 pr-2.5 py-2.5 font-mono text-code`, text truncates with an ellipsis, Copy button at the right.

## Changelog

Each release: `grid grid-cols-[13rem_minmax(0,var(--container-prose))] gap-x-[72px] py-10 border-t border-line`. Left, sticky: version (28px / 620, tabular) and `<time>` in caption style. Right: an optional Note ("Needs server protocol 2…" with a link to the update steps), then h3 groups (New, Changed, Fixed, Server) with plain lists. The newest release ends with a small primary button and a GitHub link; older ones with the link only. One column ≤900px, not sticky.

## 404

On the page container's left edge, vertically centred: the b mark (a grey ring and the vermilion stem, the stem blinking three times like the caret), h1 `text-display`, two buttons (home, download). No paragraph. Full header and footer.

## Server page (what a self-hosted server shows at `/`)

Self-contained: one HTML file with inline CSS, system fonts, no external requests (`pages/server.html`, and `pages/server-setup.html` for the first visit). It ships inside the Worker, so it does not use the site's tokens file; its seven colours are copied in.

- Column `max-w-[26rem]`, centred, top padding `clamp(56px, 12vh, 120px)`.
- The in-sync mark (two rings, two vermilion stems), 40px tall. h1 22px / 650. One line of `ink-2`.
- Address field: 14px mono, breaks anywhere, with a Copy button (`sunk` with a 1px inset `line` ring so it has an edge in dark, 9px radius, 36px tall).
- **Setup state** (first visit only): "Your setup code" with the code at 24px mono / 600 / `tracking-[0.08em]`, tabular, then the address field.
- A short Korean paragraph under a hairline, then a footer line with the small wordmark linking to bit.injoon5.com.
- `noindex, nofollow`. No motion.

## Open Graph images

1200 × 630, rendered at 2x into `og/<page>-<en|ko>.png` by `tools/og.mjs`, using the Branding share-card style unchanged: title in Allo 68/80 with the vermilion caret, a hairline, the wordmark bottom left, `bit.injoon5.com` bottom right.

## Motion summary

Reviewed against the Emil Kowalski rules (purpose, easing, duration, interruptibility, reduced motion) and choreographed where more than one thing moves. Only `transform`, `opacity`, colour and a 2px blur animate. Nothing loops.

| Where | Trigger | Properties | Duration, easing | Reduced motion |
|---|---|---|---|---|
| Hero entrance | page load | opacity, translateY 12 / 8 / 10px | 600 / 520 / 640ms `cubic-bezier(0.23,1,0.32,1)`, starts 0 / 80 / 150ms | none |
| Caret (hero, 404) | page load + 900ms | opacity | 1.1s `steps(1)` × 3, then lit | lit, no blink |
| Capture reveal | enters viewport | opacity, translateY 14px | 600ms same curve | none |
| Sync pair | with its reveal | phone translateY 18px | 700ms same curve, 90ms after the window | none |
| Merge figure | 60% in view, Replay | highlight colour; cards translateX to the centre, opacity | lights 320ms `ease` at 0 / 180ms; combine at 1250ms: 640ms `cubic-bezier(0.77,0,0.175,1)`, fades 200–220ms as they land | 200ms cross-fade, nothing slides |
| TOC marker | section in view | translateY | 200ms same curve | jumps |
| Button, copy, deploy, reset, menu press | `:active` | scale 0.97 | 140ms same curve | kept |
| Demo checkbox | click | scale from 0.88 | 180ms same curve | none |
| Index arrow | hover, active | translateX 3px, colour | 160ms same curve | colour only |
| Hover colours, link underline | hover | colour | 160ms `ease` | kept |
| Copy label | click | opacity, blur 2px | out 110ms, in 200ms `ease`, back after 1.6s | opacity only |
| Header hairline | scroll past 8px | border colour | 200ms `ease` | kept |
| Menu panel | open | opacity, scale 0.96 from top right | 200ms same curve | no scale |

Deliberately still: the demo's source/rendered swap (typing), section headings and text on scroll, the nav marker, the sync columns, the index rows, the "Leaves out" list. `node tools/record.mjs <dir>` records the hero, the reveal, the merge figure and the TOC marker for a contact sheet.

