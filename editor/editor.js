// ============================================================================
// 4. UI RENDERING, BRACKET MATCHING, AUTO-CLOSING & TREE VIEW
// ============================================================================
const textarea = document.getElementById("code-input");
const highlightLayer = document.getElementById("highlight-layer");
const gutter = document.getElementById("gutter");
const statusEl = document.getElementById("status");
const treeContainer = document.getElementById("tree-container");
const sidebar = document.getElementById("sidebar");
const fileNameEl = document.getElementById("file-name");
const fileInput = document.getElementById("file-input");
const evalResultEl = document.getElementById("eval-result");
const evalPanelEl = document.getElementById("eval-panel");
const evalInitialBindingsEl = document.getElementById("eval-initial-bindings");
const evalRunBindingsEl = document.getElementById("eval-run-bindings");
const url = "http://127.0.0.1:8765"

function renderEvalResult(ok, text) {
    evalResultEl.textContent = text;
    evalResultEl.className = ok ? "ok" : "err";
}

async function evaluateCurrentCode() {
    renderEvalResult(true, "Eval: running...");
    try {
        const initialBindings = evalInitialBindingsEl.value.trim();
        const evalBindings = evalRunBindingsEl.value.trim();
        const response = await fetch(`${url}/eval`, {
            method: "POST",
            headers: {"Content-Type": "application/json"},
            body: JSON.stringify({
                code: textarea.value,
                initialBindings,
                evalBindings
            })
        });
        const payload = await response.json();
        if (!response.ok || !payload.ok) {
            const message = payload && payload.message ? payload.message : `HTTP ${response.status}`;
            renderEvalResult(false, `Eval error: ${message}`);
            return;
        }
        const formatted = typeof payload.result === "string"
            ? payload.result
            : JSON.stringify(payload.result);
        renderEvalResult(true, `Eval => ${formatted}`);
    } catch (err) {
        renderEvalResult(false, `Eval error: ${err.message}`);
    }
}

