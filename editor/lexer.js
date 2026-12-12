// Grammar-aligned browser lexer/parser for the indentation-based prefix language.
const NUMBER_RE = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$/;
const KEYWORDS = new Set(["fn", "let", "let*", "set", "if", "when", "cond", "do", "if-let", "when-let", "if-let*", "if-let-error", "if-let-error*", "if-error", "if-error*"]);
const SYMBOL_RE = /^[+\-*/%<>=!&|^~]+$/;

function tokenize(input) {
  const tokens = [], indentStack = [0];
  const lines = input.split(/\r\n|\n|\r/), breaks = input.match(/\r\n|\n|\r/g) || [];
  let offset = 0;
  const emit = (type, value, start, end = start + value.length, extra = {}) => tokens.push({type, value, start, end, ...extra});
  for (let lineNo = 0; lineNo < lines.length; lineNo++) {
    const line = lines[lineNo], lineStart = offset, leadingText = line.match(/^[ \t]*/)[0], leading = leadingText.length;
    if (line.slice(leading).trim() !== "") {
      if (leadingText.includes("\t")) emit("error", leadingText, lineStart, lineStart + leading, {errorMsg: "Tabs are not supported for indentation"});
      const current = indentStack.at(-1);
      if (leading > current) { indentStack.push(leading); emit("indent", "INDENT", lineStart, lineStart + leading); }
      else {
        while (indentStack.at(-1) > leading) { indentStack.pop(); emit("dedent", "DEDENT", lineStart, lineStart + leading); }
        if (indentStack.at(-1) !== leading) emit("error", leadingText, lineStart, lineStart + leading, {errorMsg: "Indentation does not match an existing block"});
      }
      if (leading) emit("whitespace", leadingText, lineStart, lineStart + leading);
      tokenizeLine(line.slice(leading), lineStart + leading, tokens, emit);
    }
    if (lineNo < breaks.length) { const nl = breaks[lineNo]; emit("newline", nl, lineStart + line.length, lineStart + line.length + nl.length); }
    offset += line.length + (breaks[lineNo] || "").length;
  }
  while (indentStack.length > 1) { indentStack.pop(); emit("dedent", "DEDENT", input.length, input.length); }
  return tokens;
}

