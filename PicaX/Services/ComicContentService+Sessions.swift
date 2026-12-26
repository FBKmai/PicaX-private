import Foundation

extension ComicPlatform {
    nonisolated var reloginPrompt: String {
        "\(title) 登录已过期，请重新登录。"
    }
}

extension ComicContentService {
    // A proxy challenge, 403, rate limit, decode error or timeout is not an expired login.
    nonisolated static func isSessionRejection(_ error: Error) -> Bool {
        switch error {
        case ComicContentError.loginRequired, ComicContentError.server("HTTP 401"): true
        default: false
        }
    }

    /// Only accounts issued by PlatformAccountService may renew and write back.
    /// Raw sign-in/profile requests and pre-save automatic actions never recurse.
    @MainActor
    func withAuthenticatedSession<T>(
        _ account: PlatformAccount, operation: @MainActor (PlatformAccount) async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let active = try account.session?.current(account.platform) ?? account
        do {
            let result = try await operation(active)
            _ = try active.session?.current(active.platform)
            return result
        } catch where Self.isSessionRejection(error) {
            try Task.checkCancellation()
            guard let session = active.session else {
                throw ComicContentError.loginRequired(active.platform.reloginPrompt)
            }
            let refreshed = try await session.recover(active) { try await self.renewSession(active) }
            try Task.checkCancellation()
            let latest = try session.current(refreshed.platform)
            do {
                let result = try await operation(latest)
                _ = try session.current(latest.platform)
                return result
            } catch where Self.isSessionRejection(error) {
                try Task.checkCancellation()
                session.reject(latest)
                throw ComicContentError.loginRequired(latest.platform.reloginPrompt)
            }
        }
    }

    func checkSession(_ account: PlatformAccount) async throws {
        switch account.platform {
        case .picacg:
            _ = try await loadPicacgProfile(account: account)
        case .jmComic:
            _ = try await loadJmComicFavoriteFolders(account: account)
        case .nhentai:
            _ = try await nhentaiFavoritesJSON(account: account, page: 1)
        case .eHentai, .htManga:
            let base = account.platform == .eHentai ? ehentaiBaseURL : htMangaBaseURL
            let path = account.platform == .eHentai ? "favorites.php" : "users-users_fav-page-1-c-0.html"
            guard let url = URL(string: "\(base)/\(path)") else { throw ComicContentError.invalidURL("favorites") }
            _ = try await authenticatedWebPage(url: url, account: account, referer: base)
        case .hitomi, .local:
            break
        }
    }

    func renewSession(_ account: PlatformAccount) async throws -> PlatformAccount {
        let rejected = ComicContentError.loginRequired(account.platform.reloginPrompt)
        switch account.platform {
        case .nhentai:
            return try await refreshNhentaiSession(account: account)
        case .picacg:
            guard let password = account.recoveryPassword else { throw rejected }
            var updated = account
            updated.credential.token = try await picacgLoginToken(email: account.username, password: password)
            updated.loggedInAt = Date()
            return updated
        case .jmComic, .htManga:
            // Never send a saved password to a newly configured mirror.
            let legacyBase = account.platform == .jmComic ? JmAPIEndpoint.fallbackBaseURLs.first
                : PlatformFeatureSettings.defaultFrontendBaseURL(for: .htManga)
            guard let password = account.recoveryPassword,
                  let base = account.credential.baseURL ?? legacyBase,
                  URL(string: base)?.scheme == "https" else { throw rejected }
            if account.platform == .jmComic {
                guard PlatformFeatureSettings.jmAutoLogin(), jmBaseURLs.contains(base) else { throw rejected }
            } else if base != htMangaBaseURL {
                throw rejected
            }
            return try await signIn(platform: account.platform, username: account.username,
                                    password: password, restoringBaseURL: base)
        case .eHentai, .hitomi, .local:
            throw rejected
        }
    }
}

extension String {
    nonisolated var loginFormValue: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }
}

extension ComicContentService {
    func authenticatedWebPage(url: URL, account: PlatformAccount, referer: String, form: String? = nil) async throws -> String {
        guard url.scheme == "https", url.host != nil else {
            throw ComicContentError.invalidURL("登录仅支持 HTTPS")
        }
        return try await withAuthenticatedSession(account) { current in
            let platform = current.platform
            let rejected = ComicContentError.loginRequired(platform.reloginPrompt)
            var headers: [String: String]
            switch platform {
            case .eHentai:
                // The site shares its forum credentials across its two gallery domains.
                guard Self.galleryDomain(url) != nil else {
                    throw ComicContentError.unsupported("请使用 E-Hentai 或 ExHentai 官方域名登录。")
                }
                headers = try ehentaiAccountHeaders(account: current, referer: url.absoluteString)
                headers["Referer"] = referer
            case .htManga:
                guard let cookies = current.credential.cookieStorage().cookies(for: url), !cookies.isEmpty else { throw rejected }
                headers = webHeaders(referer: referer, userAgent: current.credential.userAgent)
                headers.merge(HTTPCookie.requestHeaderFields(with: cookies)) { _, new in new }
            default:
                throw ComicContentError.unsupported("不支持此网页登录方式。")
            }
            if form != nil { headers["Content-Type"] = "application/x-www-form-urlencoded" }
            let received = HTTPCookieStorage.makeEphemeral()
            let data = try await requestData(url: url, method: form == nil ? "GET" : "POST", headers: headers,
                                             body: form.map { Data($0.utf8) }, cookies: received)
            var html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            if platform == .htManga, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                html = json["html"] as? String ?? ""
            }
            if form == nil, html.isEmpty { throw ComicContentError.invalidResponse("平台没有返回账号页面。") }
            switch platform {
            case .eHentai where html.localizedCaseInsensitiveContains("You are not currently logged in"):
                throw rejected
            case .htManga where (html.contains("login_name") && html.contains("login_pass")) ||
                html.contains("需要登录") || html.contains("需要登錄") || html.contains("请先登录") ||
                html.contains("請先登錄") || html.contains("請先登入"):
                throw rejected
            default:
                break
            }
            try current.session?.updateCookies(received, for: current)
            return html
        }
    }
}
