# AutoHotkey v2 prefix interpreter

A small embeddable evaluator implemented in AutoHotkey v2. The main implementation is `Evaluator.ahk`.

This evaluator is intended for reading and processing data supplied through its environment.

```autohotkey
#Requires AutoHotkey v2.0
#Include Evaluator.ahk

evaluator := Evaluator()
env := Map("name", "Ada", "count", 3)

evaluator.Eval("+ count 1", env) ; 4
evaluator.Eval("if > count 2 `"yes`" `"no`"", env) ; "yes"
```

## Syntax

- Source uses prefix expressions: `+ 1 2`. Parentheses group one local expression, for example `- (unix-timestamp now) 10`.
- Application calls can also use an indented argument list: after the call head, each indented line is one argument expression (equivalent to inline arguments).
- Block forms (`let`, `if`, `when`, `cond`, etc.) use newline + indentation.
- Comments follow Common Lisp style: `;` starts a line comment to end-of-line, and `#| ... |#` defines a (nestable) block comment.
- Tabs are not supported for indentation.
- Square brackets and braces are not supported. Parentheses are reserved for local expression grouping; indentation/newlines group multiline blocks and sequences, while commas separate bindings only.
- A form's evaluated operator must be a string naming a registered operator; a number or other value in operator position is not callable.
- Source syntax can construct arrays with `array` and maps with `dict`; map literals are still not supported. Use `get`, `length`, `contains?`, `same-array?`, `same-elements?`, `subset?`, or `in?` to read collections.
- Predicate operators use the `?` suffix (`number?`, `array?`, `match?`, `contains?`, `starts-with?`, `ends-with?`, `same-array?`, `same-elements?`, `subset?`, `in?`).
- Each evaluator caches read forms for up to 256 distinct source expressions by default. Configure the limit with the constructor argument, such as `Evaluator(64)`; `0` disables caching. Repeated calls reuse cached read forms but always reevaluate against the current environment.
- Call `evaluator.CleanCache()` to clear cached read expressions for an evaluator instance; it returns the number of cached entries removed.
- Constructor signature is `Evaluator(cacheSize := 256, initialBindings := unset, customOperators := unset)`. `initialBindings` is optional bootstrap source evaluated once against the constructor's initial context (for example `set` and `fn` declarations). It is source text, not a legacy pair-list format. Pass constructor-time custom operators as a `Map` from symbol name to callable callback.
- Strings can use double quotes or backticks as delimiters. Backtick escapes in double-quoted strings support `` `n``, `` `r``, and `` `t``; doubled delimiters represent a literal delimiter inside either string form.
- Atoms include numbers (including decimals and exponents), `t`, `nil`, strings, identifiers, and operator symbols.
- Identifiers are looked up from the evaluation environment (for example `count`, `user.name`, `items.1`); `?foo.bar.baz` performs the same lookup but returns `nil` when the path is missing or falsey.
- Use `@name` to invoke a lambda from the environment, for zero or more arguments (for example `@adder 1 2` or `@clock`).
- Use `^name` to invoke a named operator with zero arguments (for example `^now-op`).
- `@` is lambda-only: the target must resolve to a `fn` value.
- `^` is operator-only: the target must resolve to a registered operator name.
- Plain application syntax does not invoke lambda values from variables. Use `@` for lambda value calls.
- Named `fn` declarations create operator-like functions, called in plain prefix form (for example `add 1 2`).
- Special forms (`if`, `let`, `when`, `fn`, `set`, etc.) are recognized from the raw form head before operator/value lookup, matching Common Lisp-style special-form dispatch.
- Repeating the same named `fn` declaration redefines that user-defined function: the latest declaration becomes active.
- Built-in and custom operators are still called directly in prefix form (for example `+ 1 2`, `concat "a" "b"`).
- `if`, `if-let`, `if-let-error`, `when`, `when-let`, `and`, `or`, and `not` use AutoHotkey v2 truthiness: `false`, `0`, and `""` are false; other values are true. `and` and `or` short-circuit and return operand values.
- `if-error` evaluates its first form and returns it when successful; if that form throws, it evaluates and returns the second form.
- `Eval(sourceOrExpression, env)` accepts source text or a nested expression array, plus an optional `Map` or native object environment.
- Booleans follow AutoHotkey's native representation: `false` is numeric `0`, and `true` is numeric `1`. The evaluator does not preserve a type distinction between booleans and those numbers; use `number?` or `integer?` to inspect them.
- Evaluator failures throw `EvaluationError` (defined in `Evaluator.ahk`), which extends AutoHotkey's `Error`. For source-string input, errors with a known location include 1-based `position`, `sourceLine`, and `sourceColumn` properties; the message also includes line and column plus the full source expression, available as `sourceExpression`. The failing read expression is exposed as `expr` when available.

## Grammar files

- `Reader.ebnf`: EBNF for the current indentation-based grammar.

## Standalone reader

- `Reader.ahk` provides a reusable AutoHotkey v2 tokenizer and reader for the same indentation-based grammar.
- `Reader.Lex(source)` returns lexer tokens.
- `Reader.Read(source)` returns read values (`SExpression`, scalars, and symbol lookup objects).
- Invalid source throws `ReadError`. Its `detail` describes the problem, often including the unexpected token; `position`, `sourceLine`, and `sourceColumn` are 1-based, and `sourceExpression` preserves the original input, including comments. An `EvaluationError` caused by parsing retains the `ReadError` in its `cause` property.

```autohotkey
#Include Reader.ahk

