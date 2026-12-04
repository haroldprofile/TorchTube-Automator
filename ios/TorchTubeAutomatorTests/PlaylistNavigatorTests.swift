import XCTest
@testable import TorchTubeAutomator

final class PlaylistNavigatorTests: XCTestCase {

    func testSequentialPlaybackWithoutLoopStopsAtEnd() {
        let nav = PlaylistNavigator(trackCount: 3, loop: false, shuffle: false)
        XCTAssertEqual(0, nav.currentIndex())
        XCTAssertEqual(1, nav.next())
        XCTAssertEqual(2, nav.next())
        XCTAssertNil(nav.next())
        XCTAssertEqual(0, PlaylistNavigator(trackCount: 3, loop: false, shuffle: false).previous())
    }

    func testLoopWrapsForwardAndBackward() {
        let nav = PlaylistNavigator(trackCount: 3, loop: true, shuffle: false)
        XCTAssertEqual(0, nav.currentIndex())
        XCTAssertEqual(2, nav.previous())
        XCTAssertEqual(0, nav.next())
        XCTAssertEqual(1, nav.next())
        XCTAssertEqual(2, nav.next())
        XCTAssertEqual(0, nav.next())
    }

    func testShuffleVisitsEveryTrackOncePerPass() {
        let nav = PlaylistNavigator(trackCount: 4, loop: false, shuffle: true, seed: 42)
        var visited: [Int] = []
        if let first = nav.currentIndex() {
            visited.append(first)
        }
        while let next = nav.next() {
            visited.append(next)
        }
        XCTAssertEqual(4, visited.count)
        XCTAssertEqual(Set([0, 1, 2, 3]), Set(visited))
    }

    func testEmptyAndSingleTrackPlaylistsAndReset() {
        let empty = PlaylistNavigator(trackCount: 0, loop: true, shuffle: true)
        XCTAssertNil(empty.currentIndex())
        XCTAssertNil(empty.next())
        XCTAssertNil(empty.previous())

        let singleLoop = PlaylistNavigator(trackCount: 1, loop: true, shuffle: true)
        XCTAssertEqual(0, singleLoop.currentIndex())
        XCTAssertEqual(0, singleLoop.next())
        XCTAssertEqual(0, singleLoop.previous())

        let singleNoLoop = PlaylistNavigator(trackCount: 1, loop: false, shuffle: false)
        XCTAssertEqual(0, singleNoLoop.currentIndex())
        XCTAssertNil(singleNoLoop.next())
        XCTAssertEqual(0, singleNoLoop.previous())

        let resettable = PlaylistNavigator(trackCount: 3, loop: false, shuffle: false)
        _ = resettable.next()
        _ = resettable.next()
        XCTAssertEqual(2, resettable.currentIndex())
        resettable.reset()
        XCTAssertEqual(0, resettable.currentIndex())
    }

    func testPlaylistSerializerRoundTripPreservesSpecialCharacters() {
        let tracks = [
            AudioTrack(uri: "file:///media/external/audio/101?name=a&b", name: "Song 1 - Morning.mp3"),
            AudioTrack(uri: "file:///docs/tree/music/202", name: "Track\tTwo")
        ]
        XCTAssertEqual("file:///media/external/audio/101?name=a&b", tracks[0].id)
        let encoded = PlaylistSerializer.encode(tracks)
        let decoded = PlaylistSerializer.decode(encoded)
        XCTAssertEqual(tracks, decoded)
    }
}
