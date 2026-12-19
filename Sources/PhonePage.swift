// The phone page: its markup, look and script, served by Phone.swift. Front end only, so
// Point may change this file itself when asked (SelfEdit.allowed).

enum PhonePage {
    static let html = #"""
    <!DOCTYPE html>
    <html lang="en"><head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <meta name="apple-mobile-web-app-title" content="Point">
    <meta name="theme-color" content="#0e2a47" media="(prefers-color-scheme: dark)">
    <meta name="theme-color" content="#f7fafc" media="(prefers-color-scheme: light)">
    <title>Point</title>
    <link rel="apple-touch-icon" href="apple-touch-icon.png">
    <link rel="icon" href="apple-touch-icon.png">
    <style>
    /* Ice tangerine, as the Mac window: night when the phone is dark, day when it is light.
       --accent is the main colour (links, what needs attention); --spark, the tangerine, only underlines
       the tab in front and marks a chat waiting on you. Corners 7 (--r) everywhere. */
    @font-face { font-family: "Hanken Grotesk"; src: url(fonts/HankenGrotesk.ttf) format("truetype"); font-weight: 100 900; font-display: swap; }
    @font-face { font-family: "Newsreader"; src: url(fonts/Newsreader.ttf) format("truetype"); font-weight: 200 800; font-display: swap; }
    :root { color-scheme: dark; --ground: #0e2a47; --ink: #f2f8fd; --soft: rgba(242,248,253,.62); --faint: rgba(242,248,253,.4);
      --fill: rgba(191,227,250,.07); --line: rgba(191,227,250,.14); --lift: rgba(191,227,250,.13);
      --primary: #bfe3fa; --on-primary: #0e2a47; --accent: #bfe3fa; --spark: #ff8a3d; --spark-wash: rgba(191,227,250,.13); --r: 7px;
      --bar: rgba(14,42,71,.92); --code: rgba(0,0,0,.25); --sans: "Hanken Grotesk", -apple-system, system-ui, sans-serif;
      --title: "Newsreader", "Iowan Old Style", Georgia, serif; }
    @media (prefers-color-scheme: light) {
      :root { color-scheme: light; --ground: #f7fafc; --ink: #0e2a47; --soft: rgba(14,42,71,.66); --faint: rgba(14,42,71,.42);
        --fill: rgba(14,42,71,.045); --line: rgba(14,42,71,.12); --lift: rgba(14,42,71,.09);
        --primary: #0e2a47; --on-primary: #f7fafc; --accent: #0e2a47; --spark-wash: rgba(14,42,71,.09); --bar: rgba(247,250,252,.92); --code: rgba(14,42,71,.06); }
    }
    * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
    html, body { margin: 0; background: var(--ground); color: var(--ink);
      font: 17px/1.45 var(--sans); overscroll-behavior-x: none; }
    /* --nav: the tab bar's height above the home indicator, 0 while typing (the bar steps aside for the keyboard). */
    :root { --nav: 56px; }
    html.typing, html.notabs { --nav: 0px; }
    main { padding: calc(env(safe-area-inset-top) + 16px) 20px calc(env(safe-area-inset-bottom) + var(--nav) + 96px); max-width: 640px; margin: 0 auto; }
    header { display: flex; align-items: center; justify-content: space-between; gap: 8px; margin-bottom: 8px; }
    h1 { font-family: var(--title); font-size: 28px; font-weight: 300; line-height: 1.2; margin: 0; }
    .toggle { background: var(--fill); color: var(--soft); border: 0; border-radius: var(--r); padding: 4px 10px; min-height: 36px; font: inherit; font-size: 13px; font-weight: 500; white-space: nowrap; }
    header .buttons { display: flex; gap: 6px; flex-wrap: nowrap; }
    .dot { display: inline-block; width: 10px; height: 10px; border-radius: 50%; border: 2px solid var(--soft); margin-right: 8px; }
    h2 { font-size: 12px; font-weight: 500; letter-spacing: .09em; text-transform: uppercase; color: var(--faint); margin: 24px 0 8px; }
    ul { list-style: none; margin: 0; padding: 0; }
    li { display: flex; align-items: flex-start; gap: 12px; padding: 8px 0; min-height: 44px; border-bottom: 1px solid var(--line); }
    .box { flex: none; width: 24px; height: 24px; margin-top: 1px; border-radius: 5px; border: 2px solid var(--soft); background: none; padding: 0; }
    li.done .box { background: var(--primary); border-color: transparent; }
    li.done .box::after { content: "✓"; color: var(--on-primary); font-size: 14px; font-weight: 600; display: block; line-height: 20px; }
    li.dropped .box { border-style: dashed; border-color: var(--faint); }
    .text { flex: 1; min-width: 0; word-wrap: break-word; padding-top: 1px; }
    li.done .text, li.dropped .text { color: var(--faint); text-decoration: line-through; }
    .text input { width: 100%; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: var(--r); padding: 4px 8px; outline: none; }
    .empty { color: var(--soft); margin-top: 32px; }
    .go { flex: none; width: 44px; height: 44px; margin: -8px 0; border-radius: 50%; border: 0; background: var(--fill); color: var(--soft); font-size: 12px; padding: 0 0 0 2px; }
    #now { background: var(--fill); border-radius: var(--r); padding: 16px; margin: 12px 0 4px; }
    #now .kind { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--soft); }
    #now .task { font-family: var(--title); font-size: 20px; font-weight: 300; line-height: 1.2; margin-top: 8px; word-wrap: break-word; }
    #now .mission { font-size: 14px; color: var(--soft); margin-top: 4px; }
    #now .clock { font-family: var(--title); font-size: 44px; font-weight: 300; font-variant-numeric: tabular-nums; line-height: 1.15; margin-top: 8px; }
    #now .row { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; align-items: center; }
    #now .row span { font-size: 14px; color: var(--soft); margin-right: 4px; }
    .pill { background: var(--lift); color: var(--ink); border: 0; border-radius: var(--r); padding: 8px 16px; min-height: 44px; font: inherit; font-size: 17px; font-weight: 500; }
    .pill.strong { background: var(--primary); color: var(--on-primary); }
    .pill.small { padding: 8px 12px; font-size: 14px; }
    .bar { display: flex; gap: 8px; align-items: center; margin-bottom: 12px; }
    .bar select { flex: 1; min-width: 0; font: inherit; font-weight: 500; color: var(--ink); background: var(--fill); border: 0; border-radius: var(--r); padding: 8px 12px; min-height: 44px; -webkit-appearance: none; appearance: none; }
    .sub { color: var(--soft); font-size: 14px; margin-bottom: 8px; }
    .verse { padding: 12px 0; border-bottom: 1px solid var(--line); }
    .verse .n { font-size: 12px; font-weight: 600; color: var(--accent); margin-right: 8px; }
    .verse .n.noted::after { content: " ✎"; }
    .verse .sa { white-space: pre-line; font-size: 20px; margin: 12px 0 8px; }
    .verse .tr { white-space: pre-line; font-style: italic; color: var(--soft); font-size: 17px; margin-bottom: 12px; }
    .verse .com { background: var(--fill); border-radius: var(--r); padding: 12px; margin: 12px 0; font-size: 17px; white-space: pre-wrap; }
    .verse textarea { width: 100%; min-height: 84px; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: var(--r); padding: 12px; outline: none; margin-top: 8px; resize: vertical; }
    .q { background: var(--fill); border-radius: var(--r); padding: 8px 12px; margin: 24px 0 16px auto; width: fit-content; max-width: 88%; word-wrap: break-word; }
    .a { white-space: pre-wrap; word-wrap: break-word; }
    .a a { color: var(--accent); }
    .a code { background: var(--fill); border-radius: 4px; padding: 0 4px; font-size: 14px; }
    .working { color: var(--soft); font-size: 17px; }
    .chatrow { padding: 12px 0; border-bottom: 1px solid var(--line); }
    .chatrow b { font-weight: 500; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
    .chatrow span { color: var(--soft); font-size: 14px; }
    form.add { position: fixed; left: 0; right: 0; bottom: calc(var(--nav) + env(safe-area-inset-bottom)); padding: 12px 16px 12px; z-index: 9;
      background: var(--bar); -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px); }
    form.add input { width: 100%; max-width: 640px; display: block; margin: 0 auto; font: inherit; color: var(--ink); background: var(--fill);
      border: 0; border-radius: var(--r); padding: 12px 16px; min-height: 44px; outline: none; }
    form.add input::placeholder { color: var(--soft); }
    #note { position: fixed; left: 50%; transform: translateX(-50%); bottom: calc(env(safe-area-inset-bottom) + var(--nav) + 74px); background: rgba(0,0,0,.75); z-index: 40;
      color: #fff; padding: 8px 16px; border-radius: var(--r); font-size: 14px; opacity: 0; transition: opacity .2s; pointer-events: none; white-space: nowrap; }
    #note.on { opacity: 1; }
    /* A tap shows at once; the 24px tick circle answers to a 44px area. */
    button { transition: opacity .1s, transform .1s; }
    button:active { opacity: .6; transform: scale(.97); }
    button:disabled { opacity: .5; }
    .box { position: relative; }
    .box::before { content: ""; position: absolute; inset: -12px; }
    :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
    /* The Geeta: one verse, English in the title face; the Sanskrit and transliteration on a tap. */
    .gbar { display: flex; gap: 8px; align-items: center; margin: 4px 0 20px; }
    .gkey { color: var(--accent); font-weight: 600; font-size: 20px; font-variant-numeric: tabular-nums; }
    .gch { flex: 1; min-width: 0; color: var(--soft); font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .gverse { cursor: pointer; }
    .gverse .gen { font-family: var(--title); font-size: 26px; font-weight: 300; line-height: 1.35; }
    .gverse .sa, .gverse .tr { display: none; white-space: pre-line; border-left: 2px solid var(--accent); padding-left: 12px; }
    .gverse .sa { font-size: 19px; margin-top: 20px; }
    .gverse .tr { font-family: var(--title); font-style: italic; color: var(--soft); font-size: 16px; margin-top: 8px; }
    .gverse.more .sa, .gverse.more .tr { display: block; }
    @media (hover: hover) { .gverse:hover .sa, .gverse:hover .tr { display: block; } }
    .ghint { color: var(--faint); font-size: 12px; margin: 12px 0 0; }
    .gverse.more + .ghint { visibility: hidden; }
    .gcom { color: var(--soft); font-size: 17px; line-height: 1.55; border-top: 1px solid var(--line); padding-top: 16px; margin: 24px 0 16px; }
    #vGita .working { border-top: 1px solid var(--line); padding-top: 16px; margin: 24px 0 16px; }
    #vGita textarea { width: 100%; min-height: 84px; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: var(--r); padding: 12px; outline: none; resize: vertical; }
    /* Journal: an Obsidian-like editor that saves into the vault's daily note. */
    /* Journal, laid out like Apple Notes: text straight on the page, a slim row on top, the
       formatting strip only while typing, sitting on the keyboard. */
    html[data-tab="journal"] main { padding-bottom: calc(env(safe-area-inset-bottom) + var(--nav) + 12px); }
    .jhead { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 40px; }
    #jInfo { color: var(--soft); font-size: 14px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .jbtns { display: flex; align-items: center; flex: none; margin-right: -8px; }
    .jbtns button { height: 40px; min-width: 40px; padding: 0 8px; border: 0; background: none; color: var(--accent);
      font: inherit; font-size: 16px; font-weight: 600; display: inline-flex; align-items: center; justify-content: center; }
    .jbtns svg { width: 22px; height: 22px; }
    #jAa { font-size: 17px; letter-spacing: -.02em; opacity: .75; }
    #jAa.on { opacity: 1; }
    #jText { display: block; width: 100%; margin: 4px 0 0; padding: 0; font: inherit; font-size: 17px; line-height: 1.5; color: var(--ink);
      background: none; border: 0; border-radius: 0; outline: none; resize: none; overflow: hidden; caret-color: var(--accent); }
    #jText::placeholder { color: var(--soft); }
    #jText[hidden], #jSuggest[hidden], #jDock[hidden], #jSheet[hidden], .jtools[hidden] { display: none; }
    #jPreview { margin-top: 4px; }
    #jDock { position: fixed; left: 0; right: 0; top: 0; z-index: 20; padding-bottom: 6px; background: var(--bar);
      -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px); border-top: 1px solid var(--line); }
    .jtools { display: flex; align-items: center; overflow-x: auto; -webkit-overflow-scrolling: touch; scrollbar-width: none; margin: 0 -16px; padding: 0 8px; height: 44px;
      border-bottom: 1px solid var(--line); }
    .jtools::-webkit-scrollbar { display: none; }
    .jtools button { flex: none; min-width: 40px; height: 40px; padding: 0 8px; border: 0; background: none; color: var(--ink);
      font: inherit; font-size: 17px; font-weight: 600; }
    .jtools button.wide { font-size: 14px; }
    .jtools .sep { flex: none; width: 1px; height: 20px; background: var(--faint); margin: 0 4px; }
    #jSuggest { display: flex; gap: 8px; overflow-x: auto; scrollbar-width: none; padding: 8px 12px 0; }
    #jSuggest::-webkit-scrollbar { display: none; }
    #jSuggest button { flex: none; min-height: 36px; max-width: 70vw; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; border: 0;
      border-radius: var(--r); padding: 0 12px; background: var(--spark-wash); color: var(--accent); font: inherit; font-size: 14px; font-weight: 500; }
    #jSheet { position: fixed; inset: 0; z-index: 30; background: var(--ground); overflow-y: auto; -webkit-overflow-scrolling: touch;
      padding: calc(env(safe-area-inset-top) + 8px) 20px calc(env(safe-area-inset-bottom) + 24px); }
    #jSheet .in { max-width: 640px; margin: 0 auto; }
    .jday { display: flex; align-items: center; gap: 4px; min-height: 44px; }
    .jday b { flex: 1; font-size: 17px; text-align: center; }
    .jday button { height: 44px; min-width: 40px; border: 0; background: none; color: var(--accent); font: inherit; font-size: 22px; font-weight: 600; padding: 0 8px; }
    .jday button:disabled { color: var(--faint); }
    .jday .close { font-size: 16px; }
    #jFile { display: block; text-align: center; color: var(--soft); font-size: 12px; margin-bottom: 4px; }
    .md { line-height: 1.5; word-wrap: break-word; }
    .md h1, .md h2, .md h3, .md h4, .md h5, .md h6 { font-weight: 600; line-height: 1.2; margin: 24px 0 8px; letter-spacing: 0; text-transform: none; color: var(--ink); }
    .md h1 { font-family: var(--title); font-weight: 300; font-size: 28px; } .md h2 { font-size: 20px; } .md h3, .md h4, .md h5, .md h6 { font-size: 17px; }
    .md p { margin: 8px 0; }
    .md ul, .md ol { margin: 8px 0; padding-left: 24px; }
    .md ul { list-style: disc; } .md ol { list-style: decimal; }
    .md li { display: list-item; padding: 4px 0; border: 0; min-height: 0; }
    .md li.task { list-style: none; margin-left: -24px; }
    .md li.task.done { color: var(--soft); text-decoration: line-through; }
    .md blockquote { margin: 8px 0; padding: 4px 12px; border-left: 3px solid var(--accent); color: var(--soft); }
    .md code { background: var(--fill); border-radius: 4px; padding: 0 4px; font: 14px ui-monospace, Menlo, monospace; }
    .md pre { background: var(--code); border-radius: var(--r); padding: 12px; overflow-x: auto; }
    .md pre code { background: none; padding: 0; }
    .md mark { background: var(--lift); color: inherit; border-radius: 4px; padding: 0 4px; }
    .md a { color: var(--accent); }
    .md .wl, .md .tag { color: var(--accent); background: var(--spark-wash); border-radius: 4px; padding: 0 8px; }
    .md hr { border: 0; border-top: 1px solid var(--line); margin: 16px 0; }
    /* Tabs: a bar along the bottom, under the thumb, an icon over each word. The bar is a carousel
       of up to three groups (the rest, then Today Journal Geeta, then Projects Captures) that snaps
       group by group as you swipe it sideways: a swipe moves only the icons, a tap opens a page.
       A tab's own views (Today and Week, Journal and Meetings) are a second row at the top. */
    #tabs[hidden], #subtabs[hidden], #tabDots[hidden] { display: none; }
    #tabs { position: fixed; left: 0; right: 0; bottom: 0; z-index: 10; display: flex; gap: 0; margin: 0;
      padding: 0 0 env(safe-area-inset-bottom); background: var(--bar);
      overflow-x: auto; overflow-y: hidden; scroll-snap-type: x mandatory; overscroll-behavior-x: contain;
      -webkit-overflow-scrolling: touch; scrollbar-width: none; touch-action: pan-x;
      -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px); border-top: 1px solid var(--line); }
    #tabs::-webkit-scrollbar { display: none; }
    #tabs .grp { flex: 0 0 100%; box-sizing: border-box; display: flex; justify-content: center;
      padding: 0 max(4px, env(safe-area-inset-left)); scroll-snap-align: start; scroll-snap-stop: always; }
    /* Which group is showing: a dot for each, along the bar's top edge. */
    #tabDots { position: fixed; left: 0; right: 0; bottom: calc(env(safe-area-inset-bottom) + var(--nav) - 7px); z-index: 11;
      display: flex; justify-content: center; gap: 5px; pointer-events: none; }
    #tabDots i { width: 4px; height: 4px; border-radius: 2px; background: var(--line); }
    #tabDots i.on { background: var(--soft); }
    html.typing #tabs, html.typing #tabDots { display: none; }
    /* Settings: the bar's tabs in their groups, each with up and down. */
    .navrow { align-items: center; }
    .navrow svg { width: 22px; height: 22px; flex: none; fill: none; stroke: currentColor; stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round; color: var(--soft); }
    .navrow .text { flex: 1; min-width: 0; }
    .navrow .pill.small { min-width: 44px; padding: 8px 0; }
    .navempty { color: var(--faint); font-size: 15px; padding: 8px 0; min-height: 0; }
    #tabs button { flex: 1 1 0; max-width: 96px; min-width: 0; height: var(--nav); padding: 6px 0 4px; background: none; border: 0; border-radius: 0;
      display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 3px;
      color: var(--soft); font: inherit; font-size: 11px; font-weight: 500; letter-spacing: .01em; }
    #tabs button svg { width: 24px; height: 24px; fill: none; stroke: currentColor; stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round; }
    #tabs button span { max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    #tabs button.on { background: none; color: var(--ink); font-weight: 600; }
    #tabs button.on span { box-shadow: 0 1.5px 0 var(--spark); }
    #tabs button.on svg { stroke-width: 2; }
    #tabs button:active { transform: none; }
    #subtabs { display: flex; gap: 20px; margin: -4px 0 12px; }
    #subtabs button { background: none; border: 0; padding: 4px 0; min-height: 36px; font: inherit; font-size: 15px; font-weight: 500;
      color: var(--soft); border-bottom: 2px solid transparent; border-radius: 0; }
    #subtabs button.on { color: var(--ink); border-bottom-color: var(--spark); }
    .back { background: none; border: 0; color: var(--accent); font: inherit; font-weight: 600; min-height: 44px; padding: 0; }
    /* Today's coach: Next's first move, and the to-do that has sat longest. */
    #now .first { font-size: 15px; color: var(--soft); margin-top: 8px; }
    #now .first b { color: var(--ink); font-weight: 600; }
    #now .stale { border-top: 1px solid var(--line); margin-top: 16px; padding-top: 12px; }
    #now .stale .task { font-family: var(--sans); font-size: 17px; font-weight: 500; }
    #now .why { font-size: 14px; color: var(--soft); margin-top: 4px; }
    /* Projects: a card per project; red stopped, yellow working, green for your review. */
    .plabel { font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--soft); }
    .pnow { font-family: var(--title); font-size: 24px; font-weight: 300; line-height: 1.2; margin: 4px 0 12px; }
    .legend { display: flex; flex-wrap: wrap; gap: 4px 16px; font-size: 14px; color: var(--soft); }
    .legend .zero { opacity: .55; }
    .sdot { display: inline-block; flex: none; width: 9px; height: 9px; border-radius: 50%; margin-right: 6px; }
    .pcard { background: var(--fill); border-radius: var(--r); padding: 12px 4px; margin: 16px 0; }
    .ph { padding: 0 12px 4px; }
    .ph b { font-weight: 600; margin-right: 8px; }
    .ph span { font-size: 14px; color: var(--soft); }
    .prow { display: flex; gap: 6px; align-items: flex-start; padding: 8px 12px; border-radius: var(--r); }
    .prow .sdot { margin-top: 8px; }
    .prow .pt { flex: 1; min-width: 0; }
    .prow .pt b { font-weight: 400; display: block; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .prow .pt small { display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; font-size: 14px; color: var(--soft); }
    .prow .pt small.red { color: #ff6b6b; }
    .prow .pa { flex: none; text-align: right; font-size: 12px; color: var(--soft); line-height: 1.6; margin-left: 6px; }
    .prow.open { background: var(--lift); }
    .prow.open .pt b { white-space: normal; }
    .prow.open .pt small { display: block; }
    .prow.done { opacity: .7; }
    .prow.done .sdot { border: 1px solid var(--faint); }
    .pacts { display: flex; gap: 8px; padding: 8px 12px 8px 27px; }
    .pfold { display: flex; align-items: center; background: none; border: 0; font: inherit; font-size: 14px; color: var(--soft); padding: 8px 12px; min-height: 40px; }
    .pfold.done { padding-left: 27px; }
    /* Captures: what you said and circled, by day. */
    .search { width: 100%; font: inherit; color: var(--ink); background: var(--fill); border: 0; border-radius: var(--r); padding: 10px 12px; min-height: 44px; outline: none; -webkit-appearance: none; }
    .search::placeholder { color: var(--soft); }
    .chips { display: flex; gap: 4px; margin: 8px 0 0; }
    .chips button { background: none; border: 0; border-radius: var(--r); padding: 6px 12px; min-height: 36px; font: inherit; font-size: 14px; font-weight: 500; color: var(--soft); }
    .chips button.on { background: var(--lift); color: var(--ink); }
    .crow { display: flex; gap: 12px; align-items: center; padding: 10px 0; border-bottom: 1px solid var(--line); }
    .crow .ctx { flex: 1; min-width: 0; }
    .cthumb { flex: none; width: 64px; height: 40px; object-fit: cover; border-radius: 7px; background: var(--fill); }
    .crow .ct { display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; word-wrap: break-word; }
    .cm { font-size: 13px; color: var(--soft); margin-top: 2px; }
    .cshot { display: block; width: 100%; border-radius: var(--r); margin: 12px 0; background: var(--fill); min-height: 120px; }
    .cfull { white-space: pre-wrap; word-wrap: break-word; margin-top: 12px; }
    /* Week: time by mission on one scale, the reps, the lessons, what isn't sorted yet. */
    .wrow { display: grid; grid-template-columns: minmax(0, 38%) 1fr auto; gap: 10px; align-items: center; padding: 4px 0; }
    .wn { display: flex; align-items: center; gap: 6px; font-weight: 500; min-width: 0; }
    .wn span:last-child { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .wrow.quiet .wn { color: var(--soft); }
    .ring { flex: none; width: 11px; height: 11px; border-radius: 50%; border: 2px solid; }
    .wbar { height: 8px; border-radius: 4px; }
    .wc { font-variant-numeric: tabular-nums; color: var(--soft); }
    .reps { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; }
    .reps div { background: var(--fill); border-radius: var(--r); padding: 12px; }
    .reps b { display: block; font-family: var(--title); font-size: 28px; font-weight: 300; font-variant-numeric: tabular-nums; line-height: 1.2; }
    .reps span { font-size: 14px; color: var(--soft); }
    .lesson { display: flex; gap: 12px; padding: 8px 0; border-bottom: 1px solid var(--line); }
    .lesson span { flex: none; color: var(--soft); }
    .thing { display: flex; gap: 8px; align-items: center; padding: 8px 0; border-bottom: 1px solid var(--line); }
    .thing .tn { flex: 1; min-width: 0; word-wrap: break-word; }
    .thing select { font: inherit; font-size: 14px; color: var(--ink); background: var(--lift); border: 0; border-radius: var(--r); padding: 6px 8px; min-height: 36px; max-width: 38%; }
    /* Meetings: the list, then one meeting's promises, notes, what you typed and the transcript. */
    .mrow { padding: 12px 0; border-bottom: 1px solid var(--line); }
    .mrow b { font-weight: 500; display: block; }
    .mrow span { font-size: 14px; color: var(--soft); }
    #vMeetings h1 { margin-top: 4px; }
    li.picked .box { background: var(--primary); border-color: transparent; }
    li.picked .box::after { content: "✓"; color: var(--on-primary); font-size: 14px; font-weight: 600; display: block; line-height: 20px; text-align: center; }
    details.more { margin: 16px 0; border-top: 1px solid var(--line); }
    details.more summary { color: var(--accent); font-weight: 500; min-height: 44px; display: flex; align-items: center; cursor: pointer; }
    .rec { color: #ff6b6b; font-weight: 600; font-size: 14px; }
    /* Chat answers as the Mac's Chat shows them: headings, lists and code laid out, not raw. */
    .a.md { white-space: normal; }
    .a.md > :first-child { margin-top: 0; }
    @media (prefers-reduced-motion: reduce) { *, *::before, *::after { transition: none !important; animation: none !important; } }
    </style></head>
    <body>
    <main>
      <nav id="tabs" hidden></nav>
      <div id="tabDots" hidden aria-hidden="true"></div>
      <nav id="subtabs" hidden></nav>
      <section id="vToday">
      <header><h1>Today</h1><span class="buttons"><button class="toggle" id="group" hidden></button><button class="toggle" id="showDone">Show done</button><button class="toggle" id="print">Print</button></span></header>
      <div id="now" hidden></div>
      <div id="list"></div>
      </section>
      <section id="vJournal" hidden>
        <div class="jhead"><span id="jInfo"></span><span class="jbtns">
          <button id="jOpen" type="button" aria-label="Entries"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><rect x="3.5" y="5" width="17" height="15.5" rx="3"/><path d="M3.5 10h17M8 3v4M16 3v4"/></svg></button>
          <button id="jAa" type="button" aria-label="Formatting">Aa</button>
          <button id="jMode" type="button" aria-label="Preview"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg></button>
          <button id="jSave" type="button">Save</button>
        </span></div>
        <div class="jtools" id="jTools" hidden></div>
        <textarea id="jText" placeholder="Write…" autocapitalize="sentences" spellcheck="true"></textarea>
        <div id="jPreview" class="md" hidden></div>
        <div id="jDock" hidden><div id="jSuggest" hidden></div></div>
        <div id="jSheet" hidden><div class="in">
          <div class="jday"><button id="jPrev" type="button" aria-label="Earlier day">‹</button><b id="jDay"></b><button id="jNext" type="button" aria-label="Later day">›</button><button id="jEdit" type="button">Edit</button><button class="close" id="jClose" type="button">Done</button></div>
          <small id="jFile"></small>
          <div id="jNote" class="md"></div>
        </div></div>
      </section>
      <section id="vGita" hidden></section>
      <section id="vChat" hidden></section>
      <section id="vProjects" hidden></section>
      <section id="vCaptures" hidden></section>
      <section id="vSettings" hidden></section>
      <section id="vWeek" hidden></section>
      <section id="vMeetings" hidden></section>
    </main>
    <form class="add" id="add"><input id="addText" placeholder="Add to today" enterkeyhint="done" autocomplete="off"></form>
    <div id="note"></div>
    <script>
    const params = new URLSearchParams(location.search);
    if (params.get("k")) localStorage.setItem("pointKey", params.get("k"));
    const key = localStorage.getItem("pointKey") || "";
    let labels = {}, missions = [], byMission = localStorage.getItem("byMission") === "1";
    let now = null, next = null, asking = null, presets = [], endsAt = 0, beganAt = 0, rang = false, audio = null;
    let lines = [], today = "", showDone = localStorage.getItem("showDone") === "1", editing = null;

    let tab = localStorage.getItem("tab") || "today", loaded = false;
    let g = null, waiting = {}, chat = null, chats = null, chatTimer = 0, asked = null, stale = null;
    const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };

    // ─── Tabs ───
    // The Mac says which tabs show and in what order (dragged there). Week sits under Today and
    // Meetings under Journal, in a second row, as on the Mac.
    const NAMES = { today: "Today", chat: "Chat", journal: "Journal", gita: "Geeta", projects: "Projects", captures: "Captures", week: "Week", meetings: "Meetings", settings: "Settings" };
    // Line icons, drawn on a 24-point grid like the phone's own.
    const ICONS = {
      today: '<circle cx="12" cy="12" r="8.5"/><path d="M8.3 12.3l2.6 2.6 4.8-5.2"/>',
      chat: '<path d="M4.5 6.5a2 2 0 0 1 2-2h11a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H10l-4.5 3.5v-3.5h0a1 1 0 0 1-1-1z"/>',
      journal: '<path d="M6.5 3.5h10a2 2 0 0 1 2 2v15h-10a2 2 0 0 1-2-2z"/><path d="M6.5 18.5a2 2 0 0 1 2-2h10M10 8h5"/>',
      projects: '<rect x="3.5" y="4.5" width="7" height="15" rx="2"/><rect x="13.5" y="4.5" width="7" height="9" rx="2"/>',
      captures: '<path d="M4 8.5v-3A1.5 1.5 0 0 1 5.5 4h3M15.5 4h3A1.5 1.5 0 0 1 20 5.5v3M20 15.5v3a1.5 1.5 0 0 1-1.5 1.5h-3M8.5 20h-3A1.5 1.5 0 0 1 4 18.5v-3"/><circle cx="12" cy="12" r="3.2"/>',
      gita: '<path d="M12 3.5c3.2 4 5 6.6 5 9.8a5 5 0 0 1-10 0c0-3.2 1.8-5.8 5-9.8z"/><path d="M12 13.5v4"/>',
      meetings: '<rect x="9" y="3.5" width="6" height="11" rx="3"/><path d="M5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v2.5"/>',
      week: '<rect x="4" y="5" width="16" height="15" rx="2"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/>',
      settings: '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2"/><circle cx="9" cy="17" r="2"/>',
    };
    const VIEWS = { today: "vToday", chat: "vChat", journal: "vJournal", gita: "vGita", projects: "vProjects", captures: "vCaptures", week: "vWeek", meetings: "vMeetings", settings: "vSettings" };
    let tabs = JSON.parse(localStorage.getItem("tabs") || "null") || ["today", "chat", "journal", "gita"];
    let meetingsOn = localStorage.getItem("meetingsOn") === "1", recording = false;
    const subsOf = p => p === "today" ? ["today", "week"] : p === "journal" && meetingsOn && !tabs.includes("meetings") ? ["journal", "meetings"] : [];
    const parentOf = t => t === "week" ? "today" : t === "meetings" && !tabs.includes("meetings") ? "journal" : t;
    const shows = t => t === "settings" || tabs.includes(parentOf(t)) && (parentOf(t) === t || subsOf(parentOf(t)).includes(t));

    // The bar's groups, left to right. Settings arranges them, on this phone; until then the
    // rest, then Today Journal Geeta, then Projects Captures Settings. A tab the Mac turns on that
    // no group has yet joins the left one; a group with none of its tabs on is left out of the bar.
    const MIDDLE = ["today", "journal", "gita"], RIGHT = ["projects", "captures", "settings"];
    function layoutOf(list) {
      const on = [...list, "settings"];
      let saved = null;
      try { saved = JSON.parse(localStorage.getItem("navLayout") || "null"); } catch (e) {}
      const base = Array.isArray(saved) && saved.length === 3 ? saved
        : [on.filter(t => !MIDDLE.includes(t) && !RIGHT.includes(t)), MIDDLE, RIGHT];
      const groups = base.map(g => (Array.isArray(g) ? g : []).filter(t => on.includes(t)));
      const placed = groups.flat();
      for (const t of on) if (!placed.includes(t)) (t === "settings" ? groups[2] : groups[0]).push(t);
      return groups.map(g => g.filter((t, i) => g.indexOf(t) === i));
    }
    const groupsOf = list => layoutOf(list).filter(g => g.length);
    let navKey = "", navOn = null, navWas = 0;
    const navGroup = () => { const nav = document.getElementById("tabs"); return nav.clientWidth ? Math.round(nav.scrollLeft / nav.clientWidth) : 0; };
    function navDots() {
      const i = navGroup(); navWas = i;
      document.querySelectorAll("#tabDots i").forEach((d, n) => d.classList.toggle("on", n === i));
    }
    // Slide the bar to the group that holds tab t (the middle one if none does), without animating.
    function navShow(t) {
      const nav = document.getElementById("tabs"), groups = groupsOf(tabs);
      let i = groups.findIndex(g => g.includes(t));
      if (i < 0) i = groups.findIndex(g => g.includes("today"));
      const go = () => { nav.scrollLeft = Math.max(0, i) * nav.clientWidth; navDots(); };
      nav.clientWidth ? go() : requestAnimationFrame(go);
    }
    function drawTabs() {
      // Until the Mac has said which tabs are on, keep the one they were on (so a reload lands back there).
      if (loaded && !shows(tab)) tab = "today";
      const nav = document.getElementById("tabs"), sub = document.getElementById("subtabs"), p = parentOf(tab);
      const dots = document.getElementById("tabDots"), groups = groupsOf(tabs), key = JSON.stringify(groups);
      // Built again only when the Mac's tabs change, so a refresh doesn't slide the bar back.
      const fresh = key !== navKey;
      if (fresh) {
        navKey = key; nav.innerHTML = ""; dots.innerHTML = "";
        for (const g of groups) {
          const row = el("div", "grp");
          for (const t of g) {
            const b = el("button"); b.type = "button"; b.dataset.t = t;
            b.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true">' + (ICONS[t] || "") + "</svg>";
            b.appendChild(el("span", "", NAMES[t]));
            // A tap on the tab you are on takes you back to its top.
            b.onclick = () => t === tab ? window.scrollTo({ top: 0, behavior: "smooth" }) : setTab(t);
            row.appendChild(b);
          }
          nav.appendChild(row);
          dots.appendChild(el("i"));
        }
      }
      for (const b of nav.querySelectorAll("button")) {
        b.classList.toggle("on", b.dataset.t === p);
        if (b.dataset.t === p) b.setAttribute("aria-current", "page"); else b.removeAttribute("aria-current");
      }
      nav.hidden = tabs.length < 2;
      dots.hidden = nav.hidden || groups.length < 2;
      document.documentElement.classList.toggle("notabs", nav.hidden);
      // When the page changes some other way than a tap (a reply opens Chat), the bar follows it.
      if (fresh || p !== navOn) navShow(p);
      navOn = p;
      const subs = subsOf(p);
      sub.innerHTML = ""; sub.hidden = !subs.length;
      for (const t of subs) {
        const b = el("button", t === tab ? "on" : "", NAMES[t]); b.type = "button";
        b.onclick = () => setTab(t);
        sub.appendChild(b);
      }
      for (const t in VIEWS) document.getElementById(VIEWS[t]).hidden = tab !== t;
      document.getElementById("add").hidden = !["today", "chat", "gita"].includes(tab);
      document.documentElement.dataset.tab = tab;
      if (tab !== "journal") document.getElementById("jSheet").hidden = true;
      if (tab === "journal") requestAnimationFrame(jGrow);
      document.getElementById("addText").placeholder = tab === "today" ? "Add to today" : tab === "gita" ? "Ask about this verse" : "Ask Point";
    }
    // While the keyboard is up the bar steps aside, so the field sits right on the keyboard.
    const typingIn = e => e.target.matches && e.target.matches("input:not([type=checkbox]), textarea, select");
    document.addEventListener("focusin", e => { if (typingIn(e)) document.documentElement.classList.add("typing"); });
    document.addEventListener("focusout", e => { if (typingIn(e)) setTimeout(() => {
      if (!typingIn({ target: document.activeElement })) { document.documentElement.classList.remove("typing"); if (tab === "journal") jGrow(); }
    }, 50); });
    document.getElementById("tabs").addEventListener("scroll", navDots, { passive: true });
    // Turning the phone changes the bar's width: stay on the same group.
    window.addEventListener("resize", () => { const nav = document.getElementById("tabs"); nav.scrollLeft = navWas * nav.clientWidth; navDots(); });
    function setTab(t) {
      tab = t; localStorage.setItem("tab", t); drawTabs(); loadTab(true);
      window.scrollTo(0, 0);
    }
    function loadTab(first) {
      if (tab === "gita") loadGita(); else if (tab === "chat") loadChat(first); else if (tab === "journal") loadJournal();
      else if (tab === "projects") loadProjects(); else if (tab === "captures") loadCaptures(); else if (tab === "week") loadWeek();
      else if (tab === "meetings") loadMeetings(); else if (tab === "settings") drawSettings(); else load();
    }
    const dayLabel = d => {
      const t = new Date(), y = new Date(); y.setDate(t.getDate() - 1);
      if (d.toDateString() === t.toDateString()) return "Today";
      if (d.toDateString() === y.toDateString()) return "Yesterday";
      return d.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
    };
    // A page over plain http (the tailnet) has no clipboard API: copy through a hidden box.
    function copyText(t) {
      const box = el("textarea"); box.value = t; box.style.cssText = "position:fixed;top:-100px;opacity:0";
      document.body.appendChild(box); box.select(); box.setSelectionRange(0, t.length);
      let ok = false; try { ok = document.execCommand("copy"); } catch (e) {}
      box.remove(); say(ok ? "Copied" : "Couldn’t copy");
    }

    // ─── Projects ───
    // attic's board, as the Mac's Projects tab: red stopped, yellow working, green for your
    // review (folded), done folded. A tap on a chat shows it whole, with Open on Mac.
    let proj = null, projTimer = 0;
    const pOpen = new Set(), pReview = new Set(), pDone = new Set();
    const COL = { stopped: "#ff6b6b", working: "#ffd44d", review: "#5ed48c" };
    const ago = s => s < 60 ? "now" : s < 3600 ? Math.floor(s / 60) + "m" : s < 86400 ? Math.floor(s / 3600) + "h" : s < 604800 ? Math.floor(s / 86400) + "d" : Math.floor(s / 604800) + "w";
    async function loadProjects() {
      clearTimeout(projTimer);
      const d = await call("/api/projects").catch(() => null);
      if (d && (d.projects || d.problem)) { proj = d; if (tab === "projects") drawProjects(); }
      projTimer = setTimeout(() => { if (tab === "projects" && !document.hidden) loadProjects(); }, 15000);
    }
    const sdot = status => { const d = el("span", "sdot"); d.style.background = COL[status] || "transparent"; return d; };
    function pSummary(c) {
      const parts = [];
      if (c.stopped) parts.push(c.stopped + " stopped");
      if (c.working) parts.push(c.working + " in progress");
      if (c.review) parts.push(c.review + " for review");
      return parts.join(" · ") || "all done";
    }
    function prow(i) {
      const open = pOpen.has(i.id);
      const r = el("div", "prow" + (i.status === "done" ? " done" : "") + (open ? " open" : ""));
      const t = el("div", "pt"); t.appendChild(el("b", "", i.title));
      if (i.detail) t.appendChild(el("small", i.status === "stopped" ? "red" : "", i.detail));
      const a = el("div", "pa"); a.append(el("div", "", ago(i.age_seconds)), el("div", "", i.place));
      r.append(sdot(i.status), t, a);
      r.onclick = () => { open ? pOpen.delete(i.id) : pOpen.add(i.id); drawProjects(); };
      if (!open) return [r];
      const acts = el("div", "pacts");
      const o = el("button", "pill small", "Open on Mac");
      o.onclick = async () => { const d = await call("/api/projects", { do: "open", id: i.id }); if (d && d.said) say(d.said); };
      const s = el("button", "pill small", "Looked at");
      s.onclick = async () => { const d = await call("/api/projects", { do: "seen", id: i.id }); if (d && d.said) { say(d.said); pOpen.delete(i.id); loadProjects(); } };
      acts.append(o, s);
      return [r, acts];
    }
    function drawProjects() {
      const root = document.getElementById("vProjects");
      root.innerHTML = "";
      if (!proj) { root.appendChild(el("p", "empty", "Looking…")); return; }
      if (proj.problem) { root.appendChild(el("p", "empty", proj.problem)); return; }
      if (proj.now_on) root.append(el("div", "plabel", "You're on"), el("div", "pnow", proj.now_on));
      const lg = el("div", "legend");
      for (const [k, w] of [["stopped", "stopped"], ["working", "in progress"], ["review", "for your review"]]) {
        const n = proj.counts[k] || 0, s = el("span", n ? "" : "zero");
        s.append(sdot(k), document.createTextNode(n + " " + w)); lg.appendChild(s);
      }
      root.appendChild(lg);
      if (!proj.projects.length) root.appendChild(el("p", "empty", "Nothing in the last two days."));
      for (const p of proj.projects) {
        const card = el("div", "pcard"), h = el("div", "ph");
        h.append(el("b", "", p.name), el("span", "", pSummary(p.counts)));
        card.appendChild(h);
        const of = s => p.items.filter(i => i.status === s);
        for (const i of p.items.filter(i => i.status === "stopped" || i.status === "working")) card.append(...prow(i));
        const fold = (items, set, word, cls) => {
          if (!items.length) return;
          const open = set.has(p.name), f = el("button", "pfold" + (cls ? " " + cls : "")); f.type = "button";
          if (!cls) f.appendChild(sdot("review"));
          f.appendChild(document.createTextNode(open ? "Hide " + items.length + " " + word : items.length + " " + word));
          f.onclick = () => { open ? set.delete(p.name) : set.add(p.name); drawProjects(); };
          card.appendChild(f);
          if (open) for (const i of items) card.append(...prow(i));
        };
        fold(of("review"), pReview, "for review", "");
        fold(of("done"), pDone, "done", "done");
        root.appendChild(card);
      }
    }

    // ─── Captures ───
    // What you said and circled, newest first, by day; search reaches back through all of them.
    let caps = null, capQ = "", capKind = "", capOpen = null, capT = 0;
    const KIND = { dictation: "Said", note: "Note", command: "Command", circle: "Circled", circle_failed: "Circle failed" };
    // ─── Settings ───
    // The bar's tabs in their three groups. Up and down move a tab one place, and past the top or
    // bottom of a group into the next one. Kept on this phone.
    function drawSettings() {
      const root = document.getElementById("vSettings");
      root.innerHTML = "";
      const head = el("header"); head.appendChild(el("h1", "", "Settings")); root.appendChild(head);
      const groups = layoutOf(tabs);
      const save = gs => { localStorage.setItem("navLayout", JSON.stringify(gs)); navKey = ""; drawTabs(); drawSettings(); };
      const move = (t, by) => {
        const gs = layoutOf(tabs).map(g => [...g]);
        const gi = gs.findIndex(g => g.includes(t)), i = gs[gi].indexOf(t);
        gs[gi].splice(i, 1);
        if (by < 0) { if (i > 0) gs[gi].splice(i - 1, 0, t); else if (gi > 0) gs[gi - 1].push(t); else gs[gi].unshift(t); }
        else { if (i < gs[gi].length) gs[gi].splice(i + 1, 0, t); else if (gi < 2) gs[gi + 1].unshift(t); else gs[gi].push(t); }
        save(gs);
      };
      root.appendChild(el("p", "sub", "Swipe the bar to move between groups. The bar opens on the group with Today."));
      ["Left", "Middle", "Right"].forEach((name, gi) => {
        root.appendChild(el("h2", "", name));
        const ul = el("ul");
        if (!groups[gi].length) ul.appendChild(el("li", "navempty", "Empty. Move a tab here."));
        groups[gi].forEach((t, i) => {
          const li = el("li", "navrow");
          li.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true">' + (ICONS[t] || "") + "</svg>";
          li.appendChild(el("span", "text", NAMES[t] || t));
          const first = gi === 0 && i === 0, last = gi === 2 && i === groups[2].length - 1;
          const up = el("button", "pill small", "↑"); up.type = "button"; up.disabled = first;
          up.setAttribute("aria-label", "Move " + (NAMES[t] || t) + " up"); up.onclick = () => move(t, -1);
          const down = el("button", "pill small", "↓"); down.type = "button"; down.disabled = last;
          down.setAttribute("aria-label", "Move " + (NAMES[t] || t) + " down"); down.onclick = () => move(t, 1);
          li.append(up, down);
          ul.appendChild(li);
        });
        root.appendChild(ul);
      });
      const reset = el("button", "pill small", "Reset to the usual order"); reset.type = "button";
      reset.style.marginTop = "24px";
      reset.onclick = () => { localStorage.removeItem("navLayout"); navKey = ""; drawTabs(); drawSettings(); };
      root.appendChild(reset);
    }
    async function loadCaptures() {
      const d = await call("/api/captures?q=" + encodeURIComponent(capQ) + "&kind=" + capKind).catch(() => null);
      if (d && d.captures) { caps = d; if (tab === "captures") drawCaptures(); }
    }
    const capMeta = c => { const d = new Date(c.when);
      return [d.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" }), KIND[c.kind] || "Said", c.app].filter(Boolean).join(" · "); };
    function drawCaptures() {
      const root = document.getElementById("vCaptures");
      if (capOpen) {
        const c = capOpen;
        root.innerHTML = "";
        const back = el("button", "back", "‹ Captures"); back.type = "button";
        back.onclick = () => { capOpen = null; root.innerHTML = ""; drawCaptures(); };
        root.append(back, el("div", "cm", dayLabel(new Date(c.when)) + " · " + capMeta(c)));
        if (c.shot) {
          const img = el("img", "cshot"); img.alt = "What you circled";
          img.src = "/api/capture/shot?id=" + c.id + "&k=" + encodeURIComponent(key);
          root.appendChild(img);
        }
        root.appendChild(el("div", "cfull", c.text || "Nothing said."));
        if (c.text) {
          const copy = el("button", "pill small", "Copy"); copy.onclick = () => copyText(c.text);
          const r = el("div", "bar"); r.style.marginTop = "12px"; r.appendChild(copy); root.appendChild(r);
        }
        return;
      }
      // The search box stays put while only the results change, so the keyboard stays up.
      let box = root.querySelector(".search");
      if (!box) {
        root.innerHTML = "";
        box = el("input", "search"); box.type = "search"; box.placeholder = "Search what you said, or an app";
        box.value = capQ; box.enterKeyHint = "search"; box.autocomplete = "off";
        box.oninput = () => { capQ = box.value; clearTimeout(capT); capT = setTimeout(loadCaptures, 250); };
        const chips = el("div", "chips");
        for (const [k, w] of [["", "All"], ["shots", "Screenshots"], ["said", "Dictation"]]) {
          const b = el("button", k === capKind ? "on" : "", w); b.type = "button"; b.dataset.k = k;
          b.onclick = () => { capKind = k; for (const c of chips.children) c.className = c.dataset.k === k ? "on" : ""; loadCaptures(); };
          chips.appendChild(b);
        }
        root.append(box, chips, el("div", "clist"));
      }
      const list = root.querySelector(".clist");
      list.innerHTML = "";
      if (!caps) return;
      if (!caps.captures.length) { list.appendChild(el("p", "empty", capQ ? "Nothing matches." : "No captures yet.")); return; }
      let day = "";
      for (const c of caps.captures) {
        const d = new Date(c.when);
        if (d.toDateString() !== day) { day = d.toDateString(); list.appendChild(el("h2", "", dayLabel(d))); }
        const r = el("div", "crow");
        const tx = el("div", "ctx"); tx.append(el("div", "ct", c.text || (c.shot ? "A circle, nothing said" : "Nothing heard")), el("div", "cm", capMeta(c)));
        r.appendChild(tx);
        if (c.shot) { const im = el("img", "cthumb"); im.loading = "lazy"; im.alt = ""; im.src = "/api/capture/shot?id=" + c.id + "&w=240&k=" + encodeURIComponent(key); r.appendChild(im); }
        r.onclick = () => { capOpen = c; drawCaptures(); window.scrollTo(0, 0); };
        list.appendChild(r);
      }
      if (caps.total > caps.captures.length)
        list.appendChild(el("p", "empty", "The newest " + caps.captures.length + " of " + caps.total + ". Search to find older ones."));
    }

    // ─── Week ───
    // Where the week's time went by mission, the reps, the lessons, and what isn't sorted yet.
    let wk = null;
    async function loadWeek(again) {
      const d = await call("/api/week").catch(() => null);
      if (d && d.rows) { wk = d; if (tab === "week") drawWeek(); }
      // The Mac adds the week up again on each ask: read once more when that is in.
      if (!again) setTimeout(() => { if (tab === "week") loadWeek(true); }, 2000);
    }
    const hm = s => Math.floor(s / 3600) + ":" + String(Math.floor(s % 3600 / 60)).padStart(2, "0");
    function drawWeek() {
      const root = document.getElementById("vWeek");
      root.innerHTML = "";
      if (!wk) return;
      if (!wk.missionsOn) {
        root.append(el("p", "empty", "Week shows where your time went, by mission."),
          el("p", "sub", "Write your missions one per line in missions.md, in Point’s folder on your Mac."));
        return;
      }
      const h = el("h2", "", "Time this week"); h.style.marginTop = "0";
      if (wk.timeOn) h.append(" · " + hm(wk.total));
      root.appendChild(h);
      if (!wk.timeOn) root.appendChild(el("p", "sub", "Time per mission is off until the activity log and its window titles are turned on in Settings on your Mac."));
      else {
        const most = Math.max(1, ...wk.rows.map(r => r.seconds));
        for (const r of wk.rows) {
          const row = el("div", "wrow" + (r.quiet ? " quiet" : "")), n = el("div", "wn"), ring = el("span", "ring");
          if (r.quiet) ring.style.visibility = "hidden"; else ring.style.borderColor = r.color;
          n.append(ring, el("span", "", r.name));
          const track = el("div"), bar = el("div", "wbar");
          bar.style.background = r.color || (r.faint ? "var(--faint)" : "var(--soft)");
          bar.style.width = r.seconds < 60 ? "2px" : Math.max(3, 100 * r.seconds / most) + "%";
          track.appendChild(bar);
          row.append(n, track, el("span", "wc", hm(r.seconds)));
          root.appendChild(row);
        }
      }
      root.appendChild(el("h2", "", "Reps"));
      const reps = el("div", "reps");
      for (const [n, w] of [[wk.ships, "Ships"], [wk.asks, "Feedback asks"], [wk.claims, "Bold claims"]]) {
        const c = el("div"); c.append(el("b", "", String(n)), el("span", "", w)); reps.appendChild(c);
      }
      root.appendChild(reps);
      root.appendChild(el("h2", "", "Lessons"));
      if (!wk.lessons.length) root.appendChild(el("p", "sub", "Nothing yet. After a ship, a bold claim or a feedback ask, Point asks what you learned."));
      for (const l of wk.lessons) {
        const r = el("div", "lesson"); r.append(el("span", "", dayLabel(new Date(l.day + "T12:00:00"))), el("div", "", l.text)); root.appendChild(r);
      }
      if (wk.timeOn && wk.unassigned.length) {
        root.appendChild(el("h2", "", "Not sorted yet, where does it go?"));
        for (const t of wk.unassigned) {
          const r = el("div", "thing"), pick = el("select");
          pick.appendChild(el("option", "", "Sort…")).value = "";
          for (const l of wk.labels) pick.appendChild(el("option", "", l)).value = l;
          pick.onchange = async () => {
            if (!pick.value) return;
            const d = await call("/api/week", { app: t.app, title: t.title, label: pick.value });
            if (d && d.rows) { wk = d; drawWeek(); say("From now on it counts under " + pick.value); }
          };
          r.append(el("div", "tn", t.name), el("span", "wc", hm(t.seconds)), pick);
          root.appendChild(r);
        }
      }
    }

    // ─── Meetings ───
    // The meetings Point took notes in: the promises made (picked ones go onto Today), the
    // notes, what you typed, and the transcript.
    let mts = null, mt = null, mPick = new Set(), mT = 0;
    const mOpenParts = new Set();
    const STAGE = { recording: "Recording on your Mac", cleaning: "Cleaning up the transcript…", writing: "Writing the notes…", failed: "Something went wrong" };
    async function loadMeetings() {
      if (mt) return openMeeting(mt.id, true);
      const d = await call("/api/meetings").catch(() => null);
      if (d && d.meetings) { mts = d.meetings; if (tab === "meetings") drawMeetings(); }
    }
    async function openMeeting(id, keep) {
      clearTimeout(mT);
      const d = await call("/api/meeting?id=" + encodeURIComponent(id)).catch(() => null);
      if (!d || !d.id) { mt = null; return loadMeetings(); }
      if (!keep || !mt || mt.id !== d.id) { mPick = new Set(d.todos.filter(t => !t.added).map(t => t.id)); mOpenParts.clear(); }
      mt = d;
      if (tab === "meetings") drawMeetings();
      if (["recording", "cleaning", "writing"].includes(d.stage)) mT = setTimeout(() => { if (tab === "meetings" && mt && mt.id === id) openMeeting(id, true); }, 5000);
    }
    const meetMeta = m => { const d = new Date(m.started);
      return dayLabel(d) + " · " + d.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" }) + (m.minutes ? " · " + m.minutes + " min" : ""); };
    function drawMeetings() {
      const root = document.getElementById("vMeetings");
      root.innerHTML = "";
      if (!mt) {
        if (recording) root.appendChild(el("p", "rec", "● Recording a meeting on your Mac"));
        if (!mts) return;
        if (!mts.length) { root.appendChild(el("p", "empty", "No meetings yet. Take notes from Point on your Mac.")); return; }
        for (const m of mts) {
          const r = el("div", "mrow"), bits = [meetMeta(m)];
          if (m.stage !== "done" && STAGE[m.stage]) bits.push(STAGE[m.stage]);
          if (m.todos) bits.push(m.todos + (m.todos === 1 ? " promise" : " promises"));
          r.append(el("b", "", m.title), el("span", "", bits.join(" · ")));
          r.onclick = () => { openMeeting(m.id); window.scrollTo(0, 0); };
          root.appendChild(r);
        }
        return;
      }
      const back = el("button", "back", "‹ Meetings"); back.type = "button";
      back.onclick = () => { clearTimeout(mT); mt = null; loadMeetings(); window.scrollTo(0, 0); };
      root.append(back, el("h1", "", mt.title), el("div", "sub", meetMeta(mt)));
      if (mt.stage !== "done" && STAGE[mt.stage]) root.appendChild(el("p", mt.stage === "failed" ? "rec" : "working", mt.problem || STAGE[mt.stage]));
      if (mt.todos.length) {
        root.appendChild(el("h2", "", "Promises made"));
        const ul = el("ul");
        for (const t of mt.todos) {
          const li = el("li", t.added ? "done" : mPick.has(t.id) ? "picked" : ""), box = el("button", "box");
          box.setAttribute("aria-label", t.added ? "On Today" : "Pick");
          box.onclick = () => { if (t.added) return; mPick.has(t.id) ? mPick.delete(t.id) : mPick.add(t.id); drawMeetings(); };
          li.append(box, el("div", "text", t.text));
          if (t.added) li.appendChild(el("span", "cm", "On Today"));
          ul.appendChild(li);
        }
        root.appendChild(ul);
        const open = mt.todos.filter(t => !t.added), n = open.filter(t => mPick.has(t.id)).length;
        if (open.length) {
          const add = el("button", "pill strong", n ? "Add " + n + " to Today" : "Pick some to add");
          add.disabled = !n; add.style.marginTop = "12px";
          add.onclick = async () => {
            const d = await call("/api/meeting", { id: mt.id, todos: [...mPick] });
            if (d && d.id) { mt = d; mPick = new Set(); if (d.said) say(d.said); drawMeetings(); }
          };
          root.appendChild(add);
        }
      }
      if (mt.notes.trim()) {
        root.appendChild(el("h2", "", "Notes"));
        const n = el("div", "md"); n.innerHTML = jRender(mt.notes); root.appendChild(n);
      } else if (mt.stage === "done") root.appendChild(el("p", "empty", "No notes were written."));
      for (const [title, text] of [["What you typed", mt.typed], ["Transcript", mt.transcript]]) {
        if (!text.trim()) continue;
        const det = el("details", "more"); det.open = mOpenParts.has(title);
        det.ontoggle = () => { det.open ? mOpenParts.add(title) : mOpenParts.delete(title); };
        const b = el("div", "md"); b.innerHTML = jRender(text);
        det.append(el("summary", "", title), b);
        root.appendChild(det);
      }
    }

    // ─── Geeta ───
    // Today's verse, the same one the Mac shows: English, the Sanskrit and transliteration on a
    // tap (or under the pointer), then a few lines meant to make you think.
    let gShowMore = false;
    async function loadGita() {
      const d = await call("/api/gita").catch(() => null);
      if (!d || !d.verse) return;
      if (!g || g.chapter !== d.chapter || g.verse.n !== d.verse.n) gShowMore = false;
      g = d; drawGita();
      if (!g.commentary && g.ask) waitFor(0);
    }
    const gitaDo = async (what, more) => {
      const d = await call("/api/gita", Object.assign({ do: what, chapter: g.chapter, verse: g.verse.n }, more || {}));
      if (d && d.verse) { g = d; drawGita(); }
      return d;
    };
    // The commentary is written on the Mac: ask again until it is there.
    function waitFor(tries) {
      clearTimeout(waiting.t);
      if (tab !== "gita" || tries > 30) return;
      waiting.t = setTimeout(async () => {
        const d = await call("/api/gita").catch(() => null);
        if (!d || !d.verse) return;
        const same = g && d.chapter === g.chapter && d.verse.n === g.verse.n;
        g = d;
        if (document.activeElement.tagName !== "TEXTAREA" || !same) drawGita();
        if (!d.commentary) waitFor(tries + 1);
      }, 4000);
    }
    function paintGita() {}
    function drawGita() {
      const root = document.getElementById("vGita");
      root.innerHTML = "";
      if (!g) return;
      const key = g.chapter + "." + g.verse.n;
      const move = async (what, more) => { gShowMore = false; await gitaDo(what, more); window.scrollTo(0, 0); if (!g.commentary && g.ask) waitFor(0); };
      // ‹ chapter picker ›, then the verse: 2.47 · 47 of 72 · ‹ ›
      const top = el("div", "bar");
      const chStep = (text, n) => { const b = el("button", "pill small", text); b.disabled = n < 1 || n > g.chapters.length; b.onclick = () => move("go", { chapter: n, verse: undefined }); return b; };
      const pick = el("select");
      for (const c of g.chapters) { const o = el("option", "", c.n + " · " + c.english); o.value = c.n; o.selected = c.n === g.chapter; pick.appendChild(o); }
      pick.onchange = () => move("go", { chapter: +pick.value, verse: undefined });
      top.append(chStep("‹", g.chapter - 1), pick, chStep("›", g.chapter + 1));
      const bar = el("div", "gbar");
      const vStep = (text, by) => { const b = el("button", "pill small", text); b.disabled = by < 0 ? g.chapter === 1 && g.index === 1 : g.chapter === 18 && g.index === g.count; b.onclick = () => move("step", { by }); return b; };
      const day = el("button", "pill small", "Today");
      day.onclick = () => move("today");
      bar.append(el("span", "gkey", key), el("span", "gch", g.index + " of " + g.count), vStep("‹", -1), vStep("›", 1), day);
      root.appendChild(top);
      const verse = el("div", "gverse" + (gShowMore ? " more" : ""));
      verse.append(el("div", "gen", g.verse.en), el("div", "sa", g.verse.sa), el("div", "tr", g.verse.tr));
      verse.onclick = () => { gShowMore = !gShowMore; verse.classList.toggle("more", gShowMore); };
      root.append(bar, verse, el("div", "ghint", "Tap the verse for the Sanskrit"));
      if (g.commentary) root.appendChild(el("div", "gcom", g.commentary));
      else if (g.ask) root.appendChild(el("div", "working", "Writing a few lines on it…"));
      const note = el("textarea"); note.placeholder = "Your note on " + key; note.value = g.note || "";
      const save = el("button", "pill small", "Save note");
      save.onclick = async () => { const d = await gitaDo("note", { text: note.value }); if (d && d.verse) say("Saved"); };
      const r = el("div", "bar"); r.style.marginTop = "8px"; r.appendChild(save);
      root.append(note, r);
    }

    // ─── Chat ───
    const esc = t => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    const md = t => esc(t).replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>')
      .replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/`([^`\n]+)`/g, "<code>$1</code>")
      .replace(/^#{1,4} (.*)$/gm, "<b>$1</b>").replace(/^(\s*)[-*] /gm, "$1• ");
    async function loadChat(scroll) {
      clearTimeout(chatTimer);
      const d = await call("/api/chat").catch(() => null);
      if (d && d.turns) gotChat(d, scroll);
    }
    function gotChat(d, scroll) {
      const before = chat ? JSON.stringify(chat.turns) : "";
      chat = d;
      // A question just sent is not in the conversation until the Mac has taken it up: show it
      // here meanwhile, and keep asking until it is.
      if (asked && (d.turns.length > asked.had || Date.now() > asked.until)) asked = null;
      if (tab !== "chat") return;
      if (JSON.stringify(d.turns) !== before || scroll) { drawChat(); if (!chats) window.scrollTo(0, document.body.scrollHeight); }
      clearTimeout(chatTimer);
      if (asked || d.busy || d.turns.some(t => !t.done)) chatTimer = setTimeout(() => loadChat(), 1500);
    }
    function drawChat() {
      const root = document.getElementById("vChat");
      root.innerHTML = "";
      const bar = el("div", "bar");
      const fresh = el("button", "pill small", "+ New");
      fresh.onclick = async () => { chats = null; const d = await call("/api/chat/new", {}); if (d && d.turns) gotChat(d, true); };
      bar.appendChild(fresh);
      if (chat && chat.history) {
        const old = el("button", "pill small", chats ? "Back" : "Earlier");
        old.onclick = async () => {
          if (chats) { chats = null; drawChat(); return; }
          const d = await call("/api/chats").catch(() => null);
          chats = d && d.chats || []; drawChat();
        };
        bar.appendChild(old);
      }
      root.appendChild(bar);
      if (chats) {
        if (!chats.length) root.appendChild(el("p", "empty", "No earlier chats."));
        for (const c of chats) {
          const row = el("div", "chatrow"); row.append(el("b", "", c.title), el("span", "", c.when + " · " + c.last));
          row.onclick = async () => { chats = null; const d = await call("/api/chat/reopen", { id: c.id }); if (d && d.turns) gotChat(d, true); };
          root.appendChild(row);
        }
        return;
      }
      if (!asked && (!chat || !chat.turns.length)) { root.appendChild(el("p", "empty", "Ask anything below. It is the same chat as on your Mac.")); return; }
      for (const t of chat ? chat.turns : []) {
        if (t.q) root.appendChild(el("div", "q", t.q));
        if (t.a) { const a = el("div", "a md"); a.innerHTML = jRender(t.a); root.appendChild(a); }
        if (t.failed) root.appendChild(el("div", "working", t.failed));
        else if (!t.done) root.appendChild(el("div", "working", t.status || "Thinking…"));
      }
      if (asked) root.append(el("div", "q", asked.q), el("div", "working", "Thinking…"));
    }

    // ─── Journal ───
    // Written here, saved as a timed entry in today's daily note in the Obsidian vault on the Mac.
    // The draft lives in this phone's storage until it is saved, so nothing typed is lost.
    const ta = document.getElementById("jText"), dock = document.getElementById("jDock");
    let jFocused = false;
    let jDate = "", jToday = "", jPreview = false, jNames = null, jHist = [], jLastSnap = 0;
    // A saved day being edited: {date, was}. Save then writes the whole note back.
    let jEditing = null, jShown = null;
    ta.value = localStorage.getItem("jDraft") || "";

    // A small Markdown renderer for what Obsidian shows: headings, emphasis, lists, tasks,
    // quotes, code, [[links]] and #tags. Everything is escaped first.
    function jInline(t) {
      const codes = [];
      let s = esc(t).replace(/`([^`]+)`/g, (_, c) => { codes.push(c); return "\u0000" + (codes.length - 1) + "\u0000"; });
      s = s.replace(/!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/g, (_, a, b) => '<span class="wl">' + (b || a) + "</span>")
        .replace(/\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>')
        .replace(/(^|[\s(])(https?:\/\/[^\s<)]+)/g, '$1<a href="$2" target="_blank" rel="noopener">$2</a>')
        .replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/__(.+?)__/g, "<b>$1</b>")
        .replace(/(^|[^*\w])\*(?!\s)(.+?)\*(?!\w)/g, "$1<i>$2</i>").replace(/(^|[^_\w])_(?!\s)(.+?)_(?!\w)/g, "$1<i>$2</i>")
        .replace(/~~(.+?)~~/g, "<s>$1</s>").replace(/==(.+?)==/g, "<mark>$1</mark>")
        .replace(/(^|\s)#([\p{L}\p{N}_\/-]*[\p{L}_\/-][\p{L}\p{N}_\/-]*)/gu, '$1<span class="tag">#$2</span>');
      return s.replace(/\u0000(\d+)\u0000/g, (_, n) => "<code>" + codes[n] + "</code>");
    }
    function jRender(src) {
      const lines = src.replace(/\r/g, "").split("\n");
      let out = "", list = null, para = [], quote = [];
      const flushPara = () => { if (para.length) out += "<p>" + para.map(jInline).join("<br>") + "</p>"; para = []; };
      const flushQuote = () => { if (quote.length) out += "<blockquote>" + quote.map(jInline).join("<br>") + "</blockquote>"; quote = []; };
      const closeList = () => { if (list) out += "</" + list + ">"; list = null; };
      const flush = () => { flushPara(); flushQuote(); closeList(); };
      const item = (kind, html, cls, indent) => {
        flushPara(); flushQuote();
        if (list !== kind) { closeList(); out += "<" + kind + ">"; list = kind; }
        out += "<li" + (cls ? ' class="' + cls + '"' : "") + (indent ? ' style="margin-left:' + indent * 9 + 'px"' : "") + ">" + html + "</li>";
      };
      for (let i = 0; i < lines.length; i++) {
        const l = lines[i];
        let m;
        if (/^\s*```/.test(l)) {
          flush();
          const code = [];
          while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i]);
          out += "<pre><code>" + esc(code.join("\n")) + "</code></pre>";
        } else if (i === 0 && l === "---") {
          // Properties at the top of a note are not shown, as in Obsidian's reading view.
          while (++i < lines.length && lines[i] !== "---") {}
        } else if ((m = l.match(/^(#{1,6}) (.*)$/))) {
          flush(); out += "<h" + m[1].length + ">" + jInline(m[2]) + "</h" + m[1].length + ">";
        } else if ((m = l.match(/^(\s*)[-*+] \[([ xX])\] (.*)$/))) {
          const done = m[2] !== " ";
          item("ul", (done ? "☑ " : "☐ ") + jInline(m[3]), "task" + (done ? " done" : ""), m[1].length);
        } else if ((m = l.match(/^(\s*)[-*+] (.*)$/))) {
          item("ul", jInline(m[2]), "", m[1].length);
        } else if ((m = l.match(/^(\s*)\d+[.)] (.*)$/))) {
          item("ol", jInline(m[2]), "", m[1].length);
        } else if ((m = l.match(/^>\s?(.*)$/))) {
          flushPara(); closeList(); quote.push(m[1]);
        } else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(l)) {
          flush(); out += "<hr>";
        } else if (!l.trim()) {
          flush();
        } else {
          flushQuote(); closeList(); para.push(l);
        }
      }
      flush();
      return out;
    }

    // Editing: every change goes through here, so Undo can take it back.
    function jSnap(force) {
      const now = Date.now();
      if (!force && now - jLastSnap < 1200) return;
      jLastSnap = now;
      const last = jHist[jHist.length - 1];
      if (last && last.v === ta.value) return;
      jHist.push({ v: ta.value, s: ta.selectionStart, e: ta.selectionEnd });
      if (jHist.length > 200) jHist.shift();
    }
    function jSet(v, s, e) {
      ta.value = v; ta.focus(); ta.setSelectionRange(s, e == null ? s : e); jChanged();
    }
    // The text fills the rest of the screen and grows past it; while typing, it leaves room at
    // the bottom for the strip on the keyboard.
    function jGrow() {
      if (!ta.offsetParent) return;
      if (jFocused) { jFit(); return; }
      ta.style.overflowY = "hidden"; ta.style.paddingBottom = "0";
      const top = ta.getBoundingClientRect().top + window.scrollY;
      const bar = document.getElementById("tabs").offsetHeight || 0;
      ta.style.minHeight = Math.max(160, window.innerHeight - top - bar - 16) + "px";
      ta.style.height = "auto"; ta.style.height = ta.scrollHeight + "px";
    }
    function jInfo(words) {
      const day = new Date().toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "short" });
      document.getElementById("jInfo").textContent = day + (words ? " · " + words + (words === 1 ? " word" : " words") : "");
    }
    function jChanged() {
      if (!jEditing) localStorage.setItem("jDraft", ta.value);   // an edit of a saved day is no draft
      jGrow();
      const n = ta.value.trim() ? ta.value.trim().split(/\s+/).length : 0;
      jInfo(n);
      jSuggest();
    }
    const jLine = () => {
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd;
      const ls = v.lastIndexOf("\n", s - 1) + 1;
      let le = v.indexOf("\n", e); if (le < 0) le = v.length;
      return [ls, le];
    };
    function jWrap(a, b) {
      jSnap(true);
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd, sel = v.slice(s, e);
      if (v.slice(s - a.length, s) === a && v.slice(e, e + b.length) === b) {
        jSet(v.slice(0, s - a.length) + sel + v.slice(e + b.length), s - a.length, e - a.length); return;
      }
      jSet(v.slice(0, s) + a + sel + b + v.slice(e), s + a.length, e + a.length);
    }
    const PRE = /^(\s*)(- \[[ xX]\] |[-*+] |\d+[.)] |> )?/;
    function jPrefix(kind) {
      jSnap(true);
      const v = ta.value, [ls, le] = jLine(), old = v.slice(ls, le), lines = old.split("\n"), c = ta.selectionStart;
      const has = l => { const p = (l.match(PRE)[2] || ""); return kind === "1. " ? /^\d/.test(p) : kind === "- " ? /^[-*+] $/.test(p) : p === kind; };
      const off = lines.every(has);
      let n = 0;
      const out = lines.map(l => {
        const m = l.match(PRE), body = l.slice(m[0].length);
        if (off) return m[1] + body;
        n++; return m[1] + (kind === "1. " ? n + ". " : kind) + body;
      }).join("\n");
      const v2 = v.slice(0, ls) + out + v.slice(le);
      if (lines.length === 1) jSet(v2, Math.max(ls, c + out.length - old.length));
      else jSet(v2, ls, ls + out.length);
    }
    function jHeading() {
      jSnap(true);
      const v = ta.value, [ls] = jLine(), c = ta.selectionStart;
      let le = v.indexOf("\n", ls); if (le < 0) le = v.length;
      const line = v.slice(ls, le), m = line.match(/^(#{1,6}) /);
      const level = m ? m[1].length : 0, body = m ? line.slice(m[0].length) : line;
      const next = level >= 3 ? body : "#".repeat(level + 1) + " " + body;
      jSet(v.slice(0, ls) + next + v.slice(le), Math.max(ls, c + next.length - line.length));
    }
    function jInsert(text) {
      jSnap(true);
      const v = ta.value, s = ta.selectionStart, e = ta.selectionEnd;
      jSet(v.slice(0, s) + text + v.slice(e), s + text.length);
    }
    function jUndo() {
      const last = jHist.pop();
      if (!last) { say("Nothing to undo"); return; }
      if (last.v === ta.value) { jUndo(); return; }
      jSet(last.v, last.s, last.e);
    }
    const jActions = [
      ["H", "Heading", jHeading], ["B", "Bold", () => jWrap("**", "**")], ["I", "Italic", () => jWrap("*", "*")],
      ["S", "Strikethrough", () => jWrap("~~", "~~")], ["==", "Highlight", () => jWrap("==", "==")], null,
      ["•", "Bullet list", () => jPrefix("- ")], ["1.", "Numbered list", () => jPrefix("1. ")], ["☐", "Checkbox", () => jPrefix("- [ ] ")],
      ["❝", "Quote", () => jPrefix("> ")], null,
      ["[[ ]]", "Link to a note", () => jWrap("[[", "]]")], ["#", "Tag", () => jInsert("#")], ["</>", "Code", () => jWrap("`", "`")], null,
      ["↶", "Undo", jUndo],
    ];
    // A tap on the toolbar must not take the focus (and the keyboard) away from the text. Acting
    // on touchend and cancelling it does that; a swipe along the bar does nothing.
    function jTap(b, act) {
      let x = 0, y = 0;
      b.addEventListener("touchstart", e => { x = e.touches[0].clientX; y = e.touches[0].clientY; }, { passive: true });
      b.addEventListener("touchend", e => {
        const t = e.changedTouches[0];
        if (Math.abs(t.clientX - x) > 10 || Math.abs(t.clientY - y) > 10) return;
        e.preventDefault(); act();
      });
      b.addEventListener("mousedown", e => e.preventDefault());
      b.addEventListener("click", act);
    }
    for (const a of jActions) {
      const bar = document.getElementById("jTools");
      if (!a) { bar.appendChild(el("span", "sep")); continue; }
      const b = el("button", a[0].length > 2 ? "wide" : "", a[0]);
      b.type = "button"; b.setAttribute("aria-label", a[1]);
      if (a[0] === "B") b.style.fontWeight = "800";
      if (a[0] === "I") b.style.fontStyle = "italic";
      if (a[0] === "S") b.style.textDecoration = "line-through";
      if (a[0] === "==") { b.style.color = "var(--accent)"; }
      jTap(b, () => { if (jPreview) jMode(false); a[2](); });
      bar.appendChild(b);
    }

    // Return on a list, task, numbered or quote line carries it on; on an empty one it ends it.
    function jEnter() {
      const v = ta.value, s = ta.selectionStart;
      if (s !== ta.selectionEnd) return false;
      const ls = v.lastIndexOf("\n", s - 1) + 1;
      const before = v.slice(ls, s);
      const m = before.match(/^(\s*)(- \[[ xX]\] |[-*+] \[[ xX]\] |[-*+] |(\d+)([.)]) |> ?)/);
      if (!m) return false;
      jSnap(true);
      let le = v.indexOf("\n", s); if (le < 0) le = v.length;
      if (!v.slice(ls + m[0].length, le).trim()) {
        jSet(v.slice(0, ls) + m[1] + v.slice(le), ls + m[1].length);
        return true;
      }
      let p = m[2];
      if (m[3]) p = (+m[3] + 1) + m[4] + " ";
      else if (/\[[xX]\]/.test(p)) p = p.replace(/\[[xX]\]/, "[ ]");
      const add = "\n" + m[1] + p;
      jSet(v.slice(0, s) + add + v.slice(s), s + add.length);
      return true;
    }
    const jIsEnter = t => t === "insertLineBreak" || t === "insertParagraph";
    ta.addEventListener("beforeinput", e => { jSnap(false); if (jIsEnter(e.inputType) && jEnter()) e.preventDefault(); });
    ta.addEventListener("keydown", e => {
      // Browsers without beforeinput.
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing && !("onbeforeinput" in ta) && jEnter()) e.preventDefault();
    });
    ta.addEventListener("input", jChanged);
    ta.addEventListener("click", jSuggest);
    ta.addEventListener("keyup", e => { if (e.key && e.key.startsWith("Arrow")) jSuggest(); });

    // [[ suggestions: the vault's note names, most recently edited first.
    async function jSuggest() {
      const box = document.getElementById("jSuggest");
      const v = ta.value, c = ta.selectionStart;
      const m = c === ta.selectionEnd && v.slice(Math.max(0, c - 120), c).match(/\[\[([^\]\[\n|]*)$/);
      if (!m) { box.hidden = true; return; }
      if (!jNames) {
        jNames = [];
        const d = await call("/api/journal/names").catch(() => null);
        jNames = d && d.names || [];
      }
      const q = m[1].toLowerCase();
      const starts = [], has = [];
      for (const n of jNames) {
        const l = n.toLowerCase();
        if (l.startsWith(q)) starts.push(n); else if (q && l.includes(q)) has.push(n);
        if (starts.length >= 12) break;
      }
      const list = starts.concat(has).slice(0, 12);
      box.innerHTML = "";
      if (!list.length) { box.hidden = true; return; }
      for (const n of list) {
        const b = el("button", "", n); b.type = "button";
        jTap(b, () => {
          jSnap(true);
          const v = ta.value, c = ta.selectionStart, start = c - m[1].length;
          const after = v.slice(c).startsWith("]]") ? v.slice(c + 2) : v.slice(c);
          jSet(v.slice(0, start) + n + "]]" + after, start + n.length + 2);
          box.hidden = true;
        });
        box.appendChild(b);
      }
      box.hidden = false;
    }

    function jMode(on) {
      jPreview = on;
      const p = document.getElementById("jPreview");
      p.innerHTML = on ? (jRender(ta.value) || '<p class="empty">Nothing written yet.</p>') : "";
      p.hidden = !on; ta.hidden = on;
      document.getElementById("jSuggest").hidden = true;
      document.getElementById("jMode").style.opacity = on ? "1" : ".75";
      document.getElementById("jMode").setAttribute("aria-label", on ? "Edit" : "Preview");
    }
    document.getElementById("jMode").onclick = () => jMode(!jPreview);

    async function loadJournal(date) {
      const d = await call("/api/journal" + (date ? "?date=" + encodeURIComponent(date) : "")).catch(() => null);
      if (d && d.on) showJournal(d);
      else if (d && d.on === false) document.getElementById("jNote").innerHTML = '<p class="empty">No Obsidian vault found on your Mac.</p>';
    }
    function showJournal(d) {
      jDate = d.date;
      jShown = d;
      if (!jToday) jToday = d.date;
      jGrow();
      const day = new Date(d.date + "T12:00:00");
      const head = document.getElementById("jDay");
      head.textContent = d.date === jToday ? "Today" : day.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short", year: "numeric" });
      document.getElementById("jFile").textContent = d.path.split("/").pop();
      const prev = document.getElementById("jPrev"), next = document.getElementById("jNext");
      prev.disabled = !d.prev; prev.onclick = () => loadJournal(d.prev);
      // Forward goes to the next day with a note, and from the last of those back to today.
      const fwd = d.next || (d.date !== jToday ? jToday : "");
      next.disabled = !fwd; next.onclick = () => loadJournal(fwd);
      document.getElementById("jNote").innerHTML = d.text.trim() ? jRender(d.text) : '<p class="empty">No entries yet' + (d.date === jToday ? " today." : " this day.") + "</p>";
    }
    document.getElementById("jSave").onclick = async () => {
      const text = ta.value.trim();
      if (!text && !jEditing) { say("Write something first"); return; }
      const b = document.getElementById("jSave");
      b.disabled = true;
      const d = await call("/api/journal", jEditing ? { date: jEditing.date, whole: ta.value, was: jEditing.was } : { text }).catch(() => null);
      b.disabled = false;
      if (!d || !d.said) { if (!d) say("Can’t reach your Mac. Your draft is kept."); return; }
      say(d.said);
      if (jEditing) { jEditing = null; document.getElementById("jSave").textContent = "Save"; }
      jHist = []; ta.value = ""; localStorage.removeItem("jDraft");
      if (jPreview) jMode(false);
      jChanged(); ta.blur();
      jToday = d.date; showJournal(d);
    };

    // While typing, the text is its own scrolling box that ends at the bottom of what is visible
    // above the keyboard (less the [[ suggestions when they show). The page behind it does not
    // move, and the box keeps the caret line clear of the bottom itself. Nothing of ours sits on
    // the keyboard; formatting is in the Aa row at the top.
    const vv = window.visualViewport, suggest = document.getElementById("jSuggest");
    const jBottom = () => vv ? vv.offsetTop + vv.height : window.innerHeight;
    function jFit() {
      if (!jFocused) return;
      if (window.scrollY) window.scrollTo(0, 0);
      const bottom = jBottom();
      dock.hidden = suggest.hidden;
      const below = dock.hidden ? 0 : dock.offsetHeight;
      if (!dock.hidden) dock.style.top = (bottom - below) + "px";
      const lh = parseFloat(getComputedStyle(ta).lineHeight) || 25;
      const top = ta.getBoundingClientRect().top;
      ta.style.minHeight = "0";
      ta.style.overflowY = "auto";
      ta.style.paddingBottom = lh + "px";
      ta.style.height = Math.max(3 * lh, bottom - below - top - 6) + "px";
      jShowCaret();
    }
    // Where the caret's line starts inside the text, measured on a copy laid out the same way.
    const mirror = document.createElement("div");
    function jCaretTop() {
      const cs = getComputedStyle(ta);
      mirror.style.cssText = "position:absolute;visibility:hidden;left:-9999px;top:0;white-space:pre-wrap;word-wrap:break-word;overflow-wrap:break-word;box-sizing:border-box;padding:0;border:0";
      mirror.style.width = ta.clientWidth + "px";
      for (const k of ["fontFamily", "fontSize", "fontWeight", "lineHeight", "letterSpacing", "tabSize", "paddingLeft", "paddingRight"]) mirror.style[k] = cs[k];
      if (!mirror.parentNode) document.body.appendChild(mirror);
      mirror.textContent = ta.value.slice(0, ta.selectionEnd);
      const mark = document.createElement("span"); mark.textContent = "​"; mirror.appendChild(mark);
      return mark.offsetTop;
    }
    function jShowCaret() {
      if (!jFocused) return;
      const lh = parseFloat(getComputedStyle(ta).lineHeight) || 25;
      // At the end of the text: simply the bottom.
      if (ta.selectionEnd >= ta.value.length - 1) { ta.scrollTop = ta.scrollHeight; return; }
      const y = jCaretTop(), view = ta.clientHeight - lh;   // one line of room above the strip
      if (y + lh > ta.scrollTop + view) ta.scrollTop = y + lh - view;
      else if (y < ta.scrollTop) ta.scrollTop = Math.max(0, y - lh);
    }
    const jLater = f => requestAnimationFrame(() => requestAnimationFrame(f));
    if (vv) { vv.addEventListener("resize", () => jLater(jFit)); vv.addEventListener("scroll", () => jLater(jFit)); }
    window.addEventListener("scroll", () => { if (jFocused) jLater(jFit); }, { passive: true });
    ta.addEventListener("focus", () => { jFocused = true; window.scrollTo(0, 0); jFit(); setTimeout(jFit, 300); setTimeout(jFit, 700); });
    ta.addEventListener("blur", () => {
      jFocused = false; dock.hidden = true; suggest.hidden = true;
      ta.style.height = ""; jGrow();
    });
    ta.addEventListener("input", () => jLater(jShowCaret));
    document.addEventListener("selectionchange", () => { if (document.activeElement === ta) jLater(jShowCaret); });
    const jObserver = new MutationObserver(() => jLater(jFit));
    jObserver.observe(suggest, { attributes: true, childList: true });

    // Aa opens the formatting row under the top row, and closes it. It does not take the
    // keyboard away: jTap acts without moving the focus.
    const jAa = document.getElementById("jAa"), jToolsRow = document.getElementById("jTools");
    function jShowTools(on) {
      jToolsRow.hidden = !on; jAa.classList.toggle("on", on);
      localStorage.setItem("jTools", on ? "1" : "0");
      if (jFocused) jLater(jFit); else jGrow();
    }
    jTap(jAa, () => jShowTools(jToolsRow.hidden));
    jShowTools(localStorage.getItem("jTools") === "1");

    // The day's note opens over the editor, like a sheet.
    document.getElementById("jOpen").onclick = () => {
      ta.blur();
      document.getElementById("jSheet").hidden = false;
      document.getElementById("jSheet").scrollTop = 0;
      loadJournal(jDate || undefined);
    };
    document.getElementById("jClose").onclick = () => { document.getElementById("jSheet").hidden = true; };
    // Saved entries stay editable: the shown day's whole note comes into the editor.
    document.getElementById("jEdit").onclick = () => {
      if (!jShown || !jShown.on) return;
      if (ta.value.trim() && !jEditing) { say("Save or clear your draft first"); return; }
      jEditing = { date: jShown.date, was: jShown.text };
      ta.value = jShown.text.trim();
      document.getElementById("jSave").textContent = "Save changes";
      document.getElementById("jSheet").hidden = true;
      jChanged(); ta.focus();
    };
    window.addEventListener("resize", jGrow);
    jChanged();

    function say(text) {
      const n = document.getElementById("note");
      n.textContent = text; n.classList.add("on");
      clearTimeout(say.t); say.t = setTimeout(() => n.classList.remove("on"), 2200);
    }

    async function call(path, body) {
      const res = await fetch(path, { method: body ? "POST" : "GET", cache: "no-store",
        headers: { "X-Point-Key": key, "Content-Type": "application/json" }, body: body ? JSON.stringify(body) : undefined });
      const data = await res.json().catch(() => ({}));
      if (res.status === 401) { say("Open the address from Point’s Settings again"); return; }
      if (data.error) say(data.error);
      if (data.lines) {
        lines = data.lines; today = data.today; labels = data.labels || {}; missions = data.missions || [];
        if (data.tabs) { tabs = data.tabs; localStorage.setItem("tabs", JSON.stringify(tabs)); }
        meetingsOn = !!data.meetings; localStorage.setItem("meetingsOn", meetingsOn ? "1" : "0"); recording = !!data.recording;
        loaded = true; drawTabs();
        now = data.now || null; next = data.next || null; asking = data.asking || null; stale = data.stale || null; presets = data.presets || [];
        // The Mac sends seconds left or gone; this phone's own clock counts from there.
        endsAt = now && now.left != null ? Date.now() + now.left * 1000 : 0;
        beganAt = now && now.gone != null ? Date.now() - now.gone * 1000 : 0;
        if (endsAt) rang = false;
        draw();
      }
      if (res.status === 409) load();
      return data;
    }
    const load = () => editing === null && call("/api/list").catch(() => say("Can’t reach your Mac. Is Tailscale on?"));

    function dayName(h) {
      if (h === today) return "Today";
      const d = new Date(h + "T12:00:00");
      if (isNaN(d)) return h;
      const y = new Date(today + "T12:00:00"); y.setDate(y.getDate() - 1);
      if (d.toDateString() === y.toDateString()) return "Yesterday";
      return d.toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });
    }

    const timer = (what, more) => call("/api/timer", Object.assign({ do: what }, more || {}));
    const clock = s => { s = Math.max(0, Math.round(s)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = s % 60;
      return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(x).padStart(2, "0"); };
    const showing = () => endsAt ? clock((endsAt - Date.now()) / 1000) : clock((Date.now() - beganAt) / 1000);

    // Three short tones when the time runs out. Only with this page open and in front: a phone
    // lets a web page make sound after a tap, and not from the background.
    document.addEventListener("click", () => {
      try { audio = audio || new (window.AudioContext || window.webkitAudioContext)(); audio.resume(); } catch (e) {}
    });
    function ring() {
      if (!audio) return;
      [0, .4, .8, 1.8, 2.2, 2.6].forEach(d => {
        const o = audio.createOscillator(), g = audio.createGain(), t = audio.currentTime + d;
        o.frequency.value = 880; o.connect(g); g.connect(audio.destination);
        g.gain.setValueAtTime(.0001, t); g.gain.exponentialRampToValueAtTime(.5, t + .02); g.gain.exponentialRampToValueAtTime(.0001, t + .32);
        o.start(t); o.stop(t + .34);
      });
    }
    setInterval(() => {
      if (!now) return;
      const el = document.getElementById("clock");
      if (el) el.textContent = showing();
      if (endsAt && Date.now() >= endsAt && !rang) { rang = true; ring(); setTimeout(load, 1500); }
    }, 500);

    const coach = (what, task) => call("/api/coach", { do: what, task });
    function drawNow() {
      const root = document.getElementById("now");
      root.innerHTML = "";
      const add = (cls, text, into) => { const d = document.createElement("div"); d.className = cls; d.textContent = text; (into || root).appendChild(d); return d; };
      const row = into => { const d = document.createElement("div"); d.className = "row"; (into || root).appendChild(d); return d; };
      const button = (into, text, cls, tap) => { const b = document.createElement("button"); b.className = "pill " + cls; b.textContent = text; b.onclick = tap; into.appendChild(b); };
      const mission = (c, into) => { if (!c.mission) return; const m = add("mission", c.mission, into); const dot = document.createElement("span"); dot.className = "dot"; if (c.color) dot.style.borderColor = c.color; m.prepend(dot); };
      // The coach's smallest first move, as on the Mac: "First move: …".
      const first = (text, into) => { const d = add("first", " " + text, into); d.prepend(el("b", "", "First move:")); };
      const sat = c => c.days >= 3 ? " · " + c.days + " days" : "";
      if (now) {
        add("kind", "Now");
        add("task", now.task || (now.focusing ? "Focus session" : endsAt ? "Timer" : "Stopwatch"));
        mission(now);
        add("clock", showing()).id = "clock";
        const r = row();
        if (now.focusing) button(r, "Done", "strong", () => timer("done"));
        if (endsAt) button(r, "+10 min", "", () => timer("more"));
        button(r, "Stop", now.focusing ? "" : "strong", () => timer("stop"));
      } else if (asking) {
        add("kind", "Time’s up");
        add("task", asking.task || "Focus session");
        mission(asking);
        const r = row();
        button(r, "Done", "strong", () => timer("done"));
        button(r, "+10 min", "", () => timer("more"));
        button(r, "Not done", "", () => timer("stop"));
      } else {
        if (next) {
          add("kind", "Next up" + sat(next));
          add("task", next.task);
          mission(next);
          if (next.first) first(next.first);
          const r = row();
          button(r, "▶ Start 25 min", "strong", () => timer("start", { task: next.task, minutes: 25 }));
          if (next.steps >= 2) button(r, "Break down", "", () => coach("breakdown", next.task));
        }
        const r = row();
        const s = document.createElement("span"); s.textContent = "Timer"; r.appendChild(s);
        for (const m of presets) button(r, m >= 60 && m % 60 === 0 ? m / 60 + " h" : String(m), "small", () => timer("start", { minutes: m }));
        button(r, "Stopwatch", "small", () => timer("stopwatch"));
      }
      // The to-do that has sat longest: said plainly, with a way to shrink it or let it go.
      if (stale && !now && !asking) {
        const box = el("div", "stale"); root.appendChild(box);
        add("kind", "Sitting " + stale.days + " days", box);
        add("task", stale.task, box);
        if (stale.first) first(stale.first, box);
        if (stale.why) add("why", stale.why, box);
        const r = row(box);
        if (stale.steps >= 2) button(r, "Break down", "small", () => coach("breakdown", stale.task));
        button(r, "Drop", "small", () => { if (confirm("Cross “" + stale.task + "” off without doing it?")) coach("drop", stale.task); });
      }
      root.hidden = false;
    }

    function draw() {
      drawNow();
      const root = document.getElementById("list");
      root.innerHTML = "";
      document.getElementById("showDone").textContent = showDone ? "Hide done" : "Show done";
      const group = document.getElementById("group");
      group.hidden = !missions.length;
      group.textContent = byMission ? "By day" : "By mission";
      let section = null, any = false;
      let sections = [];
      lines.forEach((raw, i) => {
        const t = raw.trim();
        if (t.startsWith("#")) { section = { name: t.replace(/^#+\s*/, ""), items: [] }; sections.push(section); return; }
        const m = t.match(/^- \[( |x|X|-)\] (.*)$/);
        if (!m) return;
        if (!section) { section = { name: "", items: [] }; sections.push(section); }
        const state = m[1] === " " ? "open" : m[1] === "-" ? "dropped" : "done";
        section.items.push({ i, raw, state, text: m[2] });
      });
      if (byMission && missions.length) {
        const all = sections.flatMap(s => s.items);
        sections = missions.map(m => ({ name: m.name, color: m.color, mission: true, items: all.filter(it => labels[it.i] === m.name) }));
        sections.push({ name: "Not sorted yet", mission: true, items: all.filter(it => !missions.some(m => m.name === labels[it.i])) });
      }
      for (const s of sections) {
        const shown = s.items.filter(it => showDone || it.state === "open");
        if (!shown.length) continue;
        any = true;
        const h = document.createElement("h2"); h.textContent = s.mission ? s.name : dayName(s.name);
        if (s.mission) { const dot = document.createElement("span"); dot.className = "dot"; if (s.color) dot.style.borderColor = s.color; h.prepend(dot); }
        root.appendChild(h);
        const ul = document.createElement("ul");
        for (const it of shown) {
          const li = document.createElement("li"); li.className = it.state;
          const box = document.createElement("button"); box.className = "box"; box.setAttribute("aria-label", "Tick");
          box.onclick = () => { if (it.state !== "dropped") call("/api/tick", { line: it.i, was: it.raw }); };
          const text = document.createElement("div"); text.className = "text"; text.textContent = it.text;
          text.onclick = () => edit(text, it);
          li.append(box, text);
          if (it.state === "open" && !now) {
            const go = document.createElement("button"); go.className = "go"; go.textContent = "▶"; go.setAttribute("aria-label", "Start 25 minutes on this");
            go.onclick = () => timer("start", { task: it.text, minutes: 25 });
            li.append(go);
          }
          ul.appendChild(li);
        }
        root.appendChild(ul);
      }
      if (!any) { const p = document.createElement("p"); p.className = "empty"; p.textContent = "Nothing open. Add something below."; root.appendChild(p); }
    }

    function edit(el, it) {
      if (editing !== null) return;
      editing = it.i;
      const input = document.createElement("input");
      input.value = it.text; input.enterKeyHint = "done";
      el.textContent = ""; el.appendChild(input); input.focus();
      let finished = false;
      const finish = async (save) => {
        if (finished) return; finished = true;
        editing = null;
        const v = input.value.trim();
        if (!save || v === it.text) { draw(); return; }
        if (!v) {
          if (confirm("Delete “" + it.text + "”?")) await call("/api/delete", { line: it.i, was: it.raw }); else draw();
          return;
        }
        await call("/api/edit", { line: it.i, was: it.raw, text: v });
      };
      input.onkeydown = e => { if (e.key === "Enter") finish(true); if (e.key === "Escape") finish(false); };
      input.onblur = () => finish(true);
    }

    document.getElementById("add").onsubmit = async e => {
      e.preventDefault();
      const input = document.getElementById("addText"), v = input.value.trim();
      if (!v) return;
      input.value = "";
      if (tab !== "today") {
        // From the Geeta tab the question is about the chapter and verse open there, in a chat of its own.
        const about = tab === "gita" && g ? { chapter: g.chapter, verse: g.verse.n, new: true } : {};
        input.blur();
        const d = await call("/api/ask", Object.assign({ text: v }, about));
        if (d && d.turns) { asked = { q: v, had: d.turns.length, until: Date.now() + 60000 }; chats = null; tab = "chat"; localStorage.setItem("tab", tab); drawTabs(); gotChat(d, true); }
        return;
      }
      const r = await call("/api/add", { text: v });
      if (r && r.said) say(r.said);
    };
    document.getElementById("group").onclick = () => { byMission = !byMission; localStorage.setItem("byMission", byMission ? "1" : "0"); draw(); };
    document.getElementById("print").onclick = async () => {
      if (!confirm("Print the list on your Mac’s printer?")) return;
      say("Sending…");
      const r = await call("/api/print", {});
      if (r && r.said) say(r.said);
    };
    document.getElementById("showDone").onclick = () => { showDone = !showDone; localStorage.setItem("showDone", showDone ? "1" : "0"); draw(); };
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) return;
      load(); if (tab === "chat") loadChat();
      if (tab === "projects") loadProjects(); else if (tab === "week") loadWeek(true); else if (tab === "meetings") loadMeetings();
      // Read on the Mac meanwhile: come back to where they got to there. Not mid-note.
      if (tab === "gita" && document.activeElement.tagName !== "TEXTAREA") loadGita();
      // Only the note shown below is read again; what is being written stays as it is.
      if (tab === "journal") loadJournal(jDate);
    });
    setInterval(() => { if (!document.hidden) load(); }, 15000);
    drawTabs();
    load().then(() => { if (tab !== "today") loadTab(true); });
    </script>
    </body></html>
    """#
}
