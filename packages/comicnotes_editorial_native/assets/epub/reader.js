/* Manjian's small, local-only EPUB.js host. No ZIP, fonts or network libraries. */
(function () {
  "use strict";
  const pending = new Map();
  const palette = {
    paper: { background: "#f5f0e5", foreground: "#302d29", link: "#496b85" },
    light: { background: "#ffffff", foreground: "#242424", link: "#315f97" },
    dark: { background: "#202124", foreground: "#e2e0dc", link: "#a6c8ed" }
  };
  const fontFamilies = window.chrome?.webview ? {
    system: '"Segoe UI", "Microsoft YaHei UI", "Microsoft JhengHei UI", "Yu Gothic UI", sans-serif',
    sans: '"Segoe UI", "Microsoft YaHei", "Microsoft JhengHei", "Yu Gothic", sans-serif',
    serif: 'Georgia, "SimSun", "PMingLiU", "Yu Mincho", serif'
  } : {
    system: '-apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif',
    sans: '"PingFang SC", "Hiragino Sans", sans-serif',
    serif: '"Songti SC", "Hiragino Mincho ProN", Georgia, serif'
  };
  const japaneseFonts = {
    system: '"Hiragino Sans", "Yu Gothic UI", "Noto Sans CJK JP", system-ui, sans-serif',
    sans: '"Hiragino Sans", "Yu Gothic", "Meiryo", "Noto Sans CJK JP", sans-serif',
    serif: '"Hiragino Mincho ProN", "Yu Mincho", "MS Mincho", "Noto Serif CJK JP", serif'
  };
  let sequence = 0;
  let origin;
  let readerOrigin;
  let packageUrl;
  let book;
  let rendition;
  let interactions;
  let settings;
  let lastLocation = null;
  let suppressLocation = false;
  let closed = false;
  let commands = Promise.resolve();

  function emit(kind, value) {
    if (closed) return;
    const message = { kind };
    if (value !== undefined) message.value = value;
    if (window.ManjianAndroidEpub) {
      window.ManjianAndroidEpub.postMessage(JSON.stringify(message));
    } else if (window.chrome?.webview) {
      window.chrome.webview.postMessage(message);
    } else {
      window.webkit.messageHandlers.epubReader.postMessage(message);
    }
  }

  function boundedNumber(value, fallback, minimum, maximum) {
    return Number.isFinite(value) ? Math.min(maximum, Math.max(minimum, value)) : fallback;
  }

  function normalizeSettings(value) {
    value = value || {};
    return {
      uiLanguage: value.uiLanguage === "ja" ? "ja" : "zh",
      fontSize: boundedNumber(value.fontSize, 20, 12, 40),
      lineHeight: boundedNumber(value.lineHeight, 1.7, 1.2, 2.4),
      margin: boundedNumber(value.margin, 24, 8, 64),
      theme: Object.prototype.hasOwnProperty.call(palette, value.theme) ? value.theme : "paper",
      fontFamily: value.fontFamily === "publisher" || Object.prototype.hasOwnProperty.call(fontFamilies, value.fontFamily) ? value.fontFamily : "system",
      flow: value.flow === "scrolled" ? "scrolled" : "paginated",
      imageZoom: typeof value.imageZoom === "boolean" ? value.imageZoom : true
    };
  }

  function encodedPath(path) {
    if (typeof path !== "string" || !path || path.length > 8192) throw new Error("Invalid EPUB path");
    const parts = path.split("/");
    if (parts.some(p => !p || p === "." || p === ".." || /[\\\x00-\x1f\x7f]/.test(p))) {
      throw new Error("Invalid EPUB path");
    }
    return parts.map(encodeURIComponent).join("/");
  }

  function internalUrl(value, base) {
    const url = new URL(value, base || packageUrl);
    if (url.protocol !== readerOrigin.protocol || url.host !== readerOrigin.host ||
        !url.pathname.startsWith("/book/") || url.username || url.password || url.port || url.search) {
      throw new Error("EPUB resource outside this publication");
    }
    const parts = url.pathname.slice(6).split("/").map(decodeURIComponent);
    if (parts.some(p => !p || p === "." || p === ".." || /[/\\\x00-\x1f\x7f]/.test(p))) {
      throw new Error("Invalid EPUB resource path");
    }
    return url;
  }

  function archiveHref(value) {
    const url = internalUrl(value);
    // Keep escaping: filenames containing literal '#' or '?' must round-trip.
    return url.pathname.slice(6) + url.hash;
  }

  function target(value) {
    if (typeof value !== "string" || !value || value.length > 8192) return undefined;
    if (value.startsWith("epubcfi(")) return value;
    const url = internalUrl(value, origin + "/book/");
    // Rendition.display indexes the spine by its original manifest href, not
    // by an absolute URL. Match decoded canonical paths once so Unicode and
    // uppercase/lowercase percent escapes still select the correct section.
    const path = decodeURIComponent(url.pathname);
    const section = book.spine.spineItems.find(item =>
      decodeURIComponent(internalUrl(item.url).pathname) === path);
    if (!section) throw new Error("EPUB target is not a reading-order chapter");
    return section.href + url.hash;
  }

  function requestResource(value, type) {
    if (closed) return Promise.reject(new Error("EPUB reader closed"));
    const url = internalUrl(value);
    url.hash = "";
    const extension = url.pathname.split(".").pop().toLowerCase();
    if (readerOrigin.protocol === "https:") {
      // Android and Windows serve bounded archive members directly to the web view.
      // This avoids Base64 copies and large JS bridge messages for illustrations.
      return fetch(url.href, {credentials: "omit", redirect: "error"}).then(async response => {
        if (!response.ok || closed) throw new Error("EPUB resource unavailable");
        const bytes = new Uint8Array(await response.arrayBuffer());
        return decodeResource(type || extension, undefined, bytes, response.headers.get("content-type"));
      });
    }
    if (pending.size >= 64) return Promise.reject(new Error("Too many EPUB requests"));
    const id = "resource-" + (++sequence);
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => {
        if (!pending.delete(id)) return;
        reject(new Error("EPUB resource timeout"));
      }, 65000);
      pending.set(id, { resolve, reject, timeout, type: type || extension });
      window.webkit.messageHandlers.epubReader.postMessage({ kind: "resource", id, url: url.href });
    });
  }

  function decodeResource(type, text, bytes, mimeType) {
    if (type === "blob") return new Blob([bytes || text], {type: mimeType});
    if (type === "binary") return (bytes || new TextEncoder().encode(text)).buffer;
    if (bytes) text = new TextDecoder("utf-8", {fatal: true}).decode(bytes);
    if (["xml", "opf", "ncx", "xhtml", "svg"].includes(type)) {
      const xml = new DOMParser().parseFromString(text, "application/xml");
      if (xml.getElementsByTagName("parsererror").length) throw new Error("Invalid EPUB markup");
      return xml;
    }
    if (["html", "htm"].includes(type)) return new DOMParser().parseFromString(text, "text/html");
    if (type === "json") return JSON.parse(text);
    return text;
  }

  function resourceResponse(id, response) {
    const entry = pending.get(id);
    if (!entry || closed) return;
    pending.delete(id);
    clearTimeout(entry.timeout);
    try {
      if (response.error) throw new Error(response.error);
      const bytes = response.base64 === undefined
        ? undefined
        : Uint8Array.from(atob(response.base64), c => c.charCodeAt(0));
      entry.resolve(decodeResource(entry.type, response.text, bytes, response.mimeType));
    } catch (error) {
      entry.reject(error);
    }
  }

  function visibleStartCfi(index, cfi) {
    const manager = rendition.manager;
    const view = manager?.views?.find(book.spine.get(index));
    if (!view?.contents || !view.iframe || !manager.container) return cfi;
    const range = view.contents.range(cfi);
    const text = range?.startContainer;
    if (!range?.collapsed || text.nodeType !== Node.TEXT_NODE) return cfi;

    const viewport = manager.container.getBoundingClientRect();
    const frame = view.iframe.getBoundingClientRect();
    let beforeViewport;
    if (manager.settings.axis === "horizontal") {
      if (manager.settings.direction === "rtl") {
        const right = viewport.right - frame.left;
        beforeViewport = rect => rect.left >= right;
      } else {
        const left = viewport.left - frame.left;
        beforeViewport = rect => rect.right <= left;
      }
    } else {
      const top = viewport.top - frame.top;
      beforeViewport = rect => rect.bottom <= top;
    }
    if (!beforeViewport(range.getBoundingClientRect())) return cfi;

    // EPUB.js splits on spaces. A single Japanese text node can span columns
    // while its returned start CFI still points to the previous page.
    let low = range.startOffset + 1;
    let high = text.length;
    if (low > high) return cfi;
    range.setEnd(text, high);
    if (beforeViewport(range.getBoundingClientRect())) return cfi;
    while (low < high) {
      const mid = Math.floor((low + high) / 2);
      range.setEnd(text, mid);
      if (beforeViewport(range.getBoundingClientRect())) low = mid + 1;
      else high = mid;
    }
    let offset = low - 1;
    const unit = text.data.charCodeAt(offset);
    if (offset > range.startOffset && unit >= 0xDC00 && unit <= 0xDFFF) offset--;
    range.setStart(text, offset);
    range.collapse(true);
    return view.contents.cfiFromRange(range);
  }

  function remember(location) {
    if (!location || !location.start || suppressLocation) return lastLocation;
    const start = location.start;
    const display = start.displayed || {};
    lastLocation = {
      cfi: typeof start.cfi === "string" ? visibleStartCfi(start.index, start.cfi) : null,
      href: archiveHref(start.href),
      spineIndex: Number.isInteger(start.index) ? start.index : 0,
      page: Number.isFinite(display.page) ? display.page : 1,
      pageCount: Number.isFinite(display.total) ? display.total : 1,
      atStart: location.atStart === true,
      atEnd: location.atEnd === true
    };
    emit("location", lastLocation);
    return lastLocation;
  }

  async function frames() {
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  }

  async function measureLocation() {
    if (!rendition || suppressLocation) return lastLocation;
    await frames();
    if (!rendition || closed) return lastLocation;
    await rendition.reportLocation();
    return remember(rendition.currentLocation()) || lastLocation;
  }

  function applyTheme() {
    const colors = palette[settings.theme];
    document.documentElement.style.background = colors.background;
    document.body.style.background = colors.background;
    const host = document.getElementById("reader");
    // Margins belong to the viewport, so EPUB.js' column padding remains intact.
    host.style.inset = settings.margin + "px";
    rendition.themes.default({
      "html": { "background": colors.background + " !important", "color": colors.foreground + " !important" },
      "body": { "background": colors.background + " !important", "color": colors.foreground + " !important" },
      "p, li, blockquote, dd": { "line-height": settings.lineHeight + " !important" },
      "a": { "color": colors.link + " !important" },
      "img, svg": { "max-width": "100%", "object-fit": "contain" },
      "pre": { "white-space": "pre-wrap", "overflow-wrap": "anywhere" }
    });
    rendition.themes.override("font-size", settings.fontSize + "px", true);
    rendition.themes.override("line-height", String(settings.lineHeight), true);
    // Interactions owns only the body's inherited font and retains its original
    // inline declaration, so choosing publisher restores it instead of deleting it.
    if (interactions) interactions.refresh();
  }

  function locateTextAnchors(view) {
    const contents = view.contents;
    if (!contents) return;
    const locate = contents.locationOf.bind(contents);
    contents.locationOf = (value, ignoreClass) => {
      if (typeof value === "string" && value.startsWith("epubcfi(")) {
        const range = contents.range(value, ignoreClass);
        const text = range?.startContainer;
        if (text?.nodeType === Node.TEXT_NODE) {
          // One character identifies the new column when a caret at the same
          // offset still attaches to the end of the preceding column.
          range.collapse(true);
          const offset = range.startOffset;
          if (offset < text.length) {
            const unit = text.data.charCodeAt(offset);
            const length = unit >= 0xD800 && unit <= 0xDBFF ? 2 : 1;
            range.setEnd(text, Math.min(text.length, offset + length));
          }
          const rect = range.getClientRects()[0] || range.getBoundingClientRect();
          if (rect.width || rect.height) return { left: rect.left, top: rect.top };
        }
      }
      return locate(value, ignoreClass);
    };
  }

  function contentReady(contents) {
    if (closed || !interactions) return;
    interactions.attach(contents);
    // Parent-owned DOM listeners work in the script-disabled book iframe.
    // These are controls only; selection and copy remain the native WebKit UI.
    contents.document.addEventListener("keydown", event => {
      if (closed || !interactions || interactions.isModalOpen() || event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey ||
          /^(INPUT|TEXTAREA|SELECT)$/.test(event.target.tagName)) return;
      if (!["ArrowLeft", "ArrowRight", "PageDown", "PageUp"].includes(event.key)) return;
      if (!contents.window.getSelection().isCollapsed) return;
      event.preventDefault();
      const rtl = book.package.metadata.direction === "rtl";
      const previous = event.key === "PageUp" ||
        event.key === (rtl ? "ArrowRight" : "ArrowLeft");
      command(previous ? "previous" : "next").catch(() => emit("error"));
    });
  }

  async function open(config) {
    if (book || closed || !config || typeof config.origin !== "string" ||
        (!/^manjian-epub:\/\/[0-9a-f]{32}$/.test(config.origin) &&
         !/^https:\/\/[0-9a-f]{32}\.manjian-epub\.invalid$/.test(config.origin))) {
      throw new Error("Invalid EPUB session");
    }
    origin = config.origin;
    readerOrigin = new URL(origin);
    packageUrl = origin + "/book/" + encodedPath(config.packagePath);
    settings = normalizeSettings(config.settings);
    book = ePub({ replacements: "none", requestMethod: requestResource });
    // WHATWG URL.origin is "null" for custom schemes. EPUB.js 0.3.93 uses that
    // field when resolving the first OPF request and every spine resource.
    // Repair only this book's Url facade before its first resolve; the pinned
    // distribution, global URL behavior and external-origin checks stay intact.
    const resolve = book.resolve.bind(book);
    book.resolve = function (path, absolute) {
      if (book.url && book.url.protocol === "manjian-epub:" && book.url.origin === "null") {
        book.url.origin = origin;
      }
      return resolve(path, absolute);
    };
    // Open package.xml directly. This never hands the ZIP to JSZip, downloads the
    // whole book, or builds locations by traversing every chapter.
    const publication = book;
    await publication.open(packageUrl, "opf");
    await publication.opened;
    if (closed) return null;
    rendition = book.renderTo("reader", {
      width: "100%", height: "100%", spread: "none",
      flow: settings.flow === "scrolled" ? "scrolled-doc" : "paginated",
      manager: "default", allowScriptedContent: false, allowPopups: false
    });
    interactions = window.ManjianEpubInteractions.create({window, getBook: () => book,
      getRendition: () => rendition, getSettings: () => settings,
      getFontFamily: language => settings.fontFamily === "publisher" ? null :
        (language === "ja" ? japaneseFonts : fontFamilies)[settings.fontFamily],
      getColors: () => palette[settings.theme], internalUrl, archiveHref, requestResource, emit,
      onEscape: window.chrome?.webview ? () => emit("escape") : null});
    applyTheme();
    rendition.hooks.render.register(locateTextAnchors);
    rendition.hooks.content.register(contentReady);
    rendition.on("relocated", location => {
      try { remember(location); } catch (_) { emit("error"); }
    });
    rendition.on("displayError", () => emit("error"));
    rendition.on("removed", () => { if (!closed && interactions) interactions.prune(); });
    rendition.on("rendered", () => { if (!closed && interactions) interactions.refresh(); });
    const initial = config.initialLocation || {};
    suppressLocation = true;
    try {
      try {
        const initialTarget = target(initial.cfi || initial.href);
        await rendition.display(initialTarget);
        if (closed || !rendition) return null;
        if (initial.cfi) {
          // The first display can position the CFI before content hooks finish
          // applying reader typography. Restore it again in the styled layout.
          await frames();
          if (closed || !rendition) return null;
          await rendition.display(initialTarget);
        }
      } catch (error) {
        if (closed || !rendition || !book) return null;
        if (!initial.cfi || !initial.href) throw error;
        await rendition.display(target(initial.href));
      }
      if (closed || !rendition) return null;
      await frames();
    } finally { suppressLocation = false; }
    if (closed || !rendition) return null;
    await measureLocation();
    if (closed || !rendition) return null;
    emit("ready");
    return null;
  }

  async function runCommand(name, values) {
    if (!rendition || closed) return null;
    if (name === "location") return await measureLocation();
    if (["highlight", "removeHighlight", "clearHighlights", "clearSelection"].includes(name)) {
      return interactions.command(name, values);
    }
    if (["next", "previous", "display"].includes(name)) {
      interactions.closeOverlay();
      interactions.command("clearSelection");
    }
    if (name === "next") await rendition.next();
    else if (name === "previous") await rendition.prev();
    else if (name === "display") await rendition.display(target(values && values.target));
    else if (name === "settings") {
      const next = normalizeSettings(values);
      if (next.uiLanguage !== settings.uiLanguage &&
          Object.keys(next).every(key => key === "uiLanguage" || next[key] === settings[key])) {
        // Updating the toolbar must not recreate the chapter or drop a selection.
        settings = next;
        interactions.refresh();
        return null;
      }
      const before = (await measureLocation()) || lastLocation;
      if (closed || !rendition) return null;
      const oldFlow = settings.flow;
      suppressLocation = true;
      try {
        settings = next;
        if (oldFlow !== settings.flow) {
          rendition.flow(settings.flow === "scrolled" ? "scrolled-doc" : "paginated");
        }
        applyTheme();
        await frames();
        if (closed || !rendition) return null;
        // Keep the stage relative to its host. Fixing pixel dimensions here
        // would prevent later window/iPad split-view resize from reflowing it.
        rendition.resize("100%", "100%", before && before.cfi);
        await frames();
        if (closed || !rendition) return null;
        if (before) await rendition.display(target(before.cfi || before.href));
        if (closed || !rendition) return null;
        await frames();
      } finally { suppressLocation = false; }
    }
    if (closed || !rendition) return null;
    await measureLocation();
    return null;
  }

  function command(name, values) {
    // Prevent rapid font/flow changes from racing the location restoration.
    const operation = commands.then(() => runCommand(name, values));
    commands = operation.catch(() => undefined);
    return operation;
  }

  function destroy() {
    closed = true;
    for (const item of pending.values()) {
      clearTimeout(item.timeout);
      item.reject(new Error("EPUB reader closed"));
    }
    pending.clear();
    if (interactions) interactions.destroy();
    if (rendition) rendition.destroy();
    if (book) book.destroy();
    interactions = rendition = book = null;
  }

  window.ManjianEpub = { open, command, resourceResponse, destroy };
  window.addEventListener("pagehide", destroy, { once: true });
  emit("boot");
})();
