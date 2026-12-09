import AbleCredit
import Foundation

struct SampleError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Error {
    /// SDK errors as "message (code)"; the code matches the Android SDK's error codes.
    var readable: String {
        if let error = self as? AbleCreditError { return "\(error.message) (\(error.code))" }
        if let error = self as? AbleCreditFlowConfigError { return error.message }
        return localizedDescription
    }
}
