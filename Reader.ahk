; Standalone tokenizer and parser for the indentation-based grammar used by Evaluator.ahk.
; API:
;   tokens := Reader.Lex(source)
;   value := Reader.Read(source)

#Include LanguageConstants.ahk

class ReadError extends Error {
    __New(message, source := "", position := 0) {
        this.detail := message
        if (position > 0) {
            coordinates := ReadError._GetCoordinates(source, position)
            this.position := position
            this.sourceLine := coordinates.line
            this.sourceColumn := coordinates.column
            this.sourceExpression := source
            message .= " (line " coordinates.line ", column " coordinates.column ", position " position ")"
            message .= "`nExpression: " source
        }
        super.__New(message)
    }

    static _GetCoordinates(source, position) {
        line := 1
        column := 1
        index := 1
        while (index < position) {
            char := SubStr(source, index, 1)
            if (char = "`r") {
                line += 1
                column := 1
                if (SubStr(source, index + 1, 1) = "`n")
                    index += 1
            } else if (char = "`n") {
                line += 1
                column := 1
            } else {
                column += 1
            }
            index += 1
        }
        return {line: line, column: column}
    }
}

class SExpression {
    __New(items, position := unset, source := unset) {
        this.items := items
        if IsSet(position)
            this.position := position
        if IsSet(source)
            this.source := source
    }
}

class Reader {
    static NumberPattern := "^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$"
    static SymbolPattern := "^[+\-*/%<>=!&|^~]+$"

    static Read(source) {
        tokens := Reader.Lex(source)
        state := {tokens: tokens, index: 1, source: source}

        Reader._SkipNewlines(state)
        if Reader._At(state, LanguageConstants.TokenKindEof)
            throw ReadError("Unexpected end of input; expected an expression", source, StrLen(source) + 1)

        items := []
        startToken := state.tokens[state.index]
        while !Reader._At(state, LanguageConstants.TokenKindEof) {
            if Reader._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            items.Push(Reader._ParseTopItem(state))
            if Reader._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if (state.index > 1 && state.tokens[state.index - 1].kind = LanguageConstants.TokenKindDedent)
                ; The block parser consumed the newline before its DEDENT.
                ; The next top-level item may begin immediately after that DEDENT.
                continue
            else if !Reader._At(state, LanguageConstants.TokenKindEof)
                Reader._ThrowExpected(state, "Expected newline after top-level item")
            Reader._SkipNewlines(state)
        }

        if (items.Length = 0)
            throw ReadError("Unexpected end of input", source, StrLen(source) + 1)
        if (items.Length = 1)
            return items[1]
        wrapped := [LanguageConstants.FormDo]
        for item in items
            wrapped.Push(item)
        return SExpression(wrapped, startToken.start, source)
    }

    static Lex(source) {
        maskedSource := Reader._MaskComments(source)
        tokens := []
        indentStack := [0]

        index := 1
        length := StrLen(source)
        while (index <= length) {
            lineStart := index
            lineEnd := index
            while (lineEnd <= length) {
                ch := SubStr(maskedSource, lineEnd, 1)
                if (ch = "`r" || ch = "`n")
                    break
                lineEnd += 1
            }

            lineText := SubStr(maskedSource, lineStart, lineEnd - lineStart)
            newlineLength := 0
            if (lineEnd <= length) {
                ch := SubStr(maskedSource, lineEnd, 1)
                if (ch = "`r" && SubStr(maskedSource, lineEnd + 1, 1) = "`n")
                    newlineLength := 2
                else
                    newlineLength := 1
            }

            Reader._TokenizeLine(tokens, source, lineText, lineStart, indentStack)
            if (newlineLength > 0)
                Reader._PushToken(tokens, LanguageConstants.TokenKindNewline, LanguageConstants.TokenValueNewline, lineEnd)

            if (newlineLength = 0)
                break
            index := lineEnd + newlineLength
        }

        if (StrLen(source) = 0)
            Reader._PushToken(tokens, LanguageConstants.TokenKindNewline, LanguageConstants.TokenValueNewline, 1)

        while (indentStack[indentStack.Length] > 0) {
            indentStack.RemoveAt(indentStack.Length)
            Reader._PushToken(tokens, LanguageConstants.TokenKindDedent, LanguageConstants.TokenValueDedent, StrLen(source) + 1)
        }

        Reader._PushToken(tokens, LanguageConstants.TokenKindEof, LanguageConstants.TokenValueEof, StrLen(source) + 1)
        return tokens
    }

    static _MaskComments(source) {
        if (source = "")
            return source

        result := ""
        i := 1
        n := StrLen(source)
        blockDepth := 0
        blockStart := 0

        while (i <= n) {
            ch := SubStr(source, i, 1)
            next := SubStr(source, i + 1, 1)

            if (blockDepth > 0) {
                if (ch = "#" && next = "|") {
                    blockDepth += 1
                    result .= "  "
                    i += 2
                    continue
                }
                if (ch = "|" && next = "#") {
                    blockDepth -= 1
                    result .= "  "
                    i += 2
                    continue
                }
                if (ch = "`r" || ch = "`n")
                    result .= ch
                else
                    result .= " "
                i += 1
                continue
            }

            if (ch = '"' || ch = "``") {
                parsed := Reader._MaskStringLiteral(source, i)
                result .= parsed.text
                i := parsed.nextPos
                continue
            }

            if (ch = ";") {
                while (i <= n) {
                    current := SubStr(source, i, 1)
                    if (current = "`r" || current = "`n")
                        break
                    result .= " "
                    i += 1
                }
                continue
            }

            if (ch = "#" && next = "|") {
                blockDepth := 1
                blockStart := i
                result .= "  "
                i += 2
                continue
            }

            result .= ch
            i += 1
        }

        if (blockDepth > 0)
            throw ReadError("Unterminated block comment", source, blockStart)

        return result
    }

