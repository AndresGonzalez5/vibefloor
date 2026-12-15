// ABOUTME: Event types for the Swift-to-JS pixel agents bridge protocol.
// ABOUTME: Encoded as JSON and sent to the WKWebView via evaluateJavaScript.

import Foundation

struct AgentEvent: Codable, Sendable {
    let type: EventType
    let agentId: String
    var name: String?
    var palette: Int?
    var tool: String?
    /// Human-readable description of what the agent is doing right now
    /// (e.g. "Editing Foo.swift"), derived from the tool and its input.
    var activity: String?
    var status: String?
    var parentAgentId: String?
    /// Model identifier reported by the harness (e.g. "claude-sonnet-4-5").
    var model: String?
    /// Harness transcript location (Claude Code hook payloads); the tracker
    /// reads context-window usage from its tail.
    var transcriptPath: String?
    /// Tokens consumed so far in the session context, when the harness reports
    /// them directly (OpenCode agent_info payloads).
    var contextUsedTokens: Int?
    /// Model-derived context-window ceiling accompanying `contextUsedTokens`.
    var contextLimitTokens: Int?
    /// Short task description OpenCode attaches to delegated subagents
    /// (e.g. "Map people/task completion code"), shown as a roster subtitle.
    var taskDescription: String?
    /// Harness session this event belongs to (OpenCode `session_id`).
    /// Lets the tracker tell a new conversation in the same worktree apart
    /// from the previous one so their context figures and rosters don't mix.
    var sessionID: String?
    /// Claude's id for a background shell or monitor (`backgroundTaskId` /
    /// `taskId` in the tool response), used to pair start and stop.
    var backgroundTaskID: String?
    /// Full command of a background task, shown as its tooltip.
    var command: String?
    /// True when Claude kills the background task with the agent that started
    /// it (`backgroundEndsWithFinalResponse`: a synchronous subagent's command).
    /// No completion notification follows, so the owner's stop ends it.
    var backgroundEndsWithOwner: Bool?

    enum EventType: String, Codable, Sendable {
        case agentCreated
        case agentRemoved
        case agentStatus
        case agentToolStart
        case agentToolDone
        case agentIdle
        case agentWaiting
        case agentInfo
        /// The harness started a new top-level session in the same worktree
        /// (e.g. opencode `/new`); the tracker resets to the new conversation.
        case agentSessionSwitched
        /// The harness session terminated (Claude `SessionEnd`); the tracker
        /// drops the workstream's roster and live flag.
        case agentSessionEnded
        /// Claude launched a background shell or monitor.
        case backgroundTaskStarted
        /// Claude stopped a background task via `TaskStop`.
        case backgroundTaskEnded
    }

    enum CodingKeys: String, CodingKey {
        case type
        case agentId
        case name
        case palette
        case tool
        case activity
        case status
        case parentAgentId
        case model
        case transcriptPath
        case contextUsedTokens
        case contextLimitTokens
        case taskDescription
        case sessionID
        case backgroundTaskID
        case command
        case backgroundEndsWithOwner
    }

    // -- Factory methods --

    static func created(
        agentId: String,
        name: String,
        palette: Int,
        parentAgentId: String? = nil,
        taskDescription: String? = nil
    ) -> AgentEvent {
        var event = AgentEvent(type: .agentCreated, agentId: agentId, name: name, palette: palette, parentAgentId: parentAgentId)
        event.taskDescription = taskDescription
        return event
    }

    static func removed(agentId: String) -> AgentEvent {
        AgentEvent(type: .agentRemoved, agentId: agentId)
    }

    static func status(agentId: String, status: String, transcriptPath: String? = nil, sessionID: String? = nil) -> AgentEvent {
        var event = AgentEvent(type: .agentStatus, agentId: agentId, status: status, transcriptPath: transcriptPath)
        event.sessionID = sessionID
        return event
    }

    static func toolStart(agentId: String, tool: String, activity: String? = nil, transcriptPath: String? = nil, sessionID: String? = nil) -> AgentEvent {
        var event = AgentEvent(type: .agentToolStart, agentId: agentId, tool: tool, activity: activity, transcriptPath: transcriptPath)
        event.sessionID = sessionID
        return event
    }

    static func toolDone(agentId: String, transcriptPath: String? = nil, sessionID: String? = nil) -> AgentEvent {
        var event = AgentEvent(type: .agentToolDone, agentId: agentId, transcriptPath: transcriptPath)
        event.sessionID = sessionID
        return event
    }

    static func idle(agentId: String, transcriptPath: String? = nil, sessionID: String? = nil) -> AgentEvent {
        var event = AgentEvent(type: .agentIdle, agentId: agentId, transcriptPath: transcriptPath)
        event.sessionID = sessionID
        return event
    }

    static func waiting(agentId: String, transcriptPath: String? = nil, sessionID: String? = nil) -> AgentEvent {
        var event = AgentEvent(type: .agentWaiting, agentId: agentId, transcriptPath: transcriptPath)
        event.sessionID = sessionID
        return event
    }

    /// The harness replaced the worktree's tracked conversation with a new
    /// top-level session. The tracker resets roster and context to it.
    static func sessionSwitched(sessionID: String) -> AgentEvent {
        var event = AgentEvent(type: .agentSessionSwitched, agentId: "main")
        event.sessionID = sessionID
        return event
    }

    /// The worktree's harness session ended; nothing of it is live anymore.
    static func sessionEnded() -> AgentEvent {
        AgentEvent(type: .agentSessionEnded, agentId: "main")
    }

    static func backgroundTaskStarted(agentId: String, taskID: String, tool: String, label: String, command: String?) -> AgentEvent {
        var event = AgentEvent(type: .backgroundTaskStarted, agentId: agentId, tool: tool)
        event.backgroundTaskID = taskID
        event.taskDescription = label
        event.command = command
        return event
    }

    static func backgroundTaskEnded(agentId: String, taskID: String) -> AgentEvent {
        var event = AgentEvent(type: .backgroundTaskEnded, agentId: agentId)
        event.backgroundTaskID = taskID
        return event
    }

    /// Attribute refresh for an existing roster run (display name, model,
    /// context-window figures).
    static func info(
        agentId: String,
        name: String?,
        model: String? = nil,
        contextUsedTokens: Int? = nil,
        transcriptPath: String? = nil,
        sessionID: String? = nil
    ) -> AgentEvent {
        var event = AgentEvent(type: .agentInfo, agentId: agentId, transcriptPath: transcriptPath)
        event.name = name
        event.model = model
        event.contextUsedTokens = contextUsedTokens
        // No model means unknown, not 200k: nil keeps the run's known window.
        event.contextLimitTokens = model.map(ContextLimits.limitTokens(forModel:))
        event.sessionID = sessionID
        return event
    }
}
