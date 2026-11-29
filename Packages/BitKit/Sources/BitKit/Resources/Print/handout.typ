// Handout: study notes on two columns. Compact, the title across the top,
// small bold section heads, tables and code across a column.
#let bit-doc(title: none, date: none, lang: "en", body-font: "sf", body) = {
  show: bit-base.with(lang: lang)
  let face = if body-font == "ny" { ((name: "New York", covers: "latin-in-cjk"), "NanumMyeongjo") }
    else { ("Pretendard", "Apple SD Gothic Neo") }
  set page(paper: "a4", margin: (x: 1.7cm, top: 1.8cm, bottom: 1.9cm), columns: 2,
    footer: context {
      set text(size: 7pt, fill: bit-quiet, number-type: "lining")
      grid(columns: (1fr, auto), title, counter(page).display())
    })
  set columns(gutter: 0.75cm)
  set text(font: face, size: 9pt, fill: bit-ink, number-type: "lining")
  set par(justify: true, leading: 0.68em, spacing: 0.85em)
  show: bit-hangul.with(scale: if body-font == "ny" { 0.93em } else { 1em })
  show: bit-emph-gothic
  show emph: it => if body-font == "ny" { it } else { text(weight: "medium", fill: rgb("#1d3f7a"), it.body) }
  show heading: set text(weight: "bold")
  show heading: set block(above: 1.3em, below: 0.5em, sticky: true)
  show heading.where(level: 1): it => block(above: 1.4em, below: 0.55em, sticky: true, width: 100%,
    stroke: (bottom: 0.6pt + bit-ink), inset: (bottom: 0.25em), text(size: 10.5pt, it.body))
  show heading.where(level: 2): set text(size: 9.5pt)
  show heading.where(level: 3): set text(size: 9pt, fill: luma(80))
  set list(indent: 0.1em, body-indent: 0.45em, spacing: 0.55em)
  set enum(indent: 0.1em, body-indent: 0.45em, spacing: 0.55em)
  if title != none and title != [] {
    place(top, scope: "parent", float: true, clearance: 1.2em, {
      text(size: 17pt, weight: "bold", tracking: -0.01em, title)
      if date != none { h(1fr); text(size: 8pt, fill: bit-quiet, date) }
      v(-0.4em)
      line(length: 100%, stroke: 1pt + bit-ink)
    })
  }
  body
}
