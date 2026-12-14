// ============================================================================
// UI RENDERING, AUTO-CLOSING, EVAL/READ, & TREE VIEW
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
const readBtnEl = document.getElementById("btn-read");
const formatBtnEl = document.getElementById("btn-format");
const formatCopyBtnEl = document.getElementById("btn-format-copy");
const indentSizeEl = document.getElementById("indent-size");
const toggleTreeBtnEl = document.getElementById("btn-toggle-tree");
const expandAllBtnEl = document.getElementById("btn-expand-all");
const collapseAllBtnEl = document.getElementById("btn-collapse-all");
const toggleEvalPanelBtnEl = document.getElementById("btn-toggle-eval-panel");
const apiBaseUrl = window.location.origin;
const loadingTextEl = evalLoadingOverlayEl ? evalLoadingOverlayEl.querySelector(".loading-text") : null;
const UI_BLOCK_SELECTOR = "button, input, textarea, select";
const transientButtonTimers = new WeakMap();
let lastEvalResponseText = "No evaluation response yet.";
let lastReadTree = null;
let lastReadSource = "";
const EDITOR_SETTINGS_KEY = "evaluator.editor.settings";
const DEFAULT_INDENT_WIDTH = 2;
let pendingIndentInsertionAfterEnter = false;
let pendingBackendRequestCount = 0;
const blockedControlState = new WeakMap();

const LOCAL_NUMBER_RE = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/;
const LOCAL_KEYWORDS = new Set(["fn", "let", "let*", "set", "if", "when", "cond", "do", "and", "or", "not", "if-let", "when-let", "if-let*", "if-let-error", "if-let-error*", "if-error", "if-error*"]);
const LOCAL_BLOCK_HEAD_KEYWORDS = ["fn", "let", "let*", "set", "if", "when", "cond", "do", "if-let", "when-let", "if-let*", "if-let-error", "if-let-error*", "if-error", "if-error*"];
const LOCAL_BLOCK_HEAD_RE = new RegExp(`^(?:${LOCAL_BLOCK_HEAD_KEYWORDS.map((keyword) => keyword.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|")})\\b`);
const LOCAL_SYMBOL_RE = /^[+\-*/%<>=!&|^~]+$/;
const LOCAL_CALL_HEAD_RE = /^[@]?[A-Za-z_][A-Za-z0-9_.!?*\-]*$/;

function shouldAutoIndentAfterEnter(lineText) {
    if (!lineText) return false;
    if (LOCAL_BLOCK_HEAD_RE.test(lineText)) return true;
    if (/\s/.test(lineText)) return false;
    if (lineText === "t" || lineText === "nil") return false;
    if (lineText.startsWith("?") || lineText.startsWith("^") || lineText.startsWith("$")) return false;
    if (LOCAL_NUMBER_RE.test(lineText)) return false;
    return LOCAL_SYMBOL_RE.test(lineText) || LOCAL_CALL_HEAD_RE.test(lineText);
}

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

function setGlobalBusyUi(isBusy, message = "Waiting for response...") {
    if (loadingTextEl) loadingTextEl.textContent = message;
    evalLoadingOverlayEl.classList.toggle("hidden", !isBusy);

    document.querySelectorAll(UI_BLOCK_SELECTOR).forEach((controlEl) => {
        if (isBusy) {
            if (!blockedControlState.has(controlEl)) {
                blockedControlState.set(controlEl, !!controlEl.disabled);
            }
            controlEl.disabled = true;
            return;
        }

        if (blockedControlState.has(controlEl)) {
            controlEl.disabled = blockedControlState.get(controlEl);
            blockedControlState.delete(controlEl);
        }
    });
}

function beginBackendRequest(message = "Waiting for response...") {
    pendingBackendRequestCount += 1;
    setGlobalBusyUi(true, message);
}

function endBackendRequest() {
    pendingBackendRequestCount = Math.max(0, pendingBackendRequestCount - 1);
    if (pendingBackendRequestCount === 0) {
        setGlobalBusyUi(false);
    }
}

function setEvaluationBusy(isBusy) {
    if (isBusy) beginBackendRequest("Evaluating...");
    else endBackendRequest();
}

function setReadBusy(isBusy) {
    if (isBusy) beginBackendRequest("Reading...");
    else endBackendRequest();
}

