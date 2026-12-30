/* Parent-owned interactions for script-disabled EPUB chapter iframes. */
(function () {
  "use strict";
  // The Windows child surface is clipped while Flutter draws a modal or the
  // loading state. EPUB.js still needs its queued layout callbacks to run.
  if (window.chrome?.webview && typeof window.cancelAnimationFrame === "function") {
    const requestFrame = window.requestAnimationFrame.bind(window);
    const cancelFrame = window.cancelAnimationFrame.bind(window);
    const pending = new Map();
    let nextFrame = 0;

    function cancel(id) {
      const request = pending.get(id);
      if (!request) return false;
      pending.delete(id);
      cancelFrame(request.frame);
      clearTimeout(request.timer);
      return true;
    }

    window.requestAnimationFrame = callback => {
      const id = ++nextFrame;
      const complete = time => {
        if (cancel(id)) callback(time);
      };
      pending.set(id, {
        frame: requestFrame(complete),
        timer: setTimeout(() => complete(performance.now()), 200),
      });
      return id;
    };
    window.cancelAnimationFrame = cancel;
  }

  const epubNamespace = "http://www.idpf.org/2007/ops";
  const highlightColors = { yellow: "#f2c94c", green: "#75c98e", blue: "#75b8ec", pink: "#eb9fbd" };
  const noteTags = new Set(["p", "div", "span", "br", "strong", "b", "em", "i", "u", "s",
    "sub", "sup", "ruby", "rt", "rp", "ol", "ul", "li", "blockquote", "code", "pre",
    "table", "thead", "tbody", "tr", "td", "th", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "dl", "dt", "dd"]);
  const blockedTags = new Set(["script", "style", "iframe", "object", "embed", "form", "input",
    "button", "textarea", "select", "link", "meta", "base", "audio", "video", "svg", "math"]);

  function tokens(value) { return String(value || "").toLowerCase().split(/\s+/); }
  function semantic(node, names) {
    if (!node || node.nodeType !== 1) return false;
    return tokens(node.getAttribute("epub:type") || node.getAttributeNS(epubNamespace, "type"))
      .concat(tokens(node.getAttribute("role"))).some(value => names.includes(value));
  }
  function isNoteLink(node) {
    return node && node.localName === "a" && (semantic(node, ["noteref", "doc-noteref"]) ||
      tokens(node.getAttribute("class")).some(value => ["duokan-footnote", "noteref", "footnote-ref", "footnote-reference"].includes(value)));
  }
  function isFootnote(node) {
    return semantic(node, ["footnote", "endnote", "rearnote", "doc-footnote", "doc-endnote"]) ||
      (node && node.nodeType === 1 && tokens(node.getAttribute("class"))
        .some(value => ["duokan-footnote-content", "duokan-footnote-item", "footnote-body"].includes(value)));
  }
  function closest(node, predicate) {
    for (let current = node && (node.nodeType === 1 ? node : node.parentElement); current; current = current.parentElement) {
      if (predicate(current)) return current;
    }
    return null;
  }

  const labels = {
    zh: {
      language:"zh-CN", title:"漫笺 EPUB 阅读", reader:"书籍正文",
      close:"关闭", note:"注释", image:"插图", closeNote:"关闭注释", closeImage:"关闭插图",
      zoom:"放大", fit:"适应", loading:"正在加载注释…", empty:"这条注释没有可显示的内容。",
      failed:"这条注释暂时无法读取。", tooLong:"所选正文超过 8,192 个 UTF-16 单元，请缩小选区。",
      tooComplex:"选区过于复杂，请缩小选区后重试。"
    },
    ja: {
      language:"ja", title:"漫箋 EPUB リーダー", reader:"本文",
      close:"閉じる", note:"注釈", image:"挿絵", closeNote:"注釈を閉じる", closeImage:"挿絵を閉じる",
      zoom:"拡大", fit:"画面に合わせる", loading:"注釈を読み込み中…", empty:"この注釈には表示できる内容がありません。",
      failed:"この注釈を読み込めませんでした。", tooLong:"選択した本文が 8,192 UTF-16 コード単位を超えています。範囲を狭めてください。",
      tooComplex:"選択範囲が複雑すぎます。範囲を狭めてやり直してください。"
    }
  };

  function create(options) {
    const hostWindow = options.window;
    const hostDocument = hostWindow.document;
    const attached = new Map();
    const highlights = new Map();
    const paintedViews = new Map();
    const imageControls = new WeakMap();
    let overlay = null;
    let revision = 0;
    let disposed = false;
    let selectionOwner = null;
    let lastSelection = null;
    let warningOwner = null;
    let warning = null;

    function strings() { return options.getSettings().uiLanguage === "ja" ? labels.ja : labels.zh; }
    // Body, chapter and publication language have precedence in that order.
    // The app language only controls the host, never the book's writing mode.
    function primaryLanguage(value) {
      const code = String(value || "").trim().toLowerCase().split(/[-_]/)[0];
      return code === "jpn" ? "ja" : code;
    }
    const publicationLanguage = primaryLanguage(options.getBook().package?.metadata?.language);
    function chapterLanguage(doc) {
      for (const element of [doc.body, doc.documentElement]) {
        const code = primaryLanguage(element?.getAttribute("lang") || element?.getAttribute("xml:lang"));
        if (code) return code;
      }
      return "";
    }
    function selectionWarning(key, owner = null) {
      warning = key;
      warningOwner = owner;
      const status = hostDocument.getElementById("selection-status");
      const message = key ? strings()[key] : "";
      if (status && status.textContent !== message) status.textContent = message;
    }
    function localize() {
      const text = strings();
      hostDocument.documentElement.lang = text.language;
      hostDocument.title = text.title;
      hostDocument.getElementById("reader").setAttribute("aria-label", text.reader);
      selectionWarning(warning, warningOwner);
      if (!overlay) return;
      const {kind, panel, heading, close, zoom, enlarged, originalAlt, message} = overlay;
      panel.setAttribute("aria-label", text[kind]);
      heading.textContent = text[kind];
      close.textContent = text.close;
      close.setAttribute("aria-label", kind === "image" ? text.closeImage : text.closeNote);
      if (message) overlay.body.textContent = text[message];
      if (zoom) zoom.textContent = overlay.expanded ? text.fit : text.zoom;
      if (enlarged && !originalAlt) enlarged.alt = text.image;
    }
    localize();

    function sectionFor(contents) {
      const section = options.getBook().spine.get(contents.sectionIndex);
      if (!section) throw new Error("Unknown EPUB section");
      return section;
    }
    function samePath(first, second) {
      return decodeURIComponent(first.pathname) === decodeURIComponent(second.pathname);
    }
    function mediaUrl(value, base) {
      if (typeof value !== "string" || !value) throw new Error("Missing image");
      if (/^data:image\/(png|jpeg|gif|webp|avif);base64,[a-z0-9+/=\s]+$/i.test(value) && value.length <= 8 * 1024 * 1024) return value;
      return options.internalUrl(value, base).href;
    }

    function findNote(doc, id) {
      // getElementById alone picks the wrong node in common Duokan books:
      // the enclosing aside and its li can both be named "note1".
      const candidates = Array.from(doc.querySelectorAll("[id]")).filter(node => node.getAttribute("id") === id);
      const semanticContainer = candidates.find(node => semantic(node,
        ["footnote", "endnote", "rearnote", "doc-footnote", "doc-endnote"]));
      if (semanticContainer) return semanticContainer;
      for (const candidate of candidates) {
        let container = null;
        for (let node = candidate; node && node !== doc.body; node = node.parentElement) {
          if (isFootnote(node)) container = node;
        }
        if (container) return container;
      }
      return candidates.find(node => !isNoteLink(node) && node.textContent.trim()) || null;
    }

    function inertNote(source, base) {
      const result = hostDocument.createDocumentFragment();
      const budget = {nodes: 4000, text: 64000};
      function copy(node, parent, depth) {
        if (depth > 32 || budget.nodes-- <= 0 || budget.text <= 0) return;
        if (node.nodeType === 3) {
          const text = node.data.slice(0, budget.text);
          budget.text -= text.length;
          parent.appendChild(hostDocument.createTextNode(text));
          return;
        }
        if (node.nodeType !== 1) return;
        const tag = node.localName.toLowerCase();
        if (blockedTags.has(tag)) return;
        if (tag === "img") {
          try {
            const image = hostDocument.createElement("img");
            image.src = mediaUrl(node.getAttribute("src"), base);
            image.alt = (node.getAttribute("alt") || "").slice(0, 512);
            image.className = "mj-note-image";
            parent.appendChild(image);
          } catch (_) { /* An external image never enters the trusted overlay. */ }
          return;
        }
        if (tag === "a" && !node.textContent.trim() && !node.querySelector("img")) return;
        // Never import publication HTML, IDs, styles, URLs or event attributes
        // into the trusted host. Links become inert text, including backlinks.
        const element = hostDocument.createElement(noteTags.has(tag) ? tag : "span");
        if (["rtl", "ltr", "auto"].includes(node.getAttribute("dir"))) element.dir = node.getAttribute("dir");
        if (["td", "th"].includes(tag)) {
          for (const name of ["colspan", "rowspan"]) {
            const value = Number(node.getAttribute(name));
            if (Number.isInteger(value) && value > 0 && value <= 12) element.setAttribute(name, String(value));
          }
        }
        for (const child of node.childNodes) copy(child, element, depth + 1);
        parent.appendChild(element);
      }
      copy(source, result, 0);
      return result;
    }

    function closeOverlay() {
      revision++;
      if (!overlay) return;
      const previous = overlay.previous;
      overlay.element.remove();
      overlay = null;
      if (previous && previous.isConnected && typeof previous.focus === "function") {
        previous.focus({preventScroll: true});
      }
    }
    function themeOverlay() {
      if (!overlay) return;
      const colors = options.getColors();
      overlay.element.style.setProperty("--mj-background", colors.background);
      overlay.element.style.setProperty("--mj-foreground", colors.foreground);
      overlay.element.style.setProperty("--mj-link", colors.link);
    }
    function dialog(kind, previous) {
      closeOverlay();
      const element = hostDocument.createElement("div");
      element.className = "mj-overlay";
      const panel = hostDocument.createElement("section");
      panel.className = "mj-dialog" + (kind === "image" ? " mj-dialog-image" : "");
      panel.setAttribute("role", "dialog");
      panel.setAttribute("aria-modal", "true");
      const toolbar = hostDocument.createElement("header");
      toolbar.className = "mj-dialog-toolbar";
      const heading = hostDocument.createElement("strong");
      toolbar.appendChild(heading);
      const close = hostDocument.createElement("button");
      close.type = "button";
      close.addEventListener("click", closeOverlay);
      toolbar.appendChild(close);
      const body = hostDocument.createElement("div");
      body.className = "mj-dialog-body";
      panel.append(toolbar, body);
      element.appendChild(panel);
      element.addEventListener("click", event => { if (event.target === element) closeOverlay(); });
      hostDocument.body.appendChild(element);
      overlay = {element, panel, toolbar, body, close, previous, revision, kind, heading};
      localize();
      themeOverlay();
      close.focus({preventScroll: true});
      return overlay;
    }
    function modalKey(event) {
      if (!overlay) return false;
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopImmediatePropagation();
        closeOverlay();
        return true;
      }
      if (event.key === "Tab") {
        const controls = Array.from(overlay.panel.querySelectorAll("button, [tabindex='0']"));
        const first = controls[0], last = controls[controls.length - 1];
        const active = hostDocument.activeElement;
        if (event.shiftKey && (active === first || !overlay.panel.contains(active))) {
          event.preventDefault(); last.focus();
        } else if (!event.shiftKey && (active === last || !overlay.panel.contains(active))) {
          event.preventDefault(); first.focus();
        }
      }
      return true;
    }

    function readerKey(event) {
      if (modalKey(event)) return true;
      if (!options.onEscape || event.key !== "Escape" || event.defaultPrevented ||
          event.repeat || event.altKey || event.ctrlKey || event.metaKey ||
          event.shiftKey) return false;
      event.preventDefault();
      event.stopImmediatePropagation();
      options.onEscape();
      return true;
    }

    async function openNote(link, contents) {
      const current = dialog("note", link);
      current.message = "loading";
      localize();
      try {
        const sectionUrl = options.internalUrl(sectionFor(contents).url);
        const url = options.internalUrl(link.getAttribute("href"), sectionUrl.href);
        if (!url.hash || url.hash.length > 2048) throw new Error("Missing note ID");
        const id = decodeURIComponent(url.hash.slice(1));
        const doc = samePath(url, sectionUrl) ? contents.document : await options.requestResource(url.href, "xhtml");
        if (disposed || !overlay || overlay.revision !== current.revision) return;
        const note = findNote(doc, id);
        if (!note) throw new Error("Missing note");
        const content = inertNote(note, url.href);
        current.message = null;
        current.body.replaceChildren(content);
        if (!current.body.textContent.trim() && !current.body.querySelector("img")) {
          current.message = "empty";
          localize();
        } else {
          const language = chapterLanguage(doc) || publicationLanguage;
          if (/^[a-z]{2,3}$/.test(language)) current.body.lang = language;
        }
      } catch (_) {
        if (!disposed && overlay && overlay.revision === current.revision) {
          current.message = "failed";
          localize();
        }
      }
    }
    function openImage(image, contents) {
      let source;
      try { source = mediaUrl(image.currentSrc || image.getAttribute("src"), sectionFor(contents).url); }
      catch (_) { return; }
      const current = dialog("image", image);
      const zoom = hostDocument.createElement("button");
      zoom.type = "button";
      current.zoom = zoom;
      current.toolbar.insertBefore(zoom, current.close);
      const viewport = hostDocument.createElement("div");
      viewport.className = "mj-image-viewport";
      const enlarged = hostDocument.createElement("img");
      enlarged.className = "mj-zoom-image";
      current.enlarged = enlarged;
      current.originalAlt = (image.getAttribute("alt") || "").slice(0, 512);
      enlarged.alt = current.originalAlt;
      localize();
      enlarged.src = source;
      let expanded = false;
      function toggle() {
        expanded = !expanded;
        viewport.classList.toggle("mj-image-expanded", expanded);
        enlarged.style.width = expanded ? Math.max(enlarged.naturalWidth || image.naturalWidth || 0,
          viewport.clientWidth * 2, 600) + "px" : "";
        current.expanded = expanded;
        localize();
        zoom.setAttribute("aria-pressed", String(expanded));
      }
      enlarged.addEventListener("click", toggle);
      zoom.addEventListener("click", toggle);
      viewport.appendChild(enlarged);
      current.body.appendChild(viewport);
    }

    function setSelection(value, owner) {
      if (value === null && lastSelection === null) return;
      if (value && lastSelection && value.cfi === lastSelection.cfi && value.text === lastSelection.text) return;
      lastSelection = value;
      selectionOwner = value ? owner : null;
      options.emit("selection", value);
    }
    function isRubyAnnotation(node) {
      return node && node.nodeType === 1 && ["rt", "rp"].includes(node.localName);
    }
    const tooLong = new RangeError("Selection text exceeds limit");
    const tooComplex = new RangeError("Selection DOM exceeds limit");
    function selectionText(range) {
      const common = range.commonAncestorContainer;
      // Keep the original DOM and Range for EPUB.js CFI/highlight positioning.
      // Plain-text reading aids must not interleave furigana with its base text.
      if (closest(common, isRubyAnnotation)) return {text:"", cfiRange:range};
      const filter = hostWindow.NodeFilter;
      let visited = 0, characters = 0;
      let firstText = null, lastText = null;
      const walker = common.nodeType === 3 ? null : common.ownerDocument.createTreeWalker(
        common, filter.SHOW_ELEMENT | filter.SHOW_TEXT, {
          acceptNode(node) {
            if (++visited > 65536) throw tooComplex;
            if (!range.intersectsNode(node)) return filter.FILTER_REJECT;
            return node.nodeType === 3 ? filter.FILTER_ACCEPT : filter.FILTER_SKIP;
          }
        });
      const parts = [];
      for (let node = walker ? walker.nextNode() : common; node; node = walker ? walker.nextNode() : null) {
        const start = node === range.startContainer ? range.startOffset : 0;
        const end = node === range.endContainer ? range.endOffset : node.length;
        if (end <= start) continue;
        firstText = firstText || node; lastText = node;
        if (closest(node, isRubyAnnotation)) continue;
        characters += end - start;
        // Reject the entire selection before allocating an oversized piece;
        // never submit a truncated paragraph while retaining its full CFI.
        if (characters > 8192) throw tooLong;
        parts.push(node.data.slice(start, end));
      }
      let cfiRange = range;
      if (firstText && lastText && (range.startContainer.nodeType !== 3 || range.endContainer.nodeType !== 3)) {
        // EPUB.js loses trailing text for some element-offset boundaries (such
        // as selecting a whole paragraph). Canonicalize an equivalent textual
        // range in the original DOM; never mutate the native selection itself.
        cfiRange = range.cloneRange();
        if (range.startContainer.nodeType !== 3) cfiRange.setStart(firstText, 0);
        if (range.endContainer.nodeType !== 3) cfiRange.setEnd(lastText, lastText.length);
      }
      return {text:parts.join(""), cfiRange};
    }
    function textEdge(node, before) {
      if (!node) return null;
      if (node.nodeType === 3) return node;
      if (node.nodeType === 1 && (isRubyAnnotation(node) || node.hasAttribute("data-manjian-popup-note"))) return null;
      const children = Array.from(node.childNodes);
      if (before) children.reverse();
      for (const child of children) { const found = textEdge(child, before); if (found) return found; }
      return null;
    }
    function adjacentText(node, before, root) {
      for (let current = node; current && current !== root; current = current.parentNode) {
        let sibling = before ? current.previousSibling : current.nextSibling;
        while (sibling) {
          const found = textEdge(sibling, before);
          if (found) return found;
          sibling = before ? sibling.previousSibling : sibling.nextSibling;
        }
      }
      return null;
    }
    function contextText(container, offset, before, root) {
      const annotation = closest(container, isRubyAnnotation);
      let text = "", node = annotation || container;
      if (!annotation) {
        if (container.nodeType === 3) text = before ? container.data.slice(Math.max(0, offset - 128), offset) : container.data.slice(offset, offset + 128);
        else {
          const child = container.childNodes[before ? offset - 1 : offset];
          if (child) {
            node = textEdge(child, before) || child;
            if (node.nodeType === 3) text = before ? node.data.slice(-128) : node.data.slice(0, 128);
          }
        }
      }
      while (text.length < 128 && (node = adjacentText(node, before, root))) {
        text = before ? (node.data.slice(-128) + text).slice(-128) : (text + node.data.slice(0, 128)).slice(0, 128);
      }
      // Bounds are UTF-16 units; do not leave half an emoji or rare kanji at
      // the retained outer edge. Trim after traversal so context stays contiguous.
      if (before && text.charCodeAt(0) >= 0xDC00 && text.charCodeAt(0) <= 0xDFFF) return text.slice(1);
      if (!before && text.charCodeAt(text.length - 1) >= 0xD800 && text.charCodeAt(text.length - 1) <= 0xDBFF) return text.slice(0, -1);
      return text;
    }
    function selectionChanged(contents) {
      if (disposed || overlay || !attached.has(contents)) return;
      try {
        const selected = contents.window.getSelection();
        if (!selected || !selected.rangeCount || selected.isCollapsed) {
          if (warningOwner === contents) selectionWarning(null);
          if (selectionOwner === contents) setSelection(null);
          return;
        }
        selectionWarning(null);
        const range = selected.getRangeAt(0);
        const root = contents.content || contents.document.body;
        if (!root.contains(range.commonAncestorContainer)) { setSelection(null); return; }
        const {text, cfiRange} = selectionText(range);
        if (!text.trim()) {
          setSelection(null); return;
        }
        const cfi = contents.cfiFromRange(cfiRange);
        if (cfi.length > 8192) throw tooComplex;
        if (!new hostWindow.ePub.CFI(cfi).range) { setSelection(null); return; }
        const section = sectionFor(contents);
        setSelection({cfi, href: options.archiveHref(section.url), text,
          prefix: contextText(range.startContainer, range.startOffset, true, root),
          suffix: contextText(range.endContainer, range.endOffset, false, root),
          spineIndex: section.index}, contents);
      } catch (error) {
        setSelection(null);
        if (error === tooLong || error === tooComplex)
          selectionWarning(error === tooLong ? "tooLong" : "tooComplex", contents);
      }
    }
    function clearSelection() {
      selectionWarning(null);
      for (const contents of attached.keys()) {
        try { contents.window.getSelection().removeAllRanges(); } catch (_) { /* Removed iframe. */ }
      }
      setSelection(null);
    }

    function fitIllustrations(contents) {
      const doc = contents.document;
      const state = attached.get(contents);
      const body = contents.content || doc.body;
      if (state && body) {
        const family = options.getFontFamily(chapterLanguage(doc) || publicationLanguage);
        if (family) body.style.setProperty("font-family", family, "important");
        else if (state.originalFont.value) body.style.setProperty("font-family", state.originalFont.value, state.originalFont.priority);
        else body.style.removeProperty("font-family");
      }
      const host = hostDocument.getElementById("reader");
      const height = Math.max(48, (host.clientHeight || hostWindow.innerHeight || 600) - 24);
      doc.documentElement.style.setProperty("--mj-illustration-height", height + "px");
      doc.documentElement.setAttribute("data-manjian-flow", options.getSettings().flow);
      for (const image of doc.querySelectorAll("img, svg")) {
        if (closest(image, isNoteLink) || closest(image, node => tokens(node.getAttribute("class")).includes("footnote"))) continue;
        const container = closest(image.parentElement, node => tokens(node.getAttribute("class"))
          .some(value => ["illus", "duokan-image-single", "cover"].includes(value)));
        const large = container || image.localName === "svg" || Math.max(image.naturalWidth || 0, image.naturalHeight || 0) >= 240;
        if (!large) continue;
        image.setAttribute("data-manjian-illustration", "true");
        if (container && !container.textContent.trim() && container.querySelectorAll("img, svg").length === 1) {
          container.setAttribute("data-manjian-illustration-page", "true");
        }
        if (image.localName === "img") {
          image.setAttribute("data-manjian-zoom", String(options.getSettings().imageZoom));
          if (!imageControls.has(image)) imageControls.set(image,
            {tabindex:image.getAttribute("tabindex"), role:image.getAttribute("role")});
          if (options.getSettings().imageZoom) {
            if (!image.hasAttribute("tabindex")) image.setAttribute("tabindex", "0");
            if (!image.hasAttribute("role")) image.setAttribute("role", "button");
          } else {
            for (const [name, value] of Object.entries(imageControls.get(image))) {
              if (value === null) image.removeAttribute(name); else image.setAttribute(name, value);
            }
          }
        }
      }
    }
    function attach(contents) {
      if (disposed || attached.has(contents)) return;
      const doc = contents.document;
      const body = contents.content || doc.body;
      // Supply the OPF fallback to native speech and CJK glyph selection too.
      const inheritedJapanese = publicationLanguage === "ja" && doc.body &&
        !chapterLanguage(doc) && !doc.body.hasAttribute("lang");
      if (inheritedJapanese) doc.body.setAttribute("lang", "ja");
      const originalFont = body
        ? {value: body.style.getPropertyValue("font-family"), priority: body.style.getPropertyPriority("font-family")}
        : {value: "", priority: ""};
      let timer = null;
      const style = doc.createElement("style");
      style.textContent = `
        [data-manjian-popup-note] { display:none !important; }
        [data-manjian-illustration] { max-width:100% !important; max-height:var(--mj-illustration-height) !important;
          width:auto !important; height:auto !important; object-fit:contain !important; break-inside:avoid !important; }
        [data-manjian-zoom="true"] { cursor:zoom-in; }
        [data-manjian-illustration-page] { margin:0 !important; padding:0 !important; text-indent:0 !important;
          text-align:center !important; break-inside:avoid !important; }
        [data-manjian-flow="paginated"] [data-manjian-illustration-page] { display:flex !important;
          align-items:center; justify-content:center; height:var(--mj-illustration-height) !important;
          break-before:column; break-after:column; }
      `;
      (doc.head || doc.documentElement).appendChild(style);
      const base = sectionFor(contents).url;
      for (const link of doc.querySelectorAll("a[href]")) {
        if (!isNoteLink(link)) continue;
        try {
          const url = options.internalUrl(link.getAttribute("href"), base);
          if (!url.hash || !samePath(url, options.internalUrl(base))) continue;
          const note = findNote(doc, decodeURIComponent(url.hash.slice(1)));
          if (note && isFootnote(note)) note.setAttribute("data-manjian-popup-note", "true");
        } catch (_) { /* External note links are intercepted, never navigated. */ }
      }
      function click(event) {
        const link = closest(event.target, node => node.localName === "a" && node.hasAttribute("href"));
        if (isNoteLink(link)) {
          event.preventDefault(); event.stopImmediatePropagation();
          void openNote(link, contents); return;
        }
        const image = closest(event.target, node => node.localName === "img");
        if (image && image.hasAttribute("data-manjian-illustration") && options.getSettings().imageZoom) {
          event.preventDefault(); event.stopImmediatePropagation(); openImage(image, contents);
        }
      }
      function key(event) {
        if (readerKey(event)) return;
        if (["Enter", " "].includes(event.key) && event.target.localName === "img" &&
            event.target.hasAttribute("data-manjian-illustration") && options.getSettings().imageZoom) {
          event.preventDefault(); event.stopImmediatePropagation(); openImage(event.target, contents);
        }
      }
      function changed() {
        if (timer !== null) hostWindow.clearTimeout(timer);
        timer = hostWindow.setTimeout(() => { timer = null; selectionChanged(contents); }, 120);
      }
      function loaded(event) { if (["img", "svg"].includes(event.target.localName)) fitIllustrations(contents); }
      doc.addEventListener("click", click, true);
      doc.addEventListener("keydown", key, true);
      doc.addEventListener("selectionchange", changed);
      doc.addEventListener("load", loaded, true);
      attached.set(contents, {frame: contents.window.frameElement, originalFont, cleanup() {
        if (timer !== null) hostWindow.clearTimeout(timer);
        doc.removeEventListener("click", click, true);
        doc.removeEventListener("keydown", key, true);
        doc.removeEventListener("selectionchange", changed);
        doc.removeEventListener("load", loaded, true);
        style.remove();
        if (inheritedJapanese && doc.body?.getAttribute("lang") === "ja") doc.body.removeAttribute("lang");
        if (body) {
          if (originalFont.value) body.style.setProperty("font-family", originalFont.value, originalFont.priority);
          else body.style.removeProperty("font-family");
        }
      }});
      fitIllustrations(contents);
    }
    function prune() {
      for (const [contents, state] of attached) {
        if (state.frame && !state.frame.isConnected) {
          state.cleanup(); attached.delete(contents);
          if (warningOwner === contents) selectionWarning(null);
          if (selectionOwner === contents) setSelection(null);
        }
      }
    }
    function refresh() {
      prune(); localize(); themeOverlay();
      for (const contents of attached.keys()) fitIllustrations(contents);
      paintHighlights();
    }

    function paintHighlights() {
      const rendition = options.getRendition();
      const collection = rendition && typeof rendition.views === "function" ? rendition.views() : [];
      const views = Array.isArray(collection) ? collection : collection.all();
      for (const view of paintedViews.keys()) {
        if (!views.includes(view) || !view.contents) paintedViews.delete(view);
      }
      for (const view of views) {
        if (!view.contents) continue;
        const painted = paintedViews.get(view) || new Map();
        paintedViews.set(view, painted);
        const desired = new Map();
        for (const item of highlights.values()) if (item.sectionIndex === view.index) desired.set(item.cfi, item);
        for (const [cfi, previous] of painted) {
          if (desired.get(cfi) !== previous) { view.unhighlight(cfi); painted.delete(cfi); }
        }
        for (const [cfi, item] of desired) {
          if (painted.has(cfi)) continue;
          try {
            // Validate against the loaded chapter before drawing. A stale note
            // from another edition must never abort chapter rendering.
            const range = view.contents.range(cfi);
            if (!range || range.collapsed || !range.toString()) continue;
            view.highlight(cfi, {id:item.id}, null, "manjian-highlight", {
              fill: highlightColors[item.color], "fill-opacity": "0.35", "mix-blend-mode": "normal"
            });
            painted.set(cfi, item);
          } catch (_) { /* Leave an unresolved anchor undrawn; the text still loads. */ }
        }
        if (painted.size && view.pane) {
          try { view.pane.render(); } catch (_) { /* A removed view needs no redraw. */ }
        }
      }
    }
    function highlight(value) {
      if (!value || typeof value.id !== "string" || !value.id || value.id.length > 128 ||
          /[\x00-\x1f]/.test(value.id) || typeof value.cfi !== "string" || value.cfi.length > 8192 ||
          !Object.prototype.hasOwnProperty.call(highlightColors, value.color)) throw new Error("Invalid highlight");
      const cfi = new hostWindow.ePub.CFI(value.cfi);
      if (!cfi.range || !options.getBook().spine.get(cfi.spinePos)) throw new Error("Invalid highlight range");
      if (!highlights.has(value.id) && highlights.size >= 2000) throw new Error("Too many highlights");
      highlights.delete(value.id);
      highlights.set(value.id, {id:value.id, cfi:value.cfi, color:value.color, sectionIndex:cfi.spinePos});
      paintHighlights();
    }
    function command(name, value) {
      if (disposed) return null;
      if (name === "clearSelection") clearSelection();
      else if (name === "highlight") highlight(value);
      else if (name === "removeHighlight") {
        const previous = highlights.get(value && value.id);
        if (previous) { highlights.delete(previous.id); paintHighlights(); }
      } else if (name === "clearHighlights") {
        highlights.clear();
        paintHighlights();
      } else throw new Error("Unknown interaction command");
      return null;
    }
    function destroy() {
      if (disposed) return;
      closeOverlay();
      command("clearHighlights");
      clearSelection();
      disposed = true;
      for (const state of attached.values()) state.cleanup();
      attached.clear();
      paintedViews.clear();
      hostWindow.removeEventListener("keydown", readerKey, true);
      hostWindow.removeEventListener("resize", refresh);
    }
    hostWindow.addEventListener("keydown", readerKey, true);
    hostWindow.addEventListener("resize", refresh);
    return {attach, prune, refresh, command, closeOverlay, destroy, isModalOpen: () => overlay !== null};
  }
  window.ManjianEpubInteractions = {create};
})();
