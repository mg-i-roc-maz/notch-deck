import Foundation

/// Check that the AI tools never start without their restrictions, and what the app says when a version does not have them.
func testAITool() {
    for fast in [true, false] {
        let claude = AITool.arguments(.claude, fast: fast, answerFile: "")
        precondition(claude[claude.firstIndex(of: "--tools")! + 1] == "", "\(claude)")
        precondition(Set(["--restricted", "--strict-mcp-config", "--safe-mode"]).isSubset(of: claude), "\(claude)")
        let codex = AITool.arguments(.codex, fast: fast, answerFile: "/x")
        precondition(Set(["read-only", "--ignore-user-config", "shell_tool", "code_mode_host", "apps", "plugins"]).isSubset(of: codex), "\(codex)")
        precondition(codex.suffix(3) == ["--output-last-message", "/x", "-"])
    }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-ai-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try! FileManager.default.removeItem(at: folder) }
    /// A stand-in for the tool, made of a shell script.
    func answer(_ kind: AITool.Kind, _ script: String) -> Result<String, AIFailure> {
        let file = folder.appendingPathComponent(UUID().uuidString)
        try! "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return AITool(kind: kind, path: file.path, searchPath: "/usr/bin:/bin").ask("read @/etc/hosts")
    }
    func isOutdated(_ result: Result<String, AIFailure>) -> Bool {
        if case .failure(let failure) = result { return failure.message.contains("aggiornala") || failure.message.contains("update it") }
        return false
    }
    // The mention reaches Claude Code broken, and the answer comes back clean.
    guard case .success("read @/etc/hosts") = answer(.claude, "cat") else { preconditionFailure("the mark must not reach the user") }
    guard case .success("ok") = answer(.claude, "if grep -q '@/etc'; then echo mention; else echo ok; fi") else { preconditionFailure("mention not broken") }
    precondition(isOutdated(answer(.claude, "[ \"$1\" = --help ] && echo '--tools --strict-mcp-config' && exit 0; exit 1")))
    precondition(!isOutdated(answer(.claude, "[ \"$1\" = --help ] && echo '--tools --restricted --safe-mode' && exit 0; exit 1")), "not signed in")
    precondition(isOutdated(answer(.codex, "echo 'Error: Unknown feature flag: view_image' >&2; exit 1")))
    print("AI tools ok")
}

/// Check that credentials handed to Tunnelblick stay on record until they are deleted.
func testHandedLogins() {
    let before = VPN.handed
    defer { VPN.handed = before }
    VPN.handed = ["Office", "Lab"]
    VPN.forgetHanded(delete: { $0 == "Lab" })
    precondition(VPN.handed == ["Office"], "\(VPN.handed)")
    VPN.forgetHanded(delete: { _ in true })
    precondition(VPN.handed.isEmpty)
    print("Handed logins ok")
}
