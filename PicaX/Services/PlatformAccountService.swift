import Combine
import Foundation

@MainActor
final class PlatformAccountService: ObservableObject {
    struct Store {
        var load: () -> [ComicPlatform: PlatformAccount]
        var save: (PlatformAccount) throws -> Void
        var delete: (ComicPlatform) throws -> Void
    }

    private let store: Store
    @Published private(set) var accounts: [ComicPlatform: PlatformAccount] = [:]
    @Published private var needsLogin = Set<ComicPlatform>()
    @Published private(set) var isJmAutoLoginRunning = false
    @Published private(set) var lastJmAutoLoginAt: Date?
    @Published private(set) var lastJmAutoLoginError: String?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(store: Store(
            load: { PicaXSQLiteStore.loadPlatformAccounts(defaults: defaults) },
            save: PicaXSQLiteStore.upsertPlatformAccountOrThrow,
            delete: PicaXSQLiteStore.deletePlatformAccountOrThrow
        ))
    }

    init(store: Store) {
        self.store = store
        reloadFromDefaults()
    }

    var loggedInAccounts: [PlatformAccount] {
        ComicPlatform.onlinePlatforms.compactMap { accounts[$0] }
    }

    func account(for platform: ComicPlatform) -> PlatformAccount? {
        accounts[platform]
    }

    func isLoggedIn(_ platform: ComicPlatform) -> Bool {
        accounts[platform] != nil
    }

    func reloginMessage(for platform: ComicPlatform) -> String? {
        needsLogin.contains(platform) ? platform.reloginPrompt : nil
    }

    func saveValidatedAccount(_ account: PlatformAccount) throws {
        var account = account
        account.session = nil
        account.credential.password = account.recoveryPassword
        guard account.hasReusableCredential else { throw PlatformAccountError.emptyCredential }
        try store.save(account)
        replace(account.platform, with: account)
    }

    func logout(platform: ComicPlatform) throws {
        try store.delete(platform)
        replace(platform, with: nil)
    }

    func reloadFromDefaults() {
        let loaded = store.load()
        for platform in ComicPlatform.onlinePlatforms {
            var old = accounts[platform]
            old?.session = nil
            var next = loaded[platform]
            next?.credential.password = loaded[platform]?.recoveryPassword
            if next != old { replace(platform, with: next) }
        }
    }

    private func replace(_ platform: ComicPlatform, with account: PlatformAccount?) {
        accounts[platform]?.session?.cancel()
        needsLogin.remove(platform)
        if platform == .jmComic {
            isJmAutoLoginRunning = false
            lastJmAutoLoginAt = nil
            lastJmAutoLoginError = nil
        }
        var next = account
        next?.session = PlatformAccountSession(owner: self)
        accounts[platform] = next
    }

    fileprivate func markRejected(_ account: PlatformAccount) {
        guard accounts[account.platform] == account else { return }
        needsLogin.insert(account.platform)
    }

    // No suspension between the identity check, Keychain/SQLite write and publication.
    fileprivate func commit(_ refreshed: PlatformAccount, replacing old: PlatformAccount) throws -> PlatformAccount {
        guard accounts[old.platform] == old, refreshed.platform == old.platform,
              refreshed.username == old.username else { throw CancellationError() }
        var next = refreshed
        next.credential.password = refreshed.recoveryPassword
        next.session = nil
        try store.save(next)
        next.session = old.session
        accounts[old.platform] = next
        return next
    }

    func restoreSessionsIfNeeded(minimumInterval: TimeInterval = 300, service: ComicContentService = ComicContentService()) async {
        // A launch before first unlock may have loaded only redacted SQLite rows.
        if accounts.values.contains(where: { !$0.hasReusableCredential }) { reloadFromDefaults() }
        var checks = [Task<Void, Never>]()
        for account in loggedInAccounts where account.platform.supportsSessionCheck {
            let platform = account.platform
            guard platform != .jmComic || PlatformFeatureSettings.jmAutoLogin(),
                  !needsLogin.contains(platform), let session = account.session,
                  session.beginCheck(minimumInterval: minimumInterval) else { continue }
            if platform == .jmComic {
                isJmAutoLoginRunning = true
                lastJmAutoLoginAt = Date()
                lastJmAutoLoginError = nil
            }
            checks.append(Task {
                defer {
                    session.endCheck()
                    if platform == .jmComic, accounts[platform]?.session === session {
                        isJmAutoLoginRunning = false
                    }
                }
                do {
                    try await service.checkSession(account)
                } catch where error.isTaskCancellation {
                    return
                } catch {
                    if platform == .jmComic, accounts[platform]?.session === session {
                        lastJmAutoLoginError = reloginMessage(for: platform) ?? "暂时无法验证登录状态，请稍后重试。"
                    }
                }
            })
        }
        for check in checks { await check.value }
    }
}

