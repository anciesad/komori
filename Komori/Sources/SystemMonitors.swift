import AppKit
import IOBluetooth
import IOKit.ps
import Observation

/// Батарея Mac: уровень, зарядка, оценка времени. IOKit Power Sources шлёт уведомление при каждом изменении.
@Observable
final class PowerMonitor {
  static let shared = PowerMonitor()

  var level: Double = 1
  var charging = false
  var onAC = false
  var hasBattery = false
  var minutesToFull: Int?
  var minutesToEmpty: Int?

  /// Подключили / отключили зарядку.
  @ObservationIgnored var onPlugChange: ((Bool) -> Void)?
  @ObservationIgnored private var source: CFRunLoopSource?

  func start() {
    read()
    let ctx = Unmanaged.passUnretained(self).toOpaque()
    source = IOPSNotificationCreateRunLoopSource({ ctx in
      guard let ctx else { return }
      let me = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
      DispatchQueue.main.async { me.read() }
    }, ctx)?.takeRetainedValue()
    if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
  }

  func read() {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
    let wasAC = onAC
    for ps in list {
      guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
            d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
      hasBattery = true
      let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 100
      let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
      level = Double(cur) / Double(Swift.max(1, max))
      charging = d[kIOPSIsChargingKey] as? Bool ?? false
      onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
      let full = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
      let empty = d[kIOPSTimeToEmptyKey] as? Int ?? -1
      minutesToFull = full > 0 ? full : nil
      minutesToEmpty = empty > 0 ? empty : nil
    }
    if hasBattery && wasAC != onAC && started { onPlugChange?(onAC) }
    started = true
  }

  @ObservationIgnored private var started = false

  /// «До 100% примерно 45 мин» / «хватит примерно на 9 ч».
  var estimate: String {
    if onAC {
      if level >= 0.995 { return L("Заряжено полностью") }
      // Первые минуты после подключения macOS ещё не знает время — пишем факт, без «…». Когда узнает, текст обновится сам.
      guard let m = minutesToFull else { return charging ? L("Заряжается от сети") : L("Подключено к сети") }
      return L("До 100% примерно ") + Self.fmt(m)
    }
    guard let m = minutesToEmpty else { return L("Работает от батареи") }
    return L("Хватит примерно на ") + Self.fmt(m)
  }

  static func fmt(_ m: Int) -> String {
    if m < 60 { return L("%d мин", m) }
    let h = Double(m) / 60
    return h < 10 ? String(format: L("%.1f ч"), h).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ".", with: Lang.ru ? "," : ".") : L("%d ч", Int(h))
  }
}

/// AirPods: появление в выводах звука = подключились. Заряд — из system_profiler (последний известный).
@Observable
final class AirPodsMonitor {
  static let shared = AirPodsMonitor()

  var connected = false
  var name = "AirPods"
  var address: String?
  var left: Double?
  var right: Double?
  var caseLevel: Double?
  /// Подключились — и звук переключился на них.
  @ObservationIgnored var onConnect: ((Bool) -> Void)?

  func refreshBattery(_ done: (() -> Void)? = nil) {
    DispatchQueue.global(qos: .userInitiated).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
      p.arguments = ["SPBluetoothDataType", "-json"]
      let out = Pipe()
      p.standardOutput = out
      p.standardError = FileHandle.nullDevice
      try? p.run()
      let data = out.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let arr = j["SPBluetoothDataType"] as? [[String: Any]], let root = arr.first else { return }
      var found: (String, [String: Any], Bool)?
      for (key, isOn) in [("device_connected", true), ("device_not_connected", false)] {
        for entry in root[key] as? [[String: Any]] ?? [] {
          for (n, v) in entry {
            guard let info = v as? [String: Any], info["device_batteryLevelLeft"] != nil || n.lowercased().contains("airpods") else { continue }
            if found == nil || (isOn && found?.2 == false) { found = (n, info, isOn) }
          }
        }
      }
      func pct(_ s: Any?) -> Double? {
        guard let s = s as? String else { return nil }
        let digits = s.filter(\.isNumber)
        return Double(digits).map { $0 / 100 }
      }
      DispatchQueue.main.async {
        if let (n, info, _) = found {
          self.name = n
          self.address = info["device_address"] as? String
          self.left = pct(info["device_batteryLevelLeft"])
          self.right = pct(info["device_batteryLevelRight"])
          self.caseLevel = pct(info["device_batteryLevelCase"])
        }
        done?()
      }
    }
  }

  /// Вызывается при изменении списка выводов звука.
  func audioDevicesChanged(_ devices: [AudioOutputs.Device], current: AudioDeviceID) {
    let pods = devices.first { $0.kind == .airpods }
    let now = pods != nil
    if now != connected {
      connected = now
      if now {
        if let pods { name = pods.name }
        refreshBattery { self.onConnect?(true) }
      }
    }
  }

  /// «Подключить AirPods»: через IOBluetooth (система спросит доступ к Bluetooth), иначе — настройки Bluetooth.
  /// Идёт подключение — на кнопке «Подключаю…».
  var connecting = false

  /// Подключение по Bluetooth блокирует поток до 10–30 с (и ждёт системного разрешения на Bluetooth),
  /// поэтому только в фоне: остров не замирает. Не вышло за 12 с — открываем настройки Bluetooth.
  func connect() {
    guard !connecting else { return }
    guard let a = address else { openSettings(); return }
    connecting = true
    var finished = false
    DispatchQueue.global(qos: .userInitiated).async {
      let ok = IOBluetoothDevice(addressString: a)?.openConnection() == kIOReturnSuccess
      DispatchQueue.main.async {
        guard !finished else { return }
        finished = true
        self.connecting = false
        if ok { self.refreshBattery() } else { self.openSettings() }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
      guard !finished else { return }
      finished = true
      self.connecting = false
      self.openSettings()
    }
  }

  private func openSettings() {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
  }
}

