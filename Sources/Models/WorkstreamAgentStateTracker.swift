// ABOUTME: Per-workstream Claude agent roster derived from lifecycle hook events.
// ABOUTME: Tracks main + subagent runs (activity, stalls) and background tasks for the sidebar UI.

import AppKit
import Foundation
import os

private let logger = Logger(subsystem: "factoryfloor", category: "agent-state")

/// Tracks the live agent runs in each workstream.
///
/// State transitions are driven by hook events (`UserPromptSubmit` / `Stop`,
/// `PreToolUse` / `PostToolUse`, `SubagentStart` / `SubagentStop`). A run is
/// created when its agent spawns and removed when its stop hook arrives, so
/// the roster mirrors what Claude Code reports. The only timer is the stall
/// sweep: a run that stops emitting events while supposedly working flips to
/// `.stalled`, and a silent subagent (stop hook lost) is eventually reaped.
///
/// The high-level `AgentRunState` (driving the sidebar row dot) is kept in
/// sync alongside the roster.
@MainActor
final class WorkstreamAgentStateTracker: ObservableObject {
    static let shared = WorkstreamAgentStateTracker()

    enum NeedsReason: Equatable {
        case justFinished
        case permission
    }

    enum AgentRunState: Equatable {
        case idle
        case working
        /// Main agent is compacting its context (`PreCompact` → `PostCompact`).
        case compacting
        /// No hook events for a while although the turn hasn't ended.
        case stalled
        case needsAttention(NeedsReason)
    }

    /// One live agent (main or subagent) inside a workstream.
    struct AgentRun: Identifiable, Equatable {
        enum RunState: Equatable {
            case working
            case stalled
        }

        /// Claude's agent id ("main" or a subagent id).
        let id: String
        /// Display name ("Claude"/"OpenCode" or the subagent type). Mutable:
        /// later events may refine it once the harness reports the agent type.
        var name: String
        let palette: Int
        /// False for delegated subagents. Var, not let: a child's first event
        /// can be a tool_start (creating a provisional main-flagged run)
        /// before its session_created lands and reclassifies it.
        var isMain: Bool
        /// Per-type occurrence slot: the lowest index not held by a live
        /// same-type run at creation. Drives sprite-set cycling in the roster
        /// (sprite shown is `variantIndex % setCount`).
        let variantIndex: Int
        var state: RunState
        /// What the agent is doing right now, e.g. "Editing Foo.swift".
        var activity: String?
        /// Model backing the run when the harness reports one.
        var model: String?
        /// Per-run context figures when the harness reports them directly
        /// (e.g. OpenCode child sessions via agent_info).
        var contextUsedTokens: Int?
        var contextLimitTokens: Int?
        /// Short task description the harness attaches to delegated subagents
        /// (OpenCode subtask parts); rendered as a roster subtitle. Kept out of
        /// `name` so sprite selection keeps keying off the agent type.
        var taskDescription: String?
        /// True while this run blocks on user input (permission prompt or
        /// question tool). Waiting runs never sweep to stalled, and any live
        /// waiter suppresses the row-level stall promotion.
        var isWaitingForUser: Bool = false
        /// True while the run compacts its context. Compaction is silent
        /// like a running tool, so it gets the in-flight cutoff.
        var isCompacting: Bool = false
        /// Var: a new user prompt restarts the main run's elapsed clock.
        var startedAt: Date
        var lastEventAt: Date
    }

    /// A Claude background shell or monitor. It outlives the turn that started
    /// it, so it lives in its own list instead of the roster.
    struct BackgroundTask: Identifiable, Equatable {
        enum Kind { case shell, monitor }

        /// Claude's task id.
        let id: String
        let kind: Kind
        let label: String
        let command: String?
        let startedAt: Date
        /// Main session transcript, scanned for the task's completion notification.
        let transcriptPath: String
        /// Agent that started the task ("main" or a subagent id).
        let ownerAgentID: String
        /// Claude kills the task, unannounced, when its owner finishes.
        let endsWithOwner: Bool
        /// Transcript filename without its extension, which is Claude's `session_id`.
        var sessionID: String {
            URL(fileURLWithPath: transcriptPath).deletingPathExtension().lastPathComponent
        }
    }

    /// Context-window consumption of a workstream's main session.
    struct ContextUsage: Equatable {
        let usedTokens: Int
        let limitTokens: Int
        var fraction: Double {
            limitTokens > 0 ? Double(usedTokens) / Double(limitTokens) : 0
        }
    }

    /// Silence after which a working run with no tool in flight is stalled.
    static let stallThreshold: TimeInterval = 300
    /// Silence after which a non-waiting subagent is presumed gone (its stop
    /// hook was lost) and swept out of the roster.
    static let reapThreshold: TimeInterval = 120
    /// A run mid-tool or compacting is silent until it returns (builds and
    /// tests routinely exceed 2 min; Claude's Bash tool allows up to 10), so
    /// it is reaped or stalled only after this.
    static let reapThresholdInFlight: TimeInterval = 600
    private static let sweepInterval: TimeInterval = 15
    private static let contextReadInterval: TimeInterval = 5

