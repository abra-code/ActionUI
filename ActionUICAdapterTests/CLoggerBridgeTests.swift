// ActionUICAdapterTests/CLoggerBridgeTests.swift

import XCTest
import Foundation
import ActionUI
import ActionUICAdapter
import ActionUICAdapterHeaders

// What the C logger callback saw. The callback is a C function and captures nothing, so it
// writes here; the lock is for the wrong case, a call on another thread.
private final class LoggerRecord: @unchecked Sendable {
    static let shared = LoggerRecord()
    private let lock = NSLock()
    private var entries: [(message: String, onMainThread: Bool)] = []

    func add(_ message: String, onMainThread: Bool) {
        lock.lock()
        entries.append((message, onMainThread))
        lock.unlock()
    }

    func entries(with marker: String) -> [(message: String, onMainThread: Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return entries.filter { $0.message.contains(marker) }
    }
}

@MainActor
final class CLoggerBridgeTests: XCTestCase {
    private var savedLogger: (any ActionUILogger)!

    override func setUp() async throws {
        savedLogger = ActionUIModel.shared.logger
        actionUISetLogger { message, _ in
            guard let message else { return }
            LoggerRecord.shared.add(String(cString: message), onMainThread: Thread.isMainThread)
        }
    }

    override func tearDown() async throws {
        actionUISetLogger(nil)
        ActionUIModel.shared.logger = savedLogger
    }

    // The main thread's own messages arrive at once, inside the call.
    func testAMessageLoggedOnTheMainThreadArrivesAtOnce() {
        let marker = "main-\(UUID().uuidString)"
        ActionUIModel.shared.logger.log(marker, .info)

        let seen = LoggerRecord.shared.entries(with: marker)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.onMainThread, true)
    }

    // The remote server logs from its connection queues: the callback must still run on the
    // main thread, and only there.
    func testAMessageLoggedOnAnotherThreadArrivesOnTheMainThread() async {
        let marker = "background-\(UUID().uuidString)"
        let logger = ActionUIModel.shared.logger
        let logged = expectation(description: "logged on a background queue")
        DispatchQueue.global().async {
            XCTAssertFalse(Thread.isMainThread)
            logger.log(marker, .warning)
            logged.fulfill()
        }
        await fulfillment(of: [logged], timeout: 5)
        // The message waits in the main queue: let the queue run.
        let delivered = expectation(description: "the main queue ran")
        DispatchQueue.main.async { delivered.fulfill() }
        await fulfillment(of: [delivered], timeout: 5)

        let seen = LoggerRecord.shared.entries(with: marker)
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.onMainThread, true)
    }

    // A message that waited in the main queue does not reach a logger cleared in the meantime.
    func testAWaitingMessageIsDroppedWhenTheLoggerIsCleared() {
        let marker = "cleared-\(UUID().uuidString)"
        let logger = ActionUIModel.shared.logger
        // Hold the main thread (this test runs on it) until the background thread has logged,
        // then clear the logger before the main queue can deliver.
        let logged = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            logger.log(marker, .warning)
            logged.signal()
        }
        logged.wait()
        actionUISetLogger(nil)

        let delivered = expectation(description: "the main queue ran")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 5)

        XCTAssertTrue(LoggerRecord.shared.entries(with: marker).isEmpty)
    }
}