/// Яркость встроенного экрана (DisplayServices). Опрос 10 раз в секунду;
/// HUD показываем только на скачки от клавиш (≥ 3%), плавный автоподбор яркости игнорируем.
final class BrightnessMonitor {
  static let shared = BrightnessMonitor()
  var onChange: ((Double) -> Void)?

  private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
  private var get: GetFn?
  private var last: Float?
  private var timer: Timer?

  func start() {
    guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
          let sym = dlsym(h, "DisplayServicesGetBrightness") else { return }
    get = unsafeBitCast(sym, to: GetFn.self)
    timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
    RunLoop.main.add(timer!, forMode: .common)
  }

  private var lastShown: CFTimeInterval = 0

  private func poll() {
    guard let get else { return }
    var v: Float = 0
    guard get(CGMainDisplayID(), &v) == 0 else { return }
    defer { last = v }
    guard let l = last else { return }
    let d = abs(v - l)
    let now = CACurrentMediaTime()
    // Клавиша яркости меняет уровень рывком (шаг 1/16), автояркость — медленно и мелко.
    if d >= 0.012 || (now - lastShown < 1.6 && d > 0.0005) {
      lastShown = now
      onChange?(Double(v))
    }
  }
}

import Carbon

/// Смена раскладки: распределённое уведомление TIS → код языка и системная иконка источника ввода.
final class InputSourceMonitor {
  static let shared = InputSourceMonitor()
  var onChange: ((String, NSImage?) -> Void)?
  private var obs: NSObjectProtocol?

  func start() {
    obs = DistributedNotificationCenter.default().addObserver(
      forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, let (code, icon) = Self.current() else { return }
      self.onChange?(code, icon)
    }
  }

  static func current() -> (String, NSImage?)? {
    guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
    func prop(_ k: CFString) -> AnyObject? {
      guard let p = TISGetInputSourceProperty(src, k) else { return nil }
      return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
    }
    let langs = prop(kTISPropertyInputSourceLanguages) as? [String] ?? []
    let id = prop(kTISPropertyInputSourceID) as? String ?? ""
    let code = (langs.first.map { String($0.prefix(2)) } ?? String(id.split(separator: ".").last ?? "")).uppercased()
    var icon: NSImage?
    if let url = prop(kTISPropertyIconImageURL) as? URL {
      // У системных раскладок рядом лежит @2x/.tiff — NSImage подберёт сам.
      icon = NSImage(contentsOf: url)
    }
    if icon == nil, let ref = TISGetInputSourceProperty(src, kTISPropertyIconRef) {
      icon = NSImage(iconRef: OpaquePointer(ref))
    }
    // Своя монохромная иконка раскладки (как у раскладки Бирмана) — красим в белый, как в строке меню.
    // У стандартных раскладок Apple TIS отдаёт цветную клавиатурку 32×32: в белый силуэт она не годится,
    // там берём системный символ клавиатуры.
    if let i = icon, isMonochrome(i) { i.isTemplate = true } else { icon = nil }
    return (code, icon)
  }

  /// Иконка без цвета: ни один заметный пиксель не насыщен.
  static func isMonochrome(_ img: NSImage) -> Bool {
    var r = CGRect(x: 0, y: 0, width: 32, height: 32)
    guard let cg = img.cgImage(forProposedRect: &r, context: nil, hints: nil),
          let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let _ = Optional(ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 32))),
          let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
    var colored = 0, opaque = 0, gray = 0
    for i in stride(from: 0, to: 32 * 32 * 4, by: 4) {
      let a = Int(d[i + 3]); guard a > 60 else { continue }
      opaque += 1
      let mx = max(d[i], d[i + 1], d[i + 2]), mn = min(d[i], d[i + 1], d[i + 2])
      if Int(mx) - Int(mn) > 40 { colored += 1 }
      // Серая заливка внутри (как у клавиатурки Apple) — тоже не template.
      if mx > 120 && mx - mn < 20 && a > 200 { gray += 1 }
    }
    // Свой глиф раскладки бывает цветным (у Бирмана — одноцветный силуэт), его красим как template.
    // Отсекаем только клавиатурку Apple: у неё серая заливка.
    _ = colored
    return opaque > 0 && gray * 4 < opaque
  }
}
