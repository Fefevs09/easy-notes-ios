import Foundation

public struct TabletDriverDetector {
  private let fileExists: (String) -> Bool
  private let directoryContents: (String) -> [String]
  private let runningProcessNames: () -> [String]
  public init(
    fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
    directoryContents: @escaping (String) -> [String] = {
      (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? []
    }, runningProcessNames: @escaping () -> [String] = { [] }
  ) {
    self.fileExists = fileExists
    self.directoryContents = directoryContents
    self.runningProcessNames = runningProcessNames
  }
  public func isWacomInstalled() -> Bool {
    [
      "/Library/Application Support/Tablet/WacomTabletDriver.app",
      "/Library/PreferencePanes/WacomTablet.prefpane", "/Applications/Wacom Tablet.localized",
    ].contains(where: fileExists)
      || ["/Library/LaunchAgents", "/Library/LaunchDaemons"].contains {
        directoryContents($0).contains { $0.hasPrefix("com.wacom.") }
      }
  }
  public func isWacomRunning() -> Bool {
    let names = Set(runningProcessNames())
    return ["WacomTabletDriver", "Wacom_IOManager", "WacomTouchDriver"].contains(
      where: names.contains)
  }
  public func resolveStatus(
    useEasyNotesDriver: Bool, hasInputMonitoringPermission: Bool, hasAccessibilityPermission: Bool,
    hasExclusiveAccessConflict: Bool = false
  ) -> TabletDriverStatus {
    if hasExclusiveAccessConflict { return .conflictExclusiveAccess }
    if useEasyNotesDriver && (!hasInputMonitoringPermission || !hasAccessibilityPermission) {
      return .needsPermissions
    }
    if useEasyNotesDriver { return .easyNotesActive }
    if isWacomRunning() { return .wacomActive }
    if isWacomInstalled() { return .wacomInstalledInactive }
    return .noneInstalled
  }
}
