import SwiftUI
import UserNotifications

@MainActor final class Models:ObservableObject {
    @Published var reminders:ReminderDefaults {didSet {reminders.save(defaults)}}
    @Published var choice:AIChoice
    let defaults:UserDefaults
    init(suite:UserDefaults?=nil) {
        #if PREVIEW
        defaults=suite ?? UserDefaults(suiteName:UUID().uuidString)!
        #else
        defaults = suite ?? .standard
        #endif
        reminders=ReminderDefaults(defaults)
        let p=Provider(rawValue:defaults.string(forKey:"provider") ?? "") ?? .local
        let base=p == .custom ? defaults.string(forKey:"customBase") ?? "":""
        if p == .deep || (p == .custom && Endpoint(base) != nil) {
            choice=AIChoice(provider:p,model:Self.saved(p,defaults,base),address:base)
        } else {choice=AIChoice(provider:.local,model:"")}
    }
    var address:String {
        if choice.provider == .deep {return Endpoint.deep.base}
        if let base=defaults.string(forKey:"customBase"),let endpoint=Endpoint(base) {return endpoint.base}
        return defaults.string(forKey:"model."+Provider.deep.rawValue) == nil ? "":Endpoint.deep.base
    }
    func configuration(_ address:String,_ model:String?=nil)->AIChoice {
        let base=Endpoint(address)?.base ?? ""
        // Keep the old Keychain namespace only for the exact original endpoint.
        let legacy=base==Endpoint.deep.base && (choice.provider == .deep ||
            (defaults.string(forKey:"model."+Provider.deep.rawValue) != nil &&
             defaults.string(forKey:"model."+Endpoint.deep.slot) == nil))
        let p:Provider=legacy ? .deep:.custom
        return AIChoice(provider:p,model:model ?? Self.saved(p,defaults,base),address:legacy ? "":base)
    }
    func disable() {
        if choice.provider == .deep {
            defaults.set(choice.model,forKey:"model."+Provider.deep.rawValue)
            defaults.set(Endpoint.deep.base,forKey:"customBase")
        }
        save(AIChoice(provider:.local,model:""))
    }
    static func saved(_ p:Provider,_ defaults:UserDefaults,_ base:String="")->String {
        if p == .custom {return Endpoint(base).flatMap{defaults.string(forKey:"model."+$0.slot)} ?? ""}
        return defaults.string(forKey:"model."+p.rawValue) ?? (p == .deep ? "deepseek-flash":"")
    }
    func save(_ c:AIChoice) {
        defaults.set(c.provider.rawValue,forKey:"provider")
        if c.provider == .custom,let e=c.endpoint {
            defaults.set(e.base,forKey:"customBase")
            defaults.set(c.model,forKey:"model."+e.slot)
        } else {defaults.set(c.model,forKey:"model."+c.provider.rawValue)}
        choice=c
    }
}
struct ModelSettings:View {
    @EnvironmentObject var models:Models
    @State var model=""
    @State var secret=""
    @State var message=""
    @State var confirm=false
    @State var manual=false
    @State var changing=false
    @State var stored:Bool?
    @State var replacingKey=false
    var id:String {model.trimmingCharacters(in:.whitespacesAndNewlines)}
    var modelTitle:String {id.isEmpty ? "默认模型":id}
    @State var address=""
    var choice:AIChoice {models.configuration(address,id)}
    var enabled:Bool {models.choice.provider != .local}
    var needsKey:Bool {choice.slot == nil || (stored==false && secret.isEmpty)}
    func changeAddress(_ value:String) {
        secret="";changing=false;message="";fetched=[];manual=false
        address=value
        let target=models.configuration(value)
        if let slot=target.slot {stored=Vault.exists(slot)} else {stored=false}
        model=target.model
    }
    @State var fetched=[ModelOption]()
    func fetch() {
        let c=choice,typed=secret.trimmingCharacters(in:.whitespacesAndNewlines)
        message="正在获取模型列表…"
        test=Task {
            do {
                let rows=try await Catalog.fetch(c,typed:typed)
                if !Task.isCancelled {
                    fetched=rows;manual=false
                    if id.isEmpty {model=rows.first?.id ?? ""}
                    message="已获取 \(rows.count) 个模型。"
                }
            } catch {if !Task.isCancelled {message=(error as? AIError)?.message ?? "无法获取模型列表，请检查网络或手动填写。"}}
            test=nil
        }
    }
    @State var test:Task<Void,Never>?
    func save(confirmed:Bool=false) {
        guard !needsKey else {return}
        if !secret.isEmpty && stored != false && !confirmed {
            replacingKey=true
            return
        }
        guard AIChoice.valid(id) else {message="请填写模型标识，密钥只填在 API Key 栏。";return}
        do {
            if let slot=choice.slot,!secret.isEmpty { try Vault.save(secret,slot);secret="";fetched=[];stored=true;changing=false }
            models.save(choice)
            message="已保存";manual=false
        } catch {message=error.localizedDescription}
    }
    func check() {
        let c=models.choice
        guard c==choice,secret.isEmpty else {message="请先保存设置，再测试。";return}
        message="正在测试…"
        test=Task {
            do {
                let result=try await Extractor.run(c,Extractor.sample)
                if !Task.isCancelled { message="连接成功，示例拆出 \(result.items.count) 条" }
            } catch {if !Task.isCancelled {message=(error as? AIError)?.message ?? "请求失败，请检查登录和网络。"}}
            test=nil
        }
    }
    var keyRow:some View {
        HStack(spacing:10) {
            Text("密钥").frame(width:42,alignment:.leading)
            if stored==false || changing {
                SecureField(changing ? "输入新密钥":"输入 API 密钥",text:$secret)
                    .textFieldStyle(.roundedBorder)
                if changing {Button("取消"){secret="";changing=false;message=""}}
            } else {
                if stored==true {
                    Label("已保存",systemImage:"checkmark.circle.fill").foregroundStyle(pine)
                } else {
                    Text("暂时无法确认").foregroundStyle(.secondary)
                }
                Spacer()
                Button("更换"){changing=true;message=""}
                Button("清除",role:.destructive){confirm=true}.help("清除已保存的密钥")
            }
        }
    }
    var modelRow:some View {
        HStack(spacing:10) {
            Text("模型").frame(width:42,alignment:.leading)
            if manual || fetched.isEmpty {
                TextField("模型标识",text:$model).textFieldStyle(.roundedBorder)
                if manual {Button("返回列表"){manual=false}}
            } else {
                Menu {
                    ForEach(fetched){option in Button(option.label){model=option.id;message=""}}
                } label:{
                    Text(modelTitle).lineLimit(1).truncationMode(.middle)
                }.help(modelTitle)
            }
            if !manual {
                if !fetched.isEmpty {Button("手填"){manual=true;message=""}}
                Button {fetch()} label:{Label("刷新",systemImage:"arrow.clockwise").labelStyle(.titleAndIcon)}
                    .fixedSize().help("获取可用模型列表").disabled(needsKey)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(alignment:.leading,spacing:16) {
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:10) {
                        Text("地址").frame(width:42,alignment:.leading)
                        TextField("https://api.example.com/v1",text:Binding(get:{address},set:changeAddress))
                            .textFieldStyle(.roundedBorder).disableAutocorrection(true)
                    }
                    Text(!address.isEmpty && choice.endpoint == nil ? "请用 HTTPS，地址不能包含密码、查询参数或片段。" : "兼容 OpenAI，可填基础地址或完整的 /chat/completions 地址。")
                        .font(.caption).foregroundStyle(.secondary).padding(.leading,52).fixedSize(horizontal:false,vertical:true)
                }
                keyRow.disabled(choice.slot == nil).id(choice.slot)
                modelRow.disabled(choice.slot == nil)
                Text(enabled ? "点击「发送」会将本次输入和草稿发给接口复核，可能产生费用。" : "当前仅在本机拆分待办。启用后，发送时会提交本次输入和草稿，可能产生费用。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.disabled(test != nil)
            if !message.isEmpty {
                HStack {
                    if test != nil {ProgressView().controlSize(.small)}
                    Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            Divider()
            HStack {
                if enabled {
                    Button("测试连接"){check()}.disabled(test != nil || needsKey).help("发送虚构示例，可能产生费用")
                    Button("停用接口"){models.disable();message="已停用，待办仅在本机处理。"}.disabled(test != nil)
                }
                Spacer()
                if test != nil {Button("停止"){test?.cancel();message="已取消"}}
                Button(enabled ? "保存":"保存并启用"){save()}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(test != nil || needsKey || (changing && secret.isEmpty))
            }
        }.fixedSize(horizontal:false,vertical:true).tint(pine)
        .onAppear{changeAddress(models.address)}
        .onDisappear{test?.cancel();secret=""}
        .alert("清除已保存的密钥？",isPresented:$confirm) {
            Button("取消",role:.cancel){}
            Button("清除",role:.destructive){
                do {guard let slot=choice.slot else {return};try Vault.clear(slot);if slot==models.choice.slot {models.disable()};secret="";fetched=[];stored=false;changing=false;message="已清除密钥。"}
                catch{message=error.localizedDescription}
            }
        }
        .alert("用新密钥替换已保存的密钥？",isPresented:$replacingKey) {
            Button("取消",role:.cancel){}
            Button("替换"){save(confirmed:true)}
        }
    }
}

struct Preferences:View {
    @EnvironmentObject var models:Models
    @State var api=false
    @State private var mounted=false
    @State private var status="正在检查"
    @State private var first=false
    func refreshStatus() async {
        #if PREVIEW
        status="尚未请求";first=true
        #else
        let auth=await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        first=auth == .notDetermined
        switch auth {
        case .notDetermined: status="尚未请求"
        case .denied: status="已关闭"
        case .authorized: status="已允许"
        case .provisional: status="静默通知"
        default: status="请检查系统设置"
        }
        #endif
    }
    var clock:Binding<Date> {
        Binding(get:{models.reminders.time(Calendar.current.date(from:DateComponents(year:2024,month:1,day:15))!)},set:{date in
            let cal=Calendar.current
            models.reminders.minute=cal.component(.hour,from:date)*60+cal.component(.minute,from:date)
        })
    }
    var body:some View {
        VStack(spacing:22) {
            Picker("设置",selection:$api) {
                Text("提醒").tag(false)
                Text("AI 接口").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width:230)
            ZStack(alignment:.top) {
                if mounted || api {
                    ModelSettings().opacity(api ? 1:0).disabled(!api).allowsHitTesting(api).accessibilityHidden(!api)
                }
                if !api {
                    VStack(alignment:.leading,spacing:16) {
                        HStack {
                            Text("默认提醒时间")
                            Spacer()
                            DatePicker("默认提醒时间",selection:clock,displayedComponents:.hourAndMinute)
                                .labelsHidden().datePickerStyle(.field).fixedSize()
                        }
                        HStack {
                            Text("前一天同一时间也提醒")
                            Spacer()
                            Toggle("前一天同一时间也提醒",isOn:$models.reminders.previous)
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                        Text("仅影响新建且未指定时间的日期提醒。已有提醒保持不变。")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        HStack {
                            Text("系统通知")
                            Text(status).foregroundStyle(.secondary)
                            Spacer()
                            Button("打开通知设置") {
                                #if !PREVIEW
                                NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                                #endif
                            }
                        }
                        if first {
                            Text("首次保存带有未来提醒的待办时，请在系统弹窗中允许通知。")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }.task {await refreshStatus()}
                }
            }.frame(minHeight:188,alignment:.top)
        }.padding(24).frame(width:494).fixedSize(horizontal:false,vertical:true).tint(pine)
        .onChange(of:api){_,active in if active {mounted=true}}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in
            if !api {Task{await refreshStatus()}}
        }
        .onDisappear {api=false;mounted=false}
    }
}
