#Requires AutoHotkey v2.0
#Include ../Reader.ahk

class Formatter {
    static DefaultIndentWidth := 2
    static BindingBlockHeads := Map(
        LanguageConstants.FormLet, true,
        LanguageConstants.FormLetSequential, true,
        LanguageConstants.FormSet, true,
        LanguageConstants.FormIfLetSequential, true,
        LanguageConstants.FormIfLetErrorSequential, true,
        LanguageConstants.FormIfErrorSequential, true
    )

    static InlineBindingHeads := Map(
        LanguageConstants.FormLet, true,
        LanguageConstants.FormLetSequential, true,
        LanguageConstants.FormIfLetSequential, true,
        LanguageConstants.FormIfLetErrorSequential, true,
        LanguageConstants.FormIfErrorSequential, true
    )

    static BodyRequiredHeads := Map(
        LanguageConstants.FormLet, true,
        LanguageConstants.FormLetSequential, true,
        LanguageConstants.FormIfLetSequential, true,
        LanguageConstants.FormIfLetErrorSequential, true,
        LanguageConstants.FormIfErrorSequential, true
    )

    static FormatCode(code, options := 0) {
        indentWidth := Formatter.DefaultIndentWidth

        if IsObject(options) {
            if (options.Has("indentWidth")) {
                candidateWidthText := Trim(options["indentWidth"] . "")
                if RegExMatch(candidateWidthText, "^-?\d+$") {
                    candidateWidth := Integer(candidateWidthText)
                    if (candidateWidth < 1)
                        candidateWidth := 1
                    if (candidateWidth > 8)
                        candidateWidth := 8
                    indentWidth := candidateWidth
                }
            }
        }

        ; Strict formatting mode: input must satisfy reader grammar.
        Reader.Read(code)

        ; Token-based rendering keeps the existing source style stable while
        ; still preferring block forms where available.
        tokens := Reader.Lex(code)

        baseLines := Formatter.BuildLogicalLines(tokens)
        baseLines := Formatter.NormalizeImplicitApplicationBlocks(baseLines)
        baseLines := Formatter.NormalizeImplicitBindingBlocks(baseLines)
        baseLines := Formatter.PreferBlockSetBindings(baseLines)
        baseText := Formatter.RenderLines(baseLines, indentWidth)
        if (baseText = "")
            baseText := code
        baseText := Formatter.StripTrailingSpaces(baseText)

        ; Guardrail: formatter output must remain grammar-valid.
        Reader.Read(baseText)

        return baseText
    }

    static NormalizeImplicitApplicationBlocks(lines) {
        normalized := []
        for _, line in lines
            normalized.Push({indent: line.indent, tokens: line.tokens})

        i := 1
        while (i <= normalized.Length) {
            line := normalized[i]
            if (line.tokens.Length != 1) {
                i += 1
                continue
            }

            headToken := line.tokens[1]
            if (headToken.kind != LanguageConstants.TokenKindIdentifier && headToken.kind != LanguageConstants.TokenKindSymbol) {
                i += 1
                continue
            }

            nextIndex := i + 1
            if (nextIndex > normalized.Length || normalized[nextIndex].indent != line.indent) {
                i += 1
                continue
            }

            ; Prefer block application style: if a bare call head is followed by
            ; sibling expressions at the same indentation level, treat them as
            ; an implicit argument block for that call.
            j := nextIndex
            while (j <= normalized.Length) {
                current := normalized[j]
                if (current.indent < line.indent)
                    break
                current.indent := current.indent + 1
                normalized[j] := current
                j += 1
            }

            i := j
        }

        return normalized
    }

    static RenderLines(lines, indentWidth := 2) {
        rendered := []
        for _, line in lines
            rendered.Push(Formatter.RenderLine(line, indentWidth))
        return Formatter.Join(rendered, "`n")
    }

    static NormalizeImplicitBindingBlocks(lines) {
        normalized := []
        for _, line in lines
            normalized.Push({indent: line.indent, tokens: line.tokens})

        i := 1
        while (i <= normalized.Length) {
            line := normalized[i]
            head := Formatter.GetHeadKeyword(line)
            if (!Formatter.BindingBlockHeads.Has(head) || line.tokens.Length != 1) {
                i += 1
                continue
            }

            nextIndex := i + 1
            if (nextIndex > normalized.Length) {
                i += 1
                continue
            }

            nextLine := normalized[nextIndex]
            if (nextLine.indent > line.indent || !Formatter.IsSimpleBindingLine(nextLine.tokens)) {
                i += 1
                continue
            }

            j := nextIndex
            while (j <= normalized.Length) {
                current := normalized[j]
                if (current.indent != line.indent || !Formatter.IsSimpleBindingLine(current.tokens))
                    break
                current.indent := line.indent + 1
                normalized[j] := current
                j += 1
            }

            i := j
        }

        return normalized
    }

