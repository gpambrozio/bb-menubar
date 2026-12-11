import Testing
@testable import BBIconCore

struct BucketTests {
    // MARK: - Inclusion

    @Test(
        "archived, deleted, and hidden threads are left out everywhere",
        arguments: [
            (thread(archivedAt: 1), false),
            (thread(deletedAt: 1), false),
            (thread(visibility: "hidden"), false),
            (thread(), true),
        ]
    )
    func isIncluded(_ row: ThreadRow, _ expected: Bool) {
        #expect(BucketRule.isIncluded(row) == expected)
    }

    // MARK: - Unread

    @Test(
        "a thread is unread exactly when bb's own read test fails",
        arguments: [
            // Never opened: `lastReadAt ?? 0` is before any attention.
            (nil, 1, true),
            (2, 1, false),
            // Equal is read, because bb's test is `>=`.
            (1, 1, false),
            (1, 2, true),
        ] as [(Double?, Double, Bool)]
    )
    func isUnread(lastReadAt: Double?, latestAttentionAt: Double, expected: Bool) {
        let row = thread(lastReadAt: lastReadAt, latestAttentionAt: latestAttentionAt)
        #expect(BucketRule.isUnread(row) == expected)
    }

    // MARK: - Bucket

    /// One row of the spec's bucket table, named so a failure says which rule broke.
    struct BucketCase: Sendable, CustomTestStringConvertible {
        let name: String
        let row: ThreadRow
        let expected: ThreadBucket

        var testDescription: String { name }
    }

    // `thread()` defaults to read; a thread never opened is unread.
    private static let unread: Double? = nil

    static let bucketCases: [BucketCase] = [
        BucketCase(
            name: "a pending interaction outranks an unread error",
            row: thread(status: .error, lastReadAt: unread, pending: true),
            expected: .needsInput
        ),
        BucketCase(name: "unread error", row: thread(status: .error, lastReadAt: unread), expected: .failed),
        BucketCase(name: "read error", row: thread(status: .error), expected: .done),
        BucketCase(name: "unread idle", row: thread(status: .idle, lastReadAt: unread), expected: .readyToReview),
        BucketCase(name: "read idle", row: thread(status: .idle), expected: .done),
        BucketCase(name: "starting", row: thread(status: .starting), expected: .working),
        BucketCase(name: "active", row: thread(status: .active), expected: .working),
        BucketCase(name: "stopping", row: thread(status: .stopping), expected: .working),
        BucketCase(name: "pending status", row: thread(status: .pending), expected: .working),
        BucketCase(
            name: "read idle with a background command",
            row: thread(status: .idle, activity: ThreadActivity(activeBackgroundCommandCount: 1)),
            expected: .working
        ),
        BucketCase(
            name: "unread idle with busy activity is ready to review, because rule 3 precedes rule 4",
            row: thread(status: .idle, lastReadAt: unread, activity: ThreadActivity(activePlanModeCount: 1)),
            expected: .readyToReview
        ),
        BucketCase(
            name: "active while its machine is offline stays working",
            row: thread(status: .active, runtime: offline),
            expected: .working
        ),
        BucketCase(
            name: "a pending interaction on an offline machine still needs input",
            row: thread(status: .active, pending: true, runtime: offline),
            expected: .needsInput
        ),
    ]

    @Test("each thread lands in the first bucket whose rule matches", arguments: bucketCases)
    func bucket(_ testCase: BucketCase) {
        #expect(BucketRule.bucket(for: testCase.row) == testCase.expected)
    }

    // MARK: - Running now

    @Test(
        "a working thread runs now unless the only thing running is on an offline machine",
        arguments: [
            (thread(status: .active), true),
            (thread(status: .active, runtime: ThreadRuntime(displayStatus: "active")), true),
            (thread(status: .starting), true),
            (thread(status: .pending), true),
            (thread(status: .active, runtime: offline), false),
            // bb's own rule still counts background activity as working.
            (thread(status: .active, activity: ThreadActivity(activeWorkflowCount: 1), runtime: offline), true),
            (thread(status: .idle, activity: ThreadActivity(activeBackgroundAgentCount: 1)), true),
            (thread(status: .idle), false),
            // A display status this build does not know changes nothing.
            (thread(status: .active, runtime: ThreadRuntime(displayStatus: "hibernating")), true),
        ]
    )
    func isRunningNow(_ row: ThreadRow, _ expected: Bool) {
        #expect(BucketRule.isRunningNow(row) == expected)
    }

