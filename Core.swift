import Foundation

struct ReminderDefaults:Equatable {
    var minute=540
    var previous=true
    init(minute:Int=540,previous:Bool=true) {
        self.minute=(0..<1440).contains(minute) ? minute:540
        self.previous=previous
    }
    init(_ d:UserDefaults) {
        self.init(minute:d.object(forKey:"dayMinute") as? Int ?? 540,
                  previous:d.object(forKey:"previousDay") as? Bool ?? true)
    }
    func save(_ d:UserDefaults) {
        d.set(minute,forKey:"dayMinute")
        d.set(previous,forKey:"previousDay")
    }
    func time(_ day:Date,calendar:Calendar = .current)->Date {
        calendar.date(bySettingHour:minute/60,minute:minute%60,second:0,of:day) ?? day
    }
    // Applied only to new preview rows. Existing records never consult preferences.
    func apply(_ input:Item)->Item {
        guard !input.timed,let day=input.due,input.dayMinute == nil else {return input}
        var result=input
        result.dayMinute=minute
        result.due=time(day)
        if input.dual==true && !previous {result.dual=nil;result.lead=0}
        return result
    }
}

struct Item: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var due: Date?
    var timed = false
    var lead: Int?
    var done = false

    // Missing in 1.0 files. Never infer new reminders while loading.
    var dual: Bool?
    var dayMinute:Int?
    var dayClock:Int {
        if let dayMinute {return dayMinute}
        guard dual != true,let due else {return 540}
        let cal=Calendar.current
        return cal.component(.hour,from:due)*60+cal.component(.minute,from:due)
    }
    var clockLabel:String { String(format:"%02d:%02d",dayClock/60,dayClock%60) }
    var fire: Date? { alerts.last?.date }
    var identifiers: [String] { [id.uuidString, id.uuidString + ".previous"] }
    var alerts: [(key:String,date:Date)] {
        guard !done, let due else { return [] }
        if dual == true && !timed {
            let cal=Calendar.current
            let setting=ReminderDefaults(minute:dayClock)
            let morning=setting.time(due)
            guard let yesterday=cal.date(byAdding:.day,value:-1,to:cal.startOfDay(for:due)) else {return [(identifiers[0],morning)]}
            let before=setting.time(yesterday)
            return [(identifiers[1],before),(identifiers[0],morning)]
        }
        guard let lead else {return []}
        return [(identifiers[0],due.addingTimeInterval(-60 * Double(lead)))]
    }
    static func plan(_ list: [Item], now: Date) -> [String: Date] {
        var result = [String: Date]()
        for item in list {
            for alert in item.alerts where alert.date>now { result[alert.key]=alert.date }
        }
        return result
    }
    func sameTask(_ other: Item) -> Bool {
        !other.done && title.lowercased()==other.title.lowercased() && timed==other.timed &&
            (timed ? due==other.due : due.map(Calendar.current.startOfDay)==other.due.map(Calendar.current.startOfDay))
    }
    static func unique(_ proposed:[Item], existing:[Item], replacing:UUID?=nil) -> [Item] {
        var found=existing.filter { $0.id != replacing }
        var result=[Item]()
        for item in proposed where !found.contains(where:item.sameTask) {
            result.append(item)
            found.append(item)
        }
        return result
    }
}

struct Disk {
    let url: URL
    func read() throws -> [Item] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Item].self, from: Data(contentsOf: url))
    }
    func write(_ items: [Item]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: url, options: .atomic)
    }
}

