import Foundation
import Testing
@testable import YNABMCPLib

@Suite("Flag clearing")
struct FlagClearingTests {
    func rewritten(_ json: String) -> String {
        String(data: FlagClearing.rewrite(Data(json.utf8)), encoding: .utf8) ?? ""
    }

    @Test("An empty flag color becomes null")
    func emptyBecomesNull() {
        #expect(rewritten(#"{"transaction":{"memo":"x","flag_color":"","approved":true}}"#)
            == #"{"transaction":{"memo":"x","flag_color":null,"approved":true}}"#)
    }

    @Test("Every transaction in a bulk body is rewritten")
    func bulk() {
        let out = rewritten(#"{"transactions":[{"id":"a","flag_color":""},{"id":"b","flag_color":"red"},{"id":"c","flag_color":""}]}"#)
        #expect(out == #"{"transactions":[{"id":"a","flag_color":null},{"id":"b","flag_color":"red"},{"id":"c","flag_color":null}]}"#)
    }

    @Test("Real colors and bodies without the field are untouched")
    func untouched() {
        let red = #"{"transaction":{"flag_color":"red"}}"#
        let none = #"{"transaction":{"memo":"hi"}}"#
        #expect(rewritten(red) == red)
        #expect(rewritten(none) == none)
    }

    @Test("Text that merely mentions the field in a memo is not rewritten")
    func memoMentioningField() {
        let json = #"{"transaction":{"memo":"set \"flag_color\":\"\" later"}}"#
        #expect(rewritten(json) == json)
    }

    @Test("Non-UTF8 bodies pass through")
    func binary() {
        let bytes = Data([0xff, 0xfe, 0x00])
        #expect(FlagClearing.rewrite(bytes) == bytes)
    }

    @Test("SwiftYNAB's real encoding of a cleared flag is what the rewrite expects")
    func matchesSwiftYNABEncoding() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body = try encoder.encode(["flag_color": ""])
        #expect(String(data: FlagClearing.rewrite(body), encoding: .utf8) == #"{"flag_color":null}"#)
    }
}
