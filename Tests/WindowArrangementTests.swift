import Foundation
import CoreGraphics

@main
struct WindowArrangementTests {
    static func main() {
        let area = CGRect(x: -1440, y: 25, width: 1440, height: 875)
        assert(WindowArrangement.frames(count: 0, in: area).isEmpty)
        for count in 1...4 {
            let frames = WindowArrangement.frames(count: count, in: area)
            assert(frames.count == count)
            let bounds = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
            assert(bounds.width <= area.width * 0.7 + 0.001)
            assert(bounds.height <= area.height * 0.7 + 0.001)
            assert(abs(bounds.midX - area.midX) < 0.001)
            assert(abs(bounds.midY - area.midY) < 0.001)
            for frame in frames { assert(area.contains(frame)) }
            // Every earlier window retains its controls and a useful title-bar segment.
            for i in frames.indices {
                let title = CGRect(x: frames[i].minX, y: frames[i].minY, width: 180, height: 30)
                for j in frames.indices where j > i { assert(!title.intersects(frames[j])) }
            }
        }
        let three = WindowArrangement.frames(count: 3, in: area)
        assert(three[0].minX < three[1].minX && three[1].minY < three[0].minY && three[2].minY > three[0].minY)
        assert(WindowArrangement.frames(count: 5, in: area).isEmpty)
        print("WindowArrangement tests passed")
    }
}
