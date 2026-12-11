#Requires AutoHotkey v2.0
#Include ../Parser.ahk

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

if (A_Args.Length < 1) {
    Emit("", Map("ok", false, "message", "Usage: ParseCli.ahk <code-file-path> [output-file-path]"))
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
    Parser.Parse(code)
    Emit(outputPath, Map("ok", true, "message", "Parse OK"))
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

