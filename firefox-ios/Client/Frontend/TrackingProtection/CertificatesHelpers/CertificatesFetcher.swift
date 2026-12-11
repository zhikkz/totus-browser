// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Security
import CryptoKit
import X509
import SwiftASN1
import Common

/// Decodes DER-encoded bytes into a parsed `Certificate`. Injectable so tests can drive the
/// error branch of `CertificatesHandler.handleCertificates()` without needing a malformed
/// `SecCertificate` (which the Security framework won't produce).
protocol CertificateDecoding {
    func decodeCertificate(from derBytes: Data) throws -> Certificate
}

struct DefaultCertificateDecoder: CertificateDecoding {
    func decodeCertificate(from derBytes: Data) throws -> Certificate {
        try Certificate(derEncoded: Array(derBytes))
    }
}

/// Fetches the certificate chain served by a URL by driving a `URLSession` and capturing the
/// server trust from the authentication challenge.
final class CertificatesFetcher {
    private let configuration: URLSessionConfiguration
    private let logger: Logger
#if TOTUS
    // TOTUS: the proxy, cookies and User-Agent of the tab whose page the connection details are for; without them,
    // a proxy that cannot be reached.
    private var totusSetup: TotusTabRequestSetup?
#endif

    /// - Parameters:
    ///   - configuration: `URLSessionConfiguration` used to build the session. Tests can supply a
    ///     configuration wired to a `URLProtocol` stub to avoid real network calls.
    ///   - logger: Logger used to record data-task failures. Defaults to `DefaultLogger.shared`.
    init(configuration: URLSessionConfiguration = .ephemeral,
         logger: Logger = DefaultLogger.shared) {
        self.configuration = configuration
        self.logger = logger
    }

#if TOTUS
    /// TOTUS: prepares the requests for the tab of `context`, with its proxy, cookies, cache and User-Agent.
    @MainActor
    func totusPrepare(for context: TotusTabRequestContext, requests: TotusTabRequests = .shared) async {
        totusSetup = await requests.configure(configuration, for: context)
    }

#endif
    /// Fetches the certificates for the given URL.
    /// - Parameters:
    ///   - url: URL to fetch the server trust from.
    ///   - completion: Called with the parsed certificate chain, or `nil` on error.
    func getCertificates(for url: URL,
                         completion: @escaping @Sendable ([Certificate]?) -> Void) {
        let logger = self.logger
#if TOTUS
        // TOTUS: through the proxy of the tab whose page the connection details are for.
        let setup = totusSetup
        let route = setup?.route ?? TotusProxyRoutes.shared.configure(configuration, forProfile: TotusProfile.unknownID)
        let userAgent = setup?.userAgent ?? .standard
#endif
        let session = URLSession(configuration: configuration,
                                 delegate: CertificateDelegate(completion: completion),
                                 delegateQueue: nil)

        let handler: @Sendable (Data?, URLResponse?, Error?) -> Void = { _, _, error in
            if let error = error {
                logger.log("\(error)",
                           level: .warning,
                           category: .certificate)
                completion(nil)
            }
        }

#if TOTUS
        // TOTUS: the request that follows the handshake carries the tab's User-Agent, and none is sent without it.
        // The cookies the server sets go back to the tab.
        Task {
            do {
                let request = try await TotusNetwork.shared.prepare(URLRequest(url: url),
                                                                    route: route,
                                                                    userAgent: userAgent)
                session.dataTask(with: request) { data, response, error in
                    handler(data, response, error)
                    Task { @MainActor in
                        await setup?.cookies.writeBack()
                    }
                }.resume()
            } catch {
                handler(nil, nil, error)
            }
            session.finishTasksAndInvalidate()
        }
#else
        // Start a data task to trigger the certificate retrieval
        let task = session.dataTask(with: url, completionHandler: handler)

        task.resume()
        // Fix: Stop a memory leak.
        // URLSession holds onto this code block forever.
        // We must shut down the session when the task finishes to clear it from memory.
        session.finishTasksAndInvalidate()
#endif
    }
}

final class CertificatesHandler {
    private let serverTrust: SecTrust
    private let decoder: CertificateDecoding
    private let logger: Logger

    /// Initializes a new `CertificatesHandler` with the given server trust.
    /// - Parameters:
    ///   - serverTrust: The server trust containing the certificate chain.
    ///   - decoder: DER decoder used to parse each `SecCertificate`. Defaults to the production decoder.
    ///   - logger: Logger used to record decode failures. Defaults to `DefaultLogger.shared`.
    init(serverTrust: SecTrust,
         decoder: CertificateDecoding = DefaultCertificateDecoder(),
         logger: Logger = DefaultLogger.shared) {
        self.serverTrust = serverTrust
        self.decoder = decoder
        self.logger = logger
    }

    /// Extracts and handles the certificate chain.
    /// - Parameters:
    ///   - completion: A completion block that provides the extracted certificates.
    func handleCertificates() -> [Certificate] {
        var certificates = [Certificate]()
        guard let certificateChain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate] else {
            return certificates
        }
        for certificate in certificateChain {
            let certificateData = SecCertificateCopyData(certificate) as Data
            do {
                let certificate = try decoder.decodeCertificate(from: certificateData)
                certificates.append(certificate)
            } catch {
                logger.log("\(error)",
                           level: .warning,
                           category: .certificate)
            }
        }
        return certificates
    }
}

// Custom delegate to handle the authentication challenge
final class CertificateDelegate: NSObject, URLSessionDelegate {
    private let completion: @Sendable ([Certificate]?) -> Void

    init(completion: @escaping @Sendable ([Certificate]?) -> Void) {
        self.completion = completion
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (
        URLSession.AuthChallengeDisposition,
        URLCredential?
    ) {
        if let serverTrust = challenge.protectionSpace.serverTrust {
            let certificatesHandler = CertificatesHandler(serverTrust: serverTrust)
            self.completion(certificatesHandler.handleCertificates())
            return (.useCredential, URLCredential(trust: serverTrust))
        } else {
            self.completion(nil)
            return (.cancelAuthenticationChallenge, nil)
        }
    }
}
