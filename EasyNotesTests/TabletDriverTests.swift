import CoreGraphics
import Foundation
import XCTest

final class TabletDriverTests: XCTestCase {
  private var defaults: UserDefaults!
  override func setUp() {
    super.setUp()
    let n = "tablet.tests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: n)!
    defaults.removePersistentDomain(forName: n)
  }
  override func tearDown() {
    defaults = nil
    super.tearDown()
  }
  private var ctl: TabletDeviceProfile {
    TabletDeviceProfile.profile(vendorID: 0x056A, productID: 0x037A)!
  }
  private func report(_ flags: UInt8, _ x: Int = 100, _ y: Int = 200, _ p: Int = 500) -> [UInt8] {
    [
      2, flags, UInt8(x & 255), UInt8((x >> 8) & 255), UInt8(y & 255), UInt8((y >> 8) & 255),
      UInt8(p & 255), UInt8((p >> 8) & 255), 0, 0,
    ]
  }
  func testProfileCatalogAndLookup() {
    for pid in [0x037A, 0x037B, 0x0374, 0x0376] {
      XCTAssertNotNil(TabletDeviceProfile.profile(vendorID: 0x056A, productID: pid))
    }
    XCTAssertEqual(TabletDeviceProfile.catalog.count, 4)
    XCTAssertNil(TabletDeviceProfile.profile(vendorID: 0, productID: 0))
  }
  func testWacomReportsAndValidation() {
    let parser = WacomReportParser(profile: ctl)
    XCTAssertFalse(parser.parse(report: report(0x80), deviceID: "d")!.isInRange)
    XCTAssertTrue(parser.parse(report: report(0xA0), deviceID: "d")!.isInRange)
    let tip = parser.parse(report: report(0xA1, 0x1234, 0x2345, 1024), deviceID: "d")!
    XCTAssertEqual(tip.x, 0x1234)
    XCTAssertEqual(tip.y, 0x2345)
    XCTAssertEqual(tip.pressure, 1024.0 / 2047, accuracy: 0.0001)
    for (f, m) in [(0xA2, 1), (0xA4, 2), (0xA6, 3)] {
      XCTAssertEqual(
        parser.parse(report: report(UInt8(f)), deviceID: "d")?.penButtonsMask, UInt32(m))
    }
    let clamp = parser.parse(report: report(1, 65535, 65535, 65535), deviceID: "d")!
    XCTAssertEqual(clamp.x, ctl.maxX)
    XCTAssertEqual(clamp.y, ctl.maxY)
    XCTAssertEqual(clamp.rawPressure, ctl.maxPressure)
    XCTAssertNil(parser.parse(report: [], deviceID: "d"))
    XCTAssertNil(parser.parse(report: [2, 1], deviceID: "d"))
    var invalid = report(1)
    invalid[0] = 3
    XCTAssertNil(parser.parse(report: invalid, deviceID: "d"))
  }
  func testGenericDigitizer() {
    let s = GenericHIDDigitizerSample(
      tipSwitch: true, inRange: true, barrelSwitch: true, secondaryBarrelSwitch: false, x: 50,
      y: 80, maxX: 100, maxY: 100, tipPressure: 50, maxPressure: 100)
    let p = GenericHIDDigitizerParser.parse(sample: s, deviceID: "x")!
    XCTAssertEqual(p.pressure, 0.5)
    XCTAssertEqual(p.penButtonsMask, 1)
    XCTAssertEqual(p.x, 50)
    XCTAssertNil(
      GenericHIDDigitizerParser.parse(
        sample: .init(
          tipSwitch: false, inRange: false, barrelSwitch: false, secondaryBarrelSwitch: false, x: 0,
          y: 0, maxX: 0, maxY: 1, tipPressure: 0, maxPressure: 1), deviceID: "x"))
  }
  func testMappingTargetsAspectAndClamp() {
    let ds = [
      TabletDisplayDescriptor(
        displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), isMain: true),
      TabletDisplayDescriptor(
        displayID: 2, frame: CGRect(x: 100, y: 0, width: 200, height: 100), isMain: false),
    ]
    XCTAssertEqual(
      TabletCoordinateMapper.resolveTargetRect(for: .mainDisplay, displays: ds), ds[0].frame)
    XCTAssertEqual(
      TabletCoordinateMapper.resolveTargetRect(for: .specificDisplay(displayID: 2), displays: ds),
      ds[1].frame)
    XCTAssertEqual(
      TabletCoordinateMapper.resolveTargetRect(for: .specificDisplay(displayID: 9), displays: ds),
      ds[0].frame)
    XCTAssertEqual(
      TabletCoordinateMapper.resolveTargetRect(for: .allDisplays, displays: ds),
      CGRect(x: 0, y: 0, width: 300, height: 100))
    let pkt = TabletInputPacket(
      x: 50, y: 50, maxX: 100, maxY: 100, pressure: 0, rawPressure: 0, isInRange: true,
      isTipDown: false, penButtonsMask: 0, expressKeysMask: 0, deviceID: "x")
    XCTAssertEqual(
      TabletCoordinateMapper.map(
        packet: pkt, target: .mainDisplay,
        displays: [
          .init(displayID: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 100), isMain: true)
        ], preserveAspectRatio: true), CGPoint(x: 100, y: 50))
    XCTAssertEqual(
      TabletCoordinateMapper.map(
        packet: pkt, target: .mainDisplay,
        displays: [
          .init(displayID: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 100), isMain: true)
        ], preserveAspectRatio: false), CGPoint(x: 100, y: 50))
  }
  func testStateMachineTransitionsAndButtonEdges() {
    var sm = TabletInputStateMachine()
    let bind: [TabletButtonSource: TabletButtonAction] = [
      .penButton1: .none, .penButton2: .none, .expressKey(index: 0): .none,
    ]
    func packet(_ down: Bool, _ mask: UInt32 = 0, _ keys: UInt32 = 0, _ inRange: Bool = true)
      -> TabletInputPacket
    {
      .init(
        x: 1, y: 2, maxX: 10, maxY: 10, pressure: down ? 0.5 : 0, rawPressure: 2,
        isInRange: inRange, isTipDown: down, penButtonsMask: mask, expressKeysMask: keys,
        deviceID: "x")
    }
    XCTAssertEqual(
      sm.process(packet: packet(false), mappedPoint: .zero, bindings: bind).first,
      .move(point: .zero))
    XCTAssertEqual(
      sm.process(packet: packet(true), mappedPoint: .zero, bindings: bind).first,
      .tipDown(point: .zero, pressure: 0.5))
    XCTAssertEqual(
      sm.process(packet: packet(true), mappedPoint: .zero, bindings: bind).first,
      .tipDrag(point: .zero, pressure: 0.5))
    XCTAssertEqual(
      sm.process(packet: packet(true, 0, 0, false), mappedPoint: .zero, bindings: bind).first,
      .tipUp(point: .zero))
    _ = sm.process(packet: packet(false, 1, 1), mappedPoint: .zero, bindings: bind)
    let held = sm.process(packet: packet(false, 1, 1), mappedPoint: .zero, bindings: bind)
    XCTAssertFalse(
      held.contains {
        if case .buttonPressed = $0 { return true }
        return false
      })
    let released = sm.process(packet: packet(false, 0, 0), mappedPoint: .zero, bindings: bind)
    XCTAssertFalse(
      released.contains {
        if case .buttonReleased = $0 { return true }
        return false
      })
    let both = sm.process(packet: packet(false, 3), mappedPoint: .zero, bindings: bind)
    XCTAssertFalse(
      both.contains {
        if case .buttonPressed = $0 { return true }
        return false
      })
  }

  func testOutOfRangeWithoutActiveTipAndNoneBindingAreIgnored() {
    var machine = TabletInputStateMachine()
    let source = TabletButtonSource.penButton1
    let bindings: [TabletButtonSource: TabletButtonAction] = [source: .none]
    let outOfRange = TabletInputPacket(
      x: 0, y: 0, maxX: 100, maxY: 100, pressure: 0, rawPressure: 0,
      isInRange: false, isTipDown: false, penButtonsMask: 0, expressKeysMask: 0,
      deviceID: "tablet")
    XCTAssertTrue(
      machine.process(packet: outOfRange, mappedPoint: .zero, bindings: bindings).isEmpty)

    let pressedNone = TabletInputPacket(
      x: 0, y: 0, maxX: 100, maxY: 100, pressure: 0, rawPressure: 0,
      isInRange: true, isTipDown: false, penButtonsMask: 1, expressKeysMask: 0,
      deviceID: "tablet")
    XCTAssertFalse(
      machine.process(packet: pressedNone, mappedPoint: .zero, bindings: bindings)
        .contains {
          if case .buttonPressed = $0 { return true }
          return false
        })
    XCTAssertFalse(
      machine.process(packet: outOfRange, mappedPoint: .zero, bindings: bindings)
        .contains {
          if case .buttonReleased = $0 { return true }
          return false
        })
  }

  func testDetectorAllStatusesAndDiscovery() {
    let app = "/Applications/Wacom Tablet.localized"
    let detector = TabletDriverDetector(
      fileExists: { $0 == app }, directoryContents: { _ in [] }, runningProcessNames: { [] })
    XCTAssertEqual(
      detector.resolveStatus(
        useEasyNotesDriver: false, hasInputMonitoringPermission: true,
        hasAccessibilityPermission: true, hasExclusiveAccessConflict: false),
      .wacomInstalledInactive)
    XCTAssertEqual(
      TabletDriverDetector(
        fileExists: { _ in false }, directoryContents: { _ in [] }, runningProcessNames: { [] }
      ).resolveStatus(
        useEasyNotesDriver: false, hasInputMonitoringPermission: true,
        hasAccessibilityPermission: true, hasExclusiveAccessConflict: false), .noneInstalled)
    for process in ["WacomTabletDriver", "Wacom_IOManager", "WacomTouchDriver"] {
      let d = TabletDriverDetector(
        fileExists: { _ in false }, directoryContents: { _ in [] },
        runningProcessNames: { [process] })
      XCTAssertEqual(
        d.resolveStatus(
          useEasyNotesDriver: false, hasInputMonitoringPermission: true,
          hasAccessibilityPermission: true, hasExclusiveAccessConflict: false), .wacomActive)
    }
    let launch = TabletDriverDetector(
      fileExists: { _ in false },
      directoryContents: { $0.hasSuffix("LaunchAgents") ? ["com.wacom.agent"] : [] },
      runningProcessNames: { [] })
    XCTAssertTrue(launch.isWacomInstalled())
    let base = TabletDriverDetector(
      fileExists: { _ in false }, directoryContents: { _ in [] }, runningProcessNames: { [] })
    XCTAssertEqual(
      base.resolveStatus(
        useEasyNotesDriver: true, hasInputMonitoringPermission: true,
        hasAccessibilityPermission: true, hasExclusiveAccessConflict: false), .easyNotesActive)
    XCTAssertEqual(
      base.resolveStatus(
        useEasyNotesDriver: true, hasInputMonitoringPermission: false,
        hasAccessibilityPermission: true, hasExclusiveAccessConflict: false), .needsPermissions)
    XCTAssertEqual(
      base.resolveStatus(
        useEasyNotesDriver: false, hasInputMonitoringPermission: true,
        hasAccessibilityPermission: true, hasExclusiveAccessConflict: true),
      .conflictExclusiveAccess)
  }
  func testSettingsDefaultRoundTripCorruptionAndReset() throws {
    let store = AppSettingsStore(defaults: defaults)
    XCTAssertFalse(store.tabletDriverSettings.useEasyNotesDriver)
    XCTAssertEqual(store.tabletDriverSettings.screenTarget, .mainDisplay)
    XCTAssertTrue(store.tabletDriverSettings.preserveAspectRatio)
    XCTAssertEqual(
      store.tabletDriverSettings.buttonBindings[.penButton1], .easyNotesAction(.toggleEraser))
    XCTAssertEqual(
      store.tabletDriverSettings.buttonBindings[.penButton2], .easyNotesAction(.openRadialMenu))
    let value = TabletDriverSettings(
      useEasyNotesDriver: true, screenTarget: .specificDisplay(displayID: 42),
      preserveAspectRatio: false,
      buttonBindings: [
        .penButton1: .easyNotesAction(.selectTool(.pencil)), .penButton2: .mouseClick(.middle),
        .expressKey(index: 3): .keyboardShortcut(
          keyCode: 12, modifiersRawValue: 5, displayLabel: "Cmd+Q"),
      ])
    store.tabletDriverSettings = value
    let reload = AppSettingsStore(defaults: defaults)
    XCTAssertEqual(reload.tabletDriverSettings, value)
    defaults.set(Data("broken".utf8), forKey: AppSettingsStore.Keys.tabletDriverSettings)
    XCTAssertEqual(AppSettingsStore(defaults: defaults).tabletDriverSettings, .defaultSettings)
    reload.tabletDriverSettings = value
    reload.resetAll()
    XCTAssertEqual(AppSettingsStore(defaults: defaults).tabletDriverSettings, .defaultSettings)
  }
}

