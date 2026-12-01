// bit print templates: the shared parts (M3). A template file follows this
// one and defines `bit-doc`; it may redefine any `bit-*` element below.
// Fonts the app ships: New Computer Modern (+ Math), DejaVu Sans Mono,
// Pretendard (Regular–Bold), Noto Serif KR (Medium, Bold), Nanum Myeongjo;
// New York, SF Pro and Apple SD Gothic Neo come from the system.

#let bit-mono = ("DejaVu Sans Mono", "Pretendard")
#let bit-gothic = ("Pretendard", "Apple SD Gothic Neo")
#let bit-ink = luma(25)
#let bit-quiet = luma(110)
#let bit-rule-color = luma(150)

// Hangul next to Latin: scale (Hangul looks larger at the same size) and,
// for thin serif Hangul, a heavier weight for regular text.
#let bit-hangul(scale: 1em, heavier: false, body) = {
  show regex("\p{Hangul}+"): it => {
    let w = text.weight
    set text(size: scale, weight: if heavier and w in ("regular", 400) { "medium" } else { w })
    it
  }
  body
}

// Korean emphasis: Hangul has no italics, so emphasized Hangul is set in a
// gothic face (medium weight); Latin keeps the template's own italic.
#let bit-emph-gothic(body) = {
  show emph: it => {
    show regex("\p{Hangul}+"): set text(font: bit-gothic, weight: "medium", style: "normal")
    it
  }
  body
}

// Tasks: a drawn box (checked: filled, with a tick; the text greyed and struck).
#let bit-check(done) = box(baseline: 0.12em, width: 0.82em, height: 0.82em, {
  if done {
    box(width: 100%, height: 100%, radius: 0.16em, fill: bit-ink,
      curve(stroke: (paint: white, thickness: 0.085em, cap: "round", join: "round"),
        curve.move((0.2em, 0.43em)), curve.line((0.35em, 0.58em)), curve.line((0.62em, 0.25em))))
  } else {
    box(width: 100%, height: 100%, radius: 0.16em, stroke: 0.06em + bit-ink.lighten(30%))
  }
})
#let bit-task(done, level, body) = block(above: 0.5em, below: 0.5em, inset: (left: level * 1.4em),
  grid(columns: (1.4em, 1fr), bit-check(done), if done { text(fill: bit-quiet, strike(stroke: 0.04em + bit-quiet, body)) } else { body }))

#let bit-quote(body) = block(above: 1em, below: 1em, inset: (left: 1em, y: 0.15em),
  stroke: (left: 0.12em + bit-rule-color), text(fill: luma(60), body))

// Tables: booktabs rules, no vertical lines; the header in bold.
#let bit-table(columns: auto, count: 1, align: auto, header: (), ..rows) = {
  let cols = if columns == auto { count } else { columns }
  set text(number-type: "lining", number-width: "tabular")
  block(above: 1.1em, below: 1.1em, width: 100%, table(
    columns: cols, align: align, stroke: none, inset: (x: 0.45em, y: 0.42em),
    table.hline(stroke: 0.08em + bit-ink),
    table.header(..header.map(h => text(weight: "bold", h))),
    table.hline(stroke: 0.05em + bit-ink),
    ..rows.pos(),
    table.hline(stroke: 0.08em + bit-ink),
  ))
}

#let bit-image(path, alt: "", width: auto, caption: none) = {
  let w = if width == auto { 100% } else { width }
  let shown = if path == none {
    block(width: w, height: 3em, radius: 0.25em, stroke: 0.05em + bit-rule-color,
      align(center + horizon, text(fill: bit-quiet, size: 0.85em, if alt == "" [Image] else { alt })))
  } else {
    image(path, width: w, alt: if alt == "" { none } else { alt })
  }
  // The caption is the line under the image in the page (M7-3), not its file name.
  figure(shown, numbering: none, gap: 0.6em,
    caption: if caption == none { none } else { text(size: 0.85em, fill: bit-quiet, caption) })
}
#let bit-gallery(..images, caption: none) = {
  let items = images.pos()
  let n = calc.min(items.len(), 3)
  let cells = grid(columns: (1fr,) * n, gutter: 0.5em,
    ..items.map(i => box(clip: true, radius: 0.2em, if i.at(0) == none { rect(width: 100%, height: 6em, stroke: 0.05em + bit-rule-color) }
      else { image(i.at(0), width: 100%, height: 9em, fit: "cover") })))
  block(above: 1.1em, below: 1.1em, if caption == none { cells } else {
    figure(cells, numbering: none, gap: 0.6em, caption: text(size: 0.85em, fill: bit-quiet, caption))
  })
}

#let bit-date(iso) = text(number-type: "lining", iso)
#let bit-link(body) = underline(stroke: 0.04em + bit-rule-color, offset: 0.18em, body)
#let bit-tag(body) = text(fill: bit-quiet, body)
#let bit-highlight(body) = highlight(fill: rgb("#ffe58a").lighten(30%), extent: 0.08em, body)
#let bit-signature(body) = align(right, block(above: 1.6em, body))
#let bit-rule() = align(center, block(above: 1.6em, below: 1.6em, text(fill: bit-quiet, tracking: 0.6em, sym.ast.op + sym.ast.op + sym.ast.op)))

// Shared defaults every template starts from.
#let bit-base(lang: "en", body) = {
  set document(title: none)
  set text(lang: lang, region: if lang == "ko" { "kr" } else { none }, hyphenate: lang != "ko",
    number-type: if lang == "ko" { "lining" } else { "old-style" })
  show math.equation: set text(font: "New Computer Modern Math", number-type: "lining")
  show raw: set text(font: bit-mono, size: 0.86em, number-type: "lining")
  show raw.where(block: true): it => block(width: 100%, above: 1em, below: 1em, inset: (x: 0.85em, y: 0.7em), radius: 0.25em,
    fill: luma(246), text(size: 0.95em, it))
  show link: set text(fill: rgb("#2b5fb4"))
  set footnote.entry(separator: line(length: 25%, stroke: 0.05em + bit-rule-color), gap: 0.5em)
  body
}
