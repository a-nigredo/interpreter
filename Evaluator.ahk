; A small Lisp-like evaluator for AutoHotkey v2.
; See README.md for syntax and examples.
; Evaluation strategy: recursively walk the parsed expression tree. Ordinary
; operator and lambda calls are eager (call-by-value), evaluating arguments
; left-to-right before invocation. Special forms control evaluation themselves
; (for example, if evaluates only the selected branch; and/or short-circuit).
; Lambdas capture their defining environment; this evaluator is not lazy and
; does not compile expressions to bytecode.

#Include Reader.ahk

class EvaluationError extends Error {
    __New(message, expr := unset, cause := unset, location := unset) {
        if IsSet(location) {
            coordinates := EvaluationError._GetCoordinates(location.source, location.position)
            this.position := location.position
            this.sourceLine := coordinates.line
            this.sourceColumn := coordinates.column
            message .= " (line " coordinates.line ", column " coordinates.column ", position " location.position ")"
            this.sourceExpression := location.source
            message .= "`nExpression: " location.source
        }
        super.__New(message)
        if IsSet(expr)
            this.expr := expr
        if IsSet(cause)
            this.cause := cause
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
            } else
                column += 1
            index += 1
        }
        return {line: line, column: column}
    }
}

class OperatorRegistrationError extends EvaluationError {
}

class OperatorInvocationError extends EvaluationError {
}

class UnknownOperatorError extends OperatorInvocationError {
}

class LambdaFunction {
    __New(parameters, body, environment, variadic := false) {
        this.parameters := parameters
        this.body := body
        this.environment := environment
        this.variadic := variadic
    }
}

class Evaluator {
    static _OperatorAdd := "+"
    static _OperatorSubtract := "-"
    static _OperatorMultiply := "*"
    static _OperatorDivide := "/"
    static _OperatorModulo := "%"
    static _OperatorFloor := "floor"
    static _OperatorCeil := "ceil"
    static _OperatorRound := "round"
    static _OperatorAbs := "abs"
    static _OperatorSqrt := "sqrt"
    static _OperatorPow := "pow"
    static _OperatorMin := "min"
    static _OperatorMax := "max"
    static _OperatorNow := "now"
    static _OperatorDateAdd := "date-add"
    static _OperatorDateDiff := "date-diff"
    static _OperatorFormatDate := "format-date"
    static _OperatorUnixTimestamp := "unix-timestamp"
    static _OperatorFromUnixTimestamp := "from-unix-timestamp"
    static _OperatorEqual := "="
    static _OperatorEqualAlias := "=="
    static _OperatorNotEqual := "!="
    static _OperatorNotEqualAlias := "<>"
    static _OperatorLessThan := "<"
    static _OperatorLessThanOrEqual := "<="
    static _OperatorGreaterThan := ">"
    static _OperatorGreaterThanOrEqual := ">="
    static _OperatorConcat := "concat"
    static _OperatorJoin := "join"
    static _OperatorSplit := "split"
    static _OperatorArray := "array"
    static _OperatorDict := LanguageConstants.OperatorDict
    static _OperatorFirst := "first"
    static _OperatorLast := "last"
    static _OperatorLength := "length"
    static _OperatorMatch := "match?"
    static _OperatorSubstr := "substr"
    static _OperatorUpper := "upper"
    static _OperatorLower := "lower"
    static _OperatorTrim := "trim"
    static _OperatorReplace := "replace"
    static _OperatorReplaceRegex := "replace-regex"
    static _OperatorStartsWith := "starts-with?"
    static _OperatorEndsWith := "ends-with?"
    static _OperatorIndexOf := "index-of"
    static _OperatorLastIndexOf := "last-index-of"
    static _OperatorStripPrefix := "strip-prefix"
    static _OperatorStripSuffix := "strip-suffix"
    static _OperatorContains := "contains?"
    static _OperatorSameArray := "same-array?"
    static _OperatorSameElements := "same-elements?"
    static _OperatorSubset := "subset?"
    static _OperatorMap := "map"
    static _OperatorFilter := "filter"
    static _OperatorReduce := "reduce"
    static _OperatorDistinct := "distinct"
    static _OperatorIn := "in?"
    static _OperatorNumberType := "number?"
    static _OperatorIntegerType := "integer?"
    static _OperatorFloatType := "float?"
    static _OperatorStringType := "string?"
    static _OperatorArrayType := "array?"
    static _FormIf := LanguageConstants.FormIf
    static _FormIfLet := LanguageConstants.FormIfLet
    static _FormIfLetError := LanguageConstants.FormIfLetError
    static _FormIfError := LanguageConstants.FormIfError
    static _FormCond := LanguageConstants.FormCond
    static _FormWhen := LanguageConstants.FormWhen
    static _FormWhenLet := LanguageConstants.FormWhenLet
    static _FormDo := LanguageConstants.FormDo
    static _FormLet := LanguageConstants.FormLet
    static _FormLetSequential := LanguageConstants.FormLetSequential
    static _FormFunc := LanguageConstants.FormFunc
    static _FormDefine := LanguageConstants.FormDefine
    static _FormSet := LanguageConstants.FormSet
    static _FormAnd := LanguageConstants.FormAnd
    static _FormOr := LanguageConstants.FormOr
    static _FormNot := LanguageConstants.FormNot
    static _OperatorGet := LanguageConstants.OperatorGet

