// Отладочные команды острову: swift scripts/komori.swift expand
import Foundation
let cmd = CommandLine.arguments.dropFirst().first ?? "expand"
DistributedNotificationCenter.default().postNotificationName(Notification.Name("komori.debug"), object: cmd, userInfo: nil, deliverImmediately: true)