@MainActor
private final class MockTabletPermissions: TabletPermissionsProviding {
  var inputMonitoringStatus: TabletInputMonitoringStatus = .granted
  var accessibilityGranted = true
  var requestedInput = false
  var requestedAccessibility = false
  func requestInputMonitoring() -> Bool { requestedInput = true; return inputMonitoringStatus == .granted }
  func requestAccessibility() -> Bool { requestedAccessibility = true; return accessibilityGranted }
  func openSystemSettings(_ pane: TabletSystemSettingsPane) {}
}

@MainActor
private final class MockTabletHIDSession: TabletHIDSessionProtocol {
  var onDeviceConnected: ((TabletDeviceProfile, String) -> Void)?
  var onDeviceDisconnected: ((TabletDeviceProfile, String) -> Void)?
  var onReport: (([UInt8], String) -> Void)?
  var onGenericHIDSample: ((GenericHIDDigitizerSample, String) -> Void)?
  var openResult: TabletOpenResult = .success
  var startCount = 0
  var stopCount = 0
  var openExclusiveCount = 0
  func start() { startCount += 1 }
  func stop() { stopCount += 1 }
  func openExclusive() -> TabletOpenResult { openExclusiveCount += 1; return openResult }
}

@MainActor
private final class MockTabletDisplayProvider: TabletDisplayProviding {
  var displays: [TabletDisplayDescriptor] = []
  func observeChanges(_ handler: @escaping ([TabletDisplayDescriptor]) -> Void) -> AnyObject { NSObject() }
}

