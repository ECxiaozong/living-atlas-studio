import AtlasCore
import SwiftUI

/// One watcher per open presenter. Commit notifications and polling share a snapshot.
@MainActor final class TourHotWatcher {
  private var polling: Task<Void, Never>?
  private var reload: (() -> Void)?

  func start(store: AtlasStore, currentRoute: BoardTourRoute? = nil, onReset: @escaping () -> Void = {},
             onRouteChanged: @escaping (BoardTourRoute) -> Void) {
    stop()
    var previous = currentRoute ?? (try? store.boardTourRoute())
    reload = {
      do {
        let latest = try store.boardTourRoute()
        guard latest != previous else { return }
        previous = latest
        if let latest { onRouteChanged(latest) }
        else { onReset() }
      } catch {
        // A failed read is not a reset. Retry from the last good snapshot on the next tick.
      }
    }
    polling = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(1200)) }
        catch { return }
        guard !Task.isCancelled, let self else { return }
        self.hotReloadTourFromStore()
      }
    }
    // Reconcile changes made while the presenter was closed, using the same snapshot as polling.
    if currentRoute != nil { hotReloadTourFromStore() }
  }

  func hotReloadTourFromStore() { reload?() }

  func stop() {
    polling?.cancel()
    polling = nil
    reload = nil
  }

  deinit { polling?.cancel() }
}

extension MapOverview {
  /// Call on presenter changes (including dismissal), and stop the watcher on disappearance.
  func syncTourHotWatcher(_ watcher: TourHotWatcher) {
    guard presenter != nil else { watcher.stop(); return }
    watcher.start(store: store, currentRoute: boardTour?.route, onReset: {
      if presenter != nil { applyHotReloadedRoute(regionalTourRoute) }
    }) { latest in
      if presenter != nil { applyHotReloadedRoute(latest) }
    }
  }

  /// Forward the existing .atlasAgentCommitted receiver here. The sending handle may
  /// target another canvas in the same workspace, so always read this canvas's route.
  func handleTourCommit(_ note: Notification, watcher: TourHotWatcher? = nil) {
    guard note.name == .atlasAgentCommitted, store.sharesWorkspace(with: note.object as? AtlasStore),
      let method = note.userInfo?["method"] as? String,
      ["board.tour.set", "board.tour.reset", "blackboard.layout-problems"].contains(method) else { return }
    if let watcher, presenter != nil { watcher.hotReloadTourFromStore() }
    else { hotReloadTourFromStore() }
  }

  func hotReloadTourFromStore() {
    do {
      let latest = try store.boardTourRoute() ?? regionalTourRoute
      applyHotReloadedRoute(latest)
    } catch {
      // Keep the live tour intact while storage is temporarily unavailable.
    }
  }

  func applyHotReloadedRoute(_ latest: BoardTourRoute) {
    problems = blackboard.enabled ? latest.stops.filter { $0.fixedZoom == 1 } : []
    guard boardTour?.isTemporary == false, boardTour?.route != latest else { return }
    // replaceRoute captures the current ID and index before updating, including for an empty route.
    boardTour?.replaceRoute(latest)
    refreshPrompter()
  }
}
