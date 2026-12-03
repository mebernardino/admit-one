import Foundation

/// A service sent data in a shape the app didn't expect. Says which service and
/// which field, without including any of the data itself.
struct UnexpectedResponseError: LocalizedError {
    let service: String
    let request: String
    let fieldPath: String

    init(service: String, request: String, decodingError: DecodingError) {
        self.service = service
        self.request = request
        let (context, field): (DecodingError.Context?, String?) = switch decodingError {
        case .keyNotFound(let key, let context): (context, key.stringValue)
        case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context): (context, nil)
        @unknown default: (nil, nil)
        }
        let path = (context?.codingPath ?? []).map { $0.intValue.map(String.init) ?? $0.stringValue } + [field].compactMap { $0 }
        fieldPath = path.isEmpty ? "(top level)" : path.joined(separator: " → ")
    }

    var errorDescription: String? {
        "\(service) sent a response the app didn't expect (\(request): \(fieldPath)). Try again, and if it keeps happening, the app needs an update."
    }
}
