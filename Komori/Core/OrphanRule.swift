import Foundation

/// Finds helper processes an earlier Komori left running.
public enum OrphanRule {
  /// - Parameters:
  ///   - ps: output of `ps -xww -o pid=,ppid=,command=`.
  ///   - command: the exact command line of the helper.
  /// Only processes whose parent is gone (launchd adopted them) count: a helper of a running Komori has one.
  public static func pids(ps: String, command: String) -> [Int32] {
    ps.split(whereSeparator: \.isNewline).compactMap { line in
      let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
      guard f.count == 3, let pid = Int32(f[0]), pid > 1, f[1] == "1",
            f[2].trimmingCharacters(in: .whitespaces) == command else { return nil }
      return pid
    }
  }
}