function escapeHtml(str) {
    return str.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function renderTreeNode(node, isRoot = false) {
    const el = document.createElement("div");
    el.className = "tree-node" + (isRoot ? " root" : "");

    const children = [];
    if (node.children) children.push(...node.children);
    if (node.path) children.push(node.path);
    if (node.segments) children.push(...node.segments);

    const hasChildren = children.length > 0;
    const row = document.createElement("div");
    row.className = "tree-row";

    const toggle = document.createElement("span");
    toggle.className = "tree-toggle";
    toggle.textContent = hasChildren ? "▼" : "•";
    row.appendChild(toggle);

    const ruleSpan = document.createElement("span");
    ruleSpan.className = "tree-rule";
    ruleSpan.textContent = node.rule;
    row.appendChild(ruleSpan);

    const metaSpan = document.createElement("span");
    metaSpan.className = "tree-meta";
    if (node.variant) metaSpan.textContent = `(${node.variant})`;
    else if (node.head) metaSpan.textContent = `[head: ${node.head}]`;
    else if (node.lookup) metaSpan.textContent = `→ env lookup`;
    else if (node.desugarsTo) metaSpan.textContent = `→ ${node.desugarsTo}`;
    else if (node.scalarType) metaSpan.textContent = `(${node.scalarType})`;
    else if (node.kind) metaSpan.textContent = `(${node.kind})`;
    else if (node.semantics) metaSpan.textContent = `(${node.semantics})`;
    row.appendChild(metaSpan);

    if (node.value !== undefined || node.fullPath !== undefined) {
        const valSpan = document.createElement("span");
        valSpan.className = "tree-val";
        valSpan.textContent = node.fullPath !== undefined ? node.fullPath : node.value;
        row.appendChild(valSpan);
    }

    el.appendChild(row);

    if (hasChildren) {
        const childrenWrap = document.createElement("div");
        childrenWrap.className = "tree-children";
        children.forEach(ch => childrenWrap.appendChild(renderTreeNode(ch, false)));
        el.appendChild(childrenWrap);

        row.addEventListener("click", () => {
            const collapsed = el.classList.toggle("collapsed");
            toggle.textContent = collapsed ? "▶" : "▼";
        });
    }

    return el;
}

function updateEditor() {
    const code = textarea.value;
    const cursor = textarea.selectionStart;
    const tokens = tokenize(code);
    const {ast, errors, parenPairs, unmatchedParens, formHeads, symPathTokens, optPathTokens} = parseProgram(tokens);

    // Update line numbers
    const lineCount = code.split("\n").length;
    gutter.innerHTML = Array.from({length: lineCount}, (_, i) => i + 1).join("<br>");

    // Active parenthesis matching around cursor
    let activeParenIdx = -1;
    for (let i = 0; i < tokens.length; i++) {
        const t = tokens[i];
        if (t.type === "punct" && (t.value === "(" || t.value === ")") && (cursor === t.start || cursor === t.end)) {
            activeParenIdx = i;
            break;
        }
    }
    const matchedPairIdx = activeParenIdx !== -1 ? parenPairs.get(activeParenIdx) : -1;

    // Build highlighted HTML
    let html = "";
    tokens.forEach((tok, idx) => {
        const safe = escapeHtml(tok.value);
        if (tok.type === "whitespace") {
            html += safe;
        } else if (tok.type === "punct") {
            let cls = "tok-paren";
            if (unmatchedParens.has(idx)) cls += " tok-paren-err";
            else if (idx === activeParenIdx || idx === matchedPairIdx) cls += " tok-paren-match";
            html += `<span class="${cls}">${safe}</span>`;
        } else if (optPathTokens.has(idx)) {
            html += `<span class="${tok.type === "dot" ? "tok-dot" : "tok-opt-sym"}">${safe}</span>`;
        } else if (symPathTokens.has(idx)) {
            html += `<span class="${tok.type === "dot" ? "tok-dot" : "tok-sym-ref"}">${safe}</span>`;
        } else if (formHeads.has(idx)) {
            html += `<span class="tok-head">${safe}</span>`;
        } else if (tok.type === "atom") {
            html += `<span class="tok-bare-str">${safe}</span>`;
        } else {
            html += `<span class="tok-${tok.type}">${safe}</span>`;
        }
    });

    if (code.endsWith("\n")) html += " ";
    highlightLayer.innerHTML = html;

    // Status bar
    if (errors.length === 0) {
        statusEl.textContent = `Valid (${ast.variant})`;
        statusEl.className = "ok";
    } else {
        statusEl.textContent = `Error: ${errors[0].message}`;
        statusEl.className = "err";
    }

    // Render syntax tree
    treeContainer.innerHTML = "";
    treeContainer.appendChild(renderTreeNode(ast, true));
}

// Auto-closing & smart bracket/quote editing
const PAIRS = {"(": ")", '"': '"', "`": "`"};

textarea.addEventListener("keydown", (e) => {
    const start = textarea.selectionStart;
    const end = textarea.selectionEnd;
    const val = textarea.value;

    // Ctrl+Shift+F format shortcut
    if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === "f") {
        e.preventDefault();
        textarea.value = format(textarea.value);
        updateEditor();
        return;
    }

    // Ctrl+Enter evaluate shortcut
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
        e.preventDefault();
        evaluateCurrentCode();
        return;
    }

    // Tab -> 2 spaces
    if (e.key === "Tab") {
        e.preventDefault();
        textarea.value = val.slice(0, start) + "  " + val.slice(end);
        textarea.selectionStart = textarea.selectionEnd = start + 2;
        updateEditor();
        return;
    }

    // Skip over closing delimiter if already present
    if ((e.key === ")" || e.key === '"' || e.key === "`") && start === end && val[start] === e.key) {
        e.preventDefault();
        textarea.selectionStart = textarea.selectionEnd = start + 1;
        updateEditor();
        return;
    }

    // Auto-close (, ", `
    if (PAIRS[e.key]) {
        e.preventDefault();
        const closeChar = PAIRS[e.key];
        if (start !== end) {
            const selected = val.slice(start, end);
            textarea.value = val.slice(0, start) + e.key + selected + closeChar + val.slice(end);
            textarea.selectionStart = start + 1;
            textarea.selectionEnd = end + 1;
        } else {
            textarea.value = val.slice(0, start) + e.key + closeChar + val.slice(end);
            textarea.selectionStart = textarea.selectionEnd = start + 1;
        }
        updateEditor();
        return;
    }

    // Backspace deletes empty (), "", `` pairs together
    if (e.key === "Backspace" && start === end && start > 0) {
        const prev = val[start - 1];
        const next = val[start];
        if (PAIRS[prev] && PAIRS[prev] === next) {
            e.preventDefault();
            textarea.value = val.slice(0, start - 1) + val.slice(start + 1);
            textarea.selectionStart = textarea.selectionEnd = start - 1;
            updateEditor();
            return;
        }
    }

    // Enter inside () indents cleanly
    if (e.key === "Enter" && start === end && val[start - 1] === "(" && val[start] === ")") {
        e.preventDefault();
        const lineStart = val.lastIndexOf("\n", start - 1) + 1;
        const currentIndent = val.slice(lineStart, start).match(/^\s*/)[0];
        const insert = "\n" + currentIndent + "  \n" + currentIndent;
        textarea.value = val.slice(0, start) + insert + val.slice(end);
        textarea.selectionStart = textarea.selectionEnd = start + 1 + currentIndent.length + 2;
        updateEditor();
    }
});

