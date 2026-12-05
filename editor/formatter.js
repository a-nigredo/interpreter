// ============================================================================
// 3. COMMON LISP STYLE GUIDE FORMATTER (2-space indent, single-line if, 100-col)
// ============================================================================
function format(code) {
    const tokens = tokenize(code);
    let pos = 0;

    function collectLeadingComments() {
        const comments = [];
        while (pos < tokens.length) {
            if (tokens[pos].type === "whitespace") {
                pos++;
            } else if (tokens[pos].type === "comment") {
                comments.push(tokens[pos].value.trimEnd());
                pos++;
            } else {
                break;
            }
        }
        return comments;
    }

    function consumeTrailingInlineComment() {
        let i = pos;
        while (i < tokens.length && tokens[i].type === "whitespace") {
            if (tokens[i].value.includes("\n")) return null;
            i++;
        }
        if (i < tokens.length && tokens[i].type === "comment") {
            const cmt = tokens[i].value.trimEnd();
            pos = i + 1;
            return cmt;
        }
        return null;
    }

    function parseNode() {
        const leadingComments = collectLeadingComments();
        if (pos >= tokens.length) {
            return leadingComments.length ? { type: "comments_only", leadingComments } : null;
        }

        const tok = tokens[pos];
        if (tok.type === "punct" && tok.value === "(") {
            pos++;
            const items = [];
            while (pos < tokens.length) {
                const innerComments = collectLeadingComments();
                if (pos >= tokens.length) {
                    if (innerComments.length) items.push({ type: "comments_only", leadingComments: innerComments });
                    break;
                }
                if (tokens[pos].type === "punct" && tokens[pos].value === ")") {
                    pos++;
                    if (innerComments.length) items.push({ type: "comments_only", leadingComments: innerComments });
                    break;
                }
                const child = parseNode();
                if (child) {
                    child.leadingComments = innerComments.concat(child.leadingComments || []);
                    items.push(child);
                }
            }
            const trailingComment = consumeTrailingInlineComment();
            return { type: "list", items, leadingComments, trailingComment };
        }

        if (tok.type === "punct" && tok.value === ")") {
            pos++;
            return { type: "atom", text: ")", leadingComments, trailingComment: consumeTrailingInlineComment() };
        }

        let text = tok.value;
        pos++;
        if (tok.type === "sym_prefix" || tok.type === "opt_prefix") {
            while (pos < tokens.length && (tokens[pos].type === "atom" || tokens[pos].type === "number" || tokens[pos].type === "dot")) {
                text += tokens[pos].value;
                pos++;
            }
        }
        const trailingComment = consumeTrailingInlineComment();
        return { type: "atom", text, leadingComments, trailingComment };
    }

    const nodes = [];
    while (pos < tokens.length) {
        const n = parseNode();
        if (n) nodes.push(n);
    }

    function hasComments(node) {
        if (!node) return false;
        if (node.type === "comments_only") return true;
        if ((node.leadingComments && node.leadingComments.length) || node.trailingComment) return true;
        if (node.type === "list") return node.items.some(hasComments);
        return false;
    }

    function renderInline(node) {
        if (node.type === "atom") return node.text;
        if (node.type === "list") return "(" + node.items.map(renderInline).join(" ") + ")";
        return "";
    }

    function formatCommentLine(cmt, indent) {
        if (cmt.startsWith(";;;")) return cmt;
        return " ".repeat(indent) + cmt;
    }

    function renderNode(node, indent) {
        const lines = [];
        if (node.leadingComments) {
            for (const c of node.leadingComments) {
                lines.push(formatCommentLine(c, indent));
            }
        }
        if (node.type === "comments_only") return lines.join("\n");

        const pad = " ".repeat(indent);
        const suffix = node.trailingComment ? " " + node.trailingComment : "";

        if (node.type === "atom") {
            lines.push(pad + node.text + suffix);
            return lines.join("\n");
        }

        const head = node.items[0];
        const headText = head && head.type === "atom" ? head.text : null;
        const forceMultilineHeads = new Set(["let", "let*", "cond", "do", "func", "set", "when", "when-let", "if-let"]);

        if (!hasComments(node)) {
            const flat = renderInline(node);
            const allowSingleLine = !(headText && forceMultilineHeads.has(headText));
            if (allowSingleLine && indent + flat.length <= 100) {
                lines.push(pad + flat + suffix);
                return lines.join("\n");
            }
        }

        if (headText === "if" && node.items.length === 4 && !hasComments(node)) {
            const flatIf = renderInline(node);
            lines.push(pad + flatIf + suffix);
            return lines.join("\n");
        }

        if (node.items.length === 0) {
            lines.push(pad + "()" + suffix);
            return lines.join("\n");
        }

        // Popular Lisp-style: show let/let* bindings as aligned name/value pairs.
        if ((headText === "let" || headText === "let*")
            && node.items.length >= 2
            && node.items[1].type === "list"
            && !hasComments(node.items[1])) {
            const bindings = node.items[1].items;
            const prefix = pad + "(" + headText + " (";
            const alignPad = " ".repeat(prefix.length);

            if (bindings.length === 0) {
                lines.push(prefix + ")");
            } else {
                for (let i = 0; i < bindings.length; i += 2) {
                    const nameText = renderInline(bindings[i]);
                    const valueText = i + 1 < bindings.length ? renderInline(bindings[i + 1]) : "";
                    const pairText = valueText ? nameText + " " + valueText : nameText;
                    if (i === 0) lines.push(prefix + pairText);
                    else lines.push(alignPad + pairText);
                }
                lines[lines.length - 1] += ")";
            }

            if (node.items.length === 2) {
                lines[lines.length - 1] += ")" + suffix;
                return lines.join("\n");
            }

            const bodyIndent = indent + 2;
            for (let i = 2; i < node.items.length; i++) {
                const bodyStr = renderNode(node.items[i], bodyIndent);
                if (i === node.items.length - 1) lines.push(bodyStr + ")" + suffix);
                else lines.push(bodyStr);
            }
            return lines.join("\n");
        }

        const childIndent = indent + 2;
        let firstLine = pad + "(";
        let startIdx = 0;

        if (head && head.type === "atom" && (!head.leadingComments || !head.leadingComments.length)) {
            firstLine += head.text;
            if (head.trailingComment) firstLine += " " + head.trailingComment;
            startIdx = 1;
        }

        if (startIdx >= node.items.length) {
            lines.push(firstLine + ")" + suffix);
            return lines.join("\n");
        }

        lines.push(firstLine);
        for (let i = startIdx; i < node.items.length; i++) {
            const childStr = renderNode(node.items[i], childIndent);
            if (i === node.items.length - 1) {
                lines.push(childStr + ")" + suffix);
            } else {
                lines.push(childStr);
            }
        }

        return lines.join("\n");
    }

    return nodes.map(n => renderNode(n, 0)).join("\n\n");
}