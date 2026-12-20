import Foundation

/// Komori used to be called Shima (bundle id com.shima.prototype). On the first launch under the new name,
/// carry over settings and the Application Support folder, so the shelf, widgets and limits survive the rename.
enum LegacyMigration {
  private static let oldDomain = "com.shima.prototype"
  private static let doneKey = "migratedFromShima"

  static func run() {
    let d = UserDefaults.standard
    guard !d.bool(forKey: doneKey) else { return }

    // 1. Settings: copy every key of the old defaults domain that the new one doesn't have yet.
    if let old = d.persistentDomain(forName: oldDomain) {
      for (k, v) in old where d.object(forKey: k) == nil { d.set(v, forKey: k) }
    }

    // 2. Data folder: move ~/Library/Application Support/Shima to …/Komori and leave a symlink behind.
    //    The symlink keeps an already installed Claude Code status line script working: its command still points at the old path.
    let fm = FileManager.default
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let oldDir = support.appendingPathComponent("Shima", isDirectory: true)
    let newDir = support.appendingPathComponent("Komori", isDirectory: true)
    var isDir: ObjCBool = false
    let oldIsRealDir = fm.fileExists(atPath: oldDir.path, isDirectory: &isDir) && isDir.boolValue
      && (try? fm.destinationOfSymbolicLink(atPath: oldDir.path)) == nil
    if oldIsRealDir && !fm.fileExists(atPath: newDir.path) {
      do {
        try fm.moveItem(at: oldDir, to: newDir)
        try fm.createSymbolicLink(at: oldDir, withDestinationURL: newDir)
      } catch {
        NSLog("Komori: could not move the old Shima folder: \(error)")
      }
    }

    d.set(true, forKey: doneKey)
  }
}