    static PreferBlockSetBindings(lines) {
        out := []
        for _, line in lines {
            head := Formatter.GetHeadKeyword(line)
            if (head != LanguageConstants.FormSet || line.tokens.Length <= 1) {
                out.Push(line)
                continue
            }

            tailTokens := []
            idx := 2
            while (idx <= line.tokens.Length) {
                tailTokens.Push(line.tokens[idx])
                idx += 1
            }

            bindingLines := Formatter.TrySplitInlineBindings(tailTokens)
            if !IsObject(bindingLines) {
                out.Push(line)
                continue
            }

            out.Push({indent: line.indent, tokens: [line.tokens[1]]})
            for _, bindingTokens in bindingLines
                out.Push({indent: line.indent + 1, tokens: bindingTokens})
        }
        return out
    }

    static BuildLogicalLines(tokens) {
        lines := []
        indentLevel := 0
        lineTokens := []
        lineIndent := 0

        for _, token in tokens {
            kind := token.kind
            if (kind = LanguageConstants.TokenKindEof)
                break

            if (kind = LanguageConstants.TokenKindIndent) {
                indentLevel += 1
                continue
            }
            if (kind = LanguageConstants.TokenKindDedent) {
                indentLevel -= 1
                if (indentLevel < 0)
                    indentLevel := 0
                continue
            }

            if (kind = LanguageConstants.TokenKindNewline) {
                if (lineTokens.Length > 0) {
                    lines.Push({indent: lineIndent, tokens: lineTokens})
                    lineTokens := []
                }
                continue
            }

            if (lineTokens.Length = 0)
                lineIndent := indentLevel
            lineTokens.Push(token)
        }

        if (lineTokens.Length > 0)
            lines.Push({indent: lineIndent, tokens: lineTokens})

        return lines
    }

    static PreferInlineBindings(lines) {
        out := []
        i := 1
        while (i <= lines.Length) {
            line := lines[i]
            head := Formatter.GetHeadKeyword(line)
            if !Formatter.InlineBindingHeads.Has(head) {
                out.Push(line)
                i += 1
                continue
            }

            ; Only convert the straightforward block form:
            ;   <head>
            ;     name = expr
            ;     ...
            if (line.tokens.Length != 1) {
                out.Push(line)
                i += 1
                continue
            }

            bindings := []
            j := i + 1
            while (j <= lines.Length) {
                candidate := lines[j]
                if (candidate.indent <= line.indent)
                    break
                if (candidate.indent != line.indent + 1)
                    break

                binding := Formatter.TryParseSimpleBindingLine(candidate.tokens)
                if !IsObject(binding)
                    break

                bindings.Push(binding)
                j += 1
            }

            if (bindings.Length = 0) {
                out.Push(line)
                i += 1
                continue
            }

            mergedTokens := [line.tokens[1]]
            for index, binding in bindings {
                if (index > 1)
                    mergedTokens.Push({kind: LanguageConstants.TokenKindComma, value: LanguageConstants.TokenValueComma})
                mergedTokens.Push(binding.nameToken)
                mergedTokens.Push(binding.eqToken)
                for _, token in binding.valueTokens
                    mergedTokens.Push(token)
            }

            consumedUntil := j
            bodyMerged := false

            ; Preserve valid grammar for forms that require a body. If the body
            ; was a single expression on the following non-indented line, keep
            ; that expression attached to the form header after inlining bindings.
            if (Formatter.BodyRequiredHeads.Has(head) && j <= lines.Length) {
                bodyLine := lines[j]
                if (bodyLine.indent = line.indent) {
                    for _, token in bodyLine.tokens
                        mergedTokens.Push(token)
                    consumedUntil := j + 1
                    bodyMerged := true
                }
            }

            ; Safety: if body is required and we neither merged a same-line body
            ; nor have a following indented body block, keep original layout.
            if (Formatter.BodyRequiredHeads.Has(head) && !bodyMerged) {
                if (j > lines.Length || lines[j].indent <= line.indent) {
                    out.Push(line)
                    i += 1
                    continue
                }
            }

            out.Push({indent: line.indent, tokens: mergedTokens})
            i := consumedUntil
        }

        return out
    }

    static TryParseSimpleBindingLine(tokens) {
        if (tokens.Length < 3)
            return 0
        if (tokens[1].kind != LanguageConstants.TokenKindIdentifier)
            return 0
        if (tokens[2].kind != LanguageConstants.TokenKindSymbol || tokens[2].value != "=")
            return 0

        valueTokens := []
        idx := 3
        while (idx <= tokens.Length) {
            valueTokens.Push(tokens[idx])
            idx += 1
        }
        if (valueTokens.Length = 0)
            return 0

        return {nameToken: tokens[1], eqToken: tokens[2], valueTokens: valueTokens}
    }

    static IsSimpleBindingLine(tokens) {
        return IsObject(Formatter.TryParseSimpleBindingLine(tokens))
    }

