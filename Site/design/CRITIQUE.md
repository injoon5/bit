# bit site: design critique (final round)

Coordinates: 1440 renders are 1x, so y is CSS px. 390 renders are 2x, so y is image px; halve it for CSS.

## 1. Verdict

The system is right: restrained, one accent, real captures, an honest "leaves out" list, and the two sync modes are clear (`index-1440-light.png` y≈3200: two ink-ruled columns). The page loses points on its evidence more than its design. Two captures show things that are wrong: a layout bug in the iPhone Today shot, and a Korean shot that doesn't show the words the copy promises. The share "capture" is a test golden with clipped text and fixture strings. Next to those problems is repetition: the same "Writing in bit" paragraph appears three times on the home page, and the Features fact list repeats the screenshot above it. Fix the captures, cut the repeats, and give Korean visitors Korean captures, and this is ready to ship.

## 2. Top 10 issues by impact

### 1. The iPhone Today capture shows overlapping rows
- **What:** in the "Due today" list, row 2's subtitle ("Writing in bit, due yesterday") is drawn over row 3's first line ("Open today's note: tasks due today (and…"), which is cut off at the top.
- **Where:** home, Today half. `index-1440-light.png` x 290–530, y≈3810–3835; worse at phone width, `index-390-light.png` y≈5880–5920. Also in every dark and `ko-` variant. Source: `shots/iphone-today-*.png` y≈1050–1110.
- **Why:** it's the biggest picture of the iPhone app, and it shows a broken layout. That undercuts "great craft" more than any CSS detail could.
- **Fix:** fix the row-height bug in the app's Today due list (multi-line titles with a subtitle), then retake both appearances. If the fix can't land before launch, use `iphone-tasks-*.png` and change the heading to match.

### 2. The Korean capture doesn't show its own claim, and it is clipped
- **What:** the copy says "ㅎㄱ finds 한국어, and 몇일, 금새, 되요 get underlined." The capture underlines only 금새 and 할수있다; 몇일 and 되요 aren't on the page. Lines are cut at the right edge ("예를 들어", "됩니다("), and a 60px grey sidebar sliver with a stray scroll knob sits at the left. The text renders at about 11px.
- **Where:** `index-1440-light.png` x 744–1320, y 3490–4000. Source crop `crops/korean-*` = `mac-korean` (430, 0, 1930, 1380).
- **Why:** the one claim a Korean reader will check isn't visible. The clipped lines read as a careless crop.
- **Fix:** edit the fixture page "한국어로 쓰기" so its first paragraph contains 몇일, 금새 and 되요, short enough to wrap inside the window. Then recrop at (560, 150, 1930, 760), which drops the sidebar sliver and the empty bottom, and show it at no more than 685 CSS px wide so the body text is about 13px. Or change the copy to what is visible: "<span lang=ko>ㅎㄱ</span> finds 한국어; misspellings like 금새 get underlined."

### 3. The share image isn't a real capture, and it is broken
- **What:** it's a Chromium render of a test golden. It has no page title and starts mid-paragraph. Text runs past the box edge ("Winter reading" link and "a divider or" clipped at x≈696). Dates show raw (`2026-11-29`). The Korean version shows the fixture string "경고 본문" and an "Updated 2026-11-29" footer.
- **Where:** `features-1440-light.png` x 120–696, y≈3270–3790; `ko-features-1440-light.png` y≈3215–3735 ("경고 본문" at y≈3480).
- **Why:** it breaks the "every image is real" rule, and the fixture text and clipping are visible at a glance.
- **Fix:** run the Worker locally (`wrangler dev`), share "Writing in bit" from the scratch app, and capture the real page at 760 × 900 @2x from the top so the title is in frame. Put it in a `stage` like the print sheets, not a bordered `crop`. Until then, drop the image and keep the heading and paragraph.

### 4. The same content appears two or three times
- **Home:** the hero window (y 675–1300), the caret crop (y 1830–2045) and the hero lead all show or repeat the "Writing in bit" paragraph. The live demo already proves "markdown shows on your line".
  - **Fix:** delete the caret crop and its caption. If you want the real-app proof, crop the hero capture instead, and show the caret crop only at ≤760px, where the hero window is unreadable.
- **Features:** the fact list (`features-1440-light.png` y 1360–1530) repeats the window just above it: "Tab moves on, and Tab past the last cell adds a row" and "Prices like $5 and $10 stay text."
  - **Fix:** cut the Tables and Math facts. Keep Links and Slash commands as one row each, or move both into the section paragraph.
