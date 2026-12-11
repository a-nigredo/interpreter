; Standalone tokenizer and parser for the indentation-based grammar used by Interpreter.ahk.
; API:
;   tokens := Parser.Tokenize(source)
;   value := Parser.Parse(source)

#Include LanguageConstants.ahk

class ParseError extends Error {
    __New(message, source := "", position := 0) {
        if (source != "" && position > 0) {
            coordinates := ParseError._GetCoordinates(source, position)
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

class SyntaxForm {
    __New(items, position := unset, source := unset) {
        this.items := items
        if IsSet(position)
            this.position := position
        if IsSet(source)
            this.source := source
    }
}

class Parser {
    static NumberPattern := "^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$"
    static SymbolPattern := "^[+\-*/%<>=!&|^~]+$"

    static Parse(source) {
        tokens := Parser.Tokenize(source)
        state := {tokens: tokens, index: 1, source: source}

        Parser._SkipNewlines(state)
        if Parser._At(state, LanguageConstants.TokenKindEof)
            throw ParseError("Unexpected end of input", source, StrLen(source) + 1)

        items := []
        startToken := state.tokens[state.index]
        while !Parser._At(state, LanguageConstants.TokenKindEof) {
            if Parser._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            items.Push(Parser._ParseTopItem(state))
            if Parser._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if (state.index > 1 && state.tokens[state.index - 1].kind = LanguageConstants.TokenKindDedent)
                ; The block parser consumed the newline before its DEDENT.
                ; The next top-level item may begin immediately after that DEDENT.
                continue
            else if !Parser._At(state, LanguageConstants.TokenKindEof)
                Parser._ThrowExpected(state, "Expected newline after top-level item")
            Parser._SkipNewlines(state)
        }

        if (items.Length = 0)
            throw ParseError("Unexpected end of input", source, StrLen(source) + 1)
        if (items.Length = 1)
            return items[1]
        wrapped := [LanguageConstants.FormDo]
        for item in items
            wrapped.Push(item)
        return SyntaxForm(wrapped, startToken.start, source)
    }

    static Tokenize(source) {
        tokens := []
        indentStack := [0]

        index := 1
        length := StrLen(source)
        while (index <= length) {
            lineStart := index
            lineEnd := index
            while (lineEnd <= length) {
                ch := SubStr(source, lineEnd, 1)
                if (ch = "`r" || ch = "`n")
                    break
                lineEnd += 1
            }

            lineText := SubStr(source, lineStart, lineEnd - lineStart)
            newlineLength := 0
            if (lineEnd <= length) {
                ch := SubStr(source, lineEnd, 1)
                if (ch = "`r" && SubStr(source, lineEnd + 1, 1) = "`n")
                    newlineLength := 2
                else
                    newlineLength := 1
            }

            Parser._TokenizeLine(tokens, source, lineText, lineStart, indentStack)
            if (newlineLength > 0)
                tokens.Push({kind: LanguageConstants.TokenKindNewline, value: LanguageConstants.TokenValueNewline, start: lineEnd})

            if (newlineLength = 0)
                break
            index := lineEnd + newlineLength
        }

        if (StrLen(source) = 0)
            tokens.Push({kind: LanguageConstants.TokenKindNewline, value: LanguageConstants.TokenValueNewline, start: 1})

        while (indentStack[indentStack.Length] > 0) {
            indentStack.RemoveAt(indentStack.Length)
            tokens.Push({kind: LanguageConstants.TokenKindDedent, value: LanguageConstants.TokenValueDedent, start: StrLen(source) + 1})
        }

        tokens.Push({kind: LanguageConstants.TokenKindEof, value: LanguageConstants.TokenValueEof, start: StrLen(source) + 1})
        return tokens
    }

    static _TokenizeLine(tokens, source, lineText, lineStart, indentStack) {
        if (RegExMatch(lineText, "^\s*$"))
            return

        leading := Parser._CountLeadingIndent(lineText, source, lineStart)
        Parser._ApplyIndent(tokens, indentStack, leading, source, lineStart)

        i := leading + 1
        n := StrLen(lineText)
        while (i <= n) {
            ch := SubStr(lineText, i, 1)
            if (ch = " " || ch = "`t") {
                i += 1
                continue
            }

            tokenStart := lineStart + i - 1

            if (ch = "(") {
                tokens.Push({kind: LanguageConstants.TokenKindOpenParen, value: LanguageConstants.OpeningParenthesis, start: tokenStart})
                i += 1
                continue
            }
            if (ch = ")") {
                tokens.Push({kind: LanguageConstants.TokenKindCloseParen, value: LanguageConstants.ClosingParenthesis, start: tokenStart})
                i += 1
                continue
            }
            if InStr("[]{}", ch)
                throw ParseError("Legacy delimiter syntax is not supported", source, tokenStart)

            if (ch = ",") {
                tokens.Push({kind: LanguageConstants.TokenKindComma, value: LanguageConstants.TokenValueComma, start: tokenStart})
                i += 1
                continue
            }

            if (SubStr(lineText, i, 2) = LanguageConstants.TokenValueArrow) {
                tokens.Push({kind: LanguageConstants.TokenKindArrow, value: LanguageConstants.TokenValueArrow, start: tokenStart})
                i += 2
                continue
            }

            if (SubStr(lineText, i, 3) = LanguageConstants.TokenValueEllipsis) {
                tokens.Push({kind: LanguageConstants.TokenKindEllipsis, value: LanguageConstants.TokenValueEllipsis, start: tokenStart})
                i += 3
                continue
            }

            if (ch = '"' || ch = "``") {
                quote := ch
                stringStart := tokenStart
                i += 1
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
                            throw ParseError("Invalid escape sequence in string literal", source, lineStart + i - 1)
                        i += 2
                        continue
                    }
                    value .= current
                    i += 1
                }
                if !closed
                    throw ParseError("Unterminated string literal", source, stringStart)
                tokens.Push({kind: LanguageConstants.TokenKindString, value: value, start: stringStart})
                continue
            }

            if (ch = "^") {
                j := i
                while (j <= n) {
                    current := SubStr(lineText, j, 1)
                    if (current = " " || current = "`t" || current = ",")
                        break
                    if (current = '"' || current = "``")
                        break
                    if InStr("()", current)
                        break
                    if InStr("[]{}", current)
                        throw ParseError("Legacy delimiter syntax is not supported", source, lineStart + j - 1)
                    if (SubStr(lineText, j, 3) = LanguageConstants.TokenValueEllipsis)
                        break
                    j += 1
                }
                text := SubStr(lineText, i, j - i)
                Parser._PushWordToken(tokens, text, source, tokenStart)
                i := j
                continue
            }

            if RegExMatch(ch, "^[+\-*/%<>=!&|^~]$") {
                j := i
                while (j <= n && RegExMatch(SubStr(lineText, j, 1), "^[+\-*/%<>=!&|^~]$"))
                    j += 1
                symbolText := SubStr(lineText, i, j - i)
                if (symbolText = LanguageConstants.TokenValueArrow)
                    tokens.Push({kind: LanguageConstants.TokenKindArrow, value: LanguageConstants.TokenValueArrow, start: tokenStart})
                else
                    tokens.Push({kind: LanguageConstants.TokenKindSymbol, value: symbolText, start: tokenStart})
                i := j
                continue
            }

            j := i
            while (j <= n) {
                current := SubStr(lineText, j, 1)
                if (current = " " || current = "`t" || current = ",")
                    break
                if (current = '"' || current = "``")
                    break
                if InStr("()", current)
                    break
                if InStr("[]{}", current)
                    throw ParseError("Legacy delimiter syntax is not supported", source, lineStart + j - 1)
                if (SubStr(lineText, j, 3) = LanguageConstants.TokenValueEllipsis)
                    break
                j += 1
            }
            text := SubStr(lineText, i, j - i)
            if (text = "")
                throw ParseError("Unexpected character", source, tokenStart)
            Parser._PushWordToken(tokens, text, source, tokenStart)
            i := j
        }
    }

    static _PushWordToken(tokens, text, source, start) {
        if (text = "@")
            throw ParseError("Invalid lambda call marker", source, start)
        if (text = "^")
            throw ParseError("Invalid zero-argument operator call marker", source, start)

        if (SubStr(text, 1, 1) = "@" && StrLen(text) > 1) {
            target := SubStr(text, 2)
            if (!RegExMatch(target, "^[A-Za-z_][A-Za-z0-9_?'-]*$") && !RegExMatch(target, Parser.SymbolPattern))
                throw ParseError("Invalid lambda call target", source, start)
            if Parser._IsKeyword(target)
                throw ParseError("Lambda call target cannot be a keyword", source, start)
            tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: text, raw: text, start: start})
            return
        }

