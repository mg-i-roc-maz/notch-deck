import Foundation

/// Check how Docker's report is read: sizes in powers of 1000, the percentage after the reclaimable space.
func testDocker() {
    precondition(DockerCLI.bytes("0B") == 0)
    precondition(DockerCLI.bytes("1.5kB") == 1_500)
    precondition(DockerCLI.bytes("2.345GB") == 2_345_000_000)
    precondition(DockerCLI.bytes("512MB (40%)") == 512_000_000)
    precondition(DockerCLI.bytes("n/a") == nil)
    let items = DockerCLI.parse("Images\t2.5GB\t1.2GB (48%)\nContainers\t0B\t0B\nLocal Volumes\t512MB\t512MB (100%)\nBuild Cache\t1GB\t2GB\nbroken line\n")
    precondition(items.map(\.kind) == ["Images", "Containers", "Local Volumes", "Build Cache"], "\(items)")
    precondition(items[0].size == 2_500_000_000 && items[0].reclaimable == 1_200_000_000)
    precondition(items[3].reclaimable == 1_000_000_000, "reclaimable never above the size")
    // Only the chosen kinds are pruned, containers before images and volumes.
    precondition(DockerCLI.pruneCommands([]).isEmpty)
    precondition(DockerCLI.pruneCommands(["Build Cache"]) == [["builder", "prune", "--all", "--force"]])
    let order = DockerCLI.pruneCommands(["Local Volumes", "Images", "Containers"]).map { $0[0] }
    precondition(order == ["container", "network", "image", "volume"], "\(order)")
    // Images or volumes alone: the stopped containers holding them go first.
    precondition(DockerCLI.pruneCommands(["Images"]).map { $0[0] } == ["container", "network", "image"])
    precondition(DockerCLI.pruneCommands(["Build Cache", "Local Volumes"]).map { $0[0] } == ["container", "network", "volume", "builder"])
    print("Docker report ok")
}
