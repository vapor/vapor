#if Compression
extension ServerConfiguration {
    /// Supported HTTP decompression options.
    public struct RequestDecompressionConfiguration: Sendable {
        /// Maximum permitted expansion of a compressed request body.
        public var limit: DecompressionLimit

        /// Configures request decompression. Register ``RequestDecompressionMiddleware`` to apply it.
        /// - Parameter limit: The decompression limit. Defaults to a 25:1 expansion ratio.
        public init(limit: DecompressionLimit = .ratio(25)) {
            self.limit = limit
        }

        /// Bounds the expanded body independently of a route's body collection limit.
        public struct DecompressionLimit: Sendable, Equatable {
            enum Storage: Sendable, Equatable {
                case none
                case size(Int)
                case ratio(Int)
            }

            let storage: Storage

            /// No decompression limit. Body collection still respects the route's maximum size.
            public static let none = Self(storage: .none)

            /// Maximum number of decompressed bytes, including for streaming requests.
            public static func size(_ bytes: Int) -> Self {
                precondition(bytes >= 0, "Decompression size must be nonnegative")
                return Self(storage: .size(bytes))
            }

            /// Maximum expansion relative to compressed bytes received. For uneven compression,
            /// the decoder can read ahead until it has queued 64 KiB or reached the end of the body.
            /// A prefix that still exceeds the ratio at that point is rejected.
            public static func ratio(_ ratio: Int) -> Self {
                precondition(ratio > 0, "Decompression ratio must be positive")
                return Self(storage: .ratio(ratio))
            }

            func exceeded(compressed: Int, decompressed: Int) -> Bool {
                switch self.storage {
                case .none: false
                case .size(let maximum): decompressed > maximum
                case .ratio(let ratio):
                    // Overflow means the permitted expansion exceeds any representable body size.
                    if case (let maximum, false) = compressed.multipliedReportingOverflow(by: ratio) {
                        decompressed > maximum
                    } else {
                        false
                    }
                }
            }
        }
    }
}

#endif
