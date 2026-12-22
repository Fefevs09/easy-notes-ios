import CoreGraphics
import Foundation

public final class TabletEventEmitter {
  private let poster: TabletEventPosting
  private let dispatcher: TabletEasyNotesActionDispatching
  private let deviceID: Int64
  public init(poster: TabletEventPosting, dispatcher: TabletEasyNotesActionDispatching, deviceID: Int64 = 0) {
    self.poster = poster; self.dispatcher = dispatcher; self.deviceID = deviceID
  }
  /// Points use Quartz global coordinates (origin at the main display's upper-left), matching the screen mapper's display coordinates.
  public func emit(_ event: TabletLogicalEvent) {
    switch event {
    case .move(let p): postMouse(.mouseMoved, point: p, pressure: 0)
    case .tipDown(let p, let pressure): postMouse(.leftMouseDown, point: p, pressure: pressure)
    case .tipDrag(let p, let pressure): postMouse(.leftMouseDragged, point: p, pressure: pressure)
    case .tipUp(let p): postMouse(.leftMouseUp, point: p, pressure: 0)
    case .buttonPressed(_, let action): perform(action, down: true)
    case .buttonReleased(_, let action): perform(action, down: false)
    }
  }
  private func postMouse(_ type: CGEventType, point: CGPoint, pressure: Double) {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return }
    e.setIntegerValueField(.mouseEventSubtype, value: 1)
    e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
    e.setDoubleValueField(.mouseEventPressure, value: min(max(pressure, 0), 1))
    e.setIntegerValueField(.tabletEventDeviceID, value: deviceID); poster.post(e)
  }
  private func perform(_ action: TabletButtonAction, down: Bool) {
    guard down else { return }
    switch action {
    case .none: break
    case .easyNotesAction(let a): dispatcher.dispatch(a)
    case .keyboardShortcut(let code, let modifiers, _):
      for type in [CGEventType.keyDown, .keyUp] { guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type == .keyDown) else { continue }; e.flags = CGEventFlags(rawValue: modifiers); poster.post(e) }
    case .mouseClick(let button):
      let cgButton: CGMouseButton = button == .right ? .right : button == .middle ? .center : .left
      let downType: CGEventType = button == .right ? .rightMouseDown : button == .middle ? .otherMouseDown : .leftMouseDown
      let upType: CGEventType = button == .right ? .rightMouseUp : button == .middle ? .otherMouseUp : .leftMouseUp
      let point = CGEvent(source: nil)?.location ?? .zero
      for (type, click) in [(downType, button == .doubleClick ? 1 : 1), (upType, 1), (downType, 2), (upType, 2)] where button == .doubleClick || click == 1 {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: cgButton) else { continue };e.setIntegerValueField(.mouseEventClickState, value: Int64(click));poster.post(e)
      }
    }
  }
}
