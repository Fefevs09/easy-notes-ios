import CoreGraphics
import Foundation

public struct TabletDisplayDescriptor: Equatable, Sendable {
  public let displayID: UInt32
  public let frame: CGRect
  public let isMain: Bool
  public let name: String
  public init(displayID: UInt32, frame: CGRect, isMain: Bool, name: String = "") {
    self.displayID = displayID
    self.frame = frame
    self.isMain = isMain
    self.name = name
  }
}
public enum TabletCoordinateMapper {
  public static func resolveTargetRect(
    for target: ScreenMappingTarget, displays: [TabletDisplayDescriptor]
  ) -> CGRect? {
    guard !displays.isEmpty else { return nil }
    switch target {
    case .mainDisplay: return displays.first(where: { $0.isMain })?.frame ?? displays.first?.frame
    case .specificDisplay(let id):
      return displays.first(where: { $0.displayID == id })?.frame ?? displays.first(where: {
        $0.isMain
      })?.frame ?? displays.first?.frame
    case .allDisplays: return displays.map { $0.frame }.reduce(CGRect.null) { $0.union($1) }
    }
  }
  public static func map(
    packet: TabletInputPacket, target: ScreenMappingTarget, displays: [TabletDisplayDescriptor],
    preserveAspectRatio: Bool
  ) -> CGPoint? {
    guard let rect = resolveTargetRect(for: target, displays: displays), rect.width > 0,
      rect.height > 0, packet.maxX > 0, packet.maxY > 0
    else { return nil }
    var area = rect
    if preserveAspectRatio {
      let scale = min(rect.width / CGFloat(packet.maxX), rect.height / CGFloat(packet.maxY))
      let w = CGFloat(packet.maxX) * scale
      let h = CGFloat(packet.maxY) * scale
      area = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }
    let x = CGFloat(min(max(packet.x, 0), packet.maxX)) / CGFloat(packet.maxX)
    let y = CGFloat(min(max(packet.y, 0), packet.maxY)) / CGFloat(packet.maxY)
    return CGPoint(
      x: min(max(area.minX + x * area.width, rect.minX), rect.maxX),
      y: min(max(area.minY + y * area.height, rect.minY), rect.maxY))
  }
}
public enum TabletLogicalEvent: Equatable, Sendable {
  case move(point: CGPoint)
  case tipDown(point: CGPoint, pressure: Double)
  case tipDrag(point: CGPoint, pressure: Double)
  case tipUp(point: CGPoint)
  case buttonPressed(source: TabletButtonSource, action: TabletButtonAction)
  case buttonReleased(source: TabletButtonSource, action: TabletButtonAction)
}
public struct TabletInputStateMachine {
  private var tip = false
  private var lastPoint: CGPoint = .zero
  private var buttons: Set<TabletButtonSource> = []
  public init() {}
  public mutating func reset() {
    tip = false
    buttons = []
  }
  public mutating func resetAndEmitReleaseEvents() -> [TabletLogicalEvent] {
    let events: [TabletLogicalEvent] = tip ? [.tipUp(point: lastPoint)] : []
    reset()
    return events
  }
  public mutating func process(
    packet: TabletInputPacket, mappedPoint: CGPoint,
    bindings: [TabletButtonSource: TabletButtonAction]
  ) -> [TabletLogicalEvent] {
    lastPoint = mappedPoint
    var out: [TabletLogicalEvent] = []
    let down = packet.isInRange && packet.isTipDown
    if !packet.isInRange {
      if tip {
        out.append(.tipUp(point: mappedPoint))
      }
    } else if down {
      out.append(
        tip
          ? .tipDrag(point: mappedPoint, pressure: packet.pressure)
          : .tipDown(point: mappedPoint, pressure: packet.pressure))
    } else if tip {
      out.append(.tipUp(point: mappedPoint))
    } else {
      out.append(.move(point: mappedPoint))
    }
    tip = down
    var current: Set<TabletButtonSource> = []
    if packet.penButtonsMask & 1 != 0 { current.insert(.penButton1) }
    if packet.penButtonsMask & 2 != 0 { current.insert(.penButton2) }
    for i in 0..<32 where packet.expressKeysMask & (UInt32(1) << UInt32(i)) != 0 {
      current.insert(.expressKey(index: i))
    }
    for s in current.subtracting(buttons).sorted(by: {
      String(describing: $0) < String(describing: $1)
    }) {
      if let a = bindings[s], a != .none {
        out.append(.buttonPressed(source: s, action: a))
      }
    }
    for s in buttons.subtracting(current).sorted(by: {
      String(describing: $0) < String(describing: $1)
    }) {
      if let a = bindings[s], a != .none {
        out.append(.buttonReleased(source: s, action: a))
      }
    }
    buttons = current
    return out
  }
}
