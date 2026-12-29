import Foundation

/// Check the memory report: helpers count with their app, tools by name, heaviest first.
func testMemoryScan() {
    let output = """
        1  1000 /sbin/launchd
       20  5000 /Applications/My Browser.app/Contents/MacOS/My Browser
      210  7000 /Applications/My Browser.app/Contents/Frameworks/Helper (Tab).app/Contents/MacOS/Helper (Tab)
       30  2000 /opt/homebrew/bin/node
       31  3000 node
       40     0 (zombie)
    broken line
    """
    let users = MemoryScan.group(output) { $0 == 1 ? 9_000_000 : nil }
    precondition(users.map(\.name) == ["My Browser", "launchd", "node"], "\(users)")
    precondition(users[0].id == "/Applications/My Browser.app" && users[0].bytes == 12_000 * 1024 && users[0].pids == [20, 210])
    precondition(users[1].bytes == 9_000_000 && users[2].pids == [30, 31])
    precondition(MemoryScan.group(output, limit: 1) { _ in nil }.count == 1)
    precondition(!MemoryScan.group(MemoryScan.processes()) { _ in nil }.isEmpty)
    print("Memory report ok")
}