    static _MaskStringLiteral(source, startPos) {
        quote := SubStr(source, startPos, 1)
        i := startPos + 1
        n := StrLen(source)
        text := quote

        while (i <= n) {
            current := SubStr(source, i, 1)
            text .= current

            if (current = quote) {
                if (SubStr(source, i + 1, 1) = quote) {
                    text .= quote
                    i += 2
                    continue
                }
                return {text: text, nextPos: i + 1}
            }

            if (quote != "``" && current = "``" && i < n) {
                text .= SubStr(source, i + 1, 1)
                i += 2
                continue
            }

            if (current = "`r" || current = "`n")
                return {text: text, nextPos: i + 1}

            i += 1
        }

        return {text: text, nextPos: i}
    }

    static _TokenizeLine(tokens, source, lineText, lineStart, indentStack) {
        if (RegExMatch(lineText, "^\s*$"))
            return

        leading := Reader._CountLeadingIndent(lineText, source, lineStart)
        Reader._ApplyIndent(tokens, indentStack, leading, source, lineStart)

        i := leading + 1
        n := StrLen(lineText)
        while (i <= n) {
            ch := SubStr(lineText, i, 1)
            if (ch = " " || ch = "`t") {
                i += 1
                continue
            }

            tokenStart := lineStart + i - 1

            if (ch = LanguageConstants.OpeningParenthesis) {
                Reader._PushToken(tokens, LanguageConstants.TokenKindOpenParen, LanguageConstants.OpeningParenthesis, tokenStart)
                i += 1
                continue
            }
            if (ch = LanguageConstants.ClosingParenthesis) {
                Reader._PushToken(tokens, LanguageConstants.TokenKindCloseParen, LanguageConstants.ClosingParenthesis, tokenStart)
                i += 1
                continue
            }
            if InStr("[]{}", ch)
                throw ReadError("Legacy delimiter syntax is not supported: '" ch "'", source, tokenStart)

            if (ch = LanguageConstants.TokenValueComma) {
                Reader._PushToken(tokens, LanguageConstants.TokenKindComma, LanguageConstants.TokenValueComma, tokenStart)
                i += 1
                continue
            }

            if (SubStr(lineText, i, 2) = LanguageConstants.TokenValueArrow) {
                Reader._PushToken(tokens, LanguageConstants.TokenKindArrow, LanguageConstants.TokenValueArrow, tokenStart)
                i += 2
                continue
            }

            if (SubStr(lineText, i, 3) = LanguageConstants.TokenValueEllipsis) {
                Reader._PushToken(tokens, LanguageConstants.TokenKindEllipsis, LanguageConstants.TokenValueEllipsis, tokenStart)
                i += 3
                continue
            }

            if (ch = '"' || ch = "``") {
                result := Reader._ParseStringLiteral(lineText, i, n, source, tokenStart, lineStart)
                Reader._PushToken(tokens, LanguageConstants.TokenKindString, result.value, tokenStart)
                i := result.nextPos
                continue
            }

            if (ch = LanguageConstants.MarkerZeroArgOperatorCall) {
                j := i
                while (j <= n) {
                    current := SubStr(lineText, j, 1)
                    if (current = " " || current = "`t" || current = LanguageConstants.TokenValueComma)
                        break
                    if (current = '"' || current = "``")
                        break
                    if InStr("()", current)
                        break
                    if InStr("[]{}", current)
                        throw ReadError("Legacy delimiter syntax is not supported: '" current "'", source, lineStart + j - 1)
                    if (SubStr(lineText, j, 3) = LanguageConstants.TokenValueEllipsis)
                        break
                    j += 1
                }
                text := SubStr(lineText, i, j - i)
                Reader._PushWordToken(tokens, text, source, tokenStart)
                i := j
                continue
            }

            if RegExMatch(ch, "^[+\-*/%<>=!&|^~]$") {
                j := i
                while (j <= n && RegExMatch(SubStr(lineText, j, 1), "^[+\-*/%<>=!&|^~]$"))
                    j += 1
                symbolText := SubStr(lineText, i, j - i)
                if (symbolText = LanguageConstants.TokenValueArrow)
                    Reader._PushToken(tokens, LanguageConstants.TokenKindArrow, LanguageConstants.TokenValueArrow, tokenStart)
                else
                    Reader._PushToken(tokens, LanguageConstants.TokenKindSymbol, symbolText, tokenStart)
                i := j
                continue
            }

            j := i
            while (j <= n) {
                current := SubStr(lineText, j, 1)
                if (current = " " || current = "`t" || current = LanguageConstants.TokenValueComma)
                    break
                if (current = '"' || current = "``")
                    break
                if InStr("()", current)
                    break
                if InStr("[]{}", current)
                    throw ReadError("Legacy delimiter syntax is not supported: '" current "'", source, lineStart + j - 1)
                if (SubStr(lineText, j, 3) = LanguageConstants.TokenValueEllipsis)
                    break
                j += 1
            }
            text := SubStr(lineText, i, j - i)
            if (text = "")
                throw ReadError("Unexpected character: '" ch "'", source, tokenStart)
            Reader._PushWordToken(tokens, text, source, tokenStart)
            i := j
        }
    }