/// One identity per explicit sign-in, shared by all copies passed to content services.
@MainActor
final class PlatformAccountSession: Equatable {
    nonisolated static func == (lhs: PlatformAccountSession, rhs: PlatformAccountSession) -> Bool { lhs === rhs }

    private weak var owner: PlatformAccountService?
    private var renewal: Task<PlatformAccount, Error>?
    private var lastAttempt: Date?
    private var lastCheck: Date?
    private var checking = false

    init(owner: PlatformAccountService) { self.owner = owner }

    func cancel() {
        owner = nil
        renewal?.cancel()
    }

    func beginCheck(minimumInterval: TimeInterval) -> Bool {
        guard !checking, renewal == nil,
              lastCheck.map({ Date().timeIntervalSince($0) >= minimumInterval }) ?? true else { return false }
        checking = true
        lastCheck = Date()
        return true
    }

    func endCheck() { checking = false }

    func current(_ platform: ComicPlatform) throws -> PlatformAccount {
        guard let owner, let current = owner.account(for: platform), current.session === self else {
            throw CancellationError()
        }
        if let message = owner.reloginMessage(for: platform) { throw ComicContentError.loginRequired(message) }
        return current
    }

    func reject(_ account: PlatformAccount) {
        owner?.markRejected(account)
    }

    func updateCookies(_ storage: HTTPCookieStorage, for account: PlatformAccount) throws {
        guard let received = storage.cookies, !received.isEmpty,
              let owner, owner.account(for: account.platform) == account,
              owner.reloginMessage(for: account.platform) == nil else { return }
        var next = account
        for cookie in received.map(StoredHTTPCookie.init(cookie:)) where cookie.isUsable {
            guard let index = next.credential.cookies.firstIndex(where: { $0.id == cookie.id }),
                  next.credential.cookies[index] != cookie else { continue }
            next.credential.cookies[index] = cookie
            if account.platform == .nhentai {
                if cookie.name == "access_token" { next.credential.token = cookie.value }
                if cookie.name == "refresh_token" { next.credential.refreshToken = cookie.value }
            }
        }
        if next != account { _ = try owner.commit(next, replacing: account) }
    }

    func recover(
        _ rejected: PlatformAccount,
        renew: @escaping @MainActor () async throws -> PlatformAccount
    ) async throws -> PlatformAccount {
        let platform = rejected.platform
        let latest = try current(platform)
        // Another request may already have exchanged this token while ours was in flight.
        if latest != rejected { return latest }
        if let renewal { return try await renewal.value }
        if let lastAttempt, Date().timeIntervalSince(lastAttempt) < 60 {
            throw ComicContentError.server("登录状态暂时无法恢复，请稍后重试。")
        }
        lastAttempt = Date()
        let task = Task<PlatformAccount, Error> { @MainActor in
            do {
                try Task.checkCancellation()
                let updated = try await renew()
                try Task.checkCancellation()
                guard let owner else { throw CancellationError() }
                return try owner.commit(updated, replacing: rejected)
            } catch where ComicContentService.isSessionRejection(error) {
                try Task.checkCancellation()
                reject(rejected)
                throw ComicContentError.loginRequired(platform.reloginPrompt)
            }
        }
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }
}

enum PlatformAccountError: LocalizedError, Equatable {
    case emptyUsername
    case emptyPassword
    case emptyCredential

    var errorDescription: String? {
        switch self {
        case .emptyUsername:
            "请输入账号"
        case .emptyPassword:
            "请输入密码"
        case .emptyCredential:
            "登录成功后没有取得可保存的登录信息"
        }
    }
}
