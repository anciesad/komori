import Accelerate
import AudioToolbox
import CoreAudio
import Foundation
import QuartzCore

/// Волна в такт: системный звук через Core Audio process tap (macOS 14.4+), FFT → 5 полос.
/// Всё в своей очереди — проверка прав в macOS может ждать без ответа, главный поток не трогаем.
/// Не получилось (нет прав, нет устройства) — эквалайзер остаётся прежней анимацией.
final class AudioLevels {
  static let shared = AudioLevels()

  private let queue = DispatchQueue(label: "komori.audiotap", qos: .userInteractive)
  private let lock = NSLock()
  private var bandsStore = [Float](repeating: 0, count: 5)
  private var lastAt: CFTimeInterval = 0
  private var lastLog: CFTimeInterval = 0
  private var lastAnalyze: CFTimeInterval = 0
  private var peak = [Float](repeating: -60, count: 5)

  private var tapID = AudioObjectID(kAudioObjectUnknown)
  private var aggID = AudioObjectID(kAudioObjectUnknown)
  private var procID: AudioDeviceIOProcID?
  private var sampleRate: Double = 48000
  private var wanted = false
  private var stopWork: DispatchWorkItem?

  // FFT на 1024 отсчёта.
  private let n = 1024
  private let log2n: vDSP_Length = 10
  private var setup: FFTSetup?
  private var ring = [Float](repeating: 0, count: 1024)
  private var ringPos = 0
  private var window = [Float](repeating: 0, count: 1024)

  /// Свежие полосы 0…1 или nil, если звука давно не было (тогда — обычная анимация).
  var bands: [Float]? {
    lock.lock(); defer { lock.unlock() }
    return CACurrentMediaTime() - lastAt < 0.4 ? bandsStore : nil
  }

  /// Играет музыка — слушаем; пауза — через 3 с отпускаем устройство (и индикатор записи в меню).
  func setActive(_ on: Bool) {
    let on = on && Prefs.shared.liveEq
    queue.async { [self] in
      wanted = on
      stopWork?.cancel()
      if on {
        if procID == nil { start() }
      } else if procID != nil {
        let w = DispatchWorkItem { [weak self] in
          guard let self, !self.wanted else { return }
          self.stop()
        }
        stopWork = w
        queue.asyncAfter(deadline: .now() + 3, execute: w)
      }
    }
  }

  // MARK: - Tap

  private func start() {
    if setup == nil {
      setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
      vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    }
    let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    desc.uuid = UUID()
    desc.isPrivate = true
    desc.muteBehavior = .unmuted
    var tap = AudioObjectID(kAudioObjectUnknown)
    var st = AudioHardwareCreateProcessTap(desc, &tap)
    guard st == noErr else { komoriLog("волна: tap не создан (\(st))"); return }
    tapID = tap

    var fmt = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    var fa = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    if AudioObjectGetPropertyData(tap, &fa, 0, nil, &size, &fmt) == noErr, fmt.mSampleRate > 0 { sampleRate = fmt.mSampleRate }

    guard let outUID = Self.defaultOutputUID() else { komoriLog("волна: нет устройства вывода"); stop(); return }
    let dict: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Komori Tap",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceMainSubDeviceKey: outUID,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceIsStackedKey: false,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
      kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
    ]
    var agg = AudioObjectID(kAudioObjectUnknown)
    st = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &agg)
    guard st == noErr else { komoriLog("волна: aggregate не создан (\(st))"); stop(); return }
    aggID = agg

    var proc: AudioDeviceIOProcID?
    st = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, queue) { [weak self] _, input, _, _, _ in
      self?.consume(input)
    }
    guard st == noErr, let proc else { komoriLog("волна: IOProc (\(st))"); stop(); return }
    procID = proc
    st = AudioDeviceStart(agg, proc)
    komoriLog(st == noErr ? "волна: слушаю системный звук, \(Int(sampleRate)) Гц" : "волна: старт не удался (\(st))")
    if st != noErr { stop() }
  }

  private func stop() {
    if let p = procID, aggID != kAudioObjectUnknown {
      AudioDeviceStop(aggID, p)
      AudioDeviceDestroyIOProcID(aggID, p)
    }
    procID = nil
    if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID) }
    aggID = AudioObjectID(kAudioObjectUnknown)
    if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
    tapID = AudioObjectID(kAudioObjectUnknown)
  }

  private static func defaultOutputUID() -> String? {
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return nil }
    var uid: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    a.mSelector = kAudioDevicePropertyDeviceUID
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &uid) == noErr, let s = uid?.takeRetainedValue() else { return nil }
    return s as String
  }

  // MARK: - Анализ

  private func consume(_ input: UnsafePointer<AudioBufferList>) {
    let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
    guard let first = list.first, let d0 = first.mData else { return }
    let ch = Int(max(1, first.mNumberChannels))
    let frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * ch)
    let p0 = d0.assumingMemoryBound(to: Float.self)
    let p1 = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
    for f in 0..<frames {
      // Моно: среднее каналов (interleaved — подряд, non-interleaved — по буферам).
      let v: Float
      if ch >= 2 { v = (p0[f * ch] + p0[f * ch + 1]) * 0.5 }
      else if let p1 { v = (p0[f] + p1[f]) * 0.5 }
      else { v = p0[f] }
      ring[ringPos] = v
      ringPos = (ringPos + 1) & (n - 1)
    }
    analyze()
  }

  private func analyze() {
    guard let setup else { return }
    var x = [Float](repeating: 0, count: n)
    for i in 0..<n { x[i] = ring[(ringPos + i) & (n - 1)] * window[i] }
    var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
    var mag = [Float](repeating: 0, count: n / 2)
    re.withUnsafeMutableBufferPointer { rp in
      im.withUnsafeMutableBufferPointer { ip in
        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
        x.withUnsafeBufferPointer { xp in
          xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2)) }
        }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &mag, 1, vDSP_Length(n / 2))
      }
    }
    // Полосы: бас, низ-середина, середина, верх-середина, верх.
    let edges: [Double] = [40, 160, 500, 1500, 4000, 12000]
    let hz = sampleRate / Double(n)
    let now = CACurrentMediaTime()
    let dt = min(0.1, max(0.001, now - lastAnalyze))
    lastAnalyze = now
    var out = [Float](repeating: 0, count: 5)
    for b in 0..<5 {
      let lo = max(1, Int(edges[b] / hz)), hi = min(n / 2 - 1, max(lo + 1, Int(edges[b + 1] / hz)))
      var sum: Float = 0
      vDSP_meanv(Array(mag[lo..<hi]), 1, &sum, vDSP_Length(hi - lo))
      let db = 10 * log10f(sum + 1e-12)
      // Своя громкость у каждой полосы: пик медленно опускается (8 дБ/с), уровень — от пика вниз на 22 дБ.
      // Так капсулы бьют в долю и на тихом, и на громком треке, а не стоят под потолком.
      peak[b] = max(db, peak[b] - 8 * Float(dt))
      let v = (db - (peak[b] - 22)) / 22
      out[b] = min(1, max(0.06, v * v))
    }
    // Порядок капсул: бас в центре, верх по краям.
    let bars = [out[3], out[1], out[0], out[2], out[4]]
    lock.lock()
    bandsStore = bars
    lastAt = CACurrentMediaTime()
    lock.unlock()
  }
}
