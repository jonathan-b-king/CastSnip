import CoreGraphics
import Foundation
import Testing
@testable import AutoEditChapterArt

/// Crops `tasks` images at once from Swift concurrency tasks, the way the app's chapter-art searches do, and returns
/// when all have finished. If they have not finished after `limit` seconds the process exits with a failure.
/// The limit runs on a thread of its own and ends the process with `_exit`: a limit set with a Dispatch timer
/// and `exit` did not end a stalled process.
private func cropAtOnce(tasks: Int, limit: Double = 30) async {
    Thread.detachNewThread { Thread.sleep(forTimeInterval: limit); _exit(EXIT_FAILURE) }
    await withTaskGroup(of: Void.self) { group in
        for n in 0..<tasks {
            group.addTask {
                let image = TestImages.make(width: 900, height: 600, subject: CGRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3), seed: UInt64(n + 1))
                _ = try? SquareCropper().square(image)
            }
        }
    }
}

/// `SquareCropper` blocks its thread inside Vision. These run in a child process each, so that a stalled pool
/// fails one test instead of hanging the whole run.
@Suite(.serialized) struct CropsAtOnceTests {
    @Test func oneFewerCropsThanCoresAllFinish() async {
        await #expect(processExitsWith: .success) {
            await cropAtOnce(tasks: max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        }
    }

    @Test func asManyCropsAsCoresAllFinish() async {
        await #expect(processExitsWith: .success) {
            await cropAtOnce(tasks: ProcessInfo.processInfo.activeProcessorCount)
        }
    }

    @Test func twiceAsManyCropsAsCoresAllFinish() async {
        await #expect(processExitsWith: .success) {
            await cropAtOnce(tasks: ProcessInfo.processInfo.activeProcessorCount * 2)
        }
    }
}
