import SwiftUI

@MainActor final class NoteDraft:ObservableObject {
    @Published var text=""
    @Published var review:Review?
    @Published var focus=false
    @Published var composing=false
    @Published var job:Task<Void,Never>?
    var day=Date()
    var original=""
    var service:AIChoice?
    var token=UUID()
    var cached:Review?
    var reviewedAt=Date.distantPast
    func begin(_ date:Date) {
        if !Calendar.current.isDate(day,inSameDayAs:date) {cached=nil}
        day=date;focus=true;composing=false
    }
    func stop() {
        token=UUID();job?.cancel();job=nil
    }
    func cancel(){
        stop();review=nil;focus=false;composing=false
    }
    func send(_ choice:AIChoice) {
        guard job==nil,!composing,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        focus=false
        if original==text,service==choice,Calendar.current.isDateInToday(reviewedAt),let cached {review=cached;return}
        stop()
        let key=token,raw=text,target=day,now=Date()
        job=Task {
            #if PREVIEW
            let value=await Review.forNote(choice,raw,day:target,now:now){c,_,draft,_ in Extraction(items:draft,model:c.model)}
            #else
            let value=await Review.forNote(choice,raw,day:target,now:now)
            #endif
            guard !Task.isCancelled,key==token else {return}
            job=nil
            guard raw==text else {return}
            reviewedAt=now;original=raw;service=choice;cached=value;review=value
        }
    }
    func update(_ item:Item) {
        guard let idx=review?.items.firstIndex(where:{$0.id==item.id}) else {return}
        review?.items[idx]=item;cached=review
    }
    func commit(_ store:Store,_ policy:ReminderDefaults)->[Item] {
        guard job==nil,text==original,let batch=review?.applying(policy).selected(store.items,replacing:nil),
              !batch.isEmpty,store.saveBatch(batch) else {return []}
        cancel();cached=nil;original="";text=""
        return batch
    }
}

struct Quick:View {
    @ObservedObject var desk:Desk
    @ObservedObject var draft:NoteDraft
    @ObservedObject var store:Store
    @ObservedObject var models:Models
    @State private var editing:Item?
    var stamp:String {
        let fmt=DateFormatter();fmt.locale=Locale(identifier:"zh_CN");fmt.dateFormat="yyyy年M月d日"
        return fmt.string(from:draft.day)
    }
    func detail(_ a:Item)->String {
        guard let d=a.due else {return "无日期"}
        var text=labelDate(d,a.timed)
        if a.alerts.isEmpty {text+=" · 不提醒"}
        else {
            let future=a.alerts.filter{$0.date>Date()}
            if future.isEmpty {text+=" · 提醒已过"}
            else if a.dual==true {text+=(future.count>1 ? " · 前一天及当天 ":" · 当天 ")+a.clockLabel}
            else if a.lead==0 && !a.timed {text+=" · 当天 "+a.clockLabel}
            else {text+=" · "+leadName(a.lead)}
        }
        return text
    }
    func close(){draft.cancel();desk.entering=false}
    func confirm() {
        let batch=draft.commit(store,models.reminders)
        guard !batch.isEmpty else {return}
        desk.entering=false
        let other=batch.filter{ item in item.due.map{!Calendar.current.isDate($0,inSameDayAs:desk.day.date)} ?? true}
        if !other.isEmpty {
            let label=other.first?.due.map{labelDate($0,false)} ?? "无日期"
            let sameDay=other.allSatisfy{$0.due.map(Calendar.current.startOfDay)==other.first?.due.map(Calendar.current.startOfDay)}
            desk.feedback=sameDay ? "已添加 "+String(other.count)+" 项到"+label : "已添加 "+String(other.count)+" 项到其他日期，含"+label
            let key=UUID();desk.feedbackID=key
            Task {
                try? await Task.sleep(for:.seconds(4))
                if desk.feedbackID==key {desk.feedback=""}
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(draft.review==nil ? "新建待办":"确认待办").font(.system(size:15,weight:.semibold))
                Spacer()
                Text("默认 "+stamp).font(.caption).foregroundStyle(.secondary).fixedSize()
            }.frame(height:26)
            if let review=draft.review?.applying(models.reminders) {
                let ready=review.selected(store.items,replacing:nil)
                let ids=Set(ready.map(\.id))
                if review.fallback {Text("请核对拆分结果").font(.caption).foregroundStyle(.secondary)}
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(review.items) { item in
                            let skip=review.excluded.contains(item.id)
                            let duplicate = !skip && !ids.contains(item.id)
                            HStack(spacing:6) {
                                Button {
                                    if skip {draft.review?.excluded.remove(item.id)}
                                    else {draft.review?.excluded.insert(item.id)}
                                    draft.cached=draft.review
                                } label:{
                                    Image(systemName:skip ? "square":duplicate ? "minus.square":"checkmark.square.fill").font(.system(size:16)).foregroundStyle(skip || duplicate ? Color.secondary:pine).frame(width:25,height:30)
                                }.buttonStyle(.plain).accessibilityLabel(skip ? "纳入本批":"排除该项")
                                Button {editing=item} label:{
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.title).font(.system(size:14,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                                        Text(detail(item)).font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                        if duplicate {Text("重复，将跳过").font(.caption).foregroundStyle(.orange)}
                                    }.multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle()).opacity(skip ? 0.5:1)
                                }.buttonStyle(.plain)
                                Button("编辑"){editing=item}.controlSize(.small).fixedSize()
                            }.padding(.vertical,8)
                            Divider()
                        }
                    }
                }
                if !store.error.isEmpty {Text(store.error).font(.caption).foregroundStyle(.red).lineLimit(2)}
                HStack {
                    Button("取消"){close()}
                    Button("改原文"){draft.review=nil;draft.focus=true}
                    Spacer()
                    Button("确认生成 "+String(ready.count)+" 条"){confirm()}.buttonStyle(.borderedProminent).disabled(ready.isEmpty)
                }.controlSize(.regular)
            } else {
                ZStack(alignment:.topLeading) {
                    if draft.text.isEmpty && !draft.composing {
                        Text("写下待办，支持多行").foregroundStyle(.secondary).padding(.leading,5).padding(.top,2).allowsHitTesting(false)
                    }
                    DraftEditor(text:$draft.text,focus:$draft.focus,composing:$draft.composing)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(9)
                    .background(.background,in:RoundedRectangle(cornerRadius:10))
                    .overlay(RoundedRectangle(cornerRadius:10).stroke(pine.opacity(0.38)))
                    .disabled(draft.job != nil)
                HStack {
                    Button("取消"){close()}
                    Spacer()
                    if draft.job != nil {
                        ProgressView().controlSize(.small)
                        Button("停止"){draft.stop();draft.focus=true}
                    } else {
                        Text("回车换行，⌘↩ 发送").font(.caption).foregroundStyle(.secondary)
                        Button("发送"){draft.send(models.choice)}
                            .keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent)
                            .disabled(draft.composing || draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                            .help("发送并预览（⌘↩）")
                    }
                }
            }
        }.padding(.horizontal,14).padding(.bottom,12)
        .background(LinearGradient(colors:[pine.opacity(0.075),.clear],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .sheet(item:$editing){item in
            ItemEditor(item:item,existing:false,policy:models.reminders){draft.update($0)}
        }
        .onChange(of:models.choice){_,_ in draft.stop();draft.cached=nil}
    }
}
