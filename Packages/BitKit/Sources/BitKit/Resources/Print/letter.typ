// Letter: one quiet page in either font (the Font setting). The date at the
// top right, the title as a subject line, letter-like spacing. A closing
// line that starts with "—" or "–" is set right-aligned as the signature.
#let bit-doc(title: none, date: none, lang: "en", body-font: "ny", body) = {
  show: bit-base.with(lang: lang)
  let face = if body-font == "sf" { ("Pretendard", "Apple SD Gothic Neo") }
    else { ((name: "New York", covers: "latin-in-cjk"), "NanumMyeongjo") }
  set page(paper: "a4", margin: (x: 3.2cm, top: 3.6cm, bottom: 3cm))
  set text(font: face, size: 11pt, fill: bit-ink, number-type: "lining")
  set par(justify: false, leading: 0.95em, spacing: 1.25em)
  set text(hyphenate: false)   // ragged right: no need to break words
  show: bit-hangul.with(scale: if body-font == "sf" { 1em } else { 0.93em })
  show: bit-emph-gothic
  show heading: set text(size: 11pt, weight: "bold")
  show heading: set block(above: 1.6em, below: 0.7em)
  if date != none { align(right, text(size: 10pt, fill: bit-quiet, date)); v(2.2em) }
  if title != none and title != [] { block(below: 1.8em, text(weight: "semibold", title)) }
  body
}
