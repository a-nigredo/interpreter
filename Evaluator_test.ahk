#Requires AutoHotkey v2.0
#Include Evaluator.ahk
#Include editor/JsonEscape.ahk

global gResultsPath := A_Args.Length >= 1 ? A_Args[1] : ""

global gEvaluator := Evaluator()

WriteResult(status, caseName, details := "") {
    global gResultsPath
    cleanDetails := StrReplace(StrReplace(details, "`r", " "), "`n", " ")
    line := status "|" caseName "|" cleanDetails
    if (gResultsPath != "")
        FileAppend(line "`n", gResultsPath, "UTF-8-RAW")
    else
        OutputDebug(line)
}

DescribeValue(value) {
    if (value is Array) {
        parts := []
        for item in value
            parts.Push(DescribeValue(item))
        return "[" . StrJoin(parts, ", ") . "]"
    }

    if (value is Map) {
        parts := []
        for key, mapValue in value
            parts.Push(DescribeValue(key) ": " DescribeValue(mapValue))
        return "{" . StrJoin(parts, ", ") . "}"
    }

    if IsObject(value)
        return "<" Type(value) ">"

    if (value is String)
        return '"' value '"'

    return value
}

StrJoin(parts, delimiter) {
    text := ""
    for index, part in parts {
        if (index > 1)
            text .= delimiter
        text .= part
    }
    return text
}

Lines(lines*) {
    text := ""
    for index, line in lines {
        if (index > 1)
            text .= "`n"
        text .= line
    }
    return text
}

ValuesEqual(actual, expected) {
    if (actual is Array) || (expected is Array) {
        if !((actual is Array) && (expected is Array))
            return false
        if (actual.Length != expected.Length)
            return false
        loop actual.Length {
            if !ValuesEqual(actual[A_Index], expected[A_Index])
                return false
        }
        return true
    }

    if (actual is Map) || (expected is Map) {
        if !((actual is Map) && (expected is Map))
            return false
        if (actual.Count != expected.Count)
            return false
        for key, expectedValue in expected {
            if !actual.Has(key)
                return false
            if !ValuesEqual(actual[key], expectedValue)
                return false
        }
        return true
    }

    if IsObject(actual) || IsObject(expected)
        return actual == expected

    if (actual is Number) && (expected is Number)
        return actual = expected

    if (actual is String) && (expected is String)
        return actual == expected

    return actual == expected
}

AssertEval(caseName, source, expected, env := unset) {
    global gEvaluator
    try {
        actual := IsSet(env) ? gEvaluator.Eval(source, env) : gEvaluator.Eval(source)
        if ValuesEqual(actual, expected) {
            WriteResult("PASS", caseName, "")
        } else {
            WriteResult("FAIL", caseName, "Expected " DescribeValue(expected) ", got " DescribeValue(actual))
        }
    } catch as err {
        WriteResult("FAIL", caseName, "Unexpected error: " err.Message)
    }
}

AssertThrows(caseName, source, expectedMessagePart := "", env := unset) {
    global gEvaluator
    try {
        if IsSet(env)
            gEvaluator.Eval(source, env)
        else
            gEvaluator.Eval(source)
        WriteResult("FAIL", caseName, "Expected an error, but evaluation succeeded")
    } catch as err {
        if (expectedMessagePart != "" && !InStr(err.Message, expectedMessagePart))
            WriteResult("FAIL", caseName, "Error message mismatch: " err.Message)
        else
            WriteResult("PASS", caseName, "")
    }
}

AssertActionThrows(caseName, action, expectedMessagePart := "") {
    try {
        action.Call()
        WriteResult("FAIL", caseName, "Expected an error, but action succeeded")
    } catch as err {
        if (expectedMessagePart != "" && !InStr(err.Message, expectedMessagePart))
            WriteResult("FAIL", caseName, "Error message mismatch: " err.Message)
        else
            WriteResult("PASS", caseName, "")
    }
}

AssertConstructorEval(caseName, initialBindings, source, expected, customOperators := unset) {
    try {
        if IsSet(customOperators)
            engine := Evaluator(256, initialBindings, customOperators)
        else
            engine := Evaluator(256, initialBindings)
        actual := engine.Eval(source)
        if ValuesEqual(actual, expected)
            WriteResult("PASS", caseName, "")
        else
            WriteResult("FAIL", caseName, "Expected " DescribeValue(expected) ", got " DescribeValue(actual))
    } catch as err {
        WriteResult("FAIL", caseName, "Unexpected error: " err.Message)
    }
}

