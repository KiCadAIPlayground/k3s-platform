// Creates/updates the Homarr board "k3s" (gedicke.dev platform) straight in the SQLite DB (Homarr v2.14.0 schema).
// Idempotent: stable ids; a re-run upserts the apps and REBUILDS this board's sections/items/layouts
// (manual edits to the k3s board are overwritten). Other boards are never touched.
// Run inside the pod: node - < board-k3s.js   (DB_URL env, default /appdata/db.sqlite)
const D = require("better-sqlite3");
const db = new D(process.env.DB_URL || "/appdata/db.sqlite");
db.pragma("busy_timeout = 10000");
db.pragma("foreign_keys = ON");

// icon: a dashboard-icons name, or a full URL where dashboard-icons has none (simple-icons, GitHub avatars)
const ICON = (n) => n.startsWith("http") ? n : `https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/${n}.svg`;
const SI = (n) => `https://cdn.jsdelivr.net/npm/simple-icons@13.0.0/icons/${n}.svg`;
// [id, name, description, icon, href]
const GROUPS = [
  ["Platform", [
    ["rancher", "Rancher", "Cluster management", "rancher", "https://rancher.gedicke.dev"],
    ["openbao", "OpenBao", "Secrets", "openbao", "https://openbao.gedicke.dev"],
    ["grafana", "Grafana", "Metrics and logs", "grafana", "https://grafana.gedicke.dev"],
    ["agentgateway", "agentgateway", "MCP gateway UI (read-only)", "https://github.com/agentgateway.png", "https://agentgateway.gedicke.dev/ui/"],
    ["homarr", "Homarr", "This dashboard", "homarr", "https://home.gedicke.dev"],
  ]],
  ["Docs", [
    ["wikijs", "Wiki.js", "Documentation wiki", "wikijs", "https://docs.gedicke.dev"],
    ["site", "Docs site", "MkDocs site", "mkdocs", "https://site.gedicke.dev"],
    ["architecture", "Architecture", "LikeC4 models", "diagrams-net", "https://architecture.gedicke.dev"],
    ["landscape", "Landscape", "Platform landscape", "kubernetes", "https://landscape.gedicke.dev"],
    ["zensical", "Zensical site", "Docs site (Zensical)", "https://github.com/zensical.png", "https://zensical.gedicke.dev"],
    ["kroki", "Kroki", "Diagram rendering", "https://github.com/yuzutech.png", "https://kroki.gedicke.dev"],
    ["d2", "D2 playground", "Write and render D2 diagrams", "https://github.com/terrastruct.png", "https://d2.gedicke.dev"],
  ]],
  ["Tools", [
    ["kicad", "KiCad", "Shared KiCad desktop", SI("kicad"), "https://kicad.gedicke.dev"],
    ["solidcraft", "SolidCraft", "3D CAD in the browser", "https://github.com/tangency-labs.png", "https://solidcraft.gedicke.dev"],
    ["code", "code-server", "VS Code in the browser", "vscode", "https://code.gedicke.dev"],
    ["partdb", "Part-DB", "Parts inventory", "part-db", "https://partdb.gedicke.dev"],
    ["inventree", "InvenTree", "Inventory and PLM", "inventree", "https://inventree.gedicke.dev"],
    ["netbox", "NetBox", "Infrastructure inventory", "netbox", "https://netbox.gedicke.dev"],
    ["logseq", "Logseq", "Notes (desktop)", "logseq", "https://logseq.gedicke.dev"],
    ["notes", "Logseq web", "Notes (web app)", "logseq", "https://notes.gedicke.dev"],
    ["pcm", "KiCad PCM", "Team KiCad plugin repository", SI("kicad"), "https://pcm.gedicke.dev"],
  ]],
  ["External", [
    ["github", "GitHub", "KiCadAIPlayground org", SI("github"), "https://github.com/KiCadAIPlayground"],
    ["claude", "Claude", "Claude Code on the web", "claude-ai", "https://claude.ai/code"],
    ["hetzner", "Hetzner Console", "Cloud console", "hetzner", "https://console.hetzner.com"],
    ["cloudflare", "Cloudflare", "DNS and tunnels", "cloudflare", "https://dash.cloudflare.com"],
    ["apicenter", "API Center", "Azure API Center portal", "microsoft-azure", "https://apic-k3s.portal.swedencentral.azure-apicenter.ms"],
  ]],
];

const BOARD = "k3s-board", ROOT = "k3s-sec-root", BASE = "k3s-layout-base", MOBILE = "k3s-layout-mobile";
const layouts = [{ id: BASE, name: "Base", cols: 10, bp: 768, role: "base" }, { id: MOBILE, name: "Mobile", cols: 3, bp: 0, role: "mobile" }];
const so = (o) => JSON.stringify({ json: o });
const welcome = "<h2>gedicke.dev platform</h2><p>Entry point to the k3s platform: cluster, docs and tools. Tiles open in a new tab.</p>";

