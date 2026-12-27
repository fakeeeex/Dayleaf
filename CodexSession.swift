import Foundation

// Local stdio only. The CLI handles authentication. No token or auth file is opened by Dayleaf.
final class CodexSession {
    let process=Process()
    let input=Pipe(), output=Pipe()
    let folder=FileManager.default.temporaryDirectory.appending(path:"Dayleaf-"+UUID().uuidString)
    let clock=ContinuousClock()
    var pending=Data()
    let deadline=ContinuousClock.now + .seconds(90)
    let unavailable=AIError("Codex 不可用，请更新官方 CLI，并确认已用 ChatGPT 登录。")
    let isolation=AIError("Codex 没有确认工具隔离，未发送输入。请更新官方 CLI。")

    func send(_ method:String,_ id:Int?,_ params:Object)throws {
        var object:Object=["method":method,"params":params]
        if let id {object["id"]=id}
        var data=try JSONSerialization.data(withJSONObject:object)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf:data)
    }
    func next()async throws->Object {
        while true {
            try Task.checkCancellation()
            guard clock.now<deadline else {throw AIError.timeout}
            if let index=pending.firstIndex(of:10) {
                let line=pending.prefix(upTo:index)
                pending.removeSubrange(...index)
                guard let o=try JSONSerialization.jsonObject(with:line) as? Object else {throw unavailable}
                if o["method"] != nil && o["id"] != nil {throw isolation}
                return o
            }
            var bytes=[UInt8](repeating:0,count:16384)
            let n=read(output.fileHandleForReading.fileDescriptor,&bytes,bytes.count)
            if n>0 {
                pending.append(contentsOf:bytes.prefix(n))
                if pending.count>2000000 {throw AIError.bad}
            } else if n<0 && (errno==EAGAIN || errno==EINTR) {
                try await Task.sleep(for:.milliseconds(30))
            } else {throw unavailable}
        }
    }
    func errorFor(_ msg:Object)->AIError {
        let value=String(describing:msg).lowercased()
        if value.contains("isolated") {return isolation}
        if value.contains("usage_limit") || value.contains("rate limit") || value.contains("quota") {return AIError("已达到用量限制，请稍后重试。")}
        if value.contains("model") {return AIError("当前登录不支持所选模型，请切换默认模型再试。")}
        if value.contains("auth") || value.contains("login") {return unavailable}
        return AIError("Codex 请求失败，请检查网络、模型权限和登录状态。")
    }
    func reply(_ id:Int)async throws->Object {
        while true {
            let obj=try await next()
            if obj["id"] as? Int==id {
                if let error=obj["error"] as? Object {throw errorFor(error)}
                guard let result=obj["result"] as? Object else {throw unavailable}
                return result
            }
        }
    }
    func connect<T>(_ action:()async throws->T)async throws->T {
        let home=FileManager.default.homeDirectoryForCurrentUser
        let binary=home.appending(path:".local/bin/codex")
        guard FileManager.default.isExecutableFile(atPath:binary.path) else {throw unavailable}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning {process.terminate()}
            try? FileManager.default.removeItem(at:folder)
        }
        process.currentDirectoryURL=folder
        process.executableURL=binary
        process.environment=["HOME":home.path,"PATH":"/usr/bin:/bin:/usr/sbin:/sbin","TMPDIR":folder.path]
        process.arguments=["app-server","--stdio","--forced-login-method","chatgpt","--disable","plugins","--disable","apps","--disable","hooks","--disable","memories","--disable","shell_tool","-c","web_search=\"disabled\"","-c","skills.include_instructions=false","-c","project_doc_max_bytes=0","-c","mcp_servers={}"]
        process.standardInput=input
        process.standardOutput=output
        process.standardError=FileHandle.nullDevice
        try process.run()
        let fd=output.fileHandleForReading.fileDescriptor
        guard fcntl(fd,F_SETFL,O_NONBLOCK)==0 else {throw unavailable}
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        try send("initialize",1,["clientInfo":["name":"dayleaf","version":"2.1"],"capabilities":["experimentalApi":true]])
        _=try await reply(1)
        try send("initialized",nil,[:])
        try send("account/read",2,["refreshToken":false])
        let login=try await reply(2)
        guard (login["account"] as? Object)?["type"] as? String=="chatgpt" else {throw unavailable}
        return try await action()
    }
    func models()async throws->[ModelOption] {
        try await connect {
            var params:Object=["modelProvider":"openai","limit":100,"includeHidden":false]
            var rows=[Object]()
            for id in 3...12 {
                try send("model/list",id,params)
                let response=try await reply(id)
                rows += response["data"] as? [Object] ?? []
                guard let cursor=response["nextCursor"] as? String else {break}
                params["cursor"]=cursor
            }
            return try Catalog.parse(rows,codex:true)
        }
    }
    func extract(_ model:String,_ rules:String,_ text:String,_ draft:[Item])async throws->Extraction {
        try await connect {try await turn(model,rules,text,draft)}
    }
    func turn(_ model:String,_ rules:String,_ text:String,_ draft:[Item])async throws->Extraction {
        var options:Object=["ephemeral":true,"modelProvider":"openai","isolatedDynamicTools":true,"dynamicTools":[],"environments":[],"sandbox":"read-only","approvalPolicy":"never","cwd":folder.path,"baseInstructions":"Only extract structured data. No tools or actions.","developerInstructions":rules,"allowProviderModelFallback":false]
        if !model.isEmpty {options["model"]=model}
        try send("thread/start",3,options)
        let result=try await reply(3)
        guard result["isolatedDynamicTools"] as? Bool==true,result["modelProvider"] as? String=="openai",
              result["approvalPolicy"] as? String=="never",(result["instructionSources"] as? [Any])?.isEmpty==true,
              let t=result["thread"] as? Object,t["ephemeral"] as? Bool==true,let thread=t["id"] as? String,
              let actual=result["model"] as? String,AIChoice.valid(actual) else {throw isolation}
        guard model.isEmpty || model==actual else {throw AIError("Codex 返回了其他模型，未发送输入。")}
        try Task.checkCancellation()
        try send("turn/start",4,["threadId":thread,"input":[["type":"text","text":text,"text_elements":[]] as Object],"environments":[],"outputSchema":Extractor.schema])
        _=try await reply(4)
        var answer=""
        while true {
            let event=try await next()
            guard let params=event["params"] as? Object,params["threadId"] as? String==thread else {continue}
            switch event["method"] as? String {
            case "item/completed":
                if let item=params["item"] as? Object,item["type"] as? String=="agentMessage",let content=item["text"] as? String {answer=content}
            case "turn/completed":
                guard let turn=params["turn"] as? Object,turn["status"] as? String=="completed" else {throw errorFor(params)}
                return Extraction(items:try Extractor.decode(answer,draft:draft),model:actual)
            case "model/rerouted":throw AIError("模型已被切换，未采用结果。")
            case "error":if params["willRetry"] as? Bool != true {throw errorFor(params)}
            default:continue
            }
        }
    }
}
