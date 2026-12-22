import Foundation
import IOKit.hid

public final class TabletHIDSession: TabletHIDSessionProtocol {
  public var onDeviceConnected: ((TabletDeviceProfile, String) -> Void)?
  public var onDeviceDisconnected: ((TabletDeviceProfile, String) -> Void)?
  public var onReport: (([UInt8], String) -> Void)?
  public var onGenericHIDSample: ((GenericHIDDigitizerSample, String) -> Void)?
  private var manager: IOHIDManager?
  private var devices: [IOHIDDevice: (TabletDeviceProfile, String)] = [:]
  private var samples: [IOHIDDevice: GenericHIDDigitizerSample] = [:]
  private var opened: [IOHIDDevice] = []
  private var runLoop: CFRunLoop?
  public init() {}
  public func start() {
    guard manager == nil else { return }
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatchingMultiple(m, [
      [kIOHIDVendorIDKey: 0x056A], [kIOHIDDeviceUsagePageKey: 0x0D],
    ] as CFArray)
    IOHIDManagerRegisterDeviceMatchingCallback(m, { context, _, _, dev in
      guard let context else { return }; Unmanaged<TabletHIDSession>.fromOpaque(context).takeUnretainedValue().connected(dev)
    }, Unmanaged.passUnretained(self).toOpaque())
    IOHIDManagerRegisterDeviceRemovalCallback(m, { context, _, _, dev in
      guard let context else { return }; Unmanaged<TabletHIDSession>.fromOpaque(context).takeUnretainedValue().disconnected(dev)
    }, Unmanaged.passUnretained(self).toOpaque())
    IOHIDManagerRegisterInputReportCallback(m, { context, _, sender, _, _, report, length in
      guard let context, let dev = sender.map({ Unmanaged<IOHIDDevice>.fromOpaque($0).takeUnretainedValue() }) else { return }
      Unmanaged<TabletHIDSession>.fromOpaque(context).takeUnretainedValue().received(dev, report: report, length: length)
    }, Unmanaged.passUnretained(self).toOpaque())
    IOHIDManagerRegisterInputValueCallback(m, { context, _, _, value in
      guard let context else { return }
      Unmanaged<TabletHIDSession>.fromOpaque(context).takeUnretainedValue().received(value)
    }, Unmanaged.passUnretained(self).toOpaque())
    runLoop = CFRunLoopGetCurrent(); IOHIDManagerScheduleWithRunLoop(m, runLoop!, CFRunLoopMode.defaultMode.rawValue)
    manager = m; _ = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
  }
  private func connected(_ device: IOHIDDevice) {
    let vid = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
    let pid = (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue ?? 0
    let profile = TabletDeviceProfile.profile(vendorID: vid, productID: pid) ?? TabletDeviceProfile(vendorID: vid, productID: pid, name: "HID Digitizer", maxX: 1, maxY: 1, maxPressure: 1, reportFormat: .genericHIDDigitizer, initFeatureReports: [], penButtonCount: 2, expressKeyCount: 0)
    let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? profile.name
    devices[device] = (profile, name); onDeviceConnected?(profile, name)
  }
  private func disconnected(_ device: IOHIDDevice) {
    samples.removeValue(forKey: device)
    guard let item = devices.removeValue(forKey: device) else { return }
    opened.removeAll { $0 === device }
    onDeviceDisconnected?(item.0, item.1)
  }
  private func received(_ device: IOHIDDevice, report: UnsafePointer<UInt8>, length: CFIndex) {
    guard let item = devices[device], length > 0 else { return }
    onReport?(Array(UnsafeBufferPointer(start: report, count: length)), item.1)
  }
  private func received(_ value: IOHIDValue) {
    let element = IOHIDValueGetElement(value)
    let device = IOHIDElementGetDevice(element)
    guard let item = devices[device], item.0.reportFormat == .genericHIDDigitizer else { return }
    var sample = samples[device] ?? GenericHIDDigitizerSample(
      tipSwitch: false, inRange: false, barrelSwitch: false, secondaryBarrelSwitch: false,
      x: 0, y: 0, maxX: 0, maxY: 0, tipPressure: 0, maxPressure: 0)
    let usagePage = IOHIDElementGetUsagePage(element)
    let usage = IOHIDElementGetUsage(element)
    let intVal = IOHIDValueGetIntegerValue(value)
    let logicalMax = max(1, Int(IOHIDElementGetLogicalMax(element)))
    switch (usagePage, usage) {
    case (0x0D, 0x42): sample.tipSwitch = intVal != 0
    case (0x0D, 0x32): sample.inRange = intVal != 0
    case (0x0D, 0x44): sample.barrelSwitch = intVal != 0
    case (0x0D, 0x5A): sample.secondaryBarrelSwitch = intVal != 0
    case (0x0D, 0x30): sample.tipPressure = Int(intVal); sample.maxPressure = logicalMax
    case (0x01, 0x30): sample.x = Int(intVal); sample.maxX = logicalMax
    case (0x01, 0x31): sample.y = Int(intVal); sample.maxY = logicalMax
    default: return
    }
    samples[device] = sample
    if sample.maxX > 0 && sample.maxY > 0 { onGenericHIDSample?(sample, item.1) }
  }
  public func openExclusive() -> TabletOpenResult {
    var lastError: TabletOpenResult?
    for (device, item) in devices {
      if opened.contains(where: { $0 === device }) { continue }
      let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
      guard result == kIOReturnSuccess else {
        if result == kIOReturnExclusiveAccess { lastError = .exclusiveAccessConflict }
        else if result == kIOReturnNotPermitted { lastError = .notPermitted }
        else { lastError = .failed(code: Int32(result)) }
        continue
      }
      opened.append(device)
      var interfaceFailed = false
      for bytes in item.0.initFeatureReports where !bytes.isEmpty {
        var data = bytes
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(bytes[0]), &data, data.count)
        if result != kIOReturnSuccess {
          IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
          opened.removeAll { $0 === device }
          lastError = .failed(code: Int32(result))
          interfaceFailed = true
          break
        }
      }
      if interfaceFailed { continue }
    }
    return !opened.isEmpty ? .success : (lastError ?? .failed(code: Int32(kIOReturnNotFound)))
  }
  public func stop() {
    for device in opened { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) }
    opened.removeAll()
    if let manager {
      IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
      IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
      IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
      IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
      if let runLoop { IOHIDManagerUnscheduleFromRunLoop(manager, runLoop, CFRunLoopMode.defaultMode.rawValue) }
      IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
    manager = nil
    runLoop = nil
    devices.removeAll()
    samples.removeAll()
  }
  deinit { stop() }
}
