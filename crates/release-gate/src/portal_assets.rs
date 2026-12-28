//! Zero-network static HTML/CSS/JS/README templates for the offline documentation portal (G38a/G38b).

/// Strict CSP header blocking all external network, font, iframe, and XHR/fetch connections.
pub(crate) const PORTAL_CSP: &str = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'none'; font-src 'none'; base-uri 'none'; form-action 'none';";

/// Self-contained HTML shell opened directly via `file://` (including paths with spaces).
pub(crate) const PORTAL_INDEX_HTML: &str = r#"<!doctype html>
<html lang="ru">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'none'; font-src 'none'; base-uri 'none'; form-action 'none';">
  <title>Axioma ERP SDK — Портал документации (offline)</title>
  <link rel="stylesheet" href="./portal.css">
</head>
<body>
  <header id="portal-header" class="portal-header">
    <div class="brand-row">
      <h1>Axioma ERP SDK</h1>
      <span id="offline-badge" class="badge">offline · 0 external</span>
      <span id="snapshot-badge" class="badge muted"></span>
    </div>
    <div class="controls-row" role="region" aria-label="Выбор установленной версии">
      <label>Продукт
        <select id="sel-product" data-testid="sel-product">
          <option value="aifina">aifina</option>
          <option value="airesto">airesto</option>
        </select>
      </label>
      <label>Выпуск
        <select id="sel-release" data-testid="sel-release">
          <option value="A2">A2</option>
          <option value="A1">A1</option>
          <option value="R5">R5</option>
          <option value="R4">R4</option>
          <option value="latest">latest (отказ)</option>
        </select>
      </label>
      <label>Язык
        <select id="sel-lang" data-testid="sel-lang">
          <option value="ru">ru</option>
          <option value="en">en</option>
          <option value="fr">fr (отказ)</option>
        </select>
      </label>
      <label>Среда
        <select id="sel-env" data-testid="sel-env">
          <option value="sandbox">sandbox</option>
          <option value="offline">offline</option>
          <option value="local_dev">local_dev</option>
          <option value="staging">staging</option>
        </select>
      </label>
      <button id="btn-back" type="button" data-testid="btn-back">Назад</button>
      <button id="btn-rollback" type="button" data-testid="btn-rollback">Откат редакции</button>
    </div>
    <div id="header-meta" class="meta-row" data-testid="header-meta"></div>
    <div id="notice-bar" class="notice-bar" role="status" aria-live="polite" hidden data-testid="notice-bar"></div>
  </header>

  <main id="portal-main" class="portal-main">
    <section id="missing-index-panel" class="error-panel" hidden data-testid="missing-index-panel"></section>

    <section class="toolbar" aria-label="Поиск и закладка">
      <form id="search-form" class="tool-group">
        <input id="search-input" type="search" placeholder="Поиск: Куратор, Окно, ent.order.save, pickup_counter" data-testid="search-input">
        <button id="btn-search" type="submit" data-testid="btn-search">Найти</button>
        <button id="btn-inject-stale" type="button" data-testid="btn-inject-stale">Тест: устаревший ответ</button>
      </form>
      <form id="bookmark-form" class="tool-group">
        <input id="bookmark-input" type="text" placeholder="Закладка: bookmark://aifina/v1/ent.order.save" data-testid="bookmark-input">
        <button id="btn-open-bookmark" type="submit" data-testid="btn-open-bookmark">Открыть закладку</button>
      </form>
    </section>

    <section id="view-container" class="content-grid">
      <aside class="sidebar">
        <h2>Начать за один сеанс</h2>
        <div id="first-session-list" class="card-list" data-testid="first-session-list"></div>
        <h2>Общие разделы (E)</h2>
        <div id="sections-list" class="card-list" data-testid="sections-list"></div>
      </aside>
      <section class="workspace">
        <div id="search-results" class="panel" data-testid="search-results"></div>
        <div id="detail-panel" class="panel" data-testid="detail-panel"></div>
        <div id="limitations-panel" class="panel muted-panel" data-testid="limitations-panel"></div>
      </section>
    </section>
  </main>

  <script src="./search-index.js"></script>
  <script src="./portal.js"></script>
</body>
</html>
"#;

