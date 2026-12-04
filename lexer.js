function tokenize(input) {
  const tokens = [];
  let i = 0;

  while (i < input.length) {
    const start = i;
    const ch = input[i];

    // Whitespace
    if (/\s/.test(ch)) {
      while (i < input.length && /\s/.test(input[i])) i++;
      tokens.push({ type: "whitespace", value: input.slice(start, i), start, end: i });
      continue;
    }

    // Semicolon comments
    if (ch === ";") {
      while (i < input.length && input[i] !== "\n") i++;
      tokens.push({ type: "comment", value: input.slice(start, i), start, end: i });
      continue;
    }

    // Parentheses
    if (ch === "(" || ch === ")") {
      i++;
      tokens.push({ type: ch === "(" ? "lparen" : "rparen", value: ch, start, end: i });
      continue;
    }

    // Double-quoted string: supports `n, `r, `t escapes and "" doubled quotes
    if (ch === '"') {
      i++;
      let closed = false;
      let decoded = "";
      let badEscape = null;

      while (i < input.length) {
        const c = input[i];
        if (c === '"') {
          if (input[i + 1] === '"') {
            decoded += '"';
            i += 2;
          } else {
            i++;
            closed = true;
            break;
          }
        } else if (c === "`") {
          const next = input[i + 1];
          if (next === "n") {
            decoded += "\n";
            i += 2;
          } else if (next === "r") {
            decoded += "\r";
            i += 2;
          } else if (next === "t") {
            decoded += "\t";
            i += 2;
          } else if (next === "`") {
            decoded += "`";
            i += 2;
          } else {
            badEscape = next ? "`" + next : "`";
            decoded += c;
            i++;
          }
        } else {
          decoded += c;
          i++;
        }
      }

      if (!closed) {
        tokens.push({
          type: "error",
          value: input.slice(start, i),
          start,
          end: i,
          errorMsg: 'Unterminated double-quoted string (missing closing ")'
        });
      } else if (badEscape) {
        tokens.push({
          type: "error",
          value: input.slice(start, i),
          start,
          end: i,
          errorMsg: `Invalid escape '${badEscape}' in double-quoted string (supported: \`n, \`r, \`t)`
        });
      } else {
        tokens.push({
          type: "string",
          quoteStyle: '"',
          value: input.slice(start, i),
          decoded,
          start,
          end: i
        });
      }
      continue;
    }

    // Backtick string: supports `` doubled backticks for literal `
    if (ch === "`") {
      i++;
      let closed = false;
      let decoded = "";

      while (i < input.length) {
        const c = input[i];
        if (c === "`") {
          if (input[i + 1] === "`") {
            decoded += "`";
            i += 2;
          } else {
            i++;
            closed = true;
            break;
          }
        } else {
          decoded += c;
          i++;
        }
      }

      if (!closed) {
        tokens.push({
          type: "error",
          value: input.slice(start, i),
          start,
          end: i,
          errorMsg: "Unterminated backtick string (missing closing `)"
        });
      } else {
        tokens.push({
          type: "string",
          quoteStyle: "`",
          value: input.slice(start, i),
          decoded,
          start,
          end: i
        });
      }
      continue;
    }

    // Symbol reference prefix: $? or $
    if (ch === "$") {
      if (input[i + 1] === "?") {
        i += 2;
        tokens.push({ type: "opt_prefix", value: "$?", start, end: i });
      } else {
        i += 1;
        tokens.push({ type: "sym_prefix", value: "$", start, end: i });
      }
      continue;
    }

    // Dot separator inside symbol paths (e.g. $user.name or $items.1)
    if (ch === "." && i > 0) {
      const prev = tokens[tokens.length - 1];
      if (prev && (prev.type === "atom" || prev.type === "number" || prev.type === "bool")) {
        i++;
        tokens.push({ type: "dot", value: ".", start, end: i });
        continue;
      }
    }

    // General atom / number / boolean (t, nil)
    const prevTok = tokens[tokens.length - 1];
    const inSymbolPath = prevTok && (prevTok.type === "sym_prefix" || prevTok.type === "opt_prefix" || prevTok.type === "dot");

    while (i < input.length) {
      const c = input[i];
      if (/[\s();"`;]/.test(c)) break;
      if (inSymbolPath && c === ".") break;
      if (c === "." && i > start) {
        let back = tokens.length - 1;
        let isSym = false;
        while (back >= 0 && tokens[back].type !== "whitespace" && tokens[back].type !== "lparen") {
          if (tokens[back].type === "sym_prefix" || tokens[back].type === "opt_prefix") {
            isSym = true;
            break;
          }
          back--;
        }
        if (isSym) break;
      }
      i++;
    }

    const raw = input.slice(start, i);

    if (inSymbolPath) {
      if (/^\d+$/.test(raw)) {
        tokens.push({ type: "number", value: raw, isIndex: true, start, end: i });
      } else {
        tokens.push({ type: "atom", value: raw, start, end: i });
      }
    } else if (NUMBER_RE.test(raw)) {
      tokens.push({ type: "number", value: raw, start, end: i });
    } else if (raw === "t" || raw === "nil") {
      tokens.push({ type: "bool", value: raw, start, end: i });
    } else {
      tokens.push({ type: "atom", value: raw, start, end: i });
    }
  }

  return tokens;
}

// ============================================================================
// 2. RECURSIVE DESCENT PARSER (Implements EBNF Rules)
// ============================================================================
function parseProgram(tokens) {
  let pos = 0;
  const errors = [];
  const parenPairs = new Map();
  const unmatchedParens = new Set();
  const formHeads = new Set();
  const symPathTokens = new Set();
  const optPathTokens = new Set();

  function skipTrivia() {
    while (pos < tokens.length && (tokens[pos].type === "whitespace" || tokens[pos].type === "comment")) {
      pos++;
    }
  }

  function parseSymbolPath(isOptional) {
    const startTok = tokens[pos];
    if (!startTok || (startTok.type !== "atom" && startTok.type !== "number" && startTok.type !== "bool")) {
      errors.push({ message: "Expected symbol name after " + (isOptional ? "$?" : "$"), token: startTok });
      return null;
    }

    const segments = [];
    const targetSet = isOptional ? optPathTokens : symPathTokens;

    while (pos < tokens.length) {
      const seg = tokens[pos];
      if (seg.type !== "atom" && seg.type !== "number" && seg.type !== "bool") break;
      targetSet.add(pos);
      segments.push({
        rule: "path_segment",
        kind: seg.type === "number" ? "1-based index" : "key",
        value: seg.value,
        start: seg.start,
        end: seg.end
      });
      pos++;

      if (pos < tokens.length && tokens[pos].type === "dot") {
        targetSet.add(pos);
        pos++;
        const nextSeg = tokens[pos];
        if (!nextSeg || (nextSeg.type !== "atom" && nextSeg.type !== "number" && nextSeg.type !== "bool")) {
          errors.push({ message: "Expected property key or 1-based index after '.'", token: tokens[pos - 1] });
          break;
        }
      } else {
        break;
      }
    }

    const lastSeg = segments[segments.length - 1];
    return {
      rule: "symbol_path",
      fullPath: segments.map(s => s.value).join("."),
      segments,
      start: startTok.start,
      end: lastSeg ? lastSeg.end : startTok.end
    };
  }

  function parseExpr(isFormHead = false) {
    skipTrivia();
    if (pos >= tokens.length) return null;
    const tok = tokens[pos];

    if (tok.type === "error") {
      errors.push({ message: tok.errorMsg, token: tok });
      pos++;
      return { rule: "error", value: tok.value, start: tok.start, end: tok.end };
    }

    // form = "(", { expr }, ")"
    if (tok.type === "lparen") {
      const openIdx = pos;
      pos++;
      const children = [];
      let firstElem = true;

      while (true) {
        skipTrivia();
        if (pos >= tokens.length) {
          errors.push({ message: "Unclosed '('", token: tok });
          unmatchedParens.add(openIdx);
          break;
        }
        if (tokens[pos].type === "rparen") {
          const closeIdx = pos;
          parenPairs.set(openIdx, closeIdx);
          parenPairs.set(closeIdx, openIdx);
          pos++;
          break;
        }
        const child = parseExpr(firstElem);
        if (child) children.push(child);
        firstElem = false;
      }

      const endTok = tokens[pos - 1] || tok;
      return {
        rule: "form",
        head: children[0] && children[0].value ? children[0].value : null,
        children,
        start: tok.start,
        end: endTok.end
      };
    }

    if (tok.type === "rparen") {
      errors.push({ message: "Unexpected ')'", token: tok });
      unmatchedParens.add(pos);
      pos++;
      return { rule: "error", value: ")", start: tok.start, end: tok.end };
    }

    // optional_symbol = "$", "?", symbol_path
    if (tok.type === "opt_prefix") {
      optPathTokens.add(pos);
      pos++;
      const pathNode = parseSymbolPath(true);
      return {
        rule: "optional_symbol",
        desugarsTo: pathNode ? `(or $${pathNode.fullPath} nil)` : null,
        path: pathNode,
        start: tok.start,
        end: pathNode ? pathNode.end : tok.end
      };
    }

    // symbol_ref = "$", symbol_path
    if (tok.type === "sym_prefix") {
      symPathTokens.add(pos);
      pos++;
      const pathNode = parseSymbolPath(false);
      return {
        rule: "symbol_ref",
        lookup: pathNode ? `$${pathNode.fullPath}` : null,
        path: pathNode,
        start: tok.start,
        end: pathNode ? pathNode.end : tok.end
      };
    }

    // scalar = NUMBER | STRING | "t" | "nil"
    if (tok.type === "number" || tok.type === "string" || tok.type === "bool") {
      pos++;
      return {
        rule: "scalar",
        scalarType: tok.type === "bool" ? (tok.value === "t" ? "true" : "false/nil") : tok.type,
        value: tok.value,
        decoded: tok.decoded !== undefined ? tok.decoded : tok.value,
        start: tok.start,
        end: tok.end
      };
    }

    // ATOM (unquoted non-numeric atom -> string value or operator head)
    if (isFormHead) formHeads.add(pos);
    pos++;
    return {
      rule: "ATOM",
      semantics: isFormHead ? "operator / form head" : "self-evaluating string",
      value: tok.value,
      start: tok.start,
      end: tok.end
    };
  }

  const topExprs = [];
  while (pos < tokens.length) {
    skipTrivia();
    if (pos >= tokens.length) break;
    const expr = parseExpr(false);
    if (expr) topExprs.push(expr);
  }

  let rootKind = "empty";
  if (topExprs.length === 1) {
    rootKind = topExprs[0].rule === "scalar" ? "scalar" : "form";
  } else if (topExprs.length > 1) {
    rootKind = "implicit_form";
  }

  const ast = {
    rule: "source",
    variant: rootKind,
    children: topExprs,
    start: 0,
    end: tokens.length ? tokens[tokens.length - 1].end : 0
  };

  return { ast, errors, parenPairs, unmatchedParens, formHeads, symPathTokens, optPathTokens };
}