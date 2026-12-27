import SwiftUI

struct DeskDay {
    var selected:Date?
    var now=Date()
    var date:Date {selected ?? now}
    mutating func pick(_ day:Date) {
        let cal=Calendar.current
        selected=cal.isDate(day,inSameDayAs:now) ? nil:cal.startOfDay(for:day)
    }
    mutating func step(_ amount:Int) {
        if let day=Calendar.current.date(byAdding:.day,value:amount,to:date) {pick(day)}
    }
    var title:String {
        let cal=Calendar.current
        let f=DateFormatter()
        f.locale=Locale(identifier:"zh_CN")
        f.dateFormat=cal.component(.year,from:date)==cal.component(.year,from:now) ? "M月d日 EEE":"yyyy年M月d日"
        return f.string(from:date)
    }
    func rows(_ items:[Item])->[Item] {
        let cal=Calendar.current
        return items.filter{$0.due.map{cal.isDate($0,inSameDayAs:date)} ?? false}.sorted {
            if $0.done != $1.done {return !$0.done}
            if $0.timed != $1.timed {return $0.timed}
            return $0.timed && $0.due! < $1.due!
        }
    }
}

final class DeskAnchor:NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {Desk.shared.attach(window)}
    }
}
struct WindowProbe:NSViewRepresentable {
    func makeNSView(context:Context)->DeskAnchor {DeskAnchor()}
    func updateNSView(_ nsView:DeskAnchor,context:Context) {}
}

