import Foundation

public struct TabletInputPacket: Equatable, Sendable {
  public let x, y, maxX, maxY: Int
  public let pressure: Double
  public let rawPressure: Int
  public let isInRange, isTipDown: Bool
  public let penButtonsMask, expressKeysMask: UInt32
  public let deviceID: String
  public init(
    x: Int, y: Int, maxX: Int, maxY: Int, pressure: Double, rawPressure: Int, isInRange: Bool,
    isTipDown: Bool, penButtonsMask: UInt32, expressKeysMask: UInt32, deviceID: String
  ) {
    self.x = x
    self.y = y
    self.maxX = maxX
    self.maxY = maxY
    self.pressure = min(max(pressure, 0), 1)
    self.rawPressure = rawPressure
    self.isInRange = isInRange
    self.isTipDown = isTipDown
    self.penButtonsMask = penButtonsMask
    self.expressKeysMask = expressKeysMask
    self.deviceID = deviceID
  }
}
public protocol TabletProtocolAdapter {
  var profile: TabletDeviceProfile { get }
  func parse(report: [UInt8], deviceID: String) -> TabletInputPacket?
}
public struct WacomReportParser: TabletProtocolAdapter {
  public let profile: TabletDeviceProfile
  public init(profile: TabletDeviceProfile) { self.profile = profile }
  public func parse(report: [UInt8], deviceID: String) -> TabletInputPacket? {
    guard report.count >= 10, report[0] == 2, profile.maxX > 0, profile.maxY > 0 else { return nil }
    let f = report[1]
    let x = Int(report[2]) | Int(report[3]) << 8
    let y = Int(report[4]) | Int(report[5]) << 8
    let raw = Int(report[6]) | Int(report[7]) << 8
    let tip = f & 1 != 0
    let pressure = min(max(raw, 0), max(0, profile.maxPressure))
    return TabletInputPacket(
      x: min(max(x, 0), profile.maxX), y: min(max(y, 0), profile.maxY), maxX: profile.maxX,
      maxY: profile.maxY,
      pressure: tip && profile.maxPressure > 0 ? Double(pressure) / Double(profile.maxPressure) : 0,
      rawPressure: pressure, isInRange: f & 0x20 != 0, isTipDown: tip,
      penButtonsMask: UInt32((f >> 1) & 3), expressKeysMask: 0, deviceID: deviceID)
  }
}
public struct GenericHIDDigitizerSample: Sendable {
  public var tipSwitch, inRange, barrelSwitch, secondaryBarrelSwitch: Bool
  public var x, y, maxX, maxY, tipPressure, maxPressure: Int
  public var expressKeysMask: UInt32 = 0
  public init(
    tipSwitch: Bool, inRange: Bool, barrelSwitch: Bool, secondaryBarrelSwitch: Bool, x: Int, y: Int,
    maxX: Int, maxY: Int, tipPressure: Int, maxPressure: Int, expressKeysMask: UInt32 = 0
  ) {
    self.tipSwitch = tipSwitch
    self.inRange = inRange
    self.barrelSwitch = barrelSwitch
    self.secondaryBarrelSwitch = secondaryBarrelSwitch
    self.x = x
    self.y = y
    self.maxX = maxX
    self.maxY = maxY
    self.tipPressure = tipPressure
    self.maxPressure = maxPressure
    self.expressKeysMask = expressKeysMask
  }
}
public enum GenericHIDDigitizerParser {
  public static func parse(sample s: GenericHIDDigitizerSample, deviceID: String)
    -> TabletInputPacket?
  {
    guard s.maxX > 0, s.maxY > 0 else { return nil }
    let p = min(max(s.tipPressure, 0), max(0, s.maxPressure))
    return TabletInputPacket(
      x: min(max(s.x, 0), s.maxX), y: min(max(s.y, 0), s.maxY), maxX: s.maxX, maxY: s.maxY,
      pressure: s.tipSwitch && s.maxPressure > 0 ? Double(p) / Double(s.maxPressure) : 0,
      rawPressure: p, isInRange: s.inRange, isTipDown: s.tipSwitch,
      penButtonsMask: (s.barrelSwitch ? 1 : 0) | (s.secondaryBarrelSwitch ? 2 : 0),
      expressKeysMask: s.expressKeysMask, deviceID: deviceID)
  }
}
