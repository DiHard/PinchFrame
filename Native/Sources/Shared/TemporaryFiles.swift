import Foundation
import OSLog

func removeTemporary(_ item: URL) {
    do {
        try FileManager.default.removeItem(at: item)
    } catch {
        Logger().error("Temporary files cleanup: \(error.localizedDescription)")
    }
}
