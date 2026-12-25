import Foundation
import Testing
import CanvasCore

/// The tile bar's order (`TileOrder`).
struct TileOrderTests {
    func tile(_ id: String, _ x: Double, _ y: Double, h: Double = 200) -> CanvasObject {
        CanvasObject(id: id, type: .note, frame: Frame(x: x, y: y, w: 300, h: h), z: 0, createdBy: .user, createdAt: Date(), props: .object([:]))
    }

    @Test func unevenTopsStillReadAsRows() {
        // The right tile of the first row sits a little higher than the left one.
        let tiles = [tile("right", 400, 0), tile("below", 0, 300), tile("left", 0, 30), tile("belowRight", 400, 280)]
        #expect(TileOrder.rows(tiles).map(\.id) == ["left", "right", "below", "belowRight"])
    }

    @Test func shortTilesBesideATallOneKeepTheirOwnRows() {
        let tiles = [tile("tall", 400, 0, h: 1000), tile("second", 0, 250), tile("first", 0, 0), tile("third", 0, 500)]
        #expect(TileOrder.rows(tiles).map(\.id) == ["first", "tall", "second", "third"])
    }

    @Test func aStaircaseIsNotOneRow() {
        // Each step is within half a tile of the one before, but not of the row's first.
        let tiles = [tile("a", 800, 0), tile("b", 400, 80), tile("c", 0, 160)]
        #expect(TileOrder.rows(tiles).map(\.id) == ["b", "a", "c"])
    }
}