    __New(cacheSize := 256, initialBindings := unset, customOperators := unset) {
        this.DefineProp("Eval", {Call: Evaluate})
        this.DefineProp("CleanCache", {Call: CleanCache})

        ; Convenience: allow Evaluator(cacheSize, Map("op", callback))
        if !IsSet(customOperators) && IsSet(initialBindings) && (initialBindings is Map) {
            customOperators := initialBindings
            initialBindings := unset
        }

        ; Keep the language operators in one registry. Aliases point to the same
        ; implementation, and adding a builtin does not require extending Apply's
        ; dispatch logic.
        builtins := Map(
            Evaluator._OperatorAdd, _BuiltinAdd,
            Evaluator._OperatorSubtract, _BuiltinSubtract,
            Evaluator._OperatorMultiply, _BuiltinMultiply,
            Evaluator._OperatorDivide, _BuiltinDivide,
            Evaluator._OperatorModulo, _BuiltinModulo,
            Evaluator._OperatorFloor, _BuiltinFloor,
            Evaluator._OperatorCeil, _BuiltinCeil,
            Evaluator._OperatorRound, _BuiltinRound,
            Evaluator._OperatorAbs, _BuiltinAbs,
            Evaluator._OperatorSqrt, _BuiltinSqrt,
            Evaluator._OperatorPow, _BuiltinPow,
            Evaluator._OperatorMin, _BuiltinMin,
            Evaluator._OperatorMax, _BuiltinMax,
            Evaluator._OperatorNow, _BuiltinNow,
            Evaluator._OperatorDateAdd, _BuiltinDateAdd,
            Evaluator._OperatorDateDiff, _BuiltinDateDiff,
            Evaluator._OperatorFormatDate, _BuiltinFormatDate,
            Evaluator._OperatorUnixTimestamp, _BuiltinUnixTimestamp,
            Evaluator._OperatorFromUnixTimestamp, _BuiltinFromUnixTimestamp,
            Evaluator._OperatorEqual, _BuiltinEqual,
            Evaluator._OperatorEqualAlias, _BuiltinEqual,
            Evaluator._OperatorNotEqual, _BuiltinNotEqual,
            Evaluator._OperatorNotEqualAlias, _BuiltinNotEqual,
            Evaluator._OperatorLessThan, _BuiltinLessThan,
            Evaluator._OperatorLessThanOrEqual, _BuiltinLessThanOrEqual,
            Evaluator._OperatorGreaterThan, _BuiltinGreaterThan,
            Evaluator._OperatorGreaterThanOrEqual, _BuiltinGreaterThanOrEqual,
            Evaluator._OperatorConcat, _BuiltinConcat,
            Evaluator._OperatorJoin, _BuiltinJoin,
            Evaluator._OperatorSplit, _BuiltinSplit,
            Evaluator._OperatorArray, _BuiltinArray,
            Evaluator._OperatorDict, _BuiltinDict,
            Evaluator._OperatorFirst, _BuiltinFirst,
            Evaluator._OperatorLast, _BuiltinLast,
            Evaluator._OperatorLength, _BuiltinLength,
            Evaluator._OperatorMatch, _BuiltinMatch,
            Evaluator._OperatorSubstr, _BuiltinSubstr,
            Evaluator._OperatorUpper, _BuiltinUpper,
            Evaluator._OperatorLower, _BuiltinLower,
            Evaluator._OperatorTrim, _BuiltinTrim,
            Evaluator._OperatorReplace, _BuiltinReplace,
            Evaluator._OperatorReplaceRegex, _BuiltinReplaceRegex,
            Evaluator._OperatorStartsWith, _BuiltinStartsWith,
            Evaluator._OperatorEndsWith, _BuiltinEndsWith,
            Evaluator._OperatorIndexOf, _BuiltinIndexOf,
            Evaluator._OperatorLastIndexOf, _BuiltinLastIndexOf,
            Evaluator._OperatorStripPrefix, _BuiltinStripPrefix,
            Evaluator._OperatorStripSuffix, _BuiltinStripSuffix,
            Evaluator._OperatorContains, _BuiltinContains,
            Evaluator._OperatorSameArray, _BuiltinSameArray,
            Evaluator._OperatorSameElements, _BuiltinSameElements,
            Evaluator._OperatorSubset, _BuiltinSubset,
            Evaluator._OperatorMap, _BuiltinMap,
            Evaluator._OperatorFilter, _BuiltinFilter,
            Evaluator._OperatorReduce, _BuiltinReduce,
            Evaluator._OperatorDistinct, _BuiltinDistinct,
            Evaluator._OperatorIn, _BuiltinContains,
            Evaluator._OperatorNumberType, _BuiltinNumberType,
            Evaluator._OperatorIntegerType, _BuiltinIntegerType,
            Evaluator._OperatorFloatType, _BuiltinFloatType,
            Evaluator._OperatorStringType, _BuiltinStringType,
            Evaluator._OperatorArrayType, _BuiltinArrayType
        )
        builtinOperators := Map()
        for opName, _ in builtins
            builtinOperators[opName] := true
        namedFunctionOperators := Map()
        if IsSet(customOperators)
            _RegisterCustomOperators(customOperators)

        if !IsNumber(cacheSize) || cacheSize < 0 || cacheSize != Floor(cacheSize)
            throw EvaluationError("Cache size must be a non-negative integer.")
        expressionCache := Map()
        expressionCacheOrder := []
        expressionCacheLimit := cacheSize + 0
        initialContext := _CreateInitialContext()

        _IsPunctuation(ch) => InStr(LanguageConstants.OpeningParenthesis LanguageConstants.ClosingParenthesis "[]{}", ch) != 0

        _IsWhitespace(ch) => ch = " " || ch = "`t" || ch = "`r" || ch = "`n"

        _IsSymbol(value) => IsObject(value) && value.HasOwnProp("symbol")

        _IsPlaceholderSymbol(value) => _IsSymbol(value) && (value.symbol = "" || SubStr(value.symbol, 1, 1) = LanguageConstants.PathSeparator)

        _CountDirectPlaceholders(items) {
            count := 0
            index := 2
            while (index <= items.Length) {
                if _IsPlaceholderSymbol(items[index])
                    count += 1
                index += 1
            }
            return count
        }

        _ReplaceDirectPlaceholders(items, parameterName) {
            replacedItems := []
            for index, item in items {
                if (index > 1 && _IsPlaceholderSymbol(item)) {
                    tail := item.symbol
                    replacedItems.Push({symbol: parameterName tail})
                }
                else
                    replacedItems.Push(item)
            }
            return replacedItems
        }

        ; Generated placeholder parameters must not shadow any name used in
        ; the surrounding expression, including paths and call markers.
        _CollectExpressionNames(expression, names) {
            if (expression is SExpression) {
                for item in expression.items
                    _CollectExpressionNames(item, names)
                return
            }
            if _IsSymbol(expression)
                name := expression.symbol
            else if (expression is String)
                name := expression
            else
                return
            if (SubStr(name, 1, 1) = LanguageConstants.MarkerLambdaCall
                || SubStr(name, 1, 1) = LanguageConstants.MarkerZeroArgOperatorCall
                || SubStr(name, 1, 1) = LanguageConstants.MarkerOptionalLookup)
                name := SubStr(name, 2)
            if (name = "")
                return
            name := StrSplit(name, LanguageConstants.PathSeparator)[1]
            if (name != "")
                names[name] := true
        }

        ; In explicit fn bodies, placeholders become additional lambda parameters
        ; so forms like `fn x => * x $` evaluate as a two-argument function.
        _RewriteFunctionBodyPlaceholders(expression, parameters, nextPlaceholderIndex, reservedNames) {
            if !(expression is SExpression)
                return {expression: expression, nextPlaceholderIndex: nextPlaceholderIndex}
            if (expression.items.Length = 0)
                return {expression: expression, nextPlaceholderIndex: nextPlaceholderIndex}

            specialForm := _GetSpecialFormName(expression.items[1])
            if (specialForm = Evaluator._FormFunc || specialForm = Evaluator._FormDefine)
                return {expression: expression, nextPlaceholderIndex: nextPlaceholderIndex}
            if (specialForm = Evaluator._FormLet || specialForm = Evaluator._FormLetSequential)
                return _RewriteLetFunctionBodyPlaceholders(expression, parameters, nextPlaceholderIndex, reservedNames)
            if (specialForm = Evaluator._FormIfLet
                || specialForm = Evaluator._FormIfLetError
                || specialForm = Evaluator._FormWhenLet)
                return _RewriteSingleBindingFunctionBodyPlaceholders(expression, parameters, nextPlaceholderIndex, reservedNames)
            if (specialForm = Evaluator._FormSet)
                return {expression: expression, nextPlaceholderIndex: nextPlaceholderIndex}

            rewrittenItems := []
            for item in expression.items {
                nested := _RewriteFunctionBodyPlaceholders(item, parameters, nextPlaceholderIndex, reservedNames)
                rewrittenItems.Push(nested.expression)
                nextPlaceholderIndex := nested.nextPlaceholderIndex
            }

            placeholderCount := _CountDirectPlaceholders(rewrittenItems)
            if (placeholderCount = 0)
                return {expression: SExpression(rewrittenItems), nextPlaceholderIndex: nextPlaceholderIndex}
            if _IsPlaceholderSymbol(rewrittenItems[1])
                throw EvaluationError("Placeholder cannot be used in operator position")
            if (placeholderCount != 1)
                throw EvaluationError("Shorthand function expects exactly one placeholder: " LanguageConstants.MarkerPlaceholder)

            parameterName := "__arg" nextPlaceholderIndex
            while reservedNames.Has(parameterName) {
                nextPlaceholderIndex += 1
                parameterName := "__arg" nextPlaceholderIndex
            }
            parameters.Push(parameterName)
            reservedNames[parameterName] := true
            nextPlaceholderIndex += 1
            return {
                expression: SExpression(_ReplaceDirectPlaceholders(rewrittenItems, parameterName)),
                nextPlaceholderIndex: nextPlaceholderIndex
            }
        }

        ; Let binding initializers keep their own placeholder behavior so
        ; shorthand lambdas there do not alter the outer explicit fn arity.
        _RewriteLetFunctionBodyPlaceholders(expression, parameters, nextPlaceholderIndex, reservedNames) {
            rewrittenItems := [expression.items[1]]

            if (expression.items.Length >= 2)
                rewrittenItems.Push(expression.items[2])

            index := 3
            while (index <= expression.items.Length) {
                nested := _RewriteFunctionBodyPlaceholders(expression.items[index], parameters, nextPlaceholderIndex, reservedNames)
                rewrittenItems.Push(nested.expression)
                nextPlaceholderIndex := nested.nextPlaceholderIndex
                index += 1
            }

            return {expression: SExpression(rewrittenItems), nextPlaceholderIndex: nextPlaceholderIndex}
        }

        ; if-let/if-let-error/when-let have one binding pair at items[2].
        ; Keep the binding initializer as-is so its placeholder lambda behavior
        ; remains local, but still rewrite outer fn placeholders in the body.
        _RewriteSingleBindingFunctionBodyPlaceholders(expression, parameters, nextPlaceholderIndex, reservedNames) {
            rewrittenItems := [expression.items[1]]

            if (expression.items.Length >= 2)
                rewrittenItems.Push(expression.items[2])

            index := 3
            while (index <= expression.items.Length) {
                nested := _RewriteFunctionBodyPlaceholders(expression.items[index], parameters, nextPlaceholderIndex, reservedNames)
                rewrittenItems.Push(nested.expression)
                nextPlaceholderIndex := nested.nextPlaceholderIndex
                index += 1
            }

            return {expression: SExpression(rewrittenItems), nextPlaceholderIndex: nextPlaceholderIndex}
        }

        EvalInternal(source, env := 0) {
            if !IsObject(env)
                env := _CreateEnvironment()
            if (source is Array) {
                if (source.Length = 1 && source[1] is String)
                    source := source[1]
                else
                    value := _BuildArrayExpression(source)
            }
            if (source is String) {
                value := _GetOrParseExpression(source)
            } else if !(source is Array) {
                throw EvaluationError("Eval expects a source string or expression array.")
            }
            return _Evaluate(value, env)
        }

        _BuildArrayExpression(items) {
            if (items.Length = 1 && items[1] is String)
                return _GetOrParseExpression(items[1])
            formItems := []
            if (items.Length = 0)
                return SExpression(formItems)
            if !(items[1] is String)
                throw EvaluationError("An expression array must start with an operator string.")
            _ValidateOperatorName(items[1])
            if (SubStr(items[1], 1, 1) = LanguageConstants.MarkerPlaceholder)
                formItems.Push(Reader.Read(items[1]))
            else
                formItems.Push(items[1])
            index := 2
            while (index <= items.Length) {
                item := items[index]
                if (item is String && SubStr(item, 1, 1) = LanguageConstants.OpeningParenthesis) {
                    formItems.Push(_GetOrParseExpression(item))
                    index += 1
                    continue
                }
                if ((items[1] = Evaluator._FormLet || items[1] = Evaluator._FormLetSequential)
                    && index = 2 && item is Array) {
                    bindings := []
                    for bindingIndex, bindingItem in item {
                        if Mod(bindingIndex, 2) = 0 {
                            if (bindingItem is Array)
                                bindingItem := _BuildArrayExpression(bindingItem)
                            else if (bindingItem is String
                                && SubStr(bindingItem, 1, 1) = LanguageConstants.OpeningParenthesis)
                                bindingItem := _GetOrParseExpression(bindingItem)
                        }
                        bindings.Push(bindingItem)
                    }
                    formItems.Push(SExpression(bindings))
                    index += 1
                    continue
                }
                if ((items[1] = Evaluator._FormIfLet || items[1] = Evaluator._FormIfLetError)
                    && index = 2 && item is Array) {
                    if (item.Length != 2)
                        throw EvaluationError(items[1] " expression arrays require a [name, value] binding pair.")
                    bindingName := item[1]
                    bindingValue := item[2]
                    if (bindingValue is Array)
                        bindingValue := _BuildArrayExpression(bindingValue)
                    else if (bindingValue is String
                        && SubStr(bindingValue, 1, 1) = LanguageConstants.OpeningParenthesis)
                        bindingValue := _GetOrParseExpression(bindingValue)
                    formItems.Push(SExpression([bindingName, bindingValue]))
                    index += 1
                    continue
                }
                if (items[1] = Evaluator._FormWhenLet && index = 2 && item is Array) {
                    if (item.Length != 2)
                        throw EvaluationError("when-let expression arrays require a [name, value] binding pair.")
                    bindingName := item[1]
                    bindingValue := item[2]
                    if (bindingValue is Array)
                        bindingValue := _BuildArrayExpression(bindingValue)
                    else if (bindingValue is String
                        && SubStr(bindingValue, 1, 1) = LanguageConstants.OpeningParenthesis)
                        bindingValue := _GetOrParseExpression(bindingValue)
                    formItems.Push(SExpression([bindingName, bindingValue]))
                    index += 1
                    continue
                }
                if (items[1] = Evaluator._FormFunc && index = 2 && item is Array) {
                    formItems.Push(SExpression(item))
                    index += 1
                    continue
                }
                if (items[1] = Evaluator._FormCond) {
                    if !(item is Array) || item.Length = 0
                        throw EvaluationError("cond expression arrays require non-empty clause arrays.")
                    clauseItems := []
                    for clauseItem in item {
                        if (clauseItem is Array)
                            clauseItem := _BuildArrayExpression(clauseItem)
                        clauseItems.Push(clauseItem)
                    }
                    formItems.Push(SExpression(clauseItems))
                    index += 1
                    continue
                }
                if (item is Array)
                    item := _BuildArrayExpression(item)
                formItems.Push(item)
                index += 1
            }
            return SExpression(formItems)
        }

        _ValidateOperatorName(value) {
            if (value = "")
                throw EvaluationError("An operator or symbol cannot be empty.")
            for index, char in StrSplit(value) {
                if (_IsWhitespace(char) || _IsPunctuation(char) || char = Chr(34))
                    throw EvaluationError("Invalid operator or symbol: " value)
            }
            if (value = LanguageConstants.TrueLiteral || value = LanguageConstants.NilLiteral
                || RegExMatch(value, "^-?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$"))
                throw EvaluationError("An operator array element must be a symbol, not a number.")
        }

        _Parse(source) {
            try {
                return Reader.Read(source)
            } catch ReadError as err {
                if (err.HasOwnProp("position") && err.HasOwnProp("sourceExpression"))
                    throw EvaluationError(err.detail, source, err,
                        {position: err.position, source: err.sourceExpression})
                throw EvaluationError(err.Message, source, err)
            }
        }

        _CacheExpression(source, expression) {
            if (expressionCacheLimit = 0)
                return
            expressionCache[source] := expression
            expressionCacheOrder.Push(source)
            if (expressionCacheOrder.Length > expressionCacheLimit) {
                expiredSource := expressionCacheOrder.RemoveAt(1)
                expressionCache.Delete(expiredSource)
            }
        }

        _ClearExpressionCache() {
            clearedCount := expressionCacheOrder.Length
            expressionCache := Map()
            expressionCacheOrder := []
            return clearedCount
        }

        _GetOrParseExpression(source) {
            if expressionCache.Has(source)
                return expressionCache[source]
            expression := _Parse(source)
            _CacheExpression(source, expression)
            return expression
        }

        _CreateEnvironment() {
            return _CopyEnvironment(initialContext)
        }

        _CreateInitialContext() {
            context := Map()
            if !IsSet(initialBindings)
                return context
            if !(initialBindings is String)
                throw EvaluationError("Initial bindings must be a source string.")
            parsed := _GetOrParseExpression(initialBindings)
            ; Constructor initialBindings is bootstrap source evaluated once,
            ; so set/fn declarations are the supported initialization model.
            _Evaluate(parsed, context)
            return context
        }

        _Evaluate(expr, env) {
            try {
                return _EvaluateExpression(expr, env)
            } catch as err {
                if (err is EvaluationError) {
                    if !err.HasOwnProp("expr")
                        err.expr := expr
                    if !err.HasOwnProp("position") && IsObject(expr) {
                        if expr.HasOwnProp("position") && expr.HasOwnProp("source")
                            throw EvaluationError(err.Message, err.expr, err, {position: expr.position, source: expr.source})
                    }
                    throw err
                }
                if IsObject(expr) && expr.HasOwnProp("position") && expr.HasOwnProp("source")
                    throw EvaluationError(err.Message, expr, err, {position: expr.position, source: expr.source})
                throw EvaluationError(err.Message, expr, err)
            }
        }

        _EvaluateExpression(expr, env) {
            if (expr is SExpression)
                return _EvaluateForm(expr.items, env)
            return _EvaluateAtom(expr, env)
        }

        _EvaluateAtom(expr, env) {
            if _IsSymbol(expr) {
                lambdaMarker := _GetMarkerText(expr, LanguageConstants.MarkerLambdaCall)
                if (lambdaMarker != "")
                    return _InvokeLambda(_ResolveLambdaCallTarget(lambdaMarker, env), [])
                operatorMarker := _GetMarkerText(expr, LanguageConstants.MarkerZeroArgOperatorCall)
                if (operatorMarker != "")
                    return _Apply(_ResolveZeroArgOperatorTarget(operatorMarker), [])
                if (SubStr(expr.symbol, 1, 1) = LanguageConstants.MarkerOptionalLookup) {
                    path := SubStr(expr.symbol, 2)
                    if (path = "")
                        throw EvaluationError("Optional lookup marker must be followed by a symbol name")
                    try
                        value := _ResolveSymbolPath(env, path)
                    catch EvaluationError
                        return false
                    return _Truthy(value) ? value : false
                }
                return _ResolveSymbolPath(env, expr.symbol)
            }
            return expr
        }

        _EvaluateForm(items, env) {
            if (items.Length = 0)
                return ""
            placeholderCount := _CountDirectPlaceholders(items)
            if (placeholderCount > 0) {
                if _IsPlaceholderSymbol(items[1])
                    throw EvaluationError("Placeholder cannot be used in operator position")
                if (placeholderCount != 1)
                    throw EvaluationError("Shorthand function expects exactly one placeholder: " LanguageConstants.MarkerPlaceholder)
                reservedNames := Map()
                reservedNames.CaseSense := "Off"
                for item in items
                    _CollectExpressionNames(item, reservedNames)
                parameter := "__arg"
                suffix := 1
                while reservedNames.Has(parameter) {
                    parameter := "__arg" suffix
                    suffix += 1
                }
                rewritten := SExpression(_ReplaceDirectPlaceholders(items, parameter))
                return LambdaFunction([parameter], [rewritten], _CopyEnvironment(env))
            }
            head := items[1]
            lambdaMarker := _GetMarkerText(head, LanguageConstants.MarkerLambdaCall)
            if (lambdaMarker != "")
                return _InvokeLambda(_ResolveLambdaCallTarget(lambdaMarker, env), _EvaluateArgs(items, 2, env))
            operatorMarker := _GetMarkerText(head, LanguageConstants.MarkerZeroArgOperatorCall)
            if (operatorMarker != "") {
                if (items.Length > 1)
                    throw EvaluationError(LanguageConstants.MarkerZeroArgOperatorCall " call marker only supports zero-argument operator invocation")
                return _Apply(_ResolveZeroArgOperatorTarget(operatorMarker), [])
            }
            specialForm := _GetSpecialFormName(head)
            if (specialForm != "")
                return _EvaluateSpecialForm(specialForm, items, env)
            if _IsSymbol(head) {
                try op := _Lookup(env, head.symbol)
                catch EvaluationError
                    op := head.symbol
            } else if (head is String) {
                op := head
            } else
                op := _Evaluate(head, env)
            if (op is LambdaFunction)
                throw EvaluationError("Lambda values must be invoked with @")
            args := []
            index := 2
            while (index <= items.Length) {
                args.Push(_Evaluate(items[index], env))
                index += 1
            }
            return _Apply(op, args)
        }

        _GetMarkerText(value, marker) {
            if _IsSymbol(value)
                return SubStr(value.symbol, 1, 1) = marker ? value.symbol : ""
            if (value is String)
                return SubStr(value, 1, 1) = marker ? value : ""
            return ""
        }

        _ResolveLambdaCallTarget(markerText, env) {
            targetPath := SubStr(markerText, 2)
            if (targetPath = "")
                throw EvaluationError(LanguageConstants.MarkerLambdaCall " call marker must be followed by a lambda name")
            target := _ResolveSymbolPath(env, targetPath)
            if !(target is LambdaFunction)
                throw EvaluationError(LanguageConstants.MarkerLambdaCall " call target must resolve to a func value")
            return target
        }

        _ResolveZeroArgOperatorTarget(markerText) {
            targetPath := SubStr(markerText, 2)
            if (targetPath = "")
                throw EvaluationError(LanguageConstants.MarkerZeroArgOperatorCall " call marker must be followed by an operator name")
            if !builtins.Has(targetPath)
                throw EvaluationError(LanguageConstants.MarkerZeroArgOperatorCall " call target must resolve to an operator name")
            return targetPath
        }

        _EvaluateArgs(items, startIndex, env) {
            args := []
            index := startIndex
            while (index <= items.Length) {
                args.Push(_Evaluate(items[index], env))
                index += 1
            }
            return args
        }

        _GetSpecialFormName(head) {
            if _IsSymbol(head)
                name := head.symbol
            else if (head is String)
                name := head
            else
                return ""
            return _IsSpecialForm(name) ? name : ""
        }

        _IsSpecialForm(name) {
            return name = Evaluator._FormDefine
                || name = Evaluator._FormIf
                || name = Evaluator._FormIfLet
                || name = Evaluator._FormIfLetError
                || name = Evaluator._FormIfError
                || name = Evaluator._FormCond
                || name = Evaluator._FormWhen
                || name = Evaluator._FormWhenLet
                || name = Evaluator._FormDo
                || name = Evaluator._FormLet
                || name = Evaluator._FormLetSequential
                || name = Evaluator._FormFunc
                || name = Evaluator._FormAnd
                || name = Evaluator._FormOr
                || name = Evaluator._FormNot
                || name = Evaluator._OperatorGet
                || name = Evaluator._FormSet
        }

        _EvaluateSpecialForm(op, items, env) {
            if (op = Evaluator._FormDefine)
                return _EvaluateDefine(items, env)
            if (op = Evaluator._FormIf) {
                _RequireCount(items, 4, Evaluator._FormIf)
                condition := _Evaluate(items[2], env)
                return _Truthy(condition) ? _Evaluate(items[3], env) : _Evaluate(items[4], env)
            }
            if (op = Evaluator._FormIfLet)
                return _EvaluateIfLet(items, env)
            if (op = Evaluator._FormIfLetError)
                return _EvaluateIfLetError(items, env)
            if (op = Evaluator._FormIfError) {
                _RequireCount(items, 3, Evaluator._FormIfError)
                try
                    return _Evaluate(items[2], env)
                catch
                    return _Evaluate(items[3], env)
            }
            if (op = Evaluator._FormCond)
                return _EvaluateCond(items, env)
            if (op = Evaluator._FormWhen) {
                _RequireAtLeast(items, 2, Evaluator._FormWhen)
                condition := _Evaluate(items[2], env)
                if !_Truthy(condition)
                    return false
                result := false
                index := 3
                while (index <= items.Length) {
                    result := _Evaluate(items[index], env)
                    index += 1
                }
                return result
            }
            if (op = Evaluator._FormWhenLet)
                return _EvaluateWhenLet(items, env)
            if (op = Evaluator._FormDo)
                return _EvaluateBody(items, 2, env)
            if (op = Evaluator._FormLet)
                return _EvaluateLet(items, env)
            if (op = Evaluator._FormLetSequential)
                return _EvaluateLetSequential(items, env)
            if (op = Evaluator._FormFunc)
                return _EvaluateFunc(items, env)
            if (op = Evaluator._FormAnd) {
                result := true
                for index, item in items {
                    if (index = 1)
                        continue
                    result := _Evaluate(item, env)
                    if !_Truthy(result)
                        return result
                }
                return result
            }
            if (op = Evaluator._FormOr) {
                result := false
                for index, item in items {
                    if (index = 1)
                        continue
                    if _IsSymbol(item) && _GetMarkerText(item, LanguageConstants.MarkerLambdaCall) = ""
                        && _GetMarkerText(item, LanguageConstants.MarkerZeroArgOperatorCall) = "" {
                        try {
                            value := _EvaluateAtom(item, env)
                        } catch EvaluationError {
                            if (index = items.Length)
                                throw
                            continue
                        }
                    } else
                        value := _Evaluate(item, env)
                    result := value
                    if _Truthy(value)
                        return value
                }
                return result
            }
            if (op = Evaluator._FormNot) {
                _RequireCount(items, 2, Evaluator._FormNot)
                condition := _Evaluate(items[2], env)
                return !_Truthy(condition)
            }
            if (op = Evaluator._OperatorGet) {
                if (items.Length != 3)
                    throw EvaluationError(op " expects a value, a key/path")
                target := _Evaluate(items[2], env)
                path := _Evaluate(items[3], env)
                return _GetPath(target, path)
            }
            if (op = Evaluator._FormSet)
                return _EvaluateSet(items, env)
            throw EvaluationError("Unknown special form: " op)
        }

        _EvaluateBody(items, startIndex, env) {
            result := false
            index := startIndex
            while (index <= items.Length) {
                result := _Evaluate(items[index], env)
                index += 1
            }
            return result
        }

        _EvaluateIfLet(items, env) {
            op := Evaluator._FormIfLet
            _RequireCount(items, 4, op)
            binding := items[2]
            if !(binding is SExpression) || binding.items.Length != 2
                throw EvaluationError(op " expects a (name value) binding pair")

            name := _GetBindingName(binding.items[1], op)
            value := _Evaluate(binding.items[2], env)
            if _Truthy(value) {
                scope := _CopyEnvironment(env)
                _AddEnvironmentValue(scope, name, value)
                return _Evaluate(items[3], scope)
            }
            return _Evaluate(items[4], env)
        }

        _EvaluateIfLetError(items, env) {
            op := Evaluator._FormIfLetError
            _RequireCount(items, 4, op)
            binding := items[2]
            if !(binding is SExpression) || binding.items.Length != 2
                throw EvaluationError(op " expects a (name value) binding pair")

            name := _GetBindingName(binding.items[1], op)
            try
                value := _Evaluate(binding.items[2], env)
            catch
                value := false

            if _Truthy(value) {
                scope := _CopyEnvironment(env)
                _AddEnvironmentValue(scope, name, value)
                return _Evaluate(items[3], scope)
            }
            return _Evaluate(items[4], env)
        }

        _EvaluateWhenLet(items, env) {
            op := Evaluator._FormWhenLet
            _RequireAtLeast(items, 2, op)
            binding := items[2]
            if !(binding is SExpression) || binding.items.Length != 2
                throw EvaluationError(op " expects a (name value) binding pair")

            name := _GetBindingName(binding.items[1], op)
            value := _Evaluate(binding.items[2], env)
            if !_Truthy(value)
                return false

            scope := _CopyEnvironment(env)
            _AddEnvironmentValue(scope, name, value)
            return _EvaluateBody(items, 3, scope)
        }

        _EvaluateLet(items, env) {
            _RequireAtLeast(items, 2, Evaluator._FormLet)
            bindings := items[2]
            if !(bindings is SExpression)
                throw EvaluationError(Evaluator._FormLet " expects a binding list")

            names := []
            values := []
            bindingItems := bindings.items
            if (Mod(bindingItems.Length, 2) != 0)
                throw EvaluationError(Evaluator._FormLet " expects alternating names and values")

            index := 1
            while (index <= bindingItems.Length) {
                nameExpr := bindingItems[index]
                valueExpr := bindingItems[index + 1]
                if (nameExpr is SExpression)
                    throw EvaluationError(Evaluator._FormLet " expects alternating names and values")
                name := _GetBindingName(nameExpr, Evaluator._FormLet)
                for existingName in names {
                    if (existingName = name)
                        throw EvaluationError(Evaluator._FormLet " binding names must be unique: " name)
                }
                names.Push(name)
                values.Push(_Evaluate(valueExpr, env))
                index += 2
            }

            scope := _CopyEnvironment(env)
            for index, name in names
                _AddEnvironmentValue(scope, name, values[index])
            return _EvaluateBody(items, 3, scope)
        }

        _EvaluateLetSequential(items, env) {
            op := Evaluator._FormLetSequential
            _RequireAtLeast(items, 2, op)
            bindings := items[2]
            if !(bindings is SExpression)
                throw EvaluationError(op " expects a binding list")
            bindingItems := bindings.items
            if (Mod(bindingItems.Length, 2) != 0)
                throw EvaluationError(op " expects alternating names and values")

            scope := env
            index := 1
            while (index <= bindingItems.Length) {
                nameExpr := bindingItems[index]
                if (nameExpr is SExpression)
                    throw EvaluationError(op " expects alternating names and values")
                name := _GetBindingName(nameExpr, op)
                value := _Evaluate(bindingItems[index + 1], scope)
                ; Initializers run in the preceding scope. Closures already
                ; capture snapshots, so subsequent bindings can reuse the copy.
                if (index = 1)
                    scope := _CopyEnvironment(scope)
                _AddEnvironmentValue(scope, name, value)
                index += 2
            }
            if (bindingItems.Length = 0)
                scope := _CopyEnvironment(env)
            return _EvaluateBody(items, 3, scope)
        }

        _EvaluateFunc(items, env) {
            _RequireAtLeast(items, 3, Evaluator._FormFunc)
            parameterForm := items[2]
            if !(parameterForm is SExpression)
                throw EvaluationError(Evaluator._FormFunc " expects a parameter list")
            variadic := parameterForm.HasOwnProp("variadic") && parameterForm.variadic

            parameters := []
            for parameter in parameterForm.items {
                name := _GetBindingName(parameter, Evaluator._FormFunc)
                for existingName in parameters {
                    if (existingName = name)
                        throw EvaluationError(Evaluator._FormFunc " parameter names must be unique: " name)
                }
                parameters.Push(name)
            }
            body := []
            nextPlaceholderIndex := 1
            reservedNames := Map()
            reservedNames.CaseSense := "Off"
            _CollectExpressionNames(SExpression(items), reservedNames)
            index := 3
            while (index <= items.Length) {
                rewritten := _RewriteFunctionBodyPlaceholders(items[index], parameters, nextPlaceholderIndex, reservedNames)
                body.Push(rewritten.expression)
                nextPlaceholderIndex := rewritten.nextPlaceholderIndex
                index += 1
            }
            return LambdaFunction(parameters, body, _CopyEnvironment(env), variadic)
        }

        _EvaluateDefine(items, env) {
            op := Evaluator._FormDefine
            _RequireCount(items, 3, op)
            name := _GetBindingName(items[2], op)
            if builtinOperators.Has(name)
                throw EvaluationError("Operator already exists as built-in: " name)
            if (builtins.Has(name) && !namedFunctionOperators.Has(name))
                throw EvaluationError("Named function conflicts with existing operator: " name)
            lambda := _Evaluate(items[3], env)
            if !(lambda is LambdaFunction)
                throw EvaluationError(op " expects a func value")
            callback := (args*) => _InvokeLambda(lambda, args)
            if namedFunctionOperators.Has(name)
                builtins[name] := (args) => callback.Call(args*)
            else
                _RegisterOperatorBinding(name, callback)
            namedFunctionOperators[name] := true
            return false
        }

        _GetBindingName(nameExpr, op) {
            if _IsSymbol(nameExpr)
                name := nameExpr.symbol
            else if (nameExpr is String)
                name := nameExpr
            else
                throw EvaluationError(op " binding name must be a string or symbol")

            if (name = "" || InStr(name, LanguageConstants.PathSeparator))
                throw EvaluationError(op " binding name must be non-empty and cannot contain a dot")
            for char in StrSplit(name) {
                if (_IsWhitespace(char) || _IsPunctuation(char) || char = Chr(34))
                    throw EvaluationError(op " binding name is invalid: " name)
            }
            return name
        }

        _EvaluateCond(items, env) {
            index := 2
            while (index <= items.Length) {
                clause := items[index]
                if !(clause is SExpression) || clause.items.Length = 0
                    throw EvaluationError(Evaluator._FormCond " expects each clause to contain a test")

                test := _Evaluate(clause.items[1], env)
                if _Truthy(test) {
                    if (clause.items.Length = 1)
                        return test
                    bodyIndex := 2
                    result := false
                    while (bodyIndex <= clause.items.Length) {
                        result := _Evaluate(clause.items[bodyIndex], env)
                        bodyIndex += 1
                    }
                    return result
                }
                index += 1
            }
            return false
        }

        _EvaluateSet(items, env) {
            if !(env is Map) && !(IsObject(env) && Type(env) = "Object")
                throw EvaluationError(Evaluator._FormSet " requires a Map or object context")
            index := 2
            while (index <= items.Length) {
                binding := items[index]
                if !(binding is SExpression) || binding.items.Length != 2
                    throw EvaluationError(Evaluator._FormSet " expects each binding to contain a name and one value expression")

                name := _GetBindingName(binding.items[1], Evaluator._FormSet)

                value := _Evaluate(binding.items[2], env)
                if (value is LambdaFunction && builtinOperators.Has(name))
                    throw EvaluationError("Cannot override built-in operator name: " name)
                if (env is Map)
                    env[name] := value
                else
                    env.%name% := value
                index += 1
            }
            return false
        }

        _CopyEnvironment(env) {
            if !(env is Map) && !(IsObject(env) && Type(env) = "Object")
                throw EvaluationError("Environment must be a Map or object")
            copy := Map()
            if (env is Map) {
                for name, value in env
                    copy[name] := value
            } else {
                for name in ObjOwnProps(env)
                    copy[name] := env.%name%
            }
            return copy
        }

        _AddEnvironmentValue(env, name, value) {
            env[name] := value
        }

        _Apply(op, args) {
            if (op is LambdaFunction)
                return _InvokeLambda(op, args)
            if !(op is String)
                throw OperatorInvocationError("Operator must be a string, got " Type(op))
            if !builtins.Has(op)
                throw UnknownOperatorError("Unknown operator: " op)
            return builtins[op](args)
        }


        _RegisterCustomOperators(operatorsToRegister := unset) {
            if !IsSet(operatorsToRegister)
                return
            if !(operatorsToRegister is Map)
                throw OperatorRegistrationError("Custom operators must be provided as a Map of symbol to callback.")
            for symbol, fnOrName in operatorsToRegister
                _RegisterOperatorBinding(symbol, fnOrName)
        }

        _RegisterOperatorBinding(symbol, fnOrName) {
            if !(symbol is String)
                throw OperatorRegistrationError("Operator symbol must be a string.")
            _ValidateOperatorName(symbol)
            if builtinOperators.Has(symbol)
                throw OperatorRegistrationError("Operator already exists as built-in: " symbol)
            if builtins.Has(symbol)
                throw OperatorRegistrationError("Operator already exists: " symbol)

            if (fnOrName is String) {
                try callback := Func(fnOrName)
                catch as err
                    throw OperatorRegistrationError("Operator function was not found: " fnOrName, symbol, err)
            } else
                callback := fnOrName

            if !IsObject(callback) || !HasMethod(callback, "Call")
                throw OperatorRegistrationError("Operator callback must be callable.")

            ; Custom operator callbacks accept evaluated arguments directly.
            builtins[symbol] := (args) => callback.Call(args*)
        }

        _InvokeLambda(function, args) {
            requiredCount := function.parameters.Length - (function.variadic ? 1 : 0)
            if ((!function.variadic && args.Length != requiredCount) || (function.variadic && args.Length < requiredCount))
                throw EvaluationError("func expects " (function.variadic ? "at least " requiredCount : requiredCount) " argument(s)")
            scope := _CopyEnvironment(function.environment)
            index := 1
            while (index <= requiredCount) {
                _AddEnvironmentValue(scope, function.parameters[index], args[index])
                index += 1
            }
            if function.variadic {
                rest := []
                while (index <= args.Length) {
                    rest.Push(args[index])
                    index += 1
                }
                _AddEnvironmentValue(scope, function.parameters[function.parameters.Length], rest)
            }
            result := false
            for expression in function.body
                result := _Evaluate(expression, scope)
            return result
        }

        _BuiltinAdd(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorAdd)
            value := 0
            for index, item in args
                value += _Number(item, Evaluator._OperatorAdd, "argument " index)
            return value
        }