        if (SubStr(text, 1, 1) = "^" && StrLen(text) > 1) {
            target := SubStr(text, 2)
            if (!RegExMatch(target, "^[A-Za-z_][A-Za-z0-9_?'-]*$") && !RegExMatch(target, Parser.SymbolPattern))
                throw ParseError("Invalid zero-argument operator call target", source, start)
            if Parser._IsKeyword(target)
                throw ParseError("Zero-argument operator call target cannot be a keyword", source, start)
            tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: text, raw: text, start: start})
            return
        }

        if (SubStr(text, 1, 1) = "$") {
            if (SubStr(text, 1, 2) = "$?") {
                path := SubStr(text, 3)
                if (path = "")
                    throw ParseError("Expected symbol name after $?", source, start)
                Parser._ValidateSymbolPath(path, source, start, false)
                tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: "?" path, raw: text, start: start})
                return
            }

            path := SubStr(text, 2)
            if (path = "") {
                ; Plain "$" is the unary placeholder symbol.
                tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: "", raw: text, start: start})
                return
            }

            Parser._ValidateSymbolPath(path, source, start, true)
            tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: path, raw: text, start: start})
            return
        }

        if (text = LanguageConstants.TrueLiteral || text = LanguageConstants.NilLiteral) {
            tokens.Push({kind: LanguageConstants.TokenKindBoolean, value: text, raw: text, start: start})
            return
        }

        if RegExMatch(text, Parser.NumberPattern) {
            tokens.Push({kind: LanguageConstants.TokenKindNumber, value: text, raw: text, start: start})
            return
        }

        if Parser._IsKeyword(text)
            tokens.Push({kind: LanguageConstants.TokenKindKeyword, value: text, raw: text, start: start})
        else
            tokens.Push({kind: LanguageConstants.TokenKindIdentifier, value: text, raw: text, start: start})
    }

    static _ValidateSymbolPath(path, source, start, allowLeadingDot) {
        if (SubStr(path, -1) = ".")
            throw ParseError("Symbol path cannot end with '.'", source, start)

        parts := StrSplit(path, ".")
        for index, part in parts {
            if (part != "")
                continue
            if (allowLeadingDot && index = 1 && parts.Length > 1)
                continue
            throw ParseError("Invalid symbol path", source, start)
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
                throw ParseError("Tabs are not supported for indentation", source, lineStart + count)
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
            tokens.Push({kind: LanguageConstants.TokenKindIndent, value: LanguageConstants.TokenValueIndent, start: position})
            return
        }

        while (indentStack[indentStack.Length] > leading) {
            indentStack.RemoveAt(indentStack.Length)
            tokens.Push({kind: LanguageConstants.TokenKindDedent, value: LanguageConstants.TokenValueDedent, start: position})
        }

        if (indentStack[indentStack.Length] != leading)
            throw ParseError("Indentation does not match an existing block", source, position)
    }

    static _ParseTopItem(state) {
        if (Parser._AtKeyword(state, LanguageConstants.KeywordFn) && Parser._CanParseFnDeclaration(state))
            return Parser._ParseFnDeclaration(state)
        return Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true)
    }

    static _CanParseFnDeclaration(state) {
        fnToken := Parser._Peek(state, 0)
        nameToken := Parser._Peek(state, 1)
        if (fnToken.kind != LanguageConstants.TokenKindKeyword || fnToken.value != LanguageConstants.KeywordFn)
            return false
        if (nameToken.kind != LanguageConstants.TokenKindIdentifier)
            return false
        afterName := Parser._Peek(state, 2)
        return !(afterName.kind = LanguageConstants.TokenKindArrow)
    }

    static _ParseExpression(state, isRootContext, stopKinds, allowIndentedApplicationArgs := false) {
        if Parser._At(state, LanguageConstants.TokenKindOpenParen)
            return Parser._ParseGroupedExpression(state)
        if Parser._AtKeyword(state, LanguageConstants.KeywordFn)
            return Parser._ParseFnLambda(state)
        if Parser._AtKeyword(state, LanguageConstants.FormLet)
            return Parser._ParseLetLike(state, LanguageConstants.FormLet)
        if Parser._AtKeyword(state, LanguageConstants.FormLetSequential)
            return Parser._ParseLetLike(state, LanguageConstants.FormLetSequential)
        if Parser._AtKeyword(state, LanguageConstants.FormSet)
            return Parser._ParseSet(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIf)
            return Parser._ParseIf(state)
        if Parser._AtKeyword(state, LanguageConstants.FormWhen)
            return Parser._ParseWhen(state)
        if Parser._AtKeyword(state, LanguageConstants.FormCond)
            return Parser._ParseCond(state)
        if Parser._AtKeyword(state, LanguageConstants.FormDo)
            return Parser._ParseDo(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfLet)
            return Parser._ParseIfLet(state)
        if Parser._AtKeyword(state, LanguageConstants.FormWhenLet)
            return Parser._ParseWhenLet(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfLetSequential)
            return Parser._ParseIfLetStar(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfLetError)
            return Parser._ParseIfLetError(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfLetErrorSequential)
            return Parser._ParseIfLetErrorStar(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfError)
            return Parser._ParseIfError(state)
        if Parser._AtKeyword(state, LanguageConstants.FormIfErrorSequential)
            return Parser._ParseIfErrorStar(state)

        return Parser._ParseApplicationOrAtom(state, isRootContext, stopKinds, allowIndentedApplicationArgs)
    }

    static _ParseGroupedExpression(state) {
        openToken := Parser._ConsumeKind(state, LanguageConstants.TokenKindOpenParen, "Expected '('")
        if Parser._At(state, LanguageConstants.TokenKindCloseParen)
            throw ParseError("Parenthesized expression cannot be empty", state.source, Parser._Current(state).start)

        expression := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindCloseParen, true))
        Parser._ConsumeKind(state, LanguageConstants.TokenKindCloseParen, "Expected ')' to close parenthesized expression")
        return expression
    }

    static _ParseApplicationOrAtom(state, isRootContext, stopKinds, allowIndentedApplicationArgs := false) {
        token := Parser._Current(state)
        head := Parser._ParseAtomToken(state)

        headCanStartApplication := Parser._CanTokenStartApplication(token, isRootContext)
        if !headCanStartApplication
            return head

        items := [head]
        while (Parser._CanStartExpression(state) && !Parser._IsStopToken(Parser._Current(state), stopKinds))
            items.Push(Parser._ParseExpression(state, false, stopKinds))

        if (allowIndentedApplicationArgs && Parser._HasIndentedApplicationArguments(state)) {
            blockArguments := Parser._ParseBlockExpressions(state)
            for argument in blockArguments
                items.Push(argument)
        }

        if (items.Length = 1)
            return head
        return SyntaxForm(items, token.start, state.source)
    }

    static _HasIndentedApplicationArguments(state) {
        return Parser._At(state, LanguageConstants.TokenKindNewline)
            && Parser._Peek(state, 1).kind = LanguageConstants.TokenKindIndent
    }

    static _CanTokenStartApplication(token, isRootContext) {
        if (token.kind = LanguageConstants.TokenKindSymbol)
            return true
        if (token.kind = LanguageConstants.TokenKindIdentifier)
            return isRootContext
        return false
    }

    static _ParseAtomToken(state) {
        token := Parser._Current(state)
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
            return Parser._MakeSymbol(token.value, token.start, state.source)

        Parser._ThrowExpected(state, "Expected expression")
    }

    static _ParseFnDeclaration(state) {
        fnToken := Parser._ConsumeKeyword(state, LanguageConstants.KeywordFn)
        nameToken := Parser._ConsumeKind(state, LanguageConstants.TokenKindIdentifier, "Expected function name")
        parameters := Parser._ParseParameterList(state)
        body := Parser._ParseBlockExpressions(state)

        parameterForm := SyntaxForm(parameters.items, fnToken.start, state.source)
        parameterForm.variadic := parameters.variadic
        lambdaItems := [LanguageConstants.FormFunc, parameterForm]
        for expression in body
            lambdaItems.Push(expression)
        lambdaForm := SyntaxForm(lambdaItems, fnToken.start, state.source)
        return SyntaxForm([LanguageConstants.FormDefine, nameToken.value, lambdaForm], fnToken.start, state.source)
    }

    static _ParseFnLambda(state) {
        fnToken := Parser._ConsumeKeyword(state, LanguageConstants.KeywordFn)
        parameters := Parser._ParseParameterList(state)
        expressions := []

        if Parser._At(state, LanguageConstants.TokenKindArrow) {
            state.index += 1
            expressions.Push(Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true)))
        } else {
            expressions := Parser._ParseBlockExpressions(state)
        }

        parameterForm := SyntaxForm(parameters.items, fnToken.start, state.source)
        parameterForm.variadic := parameters.variadic
        formItems := [LanguageConstants.FormFunc, parameterForm]
        for expression in expressions
            formItems.Push(expression)
        return SyntaxForm(formItems, fnToken.start, state.source)
    }

    static _ParseParameterList(state) {
        parameters := []
        names := Map()
        variadic := false

        while true {
            token := Parser._Current(state)
            if (token.kind != LanguageConstants.TokenKindIdentifier)
                break

            state.index += 1
            if Parser._At(state, LanguageConstants.TokenKindEllipsis)
            {
                if (variadic)
                    throw ParseError("Only one variadic parameter is allowed", state.source, token.start)
                state.index += 1
                if names.Has(token.value)
                    throw ParseError("Function parameter names must be unique: " token.value, state.source, token.start)
                names[token.value] := true
                parameters.Push(token.value)
                variadic := true
                break
            }

            if names.Has(token.value)
                throw ParseError("Function parameter names must be unique: " token.value, state.source, token.start)
            names[token.value] := true
            parameters.Push(token.value)
        }

        return {items: parameters, variadic: variadic}
    }

    static _ParseLetLike(state, formName) {
        keywordToken := Parser._ConsumeKind(state, LanguageConstants.TokenKindKeyword, "Expected let form")
        bindings := Parser._ParseBindingsGroup(state)
        body := Parser._ParseBlockExpressions(state)

        items := [formName, bindings]
        for expression in body
            items.Push(expression)
        return SyntaxForm(items, keywordToken.start, state.source)
    }

    static _ParseSet(state) {
        keywordToken := Parser._ConsumeKind(state, LanguageConstants.TokenKindKeyword, "Expected set form")
        bindings := Parser._ParseBindingsGroup(state)
        items := [LanguageConstants.FormSet]
        index := 1
        while (index <= bindings.items.Length) {
            items.Push(SyntaxForm([bindings.items[index], bindings.items[index + 1]], keywordToken.start, state.source))
            index += 2
        }
        return SyntaxForm(items, keywordToken.start, state.source)
    }

    static _ParseBindingsGroup(state) {
        if Parser._At(state, LanguageConstants.TokenKindNewline)
            return Parser._ParseBlockBindings(state)
        return Parser._ParseInlineBindings(state)
    }

    static _ParseInlineBindings(state) {
        items := []
        binding := Parser._ParseBinding(state)
        items.Push(binding.name)
        items.Push(binding.value)

        while Parser._At(state, LanguageConstants.TokenKindComma) {
            state.index += 1
            binding := Parser._ParseBinding(state)
            items.Push(binding.name)
            items.Push(binding.value)
        }

        return SyntaxForm(items)
    }

    static _ParseBlockBindings(state) {
        state.index += 1
        Parser._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented binding block")

        items := []
        while !Parser._At(state, LanguageConstants.TokenKindDedent) {
            if Parser._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            binding := Parser._ParseBinding(state)
            items.Push(binding.name)
            items.Push(binding.value)
            if Parser._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if !Parser._At(state, LanguageConstants.TokenKindDedent)
                Parser._ThrowExpected(state, "Expected newline after binding")
        }

        Parser._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of binding block")
        return SyntaxForm(items)
    }

    static _ParseBinding(state) {
        name := Parser._ConsumeKind(state, LanguageConstants.TokenKindIdentifier, "Expected binding name")
        assign := Parser._ConsumeKind(state, LanguageConstants.TokenKindSymbol, "Expected '=' in binding")
        if (assign.value != "=")
            throw ParseError("Expected '=' in binding", state.source, assign.start)

        value := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindComma, true, LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true))
        return {name: name.value, value: value}
    }

    static _ParseIf(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIf)

        ; Inline conditionals use three atomic expressions, for example:
        ;   if t $foo `bar`
        ; A general prefix application remains the condition when the form
        ; starts with an operator, and block-form conditionals remain supported.
        if (Parser._CanParseInlineIf(state)) {
            condition := Parser._ParseAtomToken(state)
            thenExpr := Parser._ParseAtomToken(state)
            elseExpr := Parser._ParseAtomToken(state)
            return SyntaxForm([LanguageConstants.FormIf, condition, thenExpr, elseExpr], token.start, state.source)
        }

        condition := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true))
        thenExpressions := Parser._ParseBlockExpressions(state)

        elseExpressions := []
        if (Parser._CanStartExpression(state) && !Parser._At(state, LanguageConstants.TokenKindNewline) && !Parser._At(state, LanguageConstants.TokenKindDedent))
            elseExpressions := Parser._ParseBlockExpressions(state)

        if (thenExpressions.Length = 2 && elseExpressions.Length = 0) {
            thenExpr := thenExpressions[1]
            elseExpr := thenExpressions[2]
        } else {
            if (elseExpressions.Length = 0)
                throw ParseError("if requires both a true and false branch", state.source, Parser._Current(state).start)
            thenExpr := Parser._WrapBlockAsDoIfNeeded(thenExpressions)
            elseExpr := Parser._WrapBlockAsDoIfNeeded(elseExpressions)
        }

        return SyntaxForm([LanguageConstants.FormIf, condition, thenExpr, elseExpr], token.start, state.source)
    }

    static _CanParseInlineIf(state) {
        condition := Parser._Current(state)
        thenToken := Parser._Peek(state, 1)
        elseToken := Parser._Peek(state, 2)
        if (condition.kind != LanguageConstants.TokenKindIdentifier && condition.kind != LanguageConstants.TokenKindBoolean)
            return false
        return Parser._CanStartExpressionToken(thenToken) && Parser._CanStartExpressionToken(elseToken)
    }

    static _ParseWhen(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormWhen)
        condition := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true))
        body := Parser._ParseBlockExpressions(state)

        items := [LanguageConstants.FormWhen, condition]
        for expression in body
            items.Push(expression)
        return SyntaxForm(items, token.start, state.source)
    }

    static _ParseCond(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormCond)
        Parser._ConsumeKind(state, LanguageConstants.TokenKindNewline, "Expected newline before cond clauses")
        Parser._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented cond clause block")

        clauses := []
        while !Parser._At(state, LanguageConstants.TokenKindDedent) {
            if Parser._At(state, LanguageConstants.TokenKindNewline) {
                state.index += 1
                continue
            }
            clauses.Push(Parser._ParseCondClause(state))
            if Parser._At(state, LanguageConstants.TokenKindNewline)
                state.index += 1
            else if !Parser._At(state, LanguageConstants.TokenKindDedent)
                Parser._ThrowExpected(state, "Expected newline after cond clause")
        }

        Parser._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of cond block")

        items := [LanguageConstants.FormCond]
        for clause in clauses
            items.Push(clause)
        return SyntaxForm(items, token.start, state.source)
    }

    static _ParseCondClause(state) {
        clauseStart := Parser._Current(state)
        test := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindArrow, true))
        Parser._ConsumeKind(state, LanguageConstants.TokenKindArrow, "Expected '=>' in cond clause")
        body := Parser._ParseBlockExpressions(state)

        items := [test]
        for expression in body
            items.Push(expression)
        return SyntaxForm(items, clauseStart.start, state.source)
    }

    static _ParseDo(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormDo)

        ; Like Lisp progn, an empty do form returns nil. A following indented
        ; block remains a normal do body; a non-indented expression is parsed
        ; as the next top-level item.
        if (Parser._At(state, LanguageConstants.TokenKindEof))
            return SyntaxForm([LanguageConstants.FormDo], token.start, state.source)
        if (Parser._At(state, LanguageConstants.TokenKindNewline)
            && Parser._Peek(state, 1).kind != LanguageConstants.TokenKindIndent)
            return SyntaxForm([LanguageConstants.FormDo], token.start, state.source)

        body := Parser._ParseBlockExpressions(state)

        items := [LanguageConstants.FormDo]
        for expression in body
            items.Push(expression)
        return SyntaxForm(items, token.start, state.source)
    }

    static _ParseIfLet(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfLet)
        parsedBinding := Parser._ParseBinding(state)
        binding := SyntaxForm([parsedBinding.name, parsedBinding.value], token.start, state.source)
        thenBlock := Parser._ParseBlockExpressions(state)

        elseBlock := []
        if (Parser._CanStartExpression(state) && !Parser._At(state, LanguageConstants.TokenKindNewline) && !Parser._At(state, LanguageConstants.TokenKindDedent))
            elseBlock := Parser._ParseBlockExpressions(state)

        thenExpr := Parser._WrapBlockAsDoIfNeeded(thenBlock)
        elseExpr := elseBlock.Length > 0 ? Parser._WrapBlockAsDoIfNeeded(elseBlock) : false

        return SyntaxForm([LanguageConstants.FormIfLet, binding, thenExpr, elseExpr], token.start, state.source)
    }

    static _ParseWhenLet(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormWhenLet)
        parsedBinding := Parser._ParseBinding(state)
        binding := SyntaxForm([parsedBinding.name, parsedBinding.value], token.start, state.source)
        body := Parser._ParseBlockExpressions(state)

        items := [LanguageConstants.FormWhenLet, binding]
        for expression in body
            items.Push(expression)
        return SyntaxForm(items, token.start, state.source)
    }

    static _ParseIfLetStar(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfLetSequential)
        bindings := Parser._ParseBindingsGroup(state)
        body := Parser._ParseBlockExpressions(state)

        if (bindings.items.Length < 2)
            throw ParseError("if-let* expects at least one binding", state.source, token.start)

        nestedBody := Parser._WrapBlockAsDoIfNeeded(body)
        index := bindings.items.Length
        while (index >= 1) {
            name := bindings.items[index - 1]
            value := bindings.items[index]
            binding := SyntaxForm([name, value], token.start, state.source)
            nestedBody := SyntaxForm([LanguageConstants.FormIfLet, binding, nestedBody, false], token.start, state.source)
            index -= 2
        }

        return nestedBody
    }

    static _ParseIfLetError(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfLetError)
        parsedBinding := Parser._ParseBinding(state)
        binding := SyntaxForm([parsedBinding.name, parsedBinding.value], token.start, state.source)
        thenBlock := Parser._ParseBlockExpressions(state)

        elseBlock := []
        if (Parser._CanStartExpression(state) && !Parser._At(state, LanguageConstants.TokenKindNewline) && !Parser._At(state, LanguageConstants.TokenKindDedent))
            elseBlock := Parser._ParseBlockExpressions(state)

        thenExpr := Parser._WrapBlockAsDoIfNeeded(thenBlock)
        elseExpr := elseBlock.Length > 0 ? Parser._WrapBlockAsDoIfNeeded(elseBlock) : false

        return SyntaxForm([LanguageConstants.FormIfLetError, binding, thenExpr, elseExpr], token.start, state.source)
    }

    static _ParseIfLetErrorStar(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfLetErrorSequential)
        bindings := Parser._ParseBindingsGroup(state)
        body := Parser._ParseBlockExpressions(state)

        if (bindings.items.Length < 2)
            throw ParseError("if-let-error* expects at least one binding", state.source, token.start)

        nestedBody := Parser._WrapBlockAsDoIfNeeded(body)
        index := bindings.items.Length
        while (index >= 1) {
            name := bindings.items[index - 1]
            value := bindings.items[index]
            binding := SyntaxForm([name, value], token.start, state.source)
            nestedBody := SyntaxForm([LanguageConstants.FormIfLetError, binding, nestedBody, false], token.start, state.source)
            index -= 2
        }

        return nestedBody
    }

    static _ParseIfError(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfError)
        binding := Parser._ParseBinding(state)
        tryExpr := binding.value
        fallbackBlock := Parser._ParseBlockExpressions(state)
        fallbackExpr := Parser._WrapBlockAsDoIfNeeded(fallbackBlock)

        return SyntaxForm([LanguageConstants.FormIfError, tryExpr, fallbackExpr], token.start, state.source)
    }

    static _ParseIfErrorStar(state) {
        token := Parser._ConsumeKeyword(state, LanguageConstants.FormIfErrorSequential)
        bindings := Parser._ParseBindingsGroup(state)
        if (bindings.items.Length < 2)
            throw ParseError("if-error* expects at least one binding", state.source, token.start)

        fallbackBlock := Parser._ParseBlockExpressions(state)
        nested := Parser._WrapBlockAsDoIfNeeded(fallbackBlock)

        index := bindings.items.Length
        while (index >= 2) {
            tryExpr := bindings.items[index]
            nested := SyntaxForm([LanguageConstants.FormIfError, tryExpr, nested], token.start, state.source)
            index -= 2
        }

        return nested
    }

    static _ParseBlockExpressions(state) {
        if Parser._At(state, LanguageConstants.TokenKindNewline) {
            state.index += 1
            Parser._ConsumeKind(state, LanguageConstants.TokenKindIndent, "Expected an indented block")

            expressions := []
            while !Parser._At(state, LanguageConstants.TokenKindDedent) {
                if Parser._At(state, LanguageConstants.TokenKindNewline) {
                    state.index += 1
                    continue
                }
                expressions.Push(Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true))
                if Parser._At(state, LanguageConstants.TokenKindNewline)
                    state.index += 1
                else if (state.index > 1 && state.tokens[state.index - 1].kind = LanguageConstants.TokenKindDedent)
                    ; A nested block expression consumed its trailing newline before DEDENT.
                    continue
                else if !Parser._At(state, LanguageConstants.TokenKindDedent)
                    Parser._ThrowExpected(state, "Expected newline after block expression")
            }

            Parser._ConsumeKind(state, LanguageConstants.TokenKindDedent, "Expected end of block")
            if (expressions.Length = 0)
                throw ParseError("Block must contain at least one expression", state.source, Parser._Current(state).start)
            return expressions
        }

        expression := Parser._ParseExpression(state, true, Map(LanguageConstants.TokenKindNewline, true, LanguageConstants.TokenKindDedent, true, LanguageConstants.TokenKindComma, true), true)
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
        return SyntaxForm(items)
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
            || text = LanguageConstants.FormIfLet
            || text = LanguageConstants.FormWhenLet
            || text = LanguageConstants.FormIfLetSequential
            || text = LanguageConstants.FormIfLetError
            || text = LanguageConstants.FormIfLetErrorSequential
            || text = LanguageConstants.FormIfError
            || text = LanguageConstants.FormIfErrorSequential
    }

    static _SkipNewlines(state) {
        while Parser._At(state, LanguageConstants.TokenKindNewline)
            state.index += 1
    }

    static _At(state, kind, value := unset) {
        token := Parser._Current(state)
        if (token.kind != kind)
            return false
        if IsSet(value)
            return token.value = value
        return true
    }

    static _AtKeyword(state, keyword) {
        token := Parser._Current(state)
        return token.kind = LanguageConstants.TokenKindKeyword && token.value = keyword
    }

    static _Current(state) {
        if (state.index > state.tokens.Length)
            return state.tokens[state.tokens.Length]
        return state.tokens[state.index]
    }

    static _Peek(state, offset) {
        index := state.index + offset
        if (index > state.tokens.Length)
            return state.tokens[state.tokens.Length]
        return state.tokens[index]
    }

    static _ConsumeKind(state, kind, message) {
        token := Parser._Current(state)
        if (token.kind != kind)
            throw ParseError(message, state.source, token.start)
        state.index += 1
        return token
    }

    static _ConsumeKeyword(state, value) {
        token := Parser._Current(state)
        if (token.kind != LanguageConstants.TokenKindKeyword || token.value != value)
            throw ParseError("Expected keyword " value, state.source, token.start)
        state.index += 1
        return token
    }

    static _CanStartExpression(state) {
        return Parser._CanStartExpressionToken(Parser._Current(state))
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
        token := Parser._Current(state)
        throw ParseError(message, state.source, token.start)
    }
}
