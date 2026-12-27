import Foundation
import CryptoKit

/// A service is identified by its complete normalized base, not just its host.
struct Endpoint:Equatable {
    let base:String
    var chat:URL { URL(string:base+"/chat/completions")! }
    var models:URL { URL(string:base+"/models")! }
    // Keep Keychain services scoped to the bundle that owns the preferences.
    static let namespace=Bundle.main.bundleIdentifier ?? "io.github.fakeeeex.dayleaf"
    var slot:String { Self.namespace+".custom."+SHA256.hash(data:Data(base.utf8)).map{String(format:"%02x",$0)}.joined() }
    static let deep=Endpoint("https://api.deepseek.com")!
    static let legacySlot=namespace+".deepseek"
    init?(_ value:String) {
        let raw=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.utf8.count<=1024,raw.utf8.allSatisfy({(33...126).contains($0)}),
              !raw.contains("%"),!raw.contains("\\"),!raw.contains("?"),!raw.contains("#"),
              var c=URLComponents(string:raw),let scheme=c.scheme?.lowercased(),
              let host=c.host?.lowercased(),!host.isEmpty,c.user==nil,c.password==nil,
              c.query==nil,c.fragment==nil,let url=c.url,
              url.host?.lowercased()==host.trimmingCharacters(in:CharacterSet(charactersIn:"[]")),
              (1...65535).contains(c.port ?? 1),
              let separator=raw.range(of:"://"),
              !raw[separator.upperBound...].prefix(while:{$0 != "/"}).hasSuffix(":") else {return nil}
        let local=["localhost","[::1]","::1","127.0.0.1"].contains(host)
        guard scheme=="https" || (scheme=="http" && local) else {return nil}
        var path=c.path
        guard !path.contains("//"),!path.split(separator:"/").contains(where:{$0=="." || $0==".."}),
              path.range(of:#"^[A-Za-z0-9_./~:@+-]*$"#,options:.regularExpression) != nil else {return nil}
        while path.hasSuffix("/") {path.removeLast()}
        let suffix="/chat/completions"
        if path.hasSuffix(suffix) {path.removeLast(suffix.count)}
        guard !path.hasSuffix(suffix) else {return nil}
        c.scheme=scheme;c.host=host;c.path=path
        if (scheme=="https" && c.port==443) || (scheme=="http" && c.port==80) {c.port=nil}
        guard let base=c.string,URL(string:base+suffix) != nil,URL(string:base+"/models") != nil else {return nil}
        self.base=base
    }
}
