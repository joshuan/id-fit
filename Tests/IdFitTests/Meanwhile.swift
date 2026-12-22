import Foundation
import Observation

/// Does something the moment a store gets busy with a long action.
///
/// Watching for that moment in a loop misses it on a loaded machine, where the
/// action can come and go between two looks. The change itself is observed
/// instead, and what is to be done queued right behind it — ahead of whatever
/// the action is still waiting for.
@MainActor
func once(_ isBusy: @escaping @MainActor () -> Bool, _ meanwhile: @escaping @MainActor () -> Void) {
    withObservationTracking {
        _ = isBusy()
    } onChange: {
        Task { @MainActor in meanwhile() }
    }
}