value := Reader.Read("if > count 1 `"ok`" `"no`"")
```

## Operators

| Form | Behavior |
| --- | --- |
| `+ a b ...` | Adds numbers. |
| `- a b ...` | Subtracts numbers; unary `-` negates. |
| `* a b ...` | Multiplies numbers. |
| `/ a b ...` | Divides numbers. |
| `% a b` | Returns the remainder. |
| `floor number` | Rounds down to an integer. |
| `ceil number` | Rounds up to an integer. |
| `round number [digits]` | Rounds to the specified decimal places, defaulting to zero; negative digits round to the left of the decimal point. Returns a number. |
| `abs number` | Returns the absolute value. |
| `sqrt number` | Returns the square root. |
| `pow base exponent` | Raises a number to a power. |
| `min number ...` | Returns the smallest of one or more numbers. |
| `max number ...` | Returns the largest of one or more numbers. |
| `@name [arg ...]` | Invokes the lambda bound to `name` with evaluated arguments. |
| `^name` | Invokes the named operator `name` with zero arguments. |
| `date-add date amount unit` | Adds an amount of time (or subtracts a negative amount) and returns a UTC date and time. |
| `date-diff first second unit` | Returns `first - second` in whole units, using AutoHotkey's `DateDiff` rounding. |
| `format-date date [format]` | Formats a UTC date using AutoHotkey's `FormatTime` format; defaults to the current locale's time and long date. |
| `unix-timestamp date` | Converts a date with a UTC designator or offset to integer Unix seconds. |
| `from-unix-timestamp seconds` | Converts integer Unix seconds to a UTC date and time. |
| `= a b` | Compares values for equality. |
| `!= a b` | Compares values for inequality. `<>` is an alias. |
| `== a b` | Alias for `=`. |
| `< a b` | Tests whether `a` is less than `b`. |
| `<= a b` | Tests whether `a` is less than or equal to `b`. |
| `> a b` | Tests whether `a` is greater than `b`. |
| `>= a b` | Tests whether `a` is greater than or equal to `b`. |
| `number? value` | Returns true for integer or float values (including AHK booleans, which are integers). |
| `integer? value` | Returns true for integer values (including AHK booleans). |
| `float? value` | Returns true for float values. |
| `string? value` | Returns true for string values, including numeric strings. |
| `and a b ...` | Short-circuits and returns operand values. |
| `or a b ...` | Short-circuits and returns operand values. A missing variable is treated as absent so a later operand can serve as its fallback. A missing variable with no later operand raises an error. |
| `not a` | Performs boolean negation. |
| `if test then else` | Lisp-style conditional requiring a test, a true branch, and a false branch. The test is evaluated once and only the selected branch is evaluated. Inline branches are expressions in the prefix form; in the newline form, the first indented block is the true branch and the second is the false branch. Multiple expressions in either block run sequentially and return that block's last result. |
| `if-let name = value then else` | Lisp-style one-binding conditional. Evaluates `value` once; if truthy, evaluates the true branch with `name` bound in a local scope; otherwise evaluates the false branch. Use `if-let*` for multiple sequential bindings. |
| `if-let-error name = value then else` | Same as `if-let`, except errors while evaluating `value` are treated as `nil` and select the false branch. |
| `if-let-error* name = value, ... body ...` | Sequential `if-let-error` bindings. Each binding is evaluated in order; any falsey value or binding-evaluation error returns `nil` immediately; otherwise evaluates the body in the extended scope. |
| `if-error primary fallback` | Evaluates `primary` and returns it on success; if evaluating `primary` throws, evaluates and returns `fallback`. |
| `cond` (indented clauses with `=>`) | Evaluates clauses in order and runs the body of the first truthy test. A `t` clause can serve as the fallback; returns `nil` when no clause matches. A test-only matching clause returns the test value. |
| `when test body ...` | Lisp-style sequencing conditional. Evaluates all body expressions in order only when the test is true and returns the last result; returns `nil` when false. |
| `when-let name = value body ...` | Lisp-style one-binding sequencing conditional. Evaluates `value` once and, when truthy, evaluates all body expressions with `name` bound in a local scope. Returns `nil` when the value is falsey. |
| `do expression ...` | Lisp `progn` equivalent: evaluates expressions strictly in order, returns the last result, and uses `nil` as the result when the body is empty. |
| `let name = value, ... body ...` | Evaluates binding values in the outer environment, then evaluates the body in a local scope containing those bindings. |
| `let* name = value, ... body ...` | Evaluates bindings sequentially, so each value can use earlier bindings; evaluates the body in a local scope. |
| `fn name params => expr` / `fn name params` block | Declares an operator-like named function callable as `name ...`. |
| `fn params => expr` / `fn params` block | Creates a lexically scoped function value. |
| `set name = value, ...` or block-style `set` | Evaluates and assigns bindings in order in the current environment. Returns `nil`. |
| `concat a b ...` | Concatenates values as strings. |
| `join separator value ...` | Joins values as strings using the required string separator. With no values, returns an empty string. |
| `split text separator` | Splits a string using the separator and returns an array of parts. |
| `array value ...` | Creates an array from the evaluated values. With no values, returns an empty array. |
| `dict key value ...` | Creates a map from alternating string keys and evaluated values. With no values, returns an empty map. Later duplicate keys overwrite earlier ones. |
| `first value` | Returns the first array element, or the first character for a non-empty string. |
| `last value` | Returns the last array element, or the last character for a non-empty string. |
| `match? text regex` | Returns true when the regular expression matches the text (`RegExMatch`). |
| `strip-prefix text prefix` | Removes a case-sensitive matching prefix; otherwise returns the original string. |
| `strip-suffix text suffix` | Removes a case-sensitive matching suffix; otherwise returns the original string. |
| `length value` | String length, array length, or map entry count. |
| `substr text start [length]` | Returns a substring using AutoHotkey's 1-based `SubStr` indexing; negative positions count from the end. |
| `upper text` | Converts a string to uppercase. |
| `lower text` | Converts a string to lowercase. |
| `trim text [omit-characters]` | Trims the specified characters from both ends. By default, trims spaces, tabs, carriage returns, and line feeds. |
| `replace text search replacement` | Replaces all case-sensitive occurrences of a non-empty search string. |
| `replace-regex text pattern replacement` | Replaces all regular-expression matches (`RegExReplace`) using a non-empty pattern. |
| `starts-with? text prefix` | Performs a case-sensitive prefix check. An empty prefix matches. |
| `ends-with? text suffix` | Performs a case-sensitive suffix check. An empty suffix matches. |
| `index-of text search` | Returns the 1-based position of the first case-sensitive match, or `0` when not found. |
| `last-index-of text search` | Returns the 1-based position of the last case-sensitive match, or `0` when not found. |
| `get value key-or-path` | Retrieves an environment or map key, native object property, or 1-based array index. Dot-separated paths traverse nested values. Missing values raise an error. |
| `contains? array value` | Tests array membership. Also supports map keys and substring checks. |
| `same-array? left-array right-array` | Returns true when both arrays have the same length and the same values at each position (nested arrays are compared recursively). |
| `same-elements? left-array right-array` | Returns true when both arrays contain the same elements with the same multiplicities, ignoring top-level order (nested arrays are still compared by position). |
| `subset? left-array right-array` | Returns true when every element of the left array appears in the right array at least as many times (duplicate-aware, order-insensitive at the top level). |
| `in? array value` | Alias for `contains?`. |
| `array? value` | Returns true when the value is an array. |
| `map array callback` | Applies a callback and returns a new array. Callback arity must be 1 (`value`) or 2 (`value, index`). |
| `filter array predicate` | Returns elements for which the predicate is truthy. Predicate arity must be 1 (`value`) or 2 (`value, index`). |
| `reduce array callback [initial]` | Reduces an array to one value. Callback arity must be 2 (`accumulator, value`) or 3 (`accumulator, value, index`). |
| `distinct array` | Returns a new array with duplicate items removed, preserving first occurrence order. |

Lambda invocation examples with `@`:

```text
set clock = fn => "ready"
@clock ; "ready"

fn add x y + x y
add 3 4 ; 7

; regular operator calls are unchanged
concat "a" "b" ; "ab"
```

Named `fn` redeclaration replaces the previous definition:

```text
fn add2 x y + x y
fn add2 a b - a b
add2 3 2 ; 1
```

Zero-argument operator invocation with `^`:

```text
fn now-op
  "1970-01-02T00:00:00Z"
unix-timestamp ^now-op ; 86400
```

`replace-regex` follows AutoHotkey `RegExReplace` semantics, including capture-group references in the replacement string:

```text
replace-regex "Ada Lovelace" "^(\w+) (\w+)$" "$2, $1" ; "Lovelace, Ada"
```

There is no `boolean?` predicate because AutoHotkey stores `false`/`true` as the same integer values as `0`/`1`; those values satisfy the corresponding integer and number predicates.

Date operators accept `YYYY-MM-DD` (midnight UTC), `YYYY-MM-DDTHH:mm:ss[.fraction]Z`, or `YYYY-MM-DDTHH:mm:ss[.fraction]В±HH:mm`. A fractional part has one or more digits. Numeric offsets are subtracted from the specified time to obtain UTC. Offsets must have hours from `00` through `23` and minutes from `00` through `59`; both `+00:00` and `-00:00` are treated as zero offset. Dates before and after normalization must be in years 1601 through 9999; timestamps without a timezone are not accepted.

`date-add` preserves the input's fractional digits, including trailing zeros, while adding the amount with AutoHotkey's whole-second `DateAdd` precision. Other date results use `YYYY-MM-DDTHH:mm:ssZ`. `date-diff` accounts for fractions and truncates the difference toward zero to whole seconds, minutes, hours, or days (singular or plural). `unix-timestamp` returns integer seconds since 1970-01-01T00:00:00Z, rounding down to the containing second, including before the epoch; `from-unix-timestamp` accepts integer seconds. `format-date` first normalizes the date to UTC, then applies [AutoHotkey FormatTime](https://www.autohotkey.com/docs/v2/lib/FormatTime.htm) patterns and locale rules. `FormatTime` has no fractional-second token, so the fraction is not included in formatted output.

```text
unix-timestamp "1970-01-02"             ; 86400
unix-timestamp "1970-01-01T02:00:00+02:00" ; 0
from-unix-timestamp -1                  ; "1969-12-31T23:59:59Z"
date-add "2024-02-28" 1 "days"            ; "2024-02-29T00:00:00Z"
date-diff "2024-03-01" "2024-02-28" "days" ; 2
date-add "2024-02-29T23:59:59.125Z" 1 "seconds" ; "2024-03-01T00:00:00.125Z"
format-date "2024-02-29T13:04:05.125Z" "yyyy-MM-dd HH:mm:ss" ; "2024-02-29 13:04:05"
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
evaluator.Eval("if enabled `"yes`" name", env)
evaluator.Eval("user.profile.name", env)
evaluator.Eval("get items 2", env)
```

Use `array` to construct arrays in source. Both `get` and dotted symbol paths use AutoHotkey's 1-based array indexing:

```text
let items = array "tea" "coffee"
  concat items.1 " and " items.2
```

Use `same-array?` to compare arrays by shape and values:

```text
let left = array 1 2, right = array 1 2
  same-array? left right ; t
```

Use `same-elements?` to compare arrays by content regardless of top-level order:

```text
let left = array 1 2 2 3, right = array 3 2 1 2
  same-elements? left right ; t
```

Use `set` to assign variables in the current environment:

```autohotkey
context := Map()
evaluator.Eval("set name = `"Ada`", greeting = concat `"Hello, `" name", context)
evaluator.Eval("concat greeting `"!`"", context) ; "Hello, Ada!"
```

Block-style `set` is also supported:

```text
set
  name = "Ada"
  greeting = concat "Hello, " name
concat greeting "!" ; "Hello, Ada!"
```

Bindings are evaluated and assigned sequentially, so each value can reference earlier assignments. A supplied Map or plain object is modified in place; without one, assignments last only for the current evaluation. Existing names are overwritten. Assignments made before an error remain in the environment. `let` and function bodies use local copies, so their assignments do not modify the outer environment. Values can be any AutoHotkey value, including nested maps and arrays.

When a `set` binding evaluates to a `fn` value, the binding name cannot be a built-in operator name (for example `concat`, `+`, `if`). Attempting to override a built-in operator with a user-defined function raises an `EvaluationError`.

Style guide for `set`:

- Use inline `set` for one or two short bindings that fit on one line.
- Use block-style `set` for three or more bindings, or when any binding value is long.
- Keep one binding per line in block form to make diffs and reviews easier.
- Avoid mixing very long inline bindings with short ones in the same statement.

Recommended style examples:

```text
; Inline: short and easy to scan
set retries = 3, timeout = 30

; Block: better for longer values and multiple bindings
set
  endpoint = concat "https://" host "/api/v1/items"
  authHeader = concat "Bearer " token
  requestTimeout = + timeout 10
```

Use `let` for temporary local bindings and `func` for functions that capture their surrounding values:

```text
let factor = 3, scale = fn value => * value factor
  @scale 7
```

Inside an explicit `fn` body, a direct `$` placeholder becomes an additional parameter (in encounter order):

```text
let scale = fn x => * x $
  @scale 10 2 ; 20
```

In binding initializer expressions, placeholder lambdas stay local to that initializer and do not add parameters to an enclosing explicit `fn`. This applies to `let`, `let*`, `if-let`, `if-let*`, `if-let-error`, `if-let-error*`, `when-let`, and `set` bindings.

```text
fn foo env
  let eq-env = == env $, neq-env = != env $
    if and (@eq-env `qa`) (@neq-env `zz`)
      `q`
    `t`

foo `qa` ; `q`
```

`let` bindings are written as alternating names and value expressions without a separate pair of parentheses around every binding. Initializers are evaluated in the environment outside the new bindings. Lambda parameters and local bindings are referenced directly by name.

Use `let*` instead when later initializers depend on earlier bindings:

```text
let* price = 10, tax = * price 0.2, total = + price tax
  total ; 12
```

Like nested `let` forms, each initializer runs in the scope of the preceding bindings. The first initializer runs in the outer environment; the body and later initializers use local scopes. Repeated names are allowed and shadow earlier bindings.

Use `if-let` and `when-let` for one-time conditional bindings:

```text
if-let name = ?user.name
  concat "Hello, " name
"Hello, guest"

when-let token = ?session.token
  set auth-header = concat "Bearer " token
```

Use `or` to look up an environment variable or nested path and optionally supply a fallback. The fallback is one expression:

```text
or name "guest"
or user.name "guest"
or count 0
```

Without a fallback, a missing variable raises an error. In a larger expression, use `or` as an expression, for example `concat "Hello, " or user.name "guest"`.

When the fallback is `nil`, use the optional lookup shorthand:

```text
?name              ; or name nil
?user.profile.name ; or user.profile.name nil
```

Like `or`, this also returns `nil` for falsey values and for lookup errors such as a missing key or an invalid path through a scalar.

## Common Lisp semantics comparison

This evaluator is Lisp-inspired, but it is not a full Common Lisp implementation. The table below highlights the most important similarities and differences.

| Topic | This evaluator | Common Lisp |
| --- | --- | --- |
| Named function definition | `fn name ...` is read to an internal `__define-fn` form and registers (or re-registers) a callable operator by name. | `defun` defines/redefines a function in the function namespace. |
| Redefinition behavior | Repeating the same named `fn` replaces the previous user-defined function (latest wins). | Repeating `defun` for the same name replaces the previous definition (latest wins). |
| Definition time vs call time | A named `fn` declaration builds a closure when evaluated; later calls use the stored callable and do not rebuild it at each call. | `defun` creates/installs a function object; calls invoke the installed function directly. |
| Anonymous function evaluation | `fn x ...` creates a function value each time that expression is evaluated. | `lambda` creates a closure when evaluated. |
| Calling a function value in a variable | Requires `@name` (for example `@adder 1 2`). Plain `adder 1 2` is reserved for named operators. | Uses function-call position/`funcall` conventions; no `@` marker. |
| Special form dispatch | Syntactic dispatch from the raw head (`if`, `let`, `when`, `fn`, `set`, etc.). Environment values do not override these forms. | Syntactic special forms/macros are recognized by operator position in code forms. |
| Truth values | AutoHotkey-style truthiness (`false`, `0`, and `""` are false). | Only `NIL` is false; everything else is true. |
| Macros | Not supported. | Core language feature (`defmacro`, macroexpansion). |

Example: redefinition is CL-like (latest definition wins):

```text
fn add2 x y + x y
fn add2 a b - a b
add2 3 2 ; 1
```

## Custom operators

Constructor bootstrap example:

```autohotkey
#Requires AutoHotkey v2.0
#Include Evaluator.ahk

evaluator := Evaluator(256, "fn add x y + x y`nset base = 10")
evaluator.Eval("add base 5") ; 15
evaluator.Eval(["add", 2, 3]) ; 5
```

Register custom operators through the constructor:

```autohotkey
#Requires AutoHotkey v2.0
#Include Evaluator.ahk

PairOperator(left, right) {
    return left "|" right
}

AddThreeOperator(a, b, c) {
    return a + b + c
}

; Custom operators
evaluator := Evaluator(256, Map(
    "pair", PairOperator,
    "sum3", AddThreeOperator
))

evaluator.Eval("pair 1 2")   ; "1|2"
evaluator.Eval("sum3 1 2 3") ; 6
```

If you only need custom operators and no initial bindings, a convenience form is also supported:

```autohotkey
evaluator := Evaluator(256, Map("pair", PairOperator))
```

Validation rules:

- Operator symbols must be strings.
- `customOperators` must be a `Map`.
- Symbols cannot reuse builtin operator names (for example `+`, `if`, `concat`).
- User-defined function bindings also cannot reuse built-in operator names.
- Callback values must be callable (function object, closure, or callable object); string callbacks must resolve through `Func(name)`.

Errors raised during custom operator registration or invocation are typed as `OperatorRegistrationError`, `OperatorInvocationError`, or `UnknownOperatorError` (all extend `EvaluationError`).

## Implementation

`Eval` and `CleanCache` are the public methods exposed by an `Evaluator` instance. Its reader, evaluator, cache, and builtin registry are held in closures rather than a separately constructible engine class. Special forms (`if`, `if-let`, `if-let-error`, `if-error`, `cond`, `when`, `when-let`, `and`, `or`, `not`, `do`, `let`, `let*`, `func`, `set`, and `get`) control evaluation directly; other operators are dispatched through the builtin registry. Evaluator failures use `EvaluationError`, with the failed expression available in its `expr` property when evaluation has begun.

## Editor Evaluation Service

Use `RunEditor.ps1` to launch the editor:

```powershell
powershell -ExecutionPolicy Bypass -File .\RunEditor.ps1
```

If you prefer the system default browser instead:

```powershell
powershell -ExecutionPolicy Bypass -File .\RunEditor.ps1 -UseDefaultBrowser
```


## Benchmarking

Run `.\measure-expressions.ps1 -Expression '> 1 1'` to measure repeated evaluations of the supplied prefix expression. Use `-Iterations` and `-Rounds` to adjust the workload. AutoHotkey v2 must be installed or provided with `-AutoHotkeyPath`.

## Consistency checks

Run `./check-language-consistency.ps1` to verify keyword and special-form consistency between `Reader.ebnf`, `Reader.ahk`, and `editor/editor.js`.