    @Test("only a provisioning failure marks a thread as failed during setup", arguments: [
        (ThreadRuntime.unknown, false),
        (ThreadRuntime(displayStatus: "error"), false),
        (ThreadRuntime(displayStatus: "provisioning"), false),
        (ThreadRuntime(displayStatus: "error", failure: "quota"), false),
        (ThreadRuntime(displayStatus: "error", failure: "Provisioning"), false),
        (ThreadRuntime(displayStatus: "error", failure: "provisioning"), true),
    ])
    func failedDuringSetup(_ runtime: ThreadRuntime, _ expected: Bool) {
        #expect(BucketRule.failedDuringSetup(thread(status: .error, runtime: runtime)) == expected)
    }

    @Test("only waiting-for-host marks a thread's machine offline", arguments: [
        (ThreadRuntime.unknown, false),
        (ThreadRuntime(displayStatus: "active"), false),
        (ThreadRuntime(displayStatus: "provisioning"), false),
        (ThreadRuntime(displayStatus: "Waiting-For-Host"), false),
        (offline, true),
    ])
    func isWaitingForHost(_ runtime: ThreadRuntime, _ expected: Bool) {
        #expect(BucketRule.isWaitingForHost(thread(status: .active, runtime: runtime)) == expected)
    }

    // MARK: - List order

    @Test("rows sort by attention, newest first")
    func attentionDescending() {
        let newer = thread("thr_b", latestAttentionAt: 5)
        let older = thread("thr_a", latestAttentionAt: 3)
        #expect(BucketRule.listOrder(newer, older))
        #expect(!BucketRule.listOrder(older, newer))
    }

    @Test("equal attention falls back to creation, newest first")
    func createdAtBreaksTies() {
        let newer = thread("thr_b", latestAttentionAt: 5, createdAt: 4)
        let older = thread("thr_a", latestAttentionAt: 5, createdAt: 2)
        #expect(BucketRule.listOrder(newer, older))
        #expect(!BucketRule.listOrder(older, newer))
    }

    @Test("equal attention and creation fall back to id, ascending")
    func idBreaksTies() {
        let first = thread("thr_a", latestAttentionAt: 5, createdAt: 4)
        let second = thread("thr_b", latestAttentionAt: 5, createdAt: 4)
        #expect(BucketRule.listOrder(first, second))
        #expect(!BucketRule.listOrder(second, first))
        // Strict: a row never sorts before itself.
        #expect(!BucketRule.listOrder(first, first))
    }

    @Test("an active thread comes before any other status, whatever its attention", arguments: [
        ThreadStatus.starting, .stopping, .pending, .idle, .error,
    ])
    func activeFirst(_ other: ThreadStatus) {
        let active = thread("thr_b", status: .active, latestAttentionAt: 1, createdAt: 1)
        let rest = thread("thr_a", status: other, latestAttentionAt: 9, createdAt: 9)
        #expect(BucketRule.listOrder(active, rest))
        #expect(!BucketRule.listOrder(rest, active))
    }

    @Test("active threads sort by creation, newest first, not by attention")
    func activeByCreatedAt() {
        // The older thread started a new turn, so its attention is newer.
        let newer = thread("thr_b", status: .active, latestAttentionAt: 3, createdAt: 5)
        let older = thread("thr_a", status: .active, latestAttentionAt: 8, createdAt: 2)
        #expect(BucketRule.listOrder(newer, older))
        #expect(!BucketRule.listOrder(older, newer))
    }