    @Published private(set) var states: [UUID: AgentRunState] = [:] {
        didSet {
            let now = Date()
            var next: [UUID: Date] = [:]
            for (id, state) in states {
                if case .needsAttention = state { next[id] = waitingSince[id] ?? now }
            }
            waitingSince = next
        }
    }
    /// When each workstream started needing the user. Kept across Done →
    /// permission so the row keeps its place in `waitingQueue`.
    private(set) var waitingSince: [UUID: Date] = [:]
    @Published private(set) var rosters: [UUID: [AgentRun]] = [:]
    /// Workstreams that have seen harness activity during this app launch.
    /// In-memory only by design ("part of my work today").
    @Published private(set) var liveSessionIDs: Set<UUID> = []
    /// Latest known context-window usage for each workstream's MAIN session.
    @Published private(set) var contextUsage: [UUID: ContextUsage] = [:]
    /// Live background shells and monitors per workstream. Never holds empty arrays.
    @Published private(set) var backgroundTasks: [UUID: [BackgroundTask]] = [:]

    /// Byte offset per watched transcript up to which completion
    /// notifications have been scanned.
    private var transcriptScanOffsets: [String: UInt64] = [:]
    private var lastContextReadAt: [UUID: Date] = [:]
    /// Harness session currently tracked per workstream (OpenCode `session_id`).
    /// A new conversation in the same worktree must reset roster and context
    /// instead of mixing with the previous session's figures.
    private var currentSessionIDs: [UUID: String] = [:]
    /// Claude transcript path currently tracked per workstream. A different
    /// path mid-stream means a second Claude session in the same worktree.
    private var currentTranscriptPaths: [UUID: String] = [:]

    /// Resolves a Claude `project_dir` payload to the matching workstream UUID.
    /// Set by `ContentView` whenever the project list changes.
    var workstreamLookup: ((String) -> UUID?)?

    /// Currently selected workstream. A turn that ends while it is selected
    /// and the app is in front goes straight to `.idle`; otherwise it stays
    /// Done until the row has been on screen for `seenDelay`.
    var currentSelection: UUID? {
        didSet { scheduleSeen() }
    }

    /// Whether the app is frontmost. Injectable so tests don't depend on the host app.
    var isAppActive: @MainActor () -> Bool = { NSApp.isActive }
    /// How long a Done row must stay selected, with the app in front, to count as seen.
    var seenDelay: TimeInterval = 3

    private var sweepTimer: Timer?
    private var seenTimer: Timer?

