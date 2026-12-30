import Foundation

/// Automatically starts and stops the bundled/local Python FastAPI backend when AliSpi.app launches/quits,
/// so the user can open AliSpi.app directly from /Applications, Spotlight, or Dock with zero Terminal usage.
@MainActor
final class BackendLauncher {
    private var process: Process?
    private let port: Int

    init(port: Int = 8765) {
        self.port = port
    }

    func ensureRunning() async {
        if await isHealthy() {
            return
        }

        guard let (pythonPath, backendDir) = locateBackend() else {
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = ["run_server.py"]
        proc.currentDirectoryURL = URL(fileURLWithPath: backendDir)

        var env = ProcessInfo.processInfo.environment
        env["ALISPI_PORT"] = String(port)
        env["ALISPI_PARENT_PID"] = String(ProcessInfo.processInfo.processIdentifier)  // stops with the app
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"  // never write into the signed app bundle
        if let repoRoot = Bundle.main.object(forInfoDictionaryKey: "AliSpiRepoRoot") as? String {
            let envFile = (repoRoot as NSString).appendingPathComponent(".env")
            if FileManager.default.fileExists(atPath: envFile) { env["ALISPI_ENV_FILE"] = envFile }
        }
        proc.environment = env

        // A log file instead of a pipe: an unread pipe fills up and eventually freezes the backend
        let output = openLog() ?? FileHandle.nullDevice
        proc.standardOutput = output
        proc.standardError = output

        do {
            try proc.run()
            self.process = proc
        } catch {
            return
        }

        // The first launch is slow while macOS checks the bundled files, so allow up to 40 seconds
        for _ in 0..<160 {
            if await isHealthy() || !proc.isRunning {
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    func stop() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
    }

    private func openLog() -> FileHandle? {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/AliSpi")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("backend.log")
        fm.createFile(atPath: file.path, contents: nil)
        return try? FileHandle(forWritingTo: file)
    }

    private func isHealthy() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.0
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    private func locateBackend() -> (python: String, backendDir: String)? {
        let fm = FileManager.default
        var candidateRoots: [String] = []

        // 1. Inside AliSpi.app/Contents/Resources/backend (portable bundle)
        if let resPath = Bundle.main.resourcePath {
            candidateRoots.append((resPath as NSString).appendingPathComponent("backend"))
        }

        // 2. Recorded repo root inside Info.plist (AliSpiRepoRoot)
        if let repoRoot = Bundle.main.object(forInfoDictionaryKey: "AliSpiRepoRoot") as? String, !repoRoot.isEmpty {
            candidateRoots.append((repoRoot as NSString).appendingPathComponent("backend"))
        }

        // 3. Relative to executable when running via `swift run` / `.build/`
        let execURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        var probe = execURL.deletingLastPathComponent()
        for _ in 0..<6 {
            candidateRoots.append(probe.appendingPathComponent("backend").path)
            probe = probe.deletingLastPathComponent()
        }

        // 4. Common local checkout fallback
        let home = fm.homeDirectoryForCurrentUser.path
        candidateRoots.append("\(home)/crawler/backend")

        for dir in candidateRoots {
            let serverFile = (dir as NSString).appendingPathComponent("run_server.py")
            guard fm.fileExists(atPath: serverFile) else { continue }

            // The standalone app ships its own Python next to the backend
            let bundledPy = ((dir as NSString).deletingLastPathComponent as NSString).appendingPathComponent("python/bin/python3")
            if fm.isExecutableFile(atPath: bundledPy) {
                return (bundledPy, dir)
            }

            let venvPy = (dir as NSString).appendingPathComponent(".venv/bin/python")
            if fm.isExecutableFile(atPath: venvPy) {
                return (venvPy, dir)
            }
            for sysPy in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"] {
                if fm.isExecutableFile(atPath: sysPy) {
                    return (sysPy, dir)
                }
            }
        }
        return nil
    }
}