/// Local zero-external-font stylesheet for the offline portal.
pub(crate) const PORTAL_CSS: &str = r#":root {
  color-scheme: light;
  --bg: #f5f7fa;
  --surface: #ffffff;
  --border: #d5dce6;
  --text: #1b2430;
  --muted: #526071;
  --accent: #0f5ea8;
  --warn-bg: #fff5e6;
  --warn-border: #d9822b;
  --err-bg: #fdecea;
  --err-border: #c23030;
  --ok-bg: #e8f5ee;
  --ok-border: #1e7f4e;
}
* { box-sizing: border-box; }
body {
  margin: 0;
  font-family: system-ui, -apple-system, sans-serif;
  background: var(--bg);
  color: var(--text);
  line-height: 1.45;
}
.portal-header {
  background: var(--surface);
  border-bottom: 1px solid var(--border);
  padding: 12px 20px;
}
.brand-row, .controls-row, .meta-row, .tool-group {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  align-items: center;
}
.brand-row h1 { font-size: 18px; margin: 0 8px 0 0; }
.badge {
  font-size: 12px;
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--ok-bg);
  border: 1px solid var(--ok-border);
}
.badge.muted { background: var(--bg); border-color: var(--border); color: var(--muted); }
.controls-row { margin-top: 10px; }
.controls-row label { display: inline-flex; gap: 6px; align-items: center; font-size: 13px; color: var(--muted); }
select, input, button {
  font: inherit;
  font-size: 13px;
  padding: 5px 8px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--surface);
  color: var(--text);
}
button { cursor: pointer; }
button:hover { border-color: var(--accent); }
.meta-row { margin-top: 8px; font-size: 12px; color: var(--muted); }
.notice-bar {
  margin-top: 10px;
  padding: 8px 12px;
  border-radius: 6px;
  background: var(--warn-bg);
  border: 1px solid var(--warn-border);
  font-size: 13px;
}
.notice-bar.error { background: var(--err-bg); border-color: var(--err-border); }
.portal-main { padding: 16px 20px; max-width: 1280px; margin: 0 auto; }
.toolbar { display: flex; flex-wrap: wrap; gap: 12px; margin-bottom: 16px; }
.tool-group input { min-width: 260px; }
.content-grid { display: grid; grid-template-columns: 320px 1fr; gap: 16px; }
@media (max-width: 860px) { .content-grid { grid-template-columns: 1fr; } }
.sidebar h2 { font-size: 14px; margin: 12px 0 8px; }
.card-list { display: flex; flex-direction: column; gap: 8px; }
.card, .panel {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 8px;
  padding: 12px;
}
.card { font-size: 13px; }
.card strong { display: block; margin-bottom: 4px; }
.panel { margin-bottom: 12px; }
.muted-panel { color: var(--muted); font-size: 12px; }
.error-panel {
  background: var(--err-bg);
  border: 1px solid var(--err-border);
  border-radius: 8px;
  padding: 14px;
  margin-bottom: 16px;
}
.result-item {
  border-top: 1px solid var(--border);
  padding-top: 10px;
  margin-top: 10px;
}
.result-item:first-child { border-top: 0; padding-top: 0; margin-top: 0; }
.link-row { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 6px; }
.tag { font-size: 11px; padding: 2px 6px; border-radius: 4px; background: var(--bg); border: 1px solid var(--border); }
.tag.pending { background: var(--warn-bg); border-color: var(--warn-border); }
pre.code-box {
  background: #f0f3f7;
  padding: 10px;
  border-radius: 6px;
  overflow-x: auto;
  font-size: 12px;
}
"#;