enum Parser {
    static func number(_ s: String) -> Int? {
        if let i = Int(s) { return i }
        let digits = ["零":0,"〇":0,"一":1,"二":2,"两":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
        if s.contains("十") {
            let a = s.components(separatedBy:"十")
            guard a.count == 2, let x = a[0].isEmpty ? 1 : digits[a[0]], let y = a[1].isEmpty ? 0 : digits[a[1]] else { return nil }
            return x*10+y
        }
        if s.count == 2 && s.first == "零" { return digits[String(s.suffix(1))] }
        return digits[s]
    }

    static func parse(_ input: String, now: Date = Date(), cal: Calendar = .current, fallbackDay:Date?=nil) -> Item {
        if let range=input.range(of:pair,options:.regularExpression) {
            let hint=String(input[range]).replacingOccurrences(of:"﹑",with:"、")
            let action=clean(input.replacingCharacters(in:range,with:""))
            return Item(title:(action.isEmpty ? "事项待补充":action)+"（"+hint+"，日期待确认）")
        }
        var rest = datedText(input)
        func take(_ pattern: String) -> [String]? {
            let regex = try! NSRegularExpression(pattern: pattern)
            guard let m = regex.firstMatch(in: rest, range: NSRange(rest.startIndex...,in:rest)) else { return nil }
            let parts = (0..<m.numberOfRanges).map { i in Range(m.range(at:i),in:rest).map { String(rest[$0]) } ?? "" }
            rest.removeSubrange(Range(m.range,in:rest)!)
            return parts
        }
        let n = #"[0-9零〇一二两三四五六七八九十]{1,3}"#
        var result = Item()
        if let d = take("今天|明天|后天") {
            result.due = cal.date(byAdding:.day,value:["今天":0,"明天":1,"后天":2][d[0]]!, to:now)
        } else if let d = take(weekday) {
            let target=["一":0,"二":1,"三":2,"四":3,"五":4,"六":5,"日":6,"天":6][d[2]]!
            let today=(cal.component(.weekday,from:now)+5)%7
            let offset=target-today
            let extra=d[1]=="下" ? 7 : (d[1]=="" && offset<0 ? 7:0)
            result.due=cal.date(byAdding:.day,value:offset+extra,to:now)
        } else if let d = take(absolute) {
            let month = Int(d[2])!, day = Int(d[3])!
            let fixed=Int(d[1])
            let firstYear=fixed ?? cal.component(.year,from:now)
            for year in firstYear...(firstYear+4) {
                if let fixed, fixed != year { continue }
                if let date = cal.date(from:DateComponents(year:year,month:month,day:day)),
                   cal.component(.month,from:date)==month, cal.component(.day,from:date)==day, fixed != nil || date >= cal.startOfDay(for:now) {
                    result.due = date
                    break
                }
            }
            if result.due == nil { return Item(title:input) }
        }
        if result.due == nil, let day=take(#"(?<![0-9])([0-9]{1,2})[号日](?!楼|线|房|车|店|桌|码|机|门|航站)"#) {
            let n=Int(day[1])!
            guard (1...31).contains(n) else {return Item(title:input)}
            result.due=cal.nextDate(after:cal.startOfDay(for:now).addingTimeInterval(-1),matching:DateComponents(day:n),matchingPolicy:.strict)
        }
        if result.due==nil {result.due=fallbackDay}
        let muted=take("不要提醒我?|不用提醒我?|无需提醒我?|不提醒我?|关闭提醒") != nil
        let advance=take("提前 *"+"(半|" + n + ") *(分钟|小时|天)(?: *提醒我?)?")
        let exact=take("(?:按时|准时)提醒我?") != nil
        if !match(rest,"买一点|有一点|晚一点|早一点|一点点"), let t = take(#"(凌晨|早上|上午|中午|下午|傍晚|晚上)?\s*(?<![0-9])("# + n + #")(?:[:：]([0-9]{2})|[点时](半|一刻|三刻|"# + n + #")?分?)"#) {
            guard var h = number(t[2]), h < 24 else { return Item(title:input) }
            let s = t[3]+t[4]
            guard let m = ["":0,"半":30,"一刻":15,"三刻":45][s] ?? number(s), m < 60 else { return Item(title:input) }
            if ["下午","晚上","傍晚"].contains(t[1]) && h < 12 || t[1]=="中午" && h<6 { h += 12 }
            if ["凌晨","上午"].contains(t[1]) && h==12 { h=0 }
            guard var date = cal.date(bySettingHour:h, minute:m, second:0, of:result.due ?? now) else { return Item(title:input) }
            if result.due == nil && date <= now { date = cal.date(byAdding:.day,value:1,to:date)! }
            result.due = date
            result.timed = true
        } else if let d = result.due {
            result.due = cal.date(bySettingHour:9,minute:0,second:0,of:d)
        }
        guard result.due != nil else { return Item(title:input) }
        _ = take("提醒我")
        if !muted {
            if let a=advance {
                if a[1]=="半" && a[2]=="小时" { result.lead=30 }
                else if let v=number(a[1]) { result.lead=v*(["分钟":1,"小时":60,"天":1440][a[2]]!) }
                else {return Item(title:input)}
            } else if result.timed || exact { result.lead=0 }
            else { result.dual=true }
        }
        result.title=clean(rest)
        return result
    }

    static let absolute = #"(?<![0-9])(?:([0-9]{4})[年/-])?([0-9]{1,2})[月/-]([0-9]{1,2})(?:日|号|(?=\D|$))"#
    static let weekday = "(本|这|下)?(?:周|星期|礼拜)([一二三四五六日天])"
    static let dayPattern = "今天|明天|后天|" + weekday + "|" + dotted + "|" + absolute + "|[0-9]{1,2}[号日]"
    static let mark = #"^(?:[-*•·☐]|[（(][0-9一二三四五六七八九十]+[）)]|[0-9一二三四五六七八九十]+(?:[、)）]|[.．](?![0-9])))\s*"#
    static func clean(_ s:String)->String {
        s.trimmingCharacters(in:CharacterSet(charactersIn:"，,。；;、").union(.whitespacesAndNewlines))
    }
    static func match(_ s:String,_ pattern:String)->Bool {
        s.range(of:pattern,options:.regularExpression) != nil
    }
    static func isProject(_ s:String)->Bool {
        match(s,"项目|系统|计划|工程|版本|发布会|活动|产品|改造|方案|[:：]$|(?i:ERP|CRM|APP)")
    }
    static func batch(_ text:String, now:Date=Date())->[Item] {
        let normalized=protectPairs(text).replacingOccurrences(of:#"(?<=\s)(?=[0-9]+(?:[、)）]|[.](?![0-9])))"#,with:"\n",options:.regularExpression)
            .replacingOccurrences(of:#"(?m)^\s*"# + String(mark.dropFirst()),with:"",options:.regularExpression)
        var output=[Item]()
        var heading=""
        let lines=normalized.components(separatedBy:CharacterSet(charactersIn:"\n\r。")).map(clean)
        for (idx,line) in lines.enumerated() {
            var value=clean(line)
            if value.isEmpty {heading="";continue}
            // A semicolon after multiple milestones can introduce an unrelated task.
            let groups=value.components(separatedBy:CharacterSet(charactersIn:"；;")).map(clean)
            if groups.count>1,groups[0].components(separatedBy:CharacterSet(charactersIn:",，、")).filter({match($0,dayPattern)}).count>=2 {
                for group in groups {output += batch(group,now:now)}
                continue
            }
            if isProject(value), !match(value,dayPattern), !match(value,"[,，、;；:：]"),
               idx+2<lines.count, match(lines[idx+1],dayPattern), match(lines[idx+2],dayPattern) {
                heading=value; continue
            }
            if value.hasSuffix("：") || value.hasSuffix(":") { heading=String(value.dropLast()); continue }
            if let colon=value.range(of:#"(?<![0-9])[:：]"#,options:.regularExpression),
               match(String(value[colon.upperBound...]),dayPattern), !match(String(value[..<colon.lowerBound]),dayPattern) {
                let start=clean(String(value[..<colon.lowerBound]))
                if isProject(start) || match(String(value[colon.upperBound...]),"[,，、;；]") {
                    value.replaceSubrange(colon,with:",")
                    if !isProject(start) {value.insert("：",at:value.index(value.startIndex,offsetBy:start.count))}
                }
            }
            value=separateActions(value)
            var chunks=[String]()
            var prefix=""
            let pieces=value.replacingOccurrences(of:#"(?<=[0-9]),(?=[0-9]{3}(?:[^0-9]|$))"#,with:"\u{E000}",options:.regularExpression)
            for token in pieces.components(separatedBy:CharacterSet(charactersIn:",，、;；")) {
                let piece=token.replacingOccurrences(of:"\u{E000}",with:",")
                let p=clean(piece.replacingOccurrences(of:mark,with:"",options:.regularExpression))
                if p.isEmpty {continue}
                let parsed=parse(p,now:now)
                let onlyDate=parsed.title.isEmpty && parsed.due != nil
                let modifier=match(p,#"^(?:提前\s*[半零一二两三四五六七八九十0-9]+\s*(?:分钟|小时|天)(?:提醒我?)?|(?:不要|不用|无需|不|关闭|按时|准时)?提醒我?|备注.*|记得.*|地点.*|然后再.*)$"#)
                if !chunks.isEmpty && (modifier || (onlyDate && (!match(chunks.last!,dayPattern) || parsed.timed && !match(p,dayPattern)))) {
                    chunks[chunks.count-1] += (modifier ? "，" : " ") + p
                } else if onlyDate { prefix += p+" " }
                else { chunks.append(prefix+p); prefix="" }
            }
            if !prefix.isEmpty {chunks.append(clean(prefix))}
            let parsed=chunks.map {piece -> Item in
                let item=parse(piece,now:now)
                if item.timed,let selected=Review.noteDay {
                    return parse(piece,now:now,fallbackDay:selected)
                }
                return item
            }
            let scopedItems=scoped(parsed,heading:heading)
            if !heading.isEmpty && !scopedItems.allSatisfy({$0.title.hasPrefix(heading+" · ")}) {
                if !output.contains(where:{$0.title.hasPrefix(heading+" · ")}) && !scopedItems.contains(where:{$0.title.hasPrefix(heading+" · ")}) {output.append(Item(title:heading))}
                heading=""
            }
            if let last=scopedItems.last,let split=last.title.range(of:" · "),milestone(String(last.title[split.upperBound...])) {
                heading=String(last.title[..<split.lowerBound])
            }
            output += scopedItems
        }
        if !heading.isEmpty && !output.contains(where:{$0.title.hasPrefix(heading)}) {output.append(Item(title:heading))}
        return output
    }

    static func recovered(_ old:Item)->String {
        guard let d=old.due else {return old.title}
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.dateFormat=old.timed ? "yyyy年M月d日 HH:mm " : "yyyy年M月d日 "
        let stamp=f.string(from:d)
        var parts=old.title.components(separatedBy:CharacterSet(charactersIn:"，,；;\n"))
            .map(clean).filter{!$0.isEmpty}
        if parts.count>=3 && isProject(parts[0]) && !match(parts[1],dayPattern) {
            parts[1]=stamp+parts[1]
            return parts.joined(separator:"，")
        }
        return stamp+old.title
    }
}

extension Parser {
    // Only promote month.day tokens when neither neighbour suggests a price or a version.
    static let dotted = #"(?<![0-9.．])(?:([0-9]{4})[.．])?(0?[1-9]|1[0-2])[.．](0?[1-9]|[12][0-9]|3[01])(?![0-9.．])"#
    static let pair = #"(?<![0-9.])(?:[0-9]{4}[年.．/-])?(?:0?[1-9]|1[0-2])[月.．/-](?:0?[1-9]|[12][0-9]|3[01])[日号]?\s*[、﹑]\s*(?:0?[1-9]|[12][0-9]|3[01])[日号]?(?![0-9.．月])"#
    static func protectPairs(_ text:String)->String {
        let re=try! NSRegularExpression(pattern:pair)
        let str=NSMutableString(string:text)
        for m in re.matches(in:text,range:NSRange(location:0,length:str.length)).reversed() {
            str.replaceCharacters(in:m.range,with:str.substring(with:m.range).replacingOccurrences(of:"、",with:"﹑"))
        }
        return str as String
    }
    static func isCalendarToken(_ str:NSString,_ range:NSRange)->Bool {
        let left=str.substring(to:range.location).trimmingCharacters(in:.whitespaces)
        let right=str.substring(from:NSMaxRange(range)).trimmingCharacters(in:.whitespaces)
        return !(match(left,#"(?i)(?:v|ver|version|版本号?|编号|金额|价格|票价|报价|单价|预算|余额|合计|共计|支付|付款|花了|(?<!交)付|成本|税额|总额|价格为|费用为|折合|买入|卖出|开销|售价为|花费|报销|收费|收款|人民币|售价|费用|实付|总价|充值|转账|折扣|[￥¥$€£])\s*[:：=]?\s*$"#)
                || match(right,#"(?i)^(?:元|块|万|亿|美元|人民币|%|％|版|kg|公里|米|折|度|GB|MB|USD|CNY)"#))
    }
    // Collect date anchors before cutting. In “action date action date” the
    // boundary follows the first date. In “date action date action” it precedes the next.
    static func separateActions(_ value:String)->String {
        let source=value as NSString
        let regex=try! NSRegularExpression(pattern:dayPattern)
        let anchors=regex.matches(in:value,range:NSRange(location:0,length:source.length)).compactMap { m -> NSRange? in
            var range=m.range
            if match(source.substring(with:range),"[.．]") {
                guard isCalendarToken(source,range) else {return nil}
                let end=NSMaxRange(range)
                if end<source.length && [0x65E5,0x53F7].contains(Int(source.character(at:end))) {range.length+=1}
            }
            return range
        }
        guard anchors.count>1 else {return value}
        let breaks=CharacterSet(charactersIn:",，、﹑;；")
        let result=NSMutableString(string:value)
        var cuts=[Int]()
        var left=0
        for i in 1..<anchors.count {
            let previous=anchors[i-1], next=anchors[i]
            let end=NSMaxRange(previous)
            let gap=source.substring(with:NSRange(location:end,length:next.location-end))
            if gap.rangeOfCharacter(from:breaks) != nil {
                left=end
                continue
            }
            let action=clean(gap)
            guard !action.isEmpty,!match(action,#"^(?:至|到|截至|直到|一直到|起至|[-~～—–→]+)|[至到~～—–-]$"#),
                  match(action,#"[\p{L}]"#) else {continue}
            let start=source.substring(with:NSRange(location:left,length:previous.location-left))
            let before=clean(start.components(separatedBy:breaks).last ?? "")
            let tailEnd=i+1<anchors.count ? anchors[i+1].location:source.length
            let suffix=source.substring(with:NSRange(location:NSMaxRange(next),length:tailEnd-NSMaxRange(next)))
            let after=clean(suffix.components(separatedBy:breaks).first ?? "")
            let precedingAction=milestone(before) || joined(before) != nil
            let trailingDate=after.isEmpty || match(after,#"^(?:上午|下午|中午|晚上|[0-9]{1,2}[:：]|提前|不提醒|按时)"#)
            let isSuffix = !before.isEmpty && (precedingAction || !isProject(before)) &&
                (trailingDate || (precedingAction && milestone(action)) || (i+1<anchors.count && milestone(after)))
            if isSuffix {
                cuts.append(end)
                left=end
            } else if !after.isEmpty && !trailingDate {
                cuts.append(next.location)
                left=next.location
            }
        }
        for pos in cuts.reversed() {result.insert(",",at:pos)}
        return result as String
    }

    static func datedText(_ text:String)->String {
        guard text.contains(".") || text.contains("．") else {return text}
        let re=try! NSRegularExpression(pattern:dotted)
        let str=text as NSString
        for m in re.matches(in:text,range:NSRange(location:0,length:str.length)) {
            guard isCalendarToken(str,m.range) else {continue}
            func group(_ i:Int)->String {m.range(at:i).location==NSNotFound ? "":str.substring(with:m.range(at:i))}
            let y=group(1)
            let right=str.substring(from:NSMaxRange(m.range))
            let suffix=right.hasPrefix("日") || right.hasPrefix("号") ? "":"日"
            return str.replacingCharacters(in:m.range,with:(y.isEmpty ? "":y+"年")+group(2)+"月"+group(3)+suffix)
        }
        return text
    }
    static let actionPattern = #"(?i:UAT|SIT|测试|联调|验收|上线|投产|交付|初稿|定稿|终稿|发布|部署|排期|评审|对接|启动|需求确认|需求评审|开发|提测|试运行|灰度|布展|撤展|彩排|复盘|切换|培训|签约|开工|完工|里程碑|设计|开发完成|收尾|结项|试点|打样|送审)"#
    static func milestone(_ title:String)->Bool {
        match(title,"^(?:先|再|完成|进行|开始|正式|提交|交|出|做|安排|准备|最终|第一轮|第二轮|系统|全量|线上|线下|内部|客户|产品|技术|方案|需求|第一版|第二版|启动|通过|准备好|进行一次|第[一二三]次|\\s)*"+actionPattern)
    }
    static func joined(_ title:String)->(String,String)? {
        let p = #"^(.*(?:系统|项目|工程|方案|计划|书展|展会|活动|产品|改造|(?i:ERP|CRM|APP)))\s*[·:：—-]?\s*(.+)$"#
        guard let m=(try! NSRegularExpression(pattern:p)).firstMatch(in:title,range:NSRange(title.startIndex...,in:title)) else {return nil}
        let group=(title as NSString).substring(with:m.range(at:1))
        let tail=(title as NSString).substring(with:m.range(at:2))
        guard milestone(tail) else {return nil}
        return (group,tail)
    }
    static func scoped(_ items:[Item],heading:String)->[Item] {
        var result=[Item]()
        var project=heading
        for (index,source) in items.enumerated() {
            var item=source
            let title=source.title.trimmingCharacters(in:CharacterSet(charactersIn:"：: "))
            if !project.isEmpty && title.hasPrefix(project) && title != project {
                let suffix=String(title.dropFirst(project.count)).trimmingCharacters(in:CharacterSet(charactersIn:" ·:：—-"))
                if milestone(suffix) {item.title=project+" · "+suffix}
            } else if let (p,step)=joined(title) {
                project=p
                item.title=p+" · "+step
            } else if source.due != nil && isProject(title) && index+1<items.count && milestone(items[index+1].title) {
                project=title
                item.title=title+" · 事项待补充"
            } else if source.due==nil && !title.isEmpty && index+1<items.count &&
                        (isProject(title) || source.title.hasSuffix("：") || match(title,"书展|展会")) &&
                        (milestone(items[index+1].title) || joined(items[index+1].title)?.0==title) {
                project=title
                continue
            } else if !project.isEmpty && (milestone(title) || title.hasPrefix(project)) {
                if !title.hasPrefix(project) {item.title=project+" · "+title}
            } else if title.isEmpty {
                item.title=project.isEmpty ? "事项待补充":project+" · 事项待补充"
            } else {
                project=""
            }
            result.append(item)
        }
        return result
    }
}
