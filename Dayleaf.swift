import SwiftUI
import Combine
import UserNotifications

func leadName(_ v:Int?) -> String {
    guard let v else { return "不提醒" }
    if v==0 { return "按时提醒" }
    return "提前 " + (v%1440==0 ? "\(v/1440) 天" : v%60==0 ? "\(v/60) 小时" : "\(v) 分钟")
}
func labelDate(_ date:Date, _ timed:Bool) -> String {
    let cal=Calendar.current
    let day=cal.isDateInToday(date) ? "今天" : cal.isDateInTomorrow(date) ? "明天" : date.formatted(.dateTime.year().month().day().locale(Locale(identifier:"zh_CN")))
    return day + (timed ? " " + date.formatted(.dateTime.hour().minute().locale(Locale(identifier:"zh_CN"))) : "")
}
enum SectionID:String, CaseIterable {
    case all="全部待办", today="今天", future="接下来", anytime="无日期", done="已完成"
    var icon:String {
        switch self {
        case .all: return "tray"
        case .today: return "sun.max"
        case .future: return "calendar"
        case .anytime: return "calendar.badge.minus"
        case .done: return "checkmark.circle"
        }
    }
    func includes(_ a:Item)->Bool {
        if a.done { return self == .done }
        switch self {
        case .all: return true
        case .today: return a.due.map(Calendar.current.isDateInToday) ?? false
        case .future: return a.due.map { $0 >= Calendar.current.startOfDay(for:Date()).tomorrow } ?? false
        case .anytime: return a.due==nil
        case .done: return false
        }
    }
}
extension Date { var tomorrow:Date { Calendar.current.date(byAdding:.day,value:1,to:self)! } }