private final class MockTabletEventPoster: TabletEventPosting, @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [CGEvent] = []
  var events: [CGEvent] { lock.lock(); defer { lock.unlock() }; return storage }
  func post(_ event: CGEvent) { lock.lock(); storage.append(event); lock.unlock() }
}

private final class MockTabletActionDispatcher: TabletEasyNotesActionDispatching, @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [TabletEasyNotesAction] = []
  var actions: [TabletEasyNotesAction] { lock.lock(); defer { lock.unlock() }; return storage }
  func dispatch(_ action: TabletEasyNotesAction) { lock.lock(); storage.append(action); lock.unlock() }
}

extension TabletDriverTests {
  @MainActor
  func testManagerLifecycleAndPermissions() {
    let suite = "tablet.manager.\(UUID().uuidString)"
    let isolated = UserDefaults(suiteName: suite)!
    defer { isolated.removePersistentDomain(forName: suite) }
    let settings = AppSettingsStore(defaults: isolated)
    let permissions = MockTabletPermissions()
    let session = MockTabletHIDSession()
    let displays = MockTabletDisplayProvider()
    let detector = TabletDriverDetector(fileExists: { _ in false }, directoryContents: { _ in [] }, runningProcessNames: { [] })
    let emitter = TabletEventEmitter(poster: MockTabletEventPoster(), dispatcher: MockTabletActionDispatcher())
    permissions.inputMonitoringStatus = .denied
    permissions.accessibilityGranted = false
    let manager = TabletDriverManager(settings: settings, detector: detector, permissions: permissions, session: session, displays: displays, emitter: emitter)
    manager.activateEasyNotesDriver()
    XCTAssertEqual(manager.status, .needsPermissions)
    XCTAssertTrue(permissions.requestedInput)
    XCTAssertTrue(permissions.requestedAccessibility)
    XCTAssertEqual(session.startCount, 0)

    permissions.inputMonitoringStatus = .granted
    permissions.accessibilityGranted = true
    manager.activateEasyNotesDriver()
    XCTAssertEqual(manager.status, .easyNotesActive)

    manager.revertToWacomDriver()
    session.openResult = .exclusiveAccessConflict
    manager.replaceWacomDriver()
    XCTAssertEqual(manager.status, .conflictExclusiveAccess)
    XCTAssertTrue(manager.exclusiveAccessWarning)
    manager.revertToWacomDriver()
    XCTAssertEqual(session.stopCount, 2)
    XCTAssertFalse(settings.tabletDriverSettings.useEasyNotesDriver)
    XCTAssertFalse(manager.exclusiveAccessWarning)
  }

