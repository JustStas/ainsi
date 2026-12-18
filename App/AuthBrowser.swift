import AuthenticationServices
import Network
import UIKit

/// The provider requires a loopback HTTP callback, so the session is dismissed
/// by the listener rather than by a custom URL scheme.
@MainActor
final class AuthBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var listener: NWListener?
    private var pending: CheckedContinuation<OAuthAttempt.Grant, Error>?
    private var attempt: OAuthAttempt?
    private var window: UIWindow?
    #if targetEnvironment(simulator)
    var showMacURL: ((URL) -> Void)?
    func cancel() { finish(.failure(CancellationError())) }
    #endif

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window!
    }

    func authorize(hostID: String, previous: Registration?, pendingClient: String?) async throws -> OAuthAttempt.Grant {
        window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard window != nil else { throw AuthFailure("Open Ainsi and try signing in again.") }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        defer {
            listener.cancel()
            session?.cancel()
            session = nil
            attempt = nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self else { connection.cancel(); return }
                    connection.start(queue: .main)
                    self.receive(connection)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { connection.cancel() }
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.pending != nil else { return }
                    switch state {
                    case .ready:
                        guard let port = self.listener?.port, self.attempt == nil else { return }
                        self.open(OAuthAttempt(port: port.rawValue, hostID: hostID, previous: previous, pendingClient: pendingClient))
                    case .failed, .waiting:
                        self.finish(.failure(AuthFailure("Could not open the local sign-in address.")))
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 900) { [weak self] in
                self?.finish(.failure(AuthFailure("Sign-in timed out. Try again.")))
            }
        }
    }

    private func open(_ attempt: OAuthAttempt) {
        self.attempt = attempt
        #if targetEnvironment(simulator)
        if let showMacURL {
            showMacURL(attempt.authorizeURL(includeHints: false))
            return
        }
        #endif
        let session = ASWebAuthenticationSession(url: attempt.url, callbackURLScheme: nil) { [weak self] _, error in
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            Task { @MainActor in
                if cancelled { self?.finish(.failure(CancellationError())) }
                else { self?.finish(.failure(AuthFailure("Could not finish sign-in. Try again."))) }
            }
        }
        self.session = session
        session.presentationContextProvider = self
        if !session.start() { finish(.failure(AuthFailure("Could not open the sign-in window."))) }
    }

    private func finish(_ result: Result<OAuthAttempt.Grant, Error>) {
        pending?.resume(with: result)
        pending = nil
    }

    private func receive(_ connection: NWConnection, bytes: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, completed, error in
            Task { @MainActor in
                guard let self, let data, error == nil, bytes.count + data.count <= 32768 else {
                    connection.cancel()
                    return
                }
                let combined = bytes + data
                guard let end = combined.range(of: Data("\r\n\r\n".utf8)) else {
                    if completed { connection.cancel() } else { self.receive(connection, bytes: combined) }
                    return
                }
                let lines = String(decoding: combined[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let request = lines[0].components(separatedBy: " ")
                let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
                guard let attempt = self.attempt, self.pending != nil,
                      hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(attempt.port)",
                      request.count == 3, request[0] == "GET", request[1].hasPrefix("/auth/callback?"),
                      URLComponents(string: request[1])?.queryItems?.first(where: { $0.name == "state" })?.value == attempt.state else {
                    connection.cancel()
                    return
                }
                let body = "<!doctype html><meta charset=utf-8><script>history.replaceState(null,'','/')</script><p>Return to Ainsi to check whether you signed in. You can close this tab.</p>"
                let reply = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                self.finish(Result { try attempt.callback(request[1]) })
            }
        }
    }
}
