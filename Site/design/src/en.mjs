// English copy. Same shape as ko.mjs. Inline HTML (<code>, <kbd>, <b>, <a>) is part of the copy.
// Written to refs/english-style-apple.md: sentence case, "Mac" and "iPhone" with no article, Markdown capitalized,
// serial comma, curly quotes, a period on a headline that makes a claim and none on a label.
export default {
  lang: "en", locale: "en_US", base: "", other: { label: "한국어", href: "ko/" },
  site: { name: "bit", tagline: "Markdown notes for Mac and iPhone." },
  // Which captures this language shows (files in shots/).
  shots: { hero: "mac-writing", share: "share-writing", shareUrl: "notes.example.com/s/writing-in-bit", sheet: "simple-serif-en" },
  nav: { features: "Features", download: "Download", selfhost: "Server", changelog: "Changelog", privacy: "Privacy", github: "GitHub", menu: "Menu", home: "bit home" },
  footer: { license: "Free software under the AGPL-3.0 license. A one-person project with no warranty. Report problems in GitHub Issues.", marks: "Mac, iPhone, and App Store are trademarks of Apple Inc.", source: "Source on GitHub", english: "English", korean: "한국어" },
  copy: { copy: "Copy", copied: "Copied" },

  home: {
    title: "bit: Markdown notes for Mac and iPhone",
    description: "A notes app for Mac and iPhone that stores every note as plain Markdown. Nearby devices sync directly with no internet, or from anywhere through your own server. No account.",
    h1: "Markdown notes for Mac and iPhone.",
    lead: "Every note is plain Markdown. Nearby devices sync directly with no internet, or from anywhere through your own server.",
    ctaMac: "Download for Mac", ctaPhone: "Install on iPhone",
    note: "Free and open source. Requires macOS 27 or iOS 27 or later.",
    heroAlt: "bit on Mac, showing the page “Writing in bit” with the list of pages on the left.",

    write: {
      h: "Markdown shows on the line you’re editing.",
      p: "Move to another line and it folds out of sight.",
      demoCaption: "Live demo. Click a line to edit it.",
      demoReset: "Reset",
      demoLabel: "A note you can edit",
      demoLines: ["# Saturday", "Leave by **7:40**. The train is at *8:12* from ==platform 3==.", "- [x] Tickets", "- [ ] `charger` and the adapter", "- Call Mina when we land"],
    },
    native: {
      h: "Native on Mac and iPhone.",
      p: "bit is built with AppKit on Mac and UIKit on iPhone. There’s no web view and no Electron, so it opens fast and works like the rest of your system.",
      facts: [["TextKit 2", "The editor uses the system’s text engine."], ["Standard controls", "Toolbars, menus, lists, and sheets come from the system."], ["Human Interface Guidelines", "Keyboard shortcuts, gestures, and Dark Mode work as they do in other apps."]],
      alt: "The Library in bit on iPhone: Today, Tasks, and Journal, recent pages, and a list of pages, with a search field at the bottom.",
    },
    sync: {
      h: "Sync nearby, or from anywhere.",
      macAlt: "A collection called Reading log on Mac, with six books in a table.", phoneAlt: "The same Reading log on iPhone.",
      local: { h: "Nearby, with no internet", p: "Nearby devices sync directly over an encrypted connection, even without a shared Wi&#8209;Fi network. Pair them once with a QR code." },
      hosted: { h: "From anywhere, through your own server", p: "A free Cloudflare Worker that you set up in one click.", link: "Read the self-hosting guide" },
    },
    today: {
      h: "Today’s note collects what’s due.",
      p: "Tasks due today and overdue tasks, from every page.",
      alt: "Today’s note on iPhone. Under one line of text, six tasks from other pages are due, three of them overdue.",
    },
    korean: {
      h: "Korean works properly.",
      p: "Type <span lang=\"ko\">ㅎㄱ</span> to find <span lang=\"ko\">한국어</span>. Search ignores spacing, and spell checking underlines mistakes like <span lang=\"ko\">몇일</span>.",
      alt: "Open Quickly in bit on Mac. The two typed consonants ㅎㄱ find the page 한국어로 쓰기, and a misspelled word in the page behind has a red dotted underline.",
    },
    more: {
      h: "More in bit.",
      items: [["Tables and math", "editor"], ["Collections", "collections"], ["Offline merge", "merge"], ["Shared pages", "share"], ["Print with Typst", "print"], ["Command line and MCP", "agents"]],
      link: "See all features",
    },
    nots: {
      h: "What bit leaves out.",
      items: [
        ["No AI", "Nothing writes or summarizes for you."],
        ["No account", "No bit service and no tracking."],
        ["No collaboration", "One person per vault. Shared pages are read-only."],
        ["No widgets or Shortcuts", "No push notifications or Spotlight either."],
        ["Mac and iPhone only", "No iPad, Windows, Android, or web."],
        ["No end-to-end encryption yet", "Your server stores notes unencrypted."],
      ],
    },
    get: {
      h: "Get bit.",
      mac: ["Mac", "A .dmg file. macOS asks you to allow it once.", "Download for Mac"],
      phone: ["iPhone", "Not on the App Store. Install with SideStore or Xcode.", "Install on iPhone"],
      server: ["Server", "Optional. Runs on the Cloudflare free plan.", "Set up a server"],
    },
  },

  features: {
    title: "bit features",
    description: "Tables and math, collections, paragraph merge, shared pages, printing with Typst, a command line, and an MCP server.",
    h1: "Features",
    editor: {
      h: "Tables, math, and links are Markdown too.",
      p: "Type <kbd>/</kbd> at the start of a line to insert a table, an equation, or an image. Type <code>[[</code> to link another page.",
      alt: "The page “Tables and math” in bit on Mac, with a table and typeset equations.",
    },
    collections: {
      h: "A table where every row is a page.",
      p: "Add a status, a date, or tags to pages. View them as a table, list, gallery, or calendar.",
      alt: "The page “Winter reading” in bit on Mac, with the Reading log collection embedded as a gallery.",
    },
    merge: {
      h: "Edit the same note on two devices, offline.",
      p: "Changes merge paragraph by paragraph, and each field keeps its latest value. When both devices change the same paragraph, the newer edit wins and the other is kept as a revision.",
      fig: { mac: "Mac, offline", phone: "iPhone, offline", after: "After sync", replay: "Replay", title: "Kyoto", field: "Status", s1: "Planned", s2: "Booked", t1: "9:41", t2: "9:47", l2: "Rail pass: buy at the airport", l2b: "Rail pass: in the blue folder", l3: "Day 1: Philosopher’s Path", l3b: "Day 1: Philosopher’s Path at 9" },
    },
    share: {
      h: "Share a page with a link.",
      p: "Snapshot keeps the page as it is. Live follows your edits. Turn sharing off and the link stops working.",
      alt: "The page “Writing in bit” as a shared page in a browser window: a title, a paragraph, lists, and tasks on a white page.",
      caption: "Requires your own server.",
    },
    print: {
      h: "Print with Typst.",
      p: "<kbd>⌘P</kbd> typesets the page with Typst, which is built in.",
      alt: "The top of a printed essay in the Simple template.",
      caption: "Simple template. Also Report, Speech, Letter, and Handout.",
    },
    agents: {
      h: "A command line and an MCP server.",
      p: "Scripts and coding agents get 11 tools to search, read, and write your notes. Each agent has its own token, with read-only or read-and-write access.",
      importP: "<code>bit import</code> reads an Obsidian vault or a Notion export. <code>bit export</code> writes Markdown files.",
      term: [["$", "bit search \"garden #plants\" --text"], ["$", "bit append_daily \"- [ ] Call Mina\""], ["$", "bit import ~/Vault --dry-run"], ["$", "bit mcp"]],
    },
  },

  download: {
    title: "Download bit",
    description: "Download bit for Mac, install it on iPhone with SideStore or Xcode, or build it from source.",
    h1: "Download bit",
    lead: "Free. bit isn’t notarized or on the App Store, so installing takes a few extra steps.",
    toc: ["Mac", "iPhone", "Build from source"],
    mac: {
      h: "Mac",
      button: "Download bit 1.0 for Mac",
      meta: "bit-1.0.dmg, 18MB. Requires macOS 27 or later.",
      p: "The first time you open bit, macOS blocks it. Allow it once:",
      steps: [
        ["Install bit.", "Drag bit from the disk image to the Applications folder."],
        ["Open bit.", "macOS says it can’t verify the app. Click <b>Done</b>."],
        ["Allow bit.", "Choose Apple menu &gt; System Settings, click Privacy &amp; Security, then click <b>Open Anyway</b> next to bit."],
        ["Open bit again.", ""],
      ],
      whyH: "Why macOS shows a warning",
      why: "Notarization requires the Apple Developer Program, which costs $99 per year. Every release is signed with the same certificate instead, so macOS treats each update as the same app.",
      updH: "Updates",
      upd: "Updates install through Sparkle, which verifies each download’s signature first.",
    },
    phone: {
      h: "iPhone",
      note: "<b>A self-signed app runs for 7 days</b>, then needs to be signed again. Your notes stay on iPhone.",
      sideH: "Install with SideStore",
      sideP: "SideStore signs bit with your Apple Account and renews it in the background.",
      sideSteps: [
        ["Install SideStore.", "Follow the steps at <a class=\"link ext\" href=\"https://sidestore.io\">sidestore.io</a>. You need a computer the first time."],
        ["Add the bit source.", "In Sources, tap +, then paste this address:"],
        ["Install bit.", "In Browse, find bit, then tap <b>Free</b>."],
      ],
      source: "https://bit.injoon5.com/sidestore.json",
      sideLimit: "A free Apple Account allows 3 self-signed apps per device, including SideStore.",
      ipa: "Each release also includes an unsigned <a class=\"link\" href=\"https://github.com/injoon5/bit/releases/latest\">bit.ipa</a> for other signing tools.",
      xcodeH: "Install with Xcode",
      xcodeP: "Build bit from source and run it on your iPhone. Run it again from Xcode every 7 days.",
    },
    source: {
      h: "Build from source",
      p: "You need Xcode 27, <a class=\"link ext\" href=\"https://github.com/yonaskolb/XcodeGen\">XcodeGen</a>, and a Rust toolchain to build Typst.",
      code: ["git clone https://github.com/injoon5/bit.git", "cd bit", "tools/bootstrap.sh   # builds Typst, generates bit.xcodeproj", "open bit.xcodeproj"],
      p2: "To run on a device, set your team and bundle ID prefix in <code>Config/Local.xcconfig</code>:",
      code2: ["DEVELOPMENT_TEAM = ABCDE12345", "BUNDLE_ID_PREFIX = com.example"],
    },
  },

  selfhost: {
    title: "Run your own bit server",
    description: "Deploy the bit sync server to your own Cloudflare account, connect your devices with a setup code, and keep it updated.",
    h1: "Run your own bit server",
    lead: "A small Cloudflare Worker that syncs your devices from anywhere, serves shared pages, and answers agents. It fits the free plan.",
    toc: ["Deploy", "Connect your first device", "Add more devices", "Free plan limits", "Update the server", "Run without Cloudflare"],
    deploy: {
      h: "Deploy",
      p: "You need a Cloudflare account and a GitHub account. Both are free. Cloudflare asks for a payment card before it turns on R2, and charges nothing within the free allowance.",
      alt: "Deploy to Cloudflare",
      p2: "The button copies the <code>Server</code> folder to your GitHub account and creates:",
      li: ["A Worker named <code>bit-server</code>, at an address like <code>bit-server.you.workers.dev</code>", "A Durable Object with a SQLite database, which is your vault", "An R2 bucket named <code>bit-blobs</code>, for files, shared pages, and backups"],
    },
    connect: {
      h: "Connect your first device",
      steps: [
        ["Open your server’s address in a browser.", "It shows a <b>setup code</b> once. Copy it."],
        ["In bit, choose Settings &gt; Sync, then choose Self-hosted.", "Enter the address and the code. The code works once."],
        ["Save the recovery code.", "bit shows it once. It’s the only way back in if you lose every device."],
      ],
      p: "Notes already on that device upload to the new vault.",
    },
    pair: {
      h: "Add more devices",
      p: "On a connected device, choose Settings &gt; Sync &gt; Add Device, then scan the QR code with the new device. Each device gets its own token, which you can remove at any time.",
    },
    limits: {
      h: "Free plan limits",
      p: "Limits reset every day at 00:00 UTC. Over a limit, requests fail until the reset, and sync catches up afterward.",
      head: ["", "Free plan", "Used by"],
      rows: [["Worker requests", "100,000 per day", "Sync, shared page views, agent calls"], ["Durable Object requests", "100,000 per day", "Sync and agent calls"], ["Rows written", "100,000 per day", "A few for each edit"], ["Vault database", "1GB", "Notes and their history"], ["R2 storage", "10GB", "Files, shared pages, backups"]],
      p2: "One person’s notes stay far below these limits. Watch the 1GB database. Settings &gt; Sync shows its size.",
      backH: "Backups",
      back: "Once a day, the server saves a compressed copy of the vault to R2 and keeps the last 30.",
    },
    update: {
      h: "Update the server",
      p: "Update it from GitHub:",
      steps: [["Open your copy of the repository on GitHub.", "The Deploy button created it."], ["Click <b>Sync fork</b>, then click <b>Update branch</b>.", "Cloudflare redeploys automatically."]],
      verH: "Protocol version",
      ver: "If the server is too old for the app, bit stops syncing and says so in Settings &gt; Sync. Edits wait on each device until you update.",
      domH: "Use your own domain",
      dom: "Add a custom domain to the Worker in the Cloudflare dashboard, then change the address in Settings &gt; Sync on each device.",
    },
    standalone: {
      h: "Run without Cloudflare",
      p: "The same server runs as a Docker image on a VPS, a NAS, or a Mac at home.",
      code: ["docker run -d --name bit -p 8787:8787 \\", "  -v bit-data:/data ghcr.io/injoon5/bit-server"],
      li: ["iPhone needs HTTPS to reach the server from outside your network. Put Caddy in front, or use <code>tailscale serve</code>.", "Shared pages are reachable only where the server is.", "Back up the data folder. It holds the database and the files."],
    },
  },

  privacy: {
    title: "Privacy",
    description: "What bit stores, where it’s stored, who can read it, and how to delete it.",
    h1: "Privacy",
    lead: "There is no bit service. Your notes stay on your devices and, if you choose, on a server in your own Cloudflare account. I never receive them.",
    toc: ["What’s stored where", "Who can read your notes", "What the apps connect to", "Delete your data", "This website"],
    stored: {
      h: "What’s stored where",
      head: ["What", "Where", "For how long"],
      rows: [
        ["Notes, properties, attachments", "On each device", "Until you delete them"],
        ["Deleted pages", "In the Trash on each device", "30 days"],
        ["The same notes and attachments", "With your own server only: the Worker’s database and R2 bucket", "Until you delete the vault"],
        ["Backups of the vault", "With your own server only: the R2 bucket", "30 days each"],
        ["Shared pages", "With your own server only: the R2 bucket, public at their link", "Until you turn sharing off"],
        ["Device and agent tokens, setup and recovery codes", "Your server keeps only a hash of each", "Until you remove them"],
      ],
      p: "In Local only mode, nothing is stored on a server. Devices connect to each other directly, encrypted with a key from the pairing QR code.",
    },
    read: {
      h: "Who can read your notes",
      li: ["<b>You</b>, on your devices.", "<b>Anyone with access to your Cloudflare account</b>, if you run a server. The server stores notes unencrypted.", "<b>Cloudflare</b>, technically, because it runs the machines.", "<b>Anyone with the link</b>, for a page you shared.", "<b>An agent with a token</b>, within that token’s access."],
      p: "End-to-end encryption isn’t built yet. Until it is, use Local only if your notes can’t rest on someone else’s computer.",
    },
    contact: {
      h: "What the apps connect to",
      li: ["Your own server, if you set one up.", "Your other devices nearby.", "GitHub, when bit for Mac checks for an update."],
      p: "No analytics, no crash reports, no ads.",
    },
    del: {
      h: "Delete your data",
      li: ["<b>A page</b> moves to the Trash and is deleted permanently after 30 days, on every device and on the server.", "<b>A device.</b> Choose Settings &gt; Sync &gt; Devices, then click Remove. Its token stops working immediately.", "<b>A vault.</b> Delete the <code>bit-server</code> Worker and the <code>bit-blobs</code> bucket in the Cloudflare dashboard. Your devices keep their notes.", "<b>Everything on a device.</b> Delete the app."],
    },
    web: {
      h: "This website",
      p: "No cookies, analytics, or third-party scripts. Cloudflare serves the site and keeps standard request logs. Downloads come from GitHub Releases.",
    },
    updated: "Updated December 7, 2026.",
  },

  changelog: {
    title: "Changelog",
    description: "What changed in each release of bit.",
    h1: "Changelog",
    get: "Download bit 1.0.2 for Mac", notes: "View release on GitHub", howUpdate: "How to update",
    releases: [
      { v: "1.0.2", date: "2026-12-07", human: "December 7, 2026", sections: [
        ["New", ["Open Markdown files from Finder and edit them in place.", "<code>bit export</code> writes one page, or every page, as a zip of Markdown files."]],
        ["Fixed", ["Left Arrow and Right Arrow at the edge of a table cell move to the next cell.", "Right-clicking anywhere in a table opens the table’s menu.", "Korean spell checking no longer marks <span lang=\"ko\">할수록</span> as a spacing error."]],
      ] },
      { v: "1.0.1", date: "2026-11-24", human: "November 24, 2026", needs: "Requires server protocol 2. If you run a server, sync your fork.", sections: [
        ["Changed", ["Settings &gt; Sync shows the vault’s size and warns before the 1GB limit."]],
        ["Fixed", ["Local only: devices paired on one Wi&#8209;Fi network find each other on another.", "The keyboard on iPhone no longer covers the last row of a long table."]],
        ["Server", ["Protocol version 2. Older apps are asked to update."]],
      ] },
      { v: "1.0", date: "2026-11-10", human: "November 10, 2026", sections: [
        ["New", ["The first public release: bit for Mac, bit for iPhone through SideStore, and a server you run yourself."]],
      ] },
    ],
  },

  lost: {
    title: "Page not found",
    h1: "This page can’t be found.",
    home: "Go to the home page", download: "Download bit",
  },

  server: {
    title: "bit server",
    h1: "This is a bit server.",
    p: "It keeps one person’s notes in sync.",
    connectH: "Connect to this server",
    connect: "In bit, choose Settings &gt; Sync, choose Self-hosted, then enter this address:",
    setupH: "Your setup code",
    setup: "In bit, choose Settings &gt; Sync, then enter this code and this server’s address. The code is shown once and works once.",
    about: "About bit",
    koH1: "bit 서버입니다.", koP: "bit에서 Settings &gt; Sync를 선택하고 ‘Self-hosted’를 선택한 다음 이 주소를 입력합니다.",
    koSetup: "설정 코드는 지금 한 번만 표시되며 한 번만 사용할 수 있습니다. bit에서 Settings &gt; Sync를 선택한 다음 이 코드와 서버 주소를 입력합니다.",
  },

  og: { features: "Tables, math, and links are Markdown too.", home: "Markdown notes<br>for Mac and iPhone.", download: "Download bit", selfhost: "Run your own bit server", privacy: "Privacy", changelog: "Changelog" },
};