AssertReadDiagnostic(caseName, source, expectedDetail, position, line, column, viaEvaluator := false) {
    global gEvaluator
    try {
        if viaEvaluator
            gEvaluator.Eval(source)
        else
            Reader.Read(source)
        WriteResult("FAIL", caseName, "Expected a parse error")
    } catch as err {
        if (viaEvaluator && !(err is EvaluationError)) || (!viaEvaluator && !(err is ReadError))
            WriteResult("FAIL", caseName, "Unexpected error type: " Type(err))
        else if !err.HasOwnProp("position") || !err.HasOwnProp("sourceLine") || !err.HasOwnProp("sourceColumn")
            WriteResult("FAIL", caseName, "Error has no source coordinates: " err.Message)
        else if (err.position != position || err.sourceLine != line || err.sourceColumn != column)
            WriteResult("FAIL", caseName, "Expected " line ":" column " at " position ", got " err.sourceLine ":" err.sourceColumn " at " err.position)
        else if !err.HasOwnProp("sourceExpression") || !(err.sourceExpression == source)
            WriteResult("FAIL", caseName, "Error did not preserve the original source")
        else if !InStr(err.Message, expectedDetail)
            WriteResult("FAIL", caseName, "Missing diagnostic detail: " err.Message)
        else if (StrSplit(err.Message, "Expression:").Length != 2)
            WriteResult("FAIL", caseName, "Expected one source expression in error: " err.Message)
        else if (viaEvaluator && (!err.HasOwnProp("cause") || !(err.cause is ReadError)))
            WriteResult("FAIL", caseName, "Evaluator did not preserve the reader error cause")
        else
            WriteResult("PASS", caseName, "")
    }
}

AssertJsonEscape(caseName, text, expected) {
    actual := JsonEscape(text)
    if (actual == expected)
        WriteResult("PASS", caseName, "")
    else
        WriteResult("FAIL", caseName, "Expected " DescribeValue(expected) ", got " DescribeValue(actual))
}

AssertEval("prefix symbol arithmetic", "+ 1 2 3", 6)

AssertEval("multiline builtin call arguments", Lines(
    "+",
    "  1",
    "  2",
    "  3"
), 6)

AssertEval("multiline named fn call arguments", Lines(
    "fn add-multiline x y + x y",
    "add-multiline",
    "  + 1 2",
    "  + 3 4"
), 10)

AssertEval("multiline call supports cond as one argument", Lines(
    "concat",
    "  ``grade: ``",
    "  cond",
    "    > 80 90 => ``A``",
    "    t => ``B``"
), "grade: B")

AssertEval("top-level program wraps in do", Lines(
    "+ 1 2",
    "+ 3 4"
), 7)

AssertEval("fn declaration defines callable", Lines(
    "fn add x y + x y",
    "add 3 4"
), 7)
AssertThrows("@ cannot invoke named fn operator", Lines(
    "fn sum-op x y + x y",
    "@sum-op 3 4"
), "Variable is not present: sum-op")
AssertThrows("fn declaration cannot override builtin name", "fn concat x y + x y", "Operator already exists as built-in")
AssertEval("fn redeclaration overrides previous definition", Lines(
    "fn add-conflict x y + x y",
    "fn add-conflict a b - a b",
    "add-conflict 3 2"
), 1)
AssertEval("fn declaration in separate eval creates callable", "fn add-separate x y + x y", false)
AssertEval("fn redeclaration in separate eval updates callable", "fn add-separate a b - a b", false)
AssertEval("fn redefinition across eval calls is active", "add-separate 9 4", 5)
AssertThrows("set lambda cannot override builtin name", "set concat = fn x y => + x y", "Cannot override built-in operator name")
AssertEval("@ marker calls zero-arg lambda", Lines(
    "set make-now = fn => concat `"v`" `"1`"",
    "@make-now"
), "v1")
AssertEval("@ marker passes arguments to lambda", Lines(
    "set add = fn x y => + x y",
    "@add 3 4"
), 7)
AssertThrows("lambda variable call requires @ marker", Lines(
    "set add-direct = fn x y => + x y",
    "add-direct 3 4"
), "Lambda values must be invoked with @")
AssertEval("^ marker calls zero-arg named operator", Lines(
    "fn now-op",
    "  `"1970-01-02T00:00:00Z`"",
    "unix-timestamp ^now-op"
), 86400)
AssertThrows("@ marker rejects non-lambda target", Lines(
    "set value = 42",
    "@value"
), "@ call target must resolve to a func value")
AssertThrows("@ marker rejects non-lambda target before evaluating args", Lines(
    "set value = 42",
    "@value missing-arg"
), "@ call target must resolve to a func value")
AssertThrows("^ marker rejects unknown operator target", "^missing-op", "^ call target must resolve to an operator name")
AssertThrows("^ marker rejects arguments", Lines(
    "fn now-op-args",
    "  `"1970-01-02T00:00:00Z`"",
    "^now-op-args 1"
), "^ call marker only supports zero-argument operator invocation")
AssertThrows("^ marker validates zero-arg form before resolving target", "^missing-op 1", "^ call marker only supports zero-argument operator invocation")