function setFormatBusy(isBusy) {
    if (isBusy) beginBackendRequest("Formatting...");
    else endBackendRequest();
}

function setAnalyzeBusy(isBusy) {
    if (isBusy) beginBackendRequest("Analyzing...");
    else endBackendRequest();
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

async function readCodeWithBackend(code) {
    const response = await fetch(`${apiBaseUrl}/read`, {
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

async function analyzeCodeWithBackend(code) {
    const response = await fetch(`${apiBaseUrl}/analyze`, {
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
    if (!payload || typeof payload !== "object") {
        payload = {
            ok: false,
            message: rawBody || `HTTP ${response.status}`,
            tokens: [],
            errors: []
        };
    }
    return {payload, status: response.status};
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

async function validateCurrentCodeRead() {
    const source = textarea.value;
    setReadBusy(true);
    try {
        const {payload, status, rawBody} = await readCodeWithBackend(source);
        if (payload.ok) {
            lastReadTree = payload.tree || null;
            lastReadSource = source;
            renderEvalResult(true, "Read: valid");
            setEvalModalContent(rawBody || JSON.stringify(payload, null, 2));
            updateEditor();
            return;
        }

        lastReadTree = null;
        lastReadSource = "";
        const message = payload.message || `HTTP ${status}`;
        renderEvalResult(false, `Read error: ${message}`);
        setEvalModalContent(rawBody || JSON.stringify(payload, null, 2));
    } catch (err) {
        lastReadTree = null;
        lastReadSource = "";
        renderEvalResult(false, `Read error: ${err.message}`);
        setEvalModalContent(`Read request failed:\n${err.message}`);
    } finally {
        setReadBusy(false);
    }
}

function escapeHtml(str) {
    return str.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function renderSegmentWithIndentDots(segment, indentState) {
    let html = "";
    for (let i = 0; i < segment.length; i += 1) {
        const ch = segment[i];
        if (ch === "\r" || ch === "\n") {
            html += ch;
            indentState.atLineStart = true;
            continue;
        }

        if (indentState.atLineStart && (ch === " " || ch === "\t")) {
            const dotCount = ch === "\t" ? getIndentWidth() : 1;
            html += `<span class="tok-indent-dot">${"·".repeat(dotCount)}</span>`;
            continue;
        }

        html += escapeHtml(ch);
        indentState.atLineStart = false;
    }
    return html;
}

function tokenizeForHighlight(input) {
    const tokens = [];
    const lines = input.split(/\r\n|\n|\r/);
    const breaks = input.match(/\r\n|\n|\r/g) || [];
    let offset = 0;
    let blockCommentDepth = 0;

    const emit = (type, value, start, end = start + value.length) => {
        tokens.push({type, value, start, end});
    };

    const classifyWord = (raw) => {
        const optionalPath = raw.startsWith("?") && raw.length > 1
            && !raw.slice(1).startsWith(".")
            && !raw.endsWith(".")
            && !raw.includes("..");
        if (optionalPath) return "tok-optional-lookup";
        if (raw.startsWith("$")) return "tok-placeholder";
        if (raw.startsWith("@")) return "tok-function";
        if (raw.startsWith("^")) return "tok-operator";
        if (raw === "t" || raw === "nil") return "tok-bool";
        if (LOCAL_NUMBER_RE.test(raw)) return "tok-number";
        if (LOCAL_KEYWORDS.has(raw)) return "tok-keyword";
        if (LOCAL_SYMBOL_RE.test(raw)) return "tok-operator";
        return "tok-atom";
    };

    const tokenizeLine = (line, base) => {
        let i = 0;

        const emitBlockComment = () => {
            const start = i;
            while (i < line.length) {
                if (line.slice(i, i + 2) === "#|") {
                    blockCommentDepth += 1;
                    i += 2;
                    continue;
                }
                if (line.slice(i, i + 2) === "|#") {
                    blockCommentDepth -= 1;
                    i += 2;
                    if (blockCommentDepth === 0)
                        break;
                    continue;
                }
                i += 1;
            }
            emit("tok-comment", line.slice(start, i), base + start, base + i);
        };

        while (i < line.length) {
            if (blockCommentDepth > 0) {
                emitBlockComment();
                continue;
            }

            const ch = line[i];
            if (ch === " " || ch === "\t") {
                const start = i;
                i += 1;
                while (i < line.length && (line[i] === " " || line[i] === "\t")) i += 1;
                emit("text", line.slice(start, i), base + start, base + i);
                continue;
            }
            if (ch === ";") {
                emit("tok-comment", line.slice(i), base + i, base + line.length);
                break;
            }
            if (line.slice(i, i + 2) === "#|") {
                blockCommentDepth = 1;
                emitBlockComment();
                continue;
            }
            if (ch === "(" || ch === ")") {
                emit("tok-paren", ch, base + i, base + i + 1);
                i += 1;
                continue;
            }
            if (line.slice(i, i + 2) === "=>") {
                emit("tok-layout", "=>", base + i, base + i + 2);
                i += 2;
                continue;
            }
            if (line.slice(i, i + 3) === "...") {
                emit("tok-layout", "...", base + i, base + i + 3);
                i += 3;
                continue;
            }
            if (ch === ",") {
                emit("tok-layout", ",", base + i, base + i + 1);
                i += 1;
                continue;
            }
            if (ch === '"' || ch === "`") {
                const quote = ch;
                const start = i;
                i += 1;
                while (i < line.length) {
                    if (line[i] === quote) {
                        if (line[i + 1] === quote) {
                            i += 2;
                            continue;
                        }
                        i += 1;
                        break;
                    }
                    i += 1;
                }
                emit("tok-string", line.slice(start, i), base + start, base + i);
                continue;
            }

            const start = i;
            i += 1;
            while (i < line.length && !/[\s,()"`]/.test(line[i])) i += 1;
            const raw = line.slice(start, i);
            emit(classifyWord(raw), raw, base + start, base + i);
        }
    };

    for (let lineNo = 0; lineNo < lines.length; lineNo += 1) {
        tokenizeLine(lines[lineNo], offset);
        if (lineNo < breaks.length) {
            const nl = breaks[lineNo];
            emit("tok-layout", nl, offset + lines[lineNo].length, offset + lines[lineNo].length + nl.length);
        }
        offset += lines[lineNo].length + (breaks[lineNo] || "").length;
    }

    return tokens;
}

function collectFnSignatureIndexes(tokens) {
    const fnNameIndexes = new Set();
    const fnParamIndexes = new Set();

    const isNewlineToken = (token) => token.type === "tok-layout" && /\r\n|\n|\r/.test(token.value);
    const isExpressionBoundary = (token) =>
        isNewlineToken(token)
        || token.type === "tok-comment"
        || (token.type === "tok-layout" && token.value === ",")
        || (token.type === "tok-paren" && token.value === "(");

    for (let i = 0; i < tokens.length; i += 1) {
        const token = tokens[i];
        if (!(token.type === "tok-keyword" && token.value === "fn"))
            continue;

        let prev = i - 1;
        while (prev >= 0 && tokens[prev].type === "text") prev -= 1;
        if (prev >= 0 && !isExpressionBoundary(tokens[prev]))
            continue;

        const identifierIndexes = [];
        let sawArrow = false;
        let j = i + 1;
        while (j < tokens.length) {
            const current = tokens[j];
            if (current.type === "text") {
                j += 1;
                continue;
            }
            if (current.type === "tok-layout" && current.value === "=>") {
                sawArrow = true;
                break;
            }
            if (current.type === "tok-comment")
                break;
            if (isNewlineToken(current)
                || (current.type === "tok-layout" && current.value === ",")
                || (current.type === "tok-paren" && current.value === ")")) {
                break;
            }
            if (current.type === "tok-atom")
                identifierIndexes.push(j);
            j += 1;
        }

        if (identifierIndexes.length === 0)
            continue;

        if (sawArrow) {
            identifierIndexes.forEach((idx) => fnParamIndexes.add(idx));
            continue;
        }

        if (identifierIndexes.length >= 2) {
            fnNameIndexes.add(identifierIndexes[0]);
            for (let k = 1; k < identifierIndexes.length; k += 1)
                fnParamIndexes.add(identifierIndexes[k]);
            continue;
        }

        const loneIdentifier = identifierIndexes[0];
        if (prev < 0 || isExpressionBoundary(tokens[prev]))
            fnNameIndexes.add(loneIdentifier);
        else
            fnParamIndexes.add(loneIdentifier);
    }

    return {fnNameIndexes, fnParamIndexes};
}

function renderHighlightFromLocalTokens(code) {
    const tokens = tokenizeForHighlight(code);
    const {fnNameIndexes, fnParamIndexes} = collectFnSignatureIndexes(tokens);
    const indentState = {atLineStart: true};
    let html = "";
    for (let idx = 0; idx < tokens.length; idx += 1) {
        const token = tokens[idx];
        const rendered = renderSegmentWithIndentDots(token.value, indentState);
        if (token.type === "text") html += rendered;
        else {
            let cssClass = token.type;
            if (fnNameIndexes.has(idx)) cssClass = "tok-fn-name";
            else if (fnParamIndexes.has(idx)) cssClass = "tok-fn-param";
            html += `<span class="${cssClass}">${rendered}</span>`;
        }
    }
    if (code.endsWith("\n")) html += " ";
    highlightLayer.innerHTML = html;
}

function renderTreeNode(node, isRoot = false) {
    const el = document.createElement("div");
    el.className = "tree-node" + (isRoot ? " root" : "");

    const children = [];
    if (node.children) children.push(...node.children);
    if (node.path) children.push(node.path);
    if (node.segments) children.push(...node.segments);

    const hasChildren = children.length > 0;
    const scalarSemanticType = node.scalarType || "";
    const row = document.createElement("div");
    row.className = "tree-row";

    const toggle = document.createElement("span");
    toggle.className = "tree-toggle";
    toggle.textContent = hasChildren ? "-" : "*";
    row.appendChild(toggle);

    const ruleSpan = document.createElement("span");
    ruleSpan.className = "tree-rule";
    ruleSpan.textContent = node.rule;
    row.appendChild(ruleSpan);

    const metaSpan = document.createElement("span");
    metaSpan.className = "tree-meta";
    if (node.variant) metaSpan.textContent = `(${node.variant})`;
    else if (node.head) metaSpan.textContent = `[head: ${node.head}]`;
    else if (node.lookup) metaSpan.textContent = "-> env lookup";
    else if (node.desugarsTo) metaSpan.textContent = `-> ${node.desugarsTo}`;
    else if (node.scalarType) metaSpan.textContent = `(${node.scalarType})`;
    else if (node.kind) metaSpan.textContent = `(${node.kind})`;
    else if (node.semantics) metaSpan.textContent = `(${node.semantics})`;
    if (scalarSemanticType)
        metaSpan.classList.add(`tree-meta-${scalarSemanticType}`);
    row.appendChild(metaSpan);

    if (node.value !== undefined || node.fullPath !== undefined) {
        const valSpan = document.createElement("span");
        valSpan.className = "tree-val";
        if (scalarSemanticType)
            valSpan.classList.add(`tree-val-${scalarSemanticType}`);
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
            toggle.textContent = collapsed ? "+" : "-";
        });
    }

    return el;
}

function renderHighlightFromAnalysis(code, tokens) {
    const indentState = {atLineStart: true};
    if (!Array.isArray(tokens) || tokens.length === 0) {
        let fallback = renderSegmentWithIndentDots(code, indentState);
        if (code.endsWith("\n")) fallback += " ";
        highlightLayer.innerHTML = fallback;
        return;
    }

    let html = "";
    let cursor = 1;

    for (const token of tokens) {
        const start = Number(token.start);
        const end = Number(token.end);
        if (!Number.isFinite(start) || !Number.isFinite(end) || start < cursor || end < start || start < 1)
            continue;

        if (start > cursor)
            html += renderSegmentWithIndentDots(code.slice(cursor - 1, start - 1), indentState);

        const lexeme = code.slice(start - 1, end);
        const cssClass = token.cssClass || `tok-${token.kind || "atom"}`;
        html += `<span class="${cssClass}">${renderSegmentWithIndentDots(lexeme, indentState)}</span>`;
        cursor = end + 1;
    }

    if (cursor <= code.length)
        html += renderSegmentWithIndentDots(code.slice(cursor - 1), indentState);
    if (code.endsWith("\n")) html += " ";

    highlightLayer.innerHTML = html;
}

async function analyzeAndRender(code) {
    if (code.trim() === "") {
        treeContainer.innerHTML = "";
        treeContainer.textContent = "No code to analyze";
        statusEl.textContent = "Valid (empty)";
        statusEl.className = "ok";
        return;
    }

    setAnalyzeBusy(true);
    try {
        const {payload} = await analyzeCodeWithBackend(code);

        const errors = Array.isArray(payload.errors) ? payload.errors : [];
        if (payload.ok && errors.length === 0) {
            const variant = payload.variant || payload.tree?.variant || "form";
            statusEl.textContent = `Valid (${variant})`;
            statusEl.className = "ok";
        } else {
            const message = (errors[0] && errors[0].message) || payload.message || "Read error";
            statusEl.textContent = `Error: ${message}`;
            statusEl.className = "err";
        }

        treeContainer.innerHTML = "";
        if (payload.tree) {
            treeContainer.appendChild(renderTreeNode(payload.tree, true));
            lastReadTree = payload.tree;
            lastReadSource = code;
        } else {
            treeContainer.textContent = "No tree available";
        }
    } catch (err) {
        statusEl.textContent = `Error: ${err.message}`;
        statusEl.className = "err";
        treeContainer.innerHTML = "";
        treeContainer.textContent = "No tree available";
    } finally {
        setAnalyzeBusy(false);
    }
}

function requestTreeAnalysis() {
    if (sidebar.classList.contains("hidden"))
        return;
    analyzeAndRender(textarea.value);
}

function updateEditor() {
    const code = textarea.value;

    // Update line numbers
    const lineCount = code.split("\n").length;
    gutter.innerHTML = Array.from({length: lineCount}, (_, i) => i + 1).join("<br>");

    // Keep typing feedback local-only; backend analysis is explicit via Read/Show Tree.
    renderHighlightFromLocalTokens(code);
}

function setToggleButtonActiveState(buttonEl, isActive) {
    buttonEl.classList.toggle("active", isActive);
    buttonEl.setAttribute("aria-pressed", isActive ? "true" : "false");
}

function flashButtonActiveState(buttonEl, durationMs = 220) {
    if (!buttonEl) return;
    buttonEl.classList.add("active-flash");
    const existing = transientButtonTimers.get(buttonEl);
    if (existing) clearTimeout(existing);
    const timerId = setTimeout(() => {
        buttonEl.classList.remove("active-flash");
        transientButtonTimers.delete(buttonEl);
    }, durationMs);
    transientButtonTimers.set(buttonEl, timerId);
}

function syncEvalPanelToggleState() {
    const isVisible = evalPanelEl.classList.contains("visible");
    setToggleButtonActiveState(toggleEvalPanelBtnEl, isVisible);
}

function syncTreeToggleState() {
    const isVisible = !sidebar.classList.contains("hidden");
    setToggleButtonActiveState(toggleTreeBtnEl, isVisible);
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

    // Ctrl+Shift+P: read check
    if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === "p") {
        e.preventDefault();
        validateCurrentCodeRead();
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
        const blockHead = shouldAutoIndentAfterEnter(lineText);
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

toggleEvalPanelBtnEl.addEventListener("click", () => {
    const isVisible = evalPanelEl.classList.toggle("visible");
    syncEvalPanelToggleState();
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

readBtnEl.addEventListener("click", () => {
    validateCurrentCodeRead();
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

toggleTreeBtnEl.addEventListener("click", () => {
    const isHidden = sidebar.classList.toggle("hidden");
    toggleTreeBtnEl.textContent = isHidden ? "Show Tree" : "Hide Tree";
    syncTreeToggleState();
    if (!isHidden)
        requestTreeAnalysis();
});

expandAllBtnEl.addEventListener("click", () => {
    treeContainer.querySelectorAll(".tree-node").forEach(n => {
        n.classList.remove("collapsed");
        const t = n.querySelector(".tree-toggle");
        if (t && t.textContent === "+") t.textContent = "-";
    });
});

collapseAllBtnEl.addEventListener("click", () => {
    treeContainer.querySelectorAll(".tree-node:not(.root)").forEach(n => {
        if (n.querySelector(".tree-children")) {
            n.classList.add("collapsed");
            const t = n.querySelector(".tree-toggle");
            if (t) t.textContent = "+";
        }
    });
});

document.addEventListener("click", (e) => {
    const buttonEl = e.target.closest("button");
    if (!buttonEl)
        return;
    if (buttonEl === toggleEvalPanelBtnEl || buttonEl === toggleTreeBtnEl)
        return;
    flashButtonActiveState(buttonEl);
});

textarea.addEventListener("input", updateEditor);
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
syncEvalPanelToggleState();
syncTreeToggleState();

