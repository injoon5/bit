// 한국어 문구. en.mjs와 같은 구조이며, 번역이 아니라 한국어로 다시 쓴 글.
// refs/korean-style-apple.md를 따름: 헤드라인은 명사형 또는 구로 끝내고 마침표, 본문은 합니다체, 버튼은 명사 또는 ‘~하기’.
// 제품명과 형식 이름은 영문 그대로(Mac, iPhone, Markdown, Wi‑Fi). 앱 화면이 영어이므로 메뉴 이름도 화면 그대로(Settings > Sync).
export default {
  lang: "ko", locale: "ko_KR", base: "ko/", other: { label: "English", href: "../" },
  site: { name: "bit", tagline: "Mac과 iPhone을 위한 Markdown 메모." },
  shots: { hero: "mac-olympics", share: "share-korean", shareUrl: "notes.example.com/s/writing-in-korean", sheet: "report-ko" },
  nav: { features: "기능", download: "다운로드", selfhost: "서버", changelog: "변경 내역", privacy: "개인정보 보호", github: "GitHub", menu: "메뉴", home: "bit 홈" },
  footer: { license: "AGPL-3.0 라이선스에 따라 공개된 자유 소프트웨어입니다. 한 사람이 만드는 프로젝트로 보증은 제공하지 않습니다. 문제는 GitHub Issues로 받습니다.", marks: "Mac, iPhone, App Store는 Apple Inc.의 상표입니다.", source: "GitHub에서 소스 보기", english: "English", korean: "한국어" },
  copy: { copy: "복사", copied: "복사됨" },

  home: {
    title: "bit. Mac과 iPhone을 위한 Markdown 메모",
    description: "모든 메모를 Markdown 그대로 저장하는 Mac 및 iPhone용 메모 앱입니다. 가까이 있는 기기끼리는 인터넷 없이 직접 동기화하고, 내 서버를 두면 어디서나 동기화할 수 있습니다. 계정은 필요 없습니다.",
    h1: "Mac과 iPhone을 위한 Markdown 메모.",
    lead: "모든 메모는 Markdown 그대로 저장됩니다. 가까이 있는 기기끼리는 인터넷 없이 직접 동기화하고, 내 서버를 두면 어디서나 동기화할 수 있습니다.",
    ctaMac: "Mac용 다운로드", ctaPhone: "iPhone에 설치하기",
    note: "무료 오픈 소스. macOS 27 또는 iOS 27 이상 필요.",
    heroAlt: "Mac에서 실행 중인 bit. 왼쪽에 페이지 목록이, 오른쪽에 표와 수식이 있는 한국어 페이지 ‘올림픽이 남긴 것’이 표시됨.",

    write: {
      h: "Markdown 기호는 편집 중인 줄에만.",
      p: "다른 줄로 옮기면 기호가 접힙니다.",
      demoCaption: "라이브 데모. 줄을 클릭하면 편집할 수 있습니다.",
      demoReset: "재설정",
      demoLabel: "편집할 수 있는 메모",
      demoLines: ["# 토요일", "**7시 40분**에 출발. 기차는 *8시 12분*, ==3번 승강장==.", "- [x] 기차표", "- [ ] `충전기`와 어댑터", "- 도착하면 민아에게 전화"],
    },
    native: {
      h: "Mac과 iPhone의 네이티브 앱.",
      p: "bit은 Mac에서는 AppKit으로, iPhone에서는 UIKit으로 만들었습니다. 웹 뷰도 Electron도 없어 빠르게 열리고, 시스템의 다른 앱처럼 동작합니다.",
      facts: [["TextKit 2", "편집기는 시스템의 텍스트 엔진을 사용합니다."], ["표준 컨트롤", "도구 막대, 메뉴, 목록, 시트는 시스템이 제공하는 그대로입니다."], ["Human Interface Guidelines", "키보드 단축키, 제스처, 다크 모드가 다른 앱과 같은 방식으로 동작합니다."]],
      alt: "iPhone용 bit의 Library 화면. Today, Tasks, Journal과 최근 페이지, 페이지 목록이 있고 아래쪽에 검색 필드가 있음.",
    },
    sync: {
      h: "가까이에서도, 어디서나 동기화.",
      macAlt: "Mac에서 표로 표시한 ‘Reading log’ 컬렉션. 책 여섯 권이 있음.", phoneAlt: "iPhone에 표시된 같은 컬렉션.",
      local: { h: "가까이에서, 인터넷 없이", p: "가까이 있는 기기끼리 암호화된 연결로 직접 동기화합니다. 같은 Wi&#8209;Fi 네트워크가 아니어도 됩니다. QR 코드로 한 번만 연결하면 됩니다." },
      hosted: { h: "어디서나, 내 서버로", p: "무료 Cloudflare Worker를 클릭 한 번으로 설치할 수 있습니다.", link: "서버 운영 안내서 읽기" },
    },
    today: {
      h: "오늘 할 일은 오늘의 메모에.",
      p: "오늘이 기한인 할 일과 기한이 지난 할 일을 모든 페이지에서 모아 보여줍니다.",
      alt: "iPhone에 표시된 오늘의 메모. 글 한 줄 아래에 다른 페이지의 할 일 여섯 개가 있고, 그중 세 개는 기한이 지남.",
    },
    korean: {
      h: "한국어도 제대로.",
      p: "ㅎㄱ만 입력해도 ‘한국어’를 찾습니다. 검색은 띄어쓰기를 무시하고, 맞춤법 검사는 ‘몇일’ 같은 표현에 밑줄을 표시합니다.",
      alt: "Mac용 bit의 빠른 열기. ㅎㄱ을 입력하자 ‘한국어로 쓰기’ 페이지가 검색되고, 뒤에 있는 페이지에서는 틀린 말에 빨간 점선 밑줄이 표시됨.",
    },
    more: {
      h: "bit의 더 많은 기능.",
      items: [["표와 수식", "editor"], ["컬렉션", "collections"], ["오프라인 병합", "merge"], ["페이지 공유", "share"], ["Typst로 프린트", "print"], ["명령줄 및 MCP", "agents"]],
      link: "모든 기능 보기",
    },
    nots: {
      h: "bit에 없는 것.",
      items: [
        ["AI 없음", "대신 쓰거나 요약하지 않습니다."],
        ["계정 없음", "bit 서비스도, 추적도 없습니다."],
        ["공동 작업 없음", "보관함은 한 사람만 사용합니다. 공유한 페이지는 읽기 전용입니다."],
        ["위젯 및 단축어 없음", "푸시 알림과 Spotlight도 지원하지 않습니다."],
        ["Mac 및 iPhone 전용", "iPad, Windows, Android, 웹은 지원하지 않습니다."],
        ["종단간 암호화는 아직", "내 서버에는 메모가 암호화되지 않은 채 저장됩니다."],
      ],
    },
    get: {
      h: "bit 다운로드.",
      mac: ["Mac", ".dmg 파일. 처음 한 번만 macOS에서 허용하면 됩니다.", "Mac용 다운로드"],
      phone: ["iPhone", "App Store에는 없습니다. SideStore 또는 Xcode로 설치합니다.", "iPhone에 설치하기"],
      server: ["서버", "선택 사항. Cloudflare 무료 요금제로 운영할 수 있습니다.", "서버 설정하기"],
    },
  },

  features: {
    title: "bit 기능",
    description: "표와 수식, 컬렉션, 문단 단위 병합, 페이지 공유, Typst 프린트, 명령줄 및 MCP 서버.",
    h1: "기능",
    editor: {
      h: "표, 수식, 링크도 Markdown으로.",
      p: "줄 맨 앞에 <kbd>/</kbd>를 입력하면 표, 수식, 이미지를 넣을 수 있습니다. <code>[[</code>를 입력하면 다른 페이지로 링크할 수 있습니다.",
      alt: "Mac용 bit에 열린 ‘Tables and math’ 페이지. 표와 조판된 수식이 표시됨.",
    },
    collections: {
      h: "모든 행이 페이지인 표.",
      p: "페이지에 상태, 날짜, 태그를 추가하고 표, 목록, 갤러리, 캘린더로 볼 수 있습니다.",
      alt: "Mac용 bit에 열린 ‘Winter reading’ 페이지. 본문 안에 Reading log 컬렉션이 갤러리로 표시됨.",
    },
    merge: {
      h: "두 기기에서 같은 메모를, 오프라인으로.",
      p: "변경 내용은 문단 단위로 병합되고, 필드에는 가장 나중에 바꾼 값이 남습니다. 두 기기에서 같은 문단을 고쳤다면 나중에 고친 내용이 남고, 다른 쪽은 이전 버전으로 보관됩니다.",
      fig: { mac: "Mac, 오프라인", phone: "iPhone, 오프라인", after: "동기화 후", replay: "다시 보기", title: "교토", field: "상태", s1: "계획 중", s2: "예약 완료", t1: "9:41", t2: "9:47", l2: "레일 패스. 공항에서 구입", l2b: "레일 패스. 파란 파일에 보관", l3: "첫날. 철학의 길", l3b: "첫날. 9시에 철학의 길" },
    },
    share: {
      h: "링크로 페이지 공유.",
      p: "‘Snapshot’은 현재 상태를 그대로 유지하고, ‘Live’는 편집 내용을 따라갑니다. 공유를 끄면 링크가 작동하지 않습니다.",
      alt: "브라우저 윈도우에 표시된 공유 페이지 ‘한국어로 쓰기’. 흰 바탕에 제목, 문단, 할 일이 있음.",
      caption: "직접 운영하는 서버 필요.",
    },
    print: {
      h: "Typst로 프린트.",
      p: "<kbd>⌘P</kbd>를 누르면 앱에 내장된 Typst가 페이지를 조판합니다.",
      alt: "Report 템플릿으로 프린트한 한국어 보고서의 윗부분. 번호가 붙은 절과 표가 있음.",
      caption: "Report 템플릿. Simple, Speech, Letter, Handout도 있음.",
    },
    agents: {
      h: "명령줄 및 MCP 서버.",
      p: "스크립트와 코딩 에이전트가 11가지 도구로 메모를 검색하고, 읽고, 쓸 수 있습니다. 에이전트마다 토큰을 따로 발급하며, 읽기 전용 또는 읽기 및 쓰기 권한을 지정합니다.",
      importP: "<code>bit import</code>는 Obsidian 보관함이나 Notion 내보내기 파일을 가져옵니다. <code>bit export</code>는 Markdown 파일로 내보냅니다.",
      term: [["$", "bit search \"텃밭 #식물\" --text"], ["$", "bit append_daily \"- [ ] 민아에게 전화\""], ["$", "bit import ~/Vault --dry-run"], ["$", "bit mcp"]],
    },
  },

  download: {
    title: "bit 다운로드",
    description: "Mac용 bit을 다운로드하거나, SideStore 또는 Xcode로 iPhone에 설치하거나, 소스에서 직접 빌드하는 방법.",
    h1: "bit 다운로드",
    lead: "무료입니다. 공증을 받지 않았고 App Store에도 없어서 설치에 몇 단계가 더 필요합니다.",
    toc: ["Mac", "iPhone", "소스에서 빌드하기"],
    mac: {
      h: "Mac",
      button: "Mac용 bit 1.0 다운로드",
      meta: "bit-1.0.dmg, 18MB. macOS 27 이상 필요.",
      p: "bit을 처음 열면 macOS가 차단합니다. 한 번만 허용하면 됩니다.",
      steps: [
        ["bit을 설치합니다.", "디스크 이미지에서 bit을 응용 프로그램 폴더로 드래그합니다."],
        ["bit을 엽니다.", "앱을 확인할 수 없다는 메시지가 나타납니다. <b>완료</b>를 클릭합니다."],
        ["bit을 허용합니다.", "Apple 메뉴 &gt; 시스템 설정을 선택하고 ‘개인정보 보호 및 보안’을 클릭한 다음, bit 옆의 <b>그래도 열기</b>를 클릭합니다."],
        ["bit을 다시 엽니다.", ""],
      ],
      whyH: "경고가 표시되는 이유",
      why: "공증을 받으려면 연 99달러인 Apple Developer Program에 가입해야 합니다. 대신 모든 릴리스를 같은 인증서로 서명하므로, macOS는 업데이트를 같은 앱으로 인식합니다.",
      updH: "업데이트",
      upd: "업데이트는 Sparkle이 설치하며, 설치 전에 다운로드한 파일의 서명을 확인합니다.",
    },
    phone: {
      h: "iPhone",
      note: "<b>직접 서명한 앱은 7일 동안 실행됩니다.</b> 그 후에는 다시 서명해야 합니다. 메모는 iPhone에 그대로 남습니다.",
      sideH: "SideStore로 설치하기",
      sideP: "SideStore가 내 Apple 계정으로 bit에 서명하고 백그라운드에서 갱신합니다.",
      sideSteps: [
        ["SideStore를 설치합니다.", "<a class=\"link ext\" href=\"https://sidestore.io\">sidestore.io</a>의 안내를 따릅니다. 처음 한 번은 컴퓨터가 필요합니다."],
        ["bit 소스를 추가합니다.", "Sources에서 +를 탭한 다음 이 주소를 붙여넣습니다."],
        ["bit을 설치합니다.", "Browse에서 bit을 찾은 다음 <b>Free</b>를 탭합니다."],
      ],
      source: "https://bit.injoon5.com/sidestore.json",
      sideLimit: "무료 Apple 계정으로는 직접 서명한 앱을 기기당 3개까지 설치할 수 있으며, SideStore도 여기에 포함됩니다.",
      ipa: "다른 서명 도구를 위해 릴리스마다 서명되지 않은 <a class=\"link\" href=\"https://github.com/injoon5/bit/releases/latest\">bit.ipa</a>도 제공합니다.",
      xcodeH: "Xcode로 설치하기",
      xcodeP: "소스에서 빌드해 iPhone에서 실행합니다. 7일마다 Xcode에서 다시 실행해야 합니다.",
    },
    source: {
      h: "소스에서 빌드하기",
      p: "Xcode 27, <a class=\"link ext\" href=\"https://github.com/yonaskolb/XcodeGen\">XcodeGen</a>, 그리고 Typst를 빌드할 Rust 툴체인이 필요합니다.",
      code: ["git clone https://github.com/injoon5/bit.git", "cd bit", "tools/bootstrap.sh   # Typst를 빌드하고 bit.xcodeproj를 생성", "open bit.xcodeproj"],
      p2: "기기에서 실행하려면 <code>Config/Local.xcconfig</code>에 팀과 번들 ID 접두사를 설정합니다.",
      code2: ["DEVELOPMENT_TEAM = ABCDE12345", "BUNDLE_ID_PREFIX = com.example"],
    },
  },

  selfhost: {
    title: "bit 서버 직접 운영하기",
    description: "bit 동기화 서버를 내 Cloudflare 계정에 배포하고, 설정 코드로 기기를 연결하고, 업데이트하는 방법.",
    h1: "bit 서버 직접 운영하기",
    lead: "작은 Cloudflare Worker입니다. 어디서나 기기를 동기화하고, 공유한 페이지를 제공하고, 에이전트의 요청을 처리합니다. 무료 요금제로 충분합니다.",
    toc: ["배포하기", "첫 기기 연결하기", "기기 추가하기", "무료 요금제 한도", "서버 업데이트하기", "Cloudflare 없이 운영하기"],
    deploy: {
      h: "배포하기",
      p: "Cloudflare 계정과 GitHub 계정이 필요합니다. 둘 다 무료입니다. Cloudflare는 R2를 켜기 전에 결제 카드를 요구하지만, 무료 한도 안에서는 요금을 청구하지 않습니다.",
      alt: "Cloudflare에 배포",
      p2: "버튼을 클릭하면 <code>Server</code> 폴더가 내 GitHub 계정으로 복사되고 다음 항목이 생성됩니다.",
      li: ["<code>bit-server</code>라는 이름의 Worker. 주소는 <code>bit-server.you.workers.dev</code>와 같은 형식입니다.", "SQLite 데이터베이스가 포함된 Durable Object. 내 보관함입니다.", "<code>bit-blobs</code>라는 이름의 R2 버킷. 파일, 공유한 페이지, 백업을 저장합니다."],
    },
    connect: {
      h: "첫 기기 연결하기",
      steps: [
        ["브라우저에서 서버 주소를 엽니다.", "<b>설정 코드</b>가 한 번만 표시됩니다. 복사해 둡니다."],
        ["bit에서 Settings &gt; Sync를 선택한 다음 ‘Self-hosted’를 선택합니다.", "주소와 코드를 입력합니다. 코드는 한 번만 사용할 수 있습니다."],
        ["복구 코드를 보관합니다.", "bit이 한 번만 표시합니다. 모든 기기를 잃어버렸을 때 다시 접속할 수 있는 유일한 방법입니다."],
      ],
      p: "해당 기기에 있던 메모는 새 보관함에 업로드됩니다.",
    },
    pair: {
      h: "기기 추가하기",
      p: "연결된 기기에서 Settings &gt; Sync &gt; Add Device를 선택한 다음, 표시된 QR 코드를 새 기기로 스캔합니다. 기기마다 토큰이 따로 발급되며 언제든지 제거할 수 있습니다.",
    },
    limits: {
      h: "무료 요금제 한도",
      p: "한도는 매일 00:00 UTC(한국 시간 오전 9시)에 초기화됩니다. 한도를 넘으면 초기화될 때까지 요청이 실패하며, 이후 동기화가 이어집니다.",
      head: ["", "무료 요금제", "용도"],
      rows: [["Worker 요청", "하루 100,000회", "동기화, 공유한 페이지 조회, 에이전트 호출"], ["Durable Object 요청", "하루 100,000회", "동기화 및 에이전트 호출"], ["기록되는 행", "하루 100,000행", "편집할 때마다 몇 행"], ["보관함 데이터베이스", "1GB", "메모 및 변경 기록"], ["R2 저장 공간", "10GB", "파일, 공유한 페이지, 백업"]],
      p2: "한 사람의 메모는 이 한도에 한참 못 미칩니다. 1GB 데이터베이스만 확인하면 되며, 크기는 Settings &gt; Sync에 표시됩니다.",
      backH: "백업",
      back: "서버가 하루에 한 번 보관함을 압축해 R2에 저장하고, 최근 30개를 보관합니다.",
    },
    update: {
      h: "서버 업데이트하기",
      p: "GitHub에서 업데이트합니다.",
      steps: [["GitHub에서 내 저장소를 엽니다.", "배포 버튼이 생성한 저장소입니다."], ["<b>Sync fork</b>를 클릭한 다음 <b>Update branch</b>를 클릭합니다.", "Cloudflare가 자동으로 다시 배포합니다."]],
      verH: "프로토콜 버전",
      ver: "서버가 앱보다 너무 오래되면 bit이 동기화를 중단하고 Settings &gt; Sync에 알립니다. 편집한 내용은 업데이트할 때까지 각 기기에 보관됩니다.",
      domH: "내 도메인 사용하기",
      dom: "Cloudflare 대시보드에서 Worker에 사용자 설정 도메인을 추가한 다음, 각 기기의 Settings &gt; Sync에서 주소를 변경합니다.",
    },
    standalone: {
      h: "Cloudflare 없이 운영하기",
      p: "같은 서버를 Docker 이미지로 VPS, NAS 또는 집에 있는 Mac에서 실행할 수 있습니다.",
      code: ["docker run -d --name bit -p 8787:8787 \\", "  -v bit-data:/data ghcr.io/injoon5/bit-server"],
      li: ["iPhone이 네트워크 밖에서 서버에 연결하려면 HTTPS가 필요합니다. 서버 앞에 Caddy를 두거나 <code>tailscale serve</code>를 사용합니다.", "공유한 페이지는 서버에 연결할 수 있는 곳에서만 볼 수 있습니다.", "데이터 폴더를 백업합니다. 데이터베이스와 파일이 모두 들어 있습니다."],
    },
  },

  privacy: {
    title: "개인정보 보호",
    description: "bit이 무엇을 어디에 저장하는지, 누가 읽을 수 있는지, 어떻게 삭제하는지 설명합니다.",
    h1: "개인정보 보호",
    lead: "bit이 운영하는 서비스는 없습니다. 메모는 내 기기에 저장되며, 원하는 경우 내 Cloudflare 계정의 서버에도 저장됩니다. 저는 메모를 받지 않습니다.",
    toc: ["저장 항목 및 위치", "메모를 읽을 수 있는 사람", "앱이 연결하는 곳", "데이터 삭제하기", "이 웹사이트"],
    stored: {
      h: "저장 항목 및 위치",
      head: ["항목", "위치", "보관 기간"],
      rows: [
        ["메모, 속성, 첨부 파일", "각 기기", "삭제할 때까지"],
        ["삭제한 페이지", "각 기기의 휴지통", "30일"],
        ["같은 메모 및 첨부 파일", "서버를 운영하는 경우에만. Worker의 데이터베이스 및 R2 버킷", "보관함을 삭제할 때까지"],
        ["보관함 백업", "서버를 운영하는 경우에만. R2 버킷", "각각 30일"],
        ["공유한 페이지", "서버를 운영하는 경우에만. R2 버킷에 저장되며 링크로 공개됨", "공유를 끌 때까지"],
        ["기기 및 에이전트 토큰, 설정 코드, 복구 코드", "서버에는 해시만 저장됨", "제거할 때까지"],
      ],
      p: "‘Local only’ 모드에서는 서버에 아무것도 저장되지 않습니다. 기기끼리 직접 연결되며, 연결할 때 사용한 QR 코드의 키로 암호화됩니다.",
    },
    read: {
      h: "메모를 읽을 수 있는 사람",
      li: ["<b>본인.</b> 내 기기에서 읽을 수 있습니다.", "<b>내 Cloudflare 계정에 접근할 수 있는 사람.</b> 서버를 운영하는 경우에 해당합니다. 서버에는 메모가 암호화되지 않은 채 저장됩니다.", "<b>Cloudflare.</b> 서버 장비를 운영하는 회사이므로 기술적으로 가능합니다.", "<b>링크를 가진 사람.</b> 공유한 페이지만 볼 수 있습니다.", "<b>토큰을 발급받은 에이전트.</b> 해당 토큰의 권한 안에서만 접근합니다."],
      p: "종단간 암호화는 아직 지원하지 않습니다. 메모를 다른 사람의 컴퓨터에 저장하고 싶지 않다면 ‘Local only’ 모드를 사용하면 됩니다.",
    },
    contact: {
      h: "앱이 연결하는 곳",
      li: ["직접 운영하는 서버. 설정한 경우에만 연결합니다.", "가까이 있는 내 다른 기기.", "GitHub. Mac용 bit이 업데이트를 확인할 때 연결합니다."],
      p: "분석 도구, 오류 보고, 광고는 없습니다.",
    },
    del: {
      h: "데이터 삭제하기",
      li: ["<b>페이지.</b> 휴지통으로 이동하며 30일 후 모든 기기와 서버에서 완전히 삭제됩니다.", "<b>기기.</b> Settings &gt; Sync &gt; Devices를 선택한 다음 Remove를 클릭합니다. 해당 토큰은 즉시 사용할 수 없게 됩니다.", "<b>보관함.</b> Cloudflare 대시보드에서 <code>bit-server</code> Worker와 <code>bit-blobs</code> 버킷을 삭제합니다. 기기에 있는 메모는 그대로 남습니다.", "<b>기기의 모든 데이터.</b> 앱을 삭제합니다."],
    },
    web: {
      h: "이 웹사이트",
      p: "쿠키, 분석 도구, 타사 스크립트는 없습니다. Cloudflare가 사이트를 제공하며 일반적인 요청 기록을 보관합니다. 다운로드 파일은 GitHub Releases에서 제공됩니다.",
    },
    updated: "2026년 12월 7일 업데이트.",
  },

  changelog: {
    title: "변경 내역",
    description: "bit 릴리스별 변경 내용.",
    h1: "변경 내역",
    get: "Mac용 bit 1.0.2 다운로드", notes: "GitHub에서 릴리스 보기", howUpdate: "업데이트 방법",
    releases: [
      { v: "1.0.2", date: "2026-12-07", human: "2026년 12월 7일", sections: [
        ["새로운 기능", ["Finder에서 Markdown 파일을 bit으로 열고 그 자리에서 편집할 수 있습니다.", "<code>bit export</code>가 페이지 하나 또는 전체를 Markdown 파일 zip으로 내보냅니다."]],
        ["수정 사항", ["표 셀의 가장자리에서 왼쪽 또는 오른쪽 화살표 키를 누르면 옆 셀로 이동합니다.", "표의 어느 곳을 오른쪽 클릭해도 표 메뉴가 열립니다.", "한국어 맞춤법 검사가 ‘할수록’을 띄어쓰기 오류로 표시하지 않습니다."]],
      ] },
      { v: "1.0.1", date: "2026-11-24", human: "2026년 11월 24일", needs: "서버 프로토콜 2 필요. 서버를 운영 중이라면 포크를 동기화해야 합니다.", sections: [
        ["변경 사항", ["Settings &gt; Sync에 보관함 크기가 표시되며, 1GB 한도에 가까워지면 알려줍니다."]],
        ["수정 사항", ["Local only. 한 Wi&#8209;Fi 네트워크에서 연결한 기기들이 다른 네트워크에서도 서로를 찾습니다.", "iPhone에서 긴 표의 마지막 행이 키보드에 가려지지 않습니다."]],
        ["서버", ["프로토콜 버전 2. 이전 버전의 앱에는 업데이트하라고 알립니다."]],
      ] },
      { v: "1.0", date: "2026-11-10", human: "2026년 11월 10일", sections: [
        ["새로운 기능", ["첫 공개 릴리스. Mac용 bit, SideStore로 설치하는 iPhone용 bit, 직접 운영하는 서버."]],
      ] },
    ],
  },

  lost: {
    title: "페이지를 찾을 수 없음",
    h1: "페이지를 찾을 수 없습니다.",
    home: "홈으로 이동", download: "bit 다운로드",
  },

  og: { features: "표, 수식, 링크도 Markdown으로.", home: "Mac과 iPhone을 위한<br>Markdown 메모.", download: "bit 다운로드", selfhost: "bit 서버 직접 운영하기", privacy: "개인정보 보호", changelog: "변경 내역" },
};
