import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import Observation

/// Audio outputs and volume through CoreAudio: real devices, real system volume.
@Observable
final class AudioOutputs {
  static let shared = AudioOutputs()

  struct Device: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let kind: Kind
    enum Kind { case laptop, airpods, headphones, speaker, display }
  }

  var devices: [Device] = []
  var current: AudioDeviceID = 0
  var volume: Double = 0.5
  var muted = false

  @ObservationIgnored private var listening = false

  func refresh() {
    devices = Self.outputDevices()
    AirPodsMonitor.shared.audioDevicesChanged(devices, current: Self.defaultOutput())
    current = Self.defaultOutput()
    volume = Double(Self.volume(of: current) ?? Float(volume))
    muted = Self.isMuted(current)
    startListening()
  }

  func select(_ id: AudioDeviceID) {
    var dev = id
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
    current = id
    volume = Double(Self.volume(of: id) ?? Float(volume))
  }

  /// The volume is being changed from the island itself (slider), so no HUD is needed right now.
  @ObservationIgnored var selfChangeUntil = Date.distantPast

  func setVolume(_ v: Double) {
    selfChangeUntil = Date().addingTimeInterval(0.6)
    let c = max(0, min(1, v))
    volume = c
    var f = Float32(c)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    AudioObjectSetPropertyData(current, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &f)
    if c > 0 && muted {
      var m: UInt32 = 0
      var ma = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
      AudioObjectSetPropertyData(current, &ma, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
      muted = false
    }
  }

  /// The current output has a level macOS can change.
  var adjustable: Bool {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    var settable = DarwinBoolean(false)
    return AudioObjectHasProperty(current, &a) && AudioObjectIsPropertySettable(current, &a, &settable) == noErr && settable.boolValue
  }

  func setMuted(_ on: Bool) {
    selfChangeUntil = Date().addingTimeInterval(0.6)
    var m: UInt32 = on ? 1 : 0
    var ma = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    AudioObjectSetPropertyData(current, &ma, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    muted = on
  }

  /// Subscription to device, volume and device-list changes; the HUD needs it too (stage 2).
  @ObservationIgnored var onVolumeChange: ((Double, Bool) -> Void)?

  private func startListening() {
    guard !listening else { return }
    listening = true
    // Audio drivers may re-publish volume and mute during wake and unlock.
    // MediaKeys reports actual key presses directly, even during this interval.
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                 NSWorkspace.sessionDidBecomeActiveNotification] {
      observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.suppressRestoredVolume()
      })
    }
    observers.append(DistributedNotificationCenter.default().addObserver(
      forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main
    ) { [weak self] _ in self?.suppressRestoredVolume() })
    var devAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devAddr, .main) { [weak self] _, _ in
      self?.refreshCurrent()
    }
    var listAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &listAddr, .main) { [weak self] _, _ in
      guard let self else { return }
      self.devices = Self.outputDevices()
      AirPodsMonitor.shared.audioDevicesChanged(self.devices, current: self.current)
    }
    attachVolumeListener(to: current)
  }

  @ObservationIgnored private var observers: [NSObjectProtocol] = []
  @ObservationIgnored private var restoreUntil = Date.distantPast

  private func suppressRestoredVolume() {
    restoreUntil = Date().addingTimeInterval(1.5)
  }

  @ObservationIgnored private var volumeListenerDevice: AudioDeviceID = 0
  @ObservationIgnored private lazy var volumeBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
    guard let self else { return }
    let level = Self.volume(of: self.current).map(Double.init) ?? self.volume
    let muted = Self.isMuted(self.current)
    guard abs(level - self.volume) > 0.00001 || muted != self.muted else { return }
    self.volume = level
    self.muted = muted
    guard Date() > max(self.restoreUntil, self.selfChangeUntil) else { return }
    self.onVolumeChange?(level, muted)
  }

  private func attachVolumeListener(to id: AudioDeviceID) {
    if volumeListenerDevice != 0 {
      var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
      AudioObjectRemovePropertyListenerBlock(volumeListenerDevice, &a, .main, volumeBlock)
      var m = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
      AudioObjectRemovePropertyListenerBlock(volumeListenerDevice, &m, .main, volumeBlock)
    }
    volumeListenerDevice = id
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    AudioObjectAddPropertyListenerBlock(id, &a, .main, volumeBlock)
    var m = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    AudioObjectAddPropertyListenerBlock(id, &m, .main, volumeBlock)
  }

  private func refreshCurrent() {
    selfChangeUntil = Date().addingTimeInterval(0.6) // switching devices changes the volume; that is not a key press
    current = Self.defaultOutput()
    volume = Double(Self.volume(of: current) ?? Float(volume))
    muted = Self.isMuted(current)
    attachVolumeListener(to: current)
  }

  // MARK: - CoreAudio

  static func defaultOutput() -> AudioDeviceID {
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
    return id
  }

  static func volume(of id: AudioDeviceID) -> Float? {
    var v = Float32(0)
    var size = UInt32(MemoryLayout<Float32>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectHasProperty(id, &addr) else { return nil }
    let st = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v)
    return st == noErr ? v : nil
  }

  static func isMuted(_ id: AudioDeviceID) -> Bool {
    var m = UInt32(0)
    var size = UInt32(MemoryLayout<UInt32>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectHasProperty(id, &addr) else { return false }
    AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &m)
    return m != 0
  }

  static func outputDevices() -> [Device] {
    var size = UInt32(0)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
    return ids.compactMap { id in
      guard hasOutput(id), let name = string(id, kAudioObjectPropertyName) else { return nil }
      let transport = uint(id, kAudioDevicePropertyTransportType)
      // Virtual and aggregate devices (Zoom, Teams, BlackHole) don't belong in the list.
      if transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate { return nil }
      let lower = name.lowercased()
      let kind: Device.Kind
      if transport == kAudioDeviceTransportTypeBuiltIn { kind = .laptop }
      else if lower.contains("airpods") { kind = .airpods }
      else if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE { kind = .headphones }
      else if transport == kAudioDeviceTransportTypeDisplayPort || transport == kAudioDeviceTransportTypeHDMI { kind = .display }
      else { kind = .speaker }
      return Device(id: id, name: name, kind: kind)
    }
  }

  private static func hasOutput(_ id: AudioDeviceID) -> Bool {
    var size = UInt32(0)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size)
    return size > 0
  }

  private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var cf: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &cf) == noErr, let s = cf?.takeRetainedValue() else { return nil }
    return s as String
  }

  private static func uint(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32 {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v = UInt32(0)
    var size = UInt32(MemoryLayout<UInt32>.size)
    AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v)
    return v
  }
}
