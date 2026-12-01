# How `import` reads files (M8-6)

The local implementation is `Packages/BitKit/Sources/BitKit/Agent/AgentImport.swift`; the Worker's
`import` follows the same rules, and `expected.json` pins them.

## Input

- `files: [{path, markdown}]`: relative paths with `/` (NFC; a leading `./` or `/` dropped). `.md` and
  `.markdown` files are pages, `.csv` files databases. `attachments: [{path, base64}]`: everything
  else. Locally `dir` (a folder) or `{path, file}` work too.
- A path with a component starting with `.` (`.obsidian/`, `.trash/`) is ignored.
- An attachment is stored only when a page refers to it; over 50 MB it counts as unresolved.

## Names and the tree

- A name as shown: the file name without its extension, and without a Notion id (a trailing
  space and 32 lowercase hex digits).
- Every `.md` file is a page. Its parent is its folder's page.
- A folder holding pages is a page itself (`source` `"a/b/"`, body `# b`), unless a `.md` file of the
  same name sits next to it (`a/b.md` beside `a/b/`): that file is the folder's page.
- A CSV `a/X.csv` is a collection titled `X` (Notion: `a/X_all.csv` wins over `a/X.csv`, and stays
  `X`). Its rows are the pages in the folder `a/X/`; the folder is the collection, not a page.
- Siblings are ordered by name: lowercase, code-point order, then by path. A collection's rows
  come in CSV order, then its folder's pages no CSV row matched (by name).

## A page

- Front matter as in M6-7 (`FrontMatter.page`): `title`, `aliases`, `tags`, typed properties, `[[Title]]`
  values resolved the same way as links (below). The title is the first line's heading, else
  `title:`, else the name. Locally, property types follow the vault's registry or the collection's
  columns; in an empty vault (the fixtures) they are inferred.
- A Notion row page (one a CSV row matched): the lines right after its title (blank lines skipped)
  that read `Column: value` for one of the CSV's columns are dropped, with one blank line after them.
- The hidden property `_source` (type text) is the page's path; a folder's `"a/b/"`, a collection's the
  CSV's path, a CSV row without a page `"a/X.csv#3"` (data rows counted from 1). A live page whose
  `_source` is already in the vault is skipped (`skipped: true`, its id given) and links to it resolve.
  `_source` never shows in the apps (grids, export, the registry).

## Columns (a CSV)

The first column is the row's title. Each other column is typed by its non-empty values, first match:

1. named `Tags` (any case): multi-select;
2. all numbers (`1,200` allowed): number;
3. all dates (ISO `2026-12-03`, also with a time; `2026/12/03`; Notion's `December 3, 2026`, a time after
   it dropped): date, stored as ISO;
4. all `Yes`/`No`/`true`/`false`: checkbox;
5. all `http(s)://` addresses: URL;
6. all at most 40 characters, some with `, `, and the pieces repeat: multi-select (split at `,`);
7. all at most 40 characters, none with `, `, and some value repeats: select;
8. else text (also a column with no values).

Select and multi-select options are the values in first-seen order. An empty cell is no value
(a checkbox: unchecked).

## Links (outside fenced code blocks and code spans)

- Wiki links: `[[target]]`, `[[target|label]]`, `[[target#Heading]]`, `[[target#Heading|label]]`,
  `[[#Heading]]`; a `^block` part is dropped; `\|` (inside tables) is `|`. Already `|p:` links stay.
- A target with an extension other than `.md`/`.markdown`/`.csv` is a file (below). Else it names a
  page, first match: a path from the import's root (with or without `.md`), a path from the file's
  folder, a file name (any case, the first by path), an imported page's title or alias (any case),
  a page the vault already has (title or alias).
- Written as `[[label|p:id]]`, the label the given one or the page's title; with a heading
  `[[Title › Heading|p:id#Heading]]` (M7-1; with a label `[[label|p:id#Heading]]`); `[[#Heading]]` is
  `[[Heading|p:<this page>#Heading]]`. `![[Note]]` is the embed `![[Title|p:id]]`.
- Markdown links to `.md`/`.csv` files: `[text](a%20b.md)` (percent-decoded, from the file's folder,
  then from the root, then by a Notion id in the address) become `[[text|p:id]]` (an empty text: the
  title). Web, `mailto:`, `#anchor` and `blob:` addresses stay.
- Files: `![[a.png]]`, `![[a.png|200]]`, `[[doc.pdf]]`, `![alt](path/a.png)` resolve from the file's
  folder, then the root, then by file name anywhere (any case), and become `![name](blob:<sha256>)`
  (`![name|200](blob:…)` with a width; the name: the alt text, else the file name).
- What doesn't resolve stays as written and is listed under `links.unresolved` or
  `attachments.unresolved` (as written, percent-decoded); what does under `resolved` (a link as
  written, a file by its path).

## `expected.json`

```
{
  "pages":  [ {source, parent, kind, title, body, props, columns?} ],   // tree order
  "blobs":  [ {sha, mime, name, size} ],                                 // by sha
  "result": { dryRun, created, skipped, files: [ {path, parent, kind, title, props, links, attachments, columns?} ] }
}
```

- `pages`: what the vault holds after the import, parents before children, siblings in order.
  `props` by name (a row's by column name) in the op encoding `{type, value}`, `_source` included.
  A page id is written `{source}` (in bodies `p:{Welcome.md}`, `p:{Projects/Garden.md}#Tomatoes`).
- `result`: the tool's answer without the `id` fields (a dry run gives none); its `props` are
  plain values (`"Done"`, `496`, `true`, `["Fiction", "Korea"]`, `["[[Welcome|p:{Welcome.md}]]"]`).

# Revisions of an agent's changes (M8-5, asks-3)

Local agents (`Store.commit`, `Store.continuesAgentBurst`) and remote ones (the Worker's `Writer.setBody`)
follow the same rule.

- Before an agent changes a page's body, the body as it was is kept as a revision: reason `agent`,
  device `agent-<name>`, synced to every device (Revert To undoes the change anywhere). An empty body
  isn't kept.
- One revision per burst: no new revision when the page's newest revision is the same agent's, it is
  under 10 minutes old, and nobody else changed the body since the agent last did. That revision
  already holds the body from before the burst, so Revert To undoes the whole burst.
- A new burst starts with an edit of yours (or another device's, or a merge's) in between, another
  agent's change, a newer revision of any other reason (a conflict's, a restore's), or 10 minutes
  after the burst's revision. Locally, also after the app relaunches (the last agent write is
  remembered in memory).