function tokenizeLine(line, base, tokens, emit) {
  let i = 0;
  const word = (raw, start) => {
    let type = "atom";
    if (raw.startsWith("$?")) type = "opt_symbol";
    else if (raw.startsWith("$")) type = "symbol";
    else if (raw.startsWith("@")) {
      const target = raw.slice(1);
      const validIdentifier = /^[A-Za-z_][A-Za-z0-9_?'-]*$/.test(target);
      const validOperator = SYMBOL_RE.test(target);
      if (!target || (!validIdentifier && !validOperator)) {
        type = "error";
        emit(type, raw, start, start + raw.length, {errorMsg: "Invalid zero-argument call target"});
        return;
      }
      if (KEYWORDS.has(target)) {
        type = "error";
        emit(type, raw, start, start + raw.length, {errorMsg: "Zero-argument call target cannot be a keyword"});
        return;
      }
      type = "zero_call";
    }
    else if (raw === "t" || raw === "nil") type = "bool";
    else if (NUMBER_RE.test(raw)) type = "number";
    else if (KEYWORDS.has(raw)) type = "keyword";
    else if (SYMBOL_RE.test(raw)) type = "operator";
    emit(type, raw, start, start + raw.length);
  };
  while (i < line.length) {
    if (line[i] === " " || line[i] === "\t") { const start = i++; while (i < line.length && /[ \t]/.test(line[i])) i++; emit("whitespace", line.slice(start, i), base + start, base + i); continue; }
    if (line[i] === "(") { emit("open_paren", "(", base + i, base + i + 1); i++; continue; }
    if (line[i] === ")") { emit("close_paren", ")", base + i, base + i + 1); i++; continue; }
    if ("[]{}".includes(line[i])) { emit("error", line[i], base + i, base + i + 1, {errorMsg: "Legacy delimiter syntax is not supported"}); i++; continue; }
    if (line[i] === ",") { emit("comma", ",", base + i, base + i + 1); i++; continue; }
    if (line.slice(i, i + 2) === "=>") { emit("arrow", "=>", base + i, base + i + 2); i += 2; continue; }
    if (line.slice(i, i + 3) === "...") { emit("ellipsis", "...", base + i, base + i + 3); i += 3; continue; }
    if (line[i] === '"' || line[i] === "`") {
      const quote = line[i], start = i++;
      let closed = false;
      while (i < line.length) { if (line[i] === quote) { if (line[i + 1] === quote) i += 2; else { i++; closed = true; break; } } else i++; }
      emit(closed ? "string" : "error", line.slice(start, i), base + start, base + i, closed ? {} : {errorMsg: "Unterminated string literal"});
      continue;
    }
    const start = i++;
    while (i < line.length && !/[ \t,()\[\]{}"`]/.test(line[i])) i++;
    word(line.slice(start, i), base + start);
  }
}

function collectFnSignatureTokens(tokens) {
  const fnNameTokens = new Set();
  const fnParamTokens = new Set();

  const isExpressionBoundary = (type) => type === "newline" || type === "indent" || type === "dedent" || type === "comma" || type === "open_paren";

  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    if (tok.type !== "keyword" || tok.value !== "fn") continue;

    let prev = i - 1;
    while (prev >= 0 && tokens[prev].type === "whitespace") prev--;
    if (prev >= 0 && !isExpressionBoundary(tokens[prev].type)) continue;

    const identifierIndexes = [];
    let sawArrow = false;
    let j = i + 1;
    while (j < tokens.length) {
      const current = tokens[j];
      if (current.type === "whitespace") {
        j++;
        continue;
      }
      if (current.type === "arrow") {
        sawArrow = true;
        break;
      }
      if (current.type === "newline" || current.type === "indent" || current.type === "dedent" || current.type === "close_paren" || current.type === "comma") {
        break;
      }
      if (current.type === "atom") identifierIndexes.push(j);
      j++;
    }

    if (identifierIndexes.length === 0) continue;

    if (sawArrow) {
      identifierIndexes.forEach((idx) => fnParamTokens.add(idx));
      continue;
    }

    if (identifierIndexes.length >= 2) {
      fnNameTokens.add(identifierIndexes[0]);
      for (let k = 1; k < identifierIndexes.length; k++) fnParamTokens.add(identifierIndexes[k]);
      continue;
    }

    const loneIdentifier = identifierIndexes[0];
    if (prev < 0 || tokens[prev].type === "newline" || tokens[prev].type === "indent" || tokens[prev].type === "dedent") {
      fnNameTokens.add(loneIdentifier);
    } else {
      fnParamTokens.add(loneIdentifier);
    }
  }

  return {fnNameTokens, fnParamTokens};
}

function parseProgram(tokens) {
  let pos = 0;
  const errors = tokens.filter(t => t.type === "error").map(t => ({message: t.errorMsg, token: t}));
  const formHeads = new Set(), symPathTokens = new Set(), optPathTokens = new Set();
  const {fnNameTokens, fnParamTokens} = collectFnSignatureTokens(tokens);
  const parenPairs = new Map(), unmatchedParens = new Set();
  const skipSpace = () => { while (tokens[pos]?.type === "whitespace") pos++; };
  const expression = (stop = new Set(["newline", "dedent", "comma"])) => {
    skipSpace(); const tok = tokens[pos];
    if (!tok || stop.has(tok.type) || tok.type === "indent" || tok.type === "dedent" || tok.type === "newline") return null;
    if (tok.type === "close_paren") {
      unmatchedParens.add(pos);
      errors.push({message: "Unmatched ')'", token: tok});
      pos++;
      return {rule: "error", value: tok.value, start: tok.start, end: tok.end};
    }
    if (tok.type === "error") { pos++; return {rule: "error", value: tok.value, start: tok.start, end: tok.end}; }
    if (tok.type === "open_paren") {
      const openIndex = pos++;
      const child = expression(new Set(["newline", "dedent", "comma", "close_paren"]));
      skipSpace();
      if (!child) {
        errors.push({message: "Parenthesized expression cannot be empty", token: tokens[openIndex]});
        unmatchedParens.add(openIndex);
        return {rule: "error", value: "(", start: tokens[openIndex].start, end: tokens[openIndex].end};
      }
      if (tokens[pos]?.type !== "close_paren") {
        errors.push({message: "Expected ')' to close parenthesized expression", token: tokens[openIndex]});
        unmatchedParens.add(openIndex);
        return {rule: "grouped_expression", child, start: tokens[openIndex].start, end: child.end};
      }
      const closeIndex = pos++;
      parenPairs.set(openIndex, closeIndex);
      parenPairs.set(closeIndex, openIndex);
      const grouped = {rule: "grouped_expression", child, start: tokens[openIndex].start, end: tokens[closeIndex].end};
      const children = [grouped];
      while (true) { const save = pos, argument = expression(new Set(["newline", "dedent", "comma", "close_paren"])); if (!argument) { pos = save; break; } children.push(argument); }
      return children.length === 1 ? grouped : {rule: "application", head: "(", children, start: grouped.start, end: children.at(-1).end};
    }
    pos++;
    if (tok.type === "symbol" || tok.type === "opt_symbol") {
      const optional = tok.type === "opt_symbol";
      const path = tok.value.slice(optional ? 2 : 1);
      (optional ? optPathTokens : symPathTokens).add(pos - 1);
      if (optional && !path) errors.push({message: "Expected symbol name after $?", token: tok});
      if (path && (path.startsWith(".") || path.endsWith(".") || path.includes(".."))) errors.push({message: "Invalid symbol path", token: tok});
      return {rule: optional ? "optional_symbol" : path ? "symbol_ref" : "placeholder", lookup: tok.value, fullPath: path, segments: path.split(".").filter(Boolean).map(value => ({rule: "path_segment", value})), start: tok.start, end: tok.end};
    }
    if (tok.type === "number" || tok.type === "string" || tok.type === "bool") return {rule: "scalar", scalarType: tok.type, value: tok.value, start: tok.start, end: tok.end};
    const head = {rule: tok.type === "keyword" ? "special_form" : tok.type === "zero_call" ? "zero_arg_call" : "ATOM", head: tok.value, value: tok.value, start: tok.start, end: tok.end};
    if (tok.type === "keyword" || tok.type === "operator" || tok.type === "atom" || tok.type === "zero_call") formHeads.add(pos - 1);
    const children = [head];
    while (true) { const save = pos, child = expression(stop); if (!child) { pos = save; break; } children.push(child); }
    return children.length === 1 ? head : {rule: tok.type === "keyword" ? "special_form" : "application", head: tok.value, children, start: tok.start, end: children.at(-1).end};
  };
  const children = [];
  while (pos < tokens.length) { skipSpace(); if (["newline", "indent", "dedent"].includes(tokens[pos]?.type)) { pos++; continue; } const node = expression(); if (node) children.push(node); else pos++; }
  const variant = children.length === 0 ? "empty" : children.length === 1 && children[0].rule === "scalar" ? "scalar" : children.length === 1 ? "form" : "implicit_form";
  return {ast: {rule: "source", variant, children, start: 0, end: tokens.at(-1)?.end || 0}, errors, parenPairs, unmatchedParens, formHeads, symPathTokens, optPathTokens, fnNameTokens, fnParamTokens};
}