/// Vanilla ES2020 DOM portal runtime (zero network APIs, strict stale-response & version pinning).
pub(crate) const PORTAL_JS: &str = r##"(function () {
  "use strict";

  var FORBIDDEN_REFS = { latest: true, main: true, master: true, head: true };
  var ALLOWED_ENVS = { sandbox: true, offline: true, local_dev: true, staging: true };
  var DEFAULT_PROFILES = {
    "aifina:A1": "aifina-A1-linux-x64-rust",
    "aifina:A2": "aifina-A2-linux-x64-rust",
    "airesto:R4": "airesto-R4-linux-x64-rust",
    "airesto:R5": "airesto-R5-linux-x64-rust"
  };

  function el(tag, text, cls) {
    var node = document.createElement(tag);
    if (text !== undefined && text !== null) node.textContent = String(text);
    if (cls) node.className = cls;
    return node;
  }

  function clear(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }

  function normSearch(input) {
    if (!input) return "";
    return String(input).normalize("NFC").toLowerCase().trim();
  }

  function isMutable(value) {
    var v = normSearch(value);
    return Boolean(
      FORBIDDEN_REFS[v] ||
      v.indexOf("/latest") >= 0 ||
      v.indexOf("/main") >= 0 ||
      v.indexOf("@latest") >= 0 ||
      v.indexOf("@main") >= 0
    );
  }

  function encodeRelativePath(rel) {
    return String(rel).split("/").map(encodeURIComponent).join("/");
  }

  var idx = window.__AXIOMA_SEARCH_INDEX__;
  var missingPanel = document.getElementById("missing-index-panel");
  var noticeBar = document.getElementById("notice-bar");
  var selProduct = document.getElementById("sel-product");
  var selRelease = document.getElementById("sel-release");
  var selLang = document.getElementById("sel-lang");
  var selEnv = document.getElementById("sel-env");
  var searchInput = document.getElementById("search-input");
  var bookmarkInput = document.getElementById("bookmark-input");
  var headerMeta = document.getElementById("header-meta");
  var snapshotBadge = document.getElementById("snapshot-badge");
  var firstSessionList = document.getElementById("first-session-list");
  var sectionsList = document.getElementById("sections-list");
  var searchResults = document.getElementById("search-results");
  var detailPanel = document.getElementById("detail-panel");
  var limitationsPanel = document.getElementById("limitations-panel");

  function showNotice(msg, isError) {
    noticeBar.textContent = msg;
    noticeBar.className = isError ? "notice-bar error" : "notice-bar";
    noticeBar.hidden = false;
  }

  function clearNotice() {
    noticeBar.hidden = true;
    noticeBar.textContent = "";
  }

  if (!idx || !Array.isArray(idx.entries) || !idx.snapshotId || idx.schemaVersion !== 1) {
    missingPanel.hidden = false;
    missingPanel.appendChild(el("strong", "OFFLINE_INDEX_MISSING: локальный поисковый индекс search-index.js не найден или повреждён."));
    missingPanel.appendChild(el("p", "Ожидаемый файл: ./search-index.js (без сетевых запросов и без перехода на latest). Восстановите полный комплект и перезагрузите страницу."));
    showNotice("Поиск отключён: отсутствует ./search-index.js (внешних запросов: 0).", true);
    document.getElementById("btn-search").disabled = true;
    document.getElementById("btn-open-bookmark").disabled = true;
    document.getElementById("btn-inject-stale").disabled = true;
    window.__AXIOMA_PORTAL__ = {
      status: "missing_index",
      externalRequests: 0,
      diagnosticCode: "OFFLINE_INDEX_MISSING"
    };
    return;
  }

  var defaultProduct = idx.defaultProduct || "aifina";
  var defaultRelease = idx.defaultRelease || "A2";
  var defaultHostProfile = DEFAULT_PROFILES[defaultProduct + ":" + defaultRelease] || "aifina-A2-linux-x64-rust";
  var defaultLanguage = idx.defaultLanguage || "ru";
  var defaultEnv = "offline";

  var state = {
    product: defaultProduct,
    sdkRelease: defaultRelease,
    hostProfile: defaultHostProfile,
    language: defaultLanguage,
    env: defaultEnv,
    route: "home",
    entryId: null,
    sectionId: null,
    draftQuery: "",
    requestSeq: 1,
    rejectedStaleCount: 0,
    lastSearchHits: [],
    previousSelection: null,
    historyStack: []
  };

  function resetToDefaults() {
    state.product = defaultProduct;
    state.sdkRelease = defaultRelease;
    state.hostProfile = defaultHostProfile;
    state.language = defaultLanguage;
    state.env = defaultEnv;
    state.route = "home";
    state.entryId = null;
    state.sectionId = null;
    state.draftQuery = "";
  }

  function snapshotHash() {
    var params = new URLSearchParams();
    params.set("product", state.product);
    params.set("release", state.sdkRelease);
    params.set("profile", state.hostProfile);
    params.set("lang", state.language);
    params.set("env", state.env);
    params.set("route", state.route);
    if (state.entryId) params.set("entry", state.entryId);
    if (state.sectionId) params.set("section", state.sectionId);
    if (state.draftQuery) params.set("q", state.draftQuery);
    return "#" + params.toString();
  }

  function saveHistoryFrame() {
    state.historyStack.push({
      product: state.product,
      sdkRelease: state.sdkRelease,
      hostProfile: state.hostProfile,
      language: state.language,
      env: state.env,
      route: state.route,
      entryId: state.entryId,
      sectionId: state.sectionId,
      draftQuery: state.draftQuery
    });
  }

  function commitHistoryHash() {
    window.history.pushState({ depth: state.historyStack.length }, "", snapshotHash());
  }

  function replaceHistoryHash() {
    window.history.replaceState({ depth: state.historyStack.length }, "", snapshotHash());
  }

  function applyHash() {
    var raw = window.location.hash ? window.location.hash.slice(1) : "";
    if (!raw) {
      resetToDefaults();
      return;
    }
    var p = new URLSearchParams(raw);
    var prod = p.get("product");
    var rel = p.get("release");
    var lang = p.get("lang");
    var env = p.get("env");
    if (rel && isMutable(rel)) {
      showNotice("Запрещена изменяемая ссылка `" + rel + "`; сохранён выпуск " + state.sdkRelease + ".", true);
      return;
    }
    if (lang && idx.supportedDocLanguages.indexOf(lang) < 0) {
      showNotice("Неподдерживаемый язык `" + lang + "`; доступные: " + idx.supportedDocLanguages.join(", ") + ". Сохранён " + state.language + ".", true);
      return;
    }
    if (prod && rel && DEFAULT_PROFILES[prod + ":" + rel]) {
      state.product = prod;
      state.sdkRelease = rel;
      state.hostProfile = DEFAULT_PROFILES[prod + ":" + rel];
    }
    if (lang && idx.supportedDocLanguages.indexOf(lang) >= 0) state.language = lang;
    if (env && ALLOWED_ENVS[env]) state.env = env;
    state.route = p.get("route") || "home";
    state.entryId = p.get("entry") || null;
    state.sectionId = p.get("section") || null;
    state.draftQuery = p.get("q") || "";
  }

  function availableReleasesFor(product) {
    var seen = {};
    idx.entries.forEach(function (e) {
      if (e.product === product) seen[e.sdkRelease] = true;
    });
    return Object.keys(seen).sort();
  }

  function findEntryById(id) {
    for (var i = 0; i < idx.entries.length; i += 1) {
      if (idx.entries[i].entryId === id) return idx.entries[i];
    }
    return null;
  }

  function syncControls() {
    selProduct.value = state.product;
    selRelease.value = state.sdkRelease;
    selLang.value = state.language;
    selEnv.value = state.env;
    searchInput.value = state.draftQuery;
  }

  function renderHeader() {
    snapshotBadge.textContent = idx.snapshotId + " · sha256:" + idx.payloadSha256.slice(0, 12);
    headerMeta.textContent =
      "product=" + state.product +
      " | release=" + state.sdkRelease +
      " | profile=" + state.hostProfile +
      " | lang=" + state.language +
      " | env=" + state.env +
      " | route=" + state.route +
      " | seq=" + state.requestSeq +
      " | rejectedStale=" + state.rejectedStaleCount;
  }

  function renderSidebar() {
    clear(firstSessionList);
    idx.firstSessionEntries.forEach(function (item) {
      var card = el("div", null, "card");
      card.appendChild(el("strong", state.language === "en" ? item.titleEn : item.titleRu));
      card.appendChild(el("div", "Роль: " + item.role + " · " + item.resultLocation));
      card.appendChild(el("div", "Ограничение: " + item.releaseLimit, "tag"));
      var btn = el("button", "Открыть раздел");
      btn.type = "button";
      btn.addEventListener("click", function () {
        var targetSec = String(item.workingExampleRef || "").replace("index_binding:", "");
        saveHistoryFrame();
        state.route = "section";
        state.sectionId = targetSec;
        state.entryId = null;
        commitHistoryHash();
        renderAll();
      });
      card.appendChild(btn);
      firstSessionList.appendChild(card);
    });

    clear(sectionsList);
    idx.sections.forEach(function (sec) {
      var card = el("div", null, "card");
      card.appendChild(el("strong", state.language === "en" ? sec.titleEn : sec.titleRu));
      card.appendChild(el("div", state.language === "en" ? sec.summaryEn : sec.summaryRu));
      var btn = el("button", "Перейти");
      btn.type = "button";
      btn.addEventListener("click", function () {
        saveHistoryFrame();
        state.route = "section";
        state.sectionId = sec.sectionId;
        state.entryId = null;
        commitHistoryHash();
        renderAll();
      });
      card.appendChild(btn);
      sectionsList.appendChild(card);
    });
  }

  function matchEntries(query) {
    var q = normSearch(query);
    return idx.entries.filter(function (e) {
      if (e.product !== state.product) return false;
      if (e.sdkRelease !== state.sdkRelease) return false;
      if (e.hostProfile !== state.hostProfile) return false;
      if (e.language !== state.language) return false;
      if (!q) return true;
      return e.searchTokens.some(function (t) { return t.indexOf(q) >= 0; });
    });
  }

  function openEntryView(entry, routeKind) {
    saveHistoryFrame();
    state.route = routeKind;
    state.entryId = entry.entryId;
    state.sectionId = null;
    commitHistoryHash();
    renderAll();
  }

  function renderSearchPanel() {
    clear(searchResults);
    var hits = matchEntries(state.draftQuery);
    state.lastSearchHits = hits;
    searchResults.appendChild(el("h2", "Автономный поиск (" + state.product + " · " + state.sdkRelease + " · " + state.language + ") — найдено: " + hits.length));
    if (hits.length === 0) {
      searchResults.appendChild(el("p", "В выбранной версии `" + state.product + "/" + state.sdkRelease + "/" + state.language + "` совпадений нет. Переход на latest или чужой продукт запрещён."));
      return;
    }
    hits.forEach(function (entry) {
      var box = el("div", null, "result-item");
      box.setAttribute("data-entry-id", entry.entryId);
      box.appendChild(el("strong", entry.displayTitle + " (" + entry.operationKey + ")"));
      box.appendChild(el("div", entry.canonicalUri + " · support=" + entry.supportState + " · article=" + entry.articleVersion));
      box.appendChild(el("div", "Ограничение: " + entry.limitationReason, entry.supportState === "pending" ? "tag pending" : "tag"));
      var links = el("div", null, "link-row");
      var btnArt = el("button", "Статья");
      btnArt.type = "button";
      btnArt.setAttribute("data-testid", "open-article-" + entry.entryId);
      btnArt.addEventListener("click", function () { openEntryView(entry, "article"); });
      var btnSchema = el("button", "Схема");
      btnSchema.type = "button";
      btnSchema.setAttribute("data-testid", "open-schema-" + entry.entryId);
      btnSchema.addEventListener("click", function () { openEntryView(entry, "schema"); });
      var btnSource = el("button", "Исходник");
      btnSource.type = "button";
      btnSource.setAttribute("data-testid", "open-source-" + entry.entryId);
      btnSource.addEventListener("click", function () { openEntryView(entry, "source"); });
      links.appendChild(btnArt);
      links.appendChild(btnSchema);
      links.appendChild(btnSource);
      box.appendChild(links);
      searchResults.appendChild(box);
    });
  }

  function renderDetailPanel() {
    clear(detailPanel);
    if (state.route === "section" && state.sectionId) {
      var sec = idx.sections.filter(function (s) { return s.sectionId === state.sectionId; })[0];
      if (!sec) {
        detailPanel.appendChild(el("p", "Раздел не найден."));
        return;
      }
      detailPanel.appendChild(el("h2", state.language === "en" ? sec.titleEn : sec.titleRu));
      detailPanel.appendChild(el("p", state.language === "en" ? sec.summaryEn : sec.summaryRu));
      detailPanel.appendChild(el("div", "Источник E: " + sec.sharedSourceRef + " · sha256=" + sec.sharedSourceSha256, "tag"));
      detailPanel.appendChild(el("p", "Привязанные записи продукта в текущей версии: " + state.lastSearchHits.length));
      return;
    }

    var entry = state.entryId ? findEntryById(state.entryId) : state.lastSearchHits[0] || null;
    if (!entry) {
      detailPanel.appendChild(el("h2", "Детали"));
      detailPanel.appendChild(el("p", "Выберите запись из поиска или откройте старую закладку."));
      return;
    }

    detailPanel.appendChild(el("h2", "[" + state.route + "] " + entry.displayTitle + " · " + entry.sdkRelease));
    detailPanel.appendChild(el("div", "URI: " + entry.canonicalUri + " | product=" + entry.product + " | lang=" + entry.language + " | env=" + state.env));
    detailPanel.appendChild(el("div", "Ограничения: " + entry.limitationReason));
    if (entry.supportState === "pending") {
      detailPanel.appendChild(el("div", "Статус pending: действие скрыто до подтверждения (activationGranted=false).", "tag pending"));
    }

    var localLinkRow = el("div", null, "link-row");
    if (entry.bundleArticlePath) {
      var aArt = el("a", "Локальная статья");
      aArt.href = encodeRelativePath(entry.bundleArticlePath);
      localLinkRow.appendChild(aArt);
    }
    if (entry.bundleSchemaPath) {
      var aSch = el("a", "Локальная схема");
      aSch.href = encodeRelativePath(entry.bundleSchemaPath);
      localLinkRow.appendChild(aSch);
    }
    if (entry.bundleSourcePath) {
      var aSrc = el("a", "Локальный исходник");
      aSrc.href = encodeRelativePath(entry.bundleSourcePath);
      localLinkRow.appendChild(aSrc);
    }
    detailPanel.appendChild(localLinkRow);

    if (state.route === "schema") {
      detailPanel.appendChild(el("pre", entry.schemaPreview, "code-box"));
    } else if (state.route === "source") {
      detailPanel.appendChild(el("pre", entry.sourcePreview, "code-box"));
    } else {
      detailPanel.appendChild(el("pre", entry.articlePreview, "code-box"));
    }
  }

  function renderLimitations() {
    clear(limitationsPanel);
    limitationsPanel.appendChild(el("strong", "Активные ограничения и совместимость (C0):"));
    var ul = el("ul");
    var entry = state.entryId ? findEntryById(state.entryId) : state.lastSearchHits[0] || null;
    if (entry) {
      ul.appendChild(el("li", "installedRelease: " + entry.sdkRelease + " (" + entry.hostProfile + ")"));
      ul.appendChild(el("li", "articleVersion: " + entry.articleVersion + " · httpBinding: " + (entry.httpBinding ? entry.httpBinding.path : "null (" + entry.httpNaReason + ")")));
      ul.appendChild(el("li", "activationGranted: false · externalRequests: 0"));
      if (entry.extraFacts && entry.extraFacts.length > 0) {
        entry.extraFacts.forEach(function (f) { ul.appendChild(el("li", f)); });
      }
    } else {
      ul.appendChild(el("li", "Выберите запись для просмотра ограничений."));
    }
    limitationsPanel.appendChild(ul);
  }

  function renderAll() {
    syncControls();
    renderHeader();
    renderSidebar();
    renderSearchPanel();
    renderDetailPanel();
    renderLimitations();
  }

  function switchProfile(product, release, lang, env) {
    if (isMutable(release)) {
      var rels = availableReleasesFor(state.product);
      showNotice("MUTABLE_REF_FORBIDDEN: `" + release + "` запрещён. Сохранён " + state.sdkRelease + "; доступные: " + rels.join(", "), true);
      syncControls();
      return false;
    }
    if (idx.supportedDocLanguages.indexOf(lang) < 0) {
      showNotice("UNSUPPORTED_LANGUAGE: `" + lang + "` не поддерживается. Доступные: " + idx.supportedDocLanguages.join(", ") + ". Сохранён " + state.language + ".", true);
      syncControls();
      return false;
    }
    var profKey = product + ":" + release;
    var hostProfile = DEFAULT_PROFILES[profKey];
    if (!hostProfile) {
      showNotice("UNKNOWN_RELEASE: пара `" + profKey + "` отсутствует. Сохранён " + state.product + ":" + state.sdkRelease + ".", true);
      syncControls();
      return false;
    }
    state.previousSelection = {
      product: state.product,
      sdkRelease: state.sdkRelease,
      hostProfile: state.hostProfile,
      language: state.language,
      env: state.env,
      route: state.route,
      entryId: state.entryId,
      sectionId: state.sectionId,
      draftQuery: state.draftQuery
    };
    saveHistoryFrame();
    state.product = product;
    state.sdkRelease = release;
    state.hostProfile = hostProfile;
    state.language = lang;
    state.env = ALLOWED_ENVS[env] ? env : state.env;
    state.entryId = null;
    state.sectionId = null;
    state.route = "home";
    state.requestSeq += 1;
    commitHistoryHash();
    clearNotice();
    renderAll();
    return true;
  }

  function openBookmark(rawKey) {
    var key = String(rawKey || "").trim();
    if (!key) {
      showNotice("Укажите ключ закладки.", true);
      return false;
    }
    if (isMutable(key)) {
      showNotice("MUTABLE_REF_FORBIDDEN: закладка `" + key + "` запрещена. Сохранён профиль " + state.sdkRelease + ".", true);
      return false;
    }
    var matched = idx.entries.filter(function (e) {
      return e.entryId === key || e.operationKey === key || e.legacyKeys.indexOf(key) >= 0;
    });
    if (matched.length === 0) {
      showNotice("UNKNOWN_BOOKMARK: `" + key + "` не найден в снимке " + idx.snapshotId + ".", true);
      return false;
    }
    var sameProduct = matched.filter(function (e) { return e.product === state.product; });
    if (sameProduct.length === 0) {
      var owners = matched.map(function (e) { return e.product; }).join(", ");
      showNotice("PRODUCT_MISMATCH: `" + key + "` принадлежит [" + owners + "], не `" + state.product + "`. Переход в чужую схему запрещён.", true);
      return false;
    }
    var exact = sameProduct.filter(function (e) { return e.legacyKeys.indexOf(key) >= 0 || e.entryId === key; });
    var pool = exact.length > 0 ? exact : sameProduct.filter(function (e) { return e.sdkRelease === state.sdkRelease && e.language === state.language; });
    if (pool.length !== 1) {
      showNotice("AMBIGUOUS_BOOKMARK: `" + key + "` совпал с " + pool.length + " записями; уточните версию.", true);
      return false;
    }
    var target = pool[0];
    saveHistoryFrame();
    state.route = "article";
    state.entryId = target.entryId;
    state.sectionId = null;
    commitHistoryHash();
    clearNotice();
    if (target.sdkRelease !== state.sdkRelease) {
      showNotice("Открыта закреплённая старая закладка " + target.canonicalUri + " (выпуск " + target.sdkRelease + "). Выбранный в шапке профиль " + state.sdkRelease + " сохранён.", false);
    }
    renderAll();
    return true;
  }

  function applySearchResponse(candidate) {
    if (!candidate) return false;
    var reason = null;
    if (candidate.requestSeq < state.requestSeq) reason = "out_of_order_request_seq";
    else if (candidate.snapshotId !== idx.snapshotId) reason = "snapshot_id_mismatch";
    else if (candidate.product !== state.product) reason = "product_mismatch";
    else if (candidate.sdkRelease !== state.sdkRelease) reason = "sdk_release_mismatch";
    else if (candidate.language !== state.language) reason = "language_mismatch";
    else if (candidate.env !== state.env) reason = "env_mismatch";
    if (reason) {
      state.rejectedStaleCount += 1;
      showNotice("STALE_RESPONSE_REJECTED (" + reason + "): старый ответ " + candidate.canonicalUri + " отклонён. Профиль " + state.product + "/" + state.sdkRelease + "/" + state.language + "/" + state.env + " сохранён.", true);
      renderHeader();
      return false;
    }
    return true;
  }

  selProduct.addEventListener("change", function () {
    var nextRel = selProduct.value === "airesto" ? "R5" : "A2";
    switchProfile(selProduct.value, nextRel, state.language, state.env);
  });
  selRelease.addEventListener("change", function () {
    switchProfile(state.product, selRelease.value, state.language, state.env);
  });
  selLang.addEventListener("change", function () {
    switchProfile(state.product, state.sdkRelease, selLang.value, state.env);
  });
  selEnv.addEventListener("change", function () {
    saveHistoryFrame();
    state.env = selEnv.value;
    state.requestSeq += 1;
    commitHistoryHash();
    clearNotice();
    renderAll();
  });

  document.getElementById("search-form").addEventListener("submit", function (ev) {
    ev.preventDefault();
    state.requestSeq += 1;
    state.draftQuery = searchInput.value;
    replaceHistoryHash();
    clearNotice();
    renderAll();
  });

  document.getElementById("bookmark-form").addEventListener("submit", function (ev) {
    ev.preventDefault();
    openBookmark(bookmarkInput.value);
  });

  document.getElementById("btn-inject-stale").addEventListener("click", function () {
    applySearchResponse({
      requestSeq: Math.max(0, state.requestSeq - 1),
      snapshotId: "shared-index-v1-prev-edition",
      product: "aifina",
      sdkRelease: "A1",
      language: "ru",
      env: state.env,
      canonicalUri: "docs://aifina/A1/ru/ent.order.save/v1.0.0"
    });
  });

  document.getElementById("btn-back").addEventListener("click", function () {
    if (state.historyStack.length === 0) {
      showNotice("История навигации пуста.", false);
      return;
    }
    var prev = state.historyStack.pop();
    state.product = prev.product;
    state.sdkRelease = prev.sdkRelease;
    state.hostProfile = prev.hostProfile;
    state.language = prev.language;
    state.env = prev.env;
    state.route = prev.route;
    state.entryId = prev.entryId;
    state.sectionId = prev.sectionId;
    state.draftQuery = prev.draftQuery;
    replaceHistoryHash();
    renderAll();
  });

  document.getElementById("btn-rollback").addEventListener("click", function () {
    if (!state.previousSelection) {
      showNotice("Предыдущая редакция не зафиксирована.", false);
      return;
    }
    var prev = state.previousSelection;
    state.previousSelection = null;
    state.product = prev.product;
    state.sdkRelease = prev.sdkRelease;
    state.hostProfile = prev.hostProfile;
    state.language = prev.language;
    state.env = prev.env;
    state.route = prev.route;
    state.entryId = prev.entryId;
    state.sectionId = prev.sectionId || null;
    state.draftQuery = prev.draftQuery;
    state.requestSeq += 1;
    replaceHistoryHash();
    showNotice("Выполнен атомарный откат на " + state.product + "/" + state.sdkRelease + "/" + state.language + "/" + state.env + ".", false);
    renderAll();
  });

  window.addEventListener("popstate", function (ev) {
    applyHash();
    if (ev && ev.state && typeof ev.state.depth === "number" && ev.state.depth >= 0) {
      if (ev.state.depth < state.historyStack.length) {
        state.historyStack.length = ev.state.depth;
      }
    }
    renderAll();
  });

  window.__AXIOMA_PORTAL__ = {
    status: "ready",
    externalRequests: 0,
    getState: function () { return JSON.parse(JSON.stringify(state)); },
    switchProfile: switchProfile,
    openBookmark: openBookmark,
    injectStaleResponse: applySearchResponse,
    search: function (q) {
      state.requestSeq += 1;
      state.draftQuery = q;
      replaceHistoryHash();
      renderAll();
      return state.lastSearchHits.slice();
    }
  };

  applyHash();
  replaceHistoryHash();
  renderAll();
})();
"##;

