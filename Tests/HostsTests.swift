import Foundation

/// Check the hosts editor: entries, invalid lines, and profiles.json as HostsSwap reads it.
func testHosts() {
    func fails(_ work: () throws -> Void) -> Bool { do { try work(); return false } catch { return true } }
    let base = "127.0.0.1\tlocalhost\n::1 localhost"
    let added = try! HostsFile.adding(address: " 10.0.0.1 ", names: "a.test  b.test", to: base)
    precondition(added == base + "\n10.0.0.1\ta.test b.test\n", added)
    precondition(fails { _ = try HostsFile.adding(address: "10.0.0.2", names: "A.test", to: added) }, "same name, another address")
    precondition(fails { _ = try HostsFile.adding(address: "10.0.0", names: "c.test", to: base) })
    precondition(fails { _ = try HostsFile.adding(address: "", names: "10.0.0.1 c.test", to: base) })
    precondition(fails { _ = try HostsFile.adding(address: "10.0.0.1", names: " ", to: base) })
    precondition(fails { try HostsFile.check("10.0.0.1", name: "x") })
    precondition(fails { try HostsFile.check(HostsComposer.end, name: "x") })
    struct Profile: Codable { var id: UUID; var name: String; var enabled: Bool; var content: String } // as in HostsSwap
    let one = UUID().uuidString, two = UUID().uuidString
    var data = try! HostsFile.saving(id: one, name: "dev", content: added, in: nil)
    data = try! HostsFile.saving(id: two, name: "qh", content: "", in: data)
    precondition(fails { _ = try HostsFile.saving(id: two, name: "dev", content: "", in: data) }, "same name")
    data = try! HostsFile.saving(id: one, name: "dev 2", content: "# x", in: data)
    var read = try! JSONDecoder().decode([Profile].self, from: data)
    precondition(read.map(\.name) == ["dev 2", "qh"] && read[0].content == "# x")
    data = try! HostsFile.deleting(id: one, in: data)
    read = try! JSONDecoder().decode([Profile].self, from: data)
    precondition(read.map(\.name) == ["qh"])
    let extra = Data(#"[{"id":"1","name":"a","enabled":true,"content":"","note":"keep"}]"#.utf8)
    let kept = try! HostsFile.profiles(HostsFile.saving(id: "1", name: "b", content: "", in: extra))[0]
    precondition(kept["note"] as? String == "keep" && kept["enabled"] as? Bool == true)
    precondition(fails { _ = try HostsFile.saving(id: "1", name: "b", content: "", in: Data("broken".utf8)) }, "unreadable: never overwritten")
    print("Hosts ok")
}
