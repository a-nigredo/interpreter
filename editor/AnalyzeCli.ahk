#Requires AutoHotkey v2.0
#Include ../Reader.ahk

JsonEscape(text) {
    text := StrReplace(text, "\\", "\\\\")
    text := StrReplace(text, '"', '\\"')
    text := StrReplace(text, "`b", "\\b")
    text := StrReplace(text, "`f", "\\f")
    text := StrReplace(text, "`n", "\\n")
    text := StrReplace(text, "`r", "\\r")
    text := StrReplace(text, "`t", "\\t")
    return text
}

ToJson(value) {
    if (value is String)
        return '"' JsonEscape(value) '"'
    if (value is Integer || value is Float)
        return value ""
    if (value is Array) {
        parts := []
        for item in value
            parts.Push(ToJson(item))
        return "[" . Join(parts, ",") . "]"
    }
    if (value is Map) {
        parts := []
        for key, mapValue in value
            parts.Push('"' JsonEscape(key "") '":' ToJson(mapValue))
        return "{" . Join(parts, ",") . "}"
    }
    if IsObject(value) {
        parts := []
        for name in ObjOwnProps(value)
            parts.Push('"' JsonEscape(name) '":' ToJson(value.%name%))
        return "{" . Join(parts, ",") . "}"
    }
    if (value = true)
        return "true"
    if (value = false)
        return "false"
    return '"' JsonEscape(value "") '"'
}

Join(items, separator) {
    result := ""
    for index, item in items {
        if (index > 1)
            result .= separator
        result .= item
    }
    return result
}

Emit(path, payload) {
    json := ToJson(payload)
    if (path != "")
        FileAppend(json, path, "UTF-8")
    else
        FileAppend(json, "*", "UTF-8")
}

BuildPathSegments(path) {
    segments := []
    if (path = "")
        return segments
    parts := StrSplit(path, LanguageConstants.PathSeparator)
    for part in parts {
        if (part = "")
            continue
        segments.Push(Map("rule", "path_segment", "value", part))
    }
    return segments
}

GetStringSemanticType(value) {
    if RegExMatch(value, Reader.SymbolPattern)
        return "operator"
    if (value = LanguageConstants.FormDefine || value = LanguageConstants.FormFunc || Reader._IsKeyword(value))
        return "keyword"
    return "string"
}

BuildHeadNode(value) {
    headPayload := BuildTreeNode(value)
    node := Map("rule", "head")
    if (headPayload is Map) {
        for key, payloadValue in headPayload {
            if (key = "rule")
                continue
            node[key] := payloadValue
        }
        node["headType"] := headPayload.Has("rule") ? headPayload["rule"] : "unknown"
        return node
    }

    node["headType"] := "scalar"
    node["scalarType"] := GetStringSemanticType(value "")
    node["value"] := value
    return node
}

BuildTreeNode(value) {
    if (value is SExpression) {
        children := []
        if (value.items.Length > 0) {
            children.Push(BuildHeadNode(value.items[1]))
            index := 2
            while (index <= value.items.Length) {
                children.Push(BuildTreeNode(value.items[index]))
                index += 1
            }
        }
        node := Map("rule", "s-expression", "children", children)
        return node
    }

    if IsObject(value) && value.HasOwnProp("symbol") {
        path := value.symbol ""
        if (path = "")
            return Map("rule", "placeholder", "lookup", LanguageConstants.MarkerPlaceholder)

        if (SubStr(path, 1, 1) = LanguageConstants.MarkerOptionalLookup) {
            fullPath := SubStr(path, 2)
            return Map(
                "rule", "optional_symbol_lookup",
                "lookup", LanguageConstants.MarkerOptionalLookup fullPath,
                "fullPath", fullPath,
                "segments", BuildPathSegments(fullPath)
            )
        }

        return Map(
            "rule", "symbol_lookup",
            "lookup", path,
            "fullPath", path,
            "segments", BuildPathSegments(path)
        )
    }

    if (value is String)
        return Map("rule", "scalar", "scalarType", GetStringSemanticType(value), "value", value)
    if (value is Integer || value is Float)
        return Map("rule", "scalar", "scalarType", "number", "value", value)

    return Map("rule", "scalar", "scalarType", "literal", "value", value "")
}

BuildReadTree(value) {
    variant := value is SExpression ? "form" : "scalar"
    return Map("rule", "source", "variant", variant, "children", [BuildTreeNode(value)])
}

