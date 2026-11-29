// Simple, set in Pretendard (the Font setting's sans design): quiet and
// modern, lots of air, ragged right. Pretendard has no italics: emphasis is
// a medium weight in a deeper ink.
#let bit-doc(title: none, date: none, lang: "en", body-font: "sf", body) = {
  show: bit-base.with(lang: lang)
  let sans = if body-font == "ny" {
    ((name: "New York", covers: "latin-in-cjk"), "NanumMyeongjo")
  } else { ("Pretendard", "Apple SD Gothic Neo") }
  set page(paper: "a4", margin: (left: 3.2cm, right: 3.2cm, top: 3.4cm, bottom: 3.4cm),
    footer: context {
      set text(size: 7.5pt, fill: bit-quiet, number-type: "lining", font: bit-gothic)
      grid(columns: (1fr, auto), title, counter(page).display())
    })
  set text(font: sans, size: 10pt, fill: luma(30), number-type: "lining")
  set par(justify: false, leading: 0.95em, spacing: 1.35em)
  set text(hyphenate: false)   // ragged right: no need to break words
  show: bit-hangul.with(scale: if body-font == "ny" { 0.93em } else { 1em })
  show strong: set text(weight: "semibold")
  show emph: it => text(weight: "medium", fill: rgb("#1d3f7a"), it.body)
  show heading: set text(weight: "semibold", fill: luma(15))
  show heading: set block(above: 2.4em, below: 0.9em, sticky: true)
  show heading.where(level: 1): set text(size: 13.5pt, tracking: -0.01em)
  show heading.where(level: 2): set text(size: 11pt)
  show heading.where(level: 3): set text(size: 10pt, fill: bit-quiet)
  set list(indent: 0em, body-indent: 0.75em, marker: text(fill: luma(160), "–"))
  set enum(indent: 0em, body-indent: 0.75em, numbering: n => text(fill: luma(140), str(n) + "."))
  show raw.where(block: true): it => block(width: 100%, above: 1.3em, below: 1.3em, inset: (x: 1em, y: 0.85em), radius: 0.35em,
    fill: luma(247), text(size: 0.92em, it))

  if title != none and title != [] {
    block(below: 0.9em, text(size: 24pt, weight: "bold", tracking: -0.02em, fill: luma(10), title))
    if date != none { block(below: 3em, text(size: 9pt, fill: bit-quiet, date)) } else { v(2em) }
  }
  body
}
