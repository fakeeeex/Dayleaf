import SwiftUI
enum Provider:String,CaseIterable {case local="本地规则",codex="ChatGPT / Codex",deep="DeepSeek",custom="自定义 API"}
struct AIChoice:Equatable {
    let provider:Provider
    let model:String
    var address:String=""
    var endpoint:Endpoint? { provider == .deep ? .deep : provider == .custom ? Endpoint(address):nil }
    var slot:String? {provider == .deep ? Endpoint.legacySlot:endpoint?.slot}
    static func valid(_ value:String)->Bool {true}
}
struct AIError:Error {let message:String;static let bad=AIError(message:"invalid")}
struct ModelOption:Identifiable {let id:String;let label:String}
enum Vault {
    static var found=true
    static func exists(_ slot:String)->Bool? {found}
    static func clear(_ slot:String)throws{fatalError()}
    static func save(_ key:String,_ slot:String)throws{fatalError()}
}
enum Catalog {static func fetch(_ p:AIChoice,typed:String)async throws->[ModelOption]{fatalError()}}
struct Extraction {let items:[Item];let model:String}
enum Extractor {
    static let sample=""
    static func run(_ c:AIChoice,_ text:String)async throws->Extraction{fatalError()}
    static func submit(_ c:AIChoice,_ t:String,_ d:[Item],_ n:Date)async throws->Extraction{fatalError()}
    static func decode(_ s:String,draft:[Item])throws->[Item]{draft}
}
@MainActor final class Store:ObservableObject {
    @Published var items=[Item]()
    let error="",status="",permissionHint=""
    let denied=false
    func sync(prompt:Bool=false){}
    @discardableResult func save(_ item:Item,delete:Bool=false)->Bool {
        guard !delete,let index=items.firstIndex(where:{$0.id==item.id}) else {fatalError()}
        items[index]=item;return true
    }
    func saveBatch(_ batch:[Item],replacing:UUID?=nil)->Bool {items=batch+items;return true}
}
@main struct Offscreen {
    @MainActor static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance=NSAppearance(named:.aqua)
        let models=Models()
        models.choice=AIChoice(provider:.deep,model:"deepseek-flash")
        let store=Store()
        func render<V:View>(_ v:V,_ name:String,_ width:CGFloat=490,_ height:CGFloat=0) {
            let host=NSHostingView(rootView:v.environmentObject(models).environmentObject(store).environment(\.locale,Locale(identifier:"zh_CN")).tint(pine).environment(\.controlActiveState,.key))
            let size=NSSize(width:width,height:height>0 ? height:host.fittingSize.height)
            let w=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
            w.titleVisibility = .hidden;w.titlebarAppearsTransparent=true
            w.contentView=host
            RunLoop.main.run(until:Date().addingTimeInterval(0.22))
            let target=host.superview!
            target.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            var field:NSTextView?
            func inspect(_ view:NSView){
                if let tv=view as? NSTextView,let scroll=tv.enclosingScrollView {
                    field=tv
                    print("editor size",scroll.frame.size,"scroll style",scroll.scrollerStyle.rawValue,"vertical",scroll.hasVerticalScroller,"hidden",scroll.verticalScroller?.isHidden ?? true,"auto",scroll.autohidesScrollers)
                }
                for sub in view.subviews {inspect(sub)}
            }
            inspect(target)
            if name=="keyboard",let tv=field,let scroll=tv.enclosingScrollView {
                func wait(_ t:Double=0.15) {RunLoop.main.run(until:Date().addingTimeInterval(t))}
                func check(_ ok:Bool,_ label:String) {
                    print(ok ? "PASS":"FAIL",label)
                    if !ok {exit(1)}
                }
                w.makeFirstResponder(tv)
                tv.insertText("展览",replacementRange:NSRange(location:NSNotFound,length:0))
                wait()
                tv.insertNewline(nil)
                wait()
                check(tv.string=="展览\n" && scroll.bounds.height==152,"return stays in input")
                tv.setMarkedText("ming",selectedRange:NSRange(location:4,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
                wait()
                check(tv.hasMarkedText() && w.firstResponder===tv,"composition keeps focus")
                tv.insertText("明天",replacementRange:tv.markedRange())
                wait()
                check(tv.string=="展览\n明天" && !tv.hasMarkedText(),"Chinese commit")
                tv.insertText("寄明信片",replacementRange:NSRange(location:NSNotFound,length:0))
                wait()
                let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],timestamp:0,windowNumber:w.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)!
                let handled=w.performKeyEquivalent(with:event)
                wait(0.7)
                print("command return",handled,scroll.bounds.height)
                check(scroll.bounds.height==58,"Command Return opens preview")
                Desk.shared.open(store,models:models,blocked:nil);wait();Desk.shared.back();wait()
                check(scroll.bounds.height==58 && tv.string.contains("寄明信片"),"note round trip keeps preview")
                w.makeFirstResponder(tv)
                tv.insertText("。",replacementRange:NSRange(location:NSNotFound,length:0))
                wait()
                check(w.firstResponder===tv && scroll.bounds.height==152 && tv.string.hasSuffix("。"),"edit preview in place")
                tv.insertText(String(repeating:"\n长文样本：准备书签与桌牌",count:80),replacementRange:NSRange(location:NSNotFound,length:0))
                wait()
                tv.scrollToEndOfDocument(nil)
                wait()
                check(tv.frame.height>scroll.contentSize.height && scroll.contentView.bounds.origin.y>0,"long draft scrolls to end")
                tv.scrollToBeginningOfDocument(nil)
                wait()
                check(scroll.contentView.bounds.origin.y==0 && w.firstResponder===tv,"back to top with focus")
            }
            if name=="entry" || name=="keyboard" {
                let desk=Desk.shared
                precondition(desk.main===w)
                let frame=w.frame,raw=field?.string
                desk.open(store,models:models,blocked:nil)
                guard let note=desk.note,let view=note.contentView?.superview else {fatalError()}
                func draw(_ name:String) {
                    RunLoop.main.run(until:Date().addingTimeInterval(0.24))
                    view.layoutSubtreeIfNeeded()
                    note.displayIfNeeded()
                    let bmp=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bmp)
                    try! bmp.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/offline-ui/"+name+".png"))
                    print(name,view.bounds.size)
                }
                precondition(desk.showing && !w.isVisible && note.level == .normal && !note.hidesOnDeactivate)
                if name=="entry" {
                    draw("note")
                    let today=desk.day.rows(store.items)
                    precondition(today.count==5 && today[0].title=="确认书展平面图" && today.last!.done)
                    let first=today[0]
                    desk.toggle(first.id,in:store)
                    precondition(store.items.first{$0.id==first.id}!.done && desk.day.rows(store.items).filter{!$0.done}.count==3)
                    precondition(store.items.first{$0.id==first.id}!.alerts.isEmpty)
                    desk.toggle(first.id,in:store)
                    desk.day.step(-1)
                    precondition(desk.day.rows(store.items).map(\.title)==["整理往期照片"])
                    desk.day.step(2)
                    precondition(desk.day.rows(store.items).map(\.title)==["预订场地"])
                    draw("note-future")
                    NSLog("mask %@ movable %@ min %@ max %@",String(note.styleMask.contains(.resizable)),String(note.isMovableByWindowBackground),NSStringFromSize(note.minSize),NSStringFromSize(note.maxSize))
                    precondition(note.styleMask.contains(.resizable) && note.isMovableByWindowBackground && desk.windowWillResize(note,to:.zero)==Desk.minimum)
                    note.setFrame(NSRect(origin:note.frame.origin,size:Desk.minimum),display:true)
                    draw("note-small")
                    precondition(note.frame.size==note.minSize && note.contentView?.frame.size==note.minSize)
                    func key(_ code:UInt16,_ char:String) {
                        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command],timestamp:0,windowNumber:note.windowNumber,context:nil,characters:char,charactersIgnoringModifiers:char,isARepeat:false,keyCode:code)!
                        let handled=note.performKeyEquivalent(with:event)
                        NSLog("key %d handled %@",Int(code),String(handled))
                        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
                    }
                    let before=store.items
                    desk.pin()
                    key(45,"n")
                    precondition(desk.entering && note.level == .floating)
                    func waitForEditor() {
                        let until=Date().addingTimeInterval(1)
                        while !(note.firstResponder is DraftEditor.Editor) && Date()<until {
                            RunLoop.main.run(until:Date().addingTimeInterval(0.03))
                        }
                    }
                    waitForEditor()
                    guard let input=note.firstResponder as? DraftEditor.Editor else {fatalError("quick focus")}
                    input.setMarkedText("ming",selectedRange:NSRange(location:4,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
                    precondition(input.hasMarkedText())
                    input.insertText("明天发样稿",replacementRange:input.markedRange())
                    input.insertText("\n下午三点核对桌牌\n购买彩纸",replacementRange:NSRange(location:NSNotFound,length:0))
                    let typed=desk.draft.text
                    note.makeFirstResponder(nil)
                    RunLoop.main.run(until:Date().addingTimeInterval(0.12))
                    precondition(desk.entering && typed==desk.draft.text && desk.draft.review==nil && desk.draft.job==nil)
                    precondition(!desk.windowShouldClose(note) && desk.reopen() && desk.draft.text==typed)
                    note.makeFirstResponder(input)
                    draw("note-input-min")
                    precondition(desk.draft.text.contains("购买彩纸") && store.items==before && !desk.draft.composing)
                    key(36,"\r")
                    draw("note-preview-min")
                    precondition(desk.draft.review?.items.count==3 && store.items==before)
                    Quick(desk:desk,draft:desk.draft,store:store,models:models).close()
                    precondition(!desk.entering && store.items==before)
                    desk.day.step(1)
                    note.setFrame(NSRect(origin:note.frame.origin,size:NSSize(width:354,height:408)),display:true)
                    func click(_ x:CGFloat,_ y:CGFloat) {
                        // Dispatch only to this offscreen fixture window.
                        RunLoop.main.run(until:Date().addingTimeInterval(0.24))
                        let point=NSPoint(x:x,y:note.frame.height-y)
                        let hit=view.hitTest(point)!
                        if let button=hit as? NSButton {
                            button.performClick(nil)
                            RunLoop.main.run(until:Date().addingTimeInterval(0.25))
                            return
                        }
                        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                            let event=NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:note.frame.height-y),
                                modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:note.windowNumber,
                                context:nil,eventNumber:1,clickCount:1,pressure:1)!
                            if type == .leftMouseDown {hit.mouseDown(with:event)} else {hit.mouseUp(with:event)}
                        }
                        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
                    }
                    draw("plus")
                    if #available(macOS 27,*) {desk.beginEntry()} else {click(259,38)}
                    waitForEditor()
                    precondition(desk.entering && note.firstResponder is DraftEditor.Editor && !w.isVisible)
                    draw("note-input")
                    key(36,"\r")
                    draw("note-preview")
                    guard var amended=desk.draft.review?.items.first else {fatalError("preview missing")}
                    amended.title="发书展样稿"
                    desk.draft.update(amended)
                    Quick(desk:desk,draft:desk.draft,store:store,models:models).confirm()
                    precondition(!desk.entering && !desk.feedback.isEmpty && desk.draft.text.isEmpty)
                    precondition(store.items.count==before.count+3 && store.items[0].title==amended.title && desk.draft.commit(store,models.reminders).isEmpty)
                    desk.entering=false
                    desk.toggle(amended.id,in:store)
                    precondition(store.items[0].done && store.items[0].alerts.isEmpty)
                    store.items=before
                    desk.pin();desk.day.step(-1)
                    note.setFrame(NSRect(origin:note.frame.origin,size:Desk.minimum),display:true)
                    print("PASS Quick entry, outside focus, reopen, cross-day feedback, Command-N, focus, IME, send, cancel, preserve, preview, edit, save once, completion, pin")
                    desk.day.step(365)
                    draw("note-year")
                    desk.day.step(-365)
                    desk.day.step(1)
                    precondition(desk.day.rows(store.items).isEmpty)
                    draw("note-empty")
                    desk.day.selected=nil
                    let original=store.items
                    store.items += (1...55).map{ Item(title:"清单第"+String($0)+"项",due:Date()) }
                    draw("note-long")
                    let large=NSSize(width:496,height:512)
                    note.setFrame(NSRect(origin:NSPoint(x:120,y:130),size:large),display:true)
                    desk.fit(note)
                    draw("note-large")
                    precondition(note.frame.size==large && note.contentView?.frame.size==large)
                    let saved=note.frame
                    precondition(NSRectFromString(desk.defaults.string(forKey:"deskFrame") ?? "")==saved)
                    desk.back();desk.open(store,models:models,blocked:nil)
                    precondition(note.frame==saved && frame.size==w.frame.size)
                    let restored=Desk(suite:desk.defaults)
                    restored.attach(w);restored.open(store,models:models,blocked:nil)
                    precondition(restored.note?.frame==saved)
                    restored.back()
                    print("PASS native resize mask, min, expanded, independent main, saved frame on new controller")
                    precondition(desk.day.rows(store.items).count==60)
                    store.items=original
                    desk.pin();precondition(note.level == .floating);desk.pin()
                    note.setFrameOrigin(NSPoint(x:90000,y:90000));desk.screens()
                    precondition(NSScreen.screens.contains{$0.visibleFrame.intersects(note.frame)})
                    desk.windowDidMove(Notification(name:NSWindow.didMoveNotification))
                    precondition(desk.defaults.string(forKey:"deskOrigin") != nil)
                    precondition(!desk.windowShouldClose(note) && desk.closed && desk.reopen() && !desk.closed)
                    print("PASS note complete, restore, same list, empty, long, pin, reposition, close/reopen routing")
                } else {draw("note-keyboard")}
                desk.back()
                RunLoop.main.run(until:Date().addingTimeInterval(0.32))
                target.layoutSubtreeIfNeeded();w.displayIfNeeded()
                precondition(!desk.showing && frame.size==w.frame.size && field?.string==raw)
                print("PASS note return preserves draft and window size")
            }
            let rep=target.bitmapImageRepForCachingDisplay(in:target.bounds)!
            target.cacheDisplay(in:target.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/offline-ui/"+name+".png"))
            print(name,target.bounds.size)
        }
        let text="春日书展，明天交初稿，后天定稿。\n周五下午三点开筹备会，提前半小时提醒我。\n\n买彩纸和桌签\n整理参展名单"
        let suite=models.defaults
        precondition(Models(suite:suite).choice.provider == .local)
        suite.set(Provider.codex.rawValue,forKey:"provider")
        precondition(Models(suite:suite).choice.provider == .local && Models(suite:suite).address.isEmpty)
        suite.set(Provider.deep.rawValue,forKey:"provider")
        suite.set("legacy-example",forKey:"model."+Provider.deep.rawValue)
        let old=Models(suite:suite)
        precondition(old.address==Endpoint.deep.base && old.configuration(old.address)==old.choice)
        precondition(old.choice.slot==Endpoint.legacySlot && old.choice.model=="legacy-example")
        let other=old.configuration(Endpoint.deep.base+"/v1")
        precondition(other.slot != old.choice.slot && other.model.isEmpty)
        old.disable()
        precondition(Models(suite:suite).choice.provider == .local && old.configuration(old.address).slot==Endpoint.legacySlot)
        suite.removeObject(forKey:"customBase")
        suite.removeObject(forKey:"model."+Provider.deep.rawValue)
        models.save(AIChoice(provider:.local,model:""))
        precondition(models.reminders==ReminderDefaults())
        models.reminders=ReminderDefaults(minute:0,previous:false)
        precondition(Models(suite:suite).reminders==models.reminders)
        models.reminders=ReminderDefaults()
        render(Preferences(),"local",494)
        Vault.found=false
        let custom=AIChoice(provider:.custom,model:"example-model",address:"https://api.example.com/v1")
        models.save(custom)
        precondition(Models.saved(.custom,models.defaults,custom.address)==custom.model && Models.saved(.custom,models.defaults,custom.address+"b")=="")
        precondition(Models.saved(.deep,models.defaults)=="deepseek-flash")
        let restored=Models(suite:suite)
        precondition(restored.choice==custom && restored.configuration(restored.address)==custom)
        restored.disable()
        precondition(Models(suite:suite).choice.provider == .local && restored.configuration(restored.address)==custom)
        models.save(custom)
        render(Preferences(api:true),"custom",494)
        Vault.found=true
        render(Preferences(api:true),"settings",494)
        print("PASS single form, offline default, legacy key slot, different path, login isolation, disable and restore")
        models.save(AIChoice(provider:.deep,model:"deepseek-flash"))
        var day=DeskDay(now:Calendar.current.date(from:DateComponents(year:2026,month:12,day:31,hour:22))!)
        let jan=Calendar.current.date(from:DateComponents(year:2027,month:1,day:1))!
        day.step(1);precondition(day.date==jan)
        day.step(-1);precondition(day.selected==nil)
        day.now=jan
        precondition(day.date==jan)
        day.pick(Calendar.current.date(from:DateComponents(year:2024,month:2,day:29))!)
        let leap=day.date
        day.now=jan.tomorrow
        precondition(day.date==leap)
        day.step(1);precondition(Calendar.current.component(.month,from:day.date)==3)
        day.pick(day.now);precondition(day.selected==nil)
        print("PASS cross-year, leap day, calendar selection, midnight follow and explicit day, today")
        let now=Date()
        func timed(_ title:String,_ h:Int,_ m:Int)->Item {
            Item(title:title,due:Calendar.current.date(bySettingHour:h,minute:m,second:0,of:now),timed:true,lead:0)
        }
        store.items=[Item(title:"装好书签和桌牌",due:now),timed("和设计师核对海报",14,0),timed("确认书展平面图",9,30),timed("取回印好的邀请函",17,15),Item(title:"发送参展名单",due:now,done:true),Item(title:"整理往期照片",due:Calendar.current.date(byAdding:.day,value:-1,to:now)),Item(title:"预订场地",due:now.tomorrow),Item(title:"挑选新书")]
        render(Home(raw:"明天把现场照片发给大家"),"entry",940,650)
        store.items=[]
        render(Home(raw:text),"input",940,650)
        let key=Snapshot(text:text,provider:.deep,model:"deepseek-flash")
        let review=Review(items:Parser.batch(text))
        render(Home(raw:text,cache:[key:review],active:key),"screen",820,550)
        for (label,source) in [("project","星月图书系统，UAT 12.29，12.31上线"),("uncertain","星月图书系统，UAT 12.29，12.30、31上线")] {
            let snapshot=Snapshot(text:source,provider:.deep,model:"deepseek-flash")
            let date=Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:16))!
            let items=Parser.batch(source,now:date)
            render(Home(raw:source,cache:[snapshot:Review(items:items)],active:snapshot),"review-"+label,820,550)
        }
        render(Home(),"keyboard",820,550)
        let base=Calendar.current.date(from:DateComponents(year:2026,month:12,day:27,hour:16))!
        let typed="星月图书系统 · UAT12.31  上线1.21"
        store.items=Parser.batch("星月图书系统,12月29号UAT ,12月31号上线",now:base)
        let crossYear=Snapshot(text:typed,provider:.deep,model:"deepseek-flash")
        let preview=Review(items:Parser.batch(typed,now:base))
        precondition(preview.selected(store.items,replacing:nil).count==2)
        render(Home(raw:typed,cache:[crossYear:preview],active:crossYear,now:base),"review-cross-year",940,650)
    }
}