- **Collections:** the caption "A collection can sit inside any page. Here it is as a gallery." (y≈2725) repeats the sentence inside the screenshot ("A collection can show up inside any page…"). Delete the caption.
- **Agents:** the 11 tool chips (y 4375–4470) repeat "eleven tools". Delete the chips, since the terminal already shows the shape.

### 5. The live demo breaks its own markdown in two places
- **Italic:** `*8:12*` renders upright, because `font-synthesis: none` is set and neither Allo nor Pretendard has an italic (`index-1440-light.png` y≈1655, "at 8:12 from").
  - **Fix:** `.demo-line em { font-synthesis-style: auto; }` (or `font-style: oblique 10deg`).
- **Dark tick:** the checked box's tick is hard-coded `stroke='%23F8F7F5'` on `--color-ink`, which is near-white in dark, so the tick vanishes (`index-1440-dark.png` x 760, y≈1607).
  - **Fix:** draw the tick with `mask-image` and `background-color: var(--color-paper)`. Or override the SVG in the dark block with stroke `%231B1B1F`.
- **Dark highlight:** `#FFE58A` is fixed in both themes and glares in dark, right above the app's own muted dark highlight in the caret crop.
  - **Fix:** in dark use the app's value, about `#5A4A12` with text `#F3E7B0`.

