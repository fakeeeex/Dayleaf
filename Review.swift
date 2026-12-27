import Foundation

struct Review {
    var items:[Item]
    var excluded=Set<UUID>()
    var fallback=false
    func applying(_ policy:ReminderDefaults)->Review {
        var value=self
        value.items=items.map(policy.apply)
        return value
    }
    func selected(_ existing:[Item],replacing:UUID?)->[Item] {
        Item.unique(items.filter{!excluded.contains($0.id)},existing:existing,replacing:replacing)
    }
}

extension Review {
    @TaskLocal static var noteDay:Date?
    static func forNote(_ choice:AIChoice,_ text:String,day:Date,now:Date=Date(),submit:Submit=Extractor.submit) async ->Review {
        await $noteDay.withValue(day) {
            await make(choice,text,now:now,submit:submit)
        }
    }
    typealias Submit = (AIChoice,String,[Item],Date) async throws -> Extraction

    static func make(_ choice:AIChoice,_ original:String,now:Date=Date(),submit:Submit=Extractor.submit) async ->Review {
        let draft=Parser.batch(original,now:now).map { item -> Item in
            guard let day=noteDay,item.due==nil,!item.title.contains("日期待确认") else {return item}
            var parsed=Parser.parse(item.title,now:now,fallbackDay:day)
            if parsed.title.isEmpty {parsed.title=item.title}
            return parsed
        }
        let backup=draft.isEmpty ? [Item(title:original.trimmingCharacters(in:.whitespacesAndNewlines))]:draft
        guard choice.provider != .local,!Task.isCancelled else {return Review(items:backup)}
        do {
            let result=try await submit(choice,original,draft,now)
            guard !result.items.isEmpty else {throw AIError.bad}
            return Review(items:result.items)
        } catch {
            return Review(items:backup,fallback:true)
        }
    }
}
