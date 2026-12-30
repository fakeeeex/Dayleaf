import Foundation
import UserNotifications
@main struct Check {
    static func main() async throws {
        let cal=Calendar.current
        func at(_ day:Int,_ hour:Int,_ min:Int=0)->Date {
            cal.date(from:DateComponents(year:2036,month:5,day:day,hour:hour,minute:min))!
        }
        let now=at(1,16)
        func parse(_ str:String)->Item { Parser.parse(str,now:now) }
        var a=parse("明天下午三点开会，提前半小时提醒我")
        precondition(a.title=="开会" && a.due==at(2,15) && a.fire==at(2,14,30))
        precondition(parse("买菜").due == nil)
        precondition(!parse("后天取件").timed)
        precondition(parse("明天上午九点半看书，提前十分钟提醒我").fire==at(2,9,20))
        precondition(parse("晚上八点一刻运动，按时提醒我").fire==at(1,20,15))
        precondition(parse("08:30 早餐").due==at(2,8,30))
        precondition(parse("明天25:10测试").due==nil)
        print("PASS parser 7")
        let folder=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        do {
            let url=folder.appending(path:"mock-owner.json")
            let a=NotificationOwner(url:url,build:"first")
            let b=NotificationOwner(url:url,build:"second")
            let lock=try a.acquire()
            precondition((try? b.acquire())==nil)
            try lock.close()
            let secondLock=try b.acquire();try secondLock.close()
            try a.claim(through:at(3,9),now:now)
            try a.claim(through:at(2,9),now:now)
            let initial=try a.owner()
            precondition(initial?.lastFire==at(3,9))
            do {try b.claim(through:at(5,9),now:now);fatalError()} catch NotificationOwner.Failure.foreign {}
            do {try a.releaseIfEmpty(["mock.previous"]);fatalError()} catch NotificationOwner.Failure.unavailable {}
            do {try b.release();fatalError()} catch NotificationOwner.Failure.foreign {}
            try a.releaseIfEmpty([])
            try b.claim(through:at(4,9),now:now)
            try a.claim(through:at(7,9),now:at(6,9))
            try a.release()
            print("PASS exclusive queue, owner, no cross-build duplication, failed drain, verified handover and expiry")
        }
        let disk=Disk(url:folder.appending(path:"tasks.json"))
        let list=[a,parse("买菜"),parse("后天取件")]
        try disk.write(list)
        let copy=try disk.read()
        precondition(copy==list)
        try disk.write([])
        let empty=try disk.read()
        precondition(empty.isEmpty)
        print("PASS disk roundtrip + delete")
        func plan(_ list:[Item])->[String:Date] { Item.plan(list,now:now) }
        let id=a.id.uuidString
        precondition(plan([a])==[id:at(2,14,30)])
        let req=requestFor(a,fire:a.fire!)
        precondition(req.identifier==id && (req.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()==at(2,14,30))
        a.lead=0
        precondition(plan([a])==[id:at(2,15)])
        a.done=true
        precondition(plan([a]).isEmpty && plan([]).isEmpty)
        a.done=false
        precondition(Item.plan([a],now:at(2,16)).isEmpty)
        a.lead=nil
        precondition(plan([a]).isEmpty)
        print("PASS offline notification plan, trigger, edit, completion, deletion, past, disabled")
        func batch(_ s:String)->[Item] { Parser.batch(s,now:now) }
        let erp=batch("星月图书系统,12月29号UAT ,12月31号上线")
        print(erp.map(\.title),erp.flatMap(\.alerts).map(\.date))
        precondition(erp.map(\.title)==["星月图书系统 · UAT","星月图书系统 · 上线"])
        precondition(erp.map{cal.component(.day,from:$0.due!)}==[29,31])
        precondition(erp.flatMap(\.alerts).map{cal.component(.day,from:$0.date)}==[28,29,30,31])
        precondition(erp.flatMap(\.alerts).allSatisfy{cal.component(.hour,from:$0.date)==9})
        for i in erp {
            for r in i.alerts {
                let request=requestFor(i,fire:r.date,key:r.key)
                precondition(request.identifier==r.key && (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()==r.date)
            }
        }
        let many=batch("1. 明天下午三点开会，提前半小时提醒我\n2、送报告 5月3日；买牛奶,后天取件，不提醒\n- 5/4 14:00 回访\n（六）整理资料")
        print(many.map(\.title))
        precondition(many.map(\.title)==["开会","送报告","买牛奶","取件","回访","整理资料"])
        precondition(many.map(\.fire)==[at(2,14,30),at(3,9),nil,nil,at(4,14),nil])
        precondition(plan(batch("今天取件")).isEmpty && plan(batch("明天取件")).count==1)
        precondition(batch("后天取件提前一天提醒").first?.fire==at(2,9))
        precondition(batch("买菜、洗衣服，缴费;明天打电话").count==4)
        precondition(batch("1、12月29日看电影\n2、12月31日逛街").count==2)
        precondition(batch("明天开会,备注带上合同").count==1)
        precondition(batch("2025-12-12 办证").first!.fire!<now)
        precondition(batch("明天买菜 后天开会").map(\.title)==["买菜","开会"])
        precondition(batch("明天开会，下午三点").first?.fire==at(2,15))
        precondition(batch("买一点水果").first?.due==nil)
        precondition(batch("3号买票").first?.due==at(3,9))
        precondition(batch("星月图书系统：12月29号UAT；12月31号上线").map(\.title)==erp.map(\.title))
        let old=Item(title:"星月图书系统,UAT ,12月31号上线",due:erp[0].due)
        let recovered=batch(Parser.recovered(old))
        precondition(recovered.map(\.title)==erp.map(\.title) && recovered.map(\.due)==erp.map(\.due))
        precondition(Item.unique(erp+erp,existing:[]).count==2 && Item.unique(erp,existing:erp).isEmpty)
        var changed=erp
        changed[0].done=true
        precondition(plan(changed).count==2 && plan([changed[0]]).isEmpty)
        changed[0].done=false
        changed[0].due=at(6,9)
        precondition(plan(changed).count==4 && plan(changed)[changed[0].identifiers[1]]==at(5,9))
        changed[0].dual=nil
        precondition(plan(changed).count==2)
        print("PASS ERP, mixed list, explicit policies, past, recovery, duplicates, multi-alert lifecycle")
        let legacy = """
        [{"title":"旧任务","id":"0F05A180-3626-4F4A-9977-CA27C57F5948","timed":false,"done":false,"due":1000000000},{"title":"旧提醒","id":"0F05A180-3626-4F4A-9977-CA27C57F5949","timed":true,"done":false,"due":1200000000,"lead":30}]
        """
        try Data(legacy.utf8).write(to:disk.url)
        let before=try disk.read()
        precondition(before[0].alerts.isEmpty && before[1].fire==Date(timeIntervalSinceReferenceDate:1199998200))
        try disk.write(erp+before)
        let after=try disk.read()
        precondition(after==erp+before && after[3].alerts[0].key==before[1].id.uuidString)
        print("PASS v1 -> v2 disk, unchanged IDs and single reminder")
        let demo=batch("整理展会方案，明天初稿，后天定稿；周五下午三点开会，提前半小时提醒我")
        precondition(demo.map(\.title)==["整理展会方案 · 初稿","整理展会方案 · 定稿","开会"])
        precondition(demo[0].due==at(2,9) && demo[1].due==at(3,9) && demo[2].fire==at(2,14,30))
        precondition(batch("下周五开会").first?.due==at(9,9))
        print("PASS isolated project context + Friday local reminders")
        let mock=Data(#"{"data":[{"id":"deepseek-flash"},{"id":"deepseek-v4-pro","name":"Pro"},{"id":"deepseek-flash"}]}"#.utf8)
        let models=try Catalog.decode(mock,200)
        precondition(models.count==2 && models[1].label=="Pro · deepseek-v4-pro")
        precondition((try? Catalog.decode(mock,401))==nil)
        let catalog=Catalog.request("fixture")
        precondition(catalog.httpMethod=="GET" && catalog.httpBody==nil && catalog.url?.path=="/models")
        let ids=try Catalog.parse([["displayName":"Demo","model":"demo-1"]],codex:true)
        precondition(ids.first?.id=="demo-1")
        let sample = #"{"decision":"correct","items":[{"title":"示例 · 布展","date":"2036-05-02","time":"15:00","reminder":"before","minutes":30},{"title":"撤展","date":"2036-05-04","time":"","reminder":"default","minutes":0},{"title":"纸","date":"","time":"","reminder":"off","minutes":0}]}"#
        let response=try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":sample]]]])
        let parsed=try Deep.result(response,200,"demo")
        precondition(parsed.items.count==3 && parsed.items[0].fire==at(2,14,30) && parsed.items[1].alerts.count==2 && parsed.items[2].due==nil)
        precondition((try? Extractor.decode(sample.replacingOccurrences(of:"05-02",with:"02-31")))==nil)
        print("PASS offline model catalogs, GET without body, mock extraction + date validation")
        let online=AIChoice(provider:.deep,model:"fixture")
        let original="明天上午十点布展，提前半小时提醒我；后天撤展"
        var calls=0
        var sent=[Item]()
        let accept = #"{"decision":"accept","items":[]}"#
        let approved=await Review.make(online,original,now:now) { c,text,draft,_ in
            calls+=1;sent=draft
            let request=try Extractor.envelope(text,draft)
            let json=try JSONSerialization.jsonObject(with:Data(request.utf8)) as! Object
            precondition(json.count==2 && json["original"] as? String==original)
            let rows=json["draft"] as! [Object]
            precondition(rows.count==2 && rows.allSatisfy { Set($0.keys)==["title","date","time","reminder","minutes"] })
            precondition(!request.contains(draft[0].id.uuidString))
            return Extraction(items:try Extractor.decode(accept,draft:draft),model:c.model)
        }
        precondition(approved.items==sent && calls==1 && !approved.fallback)
        let corrected=await Review.make(online,original,now:now){ c,_,draft,_ in
            calls+=1
            return try Deep.result(response,200,c.model,draft)
        }
        precondition(calls==2 && !corrected.fallback && corrected.items.map(\.title)==parsed.items.map(\.title))
        let offline=await Review.make(online,original,now:now){_,_,_,_ in calls+=1; throw AIError.timeout}
        precondition(offline.fallback && offline.items.map(\.title)==sent.map(\.title) && calls==3)
        let local=await Review.make(AIChoice(provider:.local,model:""),original,now:now){_,_,_,_ in fatalError("unexpected request")}
        precondition(!local.fallback && local.items.map(\.title)==sent.map(\.title))
        let invalid=await Review.make(online,"---",now:now){c,_,_,_ in
            return Extraction(items:try Extractor.decode(accept,draft:[]),model:c.model)
        }
        precondition(invalid.fallback && !invalid.items.isEmpty)
        var check=approved
        check.excluded.insert(sent[0].id)
        precondition(check.selected([],replacing:nil).count==1)
        check.excluded.removeAll()
        precondition(check.selected([sent[0]],replacing:nil).count==1)
        precondition(check.selected([sent[0]],replacing:sent[0].id).count==2)
        print("PASS accept keeps IDs, correction, timeout fallback, invalid/empty, local-only, exclusions, replacement, minimized payload")
        let base=cal.date(from:DateComponents(year:2026,month:12,day:27,hour:16))!
        func fixed(_ s:String)->[Item] {Parser.batch(s,now:base)}
        let expected=["星月图书系统 · UAT","星月图书系统 · 上线"]
        let exact="星月图书系统,12月29号UAT ,12月31号上线"
        let ref=fixed(exact)
        let ambiguous="星月图书系统，UAT 12.29，12.30、31上线"
        for phrase in [exact,"星月图书系统，UAT 12.29，上线 12.31","星月图书系统UAT 12.29，12.31上线","星月图书系统12.29UAT12.31上线","星月图书系统UAT 12月29号，12月31号上线","星月图书系统，12.29 UAT，12.31 星月图书系统上线","星月图书系统UAT 12.29\n12.31上线","星月图书系统，UAT12.29，上线12.31"] {
            let result=fixed(phrase)
            precondition(result.map(\.title)==expected && result.map(\.due)==ref.map(\.due),phrase)
            precondition(result.flatMap(\.alerts).map{cal.component(.day,from:$0.date)}==[28,29,30,31])
            for item in result {
                for alert in item.alerts {precondition(requestFor(item,fire:alert.date,key:alert.key).content.title==item.title)}
            }
        }
        let uncertain=fixed(ambiguous)
        precondition(uncertain.map(\.title)==[expected[0],"星月图书系统 · 上线（12.30、31，日期待确认）"])
        precondition(uncertain[0].due==ref[0].due && uncertain[1].due==nil && uncertain[1].alerts.isEmpty)
        let contexts=fixed("星月图书系统，UAT 12.29，12.31上线，云朵借阅系统，1.02验收，1.05上线，明天寄快递")
        precondition(contexts.map(\.title)==expected+["云朵借阅系统 · 验收","云朵借阅系统 · 上线","寄快递"])
        for phrase in ["版本 v1.2.3","v2.1 发布","升级版本 2.1","金额 12.29 元","票价12.30","付款12.29","付 12.30","报销 ¥12.29","单价 3.14","预算12.29万"] {
            let rows=fixed(phrase)
            precondition(rows.count==1 && rows[0].due==nil && rows[0].title==phrase,phrase)
        }
        let reply = #"{"decision":"correct","items":[{"title":"星月图书系统 · UAT","date":"2026-12-29","time":"","reminder":"default","minutes":0},{"title":"上线","date":"2026-12-31","time":"","reminder":"default","minutes":0}]}"#
        let repaired=try Extractor.decode(reply,draft:ref)
        precondition(repaired.map(\.title)==expected && repaired.map(\.due)==ref.map(\.due))
        let doubled=try Extractor.decode(reply.replacingOccurrences(of:"上线",with:"星月图书系统 · 星月图书系统 · 上线"),draft:ref)
        precondition(doubled.map(\.title)==expected)
        let bare=reply.replacingOccurrences(of:"上线",with:"12.31")
        precondition((try? Extractor.decode(bare,draft:ref))==nil)
        precondition((try? Extractor.decode(reply,draft:uncertain))==nil)
        for (input,answer,isFallback) in [(exact,accept,false),(exact,reply,false),(exact,bare,true),(ambiguous,accept,false),(ambiguous,reply,true),(ambiguous,"",true)] {
            let result=await Review.make(online,input,now:base){c,_,draft,_ in
                if answer.isEmpty {throw AIError.timeout}
                return Extraction(items:try Extractor.decode(answer,draft:draft),model:c.model)
            }
            precondition(result.fallback==isFallback && result.items.map(\.title)==fixed(input).map(\.title))
            precondition(result.items.map(\.due)==fixed(input).map(\.due))
        }
        print("PASS 2026-12-27 ERP context, dot dates, paired dates, money, versions, notification titles, accept/correct/reject/offline")
        let typed="星月图书系统 · UAT12.31  上线1.21"
        let dates=[cal.date(from:DateComponents(year:2026,month:12,day:31,hour:9))!,
                   cal.date(from:DateComponents(year:2027,month:1,day:21,hour:9))!]
        func checkTwo(_ items:[Item],_ phrase:String) {
            precondition(items.map(\.title)==expected,phrase)
            precondition(items.compactMap(\.due)==dates,phrase)
            precondition(Item.unique(items,existing:ref).count==2)
            precondition(Item.unique(items,existing:items).isEmpty)
            let reminders=items.flatMap(\.alerts).map(\.date)
            precondition(reminders.count==4 && reminders.map{cal.component(.day,from:$0)}==[30,31,20,21])
            precondition(reminders.map{cal.component(.year,from:$0)}==[2026,2026,2027,2027])
        }
        for sep in [""," ","  ","　","\t","\n","，",","] {
            let phrase="星月图书系统 · UAT12.31"+sep+"上线1.21"
            checkTwo(fixed(phrase),phrase)
        }
        for phrase in ["星月图书系统UAT12月31号上线1月21号","星月图书系统 UAT 12/31 上线 1/21","星月图书系统 · UAT12．31  上线1．21","星月图书系统 · UAT12.31日  上线1.21日"] {
            checkTwo(fixed(phrase),phrase)
        }
        let other=fixed("门店改造项目验收12.31交付1.21")
        precondition(other.map(\.title)==["门店改造项目 · 验收","门店改造项目 · 交付"] && other.compactMap(\.due)==dates)
        let multi=fixed("春季展会初稿12.31 定稿1.21 布展1.26")
        precondition(multi.map(\.title)==["春季展会 · 初稿","春季展会 · 定稿","春季展会 · 布展"])
        for phrase in ["版本2.1 更新到版本2.2","付款12.31元 余额1.21元","成本12.31 售价1.21","v1.21升级为v2.1"] {
            let items=fixed(phrase)
            precondition(items.count==1 && items[0].due==nil && items[0].title==phrase,phrase)
        }
        for phrase in ["展会12.31到1.21","展会12.31至1.21结束","展会12.31-1.21","展会12.31 ～ 1.21","12.31至1.21参加展会"] {
            precondition(fixed(phrase).count==1,phrase)
        }
        let ok = #"{"decision":"correct","items":[{"title":"UAT","date":"2026-12-31","time":"","reminder":"default","minutes":0},{"title":"上线","date":"2027-01-21","time":"","reminder":"default","minutes":0}]}"#
        let merged = #"{"decision":"correct","items":[{"title":"星月图书系统 · UAT 上线","date":"2026-12-31","time":"","reminder":"default","minutes":0}]}"#
        let swapped=ok.replacingOccurrences(of:"2026-12-31",with:"TMP").replacingOccurrences(of:"2027-01-21",with:"2026-12-31").replacingOccurrences(of:"TMP",with:"2027-01-21")
        for (answer,expectFallback) in [(accept,false),(ok,false),(merged,true),(swapped,true),(ok.replacingOccurrences(of:"2027-01-21",with:"2026-12-31"),true),("",true)] {
            var requests=0
            let view=await Review.make(online,typed,now:base) { c,_,draft,_ in
                requests+=1
                if answer.isEmpty {throw AIError.timeout}
                return Extraction(items:try Extractor.decode(answer,draft:draft),model:c.model)
            }
            precondition(requests==1 && view.fallback==expectFallback)
            checkTwo(view.selected(ref,replacing:nil),typed)
        }
        let localView=await Review.make(AIChoice(provider:.local,model:""),typed,now:base){_,_,_,_ in fatalError("offline only")}
        checkTwo(localView.selected(ref,replacing:nil),typed)
        print("PASS adjacent action/date pairs, 2026-2027 rollover, 2 retained vs existing names, 4 alerts, no retry, merged/swapped/timeout, prices, versions, ranges")
        do {
        let endpoint=Endpoint(" HTTPS://API.EXAMPLE.COM:443/team/v1/chat/completions/ ")!
        precondition(endpoint.base=="https://api.example.com/team/v1" && endpoint==Endpoint(endpoint.base+"/"))
        for bad in ["http://example.com","http://localhost.example.com","https://example.com:65536","https://example.com:","https://example.com:0","https://a:b@example.com","https://x?","https://x#","https://x/v1?token=a","https://x/a/../b","https://x/%2e","https://x//path","https://x/chat/completions/chat/completions","file:///tmp/test","https://","http://127.0.0.1@foo"] {precondition(Endpoint(bad)==nil,bad)}
        for good in ["http://localhost:8080","http://127.0.0.1","http://[::1]:1234/v1"] {precondition(Endpoint(good)?.base==good,good)}
        for other in ["https://example.com/team/v1","https://api.example.com:8443/team/v1","https://api.example.com/Team/v1","https://api.example.com/team/v2"] {precondition(Endpoint(other)!.slot != endpoint.slot)}
        let api=AIChoice(provider:.custom,model:"demo/model-1",address:endpoint.chat.absoluteString)
        let legacyChoice=AIChoice(provider:.deep,model:"deepseek-flash")
        precondition(legacyChoice.slot=="io.github.fakeeeex.dayleaf.deepseek" && legacyChoice.endpoint == .deep && Endpoint.deep.slot != legacyChoice.slot)
        let list=try Catalog.listRequest(api){slot in precondition(slot==endpoint.slot);return "mock"}
        precondition(list.url?.absoluteString==endpoint.base+"/models" && list.httpMethod=="GET" && list.httpBody==nil)
        let available=try Catalog.decode(Data(#"{"data":[{"id":"demo/model-1"}]}"#.utf8),200)
        precondition(available.first?.id==api.model)
        var countAPI=0
        let customView=await Review.make(api,typed,now:base){c,text,draft,date in
            countAPI+=1
            let req=try Extractor.reviewRequest(c,Extractor.instructions(date),Extractor.envelope(text,draft)){slot in precondition(slot==endpoint.slot);return "mock"}
            precondition(req.url?.absoluteString==endpoint.base+"/chat/completions" && req.httpMethod=="POST" && req.value(forHTTPHeaderField:"Authorization")=="Bearer mock")
            let body=try JSONSerialization.jsonObject(with:req.httpBody!) as! Object
            precondition(Set(body.keys)==["messages","model","stream"] && body["model"] as? String==api.model)
            let fake=try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":#"{"decision":"accept","items":[]}"#]]]] as Object)
            return try Deep.result(fake,200,c.model,draft)
        }
        precondition(countAPI==1 && !customView.fallback)
        checkTwo(customView.selected(ref,replacing:nil),typed)
        let invalid=AIChoice(provider:.custom,model:"demo",address:"http://bad.example.com")
        let skipped=try? Catalog.listRequest(invalid){_ in fatalError("invalid service read")}
        precondition(skipped==nil)
        let mockSession=URLSession(configuration:.ephemeral)
        let suspended=mockSession.dataTask(with:list)
        var refused=false
        NoRedirect().urlSession(mockSession,task:suspended,willPerformHTTPRedirection:HTTPURLResponse(url:endpoint.models,statusCode:307,httpVersion:nil,headerFields:nil)!,newRequest:URLRequest(url:Endpoint.deep.chat)){refused=$0==nil}
        precondition(refused)
        suspended.cancel();mockSession.invalidateAndCancel()
        print("PASS custom endpoint validation, loopback, key isolation, DeepSeek compatibility, mock GET/POST single review, blocked redirect")
        }
        do {
            let policy=ReminderDefaults(minute:18*60+25)
            let once=ReminderDefaults(minute:7*60+10,previous:false)
            let day=parse("后天买花")
            let pair=policy.apply(day)
            precondition(!pair.timed && pair.clockLabel=="18:25" && pair.alerts.map(\.date)==[at(2,18,25),at(3,18,25)])
            let one=once.apply(day)
            precondition(one.alerts.map(\.date)==[at(3,7,10)] && !one.timed && one.sameTask(pair))
            precondition(Item.plan([pair],now:at(2,19))==[pair.id.uuidString:at(3,18,25)])
            precondition(Item.plan([one],now:at(3,7,10)).isEmpty)
            precondition(policy.apply(parse("后天开会提前半小时提醒我")).alerts.map(\.date)==[at(3,17,55)])
            precondition(policy.apply(parse("后天开会不提醒")).alerts.isEmpty)
            precondition(policy.apply(parse("后天下午四点开会提前半小时提醒我")).fire==at(3,15,30))
            precondition(policy.apply(parse("后天交稿按时提醒")).alerts.map(\.date)==[at(3,18,25)])
            precondition(policy.apply(parse("买花")).due==nil)
            let midnight=ReminderDefaults(minute:0).apply(day)
            precondition(midnight.alerts.map(\.date)==[at(2,0),at(3,0)])
            let oldOne=Item(title:"legacy",due:at(4,11,35),lead:15)
            let persisted=[day,pair,one,oldOne]
            try disk.write(persisted)
            let loaded=try disk.read()
            precondition(loaded==persisted && loaded[0].dayMinute==nil && loaded[0].alerts.map(\.date)==[at(2,9),at(3,9)] && loaded[3].fire==at(4,11,20))
            precondition(once.apply(loaded[1])==pair)
            for alert in loaded[1].alerts {
                let request=requestFor(loaded[1],fire:alert.date,key:alert.key)
                precondition((request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()==alert.date)
            }
            for view in [approved,corrected,offline,local] {
                let preview=view.applying(once)
                precondition(preview.items.contains{!$0.timed && $0.alerts.count==1 && $0.clockLabel=="07:10"})
                precondition(preview.applying(policy).items==preview.items)
            }
            print("PASS preferred clock, previous day, midnight, explicit rules, dedup, past, old/new disk + triggers, local/accept/correct/fallback")
        }
        do {
            let sample="买书签\n下午三点开会，提前半小时提醒我\n明天交稿\n取件不提醒"
            let selected=at(4,0)
            let localChoice=AIChoice(provider:.local,model:"")
            let note=await Review.forNote(localChoice,sample,day:selected,now:now)
            let items=note.applying(ReminderDefaults(minute:655)).items
            precondition(items.count==4 && items[0].due==at(4,10,55) && items[0].alerts.count==2)
            precondition(items[1].due==at(4,15) && items[1].fire==at(4,14,30))
            precondition(items[2].due==at(2,10,55) && items[3].alerts.isEmpty && items[3].title=="取件")
            let past=await Review.forNote(localChoice,"开会下午三点\n买书签",day:at(1,0),now:now)
            precondition(Item.plan(past.items,now:now).isEmpty && past.items.first?.due==at(1,15))
            precondition(Parser.batch("买书签",now:now).first?.due==nil && Parser.batch("下午三点开会",now:now).first?.due==at(2,15))
            var requests=0
            let accepted=await Review.forNote(online,sample,day:selected,now:now){c,_,draft,_ in
                requests+=1
                precondition(Extractor.instructions(now).contains("2036-05-04"))
                return Extraction(items:try Extractor.decode(accept,draft:draft),model:c.model)
            }
            precondition(accepted.items.map(\.due)==note.items.map(\.due) && requests==1)
            let changed=await Review.forNote(online,"取件",day:selected,now:now){c,_,draft,_ in
                requests+=1
                return Extraction(items:try Extractor.decode(#"{"decision":"correct","items":[{"title":"取包裹","date":"","time":"13:10","reminder":"default","minutes":0}]}"#,draft:draft),model:c.model)
            }
            precondition(requests==2 && changed.items.first?.due==at(4,13,10))
            let fallback=await Review.forNote(online,sample,day:selected,now:now){_,_,_,_ in requests+=1;throw AIError.timeout}
            precondition(fallback.fallback && requests==3 && fallback.items.map(\.due)==note.items.map(\.due))
            let historical=await Review.forNote(localChoice,"08:30 取件\n5月7日交稿\n今天校对\n整理资料",day:at(-1,0),now:now)
            precondition(historical.items.map(\.due)==[at(-1,8,30),at(7,9),at(1,9),at(-1,9)])
            precondition(Item.plan(historical.items,now:now).count==2)
            let shifted=await Review.forNote(online,"明天交稿",day:selected,now:now){c,_,draft,_ in
                requests+=1
                return Extraction(items:try Extractor.decode(#"{"decision":"correct","items":[{"title":"交稿","date":"2036-05-04","time":"","reminder":"default","minutes":0}]}"#,draft:draft),model:c.model)
            }
            precondition(shifted.fallback && shifted.items.first?.due==at(2,9) && requests==4)
            let main=await Review.make(localChoice,"整理资料",now:now)
            precondition(main.items.first?.due==nil && Review.noteDay==nil)
            print("PASS quick note day, explicit tomorrow, clock only, mute, lead, past, no main contamination, mock accept/correct/fallback")
        }
    }
}
