import Foundation

enum EditorialFileError: LocalizedError {
    case rejected(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .rejected(let reason): return reason
        case .cancelled: return "操作已取消，未采用任何结果。"
        }
    }
}