envForArrayCall := Map()
AssertEval("fn declaration registers operator", "fn add-array x y + x y", false, envForArrayCall)
AssertEval("expression array invokes named fn operator", ["add-array", 3, 4], 7, envForArrayCall)
AssertThrows("expression array @ cannot invoke named fn operator", ["@add-array", 3, 4], "Variable is not present: add-array", envForArrayCall)
AssertEval("expression array still dispatches builtin operators", ["+", 1, 2], 3)

AssertConstructorEval("constructor initial bindings supports set bootstrap", "set base = 10, step = 2", "+ base step", 12)
AssertConstructorEval("constructor initial bindings supports fn declaration", Lines(
    "fn add x y + x y",
    "set base = 4"
), "add base 3", 7)
AssertConstructorEval("constructor fn available to expression arrays", "fn add x y + x y", ["add", 2, 5], 7)

AssertEval("let inline bindings", Lines(
    "let x = 2, y = 5",
    "  + x y"
), 7)

AssertEval("let block bindings", Lines(
    "let",
    "  x = 10",
    "  y = 5",
    "- x y"
), 5)

AssertEval("let* sequential bindings", Lines(
    "let* x = 2, y = + x 3",
    "  * y 2"
), 10)

AssertEval("if evaluates else branch", Lines(
    "if > 3 5",
    "  `"yes`"",
    "`"no`""
), "no")

AssertEval("if evaluates only the selected branch", "if t `"then`" missing-variable", "then")

AssertEval("if condition supports and form in block syntax", Lines(
    "let foo = ``bar``",
    "  if and foo ``bar``",
    "    ``baz``",
    "    ``bar``"
), "baz")

AssertEval("and special form parses and short-circuits", "and t 1 `"ok`"", "ok")
AssertEval("or special form parses and short-circuits", "or nil `"fallback`"", "fallback")
AssertEval("not special form parses", "not nil", true)

AssertEval("if indented branches selects then", Lines(
    "if t",
    "  ``bar``",
    "  ``f``"
), "bar")

AssertEval("if indented branches selects else", Lines(
    "if nil",
    "  ``bar``",
    "  ``f``"
), "f")

AssertThrows("if requires false branch", Lines(
    "if t",
    "  ``bar``"
), "if requires both a true and false branch")

AssertEval("do behaves like progn", Lines(
    "do",
    "  set do-value = 2",
    "  + do-value 3"
), 5)

AssertEval("empty do behaves like empty progn", "do", false)

AssertEval("inline if resolves symbol reference", "if t foo ``bar``", "ada", Map("foo", "ada"))

AssertEval("special form dispatch ignores value binding of if", "if t 1 2", 1, Map("if", 42))
AssertEval("special form dispatch ignores value binding of let", Lines(
    "let value = 2",
    "  + value 3"
), 5, Map("let", 99))

AssertEval("set string binding resolves symbol reference", Lines(
    "set foo = ``ada``",
    "if t foo ``bar``"
), "ada")

AssertEval("set block bindings", Lines(
    "do",
    "  set",
    "    first = 2",
    "    second = + first 3",
    "  * second 2"
), 10)

AssertEval("set block at root composes with following expression", Lines(
    "set",
    "  base = 10",
    "  offset = + base 5",
    "+ offset 2"
), 17)

envForSetBlock := Map()
AssertEval("set block updates provided environment", Lines(
    "set",
    "  name = ``Ada``",
    "  greeting = concat ``Hello, `` name"
), false, envForSetBlock)
AssertEval("set block values are available in same environment", "concat greeting ``!``", "Hello, Ada!", envForSetBlock)

AssertThrows("set block requires indentation", Lines(
    "set",
    "+ 1 2"
), "Expected an indented binding block")

AssertThrows("set block requires binding syntax", Lines(
    "set",
    "  broken"
), "Expected '=' in binding")

AssertEval("when truthy returns last", Lines(
    "when t",
    "  + 1 1",
    "  + 2 3"
), 5)

AssertEval("when false returns nil", "when nil + 1 1", false)

AssertEval("cond chooses first truthy clause", Lines(
    "cond",
    "  > 1 2 => `"bad`"",
    "  = 2 2 => `"ok`"",
    "  t => `"fallback`""
), "ok")

AssertEval("if-let success", Lines(
    "if-let value = 12",
    "  + value 1",
    "0"
), 13)

AssertEval("if-let failure branch", Lines(
    "if-let value = nil",
    "  + value 1",
    "0"
), 0)

