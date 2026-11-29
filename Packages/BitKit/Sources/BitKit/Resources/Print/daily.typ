// Notebook: a day's note on paper. The date large on the left with the
// weekday, tasks as real checkboxes, a faint dot grid in the margin to write on.
#let bit-doc(title: none, date: none, lang: "en", body-font: "sf", body) = {
  show: bit-base.with(lang: lang)
  let face = if body-font == "ny" { ((name: "New York", covers: "latin-in-cjk"), "NanumMyeongjo") }
    else { ("Pretendard", "Apple SD Gothic Neo") }
  set page(paper: "a4", margin: (left: 2.4cm, right: 5.2cm, top: 2.4cm, bottom: 2.4cm),
    background: {
      // Dot grid in the right margin, for notes by hand.
      let s = 5mm
      place(top + right, dx: -1.2cm, dy: 2.4cm, grid(columns: 6 * (s,), rows: 50 * (s,),
        ..range(300).map(_ => align(center + horizon, circle(radius: 0.25pt, fill: luma(185))))))
    })
  set text(font: face, size: 10.5pt, fill: bit-ink, number-type: "lining")
  set par(justify: false, leading: 0.85em, spacing: 1em)
  show: bit-hangul.with(scale: if body-font == "ny" { 0.93em } else { 1em })
  show emph: it => text(weight: "medium", it.body)
  show heading: set text(size: 10pt, weight: "bold", fill: luma(90), tracking: 0.03em)
  show heading: set block(above: 1.6em, below: 0.6em, sticky: true)
  set list(marker: text(fill: luma(150), sym.bullet), body-indent: 0.6em)
  if title != none and title != [] {
    block(below: 0.55em, text(size: 26pt, weight: "bold", tracking: -0.02em, title))
    line(length: 100%, stroke: 1.2pt + bit-ink)
    v(1.3em)
  }
  body
}
#let bit-task(done, level, body) = block(above: 0.62em, below: 0.62em, inset: (left: level * 1.4em),
  grid(columns: (1.6em, 1fr), text(size: 1.15em, bit-check(done)), if done { text(fill: bit-quiet, strike(stroke: 0.04em + bit-quiet, body)) } else { body }))