### 6. Korean pages show English app content everywhere
- **What:** hero ("Writing in bit"), caret crop, Reading log duo, Tables, Winter reading: every `ko-` page shows English notes, while `mac-korean` and `iphone-korean` sit unused.
- **Where:** `ko-index-1440-light.png` y 700–1300, and all `ko-features`.
- **Why:** "EN and natural KO" covers more than the copy. A Korean visitor's first image should be Korean.
- **Fix:** on KO pages use `mac-korean` as the hero (with the recrop from #2, the Korean half then needs a different image, e.g. `iphone-korean` alone). Add a Korean Reading-log fixture (the sidebar already has 소년이 온다 and 채식주의자) and capture `mac-reading-ko` / `iphone-reading-ko`. Tables and Winter can stay English for launch.

### 7. At phone width the sync duo is unreadable
- **What:** the phone covers the right half of the cropped Mac window, so neither is legible. The Mac crop cuts mid-word ("open it to write notes, or edit its p").
- **Where:** `index-390-light.png` y 3870–4890.
- **Fix:** at ≤760px drop the Mac crop and show only the phone, 64% wide, centred in a `stage` with `padding-top: 8%`. Or place the phone 44% wide over the left-aligned Mac crop, with the crop's visible width limited to the table's Name and Status columns.

### 8. The print sheets are illegible
- **What:** two A4 sheets at 236px each read as grey texture. Typst's typesetting, the point of the section, isn't visible.
- **Where:** `features-1440-light.png` x 785–1280, y 3430–3765; `features-390-light.png` y≈6390–6800.
- **Fix:** show one sheet, cropped to its top 45% (title, first paragraphs, the table), at 1:1 source density, about 520 CSS px wide in the half. Let it bleed off the bottom of the stage like the hero window. On EN pages use `simple-serif-en`, on KO `report-ko`. Keep "Simple and Report…" as the caption.

### 9. Section order and captions are inconsistent
- **Order:** sections put the heading above the image (editor, collections, sync, merge, CLI), but the halves put the image above the heading (Today/Korean on home, Share/Print on features).
  - **Fix:** in the halves put the h3 and its paragraph above the image too, with `gap: 20px` text→image. That also keeps the reading order on phones (`features-390` y 5280–6300 currently reads image → heading → paragraph → caption → next image).
- **Captions:** the share and print captions sit under the paragraph, about 120px from their image (`features-1440` y≈3855).
  - **Fix:** a caption goes directly under its image, `mt-3`.
- **"See all features":** the button (`index-1440-light.png` y≈4210) floats alone under the Today half.
  - **Fix:** make it a text link at the end of the Korean half's paragraph, or put it in the "Get bit" heading row, right-aligned.

### 10. The hero says "Get it on iPhone", but it isn't on any store
- **What:** "Get it on iPhone" is App Store language. The target page explains SideStore and a 7-day signature.
- **Where:** `index-1440-light.png` x 330–490, y 445–490.
- **Fix:** EN "Install on iPhone". KO "아이폰에 설치하기" is already right. On ≤760px, where the visitor is probably on an iPhone, keep the order but make both buttons full-width and equal: `w-full`, primary on top.

## 3. Copy cuts

### English
- **Home lead:** cut "There is no account." It is said again in the sync lead and in "Leaves out".
- **Sync lead** "Two ways to keep your Mac and iPhone the same. Neither needs an account.": delete. The two ruled columns are the two ways.
- **Write paragraph** "Move the caret away and the syntax folds out of sight. Come back and it's there to edit.": change to "Move away and it folds out of sight." The demo shows the rest.
- **Demo caption** "A live demo, not the app. Click a line to edit its markdown.": change to "Live demo. Click a line."
- **Caret caption** "The Mac app, with the caret in "highlights".": delete with the crop (#4).
- **Hosted column** "A free Cloudflare Worker you deploy with one click. Your devices stay in sync from anywhere.": change to "A free Cloudflare Worker, deployed in one click." The heading already says "online".
- **Leaves out:**
  - "No widgets or push | Or Shortcuts, or Spotlight.": change to label "No widgets or Shortcuts", text "No push notifications or Spotlight either."
  - "A self-hosted server stores notes readable, on your own account.": change to "Your server stores notes unencrypted."
- **Features facts:** delete the Tables and Math rows (#4).
- **Collections caption:** delete.
- **Share caption** "A share page, as the server sends it. Needs the self-hosted server.": change to "Needs your own server."
- **Print paragraph:** drop "Five templates." The caption lists them.
- **Agents:** delete the tool-name chips.
- **Download:**
  - Lead "Free. bit isn't notarized or on the App Store, so the Mac asks once and the iPhone takes a few steps.": change to "Free. Not notarized and not on the App Store, so installing takes a few extra steps."
  - Step 4 "It opens normally from now on.": delete; the step title says it.
- **Self-host:** "Your server is your own copy of the code, so you update it yourself:": change to "Update it from GitHub:"
- **Changelog lead** "The Mac app, the iPhone app and the server.": delete. Change the note link "Updating" to "How to update".
- **404** "The address may be mistyped, or the page has moved.": delete.

### Korean
- **lead:** cut "계정은 없어요."
- **sync p** "맥과 아이폰을 맞추는 방법은 두 가지예요. 어느 쪽도 계정이 필요 없어요.": delete.
- **write p** "커서가 떠나면 기호가 접히고, 돌아오면 다시 나타나서 고칠 수 있어요.": change to "커서가 떠나면 기호가 숨어요."
- **demoCaption** "앱 화면이 아니라 직접 써 보는 데모예요. 줄을 눌러 마크다운을 고쳐 보세요.": change to "직접 써 보는 데모예요. 줄을 눌러 보세요."
- **local h** "가까이, 인터넷 없이": change to "근처에서, 인터넷 없이".
- **hosted p** "…어디에 있든 기기가 맞춰져요.": delete the second sentence. ("기기가 맞춰져요" is translationese.)
- **nots:**
  - "내 서버에는 메모가 읽을 수 있는 상태로 저장돼요. 내 계정 안이긴 해요.": change to "내 서버에 메모가 암호화되지 않은 채 저장돼요."
  - "보관함은 한 사람 거예요.": change to "보관함은 한 사람만 써요."
- **merge p** "…다른 쪽은 버전으로 보관돼요.": change to "…다른 쪽은 이전 버전으로 남아요."
- **collections caption** "컬렉션은 어느 페이지에나 넣을 수 있어요. 여기서는 갤러리로 봤어요.": delete.
- **print p:** drop "템플릿은 다섯 가지예요."
- **download lead** "무료예요. 애플 공증도 App Store도 거치지 않아서, 맥에서는 한 번 허용해 줘야 하고 아이폰에서는 몇 단계가 필요해요.": change to "무료예요. 공증도 App Store도 거치지 않아서 설치에 몇 단계가 더 필요해요."
- **step 4** "이제부터는 그냥 열려요.": delete.
- **selfhost lead** "…에이전트에 답해요.": change to "…에이전트 요청을 받아요."
- **404 p:** delete.

## 4. Typography

- **Korean display is too heavy and tight.** 740 / −0.035em at 72px makes 마크다운 and 메모 nearly touch, and it is much blacker than the EN h1 at 640 (`ko-index-1440-light.png` y 185–335). Use `font-weight: 680; letter-spacing: -0.02em; line-height: 1.2`. For the KO title use 660 / −0.018em.
- **Allo "bit" inside Korean headings looks smaller and tighter than the Hangul around it** ("bit에 없는 것.", "bit 받기.", "bit 다운로드": `ko-index-1440` y≈3880, `ko-download-390` y≈240). In `:lang(ko)` headings, set Latin to Pretendard as well, or give the Allo `@font-face` used there `size-adjust: 104%`.
- **Italic** is missing site-wide (see #5). It affects any `<em>` in copy too.
- **Heading punctuation is inconsistent.** Home h1 and h2s end with a period, but the Features/Download/Self-host/Privacy h1s and all h3s ("Nearby, with no internet") don't. Pick one: periods on h1 and h2 sentences, none on labels and h3.
- **Bad break** in `download-1440-light.png` y≈2120: "…a bundle id prefix / in `Config/Local.xcconfig`:". The nowrap code chip pushes "in" to the start of line 2. Rewrite as "Set your team and bundle id prefix in `Config/Local.xcconfig` to run on a device:" or allow the chip to wrap.
- **Merge figure.** `text-wrap: balance` on 15px lines in 218px columns breaks "Rail pass: buy at / the airport" early (`features-1440` y≈2990). Use `text-wrap: pretty` for figure paragraphs.
- **Leads at 390** run 4 lines at 21px, e.g. the home lead (`index-390` y 420–620). After the cut above it's 3 lines. Also set the lead to `clamp(17px, …)` at ≤390 so it differs from the 17px body only by colour.
- **Allo axis.** `ROND 100` is applied to h1–h3 and the version numbers, but the Get-bit row names ("Mac", "iPhone", "Server") and the facts `dt` are unrounded Allo at heading size, so they read as a different face beside the rounded h2 above them. Apply `"ROND" 100` to `.heading` and `.facts dt` too.
- **Rag:** "Move the caret away and the syntax folds out of / sight." (`index-1440` y≈1500) and "there / to edit." (`index-390` y≈2440). Both go away with the copy cut.

## 5. Small details

- **404 alignment:** the content starts at x=409, not at the container edge (x=120) as `components.md` says (`404-1440-light.png`). Align it to 120, or document the doc-column alignment.
- **Download page header:** with the Download button hidden, "한국어" ends at x≈1307 instead of the container edge at 1320 (`download-1440-light.png` y 31). Remove the link's right padding when it is the last item.
- **Step connectors** render as short ticks between circles (`download-1440` y≈640, 690; `self-host-1440` y≈930). Draw one continuous 1px line from the bottom of each circle to the top of the next (`top: 30px; bottom: -14px`), or remove it.
- **Window shadow:** the 40/64px layer leaves a grey haze 80px under each window, and the caption sits inside it (`features-1440` y 2705–2790). Change the third layer to `0 28px 48px rgb(27 27 31 / .07)`.
- **Scroll reveal leaves holes:** in `motion/merge/contact-sheet.png` S005 (t=0.56s), the Winter window is still at opacity 0 after a jump, and its caption floats over an empty block. Only add `.reveal` to captures whose top is below the viewport at script start, and reveal at once anything already passed (`entry.boundingClientRect.top < 0`).
- **Server page, dark:** the Copy button (`sunk` on near-black) has no visible edge (`server-1440-dark.png` x 880–940, y 490). Give it a 1px `line` border or lift `sunk` to `#2A2A2E`.
- **Footer at 390:** the active "English" pill's background hangs 10 CSS px outside the 20px gutter, so it no longer lines up with the wordmark (`index-390-light.png` y≈11030–11095). Inset the pills, or hang them on purpose on desktop too.
- **Features h1 → first h2** is 80px with no lead, so two display-size lines crowd each other (`features-1440` y 160–400). Either use `mt-[clamp(64px,8vw,112px)]` before the first section, or drop the h1 and let "Tables, math and links…" sit under a small eyebrow.
- **Share vs print treatment:** the bordered white `crop` and the `sunk` stage sit side by side at the same height with different radii and fills. Put both in stages.
- **Dark hero:** the window's edge disappears against the dark stage. The `0 0 1px white/.28` ring is too faint at 1x; use `0 0 0 1px rgb(255 255 255 / .10)` as a box-shadow on the img wrapper.

## 6. What works (keep)

- The hanging `#` and the vermilion caret on the h1: product-specific, and there is nothing else like it on the page.
- Real windows with their own corners and shadows that follow them; no fake chrome on the Mac side.
- Sync told plainly in two ink-ruled columns. Both modes are unmistakable.
- The live demo: labelled as a demo, IME-safe, no animation on the swap.
- The merge figure as an HTML diagram that plays once, with its final state under reduced motion.
- Motion discipline: one entrance, three blinks, nothing loops, and press scale is kept under reduced motion.
- "What bit leaves out" and "I never receive them.": honest, short, personal.
- Document pages: the TOC bar, numbered steps, tabular numbers right-aligned, one note per page.
- Korean line breaks with `keep-all` are clean throughout (`ko-download-390`).
