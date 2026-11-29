// Simple, set in New York (the Font setting's serif design): New York with
// Nanum Myeongjo (the editor's own pairing), a quiet title, justified text
// with generous leading. Latin italic is New York's
// own; emphasized Hangul is gothic (Hangul has no italics).
#let bit-doc(title: none, date: none, lang: "en", body-font: "ny", body) = {
  show: bit-base.with(lang: lang)
  let serif = ((name: "New York", covers: "latin-in-cjk"), "NanumMyeongjo", "Noto Serif KR")
  set page(paper: "a4", margin: (x: 2.9cm, top: 3cm, bottom: 3.2cm),
    footer: context align(center, text(size: 8pt, fill: bit-quiet, number-type: "lining", counter(page).display())))
  set text(font: serif, size: 10.5pt, fill: bit-ink)
  set par(justify: true, leading: 0.82em, spacing: 1.15em)
  show: bit-hangul.with(scale: 0.93em)
  show: bit-emph-gothic
  show heading: set text(weight: "bold")
  show heading: set block(above: 1.9em, below: 0.85em, sticky: true)
  show heading.where(level: 1): set text(size: 13pt)
  show heading.where(level: 2): set text(size: 11pt)
  show heading.where(level: 3): it => block(above: 1.4em, below: 0.6em, sticky: true, text(size: 10.5pt, style: "italic", it.body))
  set list(indent: 0.2em, body-indent: 0.6em, marker: text(fill: bit-quiet, sym.bullet))
  set enum(indent: 0.2em, body-indent: 0.6em)

  if title != none and title != [] {
    block(below: 0.6em, text(size: 22pt, weight: "bold", tracking: -0.01em, title))
    if date != none { block(below: 2.2em, text(size: 9.5pt, fill: bit-quiet, date)) } else { v(1.4em) }
  }
  body
}