/// Bilingual offline opening instruction bundled inside every generated portal directory.
pub(crate) const README_OPEN_OFFLINE_MD: &str = r#"# Открытие портала документации без сети

Этот каталог собран из закреплённого снимка ERP SDK E (`contracts/shared-sections-e-v1.json`) и версионного индекса G35a (`contracts/shared-index-v1.json`).

## Как открыть без внешней службы (в том числе из пути с пробелами)

1. Отключите сеть или убедитесь, что прокси недоступен.
2. Откройте файл `index.html` напрямую в браузере (двойной клик или `file:///путь%20с%20пробелами/index.html`).
3. Ни один скрипт, шрифт или изображение не запрашивается извне (`connect-src 'none'`, `font-src 'none'`).
4. Поиск по русским подписям («Куратор», «Окно») и ключам (`ent.order.save`, `pickup_counter`) работает локально через `./search-index.js`.

## Проверка целостности и диагностика

- Проверка комплекта: `axioma-release-gate verify-portal --dir "<путь к каталогу>"`
- Автономный поиск из CLI: `axioma-release-gate search-offline --dir "<путь>" --product aifina --release A2 --lang ru --query Куратор`
- Если удалить `search-index.js`, портал отобразит ошибку `OFFLINE_INDEX_MISSING`, отключит поиск и не выполнит ни одного сетевого запроса.
- При откате восстановите целиком предыдущий каталог редакции вместе с его `search-index.js` и `manifest.json`.
"#;

