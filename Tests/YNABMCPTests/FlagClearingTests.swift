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

    @Test("SwiftYNAB's real, pretty-printed encoding of a cleared flag is rewritten")
    func matchesSwiftYNABEncoding() throws {
        // Same settings as SwiftYNAB's Serializer: snake case and pretty printed, which puts
        // spaces around the colon.
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .prettyPrinted
        let body = try encoder.encode(["transaction": ["flag_color": "", "memo": "hi"]])
        let text = String(data: body, encoding: .utf8) ?? ""
        #expect(text.contains(#""flag_color" : """#), "test assumes SwiftYNAB's spaced format")
        let out = String(data: FlagClearing.rewrite(body), encoding: .utf8) ?? ""
        #expect(out.contains(#""flag_color" : null"#))
        #expect(!out.contains(#""flag_color" : """#))
        #expect(out.contains(#""memo" : "hi""#))
    }

    @Test("Pretty-printed bulk bodies are rewritten and real colors kept")
    func prettyBulk() {
        let json = """
        {
          "transactions" : [
            { "id" : "a", "flag_color" : "" },
            { "id" : "b", "flag_color" : "red" }
          ]
        }
        """
        let out = rewritten(json)
        #expect(out.contains(#""flag_color" : null"#))
        #expect(out.contains(#""flag_color" : "red""#))
    }
}