@MainActor final class Desk:NSObject,ObservableObject,NSWindowDelegate {
    static let shared=Desk()
    weak var main:NSWindow?
    var note:NSWindow?
    var showing=false
    var closed=false
    var blocked:UUID?
    @Published var entering=false
    @Published var feedback=""
    var feedbackID=UUID()
    let draft=NoteDraft()
    func beginEntry() {
        guard !entering else {return}
        feedback="";draft.begin(day.date);entering=true
    }
    @Published var pinned=false
    @Published var day=DeskDay()
    let defaults:UserDefaults
    static let minimum=NSSize(width:312,height:244)
    init(suite:UserDefaults?=nil) {
        #if PREVIEW
        defaults=suite ?? UserDefaults(suiteName:UUID().uuidString)!
        #else
        defaults=suite ?? .standard
        #endif
        super.init()
        NotificationCenter.default.addObserver(self,selector:#selector(screens),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(mainRaised(_:)),name:NSWindow.didBecomeKeyNotification,object:nil)
    }
    func attach(_ window:NSWindow) {main=window}
    @objc func mainRaised(_ n:Notification) {
        if showing,let w=n.object as? NSWindow,w===main {
            showing=false;closed=false;note?.orderOut(nil)
        }
    }
    func fit(_ w:NSWindow) {
        let screens=NSScreen.screens.map(\.visibleFrame)
        guard let fallback=NSScreen.main?.visibleFrame else {return}
        let area=screens.first{$0.contains(NSPoint(x:w.frame.midX,y:w.frame.maxY-16))} ?? fallback
        var frame=w.frame
        if w===note {
            frame.size.width=max(Self.minimum.width,min(frame.width,area.width))
            frame.size.height=max(Self.minimum.height,min(frame.height,area.height))
        }
        let x=max(area.minX,min(frame.minX,area.maxX-frame.width))
        let y=min(area.maxY-frame.height,max(area.minY,frame.minY))
        frame.origin=NSPoint(x:x,y:y)
        if frame != w.frame {w.setFrame(frame,display:true)}
    }
    @objc func screens() {
        if let note {fit(note)}
        if let main,!main.styleMask.contains(.fullScreen) {fit(main)}
    }
    func windowWillResize(_ sender:NSWindow,to proposed:NSSize)->NSSize {
        NSSize(width:max(Self.minimum.width,proposed.width),height:max(Self.minimum.height,proposed.height))
    }
    func windowDidMove(_ notification:Notification) {remember()}
    func windowDidResize(_ notification:Notification) {remember()}
    func windowDidEndLiveResize(_ notification:Notification) {remember()}
    func remember() {
        guard let note else {return}
        defaults.set(NSStringFromPoint(note.frame.origin),forKey:"deskOrigin")
        defaults.set(NSStringFromRect(note.frame),forKey:"deskFrame")
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        remember();closed=true;sender.orderOut(nil);return false
    }
    func pin() {pinned.toggle();note?.level=pinned ? .floating:.normal}
    func front(_ w:NSWindow) {
        fit(w)
        #if !PREVIEW
        if w.isMiniaturized {w.deminiaturize(nil)}
        w.makeKeyAndOrderFront(nil)
        #endif
    }
    func reopen()->Bool {
        guard showing,let note else {return false}
        day.now=Date();closed=false;front(note);return true
    }
    func back() {
        guard let main else {return}
        remember();showing=false;closed=false
        front(main)
        note?.orderOut(nil)
    }
    func open(_ store:Store,models:Models,blocked:UUID?) {
        guard let main else {return}
        self.blocked=blocked
        if note == nil {
            let size=NSSize(width:354,height:408)
            let w=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
            w.isReleasedWhenClosed=false;w.title="叶笺 · 桌面便签"
            w.titleVisibility = .hidden;w.titlebarAppearsTransparent=true
            w.standardWindowButton(.miniaturizeButton)?.isHidden=true
            w.standardWindowButton(.zoomButton)?.isHidden=true
            w.isMovableByWindowBackground=true;w.hidesOnDeactivate=false
            w.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            w.isRestorable=false
            let host=NSHostingView(rootView:DeskView(desk:self,store:store,models:models).frame(minWidth:Self.minimum.width,minHeight:Self.minimum.height-28).environment(\.locale,Locale(identifier:"zh_CN")).tint(pine))
            host.sizingOptions=[.minSize]
            host.autoresizingMask=[.width,.height]
            w.contentView=host
            w.minSize=Self.minimum
            w.setContentSize(size)
            if let encoded=defaults.string(forKey:"deskFrame") {
                let saved=NSRectFromString(encoded)
                if saved.width>=Self.minimum.width && saved.height>=Self.minimum.height {
                    w.setFrame(saved,display:false)
                }
            } else if let origin=defaults.string(forKey:"deskOrigin") {w.setFrameOrigin(NSPointFromString(origin))}
            else if let area=(main.screen ?? NSScreen.main)?.visibleFrame {
                w.setFrameOrigin(NSPoint(x:area.maxX-size.width-24,y:area.maxY-size.height-24))
            }
            note=w;w.delegate=self
        }
        if !entering {day=DeskDay()}
        showing=true;closed=false
        front(note!)
        main.orderOut(nil)
    }
    func toggle(_ id:UUID,in store:Store) {
        guard id != blocked,var item=store.items.first(where:{$0.id==id}) else {return}
        item.done.toggle()
        store.save(item)
    }
}

struct DeskView:View {
    @ObservedObject var desk:Desk
    @ObservedObject var store:Store
    @ObservedObject var models:Models
    @State var calendarOpen=false
    @State var expanded=false
    func refresh(){desk.day.now=Date()}
    var tools:some View {
        HStack(spacing:3) {
            Button {desk.beginEntry()} label:{
                Image(systemName:"plus").font(.system(size:16,weight:.semibold)).frame(width:29,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(ActionHighlight()).help("新建待办（⌘N）").accessibilityLabel("新建待办").keyboardShortcut("n",modifiers:.command)
            Button {desk.pin()} label:{
                Image(systemName:desk.pinned ? "pin.fill":"pin").font(.system(size:14,weight:.medium)).frame(width:30,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(ActionHighlight()).help(desk.pinned ? "取消置顶":"置顶便签").accessibilityLabel("置顶便签")
            Button {desk.back()} label:{Image(systemName:"sidebar.left").font(.system(size:16,weight:.medium)).frame(width:32,height:30).contentShape(Rectangle()).background(pine.opacity(0.09),in:RoundedRectangle(cornerRadius:8))}
                .buttonStyle(.plain).modifier(ActionHighlight()).help("返回完整窗口").accessibilityLabel("返回完整窗口")
        }.foregroundStyle(pine)
    }
    func step(_ n:Int)->some View {
        Button {desk.day.step(n)} label:{
            Image(systemName:n<0 ? "chevron.left":"chevron.right").font(.system(size:13,weight:.semibold)).frame(width:28,height:30).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(ActionHighlight()).help(n<0 ? "前一天":"后一天").accessibilityLabel(n<0 ? "前一天":"后一天")
    }
    var navigation:some View {
        HStack(spacing:2) {
            step(-1)
            Button {calendarOpen=true} label:{
                HStack(spacing:5) {
                    Text(desk.day.title).font(.system(size:15,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName:"chevron.down").font(.caption)
                }.padding(.horizontal,4).frame(height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(ActionHighlight()).help("选择日期")
                .popover(isPresented:$calendarOpen) {
                    DatePicker("选择日期",selection:Binding(get:{desk.day.date},set:{desk.day.pick($0);calendarOpen=false}),displayedComponents:.date)
                        .datePickerStyle(.graphical).labelsHidden().padding(12).fixedSize()
                }
            step(1)
            Spacer(minLength:3)
            tools.fixedSize()
        }
    }
    func row(_ a:Item)->some View {
        HStack(alignment:.top,spacing:8) {
            Button {desk.toggle(a.id,in:store)} label:{
                Image(systemName:a.done ? "checkmark.circle.fill":"circle").font(.system(size:18)).frame(width:26,height:26).foregroundStyle(pine).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(ActionHighlight()).disabled(desk.blocked==a.id).accessibilityLabel(a.done ? "恢复":"完成")
            Text(a.title).font(.system(size:15)).strikethrough(a.done).foregroundStyle(a.done ? .secondary:.primary).fixedSize(horizontal:false,vertical:true).padding(.top,4)
            Spacer(minLength:2)
            if a.timed,let date=a.due {
                Text(String(format:"%02d:%02d",Calendar.current.component(.hour,from:date),Calendar.current.component(.minute,from:date))).font(.system(size:13,weight:.medium).monospacedDigit()).foregroundStyle(.secondary).fixedSize().padding(.top,5)
            }
        }.padding(.vertical,6)
    }
    var body:some View {
        Group {
            if desk.entering {Quick(desk:desk,draft:desk.draft,store:store,models:models)}
            else {list}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .onReceive(Timer.publish(every:30,on:.main,in:.common).autoconnect()){_ in refresh()}
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)){_ in refresh()}
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.didWakeNotification)){_ in refresh()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refresh()}
    }
    @ViewBuilder var list:some View {
        let all=desk.day.rows(store.items)
        let todo=all.filter{!$0.done}
        let done=all.filter{$0.done}
        VStack(alignment:.leading,spacing:0) {
            navigation
            HStack(spacing:8) {
                if desk.day.selected != nil {
                    Button("回今天"){desk.day.selected=nil}
                        .buttonStyle(.plain).foregroundStyle(pine).fontWeight(.medium)
                        .frame(height:22).help("返回今天")
                } else {Text("今天")}
                Text("剩余 \(todo.count) 项").monospacedDigit()
                Spacer()
                if !done.isEmpty {
                    Button {expanded.toggle()} label:{
                        HStack(spacing:4){Text("已完成 \(done.count)");Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption2)}
                            .frame(height:22).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(ActionHighlight())
                }
            }.font(.system(size:12)).foregroundStyle(.secondary).padding(.horizontal,7).frame(height:22)
            Divider()
            if !desk.feedback.isEmpty {
                Text(desk.feedback).font(.caption).foregroundStyle(pine).padding(.vertical,4).padding(.leading,6)
            }
            if todo.isEmpty && (!expanded || done.isEmpty) {
                VStack(spacing:12) {
                    Image(systemName:done.isEmpty ? "sun.max":"checkmark.circle").font(.system(size:30,weight:.light)).foregroundStyle(pine)
                    Text(done.isEmpty ? (desk.day.selected == nil ? "今天没有待办":"这天没有待办"):"全部完成").foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(expanded ? all:todo) { a in row(a);Divider().opacity(0.55).padding(.leading,34) }
                    }
                }.id(Calendar.current.startOfDay(for:desk.day.date))
            }
            if !store.error.isEmpty {Text(store.error).foregroundStyle(.red).font(.caption)}
        }.padding(.horizontal,12).padding(.top,-5).padding(.bottom,7)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .background(LinearGradient(colors:[pine.opacity(0.075),pine.opacity(0.025),.clear],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .onChange(of:desk.day.selected){_,_ in expanded=false}

    }
}
