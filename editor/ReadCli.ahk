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

Emit(path, payload) {
    json := ToJson(payload)
    if (path != "")
        FileAppend(json, path, "UTF-8")
    else
        FileAppend(json, "*", "UTF-8")
}

if (A_Args.Length < 1) {
    Emit("", Map("ok", false, "message", "Usage: ReadCli.ahk <code-file-path> [output-file-path]"))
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
    parsed := Reader.Read(code)
    Emit(outputPath, Map("ok", true, "message", "Read OK", "tree", BuildReadTree(parsed)))
    ExitApp(0)
} catch as err {
    payload := Map("ok", false, "message", err.Message)
    if err.HasOwnProp("position")
        payload["position"] := err.position
    if err.HasOwnProp("sourceLine")
        payload["line"] := err.sourceLine
    if err.HasOwnProp("sourceColumn")
        payload["column"] := err.sourceColumn
    Emit(outputPath, payload)
    ExitApp(0)
}


