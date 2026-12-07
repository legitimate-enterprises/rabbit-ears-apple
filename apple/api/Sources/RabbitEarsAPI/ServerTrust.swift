import CryptoKit
import Foundation
import Security
import Synchronization

/// The TLS keys pinned by address. A Rabbit Ears server's own certificate
/// names no host and is its own authority, so the system never trusts it:
/// at a pinned address the presented leaf certificate is trusted only when
/// the SHA-256 of its SubjectPublicKeyInfo DER is the pin, and refused
/// otherwise. Every other address gets the system's own handling.
public final class ServerTrust: NSObject, URLSessionTaskDelegate, Sendable {
    /// What `Client.session` and the downloads' sessions trust.
    public static let shared = ServerTrust()

    public enum Decision: Equatable, Sendable { case trust, refuse, systemDefault }

    private struct State {
        /// By `key(host, port)`.
        var pins: [String: String] = [:]
        /// By `key(host, port)`: the handshakes refused there, which tell a request's failure was its key.
        var refused: [String: Int] = [:]
    }
    private let state = Mutex(State())

    override public init() {}

    /// Pins `url`'s host and port to `spkiSha256`.
    public func pin(_ spkiSha256: String, at url: URL) {
        state.withLock { $0.pins[Self.key(url)] = spkiSha256 }
    }

    public func pin(at url: URL) -> String? { state.withLock { $0.pins[Self.key(url)] } }

    /// How many handshakes at `url`'s host and port have presented another key than its pin.
    public func refusals(at url: URL) -> Int { state.withLock { $0.refused[Self.key(url)] ?? 0 } }

    public func decide(host: String, port: Int, spkiSha256: String?) -> Decision {
        state.withLock {
            let key = Self.key(host, port)
            guard let pin = $0.pins[key] else { return .systemDefault }
            if spkiSha256 == pin { return .trust }
            $0.refused[key, default: 0] += 1
            return .refuse
        }
    }

    /// A refusal cancels the handshake, so nothing, the token least of all, is sent.
    public func handle(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        switch decide(host: space.host, port: space.port, spkiSha256: Self.spkiSha256(trust)) {
        case .trust: return (.useCredential, URLCredential(trust: trust))
        case .refuse: return (.cancelAuthenticationChallenge, nil)
        case .systemDefault: return (.performDefaultHandling, nil)
        }
    }

    public func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        handle(challenge)
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        handle(challenge)
    }

    /// The pin of the leaf certificate `trust` holds.
    public static func spkiSha256(_ trust: SecTrust) -> String? {
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else { return nil }
        return spkiSha256(certificate: SecCertificateCopyData(leaf) as Data)
    }

    /// The lowercase hex SHA-256 of a DER certificate's SubjectPublicKeyInfo,
    /// read from the certificate itself, so it holds for any key type.
    public static func spkiSha256(certificate der: Data) -> String? {
        subjectPublicKeyInfo(der).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
    }

    /// The SubjectPublicKeyInfo element of a DER X.509 certificate: the
    /// seventh field of tbsCertificate counting its optional [0] version.
    static func subjectPublicKeyInfo(_ der: Data) -> Data? {
        let bytes = [UInt8](der)
        guard let certificate = element(bytes, at: 0, tag: 0x30),
            let tbs = element(bytes, at: certificate.body, tag: 0x30)
        else { return nil }
        var at = tbs.body
        if let version = element(bytes, at: at, tag: 0xA0) { at = version.end }
        // serialNumber, signature, issuer, validity, subject
        for _ in 0..<5 {
            guard let field = element(bytes, at: at), field.end <= tbs.end else { return nil }
            at = field.end
        }
        guard let spki = element(bytes, at: at, tag: 0x30), spki.end <= tbs.end else { return nil }
        return Data(bytes[at..<spki.end])
    }

    /// The DER element starting at `at`, with `tag` when given: where its contents start and where it ends.
    private static func element(_ bytes: [UInt8], at: Int, tag: UInt8? = nil) -> (body: Int, end: Int)? {
        guard at >= 0, at + 1 < bytes.count, tag.map({ bytes[at] == $0 }) ?? true else { return nil }
        var body = at + 2
        var length = Int(bytes[at + 1])
        if length & 0x80 != 0 {
            let count = length & 0x7f
            guard (1...4).contains(count), body + count <= bytes.count else { return nil }
            length = bytes[body..<body + count].reduce(0) { $0 << 8 | Int($1) }
            body += count
        }
        guard body + length <= bytes.count else { return nil }
        return (body, body + length)
    }

    private static func key(_ url: URL) -> String {
        key(url.host(percentEncoded: false) ?? "", url.port ?? (url.scheme == "https" ? 443 : 80))
    }

    private static func key(_ host: String, _ port: Int) -> String {
        "\(host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))):\(port)"
    }
}