// Toolbar buttons
document.getElementById("btn-new").addEventListener("click", () => {
    textarea.value = "";
    fileNameEl.textContent = "untitled.lisp";
    updateEditor();
    textarea.focus();
});

document.getElementById("btn-open").addEventListener("click", () => fileInput.click());

fileInput.addEventListener("change", (e) => {
    const file = e.target.files[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = (ev) => {
        textarea.value = ev.target.result;
        fileNameEl.textContent = file.name;
        updateEditor();
    };
    reader.readAsText(file);
    fileInput.value = "";
});

document.getElementById("btn-save").addEventListener("click", () => {
    const blob = new Blob([textarea.value], {type: "text/plain;charset=utf-8"});
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = fileNameEl.textContent || "untitled.lisp";
    a.click();
    URL.revokeObjectURL(a.href);
});

document.getElementById("btn-format").addEventListener("click", () => {
    textarea.value = format(textarea.value);
    updateEditor();
});

document.getElementById("btn-toggle-eval-panel").addEventListener("click", () => {
    const isVisible = evalPanelEl.classList.toggle("visible");
    if (isVisible) evalInitialBindingsEl.focus();
});

document.getElementById("btn-eval").addEventListener("click", () => {
    evaluateCurrentCode();
});

const toggleTreeBtn = document.getElementById("btn-toggle-tree");
toggleTreeBtn.addEventListener("click", () => {
    const isHidden = sidebar.classList.toggle("hidden");
    toggleTreeBtn.textContent = isHidden ? "Show Tree" : "Hide Tree";
});

document.getElementById("btn-expand-all").addEventListener("click", () => {
    treeContainer.querySelectorAll(".tree-node").forEach(n => {
        n.classList.remove("collapsed");
        const t = n.querySelector(".tree-toggle");
        if (t && t.textContent === "▶") t.textContent = "▼";
    });
});

document.getElementById("btn-collapse-all").addEventListener("click", () => {
    treeContainer.querySelectorAll(".tree-node:not(.root)").forEach(n => {
        if (n.querySelector(".tree-children")) {
            n.classList.add("collapsed");
            const t = n.querySelector(".tree-toggle");
            if (t) t.textContent = "▶";
        }
    });
});

textarea.addEventListener("input", updateEditor);
textarea.addEventListener("click", updateEditor);
textarea.addEventListener("keyup", updateEditor);
textarea.addEventListener("scroll", () => {
    highlightLayer.scrollTop = textarea.scrollTop;
    highlightLayer.scrollLeft = textarea.scrollLeft;
    gutter.scrollTop = textarea.scrollTop;
});
