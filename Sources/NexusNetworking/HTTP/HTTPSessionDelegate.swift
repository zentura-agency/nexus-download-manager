import Foundation
import NexusCore
import os

/// URLSession delegate shared by all tasks of one ``HTTPClient``. Routes callbacks to the
/// task's ``HTTPTaskContext`` (registered before the task is resumed).
final class HTTPSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let contexts = OSAllocatedUnfairLock<[Int: HTTPTaskContext]>(initialState: [:])
    private let proxyCredential: URLCredential?

    init(proxyCredential: URLCredential?) {
        self.proxyCredential = proxyCredential
    }

    func register(_ context: HTTPTaskContext, for task: URLSessionTask) {
        contexts.withLock { $0[task.taskIdentifier] = context }
    }

    var activeTaskCount: Int { contexts.withLock { $0.count } }

    private func context(for task: URLSessionTask) -> HTTPTaskContext? {
        contexts.withLock { $0[task.taskIdentifier] }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let context = context(for: dataTask), let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        completionHandler(context.didReceive(http) ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        context(for: dataTask)?.didReceive(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let context = contexts.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        context?.didComplete(error: error)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let context = context(for: task) else {
            completionHandler(nil)
            return
        }
        if let next = context.redirect(proposed: request) {
            completionHandler(next)
        } else {
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.isProxy() {
            if let proxyCredential, challenge.previousFailureCount == 0 {
                completionHandler(.useCredential, proxyCredential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest:
            guard let context = context(for: task), let creds = context.spec.credentials,
                  context.mayAuthenticate(host: space.host), challenge.previousFailureCount == 0 else {
                // No (more) credentials: let the 401 response through to the caller.
                completionHandler(.rejectProtectionSpace, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(user: creds.user, password: creds.password, persistence: .none))
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
