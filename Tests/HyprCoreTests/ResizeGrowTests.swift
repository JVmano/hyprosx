import Testing
@testable import HyprCore

@Suite struct ResizeGrowTests {
    func tiles(_ w: World) -> [WindowID: Rect] { w.workspaces[1].map { w.idealBoxes($0) } ?? [:] }

    @Test func aPositiveResizeGrowsTheRightmostTile() {
        let w = threeWindows()
        _ = w.handle(.focusChanged(3))
        let before = tiles(w)[3]!
        _ = w.run(.resizeActive(.relative(.pixels(100), .pixels(100))))
        let after = tiles(w)[3]!
        #expect(after.width > before.width)
        #expect(after.height > before.height)
    }

    @Test func aNegativeResizeShrinksTheRightmostTile() {
        let w = threeWindows()
        _ = w.handle(.focusChanged(3))
        let before = tiles(w)[3]!
        _ = w.run(.resizeActive(.relative(.pixels(-100), .pixels(0))))
        #expect(tiles(w)[3]!.width < before.width)
    }

    @Test func aKeyResizeNeverSqueezesAnotherTileBelowTheMinimum() {
        let w = threeWindows()
        _ = w.handle(.focusChanged(1))
        for _ in 0..<20 { _ = w.run(.resizeActive(.relative(.pixels(100), .pixels(0)))) }
        for (_, box) in tiles(w) { #expect(box.width >= PlacementResize.minimumSize) }
    }

    @Test func anEdgeDragNeverSqueezesAnotherTileBelowTheMinimum() {
        let w = threeWindows()
        let start = tiles(w)[1]!
        _ = w.handle(.windowFrameChanged(1, Rect(x: start.x, y: start.y, width: start.width + 1300, height: start.height), userDriven: true))
        for (id, box) in tiles(w) where id != 1 { #expect(box.width >= PlacementResize.minimumSize) }
    }
}

@Suite struct ResizeGrowLimitTests {
    @Test func aShrinkStillWorksWhenTheNeighborIsAtTheRatioLimit() {
        let w = world()
        _ = w.handle(.windowAppeared(snap(1)))
        _ = w.handle(.windowAppeared(snap(2, pid: 200)))
        _ = w.handle(.focusChanged(2))
        _ = w.workspaces[1].map { ws -> Void in
            var ws = ws
            ws.layout.update { l in if var d = l as? DwindleLayout { d.nodes = d.nodes.mapValues { var n = $0; n.ratio = 0.1; return n }; l = d } }
            w.workspaces[1] = ws
        }
        let before = w.idealBoxes(w.workspaces[1]!)[2]!
        _ = w.run(.resizeActive(.relative(.pixels(-100), .pixels(0))))
        #expect(w.idealBoxes(w.workspaces[1]!)[2]!.width < before.width)
    }
}