    /// (parent, statusChangedAt, latestAttentionAt, expected sort time), as
    /// bb 0.52.0's `latestSortActivityAt` gives a child and a root.
    private static let sortTimeCases: [(String?, Double?, Double, Double)] = [
        // A root sorts by attention alone, whatever its status change.
        (nil, nil, 5, 5),
        (nil, 9, 5, 5),
        (nil, 2, 5, 5),
        // A child sorts by the later of the two.
        ("thr_p", 9, 5, 9),
        ("thr_p", 2, 5, 5),
        ("thr_p", 5, 5, 5),
        // A child from a bb that sends no status change time.
        ("thr_p", nil, 5, 5),
    ]

    @Test("a non-active row's sort time is bb's for its level", arguments: sortTimeCases)
    func sortActivityAt(_ testCase: (String?, Double?, Double, Double)) {
        let (parent, changed, attention, expected) = testCase
        let row = thread(latestAttentionAt: attention, parentThreadId: parent, statusChangedAt: changed)
        #expect(BucketRule.sortActivityAt(row) == expected)
    }

    @Test("a child that just finished sorts above an older sibling that needed attention later")
    func finishedChildRises() {
        // The finished child's attention is older, but its status changed last.
        let finished = thread("thr_b", latestAttentionAt: 3, createdAt: 1, parentThreadId: "thr_p", statusChangedAt: 8)
        let sibling = thread("thr_a", latestAttentionAt: 5, createdAt: 2, parentThreadId: "thr_p", statusChangedAt: 5)
        #expect(BucketRule.listOrder(finished, sibling))
        #expect(!BucketRule.listOrder(sibling, finished))
    }

    @Test("a root does not rise on its status change")
    func rootIgnoresStatusChange() {
        let root = thread("thr_b", latestAttentionAt: 3, createdAt: 1, statusChangedAt: 8)
        let other = thread("thr_a", latestAttentionAt: 5, createdAt: 2)
        #expect(BucketRule.listOrder(other, root))
        #expect(!BucketRule.listOrder(root, other))
    }

    @Test("a child's status change does not lift it above active threads")
    func childStaysBelowActive() {
        let active = thread("thr_b", status: .active, latestAttentionAt: 1, createdAt: 1)
        let child = thread("thr_a", latestAttentionAt: 1, createdAt: 9, parentThreadId: "thr_p", statusChangedAt: 99)
        #expect(BucketRule.listOrder(active, child))
        #expect(!BucketRule.listOrder(child, active))
    }

    @Test("a mixed section of roots and children has one strict order", arguments: [
        [
            thread("thr_c", latestAttentionAt: 4, createdAt: 3, parentThreadId: "thr_p", statusChangedAt: 6),
            thread("thr_r", latestAttentionAt: 6, createdAt: 1, statusChangedAt: 9),
            thread("thr_a", latestAttentionAt: 5, createdAt: 2),
            thread("thr_d", latestAttentionAt: 5, createdAt: 2, parentThreadId: "thr_p"),
        ],
    ])
    func mixedSectionIsStrict(_ rows: [ThreadRow]) {
        // Sort keys: thr_c 6, thr_r 6 (root: attention only), thr_a 5, thr_d 5.
        // Ties fall back to creation, then id.
        let expected = ["thr_c", "thr_r", "thr_a", "thr_d"]
        #expect(rows.sorted(by: BucketRule.listOrder).map(\.id) == expected)
        #expect(rows.reversed().sorted(by: BucketRule.listOrder).map(\.id) == expected)
        for a in rows {
            #expect(!BucketRule.listOrder(a, a))
            for b in rows where a.id != b.id {
                #expect(BucketRule.listOrder(a, b) != BucketRule.listOrder(b, a))
            }
        }
    }

    @Test("active threads created together fall back to id, ascending")
    func activeIdBreaksTies() {
        let first = thread("thr_a", status: .active, latestAttentionAt: 1, createdAt: 4)
        let second = thread("thr_b", status: .active, latestAttentionAt: 9, createdAt: 4)
        #expect(BucketRule.listOrder(first, second))
        #expect(!BucketRule.listOrder(second, first))
    }
}
