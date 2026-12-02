import Foundation
import Testing
@testable import Ghostty

struct SessionTagColorTests {
    @Test func parsesPaletteNamesCaseInsensitively() {
        #expect(SessionTagColor(parsing: "red") == .named(.red))
        #expect(SessionTagColor(parsing: "  Purple \n") == .named(.purple))
        #expect(SessionTagColor(parsing: "PINK")?.stringValue == "pink")
    }

    @Test func parsesHexWithOrWithoutHash() {
        #expect(SessionTagColor(parsing: "#ff8800") == .rgb(red: 0xFF, green: 0x88, blue: 0x00))
        #expect(SessionTagColor(parsing: "00FF88") == .rgb(red: 0x00, green: 0xFF, blue: 0x88))
        #expect(SessionTagColor(parsing: "#00ff88")?.stringValue == "#00FF88")
    }

    @Test func rejectsInvalidInput() {
        #expect(SessionTagColor(parsing: "") == nil)
        #expect(SessionTagColor(parsing: "bogus") == nil)
        #expect(SessionTagColor(parsing: "#FFF") == nil)
        #expect(SessionTagColor(parsing: "#GGGGGG") == nil)
        #expect(SessionTagColor(parsing: "#FF88001") == nil)
        #expect(SessionTagColor(parsing: "+12345") == nil)
    }

    @Test func defaultColorIsStablePerID() {
        let id = UUID()
        #expect(SessionTagColor.defaultColor(for: id) == SessionTagColor.defaultColor(for: id))
        // All-zero UUID bytes sum to 0, which maps to the first palette entry.
        let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        #expect(SessionTagColor.defaultColor(for: zero) == .named(.red))
    }
}

struct SessionTagTests {
    @Test func sanitizeCollapsesControlCharacters() {
        #expect(SessionTag.sanitize("build\nagent\t1") == "build agent 1")
        #expect(SessionTag.sanitize("  padded  ") == "padded")
    }

    @Test func sanitizeTreatsBlankAsNoTag() {
        #expect(SessionTag.sanitize("") == nil)
        #expect(SessionTag.sanitize(" \n\t ") == nil)
    }
}
