# Survey 1: Store, Sync, Merge (BitKit)

Area: `Packages/BitKit/Sources/BitKit/{Store,Sync,Merge}/*`, `Packages/BitKit/Package.swift`, tests `EngineTests`, `StoreTests`, `SyncTests`, `M5Tests`.
Paths below are relative to `Packages/BitKit/Sources/BitKit/` unless they start with `Apps/`, `Packages/`, `Server/`.

## 1. Map

**Package.swift** — one library target on GRDB ≥7.12, resources `Resources/Print` (Typst templates), Swift 6 mode, no default isolation. Test target depends only on `BitKit` yet `StoreTests`/`M5Tests` `import GRDB` (transitive).

**Store/Store.swift** (726) — `public actor Store`.
- State: `public nonisolated let pool: DatabasePool`, `deviceId`, `clock: Mutex<HybridClock>`, `localChanges: AsyncStream<Void>` (bufferingNewest 1; only consumer `SyncEngine.start`). `init(url:)` migrates, makes/reads device id and `meta.hlc`. `static defaultURL` (AppServices.swift:17).
- Write core (internal): `Tx{db,hlc,device,now}`, `write(_:)` (ticks HLC inside tx, persists `meta.hlc`, yields `localChanges`), `static commit(&page, old:, tx:)` (diff of `syncFields()`, stamps clocks, insert/update, `enqueue`, `reindex`), `static enqueue(entity:id:fields:tx:)` (coalesces into newest unsent row + `fixClocks`), `static reindex(page, db:)` (page_search, link, task), `static fetch`, `modify(id, change)`.
- Public writes: `createPage(title:body:parentId:after:kind:)`, `updateBody(_:body:)` (30-min revision), `addRevision(_:body:reason:)`, `restoreRevision(_:revision:)`, `rename(_:to:)`, `toggleTask(_:line:)`, `setPinned`, `setIcon(_:symbol:color:)`, `setSettings(_:font:width:)`, `setPrintTemplate`, `move(_:toParent:index:)` (+ `static rekey` props on move, propOrder from columns), `trash`, `restore`, `deleteForever` (tombstone op), `purgeTrash(olderThan:)`, `dailyPage(_ iso:locale:)`, `dailyTemplate()`.
- Sync reads: `page(_:)`, `summary(_:)`, `summaries()`, `ancestors(of:)`, `pagesForExport()`, `revisions(_:)`, `outbox()` (tests only), `search(_:limit:)` (FTS trigram / LIKE / page_search Korean / props LIKE).
- Observations (`@MainActor`, private generic `observe`): `observeSummaries`, `observePage`, `observeBacklinks(_:date:)`, `observeAgenda(_ iso:)` → `static agenda(_:today:db:)`, `observeRecent(limit:)`, `observeOutboxCount` (Mac App Nap), `observeTrash`. `StoreObservation` (cancellable wrapper). `static isDone(_ row:schema:)` lives here.
- Users: everything in Apps; BitTextKit via `CollectionSupport.store` (set at Apps/Shared/AttachmentServices.swift:14).

**Store/Store+Collections.swift** (189) — `setProp`, `renameProp`, `createCollection`, `setCollection`, `setSchema`, `setViews`, `schema(forRow:)`, `collectionRows(_:)`, `static fetchRows/row/uncachedRow` with a process-global `rowCache` (Mutex dict keyed by page id + updatedAt, M4-16), `observeCollection` → `CollectionSnapshot{page,rows,schema,views}`, `addRow(to:title:props:)`, `aliases()` (props named aliases/alias/별칭), `setShare`, `sharedPages()` (ShareSync only), `observeShared` → `SharedPageState`.

**Store/Store+M5.swift** (461) — M5 grab-bag. Models `JournalDay`, `TaskGroups` (+`Group` enum with titles), `PropertyInfo`, `Mention`. Journal: `static journal(today:db:)`, `afterTitle`, `observeJournal`, `journalSizes()` (Mac JournalViewController.swift:145 height estimates), `journalDays(today:)`. Tasks: `static openTasks`, `static datedRows`, `doneWords`, `canMarkDone`, `summaryColumns(_ alias:)`, `observeTasks`, `taskGroups(today:)` (tests only), `setRowDone(_:_:)`, `TaskGroups.add`. Registry: `propertyRegistry()`/`static registry`, `setPropOrder`, `addProp(_:name:_:)`, `Page.orderedPropKeys()`. Mentions: `unlinkedMentions(of:limit:)`, `static mentions(of:in:source:)`, `boundaryOK`, `linkMention(_:to:)`. Calendar: `MonthGrid` (year, month, `cells: [String?]`, `adding(months:)`, `containing(_:)`), `CollectionQuery.calendarDate/byDay`.

**Store/Store+Sync.swift** (395) — store side of sync. `lastSeqKey`, `pendingOps(includeInFlight:limit:)`, `outboxCount`, `markSent`, `acknowledge([SyncAck])` (sets `syncedBody`), `meta/metaKeys/setMeta` (SyncController scratch credentials, ShareSync), `lastSeq`, `RemoteResult`, `applyRemote(_:lastSeq:)`, `SnapshotEntity`, `applySnapshot(_:seq:)`; private `applyPageOp` (per-field LWW, 3-way body merge, tombstones, recovery), `rehomeOrphans`, `applyRevisionOp`, `implicitBase`, `hasPendingBody`, `strip`, `purge`, `recover`; `HLC.date`; `Page.set(_ key:_ value:)` (inverse of `syncFields`). Only `SyncEngine`/tests call these.