    static _ParseStringLiteral(lineText, startPos, n, source, tokenStart, lineStart) {
        quote := SubStr(lineText, startPos, 1)
        i := startPos + 1
        value := ""
        closed := false
        while (i <= n) {
            current := SubStr(lineText, i, 1)
            if (current = quote) {
                if (SubStr(lineText, i + 1, 1) = quote) {
                    value .= quote
                    i += 2
                    continue
                }
                i += 1
                closed := true
                break
            }
            if (quote != "``" && current = "``" && i < n) {
                next := SubStr(lineText, i + 1, 1)
                if (next = "n")
                    value .= "`n"
                else if (next = "r")
                    value .= "`r"
                else if (next = "t")
                    value .= "`t"
                else if (next = "``")
                    value .= "``"
                else
                    throw ReadError("Invalid escape sequence in string literal: '``" next "'", source, lineStart + i - 1)
                i += 2
                continue
            }
            value .= current
            i += 1
        }
        if !closed
            throw ReadError("Unterminated string literal; expected closing '" quote "'", source, tokenStart)
        return {value: value, nextPos: i}
    }

    static _PushWordToken(tokens, text, source, start) {
        if (text = LanguageConstants.MarkerLambdaCall)
            throw ReadError("Invalid lambda call marker", source, start)
        if (text = LanguageConstants.MarkerZeroArgOperatorCall)
            throw ReadError("Invalid zero-argument operator call marker", source, start)
        if (text = LanguageConstants.MarkerOptionalLookup)
            throw ReadError("Invalid optional lookup marker", source, start)

        if (SubStr(text, 1, 1) = LanguageConstants.MarkerLambdaCall && StrLen(text) > 1) {
            target := SubStr(text, 2)
            if (!RegExMatch(target, "^[A-Za-z_][A-Za-z0-9_?'-]*$") && !RegExMatch(target, Reader.SymbolPattern))
                throw ReadError("Invalid lambda call target: '" target "'", source, start)
            if Reader._IsKeyword(target)
                throw ReadError("Lambda call target cannot be a keyword", source, start)
            Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, text, start, text)
            return
        }

