import Foundation
import Observation

/// Looking for documents on scans, one pass at a time, and what the passes
/// have found.
///
/// Only the looking lives here. What a finding does to a page is the page's
/// own rule (`Page.adopt`), and whether it is still welcome is the store's to
/// say, since only the store knows what the user has done meanwhile.
@MainActor @Observable
final class EdgeDetection {
    typealias Finding = (id: UUID, detection: DetectedDocument)

    var isRunning: Bool { run != nil }

    /// The pass under way. A new one, or a cancellation, puts another in its
    /// place, and the old one then finds itself out of date.
    private var run: UUID?
    @ObservationIgnored private var task: Task<[Finding], Never>?
    /// Corners found by detection, kept even when straightening is off so the
    /// switch can be flipped without analysing everything again.
    @ObservationIgnored private var quads: [UUID: DocumentQuad] = [:]
    /// Pages the user has taken back from the pass under way.
    @ObservationIgnored private var dismissed: Set<UUID> = []

    /// Analyses these pages' scans. Nil when the pass was cancelled, or another
    /// one took its place, before it could finish.
    func look(at pages: [Page], in folder: URL) async -> [Finding]? {
        cancel()
        let id = UUID()
        run = id
        dismissed.removeAll()
        defer { if run == id { run = nil } }

        let task = Task.detached(priority: .utility) {
            var found: [Finding] = []
            for page in pages {
                if Task.isCancelled { break }
                if let detection = DocumentEdgeDetector.detect(for: page.source, in: folder) {
                    found.append((page.id, detection))
                }
            }
            return found
        }
        self.task = task
        let found = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, run == id else { return nil }
        return found
    }

    func cancel() {
        task?.cancel()
        task = nil
        run = nil
    }

    // MARK: - Corners

    func quad(for id: UUID) -> DocumentQuad? { quads[id] }

    func remember(_ quad: DocumentQuad?, for id: UUID) { quads[id] = quad }

    func forget(_ id: UUID) { quads[id] = nil }

    func forgetAll() {
        cancel()
        quads.removeAll()
    }

    /// Turns down whatever is known about a page, and whatever the pass under
    /// way still finds out.
    func dismiss(_ id: UUID) {
        dismissed.insert(id)
        forget(id)
    }

    func isDismissed(_ id: UUID) -> Bool { dismissed.contains(id) }
}