**Store/Schema.swift** (251) — `Schema.migrator` v1…v7-m5 (v3 and v7 re-run index logic inline), `OutboxRow` (public, `op`), `RevisionRow`, `Revision`, `Page.syncFields()` (the synced field list), `JSONValue.init(encoding:)`/`decode` (try?-based).

**Store/PageModels.swift** (161) — `PageKind` (+`defaultSymbol`), `IconColor`, `PageSymbols.curated` (icon picker), `Page` (GRDB record), `PageSummary` (+`columns` string), `RecentPage`, `Backlink`, `TaskItem` (`line == -1` ⇒ collection row, `isRow`), `SearchResult`, `TrashedPage`.

**Store/PageText.swift** (339) — derived text: `title(fromBody:)`, `normalizedBody`, `body(_:withTitle:)`, `plain`, `plainLines`, `wordCount` (apps' benches), `Stats` (counts + English UI strings `short`/`detail`), `stats`, `nfc`, `preview`, `attachments`, `firstImage` (extension list), `snippet`, Korean search `isChoseong/hasHangul/choseong/searchForms/looseRange`, index `LinkRef`, `TaskRef`, `index(_:)` (uses `EditCommands.repeatingDate` + `Recurrence.parse`). Used by apps (27 hits), Render, Export.

**Store/Properties.swift** (384) — `PropType`, `PropValue` (+`coerced(to:)`, `display`, `formatted`, `json`), `PropDef` (+`newKey()`), `CollectionView` (+`defaults`, `complete`), `CollectionRow`, `CollectionQuery.apply/compare`, `ShareSetting` (field `snapshot:/live:<slug>`, `randomSlug`, `isValid`), `Page.propertyRows(schema:)`.

**Store/DailyNotes.swift** (158) — `DailyNotes.isoDate/date(fromISO:)/today/adding(days:to:)/title/shortLabel/defaultTemplate/body(for:template:locale:)` (75 app hits), and `DateQuery.suggestions` (`@` completion; AppServices.swift:337).

**Store/Identifiers.swift** (89) — `PageID.make` (UUIDv7), `PageID.daily(_:)`/`dailyTemplate` (UUIDv5), `FractionalIndex.between/sequence`.

**Store/Blobs.swift** (84) — `BlobInfo` record, `blobFolder/blobFile/localBlob/blob(_:)`, `static sha256`, `addBlob(_:mime:name:)` → markdown, `pendingBlobUploads`, `markBlobUploaded`, `saveDownloadedBlob`. Apps use `blob`, `localBlob`, `addBlob` (AttachmentServices.swift).

**Sync/SyncTypes.swift** (190) — `HLC` (string form sorts), `HybridClock`, `JSONValue`, `SyncOp`, `SyncAck`, `ServerMessage` (ack/ops/reset/error), `SyncState` (contiguous `lastSeq`, `hasGap`, `pending`/`enqueue`).

**Sync/SyncEngine.swift** (326) — `public actor SyncEngine(store:transport:sendDelay:initialBackoff:)`: `start/stop/syncOnce/waitUntilIdle/reconnectNow/fetchBlob/setLog/setOnUnauthorized`, `stats`, `isConnected`. Loop: snapshot if `lastSeq == 0`, features, connect, handle messages, backoff 1–60 s jittered. Send: 800 ms debounce, 200 rows, 700 kB chunks, `SyncFeatures.filter`, deferred `uploadBlobs`. Launch flag `-BitSyncLog` (via `setLog`, Apps/Shared/SyncController.swift:84). Users: SyncController, AttachmentServices.

**Sync/SyncSocket.swift** (292) — despite the name: `SyncTransport` protocol, `SyncFeatures` (gated fields/prefixes/entities, `filter`, `all`), `SyncConnection`, `ConnectionEvent`, `SyncSnapshot`, `SyncError`, `HTTPSyncTransport` (connect/snapshot/checkToken/putBlob/getBlob/putShare/deleteShare/features + `devices/revoke` for Settings + `devSignIn` for `-BitDevSignIn`), `actor SyncSocket` (URLSessionWebSocketTask, 25 s ping, close code 4001 ⇒ unauthorized).

**Sync/ShareSync.swift** (99) — `actor ShareSync(store:transport:render:)`: `reconcile() -> Pass`, `publish(_ id:)`, `claim(_:for:)`. State in `meta` `share.uploaded.<id> = slug|updatedAt|mode`. Users: Apps/Shared/ShareService.swift.

**Merge/ParagraphMerge.swift** (116) — `ParagraphMerge.merge(base:local:remote:winner:) -> Result{text, conflicts}`; line-level Myers hunks; pure adds at one spot keep both (older first). Users: `applyPageOp`, Apps/Shared/AppServices.swift:290 (open editor merge, M1-8).

Launch flags / hooks touching this area: `-BitDatabase` (AppServices.swift:16), `-BitSeed*`, `-BitDemo*`, `-BitSeedCollection`, `-BitSeedJournal` (Samples/ call Store public API; `journalDays()` used as the seed guard), `-BitSyncLog`, `-BitDevSignIn`, `-BitSharePage` (ShareService), `-BitCollectionKind` (CollectionSupport.swift:33). Bench: MacBench calls `collectionRows` (timing `fetchRowsMs`), IOSBench calls `journalDays()`.

### How the apps use the Store
- One global: `App.store` (Apps/Shared/AppServices.swift:13), plus an alias `CollectionSupport.store` (Packages/BitTextKit/.../CollectionSupport.swift:15) that BitTextKit uses (`propertyRegistry`, `observeCollection`, `setViews/setSchema/setProp/setPropOrder/renameProp` through `CollectionSupport.write`, which swallows errors).
- Reads used synchronously on the main thread: `page`, `summary`, `summaries`, `ancestors`, `search`, `revisions`, `pagesForExport`, `schema(forRow:)`, `collectionRows`, `propertyRegistry` (called per menu build, iOS PropertiesViews.swift:68/80/115, PropertiesView+Mac.swift:77/313/323), `aliases()` (per completion keystroke, AppServices.swift:346), `journalSizes`, `journalDays`, `blob/localBlob`, `meta/setMeta`. `unlinkedMentions` is run in `Task.detached` by both editors (iOS EditorViewController.swift:389, Mac EditorViewController.swift:255).
- Observations: summaries, page, backlinks, agenda, recent, trash, outbox count, collection, shared, journal, tasks. Apps re-subscribe agenda/journal/tasks on `.NSCalendarDayChanged` themselves (see Problems).
- Writes: every public write above is used except `setSchema` directly (only through CollectionSupport). All app writes are `Task { try? await ... }` (errors dropped).
- Never used by apps: `pool`, `deviceId`, `localChanges`, `outbox()`, `pendingOps`, `markSent`, `acknowledge`, `lastSeq`, `applyRemote`, `applySnapshot`, `metaKeys`, `sharedPages`, `taskGroups`, `blobFolder`, `blobFile`, `markBlobUploaded`, `saveDownloadedBlob`, `pendingBlobUploads`, `sha256`, `FractionalIndex`, `PageID`, `HybridClock`, `SyncState`, `SyncFeatures`, `SyncSocket`, `SyncEngine.stats`, `SyncEngine.isConnected`.

## 2. Problems

**The synced page field list**
- Schema.swift:226 [hidden] the synced fields are listed in four places that must change together: `Page.syncFields()` (Schema.swift:226-237), `Page.set(_:_:)` (Store+Sync.swift:367-394), `SyncFeatures.gatedFields` (Sync/SyncSocket.swift:29-33) and the server whitelist/FEATURES (Server/src/validate.ts:28-57), plus a migration column each time.
- Store.swift:180 [hidden] the full `Page(...)` memberwise init is spelled out five times (Store.swift:180, 444, 459; Store+Sync.swift:207, 353); new fields compile only because they got defaults, and `recover` (Store+Sync.swift:353) therefore silently drops `props`, `schema`, `views`, `propOrder` from a recovered page.
- Store+Sync.swift:186 [hidden] "full create" is recognized as an op carrying both `kind` and `createdAt`, which is true only because `commit` with `old == nil` diffs against `[:]` and sends every field (Store.swift:84-85); nothing ties the two.

**Write path copies inside the store**
- Store.swift:204 [hidden] "set body, re-derive title, bump updatedAt" is copied five times (Store.swift:204-206, 238-240, 249-251, 259-261; Store+M5.swift:405-407), and only `updateBody`/`rename` normalize (`linkMention`, `toggleTask`, `restoreRevision` don't); one forgotten line desyncs `title` or `updatedAt`.
- Store.swift:82 [hidden] `updatedAt` only moves on body edits (`commit` never touches it), but `ShareSync.reconcile` (ShareSync.swift:46) and `observeShared` (Store+Collections.swift:183) use `updatedAt` as "the page changed", so a Live share does not re-upload after a property, icon or schema edit, though share pages render properties (Apps/Shared/ShareService.swift:89-96).
- Store.swift:401 [hidden] the per-page delete list (page, link, task, revision) is copied in `deleteForever` (Store.swift:401-404) and `purge` (Store+Sync.swift:339-341, which also clears the outbox); the tombstone upsert SQL is copied at Store.swift:406 and Store+Sync.swift:202.
- Store.swift:72 [hidden] the `meta` upsert SQL is written four times (Store.swift:72; Store+Sync.swift:85, 138, 141) next to `setMeta`, and `meta.hlc` persistence is duplicated between `write` (Store.swift:72) and `applyRemote` (Store+Sync.swift:138).
- Store+Sync.swift:233 [hidden] `Tx(db:hlc: clock.tick ...)` is hand-built four times in Store+Sync.swift (233-235, 258-259, 277-278, 348-349) instead of going through `write`, so the "HLC ticks inside the tx and is persisted" rule (M1-1) is re-implemented, not reused.
- Store+Sync.swift:62 [hidden] "acked body ⇒ syncedBody" is copied at Store+Sync.swift:62-63 and 124-125; the second lacks the `entity == "page"` check, so an own `revision` op seen again runs an `UPDATE page ... WHERE id = <revision uid>` (harmless no-op today).
- Store.swift:390 [hidden] "end of the top level" is computed with `siblingKeys(parentId: nil).last` (Store.swift:390, Store+Sync.swift:283) and with a different SQL `max(sortKey)` (Store+Sync.swift:350-352).
- Store.swift:442 [hidden] the daily template body is fetched by id three times (Store.swift:442, Store+Sync.swift:310, Store+M5.swift:87), and the merge base `implicitBase` (Store+Sync.swift:311) must rebuild exactly what `dailyPage` wrote (Store.swift:443), but one normalizes and uses `.current` locale while the other takes a `locale:` parameter.
- Store.swift:120 [needless] `enqueue`'s `fixClocks` re-fetches and re-updates the page `commit` just wrote (two UPDATEs per coalesced save), and the `Page` returned by `modify` carries clocks that differ from the row.
- Schema.swift:128 [hidden] migrations v3 and v7 inline copies of `reindex`'s INSERTs (Schema.swift:128-132, 168-175 vs Store.swift:129-145); deliberate (migrations are frozen), but `PageText.searchForms/index` changes silently change what an old migration writes.

**Reads, observations, SQL fragments**
- Store.swift:612 [hidden] the observation boilerplate (`ValueObservation…removeDuplicates…start(…print("bit: observation failed")…)`) is copied at Store+Collections.swift:116-121, 182-187 and Store+M5.swift:116-118, 203-205 because the generic `observe` (Store.swift:612) is `private` to its file.
- Store.swift:637 [hidden] the `p.`-prefixed `PageSummary.columns` expression is inlined at Store.swift:637 and 665, while Store+M5.swift:196 has the same thing as `summaryColumns(_:)`.
- Store.swift:654 [hidden] `observeAgenda`, `observeJournal` (Store+M5.swift:116) and `observeTasks` (Store+M5.swift:203) freeze `DailyNotes.today()` in the fetch, so every caller must re-subscribe on `.NSCalendarDayChanged` (iOS TasksViewController.swift:45, iOS JournalViewController.swift:97, LibraryViewController.swift:57, Mac SidebarViewController.swift:90); Mac TasksViewController instead re-groups items itself (below).
- Store.swift:567 [hidden] property search matches the raw JSON (`lower(props) LIKE`), so terms like `type`, `value`, `text`, `select` hit every page with properties, and a row is appended even when no value matched (empty snippet, Store.swift:583-586).
- Store.swift:569 [hidden] `props != '{}'` (Store.swift:569, Store+Collections.swift:137, Store+M5.swift:263) depends on GRDB's JSON encoding of an empty dictionary and on the column default (Schema.swift:154).
- Store.swift:574 [needless] each `search` loads `summaries()` for the whole vault and calls `schema(forRow:)` (a separate read) per property hit.
- Store+Collections.swift:84 [hidden] `rowCache` is a process-global static keyed by page id + `updatedAt`, shared by every `Store` instance (tests open several), and its `firstImage` also depends on `blob` rows, which can arrive later without `updatedAt` changing (a downloaded blob doesn't refresh the card's kind).
- Store+Collections.swift:106 [needless] `uncachedRow` rebuilds a markdown string (`"![\(a.name)](\(a.source))"`) just to call `PageText.firstImage` on one attachment.
- Store+M5.swift:325 [needless] `unlinkedMentions` loads every page's props (`aliases()`) to read one page's aliases; the alias-name rule lives only inside `aliases()` (Store+Collections.swift:135).

**Done / tasks / journal logic split and copied**
- Store.swift:685 [hidden] "a row is done" is split across files: `isDone` (Store.swift:685-692), `doneWords`/`canMarkDone` (Store+M5.swift:189-194), and `setRowDone` repeats the Done-option predicate (Store+M5.swift:219-220).
- Store+M5.swift:229 [hidden] `TaskGroups.add` (overdue/today/upcoming/noDate by `due` vs today) is copied in Apps/Mac/TasksViewController.swift:104-108 (`group(of:)`).
- Store+M5.swift:15 [hidden] the journal "shown" rule (`!isBlank || today || opened`) is copied in Apps/Mac/JournalViewController.swift:105 and Apps/iOS/JournalViewController.swift:183-185.
- PageModels.swift:133 [hidden] collection rows travel as `TaskItem` with `line == -1`; every UI checks `isRow` to dispatch `setRowDone` vs `toggleTask` (iOS TasksViewController.swift:173-177, Mac TasksViewController.swift:153-154, Mac EditorViewController.swift:672-682, iOS EditorViewController.swift:751).
- Apps/iOS/BitLook.swift:59 [hidden] the relative due label ("Today/Tomorrow/Yesterday/weekday/short date") is copied in Apps/Mac/TasksViewController.swift:280-297; it belongs with `DailyNotes.shortLabel`.
- Apps/iOS/EditorViewController.swift:384 [hidden] scanning unlinked mentions off the main actor is written twice (iOS 384-393, Mac EditorViewController.swift:251-259).

**Calendar / dates**
- Store+M5.swift:415 [needless] `MonthGrid` (a pure calendar layout model) and `CollectionQuery.calendarDate/byDay` (Store+M5.swift:444-461) live in the M5 store file, away from `CollectionQuery` (Properties.swift:274).
- Store+M5.swift:419 [hidden] both calendars expand `MonthGrid` into six weeks themselves, using only the count of leading `nil`s (Packages/BitTextKit/.../CalendarGrid+Mac.swift:68-79 with a gregorian calendar and its own ISO `String(format:)`; Apps/iOS/CollectionCalendar.swift:231-240 via `DailyNotes.adding`), and both pick "today if in this month else the 1st" (CollectionPane+Mac.swift:520, iOS CollectionViewController.swift:762).
- DailyNotes.swift:10 [hidden] the ISO `%04d-%02d-%02d` format is written three times (DailyNotes.swift:10, Store+M5.swift:429, CalendarGrid+Mac.swift:76).
- Store+M5.swift:435 [special] `MonthGrid.adding(months:)` drops the caller's calendar (uses `.current`), and `containing` falls back to year 2026 on a bad ISO.
- DailyNotes.swift:60 [needless] `DateQuery` (the `@` completion) sits in DailyNotes.swift; it only uses `DailyNotes` helpers.

**Text helpers**
- PageText.swift:144 [hidden] Hangul ranges differ between copies: `stats` counts AC00-D7A3 + 1100-11FF + 3131-318E, `hasHangul` (PageText.swift:221) only AC00-D7A3 + 3131-318E; also Text/FuzzyMatch.swift:53 and Text/KoreanCheck.swift:73.
- PageText.swift:192 [hidden] the "not an image" extension list differs from Render/HTMLRenderer.swift:276 (PageText has `md`, `json`; HTMLRenderer doesn't), so a card and a share page can disagree on whether `x.json` is a file.
- PageText.swift:37 [hidden] "split at the first newline" is written five times (PageText.swift:23, 37, 43; DailyNotes.swift:53; Store+M5.swift:107-110).
- PageModels.swift:86 [hidden] `"Untitled"` is the fallback in `Page`, `PageSummary`, `CollectionRow` (Properties.swift:261) and again in apps/renderers (AppServices.swift:403, both TasksViewControllers, CollectionPane+Mac.swift:298, BitLayoutFragment.swift:238, HTMLRenderer.swift:92/94, MarkdownExporter.swift:91).
- PageText.swift:326 [needless] the stable index imports editor code (`EditCommands.repeatingDate`) and then re-parses the rule with `Recurrence.parse` to get its length.
- PageText.swift:91 [needless] `PageText.Stats` carries English UI strings (`short`, `detail`, plurals) in the store folder.

**Properties, collections, shares**
- Store+Collections.swift:36 [hidden] the starter "Status" select (options Not started / In progress / Done) is written twice and differs: `createCollection` adds a Date column, `setCollection` (Store+Collections.swift:47) doesn't.
- Properties.swift:232 [hidden] the calendar view's fixed id `"calendar"` is written in `defaults` and `complete` (Properties.swift:240), and `complete` gives other missing kinds `kind.rawValue` ids while `defaults` gives random keys.
- Properties.swift:210 [needless] view ids come from `PropDef.newKey()`.
- Properties.swift:342 [needless] `ShareSetting` (share links) lives in Properties.swift.
- Properties.swift:381 [special] `props[key]!` force-unwrap in `propertyRows` (safe only because `orderedPropKeys` filters to existing keys).
- ShareSync.swift:88 [surplus] the meta value stores `mode` as a third field that is never read (ShareSync.swift:44-46).
- Store+Collections.swift:172 [surplus] `SharedPageState` fields are ignored: ShareService only uses the observation as a trigger (`reconcile(_ pages:)` drops `pages`, Apps/Shared/ShareService.swift:65).
- Schema.swift:242 [special] `JSONValue.init(encoding:)`/`decode` swallow errors with `try?`, and `Page.set("schema"/"views"/"propOrder")` (Store+Sync.swift:384-387) turns an undecodable remote value into nil, which wipes the local field.

**Sync**
- Sync/SyncSocket.swift:172 [hidden] `features()` returns `[]` on any failure, and the engine treats that like an M2 server: gated fields are stripped from the pushed op and ops left empty are acked as "unsupported" and deleted (SyncEngine.swift:152, 302-310), so a transient `/api/health` failure at connect permanently drops property, schema, views, share, propOrder and printTemplate edits and conflict revisions.
- Sync/SyncEngine.swift:228 [needless] `store.applyRemote([], lastSeq:)` doubles as "persist lastSeq" (SyncEngine.swift:228) and as "reset to bootstrap" (232); `lastSeq == 0` meaning "load the snapshot" (139) is a convention that only these two files know.
- Sync/SyncSocket.swift:287 [hidden] wire constants live on both sides with no shared source: close code 4001 (Server/src/index.ts:164, 707), `"ping"`/`"pong"` (index.ts:124), 700 kB chunk vs Cloudflare's 1 MiB (SyncEngine.swift:304), 200 rows per push (SyncEngine.swift:294) vs `MAX_OPS_PER_PUSH = 500` (Server/src/validate.ts:12), 8 MiB receive limit (SyncSocket.swift:230).
- Sync/SyncSocket.swift:107 [hidden] the status check ("401 ⇒ unauthorized, else expect N") is copied in `get`, `putBlob`, `getBlob`, `putShare`, `deleteShare`, `revoke` (SyncSocket.swift:109-111, 135-137, 142-144, 156-159, 167-169, 202-204).
- Sync/SyncSocket.swift:1 [needless] SyncSocket.swift holds the transport protocol, feature gating, wire types, errors, the HTTP transport (with the Settings Devices API and the dev sign-in) and the socket; `SyncSnapshot` wraps `Store.SnapshotEntity` (Store+Sync.swift:152), a wire type nested in the store.
- Sync/SyncSocket.swift:126 [needless] `checkToken` is implemented by fetching the device list.
- Sync/SyncTypes.swift:57 [needless] `JSONValue` (in Sync) is the value type of `PropValue` (Store/Properties.swift:41), so store models depend on the sync file.
- Store+Sync.swift:32 [surplus] `pendingOps`, `outboxCount`, `markSent`, `acknowledge`, `lastSeq`, `lastSeqKey`, `applyRemote`, `applySnapshot`, `RemoteResult`, `SnapshotEntity`, `metaKeys`, `sharedPages`, `outbox()`, `pool`, `blobFolder`, `blobFile`, `pendingBlobUploads`, `markBlobUploaded`, `saveDownloadedBlob` are `public` but used only inside BitKit or by tests (`@testable`); `pool` being public exports GRDB through the API.
- Sync/SyncTypes.swift:148 [surplus] `SyncState.pending`/`enqueue` (and the ack branch's `pending.removeAll`) are only exercised by SyncTests; the engine never enqueues.
- Sync/SyncEngine.swift:21 [surplus] `SyncEngine.Stats` (`public private(set) var stats`) and `isConnected` (SyncEngine.swift:68) have no reader outside the engine (only the log line reads `stats.ackMs.last`).
- Schema.swift:198 [surplus] `op.seq = nil` in `OutboxRow.op` is a no-op (the init leaves it nil).
- Blobs.swift:18 [surplus] `BlobInfo.isPDF` is unused anywhere.
- Identifiers.swift:63 [surplus] `FractionalIndex.sequence(after:count:)` is used only by StoreTests.
- Store+M5.swift:208 [surplus] `taskGroups(today:)` exists only for M5Tests (the apps use `observeTasks`); `journalDays(today:)` only for the seed guard and IOSBench.
- Store.swift:5 [surplus] `StoreError.notFound`'s payload is never read.
- Package.swift:19 [hidden] the test target doesn't declare GRDB but StoreTests/M5Tests `import GRDB` (M5Tests doesn't even use it).
- Apps/Shared/AttachmentServices.swift:14 [hidden] `CollectionSupport.store` is a second global for the same store, set as a side effect of attachment setup; BitTextKit calls fail silently if it isn't set (CollectionSupport.swift:46).

## 3. Special cases

- Sync/SyncEngine.swift:116 `waitUntilIdle` polls every 50 ms with `Task.sleep`; needed by `syncOnce`/background flush, but a continuation would avoid the poll.
- Sync/SyncEngine.swift:256 800 ms send debounce (`sendDelay`); deliberate (PLAN §4 "about a second after writes settle").
- Sync/SyncEngine.swift:186 backoff `1…60 s × jitter 0.8–1.2`; deliberate (doc comment, §17).
- Sync/SyncEngine.swift:291 `defer { Task { await uploadBlobs() } }` fires on every `send()`, connected or not, as the only blob-upload trigger (an `addBlob` yields `localChanges` without a write, Blobs.swift:57); works, but the trigger is implicit.
- Sync/SyncEngine.swift:248 `try? await connection.ack` and SyncEngine.swift:309 `try? await store.acknowledge(unsupported…)` swallow errors; the first is safe (re-acked next time), the second leaves rows that are re-tried.
- Sync/SyncEngine.swift:302 feature gating drops unsupported fields/entities for good; deliberate (M3-14), but see the `features()` failure problem above.
- Sync/SyncSocket.swift:240 ping every 25 s with `try?`; deliberate (Durable Object auto-response, never wakes it).
- Sync/SyncSocket.swift:282 `data != "pong"` and silently ignored undecodable messages.
- Sync/SyncSocket.swift:207 `devSignIn` for `-BitDevSignIn` (wrangler dev only) shipped in the production transport; PLAN M2-14.
- Sync/ShareSync.swift:46 `+ 0.001` s tolerance on the stored `updatedAt`; needed (Double round trip). Same idea at Store.swift:383 (`< 0.001` to match a subtree's `trashedAt` after SQLite's date round trip, M1-10).
- Sync/ShareSync.swift:94 `claim` silently returns when the page has no share or the slug is invalid.
- Store.swift:314 equal sibling keys (two offline creates) fall back to appending; needed.
- Store.swift:498 `ancestors` loop guard of 64; defensive against cycles.
- Store.swift:200 revision at most every 30 min; deliberate (M1-9).
- Store.swift:545 FTS5 LIKE takes no ESCAPE, so `%`/`_` are dropped from Hangul terms; needed.
- Store.swift:559 `conditions.insert(…, at: 2)` + `args.insert(…, at: 0)` rely on the first two conditions having no arguments; fragile ordering.
- Store.swift:616 observation errors are only `print`ed (and copied four times); UI silently stops updating.
- Store+Collections.swift:93 `rowCache` cleared wholesale at 5000 entries; deliberate perf cache (M4-16).
- Store+M5.swift:159 rows of a collection that can't mark done never go overdue; deliberate (M5-2). Same rule in `agenda` (Store.swift:678).
- Store+M5.swift:179 a date value counts only if it has 10 characters; implicit ISO check.
- Store+M5.swift:326 names shorter than 2 characters are ignored for mentions; deliberate (M5-6). `boundaryOK` Latin vs Hangul particle rule (Store+M5.swift:381-390), deliberate (M5-6).
- Store+M5.swift:331 mentions candidates capped at 200 pages, `limit` 50; Store.swift:562/571 search caps 400/100.
- Store+Sync.swift:168 snapshot entity without a `deleted` clock gets HLC 0 from node `"snapshot"`; Schema.swift:197 an unparsable outbox HLC becomes 0.
- Store+Sync.swift:196 a tombstone over a pending body edit recovers the text as a new page; deliberate (M2-15). Store+Sync.swift:282 rehomed pages keep their sort key unless note/collection.
- Store+Sync.swift:118 ops for entities other than `page`/`revision` are silently skipped.
- Store.swift:441 `dailyPage` deletes the tombstone before re-creating (M2-15 "a newer full create brings the id back").
- PageText.swift:28 `#tag` at the start of a title is content; `isMarker` counts 1–6 hashes; deliberate (Q14).
- ParagraphMerge.swift:111 "defensive: never loop forever" branch in `hunks`; likely unreachable.
- ParagraphMerge.swift:60 pure-add hunks at one spot keep both sides, older first; deliberate (M2-12).
- DailyNotes.swift:113 a one-letter Latin prefix doesn't match weekdays, a Hangul one does.
- Properties.swift:93 checkbox coercion of strings `["true","yes","1","x","✓"]`.
- Properties.swift:119 `formatted` forces `en_US` grouping.
- Blobs.swift:74 `saveDownloadedBlob` silently ignores data whose hash doesn't match.
- Apps-side `CollectionSupport.write` (CollectionSupport.swift:45-48) and every app `Task { try? await App.store… }` drop store errors.

## 4. Fix ideas

1. **One page-field table.** A single `PageField` description (name, op encoding, decoder, gated feature) drives `syncFields`, `Page.set`, `SyncFeatures.gatedFields/Prefixes`, and `PageSummary.columns`; a `Page.new(id:kind:…)` factory replaces the five memberwise inits (and makes `recover` copy everything, or explicitly not). Formats stay byte-identical. Removes the field-list, memberwise-init and isCreate hidden links.
2. **A small write vocabulary on `Page`/`Tx`.** `Page.setBody(_:now:normalize:)` (body + title + updatedAt) replaces five copies; `Store.deletePageRows(_:db:)`, `Store.writeTombstone`, `Store.setMeta(db:)` and a `Tx.make(db:)` that ticks the clock replace the duplicated SQL and the hand-built `Tx`s in Store+Sync. Decide explicitly whether non-body edits bump a "changedAt" used by ShareSync (behavior change, so only if wanted; otherwise document it).
3. **One observation helper, internal, used everywhere** (`Store.observe(_:)` moved to an internal extension), and a "day-aware" variant that re-runs the fetch on `.NSCalendarDayChanged` inside BitKit, so the four app sites stop re-subscribing and Mac Tasks can drop `group(of:)`.
4. **Split Store+M5 by feature, not milestone.** `Store+Tasks.swift` (agenda, openTasks, datedRows, isDone/canMarkDone/doneWords, setRowDone, `TaskGroups` incl. one `group(for:today:)` used by Mac, and a `toggle(_ item: TaskItem)` that dispatches row vs line), `Store+Journal.swift` (journal, sizes, a `JournalDay.isShown(today:opened:)` used by both apps), `Store+Properties.swift` (registry, order, add/rename, `aliases` + a per-page `aliases(of:)` for mentions), `Store+Mentions.swift`. Move `MonthGrid` + `calendarDate/byDay` next to `CollectionQuery`, and give `MonthGrid` a `sixWeeks: [(iso, inMonth)]` and `defaultDay(today:)` so CalendarGrid+Mac and iOS CollectionCalendar stop expanding it. Move the relative due label into `DailyNotes` (`dueWords`), `DateQuery` into its own file.
5. **Narrow the public surface.** Make the sync-only store API `internal` (engine and ShareSync are in the same module; tests use `@testable`), drop `public` from `pool`; delete `SyncState.pending/enqueue`, `SyncEngine.Stats` (keep the log line), `isConnected`, `BlobInfo.isPDF`, `OutboxRow.op`'s `seq = nil`, ShareSync's unused `mode` field read (keep writing it so stored meta stays readable), `SharedPageState` → `observeShared` yielding `Void` (or keep the struct internal).
6. **Sync file layout.** `SyncWire.swift` (HLC, JSONValue, SyncOp, SyncAck, ServerMessage, SyncSnapshot + SnapshotEntity moved out of `Store`), `SyncTransport.swift` (protocol, SyncFeatures, errors), `HTTPSyncTransport.swift` (one `check(status:expect:)` helper; Devices API; devSignIn), `SyncSocket.swift` (socket only). Give `Store` explicit `setLastSeq(_:)` / `resetForBootstrap()` instead of `applyRemote([], …)`. Make `features()` throw (or return nil) on failure so the engine retries instead of treating it as an M2 server; this is the one behavior fix worth making on purpose.
7. **Text helpers.** One `Hangul` range table (used by PageText, FuzzyMatch, KoreanCheck), one attachment-kind rule shared by PageText and HTMLRenderer (`Attachment.isImage(name:mime:)`, also replacing the fake-markdown call in `uncachedRow`), one `firstLine/afterFirstLine` helper, one `displayTitle(_:)`. Keep `PageText.Stats` strings but move Stats to `Text/`.
8. **Search props.** Match values, not JSON (e.g. an extracted `propsText` column or decode-then-filter as the snippet code already does) and skip rows with no value hit; keeps SQLite schema if done in Swift after the LIKE prefilter.

## 5. Comments

About 30 of roughly 260 doc/line comments only restate the code. Examples:
- Blobs.swift:24 "/// `<database folder>/blobs`."
- Blobs.swift:31 "/// The local file, if this device has it."
- Store+Collections.swift:11 "/// Sets (or with nil removes) one property of a page."
- Store+M5.swift:106 "/// The text after the first line, trimmed."
- DailyNotes.swift:51 "/// The body of a new daily note."
(also Store+M5.swift:12, 200; Store+Collections.swift:124; Store.swift:277.) Most others cite PLAN rows or explain sync rules and should stay (Store+Sync.swift:4-23, Store.swift:99-101, SyncEngine.swift:3-18, ShareSync.swift:3-15, Schema.swift:82-84).

## 6. Tests

M5 behaviors that must stay covered and where they are: recurrence → `M5Tests.recurrenceWritesTheNextDate`; task groups and row done → `M5Tests.tasksAreGroupedByDate` + `StoreTests.agendaHasOverdueTasksAndDatedRows`; journal days → `M5Tests.journalListsDaysNewestFirst`; registry/order → `M5Tests.registryAndPropertyOrder`; unlinked mentions → `M5Tests.unlinkedMentionsAndLink`; per-key LWW → `EngineTests.propsArePerKeyLastWriterWins`, `lastWriterWinsPerField`; merge → `MergeTests.*`, `EngineTests.concurrentBodyEditsMergeAndKeepTheLoser`, `dailyNoteCreatedOnTwoDevices`; shares → `EngineTests.shareLifecycle`.
Gaps worth adding before refactoring: `SyncFeatures.filter` (FakeVault always reports every feature, EngineTests.swift:30), propOrder taken from columns on move out (M5-4), `CollectionView.complete`/`calendarDate`/`byDay`/`MonthGrid` (M5-7, M5-13), journal blank detection with an edited template, `recover` keeping properties.

**StoreTests.swift**
- `titleDerivationAndNormalization` — keep: pure Q14 behavior.
- `outboxIsWrittenInTheSameTransaction` — rewrite (tied to internals): calls `store.write`, `Store.fetch`, `Store.commit` directly; keep the coalescing and clock-equals-op assertions through the public API.
- `indexBacklinksAgendaAndTrash` — rewrite (tied to internals): counts rows in the `task` table with raw SQL; use the agenda/tasks API; search, toggle, trash/restore and daily id parts are good.
- `agendaHasOverdueTasksAndDatedRows` — rewrite (tied to internals): calls internal static `Store.agenda(_:today:db:)` on `pool`; needs a public read with an injectable `today` (like `taskGroups(today:)`). Behavior must stay covered.
- `searchFindsPropertyValues` — keep.
- `propertiesFollowAMoveInAndOutOfACollection` — keep (add the propOrder assertion).
- `fractionalIndexOrdersAndMovesStayBetween` — keep (only user of `FractionalIndex.sequence`; replace with a loop if that goes).

**StoreTests.swift `MergeTests`**
- `differentParagraphsBothSurvive` — keep.
- `sameParagraphConflictPicksWinner` — keep (covers M2-12).
- `koreanNormalizationAndCounts` — keep, but it's misfiled in MergeTests (it tests PageText).

**SyncTests.swift**
- `lastSeqIsContiguousAcrossAcksAndBroadcasts` — keep; drop the `enqueue`/`pending` lines if that surplus goes.
- `hybridClockOrdersAfterRemoteAndSortsAsString` — keep.

**M5Tests.swift**
- `recurrenceWritesTheNextDate` — keep (pure; `async throws` and the store helper are unused here).
- `tasksAreGroupedByDate` — keep.
- `journalListsDaysNewestFirst` — keep.
- `registryAndPropertyOrder` — keep (the outbox assertion checks the synced `propOrder` op shape, a format contract).
- `unlinkedMentionsAndLink` — keep.
- (file) `import GRDB` unused.

**EngineTests.swift** (FakeVault mirrors the Durable Object's rules)
- `lastWriterWinsPerField` — keep (relies on 5 ms sleeps for HLC order; acceptable).
- `sendAckResendIsIdempotent` — keep.
- `concurrentBodyEditsMergeAndKeepTheLoser` — keep.
- `tombstoneBeatsALateEditButKeepsItsText` — keep.
- `pageUnderADeletedParentIsRehomed` — keep.
- `dailyNoteCreatedOnTwoDevices` — keep (only test of `implicitBase`).
- `newDeviceBootstrapsFromTheSnapshot` — keep (also the only blob upload/download test).
- `propsArePerKeyLastWriterWins` — keep.
- `schemaChangeAgainstARowEdit` — keep.
- `shareLifecycle` — keep (the only ShareSync test; long but each step is a distinct rule from M4-10).
