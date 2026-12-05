//
//  MuteSelectionGuidanceTests.swift
//  CastSnipTests
//
//  A mute or filter on a both-track selection is guidance, not a stuck error.
//  The footer keeps showing the edit summary; the next ordinary action replaces the tip.
//  Option + a type letter mutes the selection as that type, or retypes the selected edit.
//

#if os(macOS)
import AppKit
#endif
import Foundation
import Testing
import AutoEditKit
@testable import CastSnip

@MainActor
struct MuteSelectionGuidanceTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mute-guidance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// An editor with two 20 s tone tracks loaded (nothing saved, no audio played).
    private func loadedModel(_ dir: URL) async throws -> MultitrackEditorModel {
        let rate = 8000.0
        let tone = (0..<Int(rate * 20)).map { Float(0.2 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
        let a = dir.appendingPathComponent("a.wav"), b = dir.appendingPathComponent("b.wav")
        try AutoEditSession.writeWAV(tone, rate: rate, to: a)
        try AutoEditSession.writeWAV(tone.map { $0 * 0.5 }, rate: rate, to: b)
        let model = MultitrackEditorModel()
        model.savesReviews = false
        model.transcribesInBackground = false
        model.playsAudio = false
        model.importTracks([a, b], restore: false)
        for _ in 0..<200 where model.status != .ready {
            if case .failed(let m) = model.status { Issue.record("import failed: \(m)"); break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(model.status == .ready)
        return model
    }

    @Test(.timeLimit(.minutes(1))) func bothTrackMuteStaysInTheSummary() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try await loadedModel(dir)
        let before = model.plan?.edits.count ?? 0

        model.rangeSelection = .init(track: nil, start: 2, end: 4)
        model.addManual(cut: false)

        #expect(model.status == .ready)
        #expect(model.summary.contains("Drag on one track to mute"))
        #expect(model.summary.contains("Raw"))
        #expect(model.plan?.edits.count == before)

        model.playhead = 6
        model.rangeSelection = nil
        model.insertGap()

        #expect(model.status == .ready)
        #expect(!model.summary.contains("Drag on one track to mute"))
        #expect(model.summary.contains("Inserted"))
    }

    @Test func typeKeysCoverTheMuteAsKindsOnce() {
        let keys = MultitrackEditorModel.muteAsKeys
        #expect(Set(keys.keys) == Set(MultitrackEditorModel.muteAsKinds))
        #expect(Set(keys.values).count == keys.count)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "f") == .filler)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "n") == .noise)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "c") == .cough)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "p") == .pop)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "P") == .pop)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "m") == .manual)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "x") == nil)
        #expect(MultitrackEditorModel.muteAsKind(forKey: "") == nil)
    }

    @Test func typeKeysAreDocumented() {
        let text = KeyboardShortcutsHelp.text
        for (kind, key) in MultitrackEditorModel.muteAsKeys {
            #expect(text.contains("⌥\(key.uppercased())     \(kind.title)"))
        }
    }

    #if os(macOS)
    @Test func optionPOnlyDispatchesFromTheEditorWindow() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        let editor = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let settings = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let monitor = MultitrackEditorView.KeyMonitor.MonitorView()
        editor.contentView = monitor
        defer { editor.contentView = nil }

        var dispatchCount = 0
        monitor.handleKey = { _ in
            dispatchCount += 1
            return true
        }

        let optionP = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
            windowNumber: 0, context: nil, characters: "π",
            charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))

        #expect(!monitor.dispatch(optionP, from: settings))
        #expect(!monitor.dispatch(optionP, from: nil))
        #expect(dispatchCount == 0)

        #expect(monitor.dispatch(optionP, from: editor))
        #expect(dispatchCount == 1)
    }
    #endif

    @Test(.timeLimit(.minutes(1))) func typeKeyMutesTheSelectionOrRetypesTheSelectedEdit() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try await loadedModel(dir)
        let before = model.plan?.edits.count ?? 0

        // ⌥P on a dragged range creates and selects a pop mute on that track.
        model.rangeSelection = .init(track: 1, start: 2, end: 2.3)
        model.typeSelection(as: .pop)
        let pop = try #require(model.selectedEdit)
        #expect(pop.kind == .pop)
        #expect(pop.scope == .track(1))
        #expect(pop.isEnabled)
        #expect(model.rangeSelection == nil)
        #expect(model.plan?.edits.count == before + 1)

        // F then ⌥C changes the filler to a cough while keeping its identity and bounds.
        model.rangeSelection = .init(track: 0, start: 5, end: 5.4)
        model.addManual(cut: false, kind: .filler)
        let filler = try #require(model.selectedEdit)
        model.typeSelection(as: .cough)
        let cough = try #require(model.selectedEdit)
        #expect(cough.id == filler.id)
        #expect(cough.kind == .cough)
        #expect(cough.scope == filler.scope)
        #expect(cough.startFrame == filler.startFrame && cough.endFrame == filler.endFrame)
        #expect(cough.isEnabled == filler.isEnabled)
        #expect(model.kindFilter.contains(.cough))
        #expect(model.plan?.edits.count == before + 2)

        // A range takes priority over the selected edit, as in the side panel.
        model.rangeSelection = .init(track: 0, start: 8, end: 8.5)
        model.typeSelection(as: .noise)
        #expect(model.plan?.edits.first { $0.id == filler.id }?.kind == .cough)
        #expect(model.selectedEdit?.kind == .noise)
        #expect(model.plan?.edits.count == before + 3)

        // A range across both tracks gets the same guidance as F or M.
        model.rangeSelection = .init(track: nil, start: 10, end: 11)
        model.typeSelection(as: .pop)
        #expect(model.summary.contains("Drag on one track to mute"))
        #expect(model.plan?.edits.count == before + 3)

        // With nothing selected, the edits stay the same.
        model.rangeSelection = nil
        model.selectedEditID = nil
        let unchanged = model.plan?.edits
        model.typeSelection(as: .pop)
        #expect(model.plan?.edits == unchanged)
    }
}
