import Combine
import Foundation

@MainActor
public final class TabletDriverManager: ObservableObject {
  public static let shared = TabletDriverManager(
    settings: .shared,
    detector: TabletDriverDetector(runningProcessNames: { SystemTabletProcessLister().runningProcessNames }),
    permissions: SystemTabletPermissions(),
    session: TabletHIDSession(),
    displays: SystemTabletDisplayProvider(),
    emitter: TabletEventEmitter(
      poster: SystemTabletEventPoster(), dispatcher: TabletActionDispatcher()))
  @Published public private(set) var status: TabletDriverStatus = .noneInstalled
  @Published public private(set) var connectedDeviceName: String?
  @Published public private(set) var connectedProfile: TabletDeviceProfile?
  @Published public private(set) var inputMonitoringGranted = false
  @Published public private(set) var accessibilityGranted = false
  @Published public private(set) var exclusiveAccessWarning = false
  @Published public private(set) var missingDisplayWarning = false
  @Published public private(set) var availableDisplays: [TabletDisplayDescriptor] = []

  private let settings: AppSettingsStore
  private let detector: TabletDriverDetector
  private let permissions: TabletPermissionsProviding
  private let session: TabletHIDSessionProtocol
  private let displays: TabletDisplayProviding
  private let emitter: TabletEventEmitter
  private var isDeviceOpen = false
  private var lastOpenNotPermitted = false
  private var stateMachine = TabletInputStateMachine()
  private var displayObserver: AnyObject?

  public init(
    settings: AppSettingsStore, detector: TabletDriverDetector,
    permissions: TabletPermissionsProviding, session: TabletHIDSessionProtocol,
    displays: TabletDisplayProviding, emitter: TabletEventEmitter
  ) {
    self.settings = settings
    self.detector = detector
    self.permissions = permissions
    self.session = session
    self.displays = displays
    self.emitter = emitter
    session.onDeviceConnected = { [weak self] profile, name in
      Task { @MainActor in
        guard let self else { return }
        self.connectedProfile = profile
        self.connectedDeviceName = name
        if self.settings.tabletDriverSettings.useEasyNotesDriver && self.inputMonitoringGranted && self.accessibilityGranted && !self.isDeviceOpen {
          self.tryOpenExclusive()
        }
      }
    }
    session.onDeviceDisconnected = { [weak self] _, _ in
      Task { @MainActor in self?.resetInputState(); self?.connectedProfile = nil; self?.connectedDeviceName = nil; self?.isDeviceOpen = false; self?.recheck() }
    }
    session.onGenericHIDSample = { [weak self] sample, deviceID in
      Task { @MainActor in
        guard let self, let packet = GenericHIDDigitizerParser.parse(sample: sample, deviceID: deviceID) else { return }
        self.handle(packet: packet)
      }
    }
    session.onReport = { [weak self] report, deviceID in
      Task { @MainActor in
        guard let self, let profile = self.connectedProfile,
          let packet = WacomReportParser(profile: profile).parse(report: report, deviceID: deviceID)
        else { return }
        self.handle(packet: packet)
      }
    }
    displayObserver = displays.observeChanges { [weak self] _ in
      Task { @MainActor in self?.recheck() }
    }
    recheck()
  }

  public func recheck() {
    inputMonitoringGranted = permissions.inputMonitoringStatus == .granted
    accessibilityGranted = permissions.accessibilityGranted
    availableDisplays = displays.displays
    if case .specificDisplay(let id) = settings.tabletDriverSettings.screenTarget {
      missingDisplayWarning = !availableDisplays.contains { $0.displayID == id }
    } else { missingDisplayWarning = false }
    if isDeviceOpen { status = .easyNotesActive; return }
    if exclusiveAccessWarning { status = .conflictExclusiveAccess; return }
    if lastOpenNotPermitted || (settings.tabletDriverSettings.useEasyNotesDriver && (!inputMonitoringGranted || !accessibilityGranted)) {
      status = .needsPermissions
      return
    }
    status = detector.resolveStatus(
      useEasyNotesDriver: false,
      hasInputMonitoringPermission: inputMonitoringGranted,
      hasAccessibilityPermission: accessibilityGranted,
      hasExclusiveAccessConflict: false)
  }

  public func activateEasyNotesDriver() {
    settings.tabletDriverSettings.useEasyNotesDriver = true
    recheck()
    guard inputMonitoringGranted, accessibilityGranted else {
      _ = permissions.requestInputMonitoring()
      _ = permissions.requestAccessibility()
      status = .needsPermissions
      return
    }
    session.start()
    tryOpenExclusive()
  }
  private func tryOpenExclusive() {
    switch session.openExclusive() {
    case .success:
      isDeviceOpen = true
      exclusiveAccessWarning = false
      lastOpenNotPermitted = false
      status = .easyNotesActive
    case .exclusiveAccessConflict:
      isDeviceOpen = false
      exclusiveAccessWarning = true
      lastOpenNotPermitted = false
      status = .conflictExclusiveAccess
    case .notPermitted:
      isDeviceOpen = false
      exclusiveAccessWarning = false
      lastOpenNotPermitted = true
      status = .needsPermissions
    case .failed:
      isDeviceOpen = false
      exclusiveAccessWarning = false
      lastOpenNotPermitted = false
      recheck()
    }
  }
  private func resetInputState() {
    for event in stateMachine.resetAndEmitReleaseEvents() { emitter.emit(event) }
  }
  public func replaceWacomDriver() { activateEasyNotesDriver() }
  public func revertToWacomDriver() {
    resetInputState()
    session.stop()
    isDeviceOpen = false
    exclusiveAccessWarning = false
    lastOpenNotPermitted = false
    settings.tabletDriverSettings.useEasyNotesDriver = false
    recheck()
  }
  public func openSystemSettings(_ pane: TabletSystemSettingsPane) { permissions.openSystemSettings(pane) }
  public func startIfEnabled() {
    guard settings.tabletDriverSettings.useEasyNotesDriver,
      permissions.inputMonitoringStatus == .granted, permissions.accessibilityGranted else { recheck(); return }
    session.start()
    tryOpenExclusive()
  }
  func handle(packet: TabletInputPacket) {
    let preference = settings.tabletDriverSettings
    guard let point = TabletCoordinateMapper.map(
      packet: packet, target: preference.screenTarget, displays: availableDisplays,
      preserveAspectRatio: preference.preserveAspectRatio) else { return }
    for event in stateMachine.process(packet: packet, mappedPoint: point, bindings: preference.buttonBindings) {
      emitter.emit(event)
    }
  }
}
