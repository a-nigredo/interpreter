# AutoHotkey v2 Lisp-like interpreter

A small embeddable interpreter implemented in AutoHotkey v2. The main implementation is `Interpreter.ahk`.

This interpreter is intended for reading and processing data supplied through its environment.

```autohotkey
#Requires AutoHotkey v2.0
#Include Interpreter.ahk

lisp := Interpreter()
env := Map("name", "Ada", "count", 3, "enabled", true)

lisp.Eval('(if (and t (> 5 2)) (concat "hello" " world") "no")') ; "hello world"
lisp.Eval('(if $enabled $name "guest")', env) ; "Ada"
lisp.Eval('(+ $count 1)', env) ; 4

lisp.Eval(["+", 1, ["*", 2, 3]]) ; 7, evaluates the array directly
```

## Syntax

- Forms use Lisp syntax with parentheses: `(+ 1 2)`.
- A form's evaluated operator must be a string naming a registered operator; a number or other value in operator position is not callable.
- Source syntax can construct arrays with `array` and maps with `dict`; map literals are still not supported. Use `get`, `length`, `contains?`, `same-array?`, `same-elements?`, `subset?`, or `in?` to read collections.
- Predicate operators use the `?` suffix (`number?`, `array?`, `match?`, `contains?`, `starts-with?`, `ends-with?`, `same-array?`, `same-elements?`, `subset?`, `in?`).
- Each interpreter caches parsed forms for up to 256 distinct source expressions by default. Configure the limit with the constructor argument, such as `Interpreter(64)`; `0` disables caching. Repeated calls reuse parsed syntax but always reevaluate against the current environment.
- Call `lisp.CleanCache()` to clear cached parsed expressions for an interpreter instance; it returns the number of cached entries removed.
- Constructor signature is `Interpreter(cacheSize := 256, initialBindings := unset, customOperators := unset)`. Pass constructor-time custom operators as a `Map` from symbol name to callable callback.
- Strings can use double quotes or backticks as delimiters. Backtick escapes in double-quoted strings support `` `n``, `` `r``, and `` `t``; doubled delimiters represent a literal delimiter inside either string form.
- Atoms include numbers (including decimals and exponents), `t` (true), `nil` (false), strings, and symbols. Only atoms beginning with `$` are symbols; all other unquoted non-numeric atoms are string values. Use `""` for the empty string.
- Numbers, strings, `t`, and `nil` are self-evaluating; `$`-prefixed symbols are looked up in the evaluation environment. Dotted symbols traverse nested maps, object properties, or arrays; array indices in dotted symbols are 1-based, matching AutoHotkey arrays (for example, `$user.name` or `$items.1`).
- `$?name` and `$?user.name` are shorthand for `(or $name nil)` and `(or $user.name nil)`. They return `nil` for lookup errors and falsey values, including `0` and `""`.
- `if`, `if-let`, `when`, `when-let`, `and`, `or`, and `not` use AutoHotkey v2 truthiness: `false`, `0`, and `""` are false; other values are true. `and` and `or` short-circuit and return operand values.
- `if-error` evaluates its first form and returns it when successful; if that form throws, it evaluates and returns the second form.
- Use `$` as a unary placeholder shorthand in a form to produce a one-argument function value. For example, `(+ $ 10)` is equivalent to `(func (x) (+ $x 10))`. Nested access is also supported: `$.foo.bar` is equivalent to `$x.foo.bar` inside the generated unary function. This shorthand can be passed to higher-order operators like `map` and `filter`. Exactly one placeholder is allowed in shorthand forms.
- `Eval(sourceOrExpression, env)` accepts Lisp source text or a nested expression array, plus an optional `Map` or native object environment. In expression arrays, each non-empty array is a form: its first string is the operator and subsequent strings are literal values; nested arrays are nested forms. A one-element string array is parsed as Lisp source, including when nested in another expression array. A `cond` clause may also be provided as a Lisp source string beginning with `(`. Maps and objects can be nested in the environment and passed through to results.
- Booleans follow AutoHotkey's native representation: `false` is numeric `0`, and `true` is numeric `1`. The interpreter does not preserve a type distinction between booleans and those numbers; use `number?` or `integer?` to inspect them.
- Interpreter failures throw `EvaluationError` (defined in `Interpreter.ahk`), which extends AutoHotkey's `Error`. For source-string input, errors with a known location include 1-based `position`, `sourceLine`, and `sourceColumn` properties; the message also includes line and column plus the full source expression, available as `sourceExpression`. The failing parsed expression is exposed as `expr` when available.

## Grammar files

- `Interpreter.sbnf`: Full SBNF with parser shape plus evaluator-recognized form structure and operator families.

## Standalone lexer/parser

- `Parser.ahk` provides a reusable AutoHotkey v2 tokenizer and parser for the same Lisp-like grammar.
- `Parser.Tokenize(source)` returns lexer tokens.
- `Parser.Parse(source)` returns parsed values (`SyntaxForm`, scalars, and `$` symbol objects).

```autohotkey
#Include Parser.ahk

value := Parser.Parse("$?user.name")
; value is equivalent to: (or $user.name nil)
```

## Operators

| Form | Behavior |
| --- | --- |
| `(+ a b ...)` | Adds numbers. |
| `(- a b ...)` | Subtracts numbers; unary `-` negates. |
| `(* a b ...)` | Multiplies numbers. |
| `(/ a b ...)` | Divides numbers. |
| `(% a b)` | Returns the remainder. |
| `(floor number)` | Rounds down to an integer. |
| `(ceil number)` | Rounds up to an integer. |
| `(round number [digits])` | Rounds to the specified decimal places, defaulting to zero; negative digits round to the left of the decimal point. Returns a number. |
| `(abs number)` | Returns the absolute value. |
| `(sqrt number)` | Returns the square root. |
| `(pow base exponent)` | Raises a number to a power. |
| `(min number ...)` | Returns the smallest of one or more numbers. |
| `(max number ...)` | Returns the largest of one or more numbers. |
| `(now)` | Returns the current UTC date and time. |
| `(date-add date amount unit)` | Adds an amount of time (or subtracts a negative amount) and returns a UTC date and time. |
| `(date-diff first second unit)` | Returns `first - second` in whole units, using AutoHotkey's `DateDiff` rounding. |
| `(format-date date [format])` | Formats a UTC date using AutoHotkey's `FormatTime` format; defaults to the current locale's time and long date. |
| `(unix-timestamp date)` | Converts a date with a UTC designator or offset to integer Unix seconds. |
| `(from-unix-timestamp seconds)` | Converts integer Unix seconds to a UTC date and time. |
| `(= a b)` | Compares values for equality. |
| `(!= a b)` | Compares values for inequality. `<>` is an alias. |
| `(== a b)` | Alias for `=`. |
| `(< a b)` | Tests whether `a` is less than `b`. |
| `(<= a b)` | Tests whether `a` is less than or equal to `b`. |
| `(> a b)` | Tests whether `a` is greater than `b`. |
| `(>= a b)` | Tests whether `a` is greater than or equal to `b`. |
| `(number? value)` | Returns true for integer or float values (including AHK booleans, which are integers). |
| `(integer? value)` | Returns true for integer values (including AHK booleans). |
| `(float? value)` | Returns true for float values. |
| `(string? value)` | Returns true for string values, including numeric strings. |
| `(and a b ...)` | Short-circuits and returns operand values. |
| `(or a b ...)` | Short-circuits and returns operand values. A missing variable is treated as absent so a later operand can serve as its fallback. A missing variable with no later operand raises an error. |
| `(not a)` | Performs boolean negation. |
| `(if test then else)` | Conditional expression. Any expression is valid as the test; `nil` and numeric `0` are false. Only the selected branch is evaluated. |
| `(if-let (name value) then else)` | Evaluates `value` once, and if truthy evaluates `then` with `name` bound to that value in a local scope; otherwise evaluates `else`. |
| `(if-error primary fallback)` | Evaluates `primary` and returns it on success; if evaluating `primary` throws, evaluates and returns `fallback`. |
| `(cond (test body ...) ...)` | Evaluates clauses in order and runs the body of the first truthy test. A `t` clause can serve as the fallback; returns `nil` when no clause matches. A test-only matching clause returns the test value. |
| `(when test body ...)` | Evaluates body expressions in order only when the test is true; returns the last result, or `nil` when false or with no body. |
| `(when-let (name value) body ...)` | Evaluates `value` once, and when truthy evaluates body expressions with `name` bound in a local scope. Returns `nil` when the value is falsey or with no body. |
| `(do expression ...)` | Evaluates expressions in order and returns the last result, or `nil` when empty. |
| `(let (name value ...) body ...)` | Evaluates alternating names and values in the outer environment, then evaluates the body in a local scope containing those bindings. Local names shadow outer values; returns `nil` with no body. |
| `(let* (name value ...) body ...)` | Evaluates bindings sequentially, so each value can use earlier bindings; evaluates the body in a local scope. Repeated names shadow earlier bindings. |
| `(func (parameter ...) body ...)` | Creates a lexically scoped function. Call it with `((func (x) (+ $x 1)) 2)` or bind it with `let` and invoke it as `($function 2)`. |
| `(set (name value) ...)` | Evaluates and assigns bindings in order in the current environment. Returns `nil`. |
| `(concat a b ...)` | Concatenates values as strings. |
| `(join separator value ...)` | Joins values as strings using the required string separator. With no values, returns an empty string. |
| `(array value ...)` | Creates an array from the evaluated values. With no values, returns an empty array. |
| `(dict key value ...)` | Creates a map from alternating string keys and evaluated values. With no values, returns an empty map. Later duplicate keys overwrite earlier ones. |
| `(match? text regex)` | Returns true when the regular expression matches the text (`RegExMatch`). |
| `(strip-prefix text prefix)` | Removes a matching prefix; otherwise returns the original string. |
| `(strip-suffix text suffix)` | Removes a matching suffix; otherwise returns the original string. |
| `(length value)` | String length, array length, or map entry count. |
| `(substr text start [length])` | Returns a substring using AutoHotkey's 1-based `SubStr` indexing; negative positions count from the end. |
| `(upper text)` | Converts a string to uppercase. |
| `(lower text)` | Converts a string to lowercase. |
| `(trim text [omit-characters])` | Trims the specified characters from both ends. By default, trims spaces, tabs, carriage returns, and line feeds. |
| `(replace text search replacement)` | Replaces all case-sensitive occurrences of a non-empty search string. |
| `(replace-regex text pattern replacement)` | Replaces all regular-expression matches (`RegExReplace`) using a non-empty pattern. |
| `(starts-with? text prefix)` | Performs a case-sensitive prefix check. An empty prefix matches. |
| `(ends-with? text suffix)` | Performs a case-sensitive suffix check. An empty suffix matches. |
| `(index-of text search)` | Returns the 1-based position of the first case-sensitive match, or `0` when not found. |
| `(get value key-or-path)` | Retrieves an environment or map key, native object property, or 1-based array index. Dot-separated paths traverse nested values. Missing values raise an error. |
| `(contains? array value)` | Tests array membership. Also supports map keys and substring checks. |
| `(same-array? left-array right-array)` | Returns true when both arrays have the same length and the same values at each position (nested arrays are compared recursively). |
| `(same-elements? left-array right-array)` | Returns true when both arrays contain the same elements with the same multiplicities, ignoring top-level order (nested arrays are still compared by position). |
| `(subset? left-array right-array)` | Returns true when every element of the left array appears in the right array at least as many times (duplicate-aware, order-insensitive at the top level). |
| `(in? array value)` | Alias for `contains?`. |
| `(array? value)` | Returns true when the value is an array. |

`replace-regex` follows AutoHotkey `RegExReplace` semantics, including capture-group references in the replacement string:

```lisp
(replace-regex "Ada Lovelace" "^(\w+) (\w+)$" "$2, $1") ; "Lovelace, Ada"
```

There is no `boolean?` predicate because AutoHotkey stores `false`/`true` as the same integer values as `0`/`1`; those values satisfy the corresponding integer and number predicates.

Date operators accept `YYYY-MM-DD` (midnight UTC), `YYYY-MM-DDTHH:mm:ss[.fraction]Z`, or `YYYY-MM-DDTHH:mm:ss[.fraction]±HH:mm`. A fractional part has one or more digits. Numeric offsets are subtracted from the specified time to obtain UTC. Offsets must have hours from `00` through `23` and minutes from `00` through `59`; both `+00:00` and `-00:00` are treated as zero offset. Dates before and after normalization must be in years 1601 through 9999; timestamps without a timezone are not accepted.

`date-add` preserves the input's fractional digits, including trailing zeros, while adding the amount with AutoHotkey's whole-second `DateAdd` precision. Other date results use `YYYY-MM-DDTHH:mm:ssZ`. `date-diff` accounts for fractions and truncates the difference toward zero to whole seconds, minutes, hours, or days (singular or plural). `unix-timestamp` returns integer seconds since 1970-01-01T00:00:00Z, rounding down to the containing second, including before the epoch; `from-unix-timestamp` accepts integer seconds. `format-date` first normalizes the date to UTC, then applies [AutoHotkey FormatTime](https://www.autohotkey.com/docs/v2/lib/FormatTime.htm) patterns and locale rules. `FormatTime` has no fractional-second token, so the fraction is not included in formatted output.

```lisp
(now)                                      ; e.g. "2026-11-27T08:25:25Z"
(unix-timestamp "1970-01-02")             ; 86400
(unix-timestamp "1970-01-01T02:00:00+02:00") ; 0
(from-unix-timestamp -1)                  ; "1969-12-31T23:59:59Z"
(date-add "2024-02-28" 1 days)            ; "2024-02-29T00:00:00Z"
(date-diff "2024-03-01" "2024-02-28" days) ; 2
(date-add "2024-02-29T23:59:59.125Z" 1 seconds) ; "2024-03-01T00:00:00.125Z"
(format-date "2024-02-29T13:04:05.125Z" "yyyy-MM-dd HH:mm:ss") ; "2024-02-29 13:04:05"
```

Pass a `Map` directly as the environment. Nested collections remain ordinary AutoHotkey values:

```autohotkey
env := Map(
    "name", "Ada",
    "count", 0,
    "enabled", false,
    "user", Map("profile", Map("name", "Grace")),
    "items", ["tea", "coffee"]
)
lisp.Eval('(if $enabled "yes" $name)', env)
lisp.Eval("$user.profile.name", env)
lisp.Eval('(get $items 2)', env)
```

Use `array` to construct arrays in source. Both `get` and dotted symbol paths use AutoHotkey's 1-based array indexing:

```lisp
(let (items (array "tea" "coffee"))
  (concat $items.1 " and " (get $items 2)))
```

Use `same-array?` to compare arrays by shape and values:

```lisp
(same-array? (array 1 (array 2 3)) (array 1 (array 2 3))) ; t
```

Use `same-elements?` to compare arrays by content regardless of top-level order:

```lisp
(same-elements? (array 1 2 2 3) (array 3 2 1 2)) ; t
```

Use `set` to assign variables in the current environment:

```autohotkey
context := Map()
lisp.Eval('(set (name "Ada") (greeting (concat "Hello, " $name)))', context)
lisp.Eval('(concat $greeting "!")', context) ; "Hello, Ada!"
```

Bindings are evaluated and assigned sequentially, so each value can reference earlier assignments. A supplied Map or plain object is modified in place; without one, assignments last only for the current evaluation. Existing names are overwritten. Assignments made before an error remain in the environment. `let` and function bodies use local copies, so their assignments do not modify the outer environment. Values can be any AutoHotkey value, including nested maps and arrays.

Use `let` for temporary local bindings and `func` for functions that capture their surrounding values:

```lisp
(let (factor 3
      scale (func (value) (* $value $factor)))
  (scale 7))
```

`let` bindings are written as alternating names and value expressions without a separate pair of parentheses around every binding. Initializers are evaluated in the environment outside the new bindings. Lambda parameters and local bindings are referenced with `$`, just like environment variables.

Use `let*` instead when later initializers depend on earlier bindings:

```lisp
(let* (price 10
       tax (* $price 0.2)
       total (+ $price $tax))
  $total) ; 12
```

Like nested `let` forms, each initializer runs in the scope of the preceding bindings. The first initializer runs in the outer environment; the body and later initializers use local scopes. Repeated names are allowed and shadow earlier bindings.

Use `if-let` and `when-let` for one-time conditional bindings:

```lisp
(if-let (name $?user.name)
  (concat "Hello, " $name)
  "Hello, guest")

(when-let (token $?session.token)
  (set (auth-header (concat "Bearer " $token))))
```

Use `or` to look up an environment variable or nested path and optionally supply a fallback. The fallback is one expression:

```lisp
(or $name "guest")
(or $user.name "guest")
(or $count 0)
```

Without a fallback, a missing variable raises an error. In a larger expression, use `or` as an expression, for example `(concat "Hello, " (or $user.name "guest"))`.

When the fallback is `nil`, use the optional lookup shorthand:

```lisp
$?name              ; (or $name nil)
$?user.profile.name ; (or $user.profile.name nil)
```

Like `or`, this also returns `nil` for falsey values and for lookup errors such as a missing key or an invalid path through a scalar.

## Custom operators

Register custom operators through the constructor:

```autohotkey
#Requires AutoHotkey v2.0
#Include Interpreter.ahk

PairOperator(left, right) {
    return left "|" right
}

AddThreeOperator(a, b, c) {
    return a + b + c
}

; Explicit 3-argument form: cache size, initial bindings, custom operators
lisp := Interpreter(256, "((base 10))", Map(
    "pair", PairOperator,
    "sum3", AddThreeOperator
))

lisp.Eval('(pair 1 (pair 2 3))') ; "1|2|3"
lisp.Eval('(sum3 $base 2 3)')     ; 15
```

If you only need custom operators and no initial bindings, a convenience form is also supported:

```autohotkey
lisp := Interpreter(256, Map("pair", PairOperator))
```

Validation rules:

- Operator symbols must be strings.
- `customOperators` must be a `Map`.
- Symbols cannot reuse builtin operator names (for example `+`, `if`, `concat`).
- Callback values must be callable (function object, closure, or callable object); string callbacks must resolve through `Func(name)`.

Errors raised during custom operator registration or invocation are typed as `OperatorRegistrationError`, `OperatorInvocationError`, or `UnknownOperatorError` (all extend `EvaluationError`).

## Implementation

`Eval` and `CleanCache` are the public methods exposed by an `Interpreter` instance. Its parser, evaluator, cache, and builtin registry are held in closures rather than a separately constructible engine class. Special forms (`if`, `if-let`, `if-error`, `cond`, `when`, `when-let`, `and`, `or`, `not`, `do`, `let`, `let*`, `func`, `set`, and `get`) control evaluation directly; other operators are dispatched through the builtin registry. Interpreter failures use `EvaluationError`, with the failed expression available in its `expr` property when evaluation has begun.

## Editor Evaluation Service

`editor/Editor.html` can evaluate code without implementing evaluation logic in JavaScript by calling a local AutoHotkey-backed HTTP service.

Start the service:

```powershell
powershell -ExecutionPolicy Bypass -File .\Start-EvalServer.ps1
```

Or start the server and open the editor in one command:

```powershell
powershell -ExecutionPolicy Bypass -File .\RunEditor.ps1
```

By default, `RunEditor.ps1` opens the editor in a dedicated local window host (`mshta`) so it can detect close and stop the server it started.

If you prefer the system default browser instead:

```powershell
powershell -ExecutionPolicy Bypass -File .\RunEditor.ps1 -UseDefaultBrowser
```

When `RunEditor.ps1` starts the eval server itself, it stops that server after the editor host process exits.

The editor uses:

- `POST http://127.0.0.1:8765/eval` with JSON body `{ "code": "(+ 1 2)" }`
- `GET http://127.0.0.1:8765/health` for health checks

The backend runs `EvalCli.ahk`, which executes `Interpreter().Eval(...)` and returns JSON results/errors.

In the editor:

- Click `Evaluate`, or press `Ctrl+Enter`.
- Optional: open `Eval Options` and set:
  - `Constructor bindings`: applied when creating the interpreter for each request.
  - `Per-run bindings`: merged with constructor bindings for the current evaluation.

Bindings use interpreter list syntax: `((name value) ...)`.

Response shape:

- success: `{ "ok": true, "type": "Integer", "result": 3 }`
- failure: `{ "ok": false, "message": "...", "position": 12, "line": 1, "column": 12 }`

## Benchmarking

Run `.\measure-expressions.ps1 -Expression '(> 1 1)'` to measure repeated evaluations of the supplied Lisp expression. Use `-Iterations` and `-Rounds` to adjust the workload. AutoHotkey v2 must be installed or provided with `-AutoHotkeyPath`.
