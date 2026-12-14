; Shared language constants used by reader and evaluator.
class LanguageConstants {
    static TrueLiteral := "t"
    static NilLiteral := "nil"

    ; Source grammar keywords.
    static KeywordFn := "fn"

    ; Token kinds used by Reader and formatter token handling.
    static TokenKindAtom := "atom"
    static TokenKindString := "string"
    static TokenKindEof := "eof"
    static TokenKindNewline := "newline"
    static TokenKindIndent := "indent"
    static TokenKindDedent := "dedent"
    static TokenKindComma := "comma"
    static TokenKindArrow := "arrow"
    static TokenKindEllipsis := "ellipsis"
    static TokenKindSymbol := "symbol"
    static TokenKindNumber := "number"
    static TokenKindBoolean := "boolean"
    static TokenKindKeyword := "keyword"
    static TokenKindIdentifier := "identifier"
    static TokenKindPunctuation := "punct"
    static TokenKindOpenParen := "open_paren"
    static TokenKindCloseParen := "close_paren"

    ; Token values emitted for layout and punctuation markers.
    static TokenValueEof := "EOF"
    static TokenValueNewline := "NEWLINE"
    static TokenValueIndent := "INDENT"
    static TokenValueDedent := "DEDENT"
    static TokenValueComma := ","
    static TokenValueArrow := "=>"
    static TokenValueEllipsis := "..."

    ; Formatter node kinds.
    static NodeKindAtom := "atom"
    static NodeKindList := "list"

    ; Core forms/operators shared across reader/evaluator/formatter.
    static FormOr := "or"
    static FormIf := "if"
    static FormIfLet := "if-let"
    static FormIfLetSequential := "if-let*"
    static FormIfLetError := "if-let-error"
    static FormIfLetErrorSequential := "if-let-error*"
    static FormIfError := "if-error"
    static FormIfErrorSequential := "if-error*"
    static FormCond := "cond"
    static FormWhen := "when"
    static FormWhenLet := "when-let"
    static FormDo := "do"
    static FormLet := "let"
    static FormLetSequential := "let*"
    static FormFunc := "func"
    static FormDefine := "__define-fn"
    static FormSet := "set"
    static FormAnd := "and"
    static FormNot := "not"
    static OperatorDict := "dict"
    static OperatorGet := "get"

    ; Language markers used by reader and evaluator.
    static MarkerLambdaCall := "@"
    static MarkerZeroArgOperatorCall := "^"
    static MarkerOptionalLookup := "?"
    static MarkerPlaceholder := "$"
    static PathSeparator := "."

    static OpeningParenthesis := "("
    static ClosingParenthesis := ")"
}

