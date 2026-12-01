# Vault reset and Examples (2026-12-01)

The owner asked to delete every page but the journal and "English", then add an Examples showcase.
`tools/vault-reset` did both through BitKit's `Store` (the app's own calls, so it all synced as ordinary ops).
No raw SQL, nothing deleted for good.

## What ran

1. Backup: the app quit, `~/Library/Application Support/bit/` (store, wal, shm, blobs) copied to
   `~/Desktop/bit-vault-backup-2026-12-01/`, the app relaunched. A copy of it opens (`bit list_tree`).
2. Dry run, then `reset` and `examples`, on a scratch copy of the backup, viewed in a scratch build
   (`-BitDatabase`, an unreachable `-BitServer`, no sign-in). The lead checked the screenshots.
3. The real run: the app quit, `vault-reset reset --dry-run` on the real store (the same as the copy's, plus
   two journal days made since the backup), `reset`, `examples`, `open -g /Applications/bit.app`,
   `bit list_tree` and `bit search "#travel"` show the new tree.

## Counts (real store)

- Kept 7: journal days 2026-11-28 to 2026-12-03 (6) and "English" (it was under "Essays": moved to the
  top level first so it didn't go with its parent).
- Trashed 24 pages in 14 top-down calls (each a whole subtree, as the app's Move to Trash): Start here,
  Essays (+3), Projects, Spikes (+1), Building bits, Reading log (collection, +6 rows), Winter reading,
  Writing in bit, Tables and math, Photos and files, Kyoto in spring, 한국어로 쓰기, Who Benefits?,
  올림픽이 남긴 것. No saved searches existed. The daily template stays. All of it is in the Trash for
  30 days (Restore brings any of it back).
- Made: Examples (Writing, Links and backlinks, Photos, Trips [collection, 6 rows, views All trips /
  Coming up / Covers / Calendar], Travel board [two `bit-view` embeds] › Packing list, 제주 여행 준비,
  Projects › Website redesign › Launch checklist), 7 drawn PNG landscapes (attached with `addBlob`),
  the saved search Travel (`#travel`). Task dates are relative to the day it ran.

## Odd things seen

- `-BitSnapshot` (drawn inside the app) shows gallery covers blank, the view tabs empty and the web-link
  arrow as a square; real window captures (`tools/shot.sh`) show them right.
- A Trips unlinked mention from "English" (it says "trips") draws its title over its snippet.
- Korean spellcheck flags a few correct words on 제주 여행 준비 (주, 따지지, 나오고, ㅈㅈㅇㅎ): the known
  false-positive to-do.
