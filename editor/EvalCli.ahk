#Requires AutoHotkey v2.0
#Include ../Interpreter.ahk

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
        return "[" . _Join(parts, ",") . "]"
    }
    if (value is Map) {
        parts := []
        for key, mapValue in value
            parts.Push('"' JsonEscape(key "") '":' ToJson(mapValue))
        return "{" . _Join(parts, ",") . "}"
    }
    if IsObject(value) {
        parts := []
        for name in ObjOwnProps(value)
            parts.Push('"' JsonEscape(name) '":' ToJson(value.%name%))
        return "{" . _Join(parts, ",") . "}"
    }
    return '"' JsonEscape(value "") '"'
}

_Join(items, separator) {
    result := ""
    for index, item in items {
        if (index > 1)
            result .= separator
        result .= item
    }
    return result
}

outputPath := ""

Emit(payload) {
    global outputPath
    json := ToJson(payload)
    if (outputPath != "")
        FileAppend(json, outputPath, "UTF-8")
    else
        FileAppend(json, "*", "UTF-8")
}

_BuildMergedEnv(globalEnv, evalEnv) {
    globalEnv := Trim(globalEnv)
    evalEnv := Trim(evalEnv)
    if (globalEnv = "" && evalEnv = "")
        return ""
    merged := globalEnv
    if (evalEnv != "")
        merged := (merged = "") ? evalEnv : merged ", " evalEnv
    return "set " merged
}

_RequireBindingList(source, label) {
    parsed := Parser.Parse(source)
    if !(parsed is SyntaxForm)
        throw Error(label " must be a list of binding forms")
    for binding in parsed.items {
        if !(binding is SyntaxForm)
            throw Error(label " must be a list of binding forms")
        if (binding.items.Length != 2)
            throw Error(label " must contain (name value) pairs")
    }
}

if (A_Args.Length < 1) {
    Emit(Map("ok", false, "message", "Usage: EvalCli.ahk <code-file-path> [output-file-path] [global-env-file] [eval-env-file]"))
    ExitApp(2)
}

codePath := A_Args[1]
if (A_Args.Length >= 2)
    outputPath := A_Args[2]
globalEnvPath := A_Args.Length >= 3 ? A_Args[3] : ""
evalEnvPath := A_Args.Length >= 4 ? A_Args[4] : ""
if !FileExist(codePath) {
    Emit(Map("ok", false, "message", "Code file was not found", "path", codePath))
    ExitApp(2)
}

code := FileRead(codePath, "UTF-8")
globalEnv := ""
evalEnv := ""
if (globalEnvPath != "" && FileExist(globalEnvPath))
    globalEnv := FileRead(globalEnvPath, "UTF-8")
if (evalEnvPath != "" && FileExist(evalEnvPath))
    evalEnv := FileRead(evalEnvPath, "UTF-8")

mergedEnv := _BuildMergedEnv(globalEnv, evalEnv)
    engine := Interpreter()

try {
    program := mergedEnv = "" ? code : mergedEnv "`n" code
    value := engine.Eval(program)
    Emit(Map("ok", true, "type", Type(value), "result", value))
    ExitApp(0)
} catch as err {
    payload := Map("ok", false, "message", err.Message)
    if err.HasOwnProp("position")
        payload["position"] := err.position
    if err.HasOwnProp("sourceLine")
        payload["line"] := err.sourceLine
    if err.HasOwnProp("sourceColumn")
        payload["column"] := err.sourceColumn
    Emit(payload)
    ExitApp(0)
}




