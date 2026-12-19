import AppKit
import Foundation

extension Notification.Name {
  static let tabletEasyNotesAction = Notification.Name("easyNotes.tablet.action")
}

public final class TabletActionDispatcher: TabletEasyNotesActionDispatching {
  public init() {}

  public func dispatch(_ action: TabletEasyNotesAction) {
    DispatchQueue.main.async {
      guard NSApp.isActive else { return }
      NotificationCenter.default.post(
        name: .tabletEasyNotesAction,
        object: nil,
        userInfo: ["action": action])
    }
  }
}
