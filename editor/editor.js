// ============================================================================
// UI RENDERING, AUTO-CLOSING, EVAL/PARSE, & TREE VIEW
// ============================================================================
const textarea = document.getElementById("code-input");
const highlightLayer = document.getElementById("highlight-layer");
const gutter = document.getElementById("gutter");
const statusEl = document.getElementById("status");
const treeContainer = document.getElementById("tree-container");
const sidebar = document.getElementById("sidebar");
const evalResultEl = document.getElementById("eval-result");
const evalPanelEl = document.getElementById("eval-panel");
const globalEnvListEl = document.getElementById("global-env-list");
const evalEnvListEl = document.getElementById("eval-env-list");
const bindingRowTemplateEl = document.getElementById("binding-row-template");
const addGlobalEnvBtn = document.getElementById("btn-add-global-env");
const addEvalEnvBtn = document.getElementById("btn-add-eval-env");
const evalModalEl = document.getElementById("eval-modal");
const evalModalContentEl = document.getElementById("eval-modal-content");
const closeEvalModalBtn = document.getElementById("btn-close-eval-modal");
const formatEvalModalBtn = document.getElementById("btn-format-eval-modal");
const copyEvalModalBtn = document.getElementById("btn-copy-eval-modal");
const evalLoadingOverlayEl = document.getElementById("eval-loading-overlay");
const evalBtnEl = document.getElementById("btn-eval");
const parseBtnEl = document.getElementById("btn-parse");
const formatBtnEl = document.getElementById("btn-format");
const formatCopyBtnEl = document.getElementById("btn-format-copy");
const indentSizeEl = document.getElementById("indent-size");
const apiBaseUrl = window.location.origin;
let lastEvalResponseText = "No evaluation response yet.";
const EDITOR_SETTINGS_KEY = "interpreter.editor.settings";
const DEFAULT_INDENT_WIDTH = 2;
let pendingIndentInsertionAfterEnter = false;

function clampIndentWidth(value) {
    const numeric = Number.parseInt(value, 10);
    if (Number.isNaN(numeric)) return DEFAULT_INDENT_WIDTH;
    return Math.min(8, Math.max(1, numeric));
}

function loadEditorSettings() {
    try {
        const parsed = JSON.parse(localStorage.getItem(EDITOR_SETTINGS_KEY) || "{}");
        return {indentWidth: clampIndentWidth(parsed.indentWidth)};
    } catch (_err) {
        return {indentWidth: DEFAULT_INDENT_WIDTH};
    }
}

function saveEditorSettings(settings) {
    localStorage.setItem(EDITOR_SETTINGS_KEY, JSON.stringify(settings));
}

function getIndentWidth() {
    return clampIndentWidth(indentSizeEl.value);
}

function getActiveIndentUnit() {
    return " ".repeat(getIndentWidth());
}

function applyEditorSettings(settings) {
    indentSizeEl.value = clampIndentWidth(settings.indentWidth);
    const tabSize = String(getIndentWidth());
    textarea.style.tabSize = tabSize;
    highlightLayer.style.tabSize = tabSize;
}

function setEvalModalContent(text) {
    lastEvalResponseText = text;
    evalModalContentEl.textContent = text;
}

function openEvalModal() {
    evalModalContentEl.textContent = lastEvalResponseText;
    evalModalEl.classList.remove("hidden");
}

function closeEvalModal() {
    evalModalEl.classList.add("hidden");
}

function formatEvalModalContent() {
    const text = lastEvalResponseText || "";
    try {
        const parsed = JSON.parse(text);
        setEvalModalContent(JSON.stringify(parsed, null, 2));
    } catch (_err) {
        // Keep plain text responses unchanged when they are not valid JSON.
        setEvalModalContent(text.trim());
    }
}

async function copyEvalModalContent() {
    const text = lastEvalResponseText || "";
    if (!text) return;
    try {
        await copyTextToClipboard(text);

        const previousText = copyEvalModalBtn.textContent;
        copyEvalModalBtn.textContent = "Copied";
        setTimeout(() => {
            copyEvalModalBtn.textContent = previousText;
        }, 1200);
    } catch (_err) {
        copyEvalModalBtn.textContent = "Copy failed";
        setTimeout(() => {
            copyEvalModalBtn.textContent = "Copy";
        }, 1200);
    }
}

