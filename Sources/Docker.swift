import Foundation

/// One line of `docker system df`: images, containers, volumes or build cache.
struct DockerItem: Identifiable, Equatable {
    let kind: String
    let size: Int64
    let reclaimable: Int64
    var id: String { kind }
}

/// Finds the docker command on this Mac and reads what it reports. Foundation only, so build.sh can test it on its own.
enum DockerCLI {
    /// Docker Desktop, Homebrew, OrbStack and Colima put the command in one of these.
    static func candidates(home: URL) -> [String] {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
         "/Applications/Docker.app/Contents/Resources/bin/docker",
         home.appendingPathComponent(".docker/bin/docker").path,
         home.appendingPathComponent(".orbstack/bin/docker").path]
    }

    /// The docker command, nil when Docker is not installed.
    static func path(home: URL) -> String? {
        candidates(home: home).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The format passed to `docker system df --format`: type, size and reclaimable space, tab separated.
    static let format = "{{.Type}}\t{{.Size}}\t{{.Reclaimable}}"

    /// "1.234GB", "512MB (40%)", "0B": docker counts in powers of 1000.
    static func bytes(_ text: String) -> Int64? {
        let token = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        guard let split = token.firstIndex(where: { !($0.isNumber || $0 == ".") }),
              let number = Double(token[..<split]) else { return nil }
        let units: [String: Double] = ["b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9, "tb": 1e12, "pb": 1e15]
        guard let unit = units[token[split...].lowercased()] else { return nil }
        return Int64(number * unit)
    }

    /// The output of `docker system df --format format`; lines that do not parse are left out.
    static func parse(_ output: String) -> [DockerItem] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 3, let size = bytes(fields[1]), let reclaimable = bytes(fields[2]) else { return nil }
            return DockerItem(kind: fields[0], size: size, reclaimable: min(reclaimable, size))
        }
    }

    /// Apps opened from Finder get a short PATH: add the folder of docker and the usual ones, for its helpers.
    static func environment(for docker: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let folder = (docker as NSString).deletingLastPathComponent
        env["PATH"] = [folder, "/usr/local/bin", "/opt/homebrew/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
        return env
    }

    /// What docker reports, nil when the daemon does not answer (Docker not running).
    static func usage(_ docker: String) -> [DockerItem]? {
        let result = runTool(docker, ["system", "df", "--format", format], timeout: 30, environment: environment(for: docker))
        return result.status == 0 ? parse(result.output) : nil
    }

    /// An image or volume still held by a stopped container is not pruned: those containers have to go first.
    static let needsContainers: Set<String> = ["Images", "Local Volumes"]

    /// The order of pruning, which is also the order of the confirmation: containers, images, then the rest.
    static let pruneOrder = ["Containers", "Images", "Local Volumes", "Build Cache"]

    /// The prune commands for the chosen kinds (the Type column of `docker system df`), in order:
    /// stopped containers first, also when only images or volumes are chosen, so what they held becomes unused; then images, then the rest.
    static func pruneCommands(_ chosen: Set<String>) -> [[String]] {
        var kinds = chosen
        if !kinds.isDisjoint(with: needsContainers) { kinds.insert("Containers") }
        let order: [(kind: String, commands: [[String]])] = [
            ("Containers", [["container", "prune", "--force"], ["network", "prune", "--force"]]),
            ("Images", [["image", "prune", "--all", "--force"]]),
            ("Local Volumes", [["volume", "prune", "--all", "--force"]]),
            ("Build Cache", [["builder", "prune", "--all", "--force"]]),
        ]
        return order.filter { kinds.contains($0.kind) }.flatMap(\.commands)
    }

    /// Prunes the chosen kinds: stopped containers (and unused networks), unused images, unused volumes (named ones too), build cache.
    static func prune(_ docker: String, kinds: Set<String>) {
        let env = environment(for: docker)
        for arguments in pruneCommands(kinds) { _ = runTool(docker, arguments, timeout: 900, environment: env) }
    }
}