db.transaction(() => {
  // refuse to run against a DB without the expected tables
  for (const t of ["board", "layout", "section", "section_layout", "item", "item_layout", "app", "boardGroupPermission", "group"])
    if (!db.prepare("select 1 from sqlite_master where name = ?").get(t)) throw new Error("missing table " + t);

  // wipe this board's content (children first; also fine without cascade)
  db.prepare("delete from item_layout where item_id in (select id from item where board_id = ?)").run(BOARD);
  db.prepare("delete from item where board_id = ?").run(BOARD);
  db.prepare("delete from section_layout where section_id in (select id from section where board_id = ?)").run(BOARD);
  db.prepare("delete from section where board_id = ?").run(BOARD);
  db.prepare("delete from layout where board_id = ?").run(BOARD);

  db.prepare("insert into board (id, name, page_title) values (?, 'k3s', 'gedicke.dev platform') on conflict(id) do update set name = 'k3s', page_title = 'gedicke.dev platform'").run(BOARD);
  const addLayout = db.prepare("insert into layout (id, name, board_id, column_count, left_gutter_column_count, right_gutter_column_count, breakpoint, role) values (?, ?, ?, ?, 0, 0, ?, ?)");
  for (const l of layouts) addLayout.run(l.id, l.name, BOARD, l.cols, l.bp, l.role);
  db.prepare("insert into section (id, board_id, kind, x_offset, y_offset, name, options) values (?, ?, 'empty', 0, 0, null, '{\"json\": {}}')").run(ROOT, BOARD);

  const addApp = db.prepare("insert into app (id, name, description, icon_url, href) values (?, ?, ?, ?, ?) on conflict(id) do update set name = excluded.name, description = excluded.description, icon_url = excluded.icon_url, href = excluded.href");
  const addItem = db.prepare("insert into item (id, board_id, kind, options, advanced_options) values (?, ?, ?, ?, '{\"json\": {}}')");
  const addIL = db.prepare("insert into item_layout (item_id, section_id, layout_id, x_offset, y_offset, width, height) values (?, ?, ?, ?, ?, ?, ?)");
  const addSec = db.prepare("insert into section (id, board_id, kind, x_offset, y_offset, name, options) values (?, ?, 'container', null, null, null, ?)");
  const addSL = db.prepare("insert into section_layout (section_id, layout_id, parent_section_id, x_offset, y_offset, width, height) values (?, ?, ?, ?, ?, ?, ?)");

  // top row: clock + welcome notebook
  const top = [
    ["k3s-item-clock", "clock", {}, { [BASE]: [0, 0, 3, 2], [MOBILE]: [0, 0, 3, 1] }],
    ["k3s-item-welcome", "notebook", { showToolbar: false, allowReadOnlyCheck: false, content: welcome }, { [BASE]: [3, 0, 7, 2], [MOBILE]: [0, 1, 3, 2] }],
  ];
  for (const [id, kind, opts, pos] of top) {
    addItem.run(id, BOARD, kind, so(opts));
    for (const l of layouts) addIL.run(id, ROOT, l.id, ...pos[l.id]);
  }

  // category containers: base = 2x2 grid of 5-column boxes, mobile = full-width stack
  let mobileY = 3;
  GROUPS.forEach(([title, apps], gi) => {
    const sid = "k3s-sec-" + title.toLowerCase();
    addSec.run(sid, BOARD, so({ title, customCssClasses: [], borderColor: "", showLabel: true, collapsible: false, showOpenAll: false, scrollable: false, autoExpand: { enabled: false, itemId: null, inactiveDisplay: "collapsed", fitToContent: false } }));
    addSL.run(sid, BASE, ROOT, (gi % 2) * 5, 2 + Math.floor(gi / 2) * 2, 5, 2);
    const mRows = Math.ceil(apps.length / 3), mh = mRows + 1;
    addSL.run(sid, MOBILE, ROOT, 0, mobileY, 3, mh);
    mobileY += mh;
    apps.forEach(([key, name, desc, icon, href], i) => {
      const appId = "k3s-app-" + key, itemId = "k3s-item-" + key;
      addApp.run(appId, name, desc, ICON(icon), href);
      addItem.run(itemId, BOARD, "app", so({ appId, openIn: "newTab", showTitle: true }));
      addIL.run(itemId, sid, BASE, i % 5, Math.floor(i / 5), 1, 1);
      addIL.run(itemId, sid, MOBILE, i % 3, Math.floor(i / 3), 1, 1);
    });
  });

  // permissions + home board
  const grp = db.prepare("select id from `group` where name = ?");
  const addPerm = db.prepare("insert into boardGroupPermission (board_id, group_id, permission) values (?, ?, 'view') on conflict do nothing");
  for (const g of ["homarr.user", "homarr.admin"]) {
    const row = grp.get(g);
    if (!row) { console.warn("group missing, skipped:", g); continue; }
    addPerm.run(BOARD, row.id);
    db.prepare("update `group` set home_board_id = ? where id = ?").run(BOARD, row.id);
  }
})();

console.log(JSON.stringify({
  boards: db.prepare("select name from board").all().map((r) => r.name),
  items: db.prepare("select count(*) c from item where board_id = ?").get(BOARD).c,
  containers: db.prepare("select count(*) c from section where board_id = ? and kind = 'container'").get(BOARD).c,
  apps: db.prepare("select count(*) c from app where id like 'k3s-app-%'").get().c,
  perms: db.prepare("select g.name from boardGroupPermission p join `group` g on g.id = p.group_id where p.board_id = ?").all(BOARD).map((r) => r.name),
  homes: db.prepare("select name from `group` where home_board_id = ?").all(BOARD).map((r) => r.name),
}));
