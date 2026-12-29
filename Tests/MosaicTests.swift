import Foundation

/// Check the mosaic: no holes, no overlaps and no tile smaller than asked, whatever the sizes. And the light: dawn at sunrise, dusk at sunset.
func testMosaic() {
    var sizes: [[TileSize]] = [[]]
    for count in 1...9 {
        // Every combination up to seven tiles; then, up to a full dashboard, many made at random.
        if count <= 7 { sizes = sizes.flatMap { list in TileSize.allCases.map { list + [$0] } } }
        else { sizes = (0..<20_000).map { _ in (0..<Int.random(in: 8...16)).map { _ in TileSize.allCases.randomElement()! } } }
        for list in sizes {
            let map = Mosaic.places(list)
            var cells = Set<Int>(), covered = 0
            for (p, size) in zip(map.tiles, list) {
                precondition(p.x >= 0 && p.x + p.width <= Mosaic.columns && p.y >= 0 && p.y + p.height <= map.rows, "\(list) \(p)")
                precondition(p.width >= [1, 2, 2, 5][size.step] && p.height >= (size.tall ? 2 : 1), "\(list) \(p)")
                for x in p.x..<(p.x + p.width) { for y in p.y..<(p.y + p.height) { cells.insert(y * 5 + x); covered += 1 } }
            }
            precondition(cells.count == map.rows * 5 && covered == cells.count, "\(list)")
        }
    }
    precondition(Mosaic.places([.large] + Array(repeating: .small, count: 6)).rows == 2)
    precondition(Mosaic.places([.large] + Array(repeating: .small, count: 8)).rows == 3)
    print("Mosaic ok")
    let rise = Date(timeIntervalSince1970: 1_800_000_000)
    let sun = Daylight(sunrise: rise, sunset: rise.addingTimeInterval(9 * 3600))
    func light(_ hours: Double) -> (from: Moment, to: Moment, share: Double) { sun.light(at: rise.addingTimeInterval(hours * 3600)) }
    precondition(light(0).from == .dawn && light(0).share == 0)
    precondition(light(4).from == .day && light(4).to == .day)
    precondition(light(9).from == .dusk && light(12).from == .night && light(12).to == .night)
    precondition(light(0.75).to == .day && abs(light(0.75).share - 0.5) < 0.001)
    precondition(light(23.5).to == .dawn && light(-0.5).to == .dawn && light(24 * 3 + 4).from == .day)
    for length in [0.0, 1, 23, 24] { for hour in 0..<48 {
        let share = Daylight(sunrise: rise, sunset: rise.addingTimeInterval(length * 3600)).light(at: rise.addingTimeInterval(Double(hour) * 1800)).share
        precondition(share >= 0 && share <= 1)
    } }
    print("Daylight ok")
}
