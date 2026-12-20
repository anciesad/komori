// Debug commands for the island: swift scripts/komorictl.swift expand
import Foundation
let cmd = CommandLine.arguments.dropFirst().first ?? "expand"
DistributedNotificationCenter.default().postNotificationName(Notification.Name("komori.debug"), object: cmd, userInfo: nil, deliverImmediately: true)