  @MainActor
  func testManagerMissingDisplayAndInputFlow() async throws {
    let suite = "tablet.manager.flow.\(UUID().uuidString)"
    let isolated = UserDefaults(suiteName: suite)!
    defer { isolated.removePersistentDomain(forName: suite) }
    let settings = AppSettingsStore(defaults: isolated)
    settings.tabletDriverSettings.screenTarget = .specificDisplay(displayID: 999)
    let permissions = MockTabletPermissions()
    let session = MockTabletHIDSession()
    let display = TabletDisplayDescriptor(displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), isMain: true, name: "Main")
    let displays = MockTabletDisplayProvider()
    displays.displays = [display]
    let poster = MockTabletEventPoster()
    let dispatcher = MockTabletActionDispatcher()
    let emitter = TabletEventEmitter(poster: poster, dispatcher: dispatcher)
    let detector = TabletDriverDetector(fileExists: { _ in false }, directoryContents: { _ in [] }, runningProcessNames: { [] })
    let manager = TabletDriverManager(settings: settings, detector: detector, permissions: permissions, session: session, displays: displays, emitter: emitter)
    XCTAssertTrue(manager.missingDisplayWarning)
    settings.tabletDriverSettings.screenTarget = .specificDisplay(displayID: 1)
    manager.recheck()
    XCTAssertFalse(manager.missingDisplayWarning)
    session.onDeviceConnected?(ctl, "CTL-472")
    await Task.yield()
    let bytes = report(0xA1, 7000, 4000, 900)
    session.onReport?(bytes, "ctl")
    session.onGenericHIDSample?(.init(tipSwitch: true, inRange: true, barrelSwitch: true, secondaryBarrelSwitch: false, x: 50, y: 50, maxX: 100, maxY: 100, tipPressure: 50, maxPressure: 100), "generic")
    try await Task.sleep(nanoseconds: 30_000_000)
    XCTAssertGreaterThanOrEqual(poster.events.count, 2)
    XCTAssertFalse(dispatcher.actions.isEmpty)
  }

  func testEventEmitterPostsPressureAndActions() {
    let poster = MockTabletEventPoster()
    let dispatcher = MockTabletActionDispatcher()
    let emitter = TabletEventEmitter(poster: poster, dispatcher: dispatcher)
    emitter.emit(.tipDown(point: CGPoint(x: 10, y: 20), pressure: 0.4))
    emitter.emit(.tipDrag(point: CGPoint(x: 12, y: 22), pressure: 0.8))
    emitter.emit(.tipUp(point: CGPoint(x: 12, y: 22)))
    XCTAssertEqual(poster.events.count, 3)
    XCTAssertTrue(poster.events.allSatisfy { $0.getIntegerValueField(.mouseEventSubtype) == 1 })
    XCTAssertEqual(poster.events[0].getDoubleValueField(.tabletEventPointPressure), 0.4, accuracy: 0.001)
    XCTAssertEqual(poster.events[1].getDoubleValueField(.tabletEventPointPressure), 0.8, accuracy: 0.001)
    XCTAssertEqual(poster.events[2].getDoubleValueField(.tabletEventPointPressure), 0, accuracy: 0.001)

    let source = TabletButtonSource.penButton1
    emitter.emit(.buttonPressed(source: source, action: .easyNotesAction(.undo)))
    XCTAssertEqual(dispatcher.actions, [.undo])
    let priorEvents = poster.events.count
    emitter.emit(.buttonPressed(source: source, action: .keyboardShortcut(keyCode: 12, modifiersRawValue: 1, displayLabel: "⌘Q")))
    XCTAssertEqual(poster.events.count, priorEvents + 2)
    emitter.emit(.buttonReleased(source: source, action: .easyNotesAction(.undo)))
    XCTAssertEqual(dispatcher.actions, [.undo])
    emitter.emit(.buttonPressed(source: source, action: .mouseClick(.doubleClick)))
    XCTAssertGreaterThanOrEqual(poster.events.count, priorEvents + 6)
  }

  @MainActor
  func testManagerWacomActiveAndOpenFailuresNeverAnnounceActive() {
    let suite = "tablet.manager.failures.\(UUID().uuidString)"
    let isolated = UserDefaults(suiteName: suite)!
    defer { isolated.removePersistentDomain(forName: suite) }
    let settings = AppSettingsStore(defaults: isolated)
    let permissions = MockTabletPermissions()
    let displays = MockTabletDisplayProvider()
    let session = MockTabletHIDSession()
    let emitter = TabletEventEmitter(poster: MockTabletEventPoster(), dispatcher: MockTabletActionDispatcher())
    let wacomDetector = TabletDriverDetector(fileExists: { _ in true }, directoryContents: { _ in [] }, runningProcessNames: { ["WacomTabletDriver"] })
    let manager = TabletDriverManager(settings: settings, detector: wacomDetector, permissions: permissions, session: session, displays: displays, emitter: emitter)
    XCTAssertEqual(manager.status, .wacomActive)
    session.openResult = .notPermitted
    manager.activateEasyNotesDriver()
    XCTAssertEqual(manager.status, .needsPermissions)
    manager.revertToWacomDriver()
    session.openResult = .failed(code: -1)
    manager.activateEasyNotesDriver()
    XCTAssertEqual(manager.status, .wacomActive)
  }

  @MainActor
  func testManagerHotPlugOpensExclusiveAndDisconnectResetsTipUp() async throws {
    let suite = "tablet.manager.hotplug.\(UUID().uuidString)"
    let isolated = UserDefaults(suiteName: suite)!
    defer { isolated.removePersistentDomain(forName: suite) }
    let settings = AppSettingsStore(defaults: isolated)
    let session = MockTabletHIDSession()
    let displays = MockTabletDisplayProvider()
    displays.displays = [.init(displayID: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100), isMain: true)]
    let poster = MockTabletEventPoster()
    let emitter = TabletEventEmitter(poster: poster, dispatcher: MockTabletActionDispatcher())
    let detector = TabletDriverDetector(fileExists: { _ in false }, directoryContents: { _ in [] }, runningProcessNames: { [] })
    let manager = TabletDriverManager(settings: settings, detector: detector, permissions: MockTabletPermissions(), session: session, displays: displays, emitter: emitter)
    session.openResult = .failed(code: -1)
    manager.activateEasyNotesDriver()
    XCTAssertNotEqual(manager.status, .easyNotesActive)
    session.openResult = .success
    session.onDeviceConnected?(ctl, "CTL-472")
    try await Task.sleep(nanoseconds: 30_000_000)
    XCTAssertGreaterThanOrEqual(session.openExclusiveCount, 2)
    XCTAssertEqual(manager.status, .easyNotesActive)
    session.onReport?(report(0xA1, 7000, 4000, 900), "ctl")
    try await Task.sleep(nanoseconds: 30_000_000)
    session.onDeviceDisconnected?(ctl, "CTL-472")
    try await Task.sleep(nanoseconds: 30_000_000)
    XCTAssertEqual(poster.events.last?.type, .leftMouseUp)
    session.onDeviceConnected?(ctl, "CTL-472")
    try await Task.sleep(nanoseconds: 30_000_000)
    session.onReport?(report(0xA1, 7000, 4000, 900), "ctl")
    try await Task.sleep(nanoseconds: 30_000_000)
    manager.revertToWacomDriver()
    XCTAssertEqual(poster.events.last?.type, .leftMouseUp)
  }

  func testShortcutFormatterSymbols() {
    XCTAssertEqual(TabletShortcutFormatter.format(modifiers: [.command, .shift], characters: "z", keyCode: 6), "⇧⌘Z")
    XCTAssertEqual(TabletShortcutFormatter.format(modifiers: [.control, .option, .command], characters: "e", keyCode: 14), "⌃⌥⌘E")
  }

}
