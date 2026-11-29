// Speech: from your speech.typ. A large, justified script to read from; then
// the notecards. A `## Notecards` (or `## 노트카드`) section holds the cards:
// each `###` is a card's label and its lines are the card. Without one, the
// script's `##` sections become cards with their list items.
#let bit-doc(title: none, date: none, lang: "en", body-font: "ny", body) = {
  show: bit-base.with(lang: lang)
  let serif = ((name: "New Computer Modern", covers: "latin-in-cjk"), "Noto Serif KR", "NanumMyeongjo")
  set page(paper: "a4", margin: (x: 2.8cm, top: 3cm, bottom: 3cm),
    footer: context align(center, text(size: 9pt, fill: bit-quiet, number-type: "lining", counter(page).display())))
  set text(font: serif, size: 12pt, number-type: "lining")
  show: bit-hangul.with(scale: 0.88em, heavier: true)
  show emph: set text(font: ("Pretendard",), weight: "medium")
  let heading-block(title, sub) = {
    text(size: 20pt, title)
    v(0.2em)
    text(size: 11pt, style: "italic", fill: luma(90), sub)
    v(1.6em)
  }
  let ko = lang == "ko"
  heading-block(if title != none { title } else { [] }, if ko [발표 원고] else [Speech script])
  // The script: section headings are quiet cues, not part of what you read.
  show heading: it => block(above: 1.8em, below: 0.8em, sticky: true,
    text(size: 9.5pt, weight: "bold", fill: luma(120), tracking: 0.04em, upper(it.body)))
  set text(size: 13pt)
  set par(justify: true, leading: 0.9em, spacing: 1.5em)
  body
}

// Cards: what the renderer emits for the notecards section.
#let bit-cards(title: none, lang: "en", cards) = {
  pagebreak()
  text(size: 20pt, if title != none { title } else { [] })
  v(0.2em)
  text(size: 11pt, style: "italic", fill: luma(90), if lang == "ko" [노트카드] else [Notecards])
  v(1.6em)
  set text(size: 12pt)
  set par(justify: false, leading: 0.75em, spacing: 0.9em)
  for (n, card) in cards.enumerate() {
    block(breakable: false, below: 1.3em, grid(columns: (1.6em, 1fr), column-gutter: 0.4em,
      text(fill: luma(120), str(n + 1)),
      stack(spacing: 0.45em, text(style: "italic", card.at(0)), card.at(1))))
  }
}
