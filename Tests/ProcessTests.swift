import Foundation

/// Check runTool: output, status, input, and a timeout nothing can hold back.
func testProcesses() {
    let big = String(repeating: "x", count: 2_000_000)
    func timed(_ limit: TimeInterval, _ what: String, _ work: () -> (status: Int32, output: String)) -> (status: Int32, output: String) {
        let start = Date()
        let result = work()
        precondition(Date().timeIntervalSince(start) < limit, what)
        return result
    }
    let echoed = runTool("/bin/cat", [], input: "ciao")
    precondition(echoed.status == 0 && echoed.output == "ciao", "\(echoed)")
    precondition(runTool("/missing", []).status == -1)
    precondition(runTool("/bin/sh", ["-c", "echo no >&2; exit 3"], errors: true) == (3, "no\n"))
    let both = runTool("/bin/cat", [], input: big)
    precondition(both.status == 0 && both.output == big, "input and output at the same time, bigger than the pipes")
    precondition(runTool("/usr/bin/true", [], input: big).status == 0, "ends without reading")
    precondition(timed(2, "never reads") { runTool("/bin/sleep", ["5"], timeout: 0.2, input: big) }.status == -1)
    let deaf = timed(3, "ignores termination") { runTool("/bin/sh", ["-c", "trap '' TERM; echo on; while :; do sleep 0.1; done"], timeout: 0.3) }
    precondition(deaf.status == -1 && deaf.output == "on\n", "\(deaf)")
    let parent = timed(3, "a child keeps the output open") { runTool("/bin/sh", ["-c", "sleep 5 & echo done"], timeout: 1) }
    precondition(parent.status == 0 && parent.output == "done\n", "\(parent)")
    // Called every two seconds for as long as the app runs: nothing may stay open.
    func open() -> Int { try! FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }
    let before = open()
    for _ in 0..<40 { _ = runTool("/bin/cat", [], input: "x") }
    Thread.sleep(forTimeInterval: 0.2)
    precondition(open() < before + 10, "\(before) files open, then \(open())")
    print("Processes ok")
}
