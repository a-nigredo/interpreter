; Standalone tokenizer and parser for the interpreter grammar used by Interpreter.ahk.
; API:
;   tokens := Parser.Tokenize(source)
;   value := Parser.Parse(source)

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
    static TrueLiteral := "t"
    static NilLiteral := "nil"
    static FormOr := "or"
    static OpeningParenthesis := "("
    static ClosingParenthesis := ")"

    static Tokenize(source) {
        tokens := []
        i := 1
        n := StrLen(source)

        while (i <= n) {
            ch := SubStr(source, i, 1)
            if Parser._IsWhitespace(ch) {
                i += 1
                continue
            }
            if Parser._IsPunctuation(ch) {
                tokens.Push({kind: "punct", value: ch, start: i})
                i += 1
                continue
            }
            if (ch = '"' || ch = "``") {
                stringStart := i
                quote := ch
                i += 1
                value := ""
                closed := false
                while (i <= n) {
                    ch := SubStr(source, i, 1)
                    if (ch = quote) {
                        if (SubStr(source, i + 1, 1) = quote) {
                            value .= quote
                            i += 2
                            continue
                        }
                        i += 1
                        closed := true
                        break
                    }
                    if (quote != "``" && ch = "``" && i < n) {
                        next := SubStr(source, i + 1, 1)
                        if (next = "n")
                            value .= "`n"
                        else if (next = "r")
                            value .= "`r"
                        else if (next = "t")
                            value .= "`t"
                        else if (next = "``")
                            value .= "``"
                        else
                            throw ParseError("Invalid escape sequence in string literal", source, i)
                        i += 2
                        continue
                    }
                    value .= ch
                    i += 1
                }
                if !closed
                    throw ParseError("Unterminated string literal", source, stringStart)
                tokens.Push({kind: "string", value: value, start: stringStart})
                continue
            }

            start := i
            while (i <= n) {
                ch := SubStr(source, i, 1)
                if (Parser._IsWhitespace(ch) || Parser._IsPunctuation(ch) || ch = '"' || ch = "``")
                    break
                i += 1
            }
            if (i = start)
                throw ParseError("Unexpected character", source, i)
            tokens.Push({kind: "atom", value: SubStr(source, start, i - start), start: start})
        }

        return tokens
    }

    static Parse(source) {
        tokens := Parser.Tokenize(source)
        if (tokens.Length = 0)
            throw ParseError("Unexpected end of input", source, StrLen(source) + 1)

        state := {tokens: tokens, index: 1, source: source}
        isScalar := tokens.Length > 0 && (tokens[1].kind = "string"
            || (tokens[1].kind = "atom" && (tokens[1].value = Parser.TrueLiteral
                || tokens[1].value = Parser.NilLiteral
                    || RegExMatch(tokens[1].value, Parser.NumberPattern))))

        if (tokens.Length > 1 && !isScalar && !Parser._IsOpeningParenthesis(tokens[1])) {
            items := []
            while (state.index <= state.tokens.Length)
                items.Push(Parser._ReadExpression(state))
            value := SyntaxForm(items, tokens[1].start, source)
        } else {
            value := Parser._ReadExpression(state)
        }

        if (state.index <= state.tokens.Length)
            throw ParseError("Unexpected input after expression", source, tokens[state.index].start)

        return value
    }

    static _ReadExpression(state) {
        if (state.index > state.tokens.Length)
            throw ParseError("Unexpected end of input", state.source, StrLen(state.source) + 1)

        token := state.tokens[state.index]
        state.index += 1

        if (token.kind = "string")
            return token.value
        if (token.kind = "atom")
            return Parser._ParseAtom(token.value, token.start, state.source)
        if !Parser._IsPunctuationToken(token)
            throw ParseError("Invalid token", state.source, token.start)
        return Parser._ReadPunctuation(state, token)
    }

    static _ReadSequence(state, closing, openingToken) {
        items := []
        while (state.index <= state.tokens.Length) {
            token := state.tokens[state.index]
            if Parser._IsPunctuationToken(token, closing) {
                state.index += 1
                return SyntaxForm(items, openingToken.start, state.source)
            }
            items.Push(Parser._ReadExpression(state))
        }
        throw ParseError("Missing closing delimiter " closing, state.source, StrLen(state.source) + 1)
    }

    static _ReadPunctuation(state, token) {
        if Parser._IsOpeningParenthesis(token)
            return Parser._ReadSequence(state, Parser.ClosingParenthesis, token)
        throw ParseError("Unexpected delimiter: " token.value, state.source, token.start)
    }

    static _ParseAtom(text, position := unset, source := unset) {
        if (SubStr(text, 1, 1) = "$") {
            optional := SubStr(text, 2, 1) = "?"
            path := SubStr(text, optional ? 3 : 2)
            Parser._ValidateSymbolPath(path, optional ? "$?" : "$", position, source)
            symbol := {symbol: path}
            if IsSet(position) {
                symbol.position := position
                symbol.source := source
            }
            if optional {
                items := [Parser.FormOr, symbol, false]
                return IsSet(position) ? SyntaxForm(items, position, source) : SyntaxForm(items)
            }
            return symbol
        }
        if (text = Parser.TrueLiteral)
            return true
        if (text = Parser.NilLiteral)
            return false
        if RegExMatch(text, Parser.NumberPattern)
            return text + 0
        return text
    }

    static _ValidateSymbolPath(path, prefix, position := unset, source := unset) {
        errorPosition := IsSet(position) ? position : 1
        errorSource := IsSet(source) ? source : ""
        if (prefix = "$" && (path = "" || SubStr(path, 1, 1) = ".")) {
            if (path = "" || path = ".")
                return
            path := SubStr(path, 2)
        }
        if (path = "")
            throw ParseError("Expected symbol path after " prefix, errorSource, errorPosition)

        segments := StrSplit(path, ".")
        for segment in segments {
            if (segment = "")
                throw ParseError("Symbol path contains an empty segment", errorSource, errorPosition)
            if RegExMatch(segment, Parser.NumberPattern)
                continue
            for char in StrSplit(segment) {
                if (Parser._IsWhitespace(char) || Parser._IsPunctuation(char) || char = '"' || char = "``")
                    throw ParseError("Invalid symbol path segment: " segment, errorSource, errorPosition)
            }
        }
    }

    static _IsPunctuation(ch) => InStr("()[]{}", ch) != 0

    static _IsPunctuationToken(token, value := "") => token.kind = "punct" && (value = "" || token.value = value)

    static _IsOpeningParenthesis(token) => Parser._IsPunctuationToken(token, Parser.OpeningParenthesis)

    static _IsWhitespace(ch) => ch = " " || ch = "`t" || ch = "`r" || ch = "`n"
}






