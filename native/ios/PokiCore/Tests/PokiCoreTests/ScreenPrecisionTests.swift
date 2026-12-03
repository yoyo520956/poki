import XCTest
@testable import PokiCore

/// What makes a tap land: the verdict on a tap from the pictures around it, the element a name still
/// finds on the screen, the words on a screenshot, and whether the tree behind it is still the
/// screen's.
final class ScreenPrecisionTests: XCTestCase {
    func testANameStillFindsTheElementItWasSentFor() {
        let screen = ScreenSize(width: 390, height: 844)
        let button = Element(type: "Button", label: "Send", value: nil, identifier: "send.button",
                             frame: Rect(x: 16, y: 700, width: 358, height: 44), depth: 1)
        let replyBar = Element(type: "Toolbar", label: nil, value: nil, identifier: nil,
                               frame: Rect(x: 0, y: 690, width: 390, height: 154), depth: 0, node: 1, end: 2)
        let hit = ElementHit.hit(elements: [replyBar, button], label: "Send", identifier: "", screen: screen)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.point.x, 195) // the button's centre, not the bar's
        XCTAssertEqual(hit?.point.y, 722)
        XCTAssertEqual(hit?.text, "Send")

        // An identifier wins over a label that would match something else.
        XCTAssertEqual(ElementHit.hit(elements: [button], label: "other", identifier: "send.button", screen: screen)?.text, "Send")
        // A label a tree carries whole, and a part of one.
        XCTAssertEqual(ElementHit.hit(elements: [button], label: "Send", identifier: "", screen: screen)?.frame.x, 16)
        XCTAssertEqual(ElementHit.hit(elements: [button], label: "sen", identifier: "", screen: screen)?.frame.x, 16)
        XCTAssertNil(ElementHit.hit(elements: [button], label: "Delete", identifier: "", screen: screen))
        XCTAssertNil(ElementHit.hit(elements: [button], label: "", identifier: "", screen: screen))
    }

    func testTapIsNotJudgedWhereThePicturesCannotBeDecoded() {
        let screen = ScreenSize(width: 402, height: 874)
        // Bytes that are not a picture: only sameness is known, and no verdict is given on them.
        let verdict = TapVerifier.verify(before: Data("one".utf8), after: Data("two".utf8),
                                         at: (x: 100, y: 400), screen: screen)
        XCTAssertEqual(verdict.outcome, .unverified)
        XCTAssertEqual(TapVerifier.verify(before: nil, after: nil, at: (x: 1, y: 1), screen: nil).outcome, .unverified)
        XCTAssertEqual(TapVerifier.verify(before: Data("same".utf8), after: Data("same".utf8),
                                          at: (x: 1, y: 1), screen: nil).outcome, .unverified)
    }

    func testShortLinesAreTheTapCandidatesAndBlocksOfTextAreNot() {
        let screen = ScreenSize(width: 390, height: 844)
        let word = ScreenTextMap.Region(text: "Send", box: Rect(x: 300, y: 700, width: 74, height: 44))
        let paragraph = ScreenTextMap.Region(text: "A paragraph of text that goes on and on and on and on",
                                             box: Rect(x: 16, y: 200, width: 358, height: 300))
        let candidates = ScreenTextMap.candidates(in: [word, paragraph], screen: screen)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.text, "Send")
    }

    func testTheTextLineSaysHowManyRegionsThePictureCarried() {
        let line = ScreenTextMap.line(ScreenTextMap.Map(regions: [ScreenTextMap.Region(text: "Send", box: Rect(x: 0, y: 0, width: 10, height: 10))],
                                                       candidates: [], ms: 310))
        XCTAssertEqual(line, "screen text: 1 regions (310 ms)")
    }

    func testATreeOlderThanThePictureIsStaleAndOneOfTheSameMomentIsNot() {
        // Same bytes: the picture has not moved, so the frames still hold.
        let still = PictureSketch(png: Data("same".utf8))
        XCTAssertEqual(FreshReadGuarantee.reason(treeAt: 0, pictureAt: 0.1, tree: still, picture: still), .fresh)
        XCTAssertEqual(FreshReadGuarantee.reason(treeAt: 0, pictureAt: 2.0, tree: still, picture: still), .lagging)
        XCTAssertEqual(FreshReadGuarantee.reason(treeAt: nil, pictureAt: 2.0, tree: still, picture: still), .unread)
        XCTAssertEqual(FreshReadGuarantee.reason(treeAt: 0, pictureAt: 0.1, tree: nil, picture: nil), .unread)
        // Different bytes: the screen moved on under a tree that stands.
        XCTAssertEqual(FreshReadGuarantee.reason(treeAt: 0, pictureAt: 0.1, tree: still,
                                                picture: PictureSketch(png: Data("moved".utf8))), .moved)
    }

    /// A tap at a numbered element still goes out once, and the answer says what it did: with
    /// screenshots that cannot be decoded here, the tap is left unjudged rather than retried.
    func testATapAtANumberedElementIsSentOnceAndLeftAloneWhenThePicturesCannotBeJudged() async {
        let (core, wda, _) = makeCore()
        wda.source([("Button", "Send")])
        let image = JSON.string(Data("png".utf8).base64EncodedString())
        wda.set("GET /screenshot") { _ in (200, ["value": .string(image)]) }
        let look = await core.call("look", [:])
        XCTAssertTrue(look.text.contains("Send"), look.text)

        let tap = await core.call("do", ["actions": [["tap": 1]]])
        XCTAssertFalse(tap.isError, tap.text)
        XCTAssertTrue(tap.text.contains("tap 1"), tap.text)
        XCTAssertEqual(wda.bodies("POST /wda/tap").count, 1)
        XCTAssertFalse(tap.text.contains("points off"), tap.text)
    }
}