FindTokenEnd(tokens, index, sourceLength) {
    start := tokens[index].start
    nextStart := sourceLength + 1
    j := index + 1
    while (j <= tokens.Length) {
        candidate := tokens[j].start
        if (candidate > start) {
            nextStart := candidate
            break
        }
        j += 1
    }
    return nextStart - 1
}

GetHighlightClass(token, lexeme) {
    kind := token.kind
    if (kind = LanguageConstants.TokenKindOpenParen || kind = LanguageConstants.TokenKindCloseParen)
        return "tok-paren"
    if (kind = LanguageConstants.TokenKindKeyword)
        return "tok-keyword"
    if (kind = LanguageConstants.TokenKindString)
        return "tok-string"
    if (kind = LanguageConstants.TokenKindNumber)
        return "tok-number"
    if (kind = LanguageConstants.TokenKindBoolean)
        return "tok-bool"
    if (kind = LanguageConstants.TokenKindSymbol)
        return "tok-operator"
    if (kind = LanguageConstants.TokenKindNewline || kind = LanguageConstants.TokenKindComma || kind = LanguageConstants.TokenKindArrow || kind = LanguageConstants.TokenKindEllipsis)
        return "tok-layout"

    if (kind = LanguageConstants.TokenKindIdentifier) {
        if (SubStr(lexeme, 1, 1) = LanguageConstants.MarkerOptionalLookup)
            return "tok-optional-lookup"
        if (SubStr(lexeme, 1, 1) = LanguageConstants.MarkerPlaceholder)
            return "tok-placeholder"
        if (SubStr(lexeme, 1, 1) = LanguageConstants.MarkerLambdaCall)
            return "tok-function"
        if (SubStr(lexeme, 1, 1) = LanguageConstants.MarkerZeroArgOperatorCall)
            return "tok-operator"
        return "tok-atom"
    }

    return "tok-atom"
}

BuildHighlightTokens(tokens, source) {
    sourceLength := StrLen(source)
    result := []

    index := 1
    while (index <= tokens.Length) {
        token := tokens[index]
        if (token.kind = LanguageConstants.TokenKindIndent || token.kind = LanguageConstants.TokenKindDedent || token.kind = LanguageConstants.TokenKindEof) {
            index += 1
            continue
        }

        end := FindTokenEnd(tokens, index, sourceLength)
        if (end < token.start) {
            index += 1
            continue
        }

        lexeme := SubStr(source, token.start, end - token.start + 1)
        result.Push(Map(
            "kind", token.kind,
            "start", token.start,
            "end", end,
            "cssClass", GetHighlightClass(token, lexeme)
        ))
        index += 1
    }

    return result
}

BuildErrorPayload(err) {
    error := Map("message", err.Message)
    if err.HasOwnProp("position")
        error["position"] := err.position
    if err.HasOwnProp("sourceLine")
        error["line"] := err.sourceLine
    if err.HasOwnProp("sourceColumn")
        error["column"] := err.sourceColumn
    return error
}

if (A_Args.Length < 1) {
    Emit("", Map("ok", false, "message", "Usage: AnalyzeCli.ahk <code-file-path> [output-file-path]"))
    ExitApp(2)
}

codePath := A_Args[1]
outputPath := (A_Args.Length >= 2) ? A_Args[2] : ""
if !FileExist(codePath) {
    Emit(outputPath, Map("ok", false, "message", "Code file was not found", "path", codePath))
    ExitApp(2)
}

code := FileRead(codePath, "UTF-8")

try {
    lexedTokens := Reader.Lex(code)
} catch as err {
    Emit(outputPath, Map(
        "ok", false,
        "message", err.Message,
        "errors", [BuildErrorPayload(err)],
        "tokens", []
    ))
    ExitApp(0)
}

payload := Map(
    "ok", true,
    "message", "Read OK",
    "tokens", BuildHighlightTokens(lexedTokens, code),
    "errors", []
)

try {
    parsed := Reader.Read(code)
    payload["tree"] := BuildReadTree(parsed)
    payload["variant"] := payload["tree"]["variant"]
} catch as err {
    payload["ok"] := false
    payload["message"] := err.Message
    payload["errors"] := [BuildErrorPayload(err)]
}

Emit(outputPath, payload)
ExitApp(0)