        if (SubStr(text, 1, 1) = LanguageConstants.MarkerZeroArgOperatorCall && StrLen(text) > 1) {
            target := SubStr(text, 2)
            if (!RegExMatch(target, "^[A-Za-z_][A-Za-z0-9_?'-]*$") && !RegExMatch(target, Reader.SymbolPattern))
                throw ReadError("Invalid zero-argument operator call target: '" target "'", source, start)
            if Reader._IsKeyword(target)
                throw ReadError("Zero-argument operator call target cannot be a keyword", source, start)
            Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, text, start, text)
            return
        }

        if (SubStr(text, 1, 1) = LanguageConstants.MarkerPlaceholder) {
            if (SubStr(text, 1, 2) = LanguageConstants.MarkerPlaceholder LanguageConstants.MarkerOptionalLookup)
                throw ReadError("Optional lookup shorthand uses " LanguageConstants.MarkerOptionalLookup "path without " LanguageConstants.MarkerPlaceholder, source, start)

            path := SubStr(text, 2)
            if (path = "") {
                ; Plain marker is the unary placeholder symbol.
                Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, "", start, text)
                return
            }

            if (SubStr(path, 1, 1) != LanguageConstants.PathSeparator)
                throw ReadError("Symbol references no longer use " LanguageConstants.MarkerPlaceholder "; use bare path names", source, start)

            Reader._ValidateSymbolPath(path, source, start, true)
            Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, path, start, text)
            return
        }

        if (SubStr(text, 1, 1) = LanguageConstants.MarkerOptionalLookup && StrLen(text) > 1) {
            path := SubStr(text, 2)
            Reader._ValidateSymbolPath(path, source, start, false)
            Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, LanguageConstants.MarkerOptionalLookup path, start, text)
            return
        }

        if (text = LanguageConstants.TrueLiteral || text = LanguageConstants.NilLiteral) {
            Reader._PushToken(tokens, LanguageConstants.TokenKindBoolean, text, start, text)
            return
        }

        if RegExMatch(text, Reader.NumberPattern) {
            Reader._PushToken(tokens, LanguageConstants.TokenKindNumber, text, start, text)
            return
        }

        if Reader._IsKeyword(text)
            Reader._PushToken(tokens, LanguageConstants.TokenKindKeyword, text, start, text)
        else
            Reader._PushToken(tokens, LanguageConstants.TokenKindIdentifier, text, start, text)
    }

    static _PushToken(tokens, kind, value, start, raw := unset) {
        token := {kind: kind, value: value, start: start}
        if IsSet(raw)
            token.raw := raw
        tokens.Push(token)
    }

    static _ValidateSymbolPath(path, source, start, allowLeadingDot) {
        if (path != "" && SubStr(path, StrLen(path), 1) = LanguageConstants.PathSeparator)
            throw ReadError("Symbol path cannot end with '" LanguageConstants.PathSeparator "': '" path "'", source, start)

        parts := StrSplit(path, LanguageConstants.PathSeparator)
        for index, part in parts {
            if (part != "")
                continue
            if (allowLeadingDot && index = 1 && parts.Length > 1)
                continue
            throw ReadError("Invalid symbol path: '" path "'", source, start)
        }
    }

    static _CountLeadingIndent(lineText, source, lineStart) {
        count := 0
        n := StrLen(lineText)
        while (count < n) {
            ch := SubStr(lineText, count + 1, 1)
            if (ch = " ") {
                count += 1
                continue
            }
            if (ch = "`t")
                throw ReadError("Tabs are not supported for indentation", source, lineStart + count)
            break
        }
        return count
    }

    static _ApplyIndent(tokens, indentStack, leading, source, position) {
        current := indentStack[indentStack.Length]
        if (leading = current)
            return

        if (leading > current) {
            indentStack.Push(leading)
            Reader._PushToken(tokens, LanguageConstants.TokenKindIndent, LanguageConstants.TokenValueIndent, position)
            return
        }

        expectedLevels := ""
        for level in indentStack
            expectedLevels .= (expectedLevels = "" ? "" : ", ") level
        while (indentStack[indentStack.Length] > leading) {
            indentStack.RemoveAt(indentStack.Length)
            Reader._PushToken(tokens, LanguageConstants.TokenKindDedent, LanguageConstants.TokenValueDedent, position)
        }

        if (indentStack[indentStack.Length] != leading)
            throw ReadError("Indentation does not match an existing block; found " leading " spaces, expected one of: " expectedLevels, source, position)
    }

    static _ParseTopItem(state) {
        if (Reader._AtKeyword(state, LanguageConstants.KeywordFn) && Reader._CanParseFnDeclaration(state))
            return Reader._ParseFnDeclaration(state)
        return Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true)
    }

    static _CanParseFnDeclaration(state) {
        fnToken := Reader._Peek(state, 0)
        nameToken := Reader._Peek(state, 1)
        if (fnToken.kind != LanguageConstants.TokenKindKeyword || fnToken.value != LanguageConstants.KeywordFn)
            return false
        if (nameToken.kind != LanguageConstants.TokenKindIdentifier)
            return false
        afterName := Reader._Peek(state, 2)
        return !(afterName.kind = LanguageConstants.TokenKindArrow)
    }

    static _ParseExpression(state, isRootContext, stopKinds, allowIndentedApplicationArgs := false) {
        if Reader._At(state, LanguageConstants.TokenKindOpenParen)
            return Reader._ParseGroupedExpression(state)
        if Reader._AtKeyword(state, LanguageConstants.KeywordFn)
            return Reader._ParseFnLambda(state)
        if Reader._AtKeyword(state, LanguageConstants.FormLet)
            return Reader._ParseLetLike(state, LanguageConstants.FormLet)
        if Reader._AtKeyword(state, LanguageConstants.FormLetSequential)
            return Reader._ParseLetLike(state, LanguageConstants.FormLetSequential)
        if Reader._AtKeyword(state, LanguageConstants.FormSet)
            return Reader._ParseSet(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIf)
            return Reader._ParseIf(state)
        if Reader._AtKeyword(state, LanguageConstants.FormWhen)
            return Reader._ParseWhen(state)
        if Reader._AtKeyword(state, LanguageConstants.FormCond)
            return Reader._ParseCond(state)
        if Reader._AtKeyword(state, LanguageConstants.FormDo)
            return Reader._ParseDo(state)
        if Reader._AtKeyword(state, LanguageConstants.FormAnd)
            return Reader._ParseLogicalForm(state, LanguageConstants.FormAnd, stopKinds)
        if Reader._AtKeyword(state, LanguageConstants.FormOr)
            return Reader._ParseLogicalForm(state, LanguageConstants.FormOr, stopKinds)
        if Reader._AtKeyword(state, LanguageConstants.FormNot)
            return Reader._ParseLogicalForm(state, LanguageConstants.FormNot, stopKinds)
        if Reader._AtKeyword(state, LanguageConstants.FormIfLet)
            return Reader._ParseIfLet(state)
        if Reader._AtKeyword(state, LanguageConstants.FormWhenLet)
            return Reader._ParseWhenLet(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIfLetSequential)
            return Reader._ParseIfLetStar(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIfLetError)
            return Reader._ParseIfLetError(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIfLetErrorSequential)
            return Reader._ParseIfLetErrorStar(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIfError)
            return Reader._ParseIfError(state)
        if Reader._AtKeyword(state, LanguageConstants.FormIfErrorSequential)
            return Reader._ParseIfErrorStar(state)

        return Reader._ParseApplicationOrAtom(state, isRootContext, stopKinds, allowIndentedApplicationArgs)
    }

    static _ParseGroupedExpression(state) {
        openToken := Reader._ConsumeKind(state, LanguageConstants.TokenKindOpenParen, "Expected '('")
        if Reader._At(state, LanguageConstants.TokenKindCloseParen)
            throw ReadError("Parenthesized expression cannot be empty", state.source, Reader._Current(state).start)

        expression := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindCloseParen, true))
        Reader._ConsumeKind(state, LanguageConstants.TokenKindCloseParen, "Expected ')' to close parenthesized expression")
        return expression
    }

    static _ParseApplicationOrAtom(state, isRootContext, stopKinds, allowIndentedApplicationArgs := false) {
        token := Reader._Current(state)
        head := Reader._ParseAtomToken(state)

        headCanStartApplication := Reader._CanTokenStartApplication(token, isRootContext)
        if !headCanStartApplication
            return head

        items := [head]
        while (Reader._CanStartExpression(state) && !Reader._IsStopToken(Reader._Current(state), stopKinds))
            items.Push(Reader._ParseExpression(state, false, stopKinds))

        if (allowIndentedApplicationArgs && Reader._HasIndentedApplicationArguments(state)) {
            blockArguments := Reader._ParseBlockExpressions(state)
            for argument in blockArguments
                items.Push(argument)
        }

        if (items.Length = 1)
            return head
        return SExpression(items, token.start, state.source)
    }

    static _HasIndentedApplicationArguments(state) {
        return Reader._At(state, LanguageConstants.TokenKindNewline)
            && Reader._Peek(state, 1).kind = LanguageConstants.TokenKindIndent
    }

    static _CanTokenStartApplication(token, isRootContext) {
        if (token.kind = LanguageConstants.TokenKindSymbol)
            return true
        if (token.kind = LanguageConstants.TokenKindIdentifier)
            return isRootContext
        return false
    }

    static _ParseAtomToken(state) {
        token := Reader._Current(state)
        if (token.kind != LanguageConstants.TokenKindString && token.kind != LanguageConstants.TokenKindNumber
            && token.kind != LanguageConstants.TokenKindBoolean && token.kind != LanguageConstants.TokenKindSymbol
            && token.kind != LanguageConstants.TokenKindIdentifier)
            Reader._ThrowExpected(state, "Expected expression")
        state.index += 1

        if (token.kind = LanguageConstants.TokenKindString)
            return token.value
        if (token.kind = LanguageConstants.TokenKindNumber)
            return token.value + 0
        if (token.kind = LanguageConstants.TokenKindBoolean)
            return token.value = LanguageConstants.TrueLiteral
        if (token.kind = LanguageConstants.TokenKindSymbol)
            return token.value
        if (token.kind = LanguageConstants.TokenKindIdentifier)
            return Reader._MakeSymbol(token.value, token.start, state.source)

    }

    static _ParseFnDeclaration(state) {
        fnToken := Reader._ConsumeKeyword(state, LanguageConstants.KeywordFn)
        nameToken := Reader._ConsumeKind(state, LanguageConstants.TokenKindIdentifier, "Expected function name")
        parameters := Reader._ParseParameterList(state)
        body := Reader._ParseBlockExpressions(state)

        parameterForm := SExpression(parameters.items, fnToken.start, state.source)
        parameterForm.variadic := parameters.variadic
        lambdaItems := [LanguageConstants.FormFunc, parameterForm]
        for expression in body
            lambdaItems.Push(expression)
        lambdaForm := SExpression(lambdaItems, fnToken.start, state.source)
        return SExpression([LanguageConstants.FormDefine, nameToken.value, lambdaForm], fnToken.start, state.source)
    }

    static _ParseFnLambda(state) {
        fnToken := Reader._ConsumeKeyword(state, LanguageConstants.KeywordFn)
        parameters := Reader._ParseParameterList(state)
        expressions := []

        if Reader._At(state, LanguageConstants.TokenKindArrow) {
            state.index += 1
            expressions.Push(Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true)))
        } else {
            expressions := Reader._ParseBlockExpressions(state)
        }

        parameterForm := SExpression(parameters.items, fnToken.start, state.source)
        parameterForm.variadic := parameters.variadic
        formItems := [LanguageConstants.FormFunc, parameterForm]
        for expression in expressions
            formItems.Push(expression)
        return SExpression(formItems, fnToken.start, state.source)
    }

    static _ParseParameterList(state) {
        parameters := []
        names := Map()
        variadic := false

        while true {
            token := Reader._Current(state)
            if (token.kind != LanguageConstants.TokenKindIdentifier)
                break

            state.index += 1
            if Reader._At(state, LanguageConstants.TokenKindEllipsis)
            {
                if (variadic)
                    throw ReadError("Only one variadic parameter is allowed", state.source, token.start)
                state.index += 1
                if names.Has(token.value)
                    throw ReadError("Function parameter names must be unique: " token.value, state.source, token.start)
                names[token.value] := true
                parameters.Push(token.value)
                variadic := true
                break
            }

            if names.Has(token.value)
                throw ReadError("Function parameter names must be unique: " token.value, state.source, token.start)
            names[token.value] := true
            parameters.Push(token.value)
        }

        return {items: parameters, variadic: variadic}
    }

    static _ParseLetLike(state, formName) {
        keywordToken := Reader._ConsumeKind(state, LanguageConstants.TokenKindKeyword, "Expected let form")
        bindings := Reader._ParseBindingsGroup(state)
        body := Reader._ParseBlockExpressions(state)

        items := [formName, bindings]
        for expression in body
            items.Push(expression)
        return SExpression(items, keywordToken.start, state.source)
    }

    static _ParseSet(state) {
        keywordToken := Reader._ConsumeKind(state, LanguageConstants.TokenKindKeyword, "Expected set form")
        bindings := Reader._ParseBindingsGroup(state)
        items := [LanguageConstants.FormSet]
        index := 1
        while (index <= bindings.items.Length) {
            items.Push(SExpression([bindings.items[index], bindings.items[index + 1]], keywordToken.start, state.source))
            index += 2
        }
        return SExpression(items, keywordToken.start, state.source)
    }

    static _ParseLogicalForm(state, form, stopKinds) {
        token := Reader._ConsumeKeyword(state, form)
        items := [form]
        while (Reader._CanStartExpression(state) && !Reader._IsStopToken(Reader._Current(state), stopKinds))
            items.Push(Reader._ParseExpression(state, false, stopKinds))
        return SExpression(items, token.start, state.source)
    }

    static _ParseBindingsGroup(state) {
        if Reader._At(state, LanguageConstants.TokenKindNewline)
            return Reader._ParseBlockBindings(state)
        return Reader._ParseInlineBindings(state)
    }

    static _ParseInlineBindings(state) {
        items := []
        binding := Reader._ParseBinding(state)
        items.Push(binding.name)
        items.Push(binding.value)

        while Reader._At(state, LanguageConstants.TokenKindComma) {
            state.index += 1
            binding := Reader._ParseBinding(state)
            items.Push(binding.name)
            items.Push(binding.value)
        }

        return SExpression(items)
    }

    static _ParseBlockBindings(state) {
        state.index += 1
        Reader._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented binding block")

        items := []
        while !Reader._At(state, LanguageConstants.TokenKindDedent) {
            if Reader._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            binding := Reader._ParseBinding(state)
            items.Push(binding.name)
            items.Push(binding.value)
            if Reader._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if !Reader._At(state, LanguageConstants.TokenKindDedent)
                Reader._ThrowExpected(state, "Expected newline after binding")
        }

        Reader._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of binding block")
        return SExpression(items)
    }

    static _ParseBinding(state) {
        name := Reader._ConsumeKind(state, LanguageConstants.TokenKindIdentifier, "Expected binding name")
        assign := Reader._ConsumeKind(state, LanguageConstants.TokenKindSymbol, "Expected '=' in binding")
        if (assign.value != "=")
            throw ReadError("Expected '=' in binding; found " Reader._DescribeToken(assign), state.source, assign.start)

        value := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindComma, true, LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true))
        return {name: name.value, value: value}
    }

    static _ParseIf(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIf)

        ; Inline conditionals use three atomic expressions, for example:
        ;   if t foo `bar`
        ; A general prefix application remains the condition when the form
        ; starts with an operator, and block-form conditionals remain supported.
        if (Reader._CanParseInlineIf(state)) {
            condition := Reader._ParseAtomToken(state)
            thenExpr := Reader._ParseAtomToken(state)
            elseExpr := Reader._ParseAtomToken(state)
            return SExpression([LanguageConstants.FormIf, condition, thenExpr, elseExpr], token.start, state.source)
        }

        condition := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true))
        thenExpressions := Reader._ParseBlockExpressions(state)

        elseExpressions := []
        if (Reader._CanStartExpression(state) && !Reader._At(state, LanguageConstants.TokenKindNewline) && !Reader._At(state, LanguageConstants.TokenKindDedent))
            elseExpressions := Reader._ParseBlockExpressions(state)

        if (thenExpressions.Length = 2 && elseExpressions.Length = 0) {
            thenExpr := thenExpressions[1]
            elseExpr := thenExpressions[2]
        } else {
            if (elseExpressions.Length = 0)
                throw ReadError("if requires both a true and false branch", state.source, Reader._Current(state).start)
            thenExpr := Reader._WrapBlockAsDoIfNeeded(thenExpressions)
            elseExpr := Reader._WrapBlockAsDoIfNeeded(elseExpressions)
        }

        return SExpression([LanguageConstants.FormIf, condition, thenExpr, elseExpr], token.start, state.source)
    }

    static _CanParseInlineIf(state) {
        condition := Reader._Current(state)
        thenToken := Reader._Peek(state, 1)
        elseToken := Reader._Peek(state, 2)
        if (condition.kind != LanguageConstants.TokenKindIdentifier && condition.kind != LanguageConstants.TokenKindBoolean)
            return false
        return Reader._CanStartExpressionToken(thenToken) && Reader._CanStartExpressionToken(elseToken)
    }

    static _ParseWhen(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormWhen)
        condition := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true))
        body := Reader._ParseBlockExpressions(state)

        items := [LanguageConstants.FormWhen, condition]
        for expression in body
            items.Push(expression)
        return SExpression(items, token.start, state.source)
    }

    static _ParseCond(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormCond)
        Reader._ConsumeKind(state, LanguageConstants.TokenKindNewline, "Expected newline before cond clauses")
        Reader._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented cond clause block")

        clauses := []
        while !Reader._At(state, LanguageConstants.TokenKindDedent) {
            if Reader._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            clauses.Push(Reader._ParseCondClause(state))
            if Reader._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if !Reader._At(state, LanguageConstants.TokenKindDedent)
                Reader._ThrowExpected(state, "Expected newline after cond clause")
        }

        Reader._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of cond block")

        items := [LanguageConstants.FormCond]
        for clause in clauses
            items.Push(clause)
        return SExpression(items, token.start, state.source)
    }

    static _ParseCondClause(state) {
        clauseStart := Reader._Current(state)
        test := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindArrow, true))
        Reader._ConsumeKind(state, LanguageConstants.TokenKindArrow, "Expected '=>' in cond clause")
        body := Reader._ParseBlockExpressions(state)

        items := [test]
        for expression in body
            items.Push(expression)
        return SExpression(items, clauseStart.start, state.source)
    }

    static _ParseDo(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormDo)

        ; Like Lisp progn, an empty do form returns nil. A following indented
        ; block remains a normal do body; a non-indented expression is parsed
        ; as the next top-level item.
        if (Reader._At(state, LanguageConstants.TokenKindEof))
            return SExpression([LanguageConstants.FormDo], token.start, state.source)
        if (Reader._At(state, LanguageConstants.TokenKindNewline)
            && Reader._Peek(state, 1).kind != LanguageConstants.TokenKindIndent)
            return SExpression([LanguageConstants.FormDo], token.start, state.source)

        body := Reader._ParseBlockExpressions(state)

        items := [LanguageConstants.FormDo]
        for expression in body
            items.Push(expression)
        return SExpression(items, token.start, state.source)
    }

    static _ParseIfLet(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfLet)
        parsedBinding := Reader._ParseBinding(state)
        binding := SExpression([parsedBinding.name, parsedBinding.value], token.start, state.source)
        thenBlock := Reader._ParseBlockExpressions(state)

        elseBlock := []
        if (Reader._CanStartExpression(state) && !Reader._At(state, LanguageConstants.TokenKindNewline) && !Reader._At(state, LanguageConstants.TokenKindDedent))
            elseBlock := Reader._ParseBlockExpressions(state)

        thenExpr := Reader._WrapBlockAsDoIfNeeded(thenBlock)
        elseExpr := elseBlock.Length > 0 ? Reader._WrapBlockAsDoIfNeeded(elseBlock) : false

        return SExpression([LanguageConstants.FormIfLet, binding, thenExpr, elseExpr], token.start, state.source)
    }

    static _ParseWhenLet(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormWhenLet)
        parsedBinding := Reader._ParseBinding(state)
        binding := SExpression([parsedBinding.name, parsedBinding.value], token.start, state.source)
        body := Reader._ParseBlockExpressions(state)

        items := [LanguageConstants.FormWhenLet, binding]
        for expression in body
            items.Push(expression)
        return SExpression(items, token.start, state.source)
    }

    static _ParseIfLetStar(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfLetSequential)
        bindings := Reader._ParseBindingsGroup(state)
        body := Reader._ParseBlockExpressions(state)

        if (bindings.items.Length < 2)
            throw ReadError("if-let* expects at least one binding", state.source, token.start)

        nestedBody := Reader._WrapBlockAsDoIfNeeded(body)
        index := bindings.items.Length
        while (index >= 1) {
            name := bindings.items[index - 1]
            value := bindings.items[index]
            binding := SExpression([name, value], token.start, state.source)
            nestedBody := SExpression([LanguageConstants.FormIfLet, binding, nestedBody, false], token.start, state.source)
            index -= 2
        }

        return nestedBody
    }

    static _ParseIfLetError(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfLetError)
        parsedBinding := Reader._ParseBinding(state)
        binding := SExpression([parsedBinding.name, parsedBinding.value], token.start, state.source)
        thenBlock := Reader._ParseBlockExpressions(state)

        elseBlock := []
        if (Reader._CanStartExpression(state) && !Reader._At(state, LanguageConstants.TokenKindNewline) && !Reader._At(state, LanguageConstants.TokenKindDedent))
            elseBlock := Reader._ParseBlockExpressions(state)

        thenExpr := Reader._WrapBlockAsDoIfNeeded(thenBlock)
        elseExpr := elseBlock.Length > 0 ? Reader._WrapBlockAsDoIfNeeded(elseBlock) : false

        return SExpression([LanguageConstants.FormIfLetError, binding, thenExpr, elseExpr], token.start, state.source)
    }

    static _ParseIfLetErrorStar(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfLetErrorSequential)
        bindings := Reader._ParseBindingsGroup(state)
        body := Reader._ParseBlockExpressions(state)

        if (bindings.items.Length < 2)
            throw ReadError("if-let-error* expects at least one binding", state.source, token.start)

        nestedBody := Reader._WrapBlockAsDoIfNeeded(body)
        index := bindings.items.Length
        while (index >= 1) {
            name := bindings.items[index - 1]
            value := bindings.items[index]
            binding := SExpression([name, value], token.start, state.source)
            nestedBody := SExpression([LanguageConstants.FormIfLetError, binding, nestedBody, false], token.start, state.source)
            index -= 2
        }

        return nestedBody
    }

    static _ParseIfError(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfError)
        binding := Reader._ParseBinding(state)
        tryExpr := binding.value
        fallbackBlock := Reader._ParseBlockExpressions(state)
        fallbackExpr := Reader._WrapBlockAsDoIfNeeded(fallbackBlock)

        return SExpression([LanguageConstants.FormIfError, tryExpr, fallbackExpr], token.start, state.source)
    }

    static _ParseIfErrorStar(state) {
        token := Reader._ConsumeKeyword(state, LanguageConstants.FormIfErrorSequential)
        bindings := Reader._ParseBindingsGroup(state)
        if (bindings.items.Length < 2)
            throw ReadError("if-error* expects at least one binding", state.source, token.start)

        fallbackBlock := Reader._ParseBlockExpressions(state)
        nested := Reader._WrapBlockAsDoIfNeeded(fallbackBlock)

        index := bindings.items.Length
        while (index >= 2) {
            tryExpr := bindings.items[index]
            nested := SExpression([LanguageConstants.FormIfError, tryExpr, nested], token.start, state.source)
            index -= 2
        }

        return nested
    }

    static _ParseBlockExpressions(state) {
        if Reader._At(state, LanguageConstants.TokenKindNewline) {
            state.index += 1
            Reader._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented block")

            expressions := []
            while !Reader._At(state, LanguageConstants.TokenKindDedent) {
                if Reader._At(state, LanguageConstants.TokenKindNewline) {
                    state.index += 1
                    continue
                }
                expressions.Push(Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true))
                if Reader._At(state, LanguageConstants.TokenKindNewline)
                    state.index += 1
                else if (state.index > 1 && state.tokens[state.index - 1].kind = LanguageConstants.TokenKindDedent)
                    ; A nested block expression consumed its trailing newline before DEDENT.
                    continue
                else if !Reader._At(state, LanguageConstants.TokenKindDedent)
                    Reader._ThrowExpected(state, "Expected newline after block expression")
            }

            Reader._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of block")
            if (expressions.Length = 0)
                throw ReadError("Block must contain at least one expression", state.source, Reader._Current(state).start)
            return expressions
        }

        expression := Reader._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true)
        return [expression]
    }

    static _WrapBlockAsDoIfNeeded(expressions) {
        if (expressions.Length = 0)
            return false
        if (expressions.Length = 1)
            return expressions[1]
        items := [LanguageConstants.FormDo]
        for expression in expressions
            items.Push(expression)
        return SExpression(items)
    }

    static _MakeSymbol(path, position := unset, source := unset) {
        symbol := {symbol: path}
        if IsSet(position) {
            symbol.position := position
            symbol.source := source
        }
        return symbol
    }

    static _IsKeyword(text) {
        return text = LanguageConstants.KeywordFn
            || text = LanguageConstants.FormLet
            || text = LanguageConstants.FormLetSequential
            || text = LanguageConstants.FormSet
            || text = LanguageConstants.FormIf
            || text = LanguageConstants.FormWhen
            || text = LanguageConstants.FormCond
            || text = LanguageConstants.FormDo
            || text = LanguageConstants.FormAnd
            || text = LanguageConstants.FormOr
            || text = LanguageConstants.FormNot
            || text = LanguageConstants.FormIfLet
            || text = LanguageConstants.FormWhenLet
            || text = LanguageConstants.FormIfLetSequential
            || text = LanguageConstants.FormIfLetError
            || text = LanguageConstants.FormIfLetErrorSequential
            || text = LanguageConstants.FormIfError
            || text = LanguageConstants.FormIfErrorSequential
    }

    static _SkipNewlines(state) {
        while Reader._At(state, LanguageConstants.TokenKindNewline)
            state.index += 1
    }

    static _At(state, kind, value := unset) {
        token := Reader._Current(state)
        if (token.kind != kind)
            return false
        if IsSet(value)
            return token.value = value
        return true
    }

    static _AtKeyword(state, keyword) {
        token := Reader._Current(state)
        return token.kind = LanguageConstants.TokenKindKeyword && token.value = keyword
    }

    static _Current(state) {
        if (state.index < 1 || state.index > state.tokens.Length)
            throw ReadError("Parser token index out of bounds", state.source, state.tokens[state.tokens.Length].start)
        return state.tokens[state.index]
    }

    static _Peek(state, offset) {
        if (state.index < 1 || state.index > state.tokens.Length)
            throw ReadError("Parser token index out of bounds", state.source, state.tokens[state.tokens.Length].start)
        index := state.index + offset
        if (index < 1)
            throw ReadError("Parser token index out of bounds", state.source, state.tokens[state.tokens.Length].start)
        if (index > state.tokens.Length)
            return state.tokens[state.tokens.Length]
        return state.tokens[index]
    }

    static _ConsumeKind(state, kind, message) {
        token := Reader._Current(state)
        if (token.kind != kind)
            throw ReadError(message "; found " Reader._DescribeToken(token), state.source, token.start)
        state.index += 1
        return token
    }

    static _ConsumeKeyword(state, value) {
        token := Reader._Current(state)
        if (token.kind != LanguageConstants.TokenKindKeyword || token.value != value)
            throw ReadError("Expected keyword " value "; found " Reader._DescribeToken(token), state.source, token.start)
        state.index += 1
        return token
    }

    static _CanStartExpression(state) {
        return Reader._CanStartExpressionToken(Reader._Current(state))
    }

    static _CanStartExpressionToken(token) {
        if (token.kind = LanguageConstants.TokenKindOpenParen)
            return true
        if (token.kind = LanguageConstants.TokenKindIdentifier || token.kind = LanguageConstants.TokenKindSymbol || token.kind = LanguageConstants.TokenKindNumber
            || token.kind = LanguageConstants.TokenKindString || token.kind = LanguageConstants.TokenKindBoolean)
            return true
        return token.kind = LanguageConstants.TokenKindKeyword
    }

    static _IsStopToken(token, stopKinds) {
        return stopKinds.Has(token.kind)
    }

    static _ThrowExpected(state, message) {
        token := Reader._Current(state)
        throw ReadError(message "; found " Reader._DescribeToken(token), state.source, token.start)
    }

    static _DescribeToken(token) {
        if (token.kind = LanguageConstants.TokenKindEof)
            return "end of input"
        if (token.kind = LanguageConstants.TokenKindNewline)
            return "end of line"
        if (token.kind = LanguageConstants.TokenKindIndent)
            return "an indented block"
        if (token.kind = LanguageConstants.TokenKindDedent)
            return "end of block"
        if (token.kind = LanguageConstants.TokenKindString)
            return "a string literal"
        value := token.HasOwnProp("raw") ? token.raw : token.value
        if (StrLen(value) > 40)
            value := SubStr(value, 1, 37) "..."
        return "'" value "'"
    }
}

