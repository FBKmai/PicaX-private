import Foundation

// Registration always starts on a first-party site, never on a user-configured mirror.
extension ComicPlatform {
    var registrationURL: URL? {
        switch self {
        case .picacg: URL(string: "https://www.picacomic.com/")
        case .jmComic: URL(string: PlatformFeatureSettings.defaultFrontendBaseURL(for: .jmComic))
        case .nhentai: URL(string: "https://nhentai.net/register")
        case .eHentai: loginWebsite.flatMap(URL.init(string:))
        case .htManga: URL(string: "https://www.wnacg.com/users-reg.html")
        case .hitomi, .local: nil
        }
    }

    var registrationHint: String {
        switch self {
        case .picacg: "从哔咔官网进入官方客户端，在登录页选择注册。完成后回到这里输入新账号和密码登录。"
        case .jmComic: "在官网打开会员登录，查找「註冊」。注册完成后回到这里输入新账号和密码登录。"
        case .nhentai, .htManga: "请自行注册并完成网站验证。若未自动登录，点「去登录」；登录后点「完成」保存会话。"
        case .eHentai: "在论坛选择 Register 注册。论坛账号可用于图库，登录后点「完成」保存会话。"
        case .hitomi: "此来源仅保存浏览状态，无需注册。"
        case .local: "本地导入无需注册。"
        }
    }

    var registrationLoginURL: URL? {
        switch self {
        case .nhentai: URL(string: "https://nhentai.net/login?next=/")
        case .eHentai: loginWebsite.flatMap(URL.init(string:))
        case .htManga: URL(string: "https://www.wnacg.com/users-login.html")
        default: nil
        }
    }

    func allowsRegistrationNavigation(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        switch self {
        case .nhentai: return host == "nhentai.net"
        case .eHentai: return ["forums.e-hentai.org", "e-hentai.org", "exhentai.org"].contains(host)
        case .htManga: return ["www.wnacg.com", "wnacg.com"].contains(host)
        default: return false
        }
    }

    // A candidate only: the service still has to verify the session before Keychain storage.
    func hasWebSessionCandidate(_ cookies: [StoredHTTPCookie]) -> Bool {
        let usable = cookies.filter(\.isUsable)
        switch self {
        case .nhentai:
            return usable.contains { $0.name == "access_token" || $0.name == "sessionid" }
        case .eHentai:
            return usable.contains { $0.name == "ipb_member_id" && (Int($0.value) ?? 0) > 0 }
                && usable.contains { $0.name == "ipb_pass_hash" }
        case .htManga, .hitomi:
            return !usable.isEmpty
        default:
            return false
        }
    }
}
