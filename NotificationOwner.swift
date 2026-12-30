import Foundation
import CryptoKit
import UserNotifications

// A different ad-hoc executable may see an entirely separate notification queue.
// Claim *before* the first add, release only after the old queue is verified empty.
struct NotificationOwner {
    struct Lease:Codable {let build:String;let lastFire:Date}
    let url:URL
    let build:String
    static let current:NotificationOwner = {
        let root=URL.applicationSupportDirectory.appending(path:"Dayleaf")
        let id=Bundle.main.bundleIdentifier!
        let bytes=try? Data(contentsOf:Bundle.main.executableURL!)
        let hash=bytes.map{SHA256.hash(data:$0).map{String(format:"%02x",$0)}.joined()} ?? ""
        return NotificationOwner(url:root.appending(path:id+".notifications.json"),build:hash)
    }()
    func owner() throws -> Lease? {
        guard FileManager.default.fileExists(atPath:url.path) else {return nil}
        return try JSONDecoder().decode(Lease.self,from:Data(contentsOf:url))
    }
    func claim(through date:Date,now:Date=Date()) throws {
        guard !build.isEmpty else {throw Failure.unavailable}
        let old=try owner()
        if let old,old.lastFire>now,old.build != build {throw Failure.foreign}
        if let old,old.build==build,old.lastFire>=date {return}
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(Lease(build:build,lastFire:date)).write(to:url,options:.atomic)
    }
    func release() throws {
        if let old=try owner() {
            guard old.build==build else {throw Failure.foreign}
            try FileManager.default.removeItem(at:url)
        }
    }
    enum Failure:Error {case foreign,unavailable}
    static func purge(_ center:UNUserNotificationCenter) async ->Bool {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        for _ in 0..<8 {
            try? await Task.sleep(for:.milliseconds(150))
            let pending=await center.pendingNotificationRequests()
            let delivered=await center.deliveredNotifications()
            if pending.isEmpty && delivered.isEmpty {return true}
        }
        return false
    }
}

extension NotificationOwner {
    // Hold an advisory lock through reconciliation, including across await points.
    func acquire() throws -> FileHandle {
        let dir=url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let fd=open(url.appendingPathExtension("lock").path,O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else {throw Failure.unavailable}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        guard flock(handle.fileDescriptor,LOCK_EX|LOCK_NB)==0 else {throw Failure.unavailable}
        return handle
    }
    func releaseIfEmpty(_ pending:[String]) throws {
        guard pending.isEmpty else {throw Failure.unavailable}
        try release()
    }
}
