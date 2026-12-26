import CoreGraphics

/// The order the tile bar lists a board's tiles in: rows top to bottom, each left to right. Tiles
/// placed by hand rarely share an exact top edge, so a tile belongs to a row while its top is
/// within half a tile's height of the row's first one.
public enum TileOrder {
    public static func rows(_ tiles: [CanvasObject]) -> [CanvasObject] {
        let sorted = tiles.sorted { ($0.frame.y, $0.frame.x, $0.id) < ($1.frame.y, $1.frame.x, $1.id) }
        var ordered: [CanvasObject] = [], row: [CanvasObject] = []
        ordered.reserveCapacity(sorted.count)
        func endRow() {
            ordered += row.sorted { ($0.frame.x, $0.frame.y, $0.id) < ($1.frame.x, $1.frame.y, $1.id) }
            row.removeAll(keepingCapacity: true)
        }
        for tile in sorted {
            if let first = row.first, tile.frame.y - first.frame.y >= min(first.frame.h, tile.frame.h) / 2 { endRow() }
            row.append(tile)
        }
        endRow()
        return ordered
    }
}