    static TrySplitInlineBindings(tokens) {
        parts := []
        current := []
        parenDepth := 0

        for _, token in tokens {
            kind := token.kind
            if (kind = LanguageConstants.TokenKindOpenParen)
                parenDepth += 1
            else if (kind = LanguageConstants.TokenKindCloseParen)
                parenDepth -= 1

            if (parenDepth = 0 && kind = LanguageConstants.TokenKindComma) {
                if (current.Length = 0)
                    return 0
                parts.Push(current)
                current := []
                continue
            }

            current.Push(token)
        }

        if (parenDepth != 0 || current.Length = 0)
            return 0
        parts.Push(current)

        for _, bindingTokens in parts {
            if !Formatter.IsSimpleBindingLine(bindingTokens)
                return 0
        }
        return parts
    }

    static GetHeadKeyword(line) {
        if (line.tokens.Length = 0)
            return ""
        head := line.tokens[1]
        if (head.kind != LanguageConstants.TokenKindKeyword)
            return ""
        return head.value
    }

    static RenderLine(line, indentWidth := 2) {
        pad := Formatter.Spaces(line.indent * indentWidth)
        text := Formatter.RenderTokenSequence(line.tokens)
        return pad text
    }

    static StripTrailingSpaces(text) {
        if (text = "")
            return ""
        return RegExReplace(text, "m)[ \t]+$")
    }

    static RenderTokenSequence(tokens) {
        out := ""
        prevKind := ""

        for _, token in tokens {
            kind := token.kind
            text := Formatter.TokenToText(token)

            if (out = "") {
                out := text
                prevKind := kind
                continue
            }

            if (kind = LanguageConstants.TokenKindComma) {
                out .= text
                prevKind := kind
                continue
            }

            if (kind = LanguageConstants.TokenKindCloseParen) {
                out .= text
                prevKind := kind
                continue
            }

            if (prevKind = LanguageConstants.TokenKindOpenParen) {
                out .= text
            } else {
                out .= " " text
            }
            prevKind := kind
        }

        return out
    }

    static TokenToText(token) {
        kind := token.kind

        if (token.HasOwnProp("raw") && token.raw != "")
            return token.raw

        if (kind = LanguageConstants.TokenKindString) {
            value := token.value
            if InStr(value, "`n") || InStr(value, "`r") || InStr(value, "`t") {
                text := StrReplace(value, "``", "````")
                text := StrReplace(text, Chr(34), Chr(34) Chr(34))
                text := StrReplace(text, "`r", "``r")
                text := StrReplace(text, "`n", "``n")
                text := StrReplace(text, "`t", "``t")
                return Chr(34) text Chr(34)
            }

            escaped := StrReplace(value, "``", "````")
            quote := Chr(96)
            return quote escaped quote
        }

        if (kind = LanguageConstants.TokenKindIdentifier) {
            if (token.value = "")
                return "$"
            if (SubStr(token.value, 1, 1) = "?")
                return token.value
            return token.value
        }

        return token.value
    }

    static Spaces(count) {
        out := ""
        Loop count
            out .= " "
        return out
    }

    static Join(parts, separator) {
        out := ""
        for i, part in parts {
            if (i > 1)
                out .= separator
            out .= part
        }
        return out
    }
}

if (A_Args.Length < 1) {
    FileAppend("Usage: FormatCli.ahk <code-file-path> [output-file-path] [--indent-width N]`n", "*", "UTF-8")
    ExitApp(2)
}

codePath := A_Args[1]
outputPath := ""
argIndex := 2
if (A_Args.Length >= 2 && SubStr(A_Args[2], 1, 2) != "--") {
    outputPath := A_Args[2]
    argIndex := 3
}

indentWidth := Formatter.DefaultIndentWidth
while (argIndex <= A_Args.Length) {
    option := A_Args[argIndex]
    if (option = "--indent-width") {
        if (argIndex + 1 > A_Args.Length) {
            FileAppend("Missing value for --indent-width`n", "*", "UTF-8")
            ExitApp(2)
        }
        widthText := Trim(A_Args[argIndex + 1] . "")
        if !RegExMatch(widthText, "^-?\d+$") {
            FileAppend("Invalid --indent-width value: " widthText "`n", "*", "UTF-8")
            ExitApp(2)
        }
        widthValue := Integer(widthText)
        if (widthValue < 1)
            widthValue := 1
        if (widthValue > 8)
            widthValue := 8
        indentWidth := widthValue
        argIndex += 2
        continue
    }
    FileAppend("Unknown option: " option "`n", "*", "UTF-8")
    ExitApp(2)
}

if !FileExist(codePath) {
    FileAppend("Code file was not found: " codePath "`n", "*", "UTF-8")
    ExitApp(2)
}

try {
    code := FileRead(codePath, "UTF-8")
    formatted := Formatter.FormatCode(code, Map("indentWidth", indentWidth))
    if (outputPath != "") {
        outFile := FileOpen(outputPath, "w", "UTF-8")
        outFile.Write(formatted)
        outFile.Close()
    } else
        FileAppend(formatted, "*", "UTF-8")
    ExitApp(0)
} catch as err {
    FileAppend("Formatting failed: " err.Message "`n", "*", "UTF-8")
    ExitApp(1)
}

