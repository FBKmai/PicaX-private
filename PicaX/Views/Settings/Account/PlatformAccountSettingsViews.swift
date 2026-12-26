import SwiftUI

struct PlatformAccountsSettingsView: View {
    @EnvironmentObject private var platformAccounts: PlatformAccountService

    var body: some View {
        List {
            Section("平台") {
                ForEach(ComicPlatform.onlinePlatforms) { platform in
                    NavigationLink {
                        PlatformLoginView(platform: platform)
                    } label: {
                        PlatformAccountRow(
                            platform: platform,
                            account: platformAccounts.account(for: platform),
                            needsLogin: platformAccounts.reloginMessage(for: platform) != nil
                        )
                    }
                }
            }
        }
        .picaxInsetGroupedListStyle()
        .background(AppColor.groupedBackground)
        .navigationTitle("平台账号")
        .picaxHidesTabBar()
    }
}

struct PlatformLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var platformAccounts: PlatformAccountService

    let platform: ComicPlatform
    private let service = ComicContentService()

    @AppStorage(PlatformFeatureSettingsKey.jmAutoLogin) private var jmAutoLogin = true
    @State private var username = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isLoggingIn = false

    var body: some View {
        List {
            if let prompt = platformAccounts.reloginMessage(for: platform) {
                Section {
                    Label(prompt, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            if platform.supportsPasswordLogin {
                Section {
                    TextField(platform.loginHint, text: $username)
                        .textContentType(.username)
#if os(iOS)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
#endif
                        .disabled(isLoggingIn)

                    SecureField("密码", text: $password)
                        .textContentType(.password)
                        .disabled(isLoggingIn)
                } header: {
                    Text("登录信息")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                        }
                        Text("登录成功后，账号凭证会保存到本机钥匙串，用于恢复登录。")
                    }
                }
            }

            if let account = platformAccounts.account(for: platform) {
                Section("当前状态") {
                    SettingsValueRow(title: "账号", value: account.displayName)
                    SettingsValueRow(title: "登录状态", value: platformAccounts.reloginMessage(for: platform) == nil
                                     ? account.credential.summaryText : "需重新登录")
                    if platform == .picacg || platform == .htManga {
                        SettingsValueRow(title: "自动登录", value: account.recoveryPassword != nil ? "可自动续登" : "仅复用当前会话")
                    }
                    SettingsValueRow(
                        title: "登录时间",
                        value: account.loggedInAt.formatted(date: .abbreviated, time: .shortened)
                    )
                    if platform == .jmComic {
                        SettingsValueRow(title: "自动登录", value: jmAutoLoginStatusText)
                        if let error = platformAccounts.lastJmAutoLoginError, jmAutoLogin {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }

            Section {
                NavigationLink {
                    HomeComicSourceFeaturePage(
                        platform: platform,
                        service: service,
                        showsAccountSection: false
                    )
                } label: {
                    Label("漫画源设置", systemImage: "slider.horizontal.3")
                }
            }

            Section {
                if platform.supportsPasswordLogin {
                    Button(action: beginLogin) {
                        if isLoggingIn {
                            HStack {
                                ProgressView()
                                Text("正在验证")
                            }
                        } else {
                            Label(
                                platformAccounts.isLoggedIn(platform) ? "重新登录" : "登录",
                                systemImage: "arrow.right.circle"
                            )
                        }
                    }
                    .disabled(isLoggingIn)
                }

                if platform.loginWebsite != nil {
                    NavigationLink {
                        PlatformWebLoginPage(platform: platform)
                    } label: {
                        Label(webLoginTitle, systemImage: "safari")
                    }
                }

                if platformAccounts.isLoggedIn(platform) {
                    Button(platform == .hitomi ? "清除浏览状态" : "退出登录", role: .destructive, action: logout)
                }
            }
            .disabled(isLoggingIn)

            if let url = platform.registrationURL {
                Section {
                    if platform.registrationLoginURL != nil {
                        NavigationLink {
                            PlatformWebLoginPage(platform: platform, isRegistration: true)
                        } label: {
                            Label("注册账号", systemImage: "person.badge.plus")
                        }
                        .accessibilityIdentifier("platform.register")
                    } else {
                        Link(destination: url) {
                            Label(platform == .picacg ? "哔咔官网与注册说明" : "前往官网注册", systemImage: "arrow.up.right.square")
                        }
                        .accessibilityIdentifier("platform.register")
                    }
                } header: {
                    Text("新账号")
                } footer: {
                    Text(platform.registrationHint)
                }
                .disabled(isLoggingIn)
            } else {
                Text(platform.registrationHint).foregroundStyle(.secondary)
            }
            if !platform.supportsPasswordLogin, let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
        }
        .picaxInsetGroupedListStyle()
        .background(AppColor.groupedBackground)
        .navigationTitle(platform.title)
        .picaxHidesTabBar()
        .onAppear(perform: populateUsername)
    }

    private var webLoginTitle: String {
        if platform == .hitomi { return "打开网页保存浏览状态" }
        return platformAccounts.reloginMessage(for: platform) == nil ? "通过网页登录" : "通过网页重新登录"
    }

    private var jmAutoLoginStatusText: String {
        guard jmAutoLogin else {
            return "已关闭"
        }
        if platformAccounts.isJmAutoLoginRunning {
            return "正在登录…"
        }
        if platformAccounts.lastJmAutoLoginError != nil {
            return "最近一次失败"
        }
        if platformAccounts.lastJmAutoLoginAt != nil {
            return "最近一次成功"
        }
        return "启动时自动尝试"
    }

    private func beginLogin() {
        Task {
            await login()
        }
    }

    private func populateUsername() {
        guard username.isEmpty, let account = platformAccounts.account(for: platform),
              account.credential.source != .web else { return }
        username = account.username
    }

    private func logout() {
        do {
            try platformAccounts.logout(platform: platform)
            username = ""
            password = ""
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func login() async {
        guard !isLoggingIn else { return }
        isLoggingIn = true
        errorMessage = nil

        do {
            let account = try await service.validateLogin(
                platform: platform,
                username: username,
                password: password
            )
            try platformAccounts.saveValidatedAccount(account)
            password = ""
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoggingIn = false
    }
}

private struct PlatformAccountRow: View {
    let platform: ComicPlatform
    let account: PlatformAccount?
    let needsLogin: Bool

    var body: some View {
        HStack {
            Label(platform.title, systemImage: platform.systemImage)
                .foregroundStyle(platform.accentColor, .primary)

            Spacer()

            if needsLogin {
                Text("请重新登录").foregroundStyle(.orange)
            } else if account != nil {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(platform.accentColor)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(needsLogin ? "请重新登录" : account.map { "已登录，\($0.displayName)" } ?? "未登录")
    }
}
