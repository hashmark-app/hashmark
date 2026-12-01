// Runs in the app's isolated content world, never in the page world.
// Page (author) JavaScript is disabled entirely; this script is the only code
// that runs in the preview. It must not trust anything in the DOM.
(() => {
  "use strict";
  const doc = document;
  const getById = Document.prototype.getElementById;
  const querySelectorAll = Document.prototype.querySelectorAll;
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdr;
  const post = (message) => { if (handler) handler.postMessage(message); };
  const content = () => getById.call(doc, "mdr-content");

  // ---- Table cells you can edit in place --------------------------------
  // A clicked cell shows its markdown source and becomes editable (plain text only).
  // Tab / Shift-Tab move between cells (Tab on the last cell adds a row), Return
  // finishes, Escape cancels. The app rewrites the table source, keeping it aligned.
  const tableHandler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdrTable;
  const mathHandler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mdrMath;

  // Math past the first thousand expressions arrives as placeholders (holding their TeX). As
  // the view moves, the placeholders within a few screens of it are found by binary search
  // (they're in document order) and rendered by the app, in batches. (An IntersectionObserver
  // watching 16,000 placeholders cost WebKit time on every frame.)
  let mathNodes = [];
  const mathQueue = new Set();
  let mathInFlight = false;
  let mathCheckScheduled = false;
  const mathMargin = 4000;
  const mathStats = { batches: 0, nodes: 0, ms: 0, max: 0 };
  function observeMath() {
    mathQueue.clear();
    mathNodes = mathHandler ? Array.from(doc.querySelectorAll("#mdr-content .mdr-math-pending")) : [];
    if (mathNodes.length) checkMath();
  }
  function checkMath() {
    if (!mathNodes.length || mathInFlight) return;
    let lo = 0, hi = mathNodes.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (mathNodes[mid].getBoundingClientRect().bottom < -mathMargin) lo = mid + 1; else hi = mid;
    }
    const limit = window.innerHeight + mathMargin;
    for (let k = lo; k < mathNodes.length && mathQueue.size < 150; k++) {
      const node = mathNodes[k];
      if (!node.classList.contains("mdr-math-pending")) continue;
      if (node.getBoundingClientRect().top > limit) break;
      mathQueue.add(node);
    }
    requestMath();
  }
  doc.addEventListener("scroll", () => {
    if (mathCheckScheduled || !mathNodes.length) return;
    mathCheckScheduled = true;
    setTimeout(() => { mathCheckScheduled = false; checkMath(); }, 100);
  }, { passive: true, capture: true });
  // Blocks above the view holding math about to render, with their heights: when the math
  // renders they may change height, and the view is moved by as much so it doesn't jump.
  // (Hit-testing for the block at the top of the view took seconds on a 10 MB page.)
  function blocksAbove(nodes) {
    const blocks = new Map();
    for (const node of nodes) {
      const block = node.closest("[data-line]") || node;
      if (blocks.has(block)) continue;
      const rect = block.getBoundingClientRect();
      if (rect.top < 0) blocks.set(block, rect.height);
    }
    return blocks;
  }
  function requestMath() {
    if (mathInFlight || !mathQueue.size) return;
    const batch = [];
    for (const node of mathQueue) { batch.push(node); if (batch.length >= 150) break; }
    for (const node of batch) mathQueue.delete(node);
    mathInFlight = true;
    const items = batch.map((node) => ({ tex: node.getAttribute("data-tex") || "", display: node.classList.contains("mdr-math-display") }));
    Promise.resolve(mathHandler.postMessage({ items })).then((results) => {
      if (!Array.isArray(results)) return;
      const t0 = performance.now();
      const above = blocksAbove(batch);
      batch.forEach((node, i) => {
        const html = results[i];
        if (typeof html !== "string" || !node.isConnected) return;
        node.innerHTML = html; // sanitized MathML from the app's renderer
        node.classList.remove("mdr-math-pending");
        node.removeAttribute("data-tex");
      });
      let moved = 0;
      for (const [block, height] of above) if (block.isConnected) moved += block.getBoundingClientRect().height - height;
      if (Math.abs(moved) >= 1) window.scrollBy(0, moved);
      const ms = performance.now() - t0;
      mathStats.batches++; mathStats.nodes += batch.length; mathStats.ms += ms; mathStats.max = Math.max(mathStats.max, ms);
    }).catch(() => {}).finally(() => { mathInFlight = false; checkMath(); });
  }
  const ask = (message) => tableHandler ? tableHandler.postMessage(message) : Promise.resolve(null);
  let editing = null;      // { cell, line, row, col, original, html }
  let pendingFocus = null; // { line, row, col } to start editing after the next update

  const cellPosition = (cell) => {
    const table = cell.closest("table");
    const root = content();
    if (!table || !root || !root.contains(table)) return null;
    const line = parseInt(table.getAttribute("data-line"), 10);
    if (!(line > 0)) return null;
    const tr = cell.parentElement;
    const row = Array.prototype.indexOf.call(table.rows, tr);
    const col = Array.prototype.indexOf.call(tr.cells, cell);
    return row < 0 || col < 0 ? null : { table, line, row, col };
  };
  const findTable = (line) => {
    const root = content();
    return root ? root.querySelector('table[data-line="' + line + '"]') : null;
  };
  const cellAt = (table, row, col) => (table && table.rows[row] && table.rows[row].cells[col]) || null;

  const beginEdit = async (cell, carryText) => {
    const pos = cellPosition(cell);
    if (!pos || (editing && editing.cell === cell)) return;
    if (editing) await commit();
    const source = await ask({ type: "cellSource", line: pos.line, row: pos.row, col: pos.col });
    if (typeof source !== "string" || editing) return;
    // The preview may have re-rendered while we waited: find the same cell again.
    if (!cell.isConnected) cell = cellAt(findTable(pos.line), pos.row, pos.col);
    if (!cell) return;
    if (pendingFocus && pendingFocus.line === pos.line && pendingFocus.row === pos.row && pendingFocus.col === pos.col) {
      pendingFocus = null;
    }
    enterEdit(cell, pos, source, carryText != null ? carryText : source);
  };

  // Puts `cell` in edit mode showing `text` (its markdown source is `source`), caret at the end.
  const enterEdit = (cell, pos, source, text) => {
    editing = { cell, line: pos.line, row: pos.row, col: pos.col, original: source, html: cell.innerHTML };
    cell.textContent = text;
    cell.setAttribute("contenteditable", "plaintext-only");
    cell.classList.add("mdr-editing");
    cell.focus();
    const range = doc.createRange();
    range.selectNodeContents(cell);
    range.collapse(false);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
  };

  const finish = (e, restore) => {
    e.cell.removeAttribute("contenteditable");
    e.cell.classList.remove("mdr-editing");
    if (restore) e.cell.innerHTML = e.html; // unchanged: show the rendered cell again
  };

  const commit = async () => {
    if (!editing) return false;
    const e = editing;
    editing = null;
    const text = e.cell.innerText.replace(/[\r\n]+/g, " ").trim();
    const changed = text !== e.original.trim();
    finish(e, !changed);
    if (changed) await ask({ type: "setCell", line: e.line, row: e.row, col: e.col, text });
    return changed;
  };

  const cancel = () => {
    if (!editing) return;
    const e = editing;
    editing = null;
    finish(e, true);
  };

  const move = async (delta) => {
    if (!editing) return;
    const { line, row, col, cell } = editing;
    const table = cell.closest("table");
    const width = table.rows[0] ? table.rows[0].cells.length : 1;
    let index = row * width + col + delta;
    const rowCount = table.rows.length;
    await commit();
    if (index < 0) return;
    if (index >= rowCount * width) {
      await ask({ type: "addRow", line });
      pendingFocus = { line, row: rowCount, col: 0 };
      return;
    }
    const target = { line, row: Math.floor(index / width), col: index % width };
    pendingFocus = target; // survives a re-render
    const next = cellAt(findTable(line), target.row, target.col);
    if (next) beginEdit(next);
  };

  doc.addEventListener("keydown", (event) => {
    if (!editing || event.target !== editing.cell) return;
    if (event.key === "Tab") { event.preventDefault(); move(event.shiftKey ? -1 : 1); }
    else if (event.key === "Enter") { event.preventDefault(); commit(); }
    else if (event.key === "Escape") { event.preventDefault(); cancel(); }
  }, true);

  doc.addEventListener("focusout", (event) => {
    if (editing && event.target === editing.cell) commit();
  }, true);

  let pending = null; // pieces of a large page being handed over (receivePart)
  const api = {
    // shift (optional, for external reloads): { after, delta } — source lines after `after`
    // moved by `delta`; the block at the top of the view stays at the top.
    update(html, shift) {
      const container = content();
      if (!container) return false;
      let anchor = null;
      if (shift) {
        for (const node of querySelectorAll.call(doc, "#mdr-content [data-line]")) {
          const top = node.getBoundingClientRect().top;
          if (top >= -1) { anchor = { line: parseInt(node.getAttribute("data-line"), 10), top }; break; }
        }
      }
      // Keep an in-progress cell edit across re-renders.
      const carry = editing ? { line: editing.line, row: editing.row, col: editing.col, text: editing.cell.innerText,
                                original: editing.original } : null;
      editing = null;
      // See .mdr-large in preview.css.
      container.classList.toggle("mdr-large", html.length > 2000000);
      // A selection left in the page (e.g. by Find) made replacing a large page very slow in WebKit.
      const selection = window.getSelection();
      if (selection && selection.rangeCount) selection.removeAllRanges();
      container.innerHTML = html;
      observeMath();
      if (anchor && anchor.line > 0) {
        const line = anchor.line > shift.after ? anchor.line + shift.delta : anchor.line;
        let best = null;
        for (const node of querySelectorAll.call(doc, "#mdr-content [data-line]")) {
          const n = parseInt(node.getAttribute("data-line"), 10);
          if (n <= line && (!best || n > best.n)) best = { node, n };
        }
        if (best) window.scrollBy(0, best.node.getBoundingClientRect().top - anchor.top);
      }
      const target = carry || pendingFocus;
      if (target) {
        const cell = cellAt(findTable(target.line), target.row, target.col);
        if (!cell) pendingFocus = null;
        // The cell being edited carries on at once (its source is already known): asking the app
        // for it again left a moment with no cell in edit mode, and keys typed then were lost.
        else if (carry && target === carry) enterEdit(cell, carry, carry.original, carry.text);
        else beginEdit(cell, null);
      }
      return true;
    },

    // A very large page arrives in pieces (so handing it over never holds up the app): each
    // piece is kept until the last one, then the page is updated with them joined.
    receivePart(id, index, part) {
      if (!pending || pending.id !== id) pending = { id, parts: [] };
      pending.parts[index] = part;
      return true;
    },
    updateFromParts(id, count, shift) {
      if (!pending || pending.id !== id || pending.parts.length !== count) { pending = null; return false; }
      const html = pending.parts.join("");
      pending = null;
      return api.update(html, shift);
    },

    mathStats() { return mathStats; },

    // Finished diagrams replace their placeholders in place (items: [{key, html}], made by
    // the app's sanitizer), so the rest of the page is left alone.
    replaceDiagrams(items) {
      let replaced = 0;
      for (const item of items) {
        const old = doc.querySelector('[data-diagram-key="' + item.key + '"]');
        if (!old) continue;
        const template = doc.createElement("template");
        template.innerHTML = item.html;
        const node = template.content.firstElementChild;
        if (!node) continue;
        const line = old.getAttribute("data-line");
        if (line) node.setAttribute("data-line", line);
        old.replaceWith(node);
        replaced++;
      }
      return replaced;
    },

    // Scroll so that the given (fractional) source line is at the top.
    scrollToLine(line) {
      const nodes = querySelectorAll.call(doc, "#mdr-content [data-line]");
      let before = null, after = null;
      for (const node of nodes) {
        const n = parseInt(node.getAttribute("data-line"), 10);
        if (!(n > 0)) continue;
        if (n <= line) {
          if (!before || n >= before.line) before = { node, line: n };
        } else if (!after || n < after.line) {
          after = { node, line: n };
        }
      }
      const top = (node) => node.getBoundingClientRect().top + window.scrollY;
      let y = 0;
      if (before) {
        y = top(before.node);
        if (after && after.line > before.line) {
          const fraction = (line - before.line) / (after.line - before.line);
          y += (top(after.node) - y) * Math.max(0, Math.min(1, fraction));
        }
        y -= 16;
      }
      window.scrollTo(0, Math.max(0, y));
    },

    // Briefly highlights the blocks covering source lines first…last (changed on disk).
    // With Reduce Motion the CSS shows nothing: the content just updates.
    flash(first, last) {
      const root = content();
      if (!root) return 0;
      const nodes = Array.from(querySelectorAll.call(doc, "#mdr-content [data-line]"));
      let picked = nodes.filter((n) => {
        const line = parseInt(n.getAttribute("data-line"), 10);
        return line >= first && line <= last;
      });
      if (picked.length === 0) {
        // The change is inside a block that starts earlier (a long paragraph, a table row…).
        let best = null;
        for (const n of nodes) {
          const line = parseInt(n.getAttribute("data-line"), 10);
          if (line <= first && (!best || line >= parseInt(best.getAttribute("data-line"), 10))) best = n;
        }
        if (best) picked = [best];
      }
      // Outermost blocks only (a list, not each of its items as well).
      picked = picked.filter((n) => !picked.some((other) => other !== n && other.contains(n)));
      for (const n of picked) {
        n.classList.remove("mdr-changed");
        void n.offsetWidth; // restart the animation if it's already running
        n.classList.add("mdr-changed");
        setTimeout(() => n.classList.remove("mdr-changed"), 1700);
      }
      return picked.length;
    },

    snapshot() {
      const container = content();
      return {
        text: container ? container.innerText : "",
        html: container ? container.innerHTML : "",
        title: doc.title,
        scripts: querySelectorAll.call(doc, "script").length,
      };
    },
  };
  Object.freeze(api);
  Object.defineProperty(window, "__mdr", { value: api, writable: false, configurable: false });

  doc.addEventListener("click", (event) => {
    const target = event.target;
    if (!target || target.nodeType !== 1) return;

    if (target.tagName === "INPUT" && target.type === "checkbox" &&
        target.classList.contains("task-list-item-checkbox")) {
      const line = parseInt(target.getAttribute("data-task-line"), 10);
      if (line > 0) post({ type: "toggleTask", line, checked: !!target.checked });
      return;
    }

    const cell = target.closest("td, th");
    if (cell && !target.closest("a[href], input") && cellPosition(cell)) {
      if (!editing || editing.cell !== cell) { event.preventDefault(); beginEdit(cell); }
      return;
    }

    const anchor = target.closest("a[href]");
    if (anchor) {
      const href = anchor.getAttribute("href") || "";
      if (href.startsWith("#")) {
        event.preventDefault();
        let id = href.slice(1);
        try { id = decodeURIComponent(id); } catch (_) {}
        const el = getById.call(doc, id) || doc.getElementsByName(id)[0];
        if (el) el.scrollIntoView({ block: "start" });
      }
    }
  }, true);

  post({ type: "ready" });
})();