@main struct Dayleaf: App {
    init() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--drain-before-upgrade"]) {
            Task { @MainActor in
                do {
                    let owner=NotificationOwner.current
                    let lock=try owner.acquire()
                    defer {try? lock.close()}
                    let center=UNUserNotificationCenter.current()
                    guard await NotificationOwner.purge(center) else {exit(2)}
                    try owner.releaseIfEmpty(await center.pendingNotificationRequests().map(\.identifier))
                    print("Dayleaf queue verified empty")
                    exit(0)
                } catch {exit(3)}
            }
            RunLoop.main.run()
            exit(4)
        }
    }
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject var store=Store()
    @StateObject var models=Models()
    var body: some Scene {
        Window("叶笺",id:"main") {
            Home().environmentObject(store).environmentObject(models).environment(\.locale,Locale(identifier:"zh_CN"))
                .frame(minWidth:820,minHeight:550).tint(pine)
        }.defaultSize(width:940,height:650).windowStyle(.hiddenTitleBar)
        #if PREVIEW
        Settings { Text("隔离测试版已停用联网与钥匙串操作").padding(24) }
        #else
        Settings { Preferences().environmentObject(models).environment(\.locale,Locale(identifier:"zh_CN")) }
        #endif
    }
}
struct ActionHighlight:ViewModifier {
    @State private var hover=false
    func body(content:Content)->some View {
        content.background(pine.opacity(hover ? 0.10:0),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle()).onHover{hover=$0}
    }
}
struct Home: View {
    @EnvironmentObject var store:Store
    @EnvironmentObject var models:Models
    @State var job:Task<Void,Never>?
    @State var generation=UUID()
    @State var section=SectionID.all
    @State var raw=""
    @State var replacing:Item?
    @State var deleting:Item?
    @State var editing:Item?
    @State var editingOrigin:Snapshot?
    func beginEditing(_ item:Item) {
        editingOrigin=active
        editing=item
    }
    @State var cache=[Snapshot:Review]()
    @State var active:Snapshot?
    @State var now=Date()
    @State var focus=false
    @State var composing=false
    let timer=Timer.publish(every:15,on:.main,in:.common).autoconnect()
    var sidebar: some View {
        VStack(alignment:.leading,spacing:6) {
            Label { Text("叶笺") } icon: { BrandLeaf() }.font(brandFont).foregroundStyle(pine).padding(.leading,10).padding(.bottom,14)
            ForEach(SectionID.allCases,id:\.self) { s in
                if s == .done { Divider().padding(.vertical,9) }
                Button { section=s;active=nil;stop() } label:{
                    HStack(spacing:10) {
                        Image(systemName:s.icon).font(.system(size:15,weight:.medium)).frame(width:20).foregroundStyle(pine)
                        Text(s.rawValue)
                        Spacer()
                        Text("\(store.items.filter(s.includes).count)").foregroundStyle(.secondary).monospacedDigit().font(.caption)
                    }.padding(11).background(section==s ? pine.opacity(0.14):.clear,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                }.buttonStyle(.plain).modifier(ActionHighlight())
            }
            Spacer()
            SettingsLink {
                HStack(spacing:10){Image(systemName:"gearshape").font(.system(size:15,weight:.medium)).frame(width:20); Text("设置")}.padding(11).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(ActionHighlight()).help("设置（⌘,）")
        }.padding(.horizontal,14).padding(.top,14).padding(.bottom,12).frame(width:193).background(.thinMaterial)
    }
    func reminderSummary(_ a:Item)->String {
        let future=a.alerts.filter{$0.date>now}
        if a.alerts.isEmpty {return "不提醒"}
        if future.isEmpty {return "提醒已过"}
        if a.dual==true {return future.count==1 ? "当天 \(a.clockLabel)":"前一天及当天 \(a.clockLabel)"}
        return a.lead==0 && !a.timed ? "当天 \(a.clockLabel)":leadName(a.lead)
    }
    func schedule(_ a:Item)->String {
        guard a.due != nil else {return "无日期"}
        let times=a.alerts.filter{$0.date>now}.map{labelDate($0.date,true)}
        if times.isEmpty {return a.alerts.isEmpty ? "不提醒":"提醒时间已过，已跳过"}
        return "提醒  "+times.joined(separator:"  /  ")
    }
    func row(_ a:Item) -> some View {
        HStack(spacing:8) {
            Button {
                var changed=a
                changed.done.toggle()
                store.save(changed)
            } label:{Image(systemName:a.done ? "checkmark.circle.fill":"circle").font(.system(size:19,weight:.medium)).foregroundStyle(pine).frame(width:32,height:32)}
                .buttonStyle(.plain).modifier(ActionHighlight()).accessibilityLabel(a.done ? "恢复待办":"标记完成").disabled(replacing?.id==a.id).help(a.done ? "恢复待办":"标记完成")
            Button { beginEditing(a) } label:{
                VStack(alignment:.leading,spacing:5) {
                    Text(a.title).font(.system(size:15)).strikethrough(a.done).foregroundStyle(a.done ? .secondary:.primary).multilineTextAlignment(.leading)
                    if let d=a.due {
                        let late = !a.done && (a.timed ? d<now : d<Calendar.current.startOfDay(for:now))
                        HStack(spacing:12) {
                            Label(labelDate(d,a.timed),systemImage:"calendar").foregroundStyle(late ? Color.orange:Color.secondary)
                            if a.fire != nil { Label(reminderSummary(a),systemImage:"bell").foregroundStyle(.secondary).help(schedule(a)) }
                        }.font(.caption)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("编辑事项")
            Menu {
                Button("编辑"){beginEditing(a)}
                if !a.done {Button("重新拆分…"){split(a)}.disabled(busy)}
                Button("删除",role:.destructive){ deleting=a }.disabled(replacing?.id==a.id)
            } label:{Image(systemName:"ellipsis").font(.system(size:16,weight:.semibold)).frame(width:32,height:32)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().modifier(ActionHighlight()).help("更多操作").accessibilityLabel("更多操作")
        }.padding(.vertical,13).padding(.horizontal,5)
    }
    var list:some View {
        let filtered=store.items.filter(section.includes).sorted { ($0.due ?? .distantFuture)<($1.due ?? .distantFuture) }
        return Group {
            if filtered.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:section == .done ? "checkmark.seal":"leaf").font(.system(size:37,weight:.light)).foregroundStyle(pine)
                    Text(section == .done ? "完成的事项会显示在这里":"这里还没有待办").font(.headline)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(filtered) { item in row(item); Divider() }
                    }
                }
            }
        }
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            VStack(alignment:.leading,spacing:11) {
                HStack(spacing:12) {
                    Text(replacing != nil ? "重新拆分" : reviewing ? "确认待办" : section.rawValue).font(.system(size:22,weight:.semibold))
                    Spacer()
                    Text(now,format:.dateTime.month().day().weekday(.wide)).foregroundStyle(.secondary)
                    Button {Desk.shared.open(store,models:models,blocked:replacing?.id)} label:{
                        Image(systemName:"note.text").font(.system(size:17,weight:.medium)).frame(width:34,height:32).contentShape(Rectangle())
                            .background(pine.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain).foregroundStyle(pine).fixedSize().modifier(ActionHighlight()).help("切换到桌面便签").accessibilityLabel("切换到桌面便签")
                }
                composer
                if !store.error.isEmpty { Text(store.error).foregroundStyle(.red) }
                if !store.status.isEmpty {
                    HStack {
                        Text(store.status).foregroundStyle(.orange)
                        Button(store.denied ? "通知设置":"重试") {
                            if store.denied { NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                            else { store.sync(prompt:true) }
                        }
                    }
                }
                if reviewing {results} else if replacing != nil {Spacer()} else {list.layoutPriority(-1)}
            }.padding(.horizontal,26).padding(.top,10).padding(.bottom,15)
        }
        .background(WindowProbe().frame(width:0,height:0))
        .background(Button("快速记录"){focus=true}.keyboardShortcut("n").hidden())
        .sheet(item:$editing) { item in
            ItemEditor(item:item,existing:editingOrigin==nil,policy:models.reminders) { updated in
                if let key=editingOrigin,let index=cache[key]?.items.firstIndex(where:{$0.id==updated.id}) {
                    cache[key]?.items[index]=updated
                } else if editingOrigin==nil && store.items.contains(where:{$0.id==updated.id}) { store.save(updated) }
            }
        }
        .onChange(of:models.choice) { _,_ in stop();active=nil }
        .onDisappear {stop()}
        .onAppear { focus=true; store.sync() }
        .onReceive(timer){now=$0}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in now=Date();store.sync()}
        .alert("删除这条事项？",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { a in
            Button("取消",role:.cancel){}
            Button("删除",role:.destructive){ store.save(a,delete:true) }
        } message:{a in Text(a.title)}
    }
}