        _BuiltinSubtract(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorSubtract)
            value := _Number(args[1], Evaluator._OperatorSubtract, "argument 1")
            if (args.Length = 1)
                return -value
            index := 2
            while (index <= args.Length) {
                value -= _Number(args[index], Evaluator._OperatorSubtract, "argument " index)
                index += 1
            }
            return value
        }

        _BuiltinMultiply(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorMultiply)
            value := 1
            for index, item in args
                value *= _Number(item, Evaluator._OperatorMultiply, "argument " index)
            return value
        }

        _BuiltinDivide(args) {
            _RequireAtLeast(args, 2, Evaluator._OperatorDivide)
            value := _Number(args[1], Evaluator._OperatorDivide, "argument 1")
            index := 2
            while (index <= args.Length) {
                divisor := _Number(args[index], Evaluator._OperatorDivide, "argument " index)
                if (divisor = 0)
                    throw EvaluationError("Division by zero")
                value /= divisor
                index += 1
            }
            return value
        }

        _BuiltinModulo(args) {
            _RequireCount(args, 2, Evaluator._OperatorModulo)
            return Mod(
                _Number(args[1], Evaluator._OperatorModulo, "argument 1"),
                _Number(args[2], Evaluator._OperatorModulo, "argument 2")
            )
        }

        _BuiltinFloor(args) {
            _RequireCount(args, 1, Evaluator._OperatorFloor)
            return Floor(_Number(args[1], Evaluator._OperatorFloor, "value"))
        }

        _BuiltinCeil(args) {
            _RequireCount(args, 1, Evaluator._OperatorCeil)
            return Ceil(_Number(args[1], Evaluator._OperatorCeil, "value"))
        }

        _BuiltinRound(args) {
            if (args.Length < 1 || args.Length > 2)
                throw EvaluationError(Evaluator._OperatorRound " expects 1 or 2 arguments")
            value := _Number(args[1], Evaluator._OperatorRound, "value")
            digits := args.Length = 2 ? _RequireInteger(args[2], Evaluator._OperatorRound, "digits") : 0
            return Round(value, digits) + 0
        }

        _BuiltinAbs(args) {
            _RequireCount(args, 1, Evaluator._OperatorAbs)
            return Abs(_Number(args[1], Evaluator._OperatorAbs, "value"))
        }

        _BuiltinSqrt(args) {
            _RequireCount(args, 1, Evaluator._OperatorSqrt)
            return Sqrt(_Number(args[1], Evaluator._OperatorSqrt, "value"))
        }

        _BuiltinPow(args) {
            _RequireCount(args, 2, Evaluator._OperatorPow)
            return _Number(args[1], Evaluator._OperatorPow, "base") ** _Number(args[2], Evaluator._OperatorPow, "exponent")
        }

        _BuiltinMin(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorMin)
            value := _Number(args[1], Evaluator._OperatorMin, "argument 1")
            index := 2
            while (index <= args.Length) {
                value := Min(value, _Number(args[index], Evaluator._OperatorMin, "argument " index))
                index += 1
            }
            return value
        }

        _BuiltinMax(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorMax)
            value := _Number(args[1], Evaluator._OperatorMax, "argument 1")
            index := 2
            while (index <= args.Length) {
                value := Max(value, _Number(args[index], Evaluator._OperatorMax, "argument " index))
                index += 1
            }
            return value
        }

        _BuiltinNow(args) {
            _RequireCount(args, 0, Evaluator._OperatorNow)
            return _FormatUtcDate(A_NowUTC)
        }

        _BuiltinDateAdd(args) {
            _RequireCount(args, 3, Evaluator._OperatorDateAdd)
            date := _ParseUtcDate(args[1], Evaluator._OperatorDateAdd)
            amount := _Number(args[2], Evaluator._OperatorDateAdd, "amount")
            unit := _DateUnit(args[3], Evaluator._OperatorDateAdd)
            return _FormatUtcDate(DateAdd(date.timestamp, amount, unit), date.fraction)
        }

        _BuiltinDateDiff(args) {
            _RequireCount(args, 3, Evaluator._OperatorDateDiff)
            first := _ParseUtcDate(args[1], Evaluator._OperatorDateDiff)
            second := _ParseUtcDate(args[2], Evaluator._OperatorDateDiff)
            unit := _DateUnit(args[3], Evaluator._OperatorDateDiff)
            seconds := DateDiff(first.timestamp, second.timestamp, "Seconds")
            fractionOrder := StrCompare(RTrim(first.fraction, "0"), RTrim(second.fraction, "0"), true)
            if (seconds > 0 && fractionOrder < 0)
                seconds -= 1
            else if (seconds < 0 && fractionOrder > 0)
                seconds += 1
            unitLetter := StrLower(SubStr(unit, 1, 1))
            divisor := unitLetter = "d" ? 86400 : unitLetter = "h" ? 3600 : unitLetter = "m" ? 60 : 1
            return (seconds < 0 ? -1 : 1) * Floor(Abs(seconds) / divisor)
        }

        _BuiltinFormatDate(args) {
            if (args.Length < 1 || args.Length > 2)
                throw EvaluationError(Evaluator._OperatorFormatDate " expects 1 or 2 arguments")
            date := _ParseUtcDate(args[1], Evaluator._OperatorFormatDate)
            format := args.Length = 2 ? _RequireString(args[2], Evaluator._OperatorFormatDate, "format") : ""
            if (StrLen(format) > 2000)
                throw EvaluationError(Evaluator._OperatorFormatDate " format exceeds 2000 characters")
            return FormatTime(date.timestamp, format)
        }

        _BuiltinUnixTimestamp(args) {
            _RequireCount(args, 1, Evaluator._OperatorUnixTimestamp)
            date := _ParseUtcDate(args[1], Evaluator._OperatorUnixTimestamp)
            return DateDiff(date.timestamp, "19700101000000", "Seconds")
        }

        _BuiltinFromUnixTimestamp(args) {
            _RequireCount(args, 1, Evaluator._OperatorFromUnixTimestamp)
            seconds := _RequireInteger(args[1], Evaluator._OperatorFromUnixTimestamp, "timestamp")
            if (seconds < -11644473600 || seconds > 253402300799)
                throw EvaluationError(Evaluator._OperatorFromUnixTimestamp " timestamp is out of range")
            return _FormatUtcDate(DateAdd("19700101000000", seconds, "Seconds"))
        }

        _ParseUtcDate(value, op) {
            date := _RequireString(value, op, "date")
            if !RegExMatch(date, "^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(?:Z|([+-])(\d{2}):(\d{2})))?$", &parts)
                throw EvaluationError(op " expects a UTC date in YYYY-MM-DD or YYYY-MM-DDTHH:mm:ss[.fraction]Z/offset format")
            timestamp := parts[1] parts[2] parts[3]
            timestamp .= parts[4] = "" ? "000000" : parts[4] parts[5] parts[6]
            try DateDiff(timestamp, "19700101000000", "Seconds")
            catch ValueError
                throw EvaluationError(op " expects a valid UTC date from year 1601 onward")
            if (parts[8] != "") {
                hours := parts[9] + 0
                minutes := parts[10] + 0
                if (hours > 23 || minutes > 59)
                    throw EvaluationError(op " expects a valid UTC offset")
                offset := (hours * 60 + minutes) * (parts[8] = "+" ? -1 : 1)
                timestamp := DateAdd(timestamp, offset, "Minutes")
                _ValidateUtcTimestampRange(timestamp)
            }
            return {timestamp: timestamp, fraction: parts[7]}
        }

        _FormatUtcDate(timestamp, fraction := "") {
            _ValidateUtcTimestampRange(timestamp)
            return SubStr(timestamp, 1, 4) "-" SubStr(timestamp, 5, 2) "-" SubStr(timestamp, 7, 2)
                . "T" SubStr(timestamp, 9, 2) ":" SubStr(timestamp, 11, 2) ":" SubStr(timestamp, 13, 2)
                . (fraction = "" ? "" : "." fraction) "Z"
        }

        _ValidateUtcTimestampRange(timestamp) {
            if !RegExMatch(timestamp, "^\d{14}$") || SubStr(timestamp, 1, 4) + 0 < 1601
                throw EvaluationError("UTC date result is out of range")
        }

        _DateUnit(value, op) {
            unit := _RequireString(value, op, "unit")
            if !RegExMatch(unit, "i)^(seconds?|minutes?|hours?|days?)$")
                throw EvaluationError(op " expects seconds, minutes, hours, or days")
            return unit
        }

        _BuiltinEqual(args) {
            _RequireCount(args, 2, Evaluator._OperatorEqual)
            return args[1] = args[2]
        }

        _BuiltinNotEqual(args) {
            _RequireCount(args, 2, Evaluator._OperatorNotEqual)
            return args[1] != args[2]
        }

        _BuiltinLessThan(args) {
            _RequireCount(args, 2, Evaluator._OperatorLessThan)
            return args[1] < args[2]
        }

        _BuiltinLessThanOrEqual(args) {
            _RequireCount(args, 2, Evaluator._OperatorLessThanOrEqual)
            return args[1] <= args[2]
        }

        _BuiltinGreaterThan(args) {
            _RequireCount(args, 2, Evaluator._OperatorGreaterThan)
            return args[1] > args[2]
        }

        _BuiltinGreaterThanOrEqual(args) {
            _RequireCount(args, 2, Evaluator._OperatorGreaterThanOrEqual)
            return args[1] >= args[2]
        }

        _BuiltinNumberType(args) {
            _RequireCount(args, 1, Evaluator._OperatorNumberType)
            return args[1] is Integer || args[1] is Float
        }

        _BuiltinIntegerType(args) {
            _RequireCount(args, 1, Evaluator._OperatorIntegerType)
            return args[1] is Integer
        }

        _BuiltinFloatType(args) {
            _RequireCount(args, 1, Evaluator._OperatorFloatType)
            return args[1] is Float
        }

        _BuiltinStringType(args) {
            _RequireCount(args, 1, Evaluator._OperatorStringType)
            return args[1] is String
        }

        _BuiltinArrayType(args) {
            _RequireCount(args, 1, Evaluator._OperatorArrayType)
            return args[1] is Array
        }

        _BuiltinConcat(args) {
            value := ""
            for item in args
                value .= item
            return value
        }

        _BuiltinJoin(args) {
            _RequireAtLeast(args, 1, Evaluator._OperatorJoin)
            separator := args[1]
            if !(separator is String)
                throw EvaluationError(Evaluator._OperatorJoin " expects a string separator")
            value := ""
            index := 2
            while (index <= args.Length) {
                if (index > 2)
                    value .= separator
                value .= args[index]
                index += 1
            }
            return value
        }

        _BuiltinSplit(args) {
            _RequireCount(args, 2, Evaluator._OperatorSplit)
            text := _RequireString(args[1], Evaluator._OperatorSplit, "text")
            separator := _RequireString(args[2], Evaluator._OperatorSplit, "separator")
            return StrSplit(text, separator)
        }

        _BuiltinArray(args) {
            return args
        }

        _BuiltinDict(args) {
            op := Evaluator._OperatorDict
            if (Mod(args.Length, 2) != 0)
                throw EvaluationError(op " expects alternating key and value arguments")
            result := Map()
            index := 1
            while (index <= args.Length) {
                key := _RequireString(args[index], op, "key")
                result[key] := args[index + 1]
                index += 2
            }
            return result
        }

        _BuiltinFirst(args) {
            _RequireCount(args, 1, Evaluator._OperatorFirst)
            value := args[1]
            if (value is Array) {
                if (value.Length = 0)
                    throw EvaluationError(Evaluator._OperatorFirst " expects a non-empty array")
                return value[1]
            }
            text := _RequireString(value, Evaluator._OperatorFirst, "value")
            if (text = "")
                throw EvaluationError(Evaluator._OperatorFirst " expects a non-empty string")
            return SubStr(text, 1, 1)
        }

        _BuiltinLast(args) {
            _RequireCount(args, 1, Evaluator._OperatorLast)
            value := args[1]
            if (value is Array) {
                if (value.Length = 0)
                    throw EvaluationError(Evaluator._OperatorLast " expects a non-empty array")
                return value[value.Length]
            }
            text := _RequireString(value, Evaluator._OperatorLast, "value")
            if (text = "")
                throw EvaluationError(Evaluator._OperatorLast " expects a non-empty string")
            return SubStr(text, -1)
        }


        _BuiltinLength(args) {
            _RequireCount(args, 1, Evaluator._OperatorLength)
            if (args[1] is Array)
                return args[1].Length
            if (args[1] is Map)
                return args[1].Count
            return StrLen(args[1])
        }

        _BuiltinMatch(args) {
            _RequireCount(args, 2, Evaluator._OperatorMatch)
            return RegExMatch(args[1], args[2]) != 0
        }

        _BuiltinSubstr(args) {
            if (args.Length < 2 || args.Length > 3)
                throw EvaluationError(Evaluator._OperatorSubstr " expects 2 or 3 arguments")
            text := _RequireString(args[1], Evaluator._OperatorSubstr, "text")
            start := _RequireInteger(args[2], Evaluator._OperatorSubstr, "start")
            if (args.Length = 2)
                return SubStr(text, start)
            length := _RequireInteger(args[3], Evaluator._OperatorSubstr, "length")
            return SubStr(text, start, length)
        }

        _BuiltinUpper(args) {
            _RequireCount(args, 1, Evaluator._OperatorUpper)
            return StrUpper(_RequireString(args[1], Evaluator._OperatorUpper, "text"))
        }

        _BuiltinLower(args) {
            _RequireCount(args, 1, Evaluator._OperatorLower)
            return StrLower(_RequireString(args[1], Evaluator._OperatorLower, "text"))
        }

        _BuiltinTrim(args) {
            op := Evaluator._OperatorTrim
            if (args.Length < 1 || args.Length > 2)
                throw EvaluationError(op " expects 1 or 2 arguments")
            text := _RequireString(args[1], op, "text")
            omitChars := args.Length = 2 ? _RequireString(args[2], op, "omit characters") : " `t`r`n"
            return Trim(text, omitChars)
        }

        _BuiltinReplace(args) {
            op := Evaluator._OperatorReplace
            _RequireCount(args, 3, op)
            text := _RequireString(args[1], op, "text")
            search := _RequireString(args[2], op, "search text")
            replacement := _RequireString(args[3], op, "replacement")
            if (search = "")
                throw EvaluationError(op " expects non-empty search text")
            return StrReplace(text, search, replacement, true)
        }

        _BuiltinReplaceRegex(args) {
            op := Evaluator._OperatorReplaceRegex
            _RequireCount(args, 3, op)
            text := _RequireString(args[1], op, "text")
            pattern := _RequireString(args[2], op, "regex pattern")
            replacement := _RequireString(args[3], op, "replacement")
            if (pattern = "")
                throw EvaluationError(op " expects non-empty regex pattern")
            return RegExReplace(text, pattern, replacement)
        }

        _BuiltinStartsWith(args) {
            _RequireCount(args, 2, Evaluator._OperatorStartsWith)
            text := _RequireString(args[1], Evaluator._OperatorStartsWith, "text")
            prefix := _RequireString(args[2], Evaluator._OperatorStartsWith, "prefix")
            return SubStr(text, 1, StrLen(prefix)) == prefix
        }

        _BuiltinEndsWith(args) {
            _RequireCount(args, 2, Evaluator._OperatorEndsWith)
            text := _RequireString(args[1], Evaluator._OperatorEndsWith, "text")
            suffix := _RequireString(args[2], Evaluator._OperatorEndsWith, "suffix")
            return suffix == "" || SubStr(text, -StrLen(suffix)) == suffix
        }

        _BuiltinIndexOf(args) {
            _RequireCount(args, 2, Evaluator._OperatorIndexOf)
            text := _RequireString(args[1], Evaluator._OperatorIndexOf, "text")
            search := _RequireString(args[2], Evaluator._OperatorIndexOf, "search text")
            return InStr(text, search, true)
        }

        _BuiltinLastIndexOf(args) {
            _RequireCount(args, 2, Evaluator._OperatorLastIndexOf)
            text := _RequireString(args[1], Evaluator._OperatorLastIndexOf, "text")
            search := _RequireString(args[2], Evaluator._OperatorLastIndexOf, "search text")
            if (search = "")
                throw EvaluationError(Evaluator._OperatorLastIndexOf " expects non-empty search text")
            return InStr(text, search, true, -1)
        }

        _BuiltinStripPrefix(args) {
            _RequireCount(args, 2, Evaluator._OperatorStripPrefix)
            text := _RequireString(args[1], Evaluator._OperatorStripPrefix, "text")
            prefix := _RequireString(args[2], Evaluator._OperatorStripPrefix, "prefix")
            prefixLen := StrLen(prefix)
            return (SubStr(text, 1, prefixLen) == prefix) ? SubStr(text, prefixLen + 1) : text
        }

        _BuiltinStripSuffix(args) {
            _RequireCount(args, 2, Evaluator._OperatorStripSuffix)
            text := _RequireString(args[1], Evaluator._OperatorStripSuffix, "text")
            suffix := _RequireString(args[2], Evaluator._OperatorStripSuffix, "suffix")
            suffixLen := StrLen(suffix)
            return (suffix != "" && SubStr(text, -suffixLen) == suffix) ? SubStr(text, 1, StrLen(text) - suffixLen) : text
        }

        _BuiltinContains(args) {
            _RequireCount(args, 2, Evaluator._OperatorContains)
            return _Contains(args[1], args[2], Evaluator._OperatorContains)
        }

        _BuiltinSameArray(args) {
            op := Evaluator._OperatorSameArray
            _RequireCount(args, 2, op)
            left := _RequireArray(args[1], op, "left array")
            right := _RequireArray(args[2], op, "right array")
            return _ArraysContainTheSame(left, right)
        }

        _BuiltinSameElements(args) {
            op := Evaluator._OperatorSameElements
            _RequireCount(args, 2, op)
            left := _RequireArray(args[1], op, "left array")
            right := _RequireArray(args[2], op, "right array")
            return _ArraysHaveSameElements(left, right)
        }

        _BuiltinSubset(args) {
            op := Evaluator._OperatorSubset
            _RequireCount(args, 2, op)
            left := _RequireArray(args[1], op, "left array")
            right := _RequireArray(args[2], op, "right array")
            return _ArrayIsSubset(left, right)
        }

        _BuiltinMap(args) {
            _RequireCount(args, 2, Evaluator._OperatorMap)
            source := _RequireArray(args[1], Evaluator._OperatorMap, "array")
            mapper := _RequireLambda(args[2], Evaluator._OperatorMap, "mapper")
            _RequireCallbackArity(mapper, 1, 2, Evaluator._OperatorMap)
            result := []
            for index, item in source
                result.Push(_InvokeUnaryOrIndexedLambda(mapper, item, index, Evaluator._OperatorMap))
            return result
        }

        _BuiltinFilter(args) {
            _RequireCount(args, 2, Evaluator._OperatorFilter)
            source := _RequireArray(args[1], Evaluator._OperatorFilter, "array")
            predicate := _RequireLambda(args[2], Evaluator._OperatorFilter, "predicate")
            _RequireCallbackArity(predicate, 1, 2, Evaluator._OperatorFilter)
            result := []
            for index, item in source {
                if _Truthy(_InvokeUnaryOrIndexedLambda(predicate, item, index, Evaluator._OperatorFilter))
                    result.Push(item)
            }
            return result
        }

        _BuiltinReduce(args) {
            if (args.Length < 2 || args.Length > 3)
                throw EvaluationError(Evaluator._OperatorReduce " expects 2 or 3 arguments")
            source := _RequireArray(args[1], Evaluator._OperatorReduce, "array")
            reducer := _RequireLambda(args[2], Evaluator._OperatorReduce, "reducer")
            _RequireCallbackArity(reducer, 2, 3, Evaluator._OperatorReduce)
            useInitial := args.Length = 3
            if (source.Length = 0 && !useInitial)
                throw EvaluationError(Evaluator._OperatorReduce " expects a non-empty array when initial value is omitted")

            if useInitial {
                accumulator := args[3]
                startIndex := 1
            } else {
                accumulator := source[1]
                startIndex := 2
            }

            index := startIndex
            while (index <= source.Length) {
                accumulator := _InvokeReducerLambda(reducer, accumulator, source[index], index, Evaluator._OperatorReduce)
                index += 1
            }
            return accumulator
        }

        _BuiltinDistinct(args) {
            _RequireCount(args, 1, Evaluator._OperatorDistinct)
            source := _RequireArray(args[1], Evaluator._OperatorDistinct, "array")
            result := []
            if _AllIntegers(source) {
                seen := Map()
                for item in source {
                    if !seen.Has(item) {
                        seen[item] := true
                        result.Push(item)
                    }
                }
                return result
            }
            for item in source {
                duplicate := false
                for existing in result {
                    if _ValuesEqual(existing, item) {
                        duplicate := true
                        break
                    }
                }
                if !duplicate
                    result.Push(item)
            }
            return result
        }

        _GetPath(target, path) {
            parts := StrSplit(path, LanguageConstants.PathSeparator)
            for part in parts
                target := _GetOne(target, part)
            return target
        }

        _GetOne(target, key) {
            if (target is Map) {
                if !target.Has(key)
                    throw EvaluationError("Missing map key: " key)
                return target[key]
            }
            if (target is Array) {
                index := key + 0
                if (index < 1 || index > target.Length || index != Floor(index))
                    throw EvaluationError("Array index out of range: " key)
                return target[index]
            }
            if IsObject(target) {
                if target.HasOwnProp(key)
                    return target.%key%
                throw EvaluationError("Missing object property: " key)
            }
            throw EvaluationError("Cannot get key from a non-object value")
        }

        _LookupPathRoot(env, path) {
            parts := StrSplit(path, LanguageConstants.PathSeparator)
            return _Lookup(env, parts[1])
        }

        _ResolveSymbolPath(env, path) {
            if InStr(path, LanguageConstants.PathSeparator) {
                value := _LookupPathRoot(env, path)
                tail := _PathTail(path)
                return (tail = "") ? value : _GetPath(value, tail)
            }
            return _Lookup(env, path)
        }

        _PathTail(path) {
            parts := StrSplit(path, LanguageConstants.PathSeparator)
            if (parts.Length = 1)
                return ""
            tail := parts[2]
            index := 3
            while (index <= parts.Length) {
                tail .= LanguageConstants.PathSeparator parts[index]
                index += 1
            }
            return tail
        }

        _Lookup(env, name) {
            if (env is Map) {
                if env.Has(name)
                    return env[name]
            } else if IsObject(env) && env.HasOwnProp(name)
                return env.%name%
            throw EvaluationError("Variable is not present: " name)
        }

        _Contains(collection, value, op := Evaluator._OperatorContains) {
            if (collection is Array) {
                for item in collection
                    if _ValuesEqual(item, value)
                        return true
                return false
            }
            if (collection is Map)
                return collection.Has(value)
            if (collection is String)
                return InStr(collection, value) != 0
            throw EvaluationError(op " expects an array, map, or string")
        }

        _ValuesEqual(left, right) {
            if IsObject(left) || IsObject(right)
                return left == right
            return left = right
        }

        _ArraysContainTheSame(left, right) {
            if (left.Length != right.Length)
                return false
            index := 1
            while (index <= left.Length) {
                leftItem := left[index]
                rightItem := right[index]
                if !_CollectionValueEqual(leftItem, rightItem)
                    return false
                index += 1
            }
            return true
        }

        _ArraysHaveSameElements(left, right) {
            if (left.Length != right.Length)
                return false
            if _AllIntegers(left) && _AllIntegers(right)
                return _IntegerArrayIsSubset(left, right)
            usedRightIndexes := Map()
            for leftItem in left {
                foundMatch := false
                for rightIndex, rightItem in right {
                    if usedRightIndexes.Has(rightIndex)
                        continue
                    if _CollectionValueEqual(leftItem, rightItem) {
                        usedRightIndexes[rightIndex] := true
                        foundMatch := true
                        break
                    }
                }
                if !foundMatch
                    return false
            }
            return true
        }

        _CollectionValueEqual(left, right) {
            if (left is Array || right is Array) {
                if !(left is Array) || !(right is Array)
                    return false
                return _ArraysContainTheSame(left, right)
            }
            return _ValuesEqual(left, right)
        }

        _ArrayIsSubset(left, right) {
            if (left.Length > right.Length)
                return false
            if _AllIntegers(left) && _AllIntegers(right)
                return _IntegerArrayIsSubset(left, right)
            usedRightIndexes := Map()
            for leftItem in left {
                foundMatch := false
                for rightIndex, rightItem in right {
                    if usedRightIndexes.Has(rightIndex)
                        continue
                    if _CollectionValueEqual(leftItem, rightItem) {
                        usedRightIndexes[rightIndex] := true
                        foundMatch := true
                        break
                    }
                }
                if !foundMatch
                    return false
            }
            return true
        }

        ; Integer Map keys have the same equality semantics as _ValuesEqual.
        ; Other values retain the general comparison path, including arrays.
        _AllIntegers(items) {
            for item in items
                if !(item is Integer)
                    return false
            return true
        }

        _IntegerArrayIsSubset(left, right) {
            counts := Map()
            for item in right
                counts[item] := counts.Has(item) ? counts[item] + 1 : 1
            for item in left {
                if !counts.Has(item) || counts[item] = 0
                    return false
                counts[item] -= 1
            }
            return true
        }

        _RequireArray(value, op, argumentName) {
            if !(value is Array)
                throw EvaluationError(op " expects " argumentName " to be an array")
            return value
        }

        _RequireLambda(value, op, argumentName) {
            if !(value is LambdaFunction)
                throw EvaluationError(op " expects " argumentName " to be a func value")
            return value
        }

        _RequireCallbackArity(function, minimum, maximum, op) {
            arity := function.parameters.Length
            if (arity != minimum && arity != maximum)
                throw EvaluationError(op " callback must accept " minimum " or " maximum " parameters")
        }

        _InvokeUnaryOrIndexedLambda(function, value, index, op) {
            arity := function.parameters.Length
            if (arity = 1)
                return _InvokeLambda(function, [value])
            if (arity = 2)
                return _InvokeLambda(function, [value, index])
            throw EvaluationError(op " callback must accept 1 or 2 parameters")
        }

        _InvokeReducerLambda(function, accumulator, value, index, op) {
            arity := function.parameters.Length
            if (arity = 2)
                return _InvokeLambda(function, [accumulator, value])
            if (arity = 3)
                return _InvokeLambda(function, [accumulator, value, index])
            throw EvaluationError(op " callback must accept 2 or 3 parameters")
        }

        _Number(value, op := "", argumentName := "value") {
            if !IsNumber(value)
                throw EvaluationError(op != "" ? op " expects " argumentName " to be a number" : "Expected a number")
            return value + 0
        }

        _RequireString(value, op, argumentName) {
            if !(value is String)
                throw EvaluationError(op " expects " argumentName " to be a string")
            return value
        }

        _RequireInteger(value, op, argumentName) {
            if !IsNumber(value) || value != Floor(value)
                throw EvaluationError(op " expects " argumentName " to be an integer")
            return value + 0
        }

        _Truthy(value) => value ? true : false

        _RequireCount(args, count, op) {
            if (args.Length != count)
                throw EvaluationError(op " expects " count " argument(s)")
        }

        _RequireAtLeast(args, count, op) {
            if (args.Length < count)
                throw EvaluationError(op " expects at least " count " argument(s)")
        }

        Evaluate(interpreter, source, env := 0) => EvalInternal(source, env)
        CleanCache(interpreter) => _ClearExpressionCache()
    }
}

