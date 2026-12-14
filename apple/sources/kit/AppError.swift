import Foundation
import OpenAPIRuntime
import os

/// What went wrong, in the words shown on screen.
public enum AppError: Error, Equatable, LocalizedError {
    case badServer
    case unreachable
    case insecureServer
    /// Why a check of the address shown as the host got no Health from it.
    case notFound(String)
    case notAnswering(String)
    case badCertificate(String)
    case notRabbitEars(String)
    /// The server signed in at named another key than the one its address presented.
    case keyChanged(String)
    case wrongCredentials
    case inviteInvalid
    case wrongPin
    case pinLocked
    case pinRequired
    case wrongPassword
    case emailTaken
    case tooManyAttempts(minutes: Int)
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .badServer: "Enter a server address, such as media.example.com."
        case .unreachable: "Can't reach that server."
        case .insecureServer: "This connection isn't encrypted."
        case .notFound(let host): "Can't find \(host). Check the spelling."
        case .notAnswering(let host):
            "\(host) isn't answering. Check that the server is running and that this \(Self.device) is online."
        case .badCertificate(let host):
            "The security certificate for \(host) isn't valid, so this connection can't be trusted. Nothing was sent."
        case .notRabbitEars(let host): "Something answered at \(host), but it isn't a Rabbit Ears server."
        case .keyChanged(let host):
            "\(host) couldn't prove it's the server this device first reached, so the sign-in wasn't kept."
        case .wrongCredentials: "Email or password is wrong."
        case .inviteInvalid: "This invite is no longer valid. Ask for a new one."
        case .wrongPin: "Wrong PIN."
        case .pinLocked: "Too many tries. Try again in 15 minutes."
        case .pinRequired: "This profile needs its PIN."
        case .wrongPassword: "The current password is wrong."
        case .emailTaken: "That email already has an account."
        case .tooManyAttempts(let minutes):
            "Too many attempts. Try again in \(minutes) \(minutes == 1 ? "minute" : "minutes")."
        case .server(let message): message
        }
    }

    #if os(tvOS)
        private static let device = "TV"
    #else
        private static let device = "device"
    #endif

    /// Why asking `host` for its Health failed: what the connection
    /// reported, or, for any answer that is not Health, that something else
    /// lives there. A TLS handshake that fails without faulting the
    /// certificate, such as TLS spoken to a plain http port, counts as
    /// something else answering.
    static func unchecked(_ error: any Error, host: String) -> AppError {
        guard let url = ((error as? ClientError)?.underlyingError ?? error) as? URLError else {
            return .notRabbitEars(host)
        }
        switch url.code {
        case .cannotFindHost, .dnsLookupFailed: return .notFound(host)
        case .secureConnectionFailed: return .notRabbitEars(host)
        case .serverCertificateHasBadDate, .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
            .clientCertificateRequired:
            return .badCertificate(host)
        default: return .notAnswering(host)
        }
    }

    /// What a 401 means on a call made while signed in: the session ended.
    static let signedOut = AppError.server("Signed out.")

    /// What any error not written for people says; its own text, such as SQL, goes only to the log.
    static let unexpected = AppError.server("Something went wrong.")

    private static let log = Logger(subsystem: "enterprises.legitimate.rabbit-ears", category: "errors")

    /// Maps a thrown error; `unauthorized` names what a 401 means where it
    /// was made. An answer that did not decode, and an error not written for
    /// people, go to the server's Logs as well, under the calling file.
    public static func from(
        _ error: any Error, unauthorized: AppError = .wrongCredentials, file: String = #fileID, line: Int = #line
    ) -> AppError {
        if let error = error as? AppError { return error }
        guard let api = APIError.from(error) else {
            let underlying = (error as? ClientError)?.underlyingError ?? error
            guard let url = underlying as? URLError else {
                let site = "\(file):\(line)"
                let undecoded = ErrorReporter.reportUndecoded(error, at: site)
                if let text = (underlying as? LocalizedError)?.errorDescription { return .server(text) }
                log.error("\(String(describing: underlying), privacy: .public)")
                if !undecoded, !(underlying is CancellationError) {
                    ErrorReporter.report(
                        String(describing: underlying), context: Self.context(of: file),
                        detail: "\(String(reflecting: type(of: underlying))) at \(site)")
                }
                return unexpected
            }
            // App Transport Security lets plain http reach only local addresses.
            return url.code == .appTransportSecurityRequiresSecureConnection ? .insecureServer : .unreachable
        }
        switch api.code {
        case .unauthorized: return unauthorized
        case .pinLocked: return .pinLocked
        case .pinRequired: return .pinRequired
        case .tooManyRequests: return .tooManyAttempts(minutes: max(1, ((api.retryAfter ?? 60) + 59) / 60))
        default: return .server(api.message)
        }
    }

    /// The type a kit file is named for, as "CatalogModel", which stands for the screen it serves.
    private static func context(of file: String) -> String {
        String(file.split(separator: "/").last?.split(separator: ".").first ?? "app")
    }
}
