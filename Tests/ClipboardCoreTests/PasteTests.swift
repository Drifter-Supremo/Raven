import Testing
import Foundation
@testable import ClipboardCore

@MainActor
private final class FakePasteEnvironment: PasteEnvironment {
    var hasPermission = true
    var ownProcessID: Int32 = 100
    var frontmostProcessID: Int32? = 200
    var clipboardChangeCount = 10
    var running = true
    var activationSucceeds = true
    var sendsSucceed = true
    var writes: [ClipboardContent] = []
    var sentTo: [PasteDestination] = []
    var hides = 0
    var duringSettle: (() -> Void)?
    var afterWrite: (() -> Void)?
    func isRunning(_ destination: PasteDestination) -> Bool { running }
    func hidePopup() { hides += 1 }
    func activate(_ destination: PasteDestination) -> Bool { activationSucceeds }
    func settleFocus() async { duringSettle?() }
    func write(_ content: ClipboardContent) -> Int? {
        writes.append(content)
        clipboardChangeCount += 1
        let version = clipboardChangeCount
        afterWrite?()
        return version
    }
    func sendPaste(to destination: PasteDestination) -> Bool { sentTo.append(destination); return sendsSucceed }
}

@Suite("Paste destination and clipboard safety") @MainActor
struct PasteTests {
    let destination = PasteDestination(processID: 200, bundleID: "com.example.Editor")

    @Test func missingPermissionDoesNotHideWriteOrSend() async {
        let environment = FakePasteEnvironment()
        environment.hasPermission = false
        let result = await PasteTransaction.perform(text: "fixture", destination: destination, using: environment)
        #expect(result == .needsPermission)
        #expect(environment.hides == 0 && environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func missingOrClosedTargetDoesNotWrite() async {
        let environment = FakePasteEnvironment()
        #expect(await PasteTransaction.perform(text: "fixture", destination: nil, using: environment) == .unavailableDestination)
        environment.running = false
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .unavailableDestination)
        #expect(environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func appSwitchBeforeOrDuringPasteDoesNotWrite() async {
        let environment = FakePasteEnvironment()
        environment.frontmostProcessID = 300
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .focusChanged)
        environment.frontmostProcessID = 200
        environment.duringSettle = { environment.frontmostProcessID = 300 }
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .focusChanged)
        #expect(environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func newCopyDuringFocusHandoffIsNotOverwritten() async {
        let environment = FakePasteEnvironment()
        environment.duringSettle = { environment.clipboardChangeCount += 1 }
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .clipboardChanged)
        #expect(environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func clipboardChangedAfterWriteDoesNotSendPaste() async {
        let environment = FakePasteEnvironment()
        environment.afterWrite = { environment.clipboardChangeCount += 1 }
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .clipboardChanged)
        #expect(environment.sentTo.isEmpty)
    }

    @Test func permissionRevocationAndActivationFailureDoNotWrite() async {
        let environment = FakePasteEnvironment()
        environment.activationSucceeds = false
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .unavailableDestination)
        environment.activationSucceeds = true
        environment.duringSettle = { environment.hasPermission = false }
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .needsPermission)
        #expect(environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func sendsExactTextOnlyToRememberedProcess() async {
        let environment = FakePasteEnvironment()
        let text = "  Exact synthetic text\n"
        #expect(await PasteTransaction.perform(text: text, destination: destination, using: environment) == .eventSent)
        #expect(environment.writes == [.text(text)])
        #expect(environment.sentTo == [destination])
        #expect(environment.hides == 1)
    }

    @Test func failedSendIsNotReportedAsSuccess() async {
        let environment = FakePasteEnvironment()
        environment.sendsSucceed = false
        #expect(await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) == .failed)
    }

    @Test func cancellationDuringHandoffDoesNotWrite() async {
        let environment = FakePasteEnvironment()
        var operation: Task<PasteOutcome, Never>?
        environment.duringSettle = { operation?.cancel() }
        operation = Task { await PasteTransaction.perform(text: "fixture", destination: destination, using: environment) }
        #expect(await operation?.value == .cancelled)
        #expect(environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

    @Test func sendsImagePayloadToRememberedProcess() async {
        let environment = FakePasteEnvironment()
        let image = ClipboardContent.image(ClipboardImage(data: Data([1, 2, 3]), type: "public.png"))
        #expect(await PasteTransaction.perform(loadContent: { image }, destination: destination, using: environment) == .eventSent)
        #expect(environment.writes == [image] && environment.sentTo == [destination])
    }

    @Test func changesWhileLoadingImageStopBeforeHidingOrWriting() async {
        let image = ClipboardContent.image(ClipboardImage(data: Data([1]), type: "public.png"))
        let clipboard = FakePasteEnvironment()
        #expect(await PasteTransaction.perform(loadContent: {
            clipboard.clipboardChangeCount += 1
            return image
        }, destination: destination, using: clipboard) == .clipboardChanged)
        #expect(clipboard.hides == 0 && clipboard.writes.isEmpty && clipboard.sentTo.isEmpty)
        let focus = FakePasteEnvironment()
        #expect(await PasteTransaction.perform(loadContent: {
            focus.frontmostProcessID = 300
            return image
        }, destination: destination, using: focus) == .focusChanged)
        #expect(focus.hides == 0 && focus.writes.isEmpty && focus.sentTo.isEmpty)
    }

    @Test func missingOrCancelledImageAndDeniedAccessLeaveClipboardAlone() async {
        let environment = FakePasteEnvironment()
        #expect(await PasteTransaction.perform(loadContent: { throw CocoaError(.fileReadNoSuchFile) }, destination: destination, using: environment) == .unavailableContent)
        #expect(await PasteTransaction.perform(loadContent: { throw CancellationError() }, destination: destination, using: environment) == .cancelled)
        environment.hasPermission = false
        var reads = 0
        #expect(await PasteTransaction.perform(loadContent: {
            reads += 1
            return .text("unused")
        }, destination: destination, using: environment) == .needsPermission)
        #expect(reads == 0 && environment.hides == 0 && environment.writes.isEmpty && environment.sentTo.isEmpty)
    }

}