async function copyTextToClipboard(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
        return;
    }

    const copyArea = document.createElement("textarea");
    copyArea.value = text;
    copyArea.setAttribute("readonly", "true");
    copyArea.style.position = "fixed";
    copyArea.style.opacity = "0";
    document.body.appendChild(copyArea);
    copyArea.select();
    document.execCommand("copy");
    document.body.removeChild(copyArea);
}

function setEvaluationBusy(isBusy) {
    evalLoadingOverlayEl.classList.toggle("hidden", !isBusy);
    evalBtnEl.disabled = isBusy;
    parseBtnEl.disabled = isBusy;
}

function setFormatBusy(isBusy) {
    formatBtnEl.disabled = isBusy;
    formatCopyBtnEl.disabled = isBusy;
    indentSizeEl.disabled = isBusy;
    parseBtnEl.disabled = isBusy;
}

async function formatCodeWithBackend(code, options = {}) {
    const payload = {code};
    if (Number.isInteger(options.indentWidth)) payload.indentWidth = options.indentWidth;
    if (options.formatStyle) payload.formatStyle = options.formatStyle;

    const response = await fetch(`${apiBaseUrl}/format`, {
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify(payload)
    });
    const body = await response.text();
    if (!response.ok) {
        throw new Error(body || `HTTP ${response.status}`);
    }
    return body;
}

async function parseCodeWithBackend(code) {
    const response = await fetch(`${apiBaseUrl}/parse`, {
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify({code})
    });
    const rawBody = await response.text();
    let payload = null;
    try {
        payload = rawBody ? JSON.parse(rawBody) : null;
    } catch (_err) {
        payload = null;
    }

    if (!payload) {
        throw new Error(rawBody || `HTTP ${response.status}`);
    }
    return {payload, status: response.status, rawBody};
}

async function applyFormattingToEditor() {
    setFormatBusy(true);
    try {
        textarea.value = await formatCodeWithBackend(textarea.value, {
            indentWidth: getIndentWidth(),
            formatStyle: "block"
        });
        updateEditor();
        return true;
    } catch (err) {
        renderEvalResult(false, `Format error: ${err.message}`);
        setEvalModalContent(`Formatting failed:\n${err.message}`);
        return false;
    } finally {
        setFormatBusy(false);
    }
}

function renderEvalResult(ok, text) {
    evalResultEl.textContent = text;
    evalResultEl.className = ok ? "ok" : "err";
}

function createBindingRow(name = "", value = "") {
    const row = bindingRowTemplateEl.content.firstElementChild.cloneNode(true);
    row.querySelector(".binding-name").value = name;
    row.querySelector(".binding-value").value = value;
    return row;
}

function addBindingRow(listEl, name = "", value = "") {
    const row = createBindingRow(name, value);
    listEl.appendChild(row);
    return row;
}

function isBindingRowComplete(rowEl) {
    const nameEl = rowEl.querySelector(".binding-name");
    const valueEl = rowEl.querySelector(".binding-value");
    return !!nameEl && !!valueEl && nameEl.value.trim() !== "" && valueEl.value.trim() !== "";
}

function ensureAtLeastOneBindingRow(listEl) {
    if (!listEl.querySelector(".binding-row")) {
        addBindingRow(listEl);
    }
}

function clearBindingValidation(listEl) {
    listEl.querySelectorAll(".binding-input.invalid").forEach((el) => {
        el.classList.remove("invalid");
    });
}

function buildBindingsFromList(listEl, envLabel) {
    clearBindingValidation(listEl);
    const pairs = [];
    const errors = [];
    const rows = listEl.querySelectorAll(".binding-row");

    rows.forEach((row, idx) => {
        const nameEl = row.querySelector(".binding-name");
        const valueEl = row.querySelector(".binding-value");
        const name = nameEl.value.trim();
        const value = valueEl.value.trim();

        if (!name && !value) return;

        if (!name || !value) {
            if (!name) nameEl.classList.add("invalid");
            if (!value) valueEl.classList.add("invalid");
            errors.push(`${envLabel}: row ${idx + 1} needs both name and value.`);
            return;
        }

        pairs.push(`${name} = ${serializeBindingValue(value)}`);
    });

    return {
        serialized: pairs.join(", "),
        errors
    };
}

