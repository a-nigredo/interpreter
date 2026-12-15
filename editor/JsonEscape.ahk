; JSON escapes use backslashes, which are literal characters in AutoHotkey.
JsonEscape(text) {
    result := ""
    for char in StrSplit(text) {
        code := Ord(char)
        if (code < 32)
            result .= "\u" Format("{:04X}", code)
        else if (char = '"' || code = 92)
            result .= "\" char
        else
            result .= char
    }
    return result
}
