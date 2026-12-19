import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import IOKit.hid

public enum TabletSystemSettingsPane: Sendable { case inputMonitoring, accessibility, loginItems }
public enum TabletInputMonitoringStatus: Sendable { case granted, denied, notDetermined, unknown }
public protocol TabletPermissionsProviding {
  var inputMonitoringStatus: TabletInputMonitoringStatus { get }
  var accessibilityGranted: Bool { get }
  func requestInputMonitoring() -> Bool
  func requestAccessibility() -> Bool
  func openSystemSettings(_ pane: TabletSystemSettingsPane)
}
public enum TabletOpenResult: Equatable, Sendable { case success, exclusiveAccessConflict, notPermitted, failed(code: Int32) }
public protocol TabletHIDSessionProtocol: AnyObject {
  var onDeviceConnected: ((TabletDeviceProfile, String) -> Void)? { get set }
  var onDeviceDisconnected: ((TabletDeviceProfile, String) -> Void)? { get set }
  var onReport: (([UInt8], String) -> Void)? { get set }
  var onGenericHIDSample: ((GenericHIDDigitizerSample, String) -> Void)? { get set }
  func start()
  func stop()
  func openExclusive() -> TabletOpenResult
}
public protocol TabletEventPosting { func post(_ event: CGEvent) }
public protocol TabletDisplayProviding {
  var displays: [TabletDisplayDescriptor] { get }
  func observeChanges(_ handler: @escaping ([TabletDisplayDescriptor]) -> Void) -> AnyObject
}
public protocol TabletProcessListing { var runningProcessNames: [String] { get } }
public protocol TabletEasyNotesActionDispatching { func dispatch(_ action: TabletEasyNotesAction) }

public struct SystemTabletPermissions: TabletPermissionsProviding {
  public init() {}
  public var inputMonitoringStatus: TabletInputMonitoringStatus {
    switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
    case kIOHIDAccessTypeGranted: return .granted
    case kIOHIDAccessTypeDenied: return .denied
    case kIOHIDAccessTypeUnknown: return .notDetermined
    default: return .unknown
    }
  }
  public var accessibilityGranted: Bool { AXIsProcessTrusted() }
  public func requestInputMonitoring() -> Bool { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
  public func requestAccessibility() -> Bool {
    AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
  }
  public func openSystemSettings(_ pane: TabletSystemSettingsPane) {
    let urlString: String
    switch pane {
    case .inputMonitoring: urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    case .accessibility: urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    case .loginItems: urlString = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    }
    if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
  }
}
public struct SystemTabletEventPoster: TabletEventPosting {
  public init() {}
  public func post(_ event: CGEvent) { event.post(tap: .cghidEventTap) }
}
public struct SystemTabletDisplayProvider: TabletDisplayProviding {
  public init() {}
  public var displays: [TabletDisplayDescriptor] {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16); var count: UInt32 = 0
    guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
    let names = Dictionary(uniqueKeysWithValues: NSScreen.screens.compactMap { screen -> (UInt32, String)? in
      guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
      return (n.uint32Value, screen.localizedName)
    })
    return ids.prefix(Int(count)).map { TabletDisplayDescriptor(displayID: $0, frame: CGDisplayBounds($0), isMain: $0 == CGMainDisplayID(), name: names[$0] ?? "Monitor \($0)") }
  }
  public func observeChanges(_ handler: @escaping ([TabletDisplayDescriptor]) -> Void) -> AnyObject {
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in handler(self.displays) }
  }
}
public struct SystemTabletProcessLister: TabletProcessListing {
  public init() {}
  /// Lists GUI applications visible to NSWorkspace; background-only daemons may not appear.
  public var runningProcessNames: [String] { NSWorkspace.shared.runningApplications.compactMap { $0.executableURL?.lastPathComponent } }
}
