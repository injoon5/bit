// Report: built from your AMS-style Korean report template (typst/ams).
// Computer Modern with Noto Serif KR set one step heavier (medium) and 0.85×,
// numbered sections in small caps, a centered title block, a running header
// from page 2, first-line indents, emphasis in gothic (Hangul has no italics).
#let bit-doc(title: none, date: none, lang: "en", body-font: "ny", body) = {
  show: bit-base.with(lang: lang)
  let script-size = 7.97pt
  let footnote-size = 8.5pt
  let small-size = 9.25pt
  let normal-size = 10pt
  let large-size = 11.75pt
  let serif = ((name: "New Computer Modern", covers: "latin-in-cjk"), "Noto Serif KR", "NanumMyeongjo")
  let sans = ((name: "Pretendard", covers: "latin-in-cjk"), "Pretendard")
  set text(size: normal-size, font: serif)
  show: bit-hangul.with(scale: 0.85em, heavier: true)
  show strong: it => text(weight: "bold", it.body)
  show emph: set text(font: sans, weight: "medium")
  set page(paper: "a4", margin: (top: 117pt, left: 118pt, right: 119pt, bottom: 96pt),
    header-ascent: 14pt,
    header: context {
      let i = counter(page).get().first()
      if i == 1 { return }
      set text(size: script-size, number-type: "lining")
      grid(columns: (6em, 1fr, 6em), align: (start, center, end),
        if calc.even(i) [#i], if title != none { title }, if calc.odd(i) [#i])
    },
    footer-descent: 12pt,
    footer: context {
      let i = counter(page).get().first()
      if i == 1 { align(center, text(size: script-size, number-type: "lining", [#i])) }
    })

  set heading(numbering: "1.1")
  show heading: it => {
    let number = if it.numbering != none { counter(heading).display(it.numbering); h(7pt, weak: true) }
    set text(size: normal-size, weight: 400)
    set par(first-line-indent: 0em)
    if it.level == 1 {
      block(sticky: true, above: 15pt, below: normal-size, width: 100%, align(center, smallcaps[#number#it.body]))
    } else if it.level == 2 {
      block(sticky: true, above: 11pt, below: 0.58em, { number; strong(it.body + [.]) })
    } else {
      block(sticky: true, above: 9pt, below: 0.58em, text(font: sans, weight: "medium", it.body + [.]))
    }
  }
  set list(indent: 24pt, body-indent: 5pt)
  set enum(indent: 24pt, body-indent: 5pt)
  show link: set text(font: ("DejaVu Sans Mono", "Pretendard"), size: 0.82em, fill: luma(40))
  show raw: set text(font: ("DejaVu Sans Mono", "Noto Serif KR"))
  show math.equation: set block(below: 8pt, above: 9pt)
  show table: set text(size: small-size)
  show table: set par(justify: false, first-line-indent: 0pt, leading: 0.6em)

  // Title block.
  v(35pt, weak: true)
  if title != none and title != [] {
    align(center, {
      text(size: large-size, weight: 700, title)
      if date != none { v(22pt, weak: true); text(size: footnote-size, date) }
    })
  }
  set par(spacing: 0.58em, first-line-indent: (amount: 1.2em, all: true), justify: true, leading: 0.72em)
  v(29pt, weak: true)
  // A leading `> [!abstract]` callout is the abstract (요약): see bit-callout below.
  body
}

// The abstract, AMS style: small, inset, a bold run-in label.
#let bit-callout(kind, title: none, body) = {
  if kind in ("abstract", "summary") {
    block(above: 4pt, below: 24pt, {
      set text(size: 7.97pt)
      set par(first-line-indent: 0pt)
      show: pad.with(x: 35pt)
      context strong(if text.lang == "ko" [요약. ] else [Abstract. ])
      if title != none and title != [] { title; [ ] }
      body
    })
  } else {
    let c = bit-callout-colors.at(kind, default: luma(120))
    block(above: 11.5pt, below: 11.5pt, width: 100%, inset: (left: 0.8em, y: 0.2em), stroke: (left: 0.1em + c), {
      set par(first-line-indent: 0pt)
      strong({ if title != none and title != [] { title } else { bit-callout-name(kind) }; [. ] })
      body
    })
  }
}

// Tables: like the template's `tbl` (rules above and below, a thin one under the header).
#let bit-table(columns: auto, count: 1, align: auto, header: (), ..rows) = {
  let cols = if columns == auto { count } else { columns }
  set text(number-type: "lining", number-width: "tabular")
  block(above: 12.5pt, below: 15pt, width: 100%, table(columns: cols, align: align, stroke: none, inset: (x: 4pt, y: 4.2pt),
    table.hline(stroke: 0.8pt), table.header(..header.map(h => strong(h))), table.hline(stroke: 0.4pt),
    ..rows.pos(), table.hline(stroke: 0.8pt)))
}
#let bit-task(done, level, body) = block(above: 0.4em, below: 0.4em, inset: (left: 24pt + level * 1.2em), {
  set par(first-line-indent: 0pt)
  grid(columns: (1.3em, 1fr), bit-check(done), if done { text(fill: bit-quiet, body) } else { body })
})
#let bit-quote(body) = pad(x: 2em, block(above: 11pt, below: 11pt, { set par(first-line-indent: 0pt); set text(size: 9.25pt); body }))
#let bit-rule() = align(center, block(above: 1.2em, below: 1.2em, line(length: 30%, stroke: 0.4pt)))
