#if OpenAPI
extension String {
    /// Component keys must match `^[a-zA-Z0-9\.\-_]+$`, so anything else in user-provided
    /// parts (type names, formats) is replaced with `-`
    var componentKeySafe: String {
        String(map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "-" })
    }
}
#endif
