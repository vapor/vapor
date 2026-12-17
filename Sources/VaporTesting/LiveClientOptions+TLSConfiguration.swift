import NIOSSL
import SwiftASN1
public import X509

extension LiveClientOptions {
    /// How a live test client verifies the server and identifies itself over TLS.
    ///
    /// To trust a self-signed server, supply its certificate as the only trust root.
    /// The client still verifies the hostname.
    ///
    /// ```swift
    /// let options = LiveClientOptions(tls: .init(trustRoots: [serverCertificate]))
    /// ```
    public struct TLSConfiguration: Sendable {
        /// The only certificates to trust as roots. Use `nil` for the system trust store.
        public var trustRoots: [Certificate]?
        /// The identity to present if the server requests a client certificate.
        public var identity: Identity?

        public init(trustRoots: [Certificate]? = nil, identity: Identity? = nil) {
            self.trustRoots = trustRoots
            self.identity = identity
        }

        /// A client certificate and its private key for mutual TLS.
        public struct Identity: Sendable {
            public var certificate: Certificate
            public var privateKey: Certificate.PrivateKey
            /// Intermediate certificates in order from the leaf's issuer towards the root.
            public var intermediates: [Certificate]

            public init(certificate: Certificate, privateKey: Certificate.PrivateKey, intermediates: [Certificate] = []) {
                self.certificate = certificate
                self.privateKey = privateKey
                self.intermediates = intermediates
            }
        }
    }
}

extension LiveClientOptions.TLSConfiguration {
    func makeNIOSSLConfiguration() throws -> NIOSSL.TLSConfiguration {
        func convert(_ certificate: Certificate) throws -> NIOSSLCertificate {
            try NIOSSLCertificate(bytes: certificate.serializeAsPEM().derBytes, format: .der)
        }

        var configuration = NIOSSL.TLSConfiguration.makeClientConfiguration()
        if let trustRoots = self.trustRoots {
            configuration.trustRoots = .certificates(try trustRoots.map(convert))
        }
        if let identity = self.identity {
            let chain = [identity.certificate] + identity.intermediates
            configuration.certificateChain = try chain.map {
                .certificate(try convert($0))
            }
            configuration.privateKey = .privateKey(try NIOSSLPrivateKey(bytes: identity.privateKey.serializeAsPEM().derBytes, format: .der))
        }
        return configuration
    }
}
