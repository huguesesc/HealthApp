import Foundation

/// User-facing recovery messages for one-shot AI actions. Never expose response
/// bodies because providers may include sensitive request metadata.
enum AIErrorMessage {
    static func describe(_ error: Error, operation: String) -> String {
        if error is CancellationError {
            return "AI request cancelled. Your provider may still bill an already-sent request."
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "No internet connection. Reconnect and try again."
            case .cancelled:
                return "AI request cancelled. Your provider may still bill an already-sent request."
            case .timedOut:
                return "The request timed out. Try again."
            default:
                return "The network request failed. Try again."
            }
        }

        switch error {
        case AIClientError.missingAPIKey:
            return "AI is offline. Review AI connection in Settings."
        case AIClientError.invalidCredential:
            return "The key is invalid or could not be imported. Review the saved credential."
        case AIClientError.developmentOnly:
            return "Direct API connections are available only in development builds."
        case AIClientError.connectionChanged:
            return "Your AI connection or permissions changed. Start a new request."
        case AIClientError.contextNotAuthorized:
            return "Review sharing permissions in AI connection settings. Daily summaries require Health summaries."
        case AIClientError.budgetExceeded:
            return "This request would exceed your local estimated monthly budget. Review AI usage in Settings."
        case AIClientError.usageUnavailable:
            return "The provider did not report usable token counts. The request remains an unconfirmed cost in your usage history."
        case AIClientError.storageFailure:
            return "Could not safely read or save AI settings or usage. No further request was started."
        case AIClientError.likelySecretInContent:
            return "A possible credential was blocked. Check your message and any shared notes for keys or tokens."
        case AIClientError.responseTooLarge:
            return "The provider response exceeded Nell's safety limit. Try a shorter request."
        case AIClientError.requestTooLarge:
            return "This request contains too much context. Shorten it or start a new conversation."
        case AIClientError.incompleteReply:
            return "The provider returned an incomplete response. Review any draft already shown before trying again."
        case AIClientError.invalidRequest:
            return "This AI request or model is not supported."
        case let AIClientError.badResponse(statusCode, _):
            switch statusCode {
            case 401:
                return "The saved provider API key was rejected. Review it in Settings."
            case 403:
                return "This API key is not allowed to use the requested model."
            case 404:
                return "The selected model is unavailable for this account."
            case 429:
                return "The API limit or account credit was reached. Check your provider account before retrying."
            case 500...599:
                return "The AI service is temporarily unavailable. Try again shortly."
            default:
                return "The AI service returned an error (\(statusCode))."
            }
        case AIClientError.decodingFailed:
            return "The response could not be interpreted as a \(operation). Try again or enter the details manually."
        case AIClientError.notImplemented:
            return "This AI action is not available yet."
        default:
            return "The \(operation) could not be created. Try again or enter it manually."
        }
    }
}
