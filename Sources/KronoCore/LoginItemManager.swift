import Foundation
import ServiceManagement

public enum LoginItemManager {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled:
            return "已启用"
        case .notRegistered:
            return "未启用"
        case .requiresApproval:
            return "需在系统设置中批准"
        case .notFound:
            return "需从 .app 包运行后启用"
        @unknown default:
            return "未知"
        }
    }

    public static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