AssertThrows("if-let accepts one binding", "if-let a = 1, b = 2 + a b", "Expected expression")
AssertEval("if-let binding placeholder lambda does not change outer fn arity", Lines(
    "fn foo env",
    "  if-let pred = == env $",
    "    cond",
    "      @pred ``qa`` => ``q``",
    "      t => ``t``",
    "  ``t``",
    "foo ``qa``"
), "q")

AssertEval("when-let success", Lines(
    "when-let value = 4",
    "  + value 6"
), 10)

AssertEval("when-let false returns nil", Lines(
    "when-let value = nil",
    "  + value 6"
), false)

AssertThrows("when-let accepts one binding", "when-let a = 1, b = 2 + a b", "Expected expression")
AssertEval("when-let binding placeholder lambda does not change outer fn arity", Lines(
    "fn foo env",
    "  when-let pred = == env $",
    "    cond",
    "      @pred ``qa`` => ``q``",
    "      t => ``t``",
    "foo ``qa``"
), "q")

AssertEval("if-let* sequential binding", Lines(
    "if-let* a = 2, b = + a 3",
    "  * b 2"
), 10)
AssertEval("if-let* multiple placeholder bindings stay local", Lines(
    "fn foo env",
    "  if-let* a = == env $, b = != env $",
    "    if and (@a ``qa``) (@b ``zz``)",
    "      ``q``",
    "    ``t``",
    "foo ``qa``"
), "q")

AssertEval("if-let-error success", Lines(
    "if-let-error value = + 10 5",
    "  + value 1",
    "0"
), 16)

AssertEval("if-let-error catches binding error and returns else", Lines(
    "if-let-error value = get 1 1",
    "  + value 1",
    "0"
), 0)
AssertEval("if-let-error binding placeholder lambda does not change outer fn arity", Lines(
    "fn foo env",
    "  if-let-error pred = == env $",
    "    cond",
    "      @pred ``qa`` => ``q``",
    "      t => ``t``",
    "  ``t``",
    "foo ``qa``"
), "q")

AssertEval("if-let-error* sequentially catches and returns nil", Lines(
    "if-let-error* a = get 1 1, b = + 2 3",
    "  + b 4"
), false)

AssertEval("if-error fallback", Lines(
    "if-error ignored = get 1 1",
    "  `"fallback`""
), "fallback")

AssertEval("if-error returns success value", Lines(
    "if-error ignored = + 1 2",
    "  `"fallback`""
), 3)

