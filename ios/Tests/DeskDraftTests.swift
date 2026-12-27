import XCTest
@testable import BedsideRemote

final class DeskDraftTests: XCTestCase {
    func testOnlyTheSelectedComputerCanReceiveOrAcknowledgeTheText() throws {
        var draft = DeskDraft()
        draft.edit("Olá", on: "first")
        let sent = try XCTUnwrap(draft.ticket(for: "first"))
        XCTAssertNil(draft.ticket(for: "second"))
        XCTAssertNil(draft.ticket(for: nil))
        draft.accept(sent, selected: "second")
        XCTAssertEqual(draft.text, "Olá")
        draft.accept(sent, selected: "first")
        XCTAssertEqual(draft.text, "")
    }

    func testEditingBackToTheSameTextPreservesTheNewRevision() throws {
        var draft = DeskDraft()
        draft.edit("ok", on: "desk")
        let sent = try XCTUnwrap(draft.ticket(for: "desk"))
        draft.edit("ok!", on: "desk")
        draft.edit("ok", on: "desk")
        draft.accept(sent, selected: "desk")
        XCTAssertEqual(draft.text, "ok")
    }

    func testExplicitReconnectCannotClearOrReplayTheOldDraft() throws {
        var draft = DeskDraft()
        draft.edit("again", on: "desk")
        let sent = try XCTUnwrap(draft.ticket(for: "desk"))
        draft.clear()
        XCTAssertNil(draft.ticket(for: "desk"))
        draft.edit("again", on: "desk")
        draft.accept(sent, selected: "desk")
        XCTAssertEqual(draft.text, "again")
    }

    func testLengthUsesWindowsUTF16UnitsAndDoesNotTruncateUserInput() {
        var draft = DeskDraft()
        draft.edit(String(repeating: "🎸", count: 2048), on: "desk")
        XCTAssertNotNil(draft.ticket(for: "desk"))
        draft.edit(draft.text + "!", on: "desk")
        XCTAssertNil(draft.ticket(for: "desk"))
        XCTAssertEqual(draft.text.utf16.count, 4097)
    }
}
