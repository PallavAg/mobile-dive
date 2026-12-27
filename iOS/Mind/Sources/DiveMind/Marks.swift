/// The marks of the model's own frame, like <|im_end|>, </think> and <tool_call>. All
/// of them begin with "<", and nobody but the model may write one.
enum Marks {
    /// Everybody else's words, with a space after each "<" so that none is left.
    /// It goes by scalars: some signs join with the "<" behind them to one
    /// character, and a search for "<" would miss that one.
    static func broken(_ text: String) -> String {
        var plain = String.UnicodeScalarView()
        for sign in text.unicodeScalars {
            plain.append(sign)
            if sign == "<" { plain.append(" ") }
        }
        return String(plain)
    }
}
