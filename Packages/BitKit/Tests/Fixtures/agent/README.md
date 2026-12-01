# Agent import fixtures (M8-8)

Shared by the Swift tests (`Packages/BitKit/Tests/BitKitTests/AgentTests.swift`) and the Worker's
test script, so the local and the remote `import` agree.

- `obsidian/`: a small Obsidian vault (front matter, folders and a folder note, `[[Title]]`,
  `[[Title|alias]]`, `[[Title#Heading]]`, `[[#Heading]]`, path links, note and image embeds, a PDF,
  a missing link and image, links inside code, a `.obsidian/` folder to skip).
- `notion/`: a small Notion export (`Title <32 hex>.md` names, a page with a same-named folder of
  subpages, a database as `Books <hex>.csv` next to `Books <hex>/` with row pages, a CSV row without a
  page, relative `%20` links to `.md` and `.csv` files, an image in a page's folder).
- `<name>/expected.json`: what an import of that folder into an empty vault (no `parentId`) makes.

The rules and the shape of `expected.json` are in `RULES.md`, with the rule for the revisions an
agent's changes keep (local and remote alike).
