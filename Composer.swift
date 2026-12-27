import SwiftUI

private struct SendStyle:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.foregroundStyle(.white)
            .background(pine.opacity(enabled ? (configuration.isPressed ? 0.78:1):0.42),in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
    }
}

struct Snapshot:Hashable {
    let text:String
    let provider:Provider
    let model:String
    var address:String=""
}
struct ItemEditor:View {
    @State var item:Item
    let existing:Bool
    let policy:ReminderDefaults
    let apply:(Item)->Void
    @Environment(\.dismiss) private var dismiss
    var date:Binding<Date> {
        Binding(get:{item.due ?? Date()},set:{ value in
            let cal=Calendar.current
            item.due=cal.date(bySettingHour:item.timed ? cal.component(.hour,from:value):item.dayClock/60,
                              minute:item.timed ? cal.component(.minute,from:value):item.dayClock%60,second:0,of:value)
        })
    }
    func choose(_ day:Date) {
        item.due=day;item.dayMinute=nil
        item.timed=false;item.dual=true;item.lead=nil
        item=policy.apply(item)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            Text(existing ? "编辑待办":"编辑预览").font(.title2.bold())
            TextField("事项标题",text:$item.title,axis:.vertical).lineLimit(1...5).font(.body).textFieldStyle(.roundedBorder)
            HStack {
                Label("日期",systemImage:"calendar").frame(width:75,alignment:.leading)
                if item.due == nil {
                    Button("今天"){choose(Date())}
                    Button("明天"){choose(Date().tomorrow)}
                    Button("选择日期"){choose(Date())}
                } else {
                    DatePicker("",selection:date,displayedComponents:.date).labelsHidden().datePickerStyle(.field)
                    Button("清除日期"){item.due=nil;item.dayMinute=nil;item.timed=false;item.lead=nil;item.dual=nil}
                }
            }
            if item.due != nil {
                HStack {
                    Label("时间",systemImage:"clock").frame(width:75,alignment:.leading)
                    Toggle("指定时间",isOn:Binding(get:{item.timed},set:{ enabled in
                        let muted=item.lead==nil && item.dual != true
                        item.timed=enabled
                        if enabled {item.dayMinute=nil;item.dual=nil;if !muted && item.lead==nil {item.lead=0}}
                        else if let day=item.due {choose(day);if muted {item.dual=nil;item.lead=nil}}
                    }))
                    if item.timed {DatePicker("",selection:date,displayedComponents:.hourAndMinute).labelsHidden()}
                }
                HStack {
                    Label("提醒",systemImage:"bell").frame(width:75,alignment:.leading)
                    Menu {
                        Button("不提醒"){item.dual=nil;item.lead=nil}
                        if !item.timed {Button("前一天及当天 \(item.clockLabel)"){item.dual=true;item.lead=nil}}
                        ForEach([0,5,10,15,30,60,120,1440,2880],id:\.self){ n in
                            Button(n==0 && !item.timed ? "当天 \(item.clockLabel)":leadName(n)){item.dual=nil;item.lead=n}
                        }
                    } label:{Text(item.dual==true ? "前一天及当天 \(item.clockLabel)" : item.lead==0 && !item.timed ? "当天 \(item.clockLabel)":leadName(item.lead))}.frame(width:200)
                }
                if !item.alerts.isEmpty {
                    let future=item.alerts.filter{$0.date>Date()}.map{labelDate($0.date,true)}
                    Text(future.isEmpty ? "提醒时间已过，将跳过提醒":future.joined(separator:"  /  ")).font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(existing ? "保存修改":"应用修改"){
                    item.title=item.title.trimmingCharacters(in:.whitespacesAndNewlines)
                    apply(item);dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(item.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width:430).tint(pine)
    }
}

extension Home {

    var current:Review? {active.flatMap{cache[$0]?.applying(models.reminders)}}
    var cleaned:String {raw.trimmingCharacters(in:.whitespacesAndNewlines)}
    var reviewing:Bool {active != nil || job != nil}
    var busy:Bool {replacing != nil || !raw.isEmpty || reviewing}
    var ready:[Item] {
        current?.selected(store.items,replacing:replacing?.id) ?? []
    }
    func stop() {
        job?.cancel();job=nil
        generation=UUID()

    }
    func input(_ value:String) {
        stop();active=nil;raw=value;focus=true
    }
    func cancel() {
        stop();active=nil;cache.removeAll()
        if replacing != nil {raw="";replacing=nil}
        focus=true
    }
    func split(_ a:Item) {
        guard !busy else {return}
        cache.removeAll()
        replacing=a
        input(Parser.recovered(a))
        focus=true
    }
    func show() {
        guard !composing,!cleaned.isEmpty,job==nil else {return}
        stop()
        focus=false
        let choice=models.choice
        let key=Snapshot(text:raw,provider:choice.provider,model:choice.model,address:choice.address)
        if cache[key] != nil {active=key;return}
        let token=generation
        job=Task {
            #if PREVIEW
            let review=await Review.make(choice,key.text) { choice,_,draft,_ in
                try await Task.sleep(for:.milliseconds(200))
                return Extraction(items:try Extractor.decode(#"{"decision":"accept","items":[]}"#,draft:draft),model:choice.model)
            }
            #else
            let review=await Review.make(choice,key.text)
            #endif
            guard !Task.isCancelled,generation==token,choice==models.choice,key.text==raw else {return}
            cache[key]=review
            active=key
            job=nil
        }
    }
    func commit() {
        let batch=ready
        guard job==nil,active?.text==raw,!batch.isEmpty,replacing==nil || batch.count>=2,
              store.saveBatch(batch,replacing:replacing?.id) else {return}
        if !batch.allSatisfy(section.includes) {section = .all}
        raw="";cancel()
    }
    var composer:some View {
        VStack(alignment:.leading,spacing:10) {
            ZStack(alignment:.topLeading) {
                if raw.isEmpty && !composing {
                    Text("写下或粘贴待办，支持多行输入").font(.system(size:16)).foregroundStyle(.secondary).padding(.leading,5).padding(.top,2).allowsHitTesting(false)
                }
                DraftEditor(text:Binding(get:{raw},set:input),focus:$focus,composing:$composing)
            }.frame(height:reviewing ? 58:152)
            HStack {
                if replacing != nil && !reviewing {Button("取消"){cancel()}.buttonStyle(.plain)}
                else if !reviewing { Text("回车换行，⌘↩ 发送").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("停止"){stop()}
                } else if active==nil {
                    Button {show()} label:{Text("发送").fontWeight(.semibold).frame(width:86,height:34)}
                        .buttonStyle(SendStyle())
                        .keyboardShortcut(.return,modifiers:.command).disabled(cleaned.isEmpty || composing)
                        .help("发送并预览，确认后才生成待办（⌘↩）").accessibilityLabel("发送").accessibilityHint("查看预览，确认后才生成待办")
                }
            }.frame(height:reviewing && job==nil ? 0:32)
        }.padding(15).background(.background,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(pine.opacity(focus ? 0.55:0.23)))
            .shadow(color:.black.opacity(0.04),radius:5,y:2)
    }
    func reviewRow(_ a:Item,_ duplicate:Bool)->some View {
        let excluded=active.flatMap{cache[$0]?.excluded.contains(a.id)}==true
        let action=excluded ? "纳入本批":"从本批排除"
        return HStack(spacing:8) {
            Button {
                guard let key=active else {return}
                if excluded {cache[key]?.excluded.remove(a.id)}
                else {cache[key]?.excluded.insert(a.id)}
            } label:{
                Image(systemName:excluded ? "square" : duplicate ? "minus.square":"checkmark.square.fill")
                    .font(.system(size:18,weight:.medium)).foregroundStyle(excluded || duplicate ? Color.secondary:pine)
                    .frame(width:32,height:32)
            }.buttonStyle(.plain).modifier(ActionHighlight()).help(action).accessibilityLabel(action)
            Button {beginEditing(a)} label:{
                VStack(alignment:.leading,spacing:6) {
                    Text(a.title).font(.system(size:15,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                    HStack(spacing:13) {
                        if let due=a.due {
                            Label(labelDate(due,a.timed),systemImage:"calendar")
                            Label(reminderSummary(a),systemImage:a.alerts.isEmpty ? "bell.slash":"bell").help(schedule(a))
                        } else {Text("无日期")}
                        if duplicate && !excluded {Text("重复，将跳过").foregroundStyle(.orange)}
                    }.font(.system(size:12)).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading)
                    .opacity(excluded ? 0.45:1).contentShape(Rectangle())
            }.buttonStyle(.plain).help("编辑此条预览")
            Button("编辑"){beginEditing(a)}.buttonStyle(.bordered).controlSize(.regular)
                .fixedSize().help("编辑标题、日期、时间和提醒")
        }.padding(.vertical,11).padding(.trailing,10)
    }
    @ViewBuilder var results:some View {
        if job != nil {
            Spacer()
        } else {
            if let review=current {
                let batch=ready
                let ids=Set(batch.map(\.id))
                if review.fallback || replacing != nil {
                    HStack {
                        if review.fallback {Text("请核对拆分结果").foregroundStyle(.secondary)}
                        Spacer()
                        if replacing != nil {Text("确认后替换原事项").foregroundStyle(.secondary)}
                    }.font(.callout)
                }
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(review.items) { a in
                            reviewRow(a,!ids.contains(a.id))
                            Divider()
                        }

                    }
                }.id(active).frame(maxHeight:.infinity)
                HStack {
                    if replacing != nil && batch.count<2 { Text("至少需要两条不同的待办").font(.callout).foregroundStyle(.orange) }
                    else if !store.permissionHint.isEmpty && !Item.plan(batch,now:now).isEmpty { Text(store.permissionHint).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("取消"){cancel()}.keyboardShortcut(.cancelAction)
                    Button(replacing == nil ? "确认生成 \(batch.count) 条":"确认替换为 \(batch.count) 条"){commit()}
                        .buttonStyle(.borderedProminent).disabled(batch.isEmpty || (replacing != nil && batch.count<2))
                }.controlSize(.large)
            } else {Spacer()}
        }
    }
}
