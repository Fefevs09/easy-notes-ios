import CoreGraphics
import Foundation

nonisolated public enum TabletDriverStatus: String, Codable, Equatable, Sendable {
  case noneInstalled, wacomInstalledInactive, wacomActive, easyNotesActive, needsPermissions,
    conflictExclusiveAccess
}
nonisolated public enum ScreenMappingTarget: Codable, Equatable, Sendable {
  case mainDisplay
  case specificDisplay(displayID: UInt32)
  case allDisplays
}
nonisolated public enum TabletButtonSource: Hashable, Codable, Sendable {
  case penButton1, penButton2
  case expressKey(index: Int)
}
nonisolated public enum TabletMouseButton: String, Codable, Equatable, Sendable { case left, right, middle, doubleClick }
nonisolated public enum TabletEasyNotesAction: Equatable, Sendable, Codable {
  case toggleEraser, openRadialMenu, undo, redo
  case selectTool(ToolType)
  case toggleReadingMode
  private enum CodingKeys: String, CodingKey { case kind, tool }
  private enum Kind: String, Codable {
    case toggleEraser, openRadialMenu, undo, redo, selectTool, toggleReadingMode
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .toggleEraser: try c.encode(Kind.toggleEraser, forKey: .kind)
    case .openRadialMenu: try c.encode(Kind.openRadialMenu, forKey: .kind)
    case .undo: try c.encode(Kind.undo, forKey: .kind)
    case .redo: try c.encode(Kind.redo, forKey: .kind)
    case .selectTool(let t):
      try c.encode(Kind.selectTool, forKey: .kind)
      try c.encode(t.rawValue, forKey: .tool)
    case .toggleReadingMode: try c.encode(Kind.toggleReadingMode, forKey: .kind)
    }
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(Kind.self, forKey: .kind) {
    case .toggleEraser: self = .toggleEraser
    case .openRadialMenu: self = .openRadialMenu
    case .undo: self = .undo
    case .redo: self = .redo
    case .selectTool:
      let raw = try c.decode(String.self, forKey: .tool)
      guard let tool = ToolType(rawValue: raw) else {
        throw DecodingError.dataCorruptedError(
          forKey: .tool, in: c, debugDescription: "Unknown tool")
      }
      self = .selectTool(tool)
    case .toggleReadingMode: self = .toggleReadingMode
    }
  }
}
nonisolated public enum TabletButtonAction: Codable, Equatable, Sendable {
  case none
  case mouseClick(TabletMouseButton)
  case keyboardShortcut(keyCode: UInt16, modifiersRawValue: UInt64, displayLabel: String)
  case easyNotesAction(TabletEasyNotesAction)
}
nonisolated public enum TabletReportFormat: String, Codable, Equatable, Sendable {
  case wacomCTL472, wacomIntuos, genericHIDDigitizer
}
nonisolated public struct TabletDeviceProfile: Codable, Equatable, Sendable {
  public let vendorID: Int
  public let productID: Int
  public let name: String
  public let maxX: Int
  public let maxY: Int
  public let maxPressure: Int
  public let reportFormat: TabletReportFormat
  public let initFeatureReports: [[UInt8]]
  public let penButtonCount: Int
  public let expressKeyCount: Int
  public init(
    vendorID: Int, productID: Int, name: String, maxX: Int, maxY: Int, maxPressure: Int,
    reportFormat: TabletReportFormat, initFeatureReports: [[UInt8]], penButtonCount: Int,
    expressKeyCount: Int
  ) {
    self.vendorID = vendorID
    self.productID = productID
    self.name = name
    self.maxX = maxX
    self.maxY = maxY
    self.maxPressure = maxPressure
    self.reportFormat = reportFormat
    self.initFeatureReports = initFeatureReports
    self.penButtonCount = penButtonCount
    self.expressKeyCount = expressKeyCount
  }
  public static let catalog: [Self] = [
    Self(
      vendorID: 0x056A, productID: 0x037A, name: "One by Wacom Small (CTL-472)", maxX: 15200,
      maxY: 9500, maxPressure: 2047, reportFormat: .wacomCTL472, initFeatureReports: [[2, 2]],
      penButtonCount: 2, expressKeyCount: 0),
    Self(
      vendorID: 0x056A, productID: 0x037B, name: "One by Wacom Medium (CTL-672)", maxX: 21600,
      maxY: 13500, maxPressure: 2047, reportFormat: .wacomCTL472, initFeatureReports: [[2, 2]],
      penButtonCount: 2, expressKeyCount: 0),
    Self(
      vendorID: 0x056A, productID: 0x0374, name: "Wacom Intuos S (CTL-4100)", maxX: 15200,
      maxY: 9500, maxPressure: 4095, reportFormat: .wacomIntuos, initFeatureReports: [[2, 2]],
      penButtonCount: 2, expressKeyCount: 4),
    Self(
      vendorID: 0x056A, productID: 0x0376, name: "Wacom Intuos M (CTL-6100)", maxX: 21600,
      maxY: 13500, maxPressure: 4095, reportFormat: .wacomIntuos, initFeatureReports: [[2, 2]],
      penButtonCount: 2, expressKeyCount: 4),
  ]
  public static func profile(vendorID: Int, productID: Int) -> Self? {
    catalog.first { $0.vendorID == vendorID && $0.productID == productID }
  }
}
nonisolated public struct TabletDriverSettings: Codable, Equatable, Sendable {
  public var useEasyNotesDriver: Bool
  public var screenTarget: ScreenMappingTarget
  public var preserveAspectRatio: Bool
  public var buttonBindings: [TabletButtonSource: TabletButtonAction]
  public init(
    useEasyNotesDriver: Bool = false, screenTarget: ScreenMappingTarget = .mainDisplay,
    preserveAspectRatio: Bool = true,
    buttonBindings: [TabletButtonSource: TabletButtonAction] = [
      .penButton1: .easyNotesAction(.toggleEraser), .penButton2: .easyNotesAction(.openRadialMenu),
    ]
  ) {
    self.useEasyNotesDriver = useEasyNotesDriver
    self.screenTarget = screenTarget
    self.preserveAspectRatio = preserveAspectRatio
    self.buttonBindings = buttonBindings
  }
  public static let defaultSettings = TabletDriverSettings()
}