#[cfg(test)]
mod tests {
    use super::PORTAL_JS;

    #[test]
    fn portal_js_history_commits_hash_after_mutation_and_handles_empty_hash() {
        assert!(!PORTAL_JS.contains("function pushState("));
        assert!(PORTAL_JS.contains("function saveHistoryFrame()"));
        assert!(PORTAL_JS.contains("function commitHistoryHash()"));
        assert!(PORTAL_JS.contains("function resetToDefaults()"));
        assert!(PORTAL_JS.contains("if (!raw) {\n      resetToDefaults();\n      return;\n    }"));
        assert!(PORTAL_JS.contains("state.draftQuery = p.get(\"q\") || \"\";"));
        assert!(PORTAL_JS.contains("applyHash();\n  replaceHistoryHash();\n  renderAll();"));

        let open_entry_start = PORTAL_JS
            .find("function openEntryView(")
            .expect("openEntryView must exist");
        let open_entry_body = &PORTAL_JS[open_entry_start..open_entry_start + 220];
        let save_idx = open_entry_body
            .find("saveHistoryFrame();")
            .expect("openEntryView saves previous frame");
        let route_idx = open_entry_body
            .find("state.route = routeKind;")
            .expect("openEntryView mutates route");
        let commit_idx = open_entry_body
            .find("commitHistoryHash();")
            .expect("openEntryView pushes updated hash");
        assert!(
            save_idx < route_idx && route_idx < commit_idx,
            "history hash must be pushed after state mutation"
        );
    }
}
