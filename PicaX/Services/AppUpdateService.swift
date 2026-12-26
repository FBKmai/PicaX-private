import Foundation

/// The Duo fork ships as unsigned Actions artifacts, not upstream GitHub releases.
nonisolated enum AppUpdateService {
    static let repositoryURL = URL(string: "https://github.com/FBKmai/PicaX-private")!
    static let upstreamURL = URL(string: "https://github.com/youshen2/PicaX/releases")!
    private static let api = "https://api.github.com/repos/FBKmai/PicaX-private/actions"
    private static let runsURL = URL(string: "\(api)/workflows/build-iphone-duo.yml/runs?branch=iphone-duo-ios27&event=push&status=success&per_page=1")!

    static let buildEnvironment: [String: String] = {
        guard let url = Bundle.main.url(forResource: "PicaXBuildEnvironment", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let values = try? PropertyListDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }()

    struct Build: Equatable, Sendable {
        let number: Int
        let runID: Int64
        var url: URL { repositoryURL.appendingPathComponent("actions/runs/\(runID)") }
        var message: String { "Duo 构建 #\(number) 已通过测试。请在 GitHub 登录后下载未签名 IPA，自行签名安装。" }
    }

    static func checkForUpdate() async throws -> Build? {
        try await checkForUpdate(environment: buildEnvironment) { url in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("PicaX-Duo", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await AppProxyNetwork.shared.data(for: request, maximumBytes: 512 * 1024)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }

    static func checkForUpdate(
        environment: [String: String], fetch: (URL) async throws -> Data
    ) async throws -> Build? {
        guard let raw = environment["DuoRunNumber"], let installed = Int(raw), installed > 0,
              let commit = environment["BuildCommitFull"], !commit.isEmpty, commit != "unknown" else {
            throw AppUpdateError.localBuild
        }
        let decoder = JSONDecoder()
        guard let run = try decoder.decode(Runs.self, from: await fetch(runsURL)).workflow_runs.first,
              run.head_branch == "iphone-duo-ios27", run.event == "push", run.conclusion == "success",
              run.id > 0, run.run_number > installed, run.head_sha != commit else { return nil }
        let url = URL(string: "\(api)/runs/\(run.id)/artifacts")!
        let artifacts = try decoder.decode(Artifacts.self, from: await fetch(url)).artifacts
        guard artifacts.contains(where: { !$0.expired && $0.name == "PicaX-iPhoneDuo-unsigned-\(run.run_number)" }) else {
            return nil
        }
        return Build(number: run.run_number, runID: run.id)
    }

    private struct Runs: Decodable {
        let workflow_runs: [Run]
        struct Run: Decodable {
            let id: Int64
            let run_number: Int
            let head_sha, head_branch, event, conclusion: String
        }
    }

    private struct Artifacts: Decodable {
        let artifacts: [Artifact]
        struct Artifact: Decodable {
            let name: String
            let expired: Bool
        }
    }
}

private enum AppUpdateError: LocalizedError {
    case localBuild
    var errorDescription: String? { "当前不是可比较的 Duo 构建，请在开源地址的 Actions 中查看打包记录。" }
}
