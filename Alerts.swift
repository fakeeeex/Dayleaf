import SwiftUI
import UserNotifications

func requestFor(_ item: Item, fire: Date, key:String?=nil) -> UNNotificationRequest {
    var calendar = Calendar(identifier:.gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT:0)!
    let time = calendar.dateComponents([.calendar,.timeZone,.year,.month,.day,.hour,.minute,.second],from:fire)
    let content = UNMutableNotificationContent()
    content.title = item.title
    content.body = item.lead == 0 ? "现在到时间了" : "计划时间 " + item.due!.formatted(date:.abbreviated,time:.shortened)
    if !item.timed,let day=item.due {
        let cal=Calendar.current
        if cal.isDate(day,inSameDayAs:fire) {content.body="今天的待办"}
        else if let next=cal.date(byAdding:.day,value:1,to:fire),cal.isDate(day,inSameDayAs:next) {content.body="明天的待办"}
        else {content.body="计划日期 "+day.formatted(date:.abbreviated,time:.omitted)}
    }
    content.sound = .default
    return UNNotificationRequest(identifier:key ?? item.id.uuidString,content:content,trigger:UNCalendarNotificationTrigger(dateMatching:time,repeats:false))
}

class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    #if !CHECK
    @MainActor func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        !Desk.shared.reopen()
    }
    #endif
    func applicationDidFinishLaunching(_ notification:Notification) {
        if let name=Bundle.main.object(forInfoDictionaryKey:"CFBundleIconFile") as? String,
           let url=Bundle.main.url(forResource:name,withExtension:nil),let image=NSImage(contentsOf:url) {
            NSApp.applicationIconImage=image
        }
    }
    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.sound,.list])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps:true)
            #if !CHECK
            if Desk.shared.showing {Desk.shared.back();return}
            #endif
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        completionHandler()
    }
}

@MainActor final class Store: ObservableObject {
    @Published var items = [Item]()
    @Published var error = ""
    @Published var status = ""
    @Published var denied = false
    @Published var permissionHint = ""
    #if PREVIEW
    let disk = Disk(url:FileManager.default.temporaryDirectory.appending(path:UUID().uuidString+"/tasks.json"))
    #else
    let disk = Disk(url:URL.applicationSupportDirectory.appending(path:"Dayleaf/tasks.json"))
    #endif
    var locked = false
    var running = false
    var dirty = false
    var ask = false
    var removed = Set<String>()
    init() {
        do { items = try disk.read() }
        catch { locked=true; self.error="无法读取本地数据，为保护原文件已暂停写入。"+error.localizedDescription }
    }

    @discardableResult func save(_ item:Item, delete:Bool=false) -> Bool {
        saveBatch(delete ? []:[item], replacing:item.id)
    }

    func saveBatch(_ batch:[Item], replacing:UUID?=nil) -> Bool {
        guard !locked else {return false}
        let list=batch + items.filter { $0.id != replacing }
        do {
            guard try disk.read()==items else {
                error="本地数据已变化，请重新打开应用再保存。"
                return false
            }
            try disk.write(list)
        } catch {self.error="保存失败 "+error.localizedDescription;return false}
        if let old=items.first(where:{$0.id==replacing}) { removed.formUnion(old.identifiers) }
        items=list
        error=""
        sync(prompt: !Item.plan(batch,now:Date()).isEmpty)
        return true
    }

    func sync(prompt: Bool=false) {
        #if PREVIEW
        return
        #else
        guard !locked else { return }
        dirty=true
        ask = ask || prompt
        guard !running else { return }
        running=true
        Task {
            let center = UNUserNotificationCenter.current()
            while dirty {
                dirty=false
                let prompt=ask
                ask=false
                let ids=Array(removed)
                removed.removeAll()
                if !ids.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers:ids)
                    center.removeDeliveredNotifications(withIdentifiers:ids)
                }
                let plan=Item.plan(items,now:Date())
                let pending=await center.pendingNotificationRequests()
                let stale=pending.map(\.identifier).filter { plan[$0]==nil }
                if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers:stale) }
                status=""
                denied=false

                do {
                    var auth=await center.notificationSettings().authorizationStatus
                    permissionHint = auth == .denied ? "通知已关闭，保存后需在系统设置中开启" : auth == .notDetermined ? "首次保存未来提醒时，系统会请求通知权限" : ""
                    guard !plan.isEmpty else { continue }
                    if auth == .notDetermined && prompt {
                        _ = try await center.requestAuthorization(options:[.alert,.sound])
                        auth=await center.notificationSettings().authorizationStatus
                        permissionHint = auth == .denied ? "通知已关闭，需在系统设置中开启" : ""
                    }
                    guard auth == .authorized || auth == .provisional else {
                        denied = auth == .denied
                        status = denied ? "事项已保存，系统通知已关闭。开启后切回应用即可恢复未来提醒。" : "有待启用的提醒"
                        continue
                    }
                    guard !dirty else { continue }
                    let requests=items.flatMap { item in
                        item.alerts.compactMap { alert -> (Date,UNNotificationRequest)? in
                            guard let date=plan[alert.key] else {return nil}
                            return (date,requestFor(item,fire:date,key:alert.key))
                        }
                    }.sorted { $0.0<$1.0 }
                    for (date,req) in requests {
                        if dirty { break }
                        guard date>Date() else {continue}
                        if let old=pending.first(where:{$0.identifier==req.identifier}), !ids.contains(req.identifier),
                           old.content.title==req.content.title, old.content.body==req.content.body,
                           (old.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()==date { continue }
                        do { try await center.add(req) }
                        catch {status="部分提醒未能排入系统 "+error.localizedDescription}
                    }
                    let active=Set(await center.pendingNotificationRequests().map(\.identifier))
                    if plan.contains(where: { $0.value>Date() && !active.contains($0.key) }) { status="部分提醒未能排入系统" }
                } catch { status="无法安排提醒 "+error.localizedDescription }
            }
            running=false
        }
        #endif
    }
}