    private init() {
        // Coming back to the app restarts the seen clock for the selected row.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleSeen()
            }
        }
    }

    // MARK: - Public API

    func state(for id: UUID) -> AgentRunState {
        states[id] ?? .idle
    }

    /// Live agent runs for a workstream, main agent first.
    func runs(for id: UUID) -> [AgentRun] {
        rosters[id] ?? []
    }

    /// Live background tasks for a workstream, in start order.
    func backgroundTasks(for id: UUID) -> [BackgroundTask] {
        backgroundTasks[id] ?? []
    }

    /// Number of live agent runs (main + subagents).
    func activeRunCount(for id: UUID) -> Int {
        rosters[id]?.count ?? 0
    }

    /// Clears the `.justFinished` blue state. Permission state is preserved
    /// because it still blocks Claude even after the user has looked at the row.
    func markSeen(workstreamID: UUID) {
        if case .needsAttention(.justFinished) = states[workstreamID] {
            states[workstreamID] = .idle
        }
    }

    /// Starts the seen clock for the selected workstream: after `seenDelay`
    /// with the same selection and the app still in front, its Done clears.
    private func scheduleSeen() {
        seenTimer?.invalidate()
        seenTimer = nil
        guard let wsID = currentSelection, isAppActive() else { return }
        let timer = Timer(timeInterval: seenDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.currentSelection == wsID, self.isAppActive() else { return }
                self.markSeen(workstreamID: wsID)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        seenTimer = timer
    }

    /// Workstreams that are Done or waiting for approval (the Dock badge).
    var attentionCount: Int {
        states.values.filter { if case .needsAttention = $0 { true } else { false } }.count
    }

    /// Workstreams that need the user, oldest wait first (uuid breaks ties).
    var waitingQueue: [UUID] {
        waitingSince.sorted { ($0.value, $0.key.uuidString) < ($1.value, $1.key.uuidString) }.map(\.key)
    }

    /// The entry after `current` in `queue`, wrapping around; the first entry
    /// when `current` isn't queued. Nil only for an empty queue.
    nonisolated static func nextWaiting(in queue: [UUID], after current: UUID?) -> UUID? {
        guard let index = current.flatMap(queue.firstIndex(of:)) else { return queue.first }
        return queue[(index + 1) % queue.count]
    }

    /// Reasons for workstreams that newly need attention between two state
    /// snapshots. A state that didn't change (a repeated prompt) doesn't count.
    static func newlyRaised(from old: [UUID: AgentRunState], to new: [UUID: AgentRunState]) -> [NeedsReason] {
        new.compactMap { id, state in
            guard case let .needsAttention(reason) = state, old[id] != state else { return nil }
            return reason
        }
    }

    /// True while the workstream has seen harness activity this app launch.
    func hasLiveSession(for id: UUID) -> Bool {
        liveSessionIDs.contains(id)
    }

    /// Context usage of the workstream's main session, regardless of harness:
    /// prefers the transcript-derived figure (Claude Code), falling back to
    /// the per-run totals the harness reported (OpenCode `agent_info`).
    /// Returns nil while no main run is live or nothing has been reported yet.
    func mainContextUsage(for id: UUID) -> ContextUsage? {
        if let rowLevel = contextUsage[id] { return rowLevel }
        guard let main = rosters[id]?.first(where: { $0.isMain }),
              let used = main.contextUsedTokens,
              let limit = main.contextLimitTokens,
              limit > 0 else { return nil }
        return ContextUsage(usedTokens: used, limitTokens: limit)
    }

    /// Drops all tracked state for a workstream (called when it is removed).
    /// A `sessionTranscript` keeps the background tasks of other Claude
    /// sessions in the worktree and drops only that session's.
    func clear(workstreamID: UUID, sessionTranscript: String? = nil) {
        states.removeValue(forKey: workstreamID)
        rosters.removeValue(forKey: workstreamID)
        liveSessionIDs.remove(workstreamID)
        contextUsage.removeValue(forKey: workstreamID)
        lastContextReadAt.removeValue(forKey: workstreamID)
        currentSessionIDs.removeValue(forKey: workstreamID)
        currentTranscriptPaths.removeValue(forKey: workstreamID)
        if let sessionTranscript {
            removeBackgroundTasks(wsID: workstreamID) { $0.transcriptPath == sessionTranscript }
        } else {
            backgroundTasks.removeValue(forKey: workstreamID)
        }
        pruneScanOffsets()
    }

    /// Clears every tracked state. Used by tests to isolate cases.
    func resetForTesting() {
        states.removeAll()
        rosters.removeAll()
        liveSessionIDs.removeAll()
        contextUsage.removeAll()
        lastContextReadAt.removeAll()
        currentSessionIDs.removeAll()
        currentTranscriptPaths.removeAll()
        backgroundTasks.removeAll()
        transcriptScanOffsets.removeAll()
        workstreamLookup = nil
        isAppActive = { NSApp.isActive }
        seenDelay = 3
        currentSelection = nil
    }

    /// Backdates a run's timestamps. Used by stall sweep unit tests.
    func _backdateRun(agentId: String, workstreamID: UUID, lastEventAt: Date, startedAt: Date? = nil) {
        guard var list = rosters[workstreamID],
              let idx = list.firstIndex(where: { $0.id == agentId }) else { return }
        list[idx].lastEventAt = lastEventAt
        if let startedAt {
            list[idx].startedAt = startedAt
        }
        rosters[workstreamID] = list
    }

    /// Aggressive path normalization: resolves symlinks (e.g. `/private/var` ↔ `/var`)
    /// in addition to the `.standardized` collapse. Hook payloads and stored
    /// `worktreePath`s have come through different code paths and may differ in
    /// symlink form.
    static func normalize(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardized.path
    }

    // MARK: - Event Handling

    func handle(projectDir: String, event: AgentEvent) {
        guard let lookup = workstreamLookup, let wsID = lookup(projectDir) else {
            // Common: Claude sessions running outside any tracked workstream.
            logger.debug("No workstream match for projectDir: \(projectDir, privacy: .public)")
            return
        }
        // Session over: nothing in it is live anymore, including children
        // whose stop hooks never fired. Hooks are global, so another session's
        // background tasks in the worktree survive.
        if event.type == .agentSessionEnded {
            clear(workstreamID: wsID, sessionTranscript: event.transcriptPath)
            return
        }
        // Background tasks outlive turns, so they never touch the roster or row state.
        if event.type == .backgroundTaskStarted || event.type == .backgroundTaskEnded {
            ensureSweepTimer()
            updateBackgroundTasks(wsID: wsID, event: event)
            return
        }
        // Esc interrupts a turn without a Stop hook; Claude's idle_prompt
        // notification is the only end-of-turn signal left. Without a live
        // main run (Stop already handled) or with main blocked on a prompt,
        // it just proves liveness below.
        if event.type == .agentStatus, event.status == "idleNotification", event.agentId == "main",
           rosters[wsID]?.contains(where: { $0.isMain && !$0.isWaitingForUser }) == true
        {
            handle(projectDir: projectDir, event: .idle(agentId: "main", transcriptPath: event.transcriptPath, sessionID: event.sessionID))
            return
        }

        ensureSweepTimer()
        liveSessionIDs.insert(wsID)
        detectSessionSwitch(wsID: wsID, event: event)
        updateRoster(wsID: wsID, event: event)
        if event.type == .agentRemoved {
            // A synchronous subagent's background commands die with it, and no
            // completion notification follows.
            removeBackgroundTasks(wsID: wsID) { $0.endsWithOwner && $0.ownerAgentID == event.agentId }
        }
        // Permission/question prompts block forward progress no matter which
        // run asked — a subagent waiting on input still needs the user to act,
        // so any live waiter raises row-level attention (decision: option A).
        if event.type == .agentStatus, event.status == "permissionRequired" {
            states[wsID] = .needsAttention(.permission)
        }
        if event.agentId == "main" {
            updateMainState(wsID: wsID, event: event)
            if let transcriptPath = event.transcriptPath {
                refreshContextUsage(wsID: wsID, transcriptPath: transcriptPath, force: event.type == .agentIdle)
            }
        } else if event.type == .agentToolDone || (event.type == .agentToolStart && event.tool != "respond") {
            // A child doing real work means the workstream is progressing even
            // if main went quiet. Row attention clears only once no live run
            // still waits on the user.
            if states[wsID] == .stalled {
                states[wsID] = .working
            }
            clearPermissionIfNoWaiters(wsID: wsID, event: event)
        }
    }

    /// Clears row-level permission attention after tool activity, unless some
    /// other live run is still waiting on the user.
    private func clearPermissionIfNoWaiters(wsID: UUID, event: AgentEvent) {
        guard case .needsAttention(.permission) = states[wsID] else { return }
        let stillWaiting = rosters[wsID]?.contains(where: { $0.isWaitingForUser }) ?? false
        if !stillWaiting {
            states[wsID] = .working
        }
    }

    /// Detects that the workstream's tracked conversation was replaced and
    /// resets to the new session so stale roster runs and context snapshots
    /// don't leak across sessions sharing one worktree.
    private func detectSessionSwitch(wsID: UUID, event: AgentEvent) {
        // Explicit harness signal (opencode `session_switched`) always wins.
        if event.type == .agentSessionSwitched, let sid = event.sessionID, !sid.isEmpty {
            // A switch target matching a live roster run is a misattributed
            // child session (e.g. a subagent prompt misread as a conversation
            // switch), never a new conversation — ignore it, don't wipe.
            if (rosters[wsID]?.contains(where: { $0.id == sid })) == true {
                logger.info("Session switch to live run \(sid, privacy: .public) in workstream \(wsID) — ignoring")
                return
            }
            if currentSessionIDs[wsID] != sid {
                logger.info("Session switched in workstream \(wsID) — resetting to new session")
                resetToNewSession(wsID: wsID, sessionID: sid)
                currentTranscriptPaths.removeValue(forKey: wsID)
            }
            return
        }
        // Implicit: a new user prompt carrying an unknown session id (e.g. a
        // resumed opencode session, which emits no session.created). Only
        // turn-start events trigger this — late stragglers from the previous
        // session (idle, tool_done, info) must never rewind the reset; the
        // scoped idle guard below drops those instead. Subagent runs carry
        // their own ids and must not trigger this either.
        if event.type == .agentWaiting, event.agentId == "main",
           let sid = event.sessionID, !sid.isEmpty {
            if let current = currentSessionIDs[wsID] {
                if current != sid {
                    // A new prompt on an unknown session usually means a
                    // resumed/switched conversation — but with live subagents
                    // it is more likely a misattributed straggler than a real
                    // switch, so preserve the roster and only repoint the
                    // tracked session + context. Explicit session_switched
                    // still performs the full reset above.
                    if (rosters[wsID]?.contains(where: { !$0.isMain })) == true {
                        logger.info("New harness session with live subagents in workstream \(wsID) — preserving roster")
                        currentSessionIDs[wsID] = sid
                        contextUsage.removeValue(forKey: wsID)
                        lastContextReadAt.removeValue(forKey: wsID)
                        currentTranscriptPaths.removeValue(forKey: wsID)
                    } else {
                        logger.info("New harness session in workstream \(wsID) — resetting to new session")
                        resetToNewSession(wsID: wsID, sessionID: sid)
                        currentTranscriptPaths.removeValue(forKey: wsID)
                    }
                }
            } else {
                currentSessionIDs[wsID] = sid
            }
        }
        // Claude side: a different transcript path mid-stream means another
        // Claude session in the same worktree. Drop the old snapshot (and the
        // read throttle, so the new file is read immediately) rather than
        // letting interleaved reads flicker the meter. The roster is left
        // alone — concurrent Claudes share the main run and can't be split.
        if event.agentId == "main", let path = event.transcriptPath, !path.isEmpty {
            if let current = currentTranscriptPaths[wsID] {
                if current != path {
                    currentTranscriptPaths[wsID] = path
                    contextUsage.removeValue(forKey: wsID)
                    lastContextReadAt.removeValue(forKey: wsID)
                }
            } else {
                currentTranscriptPaths[wsID] = path
            }
        }
    }

    /// Resets a workstream's tracked conversation to a new session: the old
    /// roster, its context snapshot, and the read throttle are dropped so the
    /// new session's live figures show immediately.
    private func resetToNewSession(wsID: UUID, sessionID: String) {
        rosters.removeValue(forKey: wsID)
        contextUsage.removeValue(forKey: wsID)
        lastContextReadAt.removeValue(forKey: wsID)
        currentSessionIDs[wsID] = sessionID
        states[wsID] = .working
    }

    private func updateRoster(wsID: UUID, event: AgentEvent) {
        let now = Date()
        var list = rosters[wsID] ?? []
        let fallbackName = NSLocalizedString("Sub-agent", comment: "Fallback name for an unnamed subagent")

        func upsert(_ agentId: String, name: String? = nil, palette: Int = 0, isMain: Bool, variantIndex: Int = 0, mutate: (inout AgentRun) -> Void = { _ in }) {
            if let idx = list.firstIndex(where: { $0.id == agentId }) {
                mutate(&list[idx])
                // Harnesses may report the display name after a run's first
                // event (e.g. OpenCode child sessions); apply refinements.
                if let name, !name.isEmpty, name != list[idx].name {
                    list[idx].name = name
                }
                list[idx].lastEventAt = now
            } else {
                var run = AgentRun(
                    id: agentId,
                    name: name ?? (isMain ? "Claude" : fallbackName),
                    palette: palette,
                    isMain: isMain,
                    variantIndex: variantIndex,
                    state: .working,
                    activity: nil,
                    model: nil,
                    startedAt: now,
                    lastEventAt: now
                )
                mutate(&run)
                list.append(run)
            }
        }

        switch event.type {
        case .agentCreated:
            // A duplicate create (OpenCode re-forwards the subtask part to
            // enrich an already-registered child) refines the existing run's
            // attributes instead of recreating it.
            let name = event.name ?? fallbackName
            if let idx = list.firstIndex(where: { $0.id == event.agentId }) {
                // session_created is authoritative: this id is a subagent, even
                // if its first-seen event (e.g. an early tool_start) provisionally
                // created it as main.
                list[idx].isMain = false
                if !name.isEmpty, name != list[idx].name {
                    list[idx].name = name
                }
                if let description = event.taskDescription, !description.isEmpty {
                    list[idx].taskDescription = description
                }
                list[idx].lastEventAt = now
            } else {
                upsert(
                    event.agentId,
                    name: name,
                    palette: event.palette ?? 1,
                    isMain: false,
                    variantIndex: Self.nextVariantIndex(for: name, in: list)
                ) { run in
                    if let description = event.taskDescription, !description.isEmpty {
                        run.taskDescription = description
                    }
                }
            }

        case .agentRemoved:
            list.removeAll { $0.id == event.agentId }

        case .agentToolStart:
            // Tool kinds: "respond" is the streaming heartbeat (keeps the run
            // alive but never answers a prompt); "reply" is an explicit
            // user-answered signal from the plugin; anything else is real tool
            // activity. A new user turn (agentWaiting) also clears waiting.
            // Only the "main" id is the main run — a child's early tool_start
            // (before its session_created) must not mint a main-flagged ghost.
            upsert(event.agentId, name: event.name, isMain: event.agentId == "main") { run in
                if event.tool == "reply" {
                    run.activity = nil
                    run.isWaitingForUser = false
                } else if event.tool == "respond" {
                    // Heartbeat only — keep activity text and waiting flag.
                } else {
                    // The row's status word says "Compacting"; drop stale tool text.
                    run.isCompacting = event.tool == "compact"
                    run.activity = run.isCompacting ? nil : event.activity ?? run.activity
                    run.isWaitingForUser = false
                }
                if run.state == .stalled, !run.isWaitingForUser { run.state = .working }
            }
            if event.agentId == "main", state(for: wsID) == .stalled, event.tool != "respond" {
                states[wsID] = .working
            }

        case .agentToolDone:
            // PostToolUse proves the run is alive and past any prompt it
            // raised (the user answered it).
            if let idx = list.firstIndex(where: { $0.id == event.agentId }) {
                list[idx].activity = nil
                list[idx].state = .working
                list[idx].isWaitingForUser = false
                list[idx].isCompacting = false
                list[idx].lastEventAt = now
            }

        case .agentWaiting:
            upsert(event.agentId, name: event.name, isMain: event.agentId == "main") { run in
                run.isWaitingForUser = false
            }
            // A new user prompt starts a fresh turn: restart main's clock and
            // drop stale activity/stall; no tool prompt can still be pending.
            if event.agentId == "main", let idx = list.firstIndex(where: { $0.id == "main" }) {
                list[idx].startedAt = now
                list[idx].activity = nil
                list[idx].state = .working
                list[idx].isCompacting = false
                for i in list.indices {
                    list[i].isWaitingForUser = false
                }
            }

        case .agentInfo:
            // Attribute-only refresh: update an existing run's name/model
            // without touching state. Info can also arrive before any tool
            // or prompt event (OpenCode streams message.updated early); in
            // that case create the MAIN run so its context figures land —
            // subagents are still never created from info alone.
            if event.agentId == "main", !list.contains(where: { $0.id == "main" }) {
                upsert("main", name: event.name, isMain: true) { run in
                    run.model = event.model ?? run.model
                    run.contextUsedTokens = event.contextUsedTokens ?? run.contextUsedTokens
                    run.contextLimitTokens = event.contextLimitTokens ?? run.contextLimitTokens
                }
            } else if let idx = list.firstIndex(where: { $0.id == event.agentId }) {
                if let name = event.name, !name.isEmpty, name != list[idx].name {
                    list[idx].name = name
                }
                if let model = event.model {
                    list[idx].model = model
                }
                if let used = event.contextUsedTokens {
                    list[idx].contextUsedTokens = used
                }
                if let limit = event.contextLimitTokens {
                    list[idx].contextLimitTokens = limit
                }
                list[idx].lastEventAt = now
            }

        case .agentIdle:
            // Main going idle ends its own run; live subagents keep working
            // (the parent often idles right after delegating). Snapshot the
            // main run's last known context figures first — OpenCode reports
            // them per-run only, and the row keeps showing usage until the
            // next turn.
            if event.agentId == "main" {
                // A late idle from a superseded session must not wipe the
                // new conversation's live roster or re-snapshot stale figures.
                if let sid = event.sessionID,
                   let current = currentSessionIDs[wsID],
                   sid != current {
                    break
                }
                if let main = list.first(where: \.isMain),
                   let used = main.contextUsedTokens,
                   let limit = main.contextLimitTokens,
                   limit > 0 {
                    contextUsage[wsID] = ContextUsage(usedTokens: used, limitTokens: limit)
                }
                // ponytail: main idle removes only main while children live;
                // children leave via their own idle. Full clear only when alone.
                if list.contains(where: { !$0.isMain }) {
                    list.removeAll { $0.isMain }
                } else {
                    list.removeAll()
                }
            } else {
                list.removeAll { $0.id == event.agentId }
            }

        case .agentSessionSwitched, .agentSessionEnded, .backgroundTaskStarted, .backgroundTaskEnded:
            // Handled in detectSessionSwitch / handle; no roster mutation here.
            break

        case .agentStatus:
            // A permission/question prompt marks that run as waiting on the
            // user (row-level attention is raised in handle(), for any agent).
            // Other statuses (e.g. idle nudges) just prove liveness.
            // Waiting is keyed off tool identity and structured bus events,
            // never off code content — editing files about questions or
            // permissions does not land here.
            if event.status == "permissionRequired" {
                upsert(event.agentId, name: event.name, isMain: event.agentId == "main") { run in
                    run.isWaitingForUser = true
                }
            } else if let idx = list.firstIndex(where: { $0.id == event.agentId }) {
                list[idx].lastEventAt = now
            }
            break
        }

        if list.isEmpty {
            rosters.removeValue(forKey: wsID)
        } else {
            // Main agent first so the sidebar reads top-down.
            list.sort { ($0.isMain ? 0 : 1, $0.startedAt) < ($1.isMain ? 0 : 1, $1.startedAt) }
            rosters[wsID] = list
        }
    }

    /// Reads context usage from the transcript tail. Throttled to one read per
    /// `contextReadInterval` — except at turn end (idle), where the final
    /// totals must land even if a read just happened. A failed read keeps any
    /// previous value.
    private func refreshContextUsage(wsID: UUID, transcriptPath: String, force: Bool) {
        let now = Date()
        if !force, let last = lastContextReadAt[wsID], now.timeIntervalSince(last) < Self.contextReadInterval {
            return
        }
        lastContextReadAt[wsID] = now
        guard let parsed = TranscriptContextReader.usage(transcriptPath: transcriptPath) else { return }
        contextUsage[wsID] = ContextUsage(usedTokens: parsed.usedTokens, limitTokens: parsed.limitTokens)
    }

    /// A finished turn is Idle only if the user is looking at it right now.
    private func finishedState(for wsID: UUID) -> AgentRunState {
        currentSelection == wsID && isAppActive() ? .idle : .needsAttention(.justFinished)
    }

    private func updateMainState(wsID: UUID, event: AgentEvent) {
        switch event.type {
        case .agentWaiting, .agentSessionSwitched:
            states[wsID] = .working

        case .agentIdle:
            // Ignore a late idle from a superseded session.
            if let sid = event.sessionID,
               let current = currentSessionIDs[wsID],
               sid != current {
                return
            }
            // The parent often idles right after delegating while subagents
            // keep working — the row must keep showing working, not flip to
            // idle/justFinished underneath live cards. A live permission
            // waiter still wins over working.
            if rosters[wsID]?.contains(where: { !$0.isMain }) == true {
                if case .needsAttention(.permission) = states[wsID] {
                    return
                }
                states[wsID] = .working
                return
            }
            states[wsID] = finishedState(for: wsID)

        case .agentStatus:
            if event.status == "permissionRequired" {
                states[wsID] = .needsAttention(.permission)
            }

        case .agentToolStart, .agentToolDone:
            if event.tool == "compact" {
                // A background subagent's pending prompt outranks compaction.
                let siblingWaiting = rosters[wsID]?.contains { $0.isWaitingForUser && $0.id != event.agentId } ?? false
                if !siblingWaiting { states[wsID] = .compacting }
                break
            }
            // A finished tool proves main is alive again (toolStart un-stalls
            // the row in updateRoster); any real tool after compaction
            // (auto-compact's PostCompact is a toolDone) resumes the turn.
            if event.type == .agentToolDone, states[wsID] == .stalled {
                states[wsID] = .working
            }
            if states[wsID] == .compacting, event.tool != "respond" {
                states[wsID] = .working
            }
            // Real tool activity while awaiting permission means the user
            // answered the prompt (there's no explicit "granted" hook).
            // The "respond" streaming heartbeat must never clear it — that's
            // what used to flip question-waits back to Working right before
            // they decayed into Stalled. Otherwise no state change — prevents
            // flicker between tools. Only clears when no other live run still
            // waits (a sibling may still block on the user).
            if event.tool == "respond" { break }
            if case .needsAttention(.permission) = states[wsID] {
                let stillWaiting = rosters[wsID]?.contains(where: {
                    $0.isWaitingForUser && $0.id != event.agentId
                }) ?? false
                if !stillWaiting {
                    states[wsID] = .working
                }
            }

        case .agentCreated, .agentRemoved, .agentInfo, .agentSessionEnded, .backgroundTaskStarted, .backgroundTaskEnded:
            break
        }
    }

    // MARK: - Variant Assignment

    /// Lowest variant index not held by a live run of the same type. Cycling
    /// happens at render time (`variantIndex % setCount`), so indices beyond
    /// the sprite count wrap back to the first sprite.
    static func nextVariantIndex(for name: String, in runs: [AgentRun]) -> Int {
        let key = AgentSpriteStore.normalizeTypeName(name)
        let used = Set(runs.filter { AgentSpriteStore.normalizeTypeName($0.name) == key }.map(\.variantIndex))
        var index = 0
        while used.contains(index) { index += 1 }
        return index
    }

    // MARK: - Background Tasks

    private func updateBackgroundTasks(wsID: UUID, event: AgentEvent) {
        guard let taskID = event.backgroundTaskID else { return }
        var list = backgroundTasks[wsID] ?? []
        if event.type == .backgroundTaskStarted {
            guard let path = event.transcriptPath, !list.contains(where: { $0.id == taskID }) else { return }
            // A command that dies at once can be reported before this hook
            // lands, and the scan below never looks back. Task ids are unique,
            // so older text can't end the wrong task.
            if Self.endedBackgroundTaskIDs(in: Self.transcriptTail(path)).contains(taskID) {
                return
            }
            // Scan from the file's current end: the check above covered earlier text.
            if transcriptScanOffsets[path] == nil {
                let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? UInt64
                transcriptScanOffsets[path] = size ?? 0
            }
            list.append(BackgroundTask(
                id: taskID,
                kind: event.tool == "Monitor" ? .monitor : .shell,
                label: event.taskDescription ?? event.tool ?? "",
                command: event.command,
                startedAt: Date(),
                transcriptPath: path,
                ownerAgentID: event.agentId,
                endsWithOwner: event.backgroundEndsWithOwner == true
            ))
        } else {
            guard list.contains(where: { $0.id == taskID }) else { return }
            list.removeAll { $0.id == taskID }
        }
        backgroundTasks[wsID] = list.isEmpty ? nil : list
        pruneScanOffsets()
    }

    private func removeBackgroundTasks(wsID: UUID, where shouldRemove: (BackgroundTask) -> Bool) {
        guard let list = backgroundTasks[wsID], list.contains(where: shouldRemove) else { return }
        let kept = list.filter { !shouldRemove($0) }
        backgroundTasks[wsID] = kept.isEmpty ? nil : kept
        pruneScanOffsets()
    }

    /// Last 64 KiB of a transcript, lossily decoded; empty when unreadable.
    private static func transcriptTail(_ path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: size - min(size, 65536))) != nil,
              let data = try? handle.readToEnd() else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func pruneScanOffsets() {
        let watched = Set(backgroundTasks.values.joined().map(\.transcriptPath))
        transcriptScanOffsets = transcriptScanOffsets.filter { watched.contains($0.key) }
    }

    /// Drops background tasks whose completion notification landed in their
    /// transcript, or whose Claude session is gone. `liveSessions` nil means
    /// unknown, so no task is dropped for it. Internal for tests.
    func scanBackgroundTasks(liveSessions: @autoclosure () -> Set<String>? = ClaudeSleepGuard.liveSessionIDs()) {
        // Before liveSessions is evaluated: the default lists ~/.claude/sessions.
        guard !backgroundTasks.isEmpty else { return }
        let liveSessions = liveSessions()
        var ended = Set<String>()
        for (path, offset) in transcriptScanOffsets {
            guard let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd() else { continue }
            if size < offset {
                // Truncated or replaced: resume from the new end.
                transcriptScanOffsets[path] = size
                continue
            }
            guard size > offset,
                  (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.readToEnd(),
                  let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else { continue }
            // Only complete lines; a partial trailing line is re-read next scan.
            let complete = data[...lastNewline]
            transcriptScanOffsets[path] = offset + UInt64(complete.count)
            ended.formUnion(Self.endedBackgroundTaskIDs(in: String(decoding: complete, as: UTF8.self)))
        }
        let updated = backgroundTasks.compactMapValues { list -> [BackgroundTask]? in
            let kept = list.filter { task in
                !ended.contains(task.id) && (liveSessions?.contains(task.sessionID) ?? true)
            }
            return kept.isEmpty ? nil : kept
        }
        guard updated != backgroundTasks else { return }
        backgroundTasks = updated
        pruneScanOffsets()
    }

    /// Ids of background tasks that `text` reports as finished. Claude appends
    /// a `<task-notification>` with a `<status>` when a task ends; Monitor
    /// events carry no status. Works on raw JSONL, where newlines are escaped.
    static func endedBackgroundTaskIDs(in text: String) -> Set<String> {
        var ids = Set<String>()
        for chunk in text.components(separatedBy: "<task-notification>").dropFirst() {
            let body = chunk.components(separatedBy: "</task-notification>")[0]
            guard body.contains("<status>"),
                  let open = body.range(of: "<task-id>"),
                  let close = body.range(of: "</task-id>", range: open.upperBound ..< body.endIndex) else { continue }
            ids.insert(body[open.upperBound ..< close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return ids
    }

    // MARK: - Stall Detection

    private func ensureSweepTimer() {
        guard sweepTimer == nil else { return }
        let timer = Timer(timeInterval: Self.sweepInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sweepForStalls()
                self.scanBackgroundTasks()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    /// Marks runs stalled when they haven't emitted an event since `now - stallThreshold`
    /// (`reapThresholdInFlight` while a tool is in flight or compacting).
    /// Internal (not private) so tests can sweep with backdated timestamps.
    func sweepForStalls(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.stallThreshold)
        let reapCutoff = now.addingTimeInterval(-Self.reapThreshold)
        let reapInFlightCutoff = now.addingTimeInterval(-Self.reapThresholdInFlight)
        for (wsID, list) in rosters {
            // Reap subagents silent past the reap threshold: their stop hook
            // was lost. Waiting runs are blocked on the user, never reaped;
            // a run mid-tool gets the longer in-flight allowance.
            var updated = list.filter {
                $0.isMain || $0.isWaitingForUser || $0.lastEventAt >= ($0.activity != nil ? reapInFlightCutoff : reapCutoff)
            }
            var changed = updated.count != list.count
            if changed {
                // A reaped subagent gets no stop event, so release what its stop would have.
                let live = Set(updated.map(\.id))
                let reaped = Set(list.map(\.id)).subtracting(live)
                removeBackgroundTasks(wsID: wsID) { $0.endsWithOwner && reaped.contains($0.ownerAgentID) }
            }
            let rowState = states[wsID] ?? .idle
            // Any live waiter (main or subagent) suppresses stalling: waiting
            // on the user isn't stalling, even if row state hasn't caught up.
            let anyWaiting = updated.contains(where: { $0.isWaitingForUser })
            for idx in updated.indices {
                let inFlight = updated[idx].isCompacting || updated[idx].activity != nil
                let stallCutoff = inFlight ? reapInFlightCutoff : cutoff
                guard updated[idx].state == .working, updated[idx].lastEventAt < stallCutoff else { continue }
                if updated[idx].isWaitingForUser { continue }
                if anyWaiting { continue }
                if case .needsAttention(.permission) = rowState { continue }
                updated[idx].state = .stalled
                changed = true
            }
            guard changed else { continue }
            if updated.isEmpty {
                rosters.removeValue(forKey: wsID)
                // Nothing left to work: settle the row like a main Stop would.
                if rowState == .working || rowState == .stalled {
                    states[wsID] = finishedState(for: wsID)
                }
                continue
            }
            rosters[wsID] = updated
            // Surface a stalled main run at row level unless something more
            // important already needs attention there. A fresh sibling run
            // (a live subagent) means the workstream is still actively
            // working through it — keep the row Working.
            let hasFreshActivity = updated.contains { run in
                run.state == .working && run.lastEventAt >= cutoff
            }
            if updated.contains(where: { $0.isMain && $0.state == .stalled }),
               !hasFreshActivity,
               rowState == .working || rowState == .compacting
            {
                states[wsID] = .stalled
            }
        }
    }
}
