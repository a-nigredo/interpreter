#Requires AutoHotkey v2.0
#Include ../Parser.ahk

class Formatter {
    static LetLikeHeads := Map(
        LanguageConstants.FormLet, true,
        LanguageConstants.FormLetSequential, true
    )

    static ForceMultilineHeads := Map(
        LanguageConstants.FormLet, true,
        LanguageConstants.FormLetSequential, true,
        LanguageConstants.FormCond, true,
        LanguageConstants.FormDo, true,
        LanguageConstants.FormSet, true,
        LanguageConstants.FormWhen, true,
        LanguageConstants.FormWhenLet, true,
        LanguageConstants.FormIfLet, true
    )

    static FormatCode(code) {
        ; Parser.Tokenize already validates the indentation grammar. Do not
        ; rebuild the source as parenthesized forms: delimiters are forbidden
        ; by the current language. Formatting therefore normalizes line
        ; endings and trailing whitespace while preserving semantic layout.
        Parser.Tokenize(code)
        lines := StrSplit(StrReplace(code, "`r`n", "`n"), "`n")
        for index, line in lines
            lines[index] := RTrim(line, " `t")
        return Formatter.Join(lines, "`n")
    }

    static ParseNode(state) {
        if (state.pos > state.tokens.Length)
            return 0

        token := state.tokens[state.pos]
        if (token.kind = LanguageConstants.TokenKindPunctuation && token.value = LanguageConstants.OpeningParenthesis) {
            state.pos += 1
            items := []
            while (state.pos <= state.tokens.Length) {
                current := state.tokens[state.pos]
                if (current.kind = LanguageConstants.TokenKindPunctuation && current.value = LanguageConstants.ClosingParenthesis) {
                    state.pos += 1
                    break
                }
                child := Formatter.ParseNode(state)
                if IsObject(child)
                    items.Push(child)
                else
                    break
            }
            return {type: LanguageConstants.NodeKindList, items: items}
        }

        if (token.kind = LanguageConstants.TokenKindPunctuation && token.value = LanguageConstants.ClosingParenthesis) {
            state.pos += 1
            return {type: LanguageConstants.NodeKindAtom, text: LanguageConstants.ClosingParenthesis}
        }

        state.pos += 1
        return {type: LanguageConstants.NodeKindAtom, text: Formatter.TokenToText(token)}
    }

    static TokenToText(token) {
        if (token.kind != LanguageConstants.TokenKindString)
            return token.value
        text := token.value
        text := StrReplace(text, "``", "````")
        text := StrReplace(text, Chr(34), Chr(34) Chr(34))
        text := StrReplace(text, "`r", "``r")
        text := StrReplace(text, "`n", "``n")
        text := StrReplace(text, "`t", "``t")
        return Chr(34) text Chr(34)
    }

    static RenderInline(node) {
        if (node.type = LanguageConstants.NodeKindAtom)
            return node.text
        parts := []
        for child in node.items
            parts.Push(Formatter.RenderInline(child))
        return LanguageConstants.OpeningParenthesis Formatter.Join(parts, " ") LanguageConstants.ClosingParenthesis
    }

