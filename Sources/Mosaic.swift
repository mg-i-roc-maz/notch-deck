import Foundation

/// How much room a tile takes in the mosaic: one cell, two in a row, or a square of four.
enum TileSize: String, Codable, CaseIterable {
    case small, medium, large
    var step: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// Where the tiles go: five columns, two rows up to six tiles and three rows with more. The next event comes first and is large,
/// until a tile is made bigger; then it gives up its room. The mosaic is always full, so its height never changes with the sizes.
enum Mosaic {
    static let columns = 5

    /// In cells.
    struct Place: Equatable {
        var x, y, width, height: Int
        var size: TileSize { height > 1 ? .large : width > 1 ? .medium : .small }
    }

    static func rows(_ count: Int) -> Int { count > 6 ? 3 : 2 }

    /// - count: the tiles, without the next event.
    /// - big: the place in the list of the tile made bigger, if any.
    static func places(_ count: Int, big: Int? = nil, size: TileSize = .small) -> (event: Place, tiles: [Place]) {
        let three = rows(count) == 3
        guard let big, size != .small, (0..<count).contains(big) else {
            let event = Place(x: 0, y: 0, width: 2, height: 2)
            let top = three ? 2 : count / 2
            let second = three ? 2 : count - top
            return (event, row(0, from: 2, cells: 3, count: top) + row(1, from: 2, cells: 3, count: second, flipped: true)
                    + (three ? row(2, from: 0, cells: 5, count: count - 4) : []))
        }
        let place: Place
        let event: Place
        var rest: [Place]
        if size == .large {
            if count == 6 {
                // One cell each: the tile grows near where it was.
                let column = min(big + 1, 3)
                place = Place(x: column, y: 0, width: 2, height: 2)
                rest = (0..<2).flatMap { y in (0..<columns).filter { $0 < column || $0 > column + 1 }.map { Place(x: $0, y: y, width: 1, height: 1) } }
            } else {
                place = Place(x: 3, y: 0, width: 2, height: 2)
                let top = three ? 2 : count / 2
                let second = three ? 2 : count - top
                rest = row(0, from: 0, cells: 3, count: top) + row(1, from: 0, cells: 3, count: second, flipped: true)
                    + (three ? row(2, from: 0, cells: 5, count: count - 4) : [])
            }
            event = rest.removeFirst()
        } else {
            event = Place(x: 0, y: 0, width: 2, height: three ? 2 : 1)
            let beside = count > 3
            place = Place(x: 2, y: 0, width: beside ? 2 : 3, height: 1)
            rest = beside ? [Place(x: 4, y: 0, width: 1, height: 1)] : []
            let left = count - 1 - rest.count
            if three {
                rest += row(1, from: 2, cells: 3, count: 2, flipped: true) + row(2, from: 0, cells: 5, count: left - 2)
            } else {
                rest += row(1, from: 0, cells: 5, count: left)
            }
        }
        rest.insert(place, at: big)
        return (event, rest)
    }

    /// Fills a row: the cells left over widen the first tiles, or the last ones when flipped.
    private static func row(_ y: Int, from x: Int, cells: Int, count: Int, flipped: Bool = false) -> [Place] {
        guard count > 0 else { return [] }
        var widths = (0..<count).map { cells / count + ($0 < cells % count ? 1 : 0) }
        if flipped { widths.reverse() }
        var next = x
        return widths.map { width in
            defer { next += width }
            return Place(x: next, y: y, width: width, height: 1)
        }
    }
}