AssertEval("if-error* tries next expression", Lines(
    "if-error* first = get 1 1, second = + 10 5",
    "  `"fallback`""
), 15)

envForCollections := Map("items", [1, 2, 3])
AssertEval("map with lambda arrow", "map items fn x => * x 2", [2, 4, 6], envForCollections)
AssertEval("map with lambda block", Lines(
    "map items fn x",
    "  + x 1"
), [2, 3, 4], envForCollections)
AssertEval("placeholder shorthand uses first function argument", "filter items > $ 1", [2, 3], envForCollections)
AssertEval("placeholder shorthand supports fixed left operand", "map items > 10 $", [true, true, true], envForCollections)
AssertEval("let-bound fn body placeholder adds another argument", Lines(
    "let scale = fn x => * x $",
    "  @scale 10 2"
), 20)
AssertEval("let binding placeholder lambda does not change outer fn arity", Lines(
    "fn foo env",
    "  let l = == env $",
    "    cond",
    "      @l ``qa`` => ``q``",
    "      t => ``t``",
    "foo ``qa``"
), "q")
AssertEval("let multiple placeholder bindings stay local", Lines(
    "fn foo env",
    "  let eq-env = == env $, neq-env = != env $",
    "    if and (@eq-env ``qa``) (@neq-env ``zz``)",
    "      ``q``",
    "    ``t``",
    "foo ``qa``"
), "q")
AssertEval("let* multiple placeholder bindings stay local", Lines(
    "fn foo env",
    "  let* eq-env = == env $, eq-qa = == ``qa`` $",
    "    if and (@eq-env ``qa``) (@eq-qa env)",
    "      ``q``",
    "    ``t``",
    "foo ``qa``"
), "q")
AssertEval("set binding placeholder lambda does not change outer fn arity", Lines(
    "fn foo env",
    "  set pred = == env $",
    "  cond",
    "    @pred ``qa`` => ``q``",
    "    t => ``t``",
    "foo ``qa``"
), "q")
AssertEval("named fn body placeholder adds another argument", Lines(
    "fn scale-op x * x $",
    "scale-op 6 7"
), 42)
AssertEval("reduce with lambda arrow", "reduce items fn acc x => + acc x 0", 6, envForCollections)

; Numeric builtins
AssertEval("subtract binary", "- 10 3", 7)
AssertEval("subtract unary", "- 7", -7)
AssertEval("multiply", "* 3 4", 12)
AssertEval("divide", "/ 12 3", 4)
AssertEval("modulo", "% 10 3", 1)
AssertEval("floor", "floor 3.9", 3)
AssertEval("ceil", "ceil 3.1", 4)
AssertEval("round default digits", "round 3.6", 4)
AssertEval("round explicit digits", "round 3.14159 2", 3.14)
AssertEval("abs", "abs -9", 9)
AssertEval("sqrt", "sqrt 81", 9)
AssertEval("pow", "pow 2 5", 32)
AssertEval("min", "min 5 2 8", 2)
AssertEval("max", "max 5 2 8", 8)
AssertEval("min single argument", "min 7", 7)
AssertEval("max single argument", "max 7", 7)
AssertThrows("add requires numeric arguments", "+ 1 `"x`"", "+ expects argument 2 to be a number")

; Date/time builtins
AssertEval("date-add days", "date-add `"2024-02-28`" 1 `"days`"", "2024-02-29T00:00:00Z")
AssertEval("date-diff days", "date-diff `"2024-03-01`" `"2024-02-28`" `"days`"", 2)
AssertEval("unix-timestamp", "unix-timestamp `"1970-01-02`"", 86400)
AssertEval("unix-timestamp honors positive UTC offset", "unix-timestamp `"1970-01-01T01:00:00+01:00`"", 0)
AssertEval("from-unix-timestamp", "from-unix-timestamp 0", "1970-01-01T00:00:00Z")
AssertEval("format-date", "format-date `"2024-02-29T13:04:05Z`" `"yyyy-MM-dd`"", "2024-02-29")
AssertThrows("utc offset crossing below year 1601 is rejected", "unix-timestamp `"1601-01-01T00:00:00+23:59`"", "UTC date result is out of range")
AssertThrows("date-add requires numeric amount", "date-add `"2024-01-01`" `"x`" `"days`"", "date-add expects amount to be a number")
AssertThrows("now without marker remains variable lookup", "now", "Variable is not present: now")
AssertThrows("empty lambda marker is invalid", "@", "Invalid lambda call marker")
AssertThrows("empty zero-arg operator marker is invalid", "^", "Invalid zero-argument operator call marker")

; Comparison and equality builtins
AssertEval("equal", "= 5 5", true)
AssertEval("equal alias", "== 5 5", true)
AssertEval("not equal", "!= 5 4", true)
AssertEval("not equal alias", "<> 5 4", true)
AssertEval("less than", "< 2 3", true)
AssertEval("less or equal", "<= 3 3", true)
AssertEval("greater than", "> 5 2", true)
AssertEval("greater or equal", ">= 5 5", true)

; String/text builtins
AssertEval("concat", "concat `"hel`" `"lo`"", "hello")
AssertEval("join", "join `"-`" `"a`" `"b`" `"c`"", "a-b-c")
AssertEval("split", "split `"a,b,c`" `",`"", ["a", "b", "c"])
AssertEval("match predicate", "match? `"Ada Lovelace`" `"^Ada`"", true)
AssertEval("substr", "substr `"abcdef`" 2 3", "bcd")
AssertEval("upper", "upper `"Ada`"", "ADA")
AssertEval("lower", "lower `"Ada`"", "ada")
AssertEval("trim", "trim `"  x  `"", "x")
AssertEval("replace", "replace `"hello world`" `"world`" `"ahk`"", "hello ahk")
AssertEval("replace-regex", "replace-regex `"a1b2`" `"1`" `"x`"", "axb2")
AssertEval("starts-with", "starts-with? `"abcdef`" `"abc`"", true)
AssertEval("ends-with", "ends-with? `"abcdef`" `"def`"", true)
AssertEval("index-of", "index-of `"abcdefabc`" `"abc`"", 1)
AssertEval("last-index-of", "last-index-of `"abcdefabc`" `"abc`"", 7)
AssertEval("strip-prefix", "strip-prefix `"prefix-value`" `"prefix-`"", "value")
AssertEval("strip-suffix", "strip-suffix `"value-suffix`" `"-suffix`"", "value")
AssertEval("last string", "last `"abc`"", "c")
AssertEval("ends-with suffix longer than text", "ends-with? `"ab`" `"abcdef`"", false)
AssertEval("strip-suffix longer than text", "strip-suffix `"ab`" `"abcdef`"", "ab")
AssertThrows("strip-prefix requires string text", "strip-prefix 123 `"1`"", "strip-prefix expects text to be a string")
AssertThrows("strip-suffix requires string text", "strip-suffix 123 `"1`"", "strip-suffix expects text to be a string")
AssertEval("strip-prefix is case-sensitive", "strip-prefix `"Prefix-value`" `"prefix-`"", "Prefix-value")
AssertEval("strip-suffix is case-sensitive", "strip-suffix `"value-Suffix`" `"-suffix`"", "value-Suffix")
AssertEval("strip-prefix empty prefix", "strip-prefix `"value`" `"`"", "value")
AssertEval("strip-suffix empty suffix", "strip-suffix `"value`" `"`"", "value")

; Collection and path builtins
AssertEval("array constructor", "array 1 2 3", [1, 2, 3])
AssertEval("dict constructor", "dict `"name`" `"Ada`" `"age`" 36", Map("name", "Ada", "age", 36))
envArrayOps := Map("nums", [9, 8, 7], "dups", [1, 2, 1, 3, 2, 3], "left", [1, [2, 3]], "right", [1, [2, 3]], "bagA", [1, 2, 2, 3], "bagB", [3, 2, 1, 2], "subsetA", [2, 2], "subsetB", [1, 2, 2, 3])
AssertEval("first array", "first nums", 9, envArrayOps)
AssertEval("last array", "last nums", 7, envArrayOps)
AssertEval("length string", "length `"abcd`"", 4)
AssertEval("length array", "length nums", 3, envArrayOps)
AssertEval("contains array", "contains? nums 8", true, envArrayOps)
AssertEval("contains string", "contains? `"abcd`" `"bc`"", true)
envMapOps := Map("person", Map("name", "Ada", "age", 36))
AssertEval("contains map key", "contains? person `"age`"", true, envMapOps)
AssertEval("same-array", "same-array? left right", true, envArrayOps)
AssertEval("same-elements", "same-elements? bagA bagB", true, envArrayOps)
AssertEval("subset", "subset? subsetA subsetB", true, envArrayOps)
AssertEval("in alias", "in? nums 8", true, envArrayOps)

envForGet := Map("user", Map("profile", Map("name", "Ada")), "items", ["tea", "coffee"])
AssertEval("get map path", "get user `"profile.name`"", "Ada", envForGet)
AssertEval("get array index", "get items 2", "coffee", envForGet)
AssertEval("nested symbol path lookup", "user.profile.name", "Ada", envForGet)
AssertEval("nested symbol array index lookup", "items.2", "coffee", envForGet)
AssertEval("optional nested symbol path missing returns nil", "?user.profile.nickname", false, envForGet)
AssertEval("optional path shorthand existing returns value", "?user.profile.name", "Ada", envForGet)
AssertThrows("optional path with trailing dot is rejected", "?user.", "Symbol path cannot end with")
AssertThrows("optional nested path with trailing dot is rejected", "?user.profile.", "Symbol path cannot end with")
AssertThrows("bare optional marker is invalid", "?", "Invalid optional lookup marker")
AssertThrows("legacy optional marker with $ is invalid", "$?user.profile.nickname", "Optional lookup shorthand uses ?path without $")
AssertThrows("legacy symbol marker with $ is invalid", "$user.profile.name", "Symbol references no longer use $")

; Higher-order builtins
AssertEval("filter", "filter items fn x => > x 1", [2, 3], envForCollections)
AssertEval("distinct", "distinct dups", [1, 2, 3], envArrayOps)

envForHigherOrder := Map("items", [10, 20, 30, 40], "nums", [1, 2, 3], "empty", [])
AssertEval("map with index callback", "map items fn value index => + value index", [11, 22, 33, 44], envForHigherOrder)
AssertEval("filter with index callback", "filter items fn value index => > index 2", [30, 40], envForHigherOrder)
AssertEval("reduce without initial", "reduce nums fn acc x => + acc x", 6, envForHigherOrder)
AssertEval("reduce with 3-arg callback", "reduce nums fn acc x i => concat acc i `"`"", "123", envForHigherOrder)
AssertEval("distinct empty array", "distinct empty", [], envForHigherOrder)

AssertThrows("reduce empty array without initial", "reduce empty fn acc x => + acc x", "expects a non-empty array", envForHigherOrder)
AssertThrows("map callback arity error", "map nums fn a b c => a", "callback must accept 1 or 2 parameters", envForHigherOrder)
AssertThrows("filter callback arity error", "filter nums fn a b c => a", "callback must accept 1 or 2 parameters", envForHigherOrder)
AssertThrows("reduce callback arity error", "reduce nums fn only => only 0", "callback must accept 2 or 3 parameters", envForHigherOrder)
AssertThrows("map non-lambda callback", "map nums 5", "expects mapper to be a func value", envForHigherOrder)
AssertThrows("filter non-lambda callback", "filter nums 5", "expects predicate to be a func value", envForHigherOrder)
AssertThrows("reduce non-lambda callback", "reduce nums 5 0", "expects reducer to be a func value", envForHigherOrder)
AssertThrows("distinct non-array argument", "distinct 5", "expects array to be an array")

; Placeholder parameters must not capture user names, including path roots.
envPlaceholderNames := Map("__arg", 100, "__arg1", 100, "items", [1], "__arg2", Map("value", 10))
AssertEval("shorthand placeholder avoids captured name", "map items (+ __arg $)", [101], envPlaceholderNames)
AssertEval("explicit placeholder avoids captured name", "map items fn x => + __arg1 $", [101], envPlaceholderNames)
AssertEval("shorthand placeholder avoids path root", "map items (+ __arg2.value $)", [11], envPlaceholderNames)
AssertThrows("shorthand placeholder does not create missing variable", "map items (+ __arg $)", "Variable is not present: __arg", Map("items", [1]))
AssertThrows("explicit placeholder does not create missing variable", "map items fn x => + __arg1 $", "Variable is not present: __arg1", Map("items", [1]))

; Lookup fallbacks must not hide operator or lambda failures.
AssertEval("or still falls back for missing path", "or missing.path 42", 42)
AssertThrows("or propagates zero-argument operator error", "or ^sqrt 42", "sqrt expects 1 argument")
AssertThrows("or propagates unknown operator error", "or ^missing-op 42", "call target must resolve to an operator name")
AssertThrows("or propagates zero-argument lambda error", Lines(
    "set broken = fn => / 1 0",
    "or @broken 42"
), "Division by zero")

AssertThrows("map validates callback on empty array", "map empty fn a b c => a", "callback must accept 1 or 2 parameters", envForHigherOrder)
AssertThrows("filter validates callback on empty array", "filter empty fn a b c => a", "callback must accept 1 or 2 parameters", envForHigherOrder)
AssertThrows("reduce validates callback on singleton", "reduce items fn a => a", "callback must accept 2 or 3 parameters", Map("items", [1]))
AssertThrows("reduce validates callback on empty with initial", "reduce empty (fn a => a) 42", "callback must accept 2 or 3 parameters", envForHigherOrder)
AssertEval("reduce empty with valid callback and initial", "reduce empty (fn a b => a) 42", 42, envForHigherOrder)

; Fast integer collection paths retain ordering and multiplicity; other types
; continue to use the original equality and recursive-array behavior.
envFastCollections := Map("left", [0, -2, 1, 1], "right", [1, 0, 1, -2],
    "tooMany", [1, 1, 1], "mixed", [1, 1.0, ""], "strings", ["A", "a", "B"],
    "nestedLeft", [[1, 2], [3]], "nestedRight", [[3], [1, 2]],
    "nestedDifferent", [[2, 1], [3]])
AssertEval("distinct integer order and duplicates", "distinct left", [0, -2, 1], envFastCollections)
AssertEval("same-elements integer multiplicity", "same-elements? left right", true, envFastCollections)
AssertEval("subset integer missing multiplicity", "subset? tooMany right", false, envFastCollections)
AssertEval("distinct mixed numbers keeps value equality", "distinct mixed", [1, ""], envFastCollections)
AssertEval("distinct strings keeps case-insensitive equality", "distinct strings", ["A", "B"], envFastCollections)
AssertEval("same-elements compares nested arrays positionally", "same-elements? nestedLeft nestedRight", true, envFastCollections)
AssertEval("same-elements rejects reordered nested values", "same-elements? nestedLeft nestedDifferent", false, envFastCollections)
AssertEval("subset handles nested arrays", "subset? nestedLeft nestedRight", true, envFastCollections)

AssertEval("let-star closure retains earlier binding", Lines(
    "let* x = 1, saved = fn => x, x = 2",
    "  array (@saved) x"
), [1, 2])
AssertEval("let-star nested closure retains intermediate binding", Lines(
    "let* x = 1, first = fn => x, x = 2, second = fn => x, x = 3",
    "  array (@first) (@second) x"
), [1, 2, 3])

; Type predicates
AssertEval("number predicate", "number? 3.5", true)
AssertEval("integer predicate", "integer? 3", true)
AssertEval("float predicate", "float? 3.5", true)
AssertEval("string predicate", "string? `"text`"", true)
AssertEval("array predicate", "array? nums", true, envArrayOps)

AssertEval("parenthesized operator subexpression", "- (+ 10 5) 3", 12)
AssertEval("parenthesized named subexpression", "- (get items 2) 1", 19, envForHigherOrder)
AssertThrows("empty parenthesized expression is rejected", "()", "Parenthesized expression cannot be empty")
AssertThrows("unclosed parenthesized expression is rejected", "(+ 1 2", "Expected ')' to close parenthesized expression")
AssertThrows("square delimiters remain rejected", "[+ 1 2]", "Legacy delimiter syntax is not supported")
AssertEval("variadic parameter collects remaining arguments", Lines(
    "map items fn first rest ... => length rest"
), [1, 1, 1], envForCollections)
AssertEval("named variadic declaration", Lines(
    "fn count-items first rest ...",
    "  length rest",
    "count-items 10 20 30 40"
), 3)
semicolon := Chr(59)
AssertEval("semicolon line comment is ignored", Lines(
    semicolon " full line comment",
    "+ 1 2"
), 3)
AssertEval("semicolon inline comment is ignored", Lines(
    "+ 1 2 " semicolon " trailing comment"
), 3)
AssertEval("block comment is ignored", Lines(
    "#| block comment |#",
    "+ 2 3"
), 5)
AssertEval("nested block comments are ignored", Lines(
    "#| outer #| inner |# outer |#",
    "+ 3 4"
), 7)
AssertEval("comment markers inside strings are literal text", "concat ``value " semicolon " #|not comment|#`` ``!``", "value " semicolon " #|not comment|#!")
AssertThrows("unterminated block comment is rejected", "#| never closes", "Unterminated block comment")
AssertThrows("tabs in indentation are rejected", "let`n`tvalue = 1`n+ value 1", "Tabs are not supported for indentation")

readerTokens := Reader.Lex("1")
readerInvalidState := {tokens: readerTokens, index: readerTokens.Length + 1, source: "1"}
AssertActionThrows("reader current out-of-bounds is explicit", () => Reader._Current(readerInvalidState), "Parser token index out of bounds")
AssertActionThrows("reader peek out-of-bounds is explicit", () => Reader._Peek(readerInvalidState, 0), "Parser token index out of bounds")

; Parse errors include the actual token and accurate, original source locations.
AssertReadDiagnostic("reader empty input diagnostic", "", "expected an expression", 1, 1, 1)
AssertReadDiagnostic("evaluator empty input diagnostic", "", "expected an expression", 1, 1, 1, true)
AssertReadDiagnostic("reader missing binding value at eof", "set x =", "Expected expression; found end of input", 8, 1, 8)
AssertReadDiagnostic("evaluator missing binding value at eof", "set x =", "Expected expression; found end of input", 8, 1, 8, true)
AssertReadDiagnostic("reader missing binding value at comma", "set x = , 1", "Expected expression; found ','", 9, 1, 9)
AssertReadDiagnostic("reader unexpected closing parenthesis", ")", "Expected expression; found ')'", 1, 1, 1)
AssertReadDiagnostic("reader missing closing parenthesis", "(+ 1 2", "Expected ')' to close parenthesized expression; found end of input", 7, 1, 7)
AssertReadDiagnostic("reader wrong binding operator", "let x + 1", "Expected '=' in binding; found '+'", 7, 1, 7)
AssertReadDiagnostic("reader missing binding operator", "let x 1", "Expected '=' in binding; found '1'", 7, 1, 7)
AssertReadDiagnostic("reader empty grouped expression", "()", "Parenthesized expression cannot be empty", 2, 1, 2)
AssertReadDiagnostic("reader reports invalid call target", "@bad.name", "Invalid lambda call target: 'bad.name'", 1, 1, 1)
AssertReadDiagnostic("reader reports invalid path", "?user.", "Symbol path cannot end with '.': 'user.'", 1, 1, 1)
invalidEscape := Chr(34) "bad" Chr(96) "q" Chr(34)
AssertReadDiagnostic("reader reports invalid string escape", invalidEscape, "Invalid escape sequence in string literal: '``q'", 5, 1, 5)
AssertReadDiagnostic("reader reports unterminated string", Chr(34) "bad", "Unterminated string literal; expected closing", 1, 1, 1)
commentedInvalidSource := "; keep this comment`r`n[+ 1 2]"
AssertReadDiagnostic("reader preserves original source on lexer error", commentedInvalidSource, "Legacy delimiter syntax is not supported: '['", InStr(commentedInvalidSource, "["), 2, 1)
AssertReadDiagnostic("evaluator preserves original source on lexer error", commentedInvalidSource, "Legacy delimiter syntax is not supported: '['", InStr(commentedInvalidSource, "["), 2, 1, true)
invalidIndent := "let x = 1`n  + x 2`n + x 3"
AssertReadDiagnostic("reader reports valid indentation levels", invalidIndent, "found 1 spaces, expected one of: 0, 2", InStr(invalidIndent, " + x 3"), 3, 1)

AssertJsonEscape("json escapes quote", 'a"b', "a" Chr(92) '"b')
AssertJsonEscape("json escapes backslash", "a" Chr(92) "b", "a" Chr(92) Chr(92) "b")
AssertJsonEscape("json escapes line breaks and tabs", "a`n`r`tb", "a" Chr(92) "u000A" Chr(92) "u000D" Chr(92) "u0009b")
AssertJsonEscape("json escapes other control characters", "a" Chr(1) Chr(31) "b", "a" Chr(92) "u0001" Chr(92) "u001Fb")
AssertJsonEscape("json preserves unicode", "café ☕", "café ☕")



