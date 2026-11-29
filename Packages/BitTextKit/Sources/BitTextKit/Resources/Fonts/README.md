# Fonts bundled with bit

| Font | Files | Used by | License |
|---|---|---|---|
| Nanum Myeongjo | Regular, Bold, ExtraBold | Editor (New York pages), Essay/Letter/Notebook/Handout print | OFL |
| Pretendard 1.3.9 | Regular, Medium, SemiBold, Bold (subset: Latin, Hangul, punctuation, symbols) | Minimal, Notebook, Handout, gothic emphasis in serif templates | OFL |
| Noto Serif KR | Medium, Bold (subset: Latin, Hangul, punctuation, symbols; no Hanja) | Report, Speech (regular text is set in Medium) | OFL |
| New Computer Modern 10 | Regular, Bold, Italic, BoldItalic | Report, Speech | GUST Font License |
| New Computer Modern Math | Regular | Math in every template | GUST Font License |
| DejaVu Sans Mono | Regular, Bold | Code in print | Bitstream Vera / public domain |

Subsets were made with fontTools (`pyftsubset --unicodes=U+0020-007E,U+00A0-024F,U+02B0-036F,U+1100-11FF,U+2000-26FF,U+3000-303F,U+3130-318F,U+3200-32FF,U+A960-A97F,U+AC00-D7A3,U+D7B0-D7FF,U+FF00-FFEF --layout-features='*'`).
Hanja falls back to Nanum Myeongjo.
