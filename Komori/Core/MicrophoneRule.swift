/// Tells apps that record from a microphone from apps that only listen to system audio. macOS reports both as "running input".
public enum MicrophoneRule {
  /// - Parameters:
  ///   - inputDevices: for each process running input, how many devices it records from.
  ///   - anyInputDeviceRunning: some microphone on the Mac is recording. Asked only when no process names its device.
  /// - Returns: indices of the processes that hold a microphone.
  ///
  /// If a microphone is recording but no process names a device, all of them count: better an extra call than a missed one.
  public static func listeners(inputDevices: [Int], anyInputDeviceRunning: () -> Bool) -> Set<Int> {
    let named = Set(inputDevices.indices.filter { inputDevices[$0] > 0 })
    if !named.isEmpty || inputDevices.isEmpty { return named }
    return anyInputDeviceRunning() ? Set(inputDevices.indices) : []
  }
}
