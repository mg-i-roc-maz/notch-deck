import Foundation

/// How much room a tile takes in the mosaic: one cell, two in a row, a square of four, or two whole rows.
enum TileSize: String, Codable, CaseIterable {
    case small, medium, large, extra
    var step: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    var letter: String { ["S", "M", "L", "XL"][step] }
    /// Two rows high.
    var tall: Bool { step >= 2 }
}

/// Where the tiles go: five columns, and as many rows as the sizes need. The mosaic is always full: a tile may get a little more
/// room than its size, never less, so that no hole is left.
enum Mosaic {
    static let columns = 5

    /// In cells.
    struct Place: Equatable {
        var x = 0, y = 0, width = 0, height = 0
        /// What the tile has room to show.
        var size: TileSize {
            if height > 1, width > 1 { return width == Mosaic.columns ? .extra : .large }
            return width > 1 ? .medium : .small
        }
    }

    /// The place of each tile, given their sizes in order.
    static func places(_ sizes: [TileSize]) -> (tiles: [Place], rows: Int) {
        var tiles = Array(repeating: Place(), count: sizes.count)
        var queue = Array(sizes.indices)
        var y = 0
        func width(_ tile: Int) -> Int { sizes[tile] == .small ? 1 : 2 }
        func take(_ used: [Int]) { queue.removeAll { used.contains($0) } }
        /// The tiles, in order, that fit side by side.
        func fitting(_ pool: [Int], _ cells: Int) -> [Int] {
            var left = cells
            return pool.filter { tile in
                guard width(tile) <= left else { return false }
                left -= width(tile)
                return true
            }
        }
        /// Fills a row: the cells left over widen the first tiles, or the last ones when flipped.
        func row(_ row: [Int], from x: Int, cells: Int, at y: Int, flipped: Bool = false) {
            var widths = row.map(width)
            for extra in 0..<max(cells - widths.reduce(0, +), 0) {
                let next = extra % row.count
                widths[flipped ? row.count - 1 - next : next] += 1
            }
            var x = x
            for (tile, width) in zip(row, widths) {
                tiles[tile] = Place(x: x, y: y, width: width, height: 1)
                x += width
            }
        }

        while let first = queue.first {
            if sizes[first] == .extra {
                tiles[first] = Place(x: 0, y: y, width: columns, height: 2)
                take([first])
                y += 2
                continue
            }
            let short = queue.filter { !sizes[$0].tall }
            let large = queue.filter { sizes[$0] == .large }
            if large.count > 1, large[0] == first {
                // Two large ones side by side, and two small ones in the column left.
                let column = Array(short.filter { sizes[$0] == .small }.prefix(2))
                tiles[large[0]] = Place(x: 0, y: y, width: 2, height: 2)
                if column.isEmpty || (short.count - column.count == 1 && large.count == 2) {
                    tiles[large[1]] = Place(x: 2, y: y, width: 3, height: 2)
                    take([large[0], large[1]])
                } else {
                    tiles[large[1]] = Place(x: 2, y: y, width: 2, height: 2)
                    for (row, tile) in column.enumerated() { tiles[tile] = Place(x: 4, y: y + row, width: 1, height: column.count == 1 ? 2 : 1) }
                    take([large[0], large[1]] + column)
                }
                y += 2
            } else if let tile = large.first {
                // A large one, on the left if it comes first, with two rows of three cells beside it.
                let leads = tile == first
                if short.isEmpty {
                    tiles[tile] = Place(x: 0, y: y, width: columns, height: 2)
                    take([tile])
                } else if short.count == 1 {
                    let wide = width(short[0])
                    tiles[tile] = Place(x: leads ? 0 : wide, y: y, width: columns - wide, height: 2)
                    tiles[short[0]] = Place(x: leads ? columns - wide : 0, y: y, width: wide, height: 2)
                    take([tile, short[0]])
                } else {
                    var top = fitting(short, 3)
                    var bottom = fitting(short.filter { !top.contains($0) }, 3)
                    var left = short.count - top.count - bottom.count
                    if bottom.isEmpty || (left == 0 && top.count - bottom.count > 1) { bottom.insert(top.removeLast(), at: 0) }
                    // One or two left alone would fill a whole row: better three below and fewer here.
                    while left > 0, left < 3, large.count == 1, max(top.count, bottom.count) > 1, top.count + bottom.count > 3 {
                        if top.count > bottom.count { top.removeLast() } else { bottom.removeLast() }
                        left += 1
                    }
                    tiles[tile] = Place(x: leads ? 0 : 3, y: y, width: 2, height: 2)
                    row(top, from: leads ? 2 : 0, cells: 3, at: y)
                    row(bottom, from: leads ? 2 : 0, cells: 3, at: y + 1, flipped: true)
                    take([tile] + top + bottom)
                }
                y += 2
            } else {
                var line = fitting(short, columns)
                var after = short.filter { !line.contains($0) }
                while !after.isEmpty, after.count < line.count - 1, let last = line.last,
                      after.reduce(width(last), { $0 + width($1) }) <= columns {
                    after.insert(line.removeLast(), at: 0)
                }
                row(line, from: 0, cells: columns, at: y)
                take(line)
                y += 1
            }
        }
        return (tiles, y)
    }
}