    static RenderNode(node, indent) {
        pad := Formatter.Spaces(indent)
        if (node.type = LanguageConstants.NodeKindAtom)
            return pad node.text

        items := node.items
        if (items.Length = 0)
            return pad "()"

        head := items[1]
        headText := (head.type = LanguageConstants.NodeKindAtom) ? head.text : ""

        ; Format func with signature on first line and body on following lines.
        if (headText = LanguageConstants.FormFunc)
            return Formatter.RenderFuncNode(node, indent)

        flat := Formatter.RenderInline(node)
        if ((headText = "" || !Formatter.IsForceMultilineHead(headText)) && (indent + StrLen(flat) <= 100))
            return pad flat

        if (headText = LanguageConstants.FormIf && items.Length = 4)
            return pad flat

        if (Formatter.IsLetLikeHead(headText) && items.Length >= 2 && items[2].type = LanguageConstants.NodeKindList) {
            bindings := items[2].items
            prefix := pad LanguageConstants.OpeningParenthesis headText " " LanguageConstants.OpeningParenthesis
            alignPad := Formatter.Spaces(StrLen(prefix))
            lines := []

            if (bindings.Length = 0) {
                lines.Push(prefix LanguageConstants.ClosingParenthesis)
            } else {
                i := 1
                while (i <= bindings.Length) {
                    nameText := Formatter.RenderInline(bindings[i])
                    valueText := (i + 1 <= bindings.Length) ? Formatter.RenderInline(bindings[i + 1]) : ""
                    pairText := (valueText != "") ? (nameText " " valueText) : nameText
                    lines.Push((i = 1) ? (prefix pairText) : (alignPad pairText))
                    i += 2
                }
                lines[lines.Length] .= LanguageConstants.ClosingParenthesis
            }

            if (items.Length = 2) {
                lines[lines.Length] .= LanguageConstants.ClosingParenthesis
                return Formatter.Join(lines, "`n")
            }

            bodyIndent := indent + 2
            i := 3
            while (i <= items.Length) {
                bodyStr := Formatter.RenderNode(items[i], bodyIndent)
                lines.Push((i = items.Length) ? (bodyStr LanguageConstants.ClosingParenthesis) : bodyStr)
                i += 1
            }
            return Formatter.Join(lines, "`n")
        }

        childIndent := indent + 2
        firstLine := pad LanguageConstants.OpeningParenthesis
        startIdx := 1
        if (head.type = LanguageConstants.NodeKindAtom) {
            firstLine .= head.text
            startIdx := 2
        }

        if (startIdx > items.Length)
            return firstLine LanguageConstants.ClosingParenthesis

        lines := [firstLine]
        i := startIdx
        while (i <= items.Length) {
            childStr := Formatter.RenderNode(items[i], childIndent)
            lines.Push((i = items.Length) ? (childStr LanguageConstants.ClosingParenthesis) : childStr)
            i += 1
        }
        return Formatter.Join(lines, "`n")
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

    static IsForceMultilineHead(headText) {
        return Formatter.ForceMultilineHeads.Has(headText)
    }

    static IsLetLikeHead(headText) {
        return Formatter.LetLikeHeads.Has(headText)
    }

    static RenderFuncNode(node, indent) {
        pad := Formatter.Spaces(indent)
        items := node.items

        if (items.Length = 0)
            return pad LanguageConstants.OpeningParenthesis LanguageConstants.ClosingParenthesis

        if (items.Length = 1)
            return pad LanguageConstants.OpeningParenthesis LanguageConstants.FormFunc LanguageConstants.ClosingParenthesis

        signature := pad LanguageConstants.OpeningParenthesis LanguageConstants.FormFunc " " Formatter.RenderInline(items[2])
        if (items.Length = 2)
            return signature LanguageConstants.ClosingParenthesis

        lines := [signature]
        bodyIndent := indent + 2
        i := 3
        while (i <= items.Length) {
            bodyStr := Formatter.RenderNode(items[i], bodyIndent)
            lines.Push((i = items.Length) ? (bodyStr LanguageConstants.ClosingParenthesis) : bodyStr)
            i += 1
        }
        return Formatter.Join(lines, "`n")
    }
}

if (A_Args.Length < 1) {
    FileAppend("Usage: FormatCli.ahk <code-file-path> [output-file-path]`n", "*", "UTF-8")
    ExitApp(2)
}

codePath := A_Args[1]
outputPath := (A_Args.Length >= 2) ? A_Args[2] : ""
if !FileExist(codePath) {
    FileAppend("Code file was not found: " codePath "`n", "*", "UTF-8")
    ExitApp(2)
}

try {
    code := FileRead(codePath, "UTF-8")
    formatted := Formatter.FormatCode(code)
    if (outputPath != "")
        FileAppend(formatted, outputPath, "UTF-8")
    else
        FileAppend(formatted, "*", "UTF-8")
    ExitApp(0)
} catch as err {
    FileAppend("Formatting failed: " err.Message "`n", "*", "UTF-8")
    ExitApp(1)
}




