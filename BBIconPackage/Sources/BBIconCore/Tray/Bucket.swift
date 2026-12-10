import Foundation

/// The five sections of the menu, in section order, which is also icon
/// priority: the first non-empty one draws the tray glyph. bb has no status
/// buckets of its own, so these are Paseo Icon's, kept name for name.
public enum ThreadBucket: String, CaseIterable, Sendable {
    case needsInput
    case failed
    case readyToReview
    case working
    case done
}

/// The one place this app derives state from bb's rows. bb resolves its own
/// per-thread indicator only for plugin UI, never over the HTTP API, so the
/// rule is copied from the spec's table and tested row by row.
public enum BucketRule {
    /// Archived, deleted, and hidden threads are left out everywhere,
    /// counts included.
    public static func isIncluded(_ t: ThreadRow) -> Bool {
        t.archivedAt == nil && t.deletedAt == nil && t.visibility != "hidden"
    }

    /// The negation of bb 0.52.0's read test,
    /// `(e.lastReadAt??0)>=e.latestAttentionAt`. A thread never opened has no
    /// `lastReadAt` and reads as unread; equal timestamps read as read.
    public static func isUnread(_ t: ThreadRow) -> Bool {
        (t.lastReadAt ?? 0) < t.latestAttentionAt
    }

    /// First match wins, in the spec's order. Rule 3 precedes rule 4, so an
    /// unread idle thread is ready to review even while background work runs.
    public static func bucket(for t: ThreadRow) -> ThreadBucket {
        if t.hasPendingInteraction { return .needsInput }
        if t.status == .error && isUnread(t) { return .failed }
        if t.status == .idle && isUnread(t) { return .readyToReview }
        if isRunning(t.status) || t.activity.isBusy { return .working }
        // Idle-and-read and error-and-read both land here.
        return .done
    }

    /// The thread's machine is offline: bb keeps its `status` at `active`
    /// until the machine reconnects, but nothing runs for it meanwhile. It
    /// stays in Working by rule 4, and its row says the machine is offline.
    public static func isWaitingForHost(_ t: ThreadRow) -> Bool {
        t.runtime.isWaitingForHost
    }

    /// The thread failed before its agent could start, because its
    /// environment was never created (bb 0.51's `runtime.failure` of
    /// `"provisioning"`). Its Failed row says so.
    public static func failedDuringSetup(_ t: ThreadRow) -> Bool {
        t.runtime.isProvisioningFailure
    }

    /// Whether a Working thread is running something now, which is what lets
    /// it draw the Working glyph. bb 0.52.0's own rule
    /// (`RUNNING_RUNTIME_STATUSES` and `isThreadWorking` in the Plugin SDK's
    /// `thread-status.ts`) counts a thread as working when its runtime is
    /// running or it has background activity, and does not count
    /// `waiting-for-host` as running. So a thread waiting for its machine
    /// draws the glyph only through its activity counts.
    public static func isRunningNow(_ t: ThreadRow) -> Bool {
        (isRunning(t.status) && !isWaitingForHost(t)) || t.activity.isBusy
    }

    /// bb's list order, copied from `compareStandardThreads` and
    /// `latestSortActivityAt` in bb 0.52.0's
    /// `plugins/thread-list/app/model/project-thread-groups.ts` (bb #8027).
    /// `active` threads come first, newest `createdAt` first, so a thread that
    /// starts a new turn keeps its place. Every other thread follows by its
    /// `sortActivityAt` descending, then `createdAt` descending. `id` ascending
    /// breaks any remaining tie, so every pair of distinct rows has one order.
    /// Working mixes `active` with `starting`, `stopping`, `pending`, and idle
    /// threads with background work, so the first step matters there. A strict
    /// order, usable directly with `sorted(by:)`.
    public static func listOrder(_ a: ThreadRow, _ b: ThreadRow) -> Bool {
        let aIsActive = a.status == .active
        let bIsActive = b.status == .active
        if aIsActive != bIsActive { return aIsActive }
        if !aIsActive {
            let aKey = sortActivityAt(a)
            let bKey = sortActivityAt(b)
            if aKey != bKey { return aKey > bKey }
        }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.id < b.id
    }

    /// A non-active row's sort time. bb compares a child thread with its
    /// siblings by `max(latestAttentionAt, statusChangedAt)`, because a child
    /// that finishes cleanly leaves `latestAttentionAt` alone and would
    /// otherwise sink below older siblings; a root sorts by `latestAttentionAt`
    /// alone. bb never compares a child with a root, but bb Icon's sections
    /// mix them, so each row keeps the key bb gives its own level: one key per
    /// row, which keeps the order strict. A child with no `statusChangedAt`
    /// (a bb before 0.51) sorts by `latestAttentionAt`.
    static func sortActivityAt(_ t: ThreadRow) -> Double {
        guard t.parentThreadId != nil, let changed = t.statusChangedAt else { return t.latestAttentionAt }
        return max(t.latestAttentionAt, changed)
    }

    private static func isRunning(_ status: ThreadStatus) -> Bool {
        switch status {
        case .starting, .active, .stopping, .pending: true
        case .idle, .error: false
        }
    }
}