function serializeBindingValue(value) {
    // Bare words in the environment editor are user-entered values, not code
    // expressions. Quote identifier-like words so `foo = ada` binds "ada".
    if (/^[A-Za-z_][A-Za-z0-9_-]*$/.test(value) && value !== "t" && value !== "nil") {
        return "`" + value.replace(/`/g, "``") + "`";
    }
    return value;
}

function collectEvaluationBindings() {
    const globalEnv = buildBindingsFromList(globalEnvListEl, "Global environment");
    const evalEnv = buildBindingsFromList(evalEnvListEl, "Evaluation environment");
    const errors = [...globalEnv.errors, ...evalEnv.errors];

    if (errors.length > 0) {
        return {ok: false, errorText: errors.join("\n")};
    }

    return {
        ok: true,
        globalEnv: globalEnv.serialized,
        evalEnv: evalEnv.serialized
    };
}

async function evaluateCurrentCode() {
    const bindingsPayload = collectEvaluationBindings();
    if (!bindingsPayload.ok) {
        renderEvalResult(false, "Eval error: fix environment bindings first");
        setEvalModalContent(bindingsPayload.errorText);
        return;
    }

    renderEvalResult(true, "Eval: waiting for response...");
    setEvalModalContent("Waiting for response...");
    setEvaluationBusy(true);
    try {
        const response = await fetch(`${apiBaseUrl}/eval`, {
            method: "POST",
            headers: {"Content-Type": "application/json"},
            body: JSON.stringify({
                code: textarea.value,
                globalEnv: bindingsPayload.globalEnv,
                evalEnv: bindingsPayload.evalEnv
            })
        });
        const rawBody = await response.text();
        let payload = null;
        try {
            payload = rawBody ? JSON.parse(rawBody) : null;
        } catch (_err) {
            payload = null;
        }

        if (!response.ok || !payload || !payload.ok) {
            const message = payload && payload.message ? payload.message : `HTTP ${response.status}`;
            renderEvalResult(false, `Eval error: ${message}`);
            const errorText =
                [
                    `Status: ${response.status} ${response.statusText}`,
                    "",
                    "Response:",
                    payload ? JSON.stringify(payload, null, 2) : (rawBody || "<empty response>")
                ].join("\n");
            setEvalModalContent(errorText);
            return;
        }
        const formatted = typeof payload.result === "string"
            ? payload.result
            : JSON.stringify(payload.result);
        renderEvalResult(true, `Eval => ${formatted}`);

        // For successful HTTP responses, full view should show only response body.
        const successText = response.status === 200 ? (rawBody || "<empty response>") : JSON.stringify(payload, null, 2);
        setEvalModalContent(successText);
    } catch (err) {
        renderEvalResult(false, `Eval error: ${err.message}`);
        const errorText = `Request failed:\n${err.message}`;
        setEvalModalContent(errorText);
    } finally {
        setEvaluationBusy(false);
    }
}

async function validateCurrentCodeParse() {
    parseBtnEl.disabled = true;
    try {
        const {payload, status, rawBody} = await parseCodeWithBackend(textarea.value);
        if (payload.ok) {
            renderEvalResult(true, "Parse: valid");
            setEvalModalContent(rawBody || JSON.stringify(payload, null, 2));
            return;
        }

        const message = payload.message || `HTTP ${status}`;
        renderEvalResult(false, `Parse error: ${message}`);
        setEvalModalContent(rawBody || JSON.stringify(payload, null, 2));
    } catch (err) {
        renderEvalResult(false, `Parse error: ${err.message}`);
        setEvalModalContent(`Parse request failed:\n${err.message}`);
    } finally {
        parseBtnEl.disabled = false;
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
    const tokens = tokenize(code);
    const {ast, errors, formHeads, symPathTokens, optPathTokens, fnNameTokens, fnParamTokens} = parseProgram(tokens);

    // Update line numbers
    const lineCount = code.split("\n").length;
    gutter.innerHTML = Array.from({length: lineCount}, (_, i) => i + 1).join("<br>");

    // Build highlighted HTML
    let html = "";
    tokens.forEach((tok, idx) => {
        const safe = escapeHtml(tok.value);
        if (tok.type === "whitespace") {
            html += safe;
        } else if (tok.type === "error") {
            html += `<span class="tok-error">${safe}</span>`;
        } else if (tok.type === "newline") {
            html += `<span class="tok-layout">${safe}</span>`;
        } else if (tok.type === "indent" || tok.type === "dedent") {
            // INDENT/DEDENT are parser markers; their matching whitespace
            // token is rendered separately above.
        } else if (fnNameTokens.has(idx)) {
            html += `<span class="tok-fn-name">${safe}</span>`;
        } else if (fnParamTokens.has(idx)) {
            html += `<span class="tok-fn-param">${safe}</span>`;
        } else if (tok.type === "open_paren" || tok.type === "close_paren") {
            html += `<span class="tok-paren">${safe}</span>`;
        } else if (optPathTokens.has(idx)) {
            html += `<span class="tok-opt-sym">${safe}</span>`;
        } else if (symPathTokens.has(idx)) {
            html += `<span class="tok-sym-ref">${safe}</span>`;
        } else if (tok.type === "operator") {
            html += `<span class="tok-operator">${safe}</span>`;
        } else if (tok.type === "keyword") {
            html += `<span class="tok-keyword">${safe}</span>`;
        } else if (formHeads.has(idx)) {
            html += `<span class="tok-function">${safe}</span>`;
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

// Auto-closing and smart bracket/quote editing
const PAIRS = {'"': '"', "`": "`"};

textarea.addEventListener("keydown", async (e) => {
    const start = textarea.selectionStart;
    const end = textarea.selectionEnd;
    const val = textarea.value;

    if (e.key !== "Shift" && e.key !== "Control" && e.key !== "Meta" && e.key !== "Alt" && e.key !== " ") {
        pendingIndentInsertionAfterEnter = false;
    }

    // Ctrl+Shift+F: format
    if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === "f") {
        e.preventDefault();
        await applyFormattingToEditor();
        return;
    }

    // Ctrl+Enter: evaluate
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
        e.preventDefault();
        evaluateCurrentCode();
        return;
    }

    // Ctrl+Shift+P: parse check
    if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === "p") {
        e.preventDefault();
        validateCurrentCodeParse();
        return;
    }

    // Tab inserts one active indentation unit.
    if (e.key === "Tab") {
        e.preventDefault();
        const indentUnit = getActiveIndentUnit();
        textarea.value = val.slice(0, start) + indentUnit + val.slice(end);
        textarea.selectionStart = textarea.selectionEnd = start + indentUnit.length;
        updateEditor();
        return;
    }

    if (e.key === " " && pendingIndentInsertionAfterEnter && start === end) {
        e.preventDefault();
        const indentUnit = getActiveIndentUnit();
        textarea.value = val.slice(0, start) + indentUnit + val.slice(end);
        textarea.selectionStart = textarea.selectionEnd = start + indentUnit.length;
        pendingIndentInsertionAfterEnter = false;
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

    // Continue the current indentation level, opening a nested block after a
    // block-form head such as `let`, `if`, `do`, or `fn`.
    if (e.key === "Enter" && start === end) {
        e.preventDefault();
        const lineStart = val.lastIndexOf("\n", start - 1) + 1;
        const currentIndent = (val.slice(lineStart, start).match(/^ */) || [""])[0];
        const lineText = val.slice(lineStart, start).trim();
        const blockHead = /^(?:fn|let|let\*|set|if|when|cond|do|if-let|when-let|if-let\*|if-let-error|if-let-error\*|if-error|if-error\*)\b/.test(lineText);
        const nextIndent = blockHead ? currentIndent + getActiveIndentUnit() : currentIndent;
        const insert = "\n" + nextIndent;
        textarea.value = val.slice(0, start) + insert + val.slice(end);
        textarea.selectionStart = textarea.selectionEnd = start + 1 + nextIndent.length;
        pendingIndentInsertionAfterEnter = true;
        updateEditor();
    }
});

// Toolbar actions
document.getElementById("btn-new").addEventListener("click", () => {
    textarea.value = "";
    updateEditor();
    textarea.focus();
});

formatBtnEl.addEventListener("click", async () => {
    await applyFormattingToEditor();
});

formatCopyBtnEl.addEventListener("click", async () => {
    const didFormat = await applyFormattingToEditor();
    if (!didFormat) return;

    const formattedText = textarea.value;
    const previousText = formatCopyBtnEl.textContent;
    try {
        await copyTextToClipboard(formattedText);
        formatCopyBtnEl.textContent = "Copied";
    } catch (_err) {
        formatCopyBtnEl.textContent = "Copy failed";
    }
    setTimeout(() => {
        formatCopyBtnEl.textContent = previousText;
    }, 1200);
});

document.getElementById("btn-toggle-eval-panel").addEventListener("click", () => {
    const isVisible = evalPanelEl.classList.toggle("visible");
    if (isVisible) {
        const firstNameInput = evalPanelEl.querySelector(".binding-name");
        if (firstNameInput) firstNameInput.focus();
    }
});

addGlobalEnvBtn.addEventListener("click", () => {
    const row = addBindingRow(globalEnvListEl);
    row.querySelector(".binding-name").focus();
});

addEvalEnvBtn.addEventListener("click", () => {
    const row = addBindingRow(evalEnvListEl);
    row.querySelector(".binding-name").focus();
});

evalPanelEl.addEventListener("click", (e) => {
    if (!e.target.classList.contains("binding-remove-btn")) return;

    const row = e.target.closest(".binding-row");
    const listEl = e.target.closest(".env-bindings-list");
    if (!row || !listEl) return;

    row.remove();
    ensureAtLeastOneBindingRow(listEl);
});

evalPanelEl.addEventListener("keydown", (e) => {
    if (e.key !== "Tab" || e.shiftKey) return;
    if (!e.target.classList.contains("binding-value")) return;

    const currentRow = e.target.closest(".binding-row");
    const listEl = e.target.closest(".env-bindings-list");
    if (!currentRow || !listEl) return;

    const rows = Array.from(listEl.querySelectorAll(".binding-row"));
    const isLastRow = rows.length > 0 && rows[rows.length - 1] === currentRow;
    if (!isLastRow || !isBindingRowComplete(currentRow)) return;

    e.preventDefault();
    const newRow = addBindingRow(listEl);
    const newNameEl = newRow.querySelector(".binding-name");
    if (newNameEl) newNameEl.focus();
});

ensureAtLeastOneBindingRow(globalEnvListEl);
ensureAtLeastOneBindingRow(evalEnvListEl);

evalBtnEl.addEventListener("click", () => {
    evaluateCurrentCode();
});

parseBtnEl.addEventListener("click", () => {
    validateCurrentCodeParse();
});

evalResultEl.addEventListener("click", () => {
    openEvalModal();
});

evalResultEl.addEventListener("keydown", (e) => {
    if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        openEvalModal();
    }
});

closeEvalModalBtn.addEventListener("click", () => {
    closeEvalModal();
});

formatEvalModalBtn.addEventListener("click", () => {
    formatEvalModalContent();
});

copyEvalModalBtn.addEventListener("click", async () => {
    await copyEvalModalContent();
});

evalModalEl.addEventListener("click", (e) => {
    if (e.target === evalModalEl) closeEvalModal();
});

document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !evalModalEl.classList.contains("hidden")) {
        closeEvalModal();
    }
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

indentSizeEl.addEventListener("change", () => {
    const settings = {indentWidth: getIndentWidth()};
    applyEditorSettings(settings);
    saveEditorSettings(settings);
});

applyEditorSettings(loadEditorSettings());
