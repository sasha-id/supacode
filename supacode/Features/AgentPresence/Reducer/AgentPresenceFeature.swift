import ComposableArchitecture
import Darwin
import Foundation
import Sharing
import SupacodeSettingsShared

@Reducer
struct AgentPresenceFeature {
  /// Activity state per (surface, agent), set atomically by the wire events.
  /// Canonical lifecycle for the two attention states:
  ///
  /// - `error`: the turn died, so no `idle` ever follows it. Sticky, and only
  ///   `busy` (a new turn) or a new process may leave it. Any other event is
  ///   dropped.
  /// - `compacting`: transient, cleared by the turn's next event or by the
  ///   `sessionStart` Claude fires once compaction finishes.
  nonisolated enum Activity: String, Sendable, Equatable {
    case awaitingInput
    case busy
    case idle
    case error
    case compacting

    /// Counts as the agent working: the row shimmers. Compaction happens inside a
    /// running turn, so it must not read as a stalled agent.
    var isWorking: Bool { self == .busy || self == .compacting }

    /// Parked on the user until the agent continues or they mark it as read.
    var isAttention: Bool { self == .error || self == .awaitingInput }

    var status: ActivityStatus {
      switch self {
      case .awaitingInput: .waiting
      case .error: .failed
      case .busy, .compacting: .working
      case .idle: .idle
      }
    }

    init?(_ state: ProgramStatusReport.State) {
      switch state {
      case .idle, .done: self = .idle
      case .working: self = .busy
      case .blocked: self = .awaitingInput
      case .error: self = .error
      case .clear: return nil
      }
    }
  }

  /// One badge worth of state. Surface ID is redundant; callers scope by surface set.
  struct AgentInstance: Hashable, Sendable {
    let agent: SkillAgent
    let activity: Activity

    /// The avatar group flips contrast on awaiting-input instances.
    var awaitingInput: Bool { activity == .awaitingInput }
  }

  /// Everything one sidebar row shows about its agents, fanned out as a single
  /// value so a new flag doesn't grow the action or its dirty check. Compaction
  /// needs no entry: the badge carries it, and the row treats it as work.
  struct RowSnapshot: Equatable, Sendable {
    var agents: [AgentInstance] = []
    /// Every agent on the row with its status, most urgent first, whether or not
    /// badges are shown.
    var statuses: [AgentStatus] = []
    var isWorking = false
  }

  // `nonisolated` so `stageRestore` (off-main at launch) can use Hashable.
  nonisolated struct PresenceKey: Hashable, Sendable {
    let agent: SkillAgent
    let surfaceID: UUID
  }

  nonisolated struct PresenceRecord: Equatable, Sendable {
    /// What the agent last reported. Agents repeat it, so it stays after the user
    /// marked it as read and only a different report counts as news.
    private(set) var activity: Activity
    /// What the user is shown, and since when.
    private(set) var state: ActivityState
    /// Local pids attributed to this record. Empty means the OSC presence was
    /// emitted without a local pid (SSH attach); `pids.isEmpty` is the
    /// discriminator for the pid-less lifecycle branches below. Every event
    /// arrives over OSC now, so there is no "socket-owned" record to defend
    /// against.
    var pids: Set<pid_t>
    /// The agent's last own report. Once there is one, hooks no longer set the state.
    private(set) var programStatus: ProgramStatusReport?

    init(activity: Activity = .idle, pids: Set<pid_t>, since: Date? = nil) {
      self.activity = activity
      self.state = ActivityState(activity.status, since: since)
      self.pids = pids
    }

    /// The badge follows what the user has read, not only what was reported.
    var shownActivity: Activity { readStatus == nil ? activity : .idle }
    var readStatus: ActivityStatus? { activity.isAttention && state.status == .idle ? activity.status : nil }

    /// A turn that ends is finished until the user looks at the tab. One that
    /// failed finished nothing.
    mutating func report(_ next: Activity, at now: Date, isViewed: Bool) {
      let status = next == .idle && activity != .error && !isViewed ? .finished : next.status
      activity = next
      if state.status != status { state = ActivityState(status, since: now) }
    }

    /// The agent says itself whether it finished or was interrupted, so nothing
    /// is concluded from what it did before.
    mutating func report(_ report: ProgramStatusReport, as next: Activity, at now: Date, isViewed: Bool) {
      let status = report.state == .done && !isViewed ? .finished : next.status
      programStatus = report
      activity = next
      if state.status != status { state = ActivityState(status, since: now) }
    }

    /// A session began: idle, and nothing finished.
    mutating func restart(at now: Date) {
      activity = .idle
      state = ActivityState(.idle, since: now)
    }

    /// Ends these statuses. `since` stays: the agent has been still from then on.
    mutating func markRead(_ statuses: Set<ActivityStatus>) -> Bool {
      guard statuses.contains(state.status) else { return false }
      state.status = .idle
      return true
    }
  }

  nonisolated struct RestoredRecord: Sendable {
    let alivePids: Set<pid_t>
  }

  // `nonisolated` is load-bearing here. Without it the @Reducer macro
  // propagates main-actor isolation onto CancelID's Hashable witness, which
  // then can't satisfy the Sendable requirement in `.cancellable(id:)`.
  nonisolated enum CancelID: Hashable, Sendable { case livenessSweep }

  enum Action {
    case delegate(Delegate)
    /// `isViewed`: the user is looking at the agent's tab right now.
    case hookEventReceived(AgentHookEvent, isViewed: Bool = false)
    /// The agent on this surface reported its own state (OSC 7501).
    case programStatusReceived(surfaceID: UUID, report: ProgramStatusReport, isViewed: Bool = false)
    case livenessSweepTick
    case livenessSweepResult(snapshot: [PresenceKey: Set<pid_t>], alive: [PresenceKey: Set<pid_t>])
    case start
    case stop
    case surfaceClosed(UUID)
    case surfacesClosed(Set<UUID>)
    /// The user looked at this tab: finished ends, waiting and failed stay.
    case viewed(surfaceID: UUID)
    /// The user marked these tabs as read: waiting, failed and finished end.
    case markRead(surfaces: Set<UUID>)
    /// The same for one agent of a tab.
    case markAgentRead(PresenceKey)
    case markAllFinishedRead
    /// Stage records for the off-main liveness pass. Apply lands as
    /// `restoreFromSnapshotChecked` so `kill(2)` never runs on the main actor.
    case restoreFromSnapshot(staged: [PresenceKey: StagedRestore])
    case restoreFromSnapshotChecked(records: [PresenceKey: RestoredRecord])

    enum Delegate: Equatable, Sendable {
      /// Surfaces whose presence record was added, removed, or had its activity flip.
      /// Parent fans out per-row `agentSnapshotChanged` to the rows whose
      /// `surfaceIDs` intersect the set.
      case surfacesChanged(Set<UUID>)
    }
  }

  @ObservableState
  struct State: Equatable {
    /// Per-(surface, agent) record. Pids drive the liveness sweep and record
    /// disposal. Socket bridges carry a pid; the OSC-over-SSH transport seeds
    /// pid-less records that the sweep skips.
    var records: [PresenceKey: PresenceRecord] = [:]
    /// Per-surface agent presence. A surface can host multiple agents (rare,
    /// but possible if e.g. Claude spawns Codex). Order not guaranteed; sort before display.
    var bySurface: [UUID: Set<SkillAgent>] = [:]
  }

  /// Period between liveness sweeps. Cost scales with active sessions, not
  /// with the system process count. `nonisolated` so the Reduce closure can
  /// read it without crossing main-actor isolation.
  nonisolated static let livenessSweepInterval: Duration = .seconds(2)

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      @Dependency(\.continuousClock) var clock
      switch action {
      case .delegate:
        return .none

      case .hookEventReceived(let event, let isViewed):
        let changed = Self.apply(event: event, isViewed: isViewed, into: &state)
        return Self.surfacesChangedEffect(changed)

      case .programStatusReceived(let surfaceID, let report, let isViewed):
        let changed = Self.apply(report: report, surfaceID: surfaceID, isViewed: isViewed, into: &state)
        return Self.surfacesChangedEffect(changed)

      case .livenessSweepTick:
        // Run `kill(2)` off the main actor; the reducer body is shared with action-burst paths.
        let snapshot: [PresenceKey: Set<pid_t>] = state.records
          .compactMapValues { record in record.pids.isEmpty ? nil : record.pids }
        guard !snapshot.isEmpty else { return .none }
        return .run { send in
          let alive = Self.liveness(forSnapshot: snapshot)
          guard !alive.isEmpty else { return }
          await send(.livenessSweepResult(snapshot: snapshot, alive: alive))
        }

      case .livenessSweepResult(let snapshot, let alive):
        let changed = Self.applyLiveness(delta: alive, snapshot: snapshot, into: &state)
        return Self.surfacesChangedEffect(changed)

      case .start:
        return .run { send in
          for await _ in clock.timer(interval: Self.livenessSweepInterval) {
            await send(.livenessSweepTick)
          }
        }
        .cancellable(id: CancelID.livenessSweep, cancelInFlight: true)

      case .stop:
        return .cancel(id: CancelID.livenessSweep)

      case .surfaceClosed(let id):
        Self.drop(surfaces: [id], from: &state)
        return Self.surfacesChangedEffect([id])

      case .surfacesClosed(let ids):
        Self.drop(surfaces: ids, from: &state)
        return Self.surfacesChangedEffect(ids)

      case .viewed(let surfaceID):
        return Self.surfacesChangedEffect(Self.markRead([.finished], on: [surfaceID], into: &state))

      case .markRead(let surfaces):
        return Self.surfacesChangedEffect(
          Self.markRead([.waiting, .failed, .finished], on: surfaces, into: &state))

      case .markAgentRead(let key):
        guard state.records[key]?.markRead([.waiting, .failed, .finished]) == true else { return .none }
        return Self.surfacesChangedEffect([key.surfaceID])

      case .markAllFinishedRead:
        return Self.surfacesChangedEffect(Self.markRead([.finished], on: nil, into: &state))

      case .restoreFromSnapshot(let staged):
        guard !staged.isEmpty else { return .none }
        return .run { send in
          let checked = staged.compactMapValues { stage -> RestoredRecord? in
            let alive = stage.pids.filter { Self.isAlive($0) }
            guard !alive.isEmpty else { return nil }
            return RestoredRecord(alivePids: alive)
          }
          guard !checked.isEmpty else { return }
          await send(.restoreFromSnapshotChecked(records: checked))
        }

      case .restoreFromSnapshotChecked(let records):
        let changed = Self.applyRestore(records: records, into: &state)
        return Self.surfacesChangedEffect(changed)
      }
    }
  }

  private static func surfacesChangedEffect(_ surfaces: Set<UUID>) -> Effect<Action> {
    guard !surfaces.isEmpty else { return .none }
    return .send(.delegate(.surfacesChanged(surfaces)))
  }

  // MARK: - Mutators.

  /// Returns the surface IDs whose row-visible state changed, so the parent can fan
  /// out per-row `agentSnapshotChanged` deltas without inspecting `bySurface` itself.
  private static func apply(
    event: AgentHookEvent, isViewed: Bool, into state: inout State
  ) -> Set<UUID> {
    guard let agent = SkillAgent(rawValue: event.agent) else { return [] }
    let key = PresenceKey(agent: agent, surfaceID: event.surfaceID)
    if let changed = applyWhileReporting(event: event, key: key, into: &state) { return changed }
    switch event.eventName {
    case .sessionStart:
      return applySessionStart(event: event, key: key, into: &state)
    case .sessionEnd:
      if let pid = event.pid {
        guard var record = state.records[key] else { return [] }
        let removed = record.pids.remove(pid) != nil
        if record.pids.isEmpty {
          state.records.removeValue(forKey: key)
        } else {
          state.records[key] = record
        }
        rebuildPresence(forSurface: event.surfaceID, in: &state)
        return removed ? [event.surfaceID] : []
      }
      // Pid-less (OSC over SSH): only tear down a pid-less record; never one
      // that carries a tracked local pid the liveness sweep still owns.
      guard let record = state.records[key], record.pids.isEmpty else { return [] }
      state.records.removeValue(forKey: key)
      rebuildPresence(forSurface: event.surfaceID, in: &state)
      return [event.surfaceID]
    case .busy:
      return applyActivity(.busy, event: event, key: key, isViewed: isViewed, into: &state)
    case .awaitingInput:
      return applyActivity(.awaitingInput, event: event, key: key, isViewed: isViewed, into: &state)
    case .idle:
      return applyActivity(.idle, event: event, key: key, isViewed: isViewed, into: &state)
    case .error:
      return applyActivity(.error, event: event, key: key, isViewed: isViewed, into: &state)
    case .compacting:
      return applyActivity(.compacting, event: event, key: key, isViewed: isViewed, into: &state)
    case .notification, .none:
      return []
    }
  }

  /// Nil when the event counts as usual: no agent on the surface reports its own
  /// state, or the event is from one that is covered and has to be right when it
  /// shows again. An agent that starts now is the reporting one's helper.
  private static func applyWhileReporting(
    event: AgentHookEvent, key: PresenceKey, into state: inout State
  ) -> Set<UUID>? {
    guard let reporting = reportingKey(on: event.surfaceID, in: state) else { return nil }
    guard reporting == key else { return state.records[key] == nil ? [] : nil }
    // The pid is no state: it still tells when the agent died and what to restore.
    guard event.eventName == .sessionStart, let pid = event.pid,
      state.records[key]?.pids.insert(pid).inserted == true
    else { return [] }
    return [event.surfaceID]
  }

  /// The agent on this surface that reports its own state, if one does.
  private static func reportingKey(on surfaceID: UUID, in state: State) -> PresenceKey? {
    state.records.first { $0.key.surfaceID == surfaceID && $0.value.programStatus != nil }?.key
  }

  /// Shows the agents the reporting one covered. What they needed until now is old.
  private static func endReporting(_ key: PresenceKey, in state: inout State) {
    state.records.removeValue(forKey: key)
    _ = markRead([.waiting, .failed], on: [key.surfaceID], into: &state)
    rebuildPresence(forSurface: key.surfaceID, in: &state)
  }

  /// A terminal has one program status, so a report replaces the one before it and
  /// covers every agent that only has hooks, until `clear`.
  private static func apply(
    report: ProgramStatusReport, surfaceID: UUID, isViewed: Bool, into state: inout State
  ) -> Set<UUID> {
    @Dependency(\.date) var date
    guard let agent = report.agent, let activity = Activity(report.state) else {
      guard let ended = reportingKey(on: surfaceID, in: state) else { return [] }
      endReporting(ended, in: &state)
      return [surfaceID]
    }
    let key = PresenceKey(agent: agent, surfaceID: surfaceID)
    var record = state.records[key] ?? PresenceRecord(pids: [], since: date.now)
    guard record.programStatus != report else { return [] }
    record.report(report, as: activity, at: date.now, isViewed: isViewed)
    if let replaced = reportingKey(on: surfaceID, in: state) { state.records.removeValue(forKey: replaced) }
    state.records[key] = record
    rebuildPresence(forSurface: surfaceID, in: &state)
    return [surfaceID]
  }

  /// A pid is the local-hook source; a missing pid is a remote surface, whose pid
  /// the ingest strips because this sweep's `kill(pid, 0)` only means anything for
  /// local processes. A remote surface is therefore tracked by the receiving
  /// surface alone.
  ///
  /// Agents repeat `sessionStart` for the process we already know, so only a new
  /// process clears an error, and one whose predecessor is dead starts afresh.
  /// Compaction ends on any of them: that event is the one Claude sends when it is
  /// done.
  private static func applySessionStart(
    event: AgentHookEvent, key: PresenceKey, into state: inout State
  ) -> Set<UUID> {
    @Dependency(\.date) var date
    let pids = event.pid.map { Set([$0]) } ?? []
    guard var record = state.records[key] else {
      state.records[key] = PresenceRecord(pids: pids, since: date.now)
      rebuildPresence(forSurface: event.surfaceID, in: &state)
      return [event.surfaceID]
    }
    let isNewProcess = !pids.isSubset(of: record.pids)
    // The liveness sweep has not seen the old process go yet.
    if isNewProcess, !record.pids.isEmpty, !record.pids.contains(where: isAlive) {
      state.records[key] = PresenceRecord(pids: pids, since: date.now)
      return [event.surfaceID]
    }
    let restarts = record.activity == .compacting || (record.activity == .error && isNewProcess)
    guard isNewProcess || restarts else { return [] }
    record.pids.formUnion(pids)
    if restarts { record.restart(at: date.now) }
    state.records[key] = record
    return [event.surfaceID]
  }

  /// Returns the surfaces whose status ended. `surfaces` nil means everywhere.
  private static func markRead(
    _ statuses: Set<ActivityStatus>, on surfaces: Set<UUID>?, into state: inout State
  ) -> Set<UUID> {
    var changed: Set<UUID> = []
    for (key, var record) in state.records where surfaces?.contains(key.surfaceID) ?? true {
      guard record.markRead(statuses) else { continue }
      state.records[key] = record
      changed.insert(key.surfaceID)
    }
    return changed
  }

  /// Auto-seed only on the OSC path (pid == nil), and only when the activity
  /// would actually carry a badge: SSH attach can land on `busy` /
  /// `awaiting_input` with no prior `session_start`, but an `idle` arriving
  /// after the `session_end` + `idle` composite shutdown emit must NOT
  /// re-create the record. A pid-less idle re-seed would be skipped by the
  /// liveness sweep and pinned until surface close. Hermes is the exception:
  /// its per-turn `on_session_end` emits idle only (no `session_end`), so over
  /// SSH its badge clears on surface close rather than at process exit.
  private static func applyActivity(
    _ activity: Activity, event: AgentHookEvent, key: PresenceKey, isViewed: Bool, into state: inout State
  ) -> Set<UUID> {
    @Dependency(\.date) var date
    if var record = state.records[key] {
      // Agents repeat their state: that is not news, also after it was read.
      guard record.activity != activity else { return [] }
      // A dead turn stays dead: until it was read, only a new turn (`busy`) may
      // overwrite `error`.
      guard record.state.status != .failed || activity == .busy else { return [] }
      record.report(activity, at: date.now, isViewed: isViewed)
      state.records[key] = record
      return [event.surfaceID]
    }
    guard event.pid == nil, activity != .idle else { return [] }
    state.records[key] = PresenceRecord(activity: activity, pids: [], since: date.now)
    rebuildPresence(forSurface: event.surfaceID, in: &state)
    return [event.surfaceID]
  }

  private static func drop(surfaces: Set<UUID>, from state: inout State) {
    for id in surfaces { state.bySurface.removeValue(forKey: id) }
    state.records = state.records.filter { !surfaces.contains($0.key.surfaceID) }
  }

  /// Pure liveness check; returns only keys whose alive subset diverges from the snapshot.
  nonisolated static func liveness(forSnapshot snapshot: [PresenceKey: Set<pid_t>]) -> [PresenceKey: Set<pid_t>] {
    var result: [PresenceKey: Set<pid_t>] = [:]
    for (key, pids) in snapshot {
      let alive = pids.filter { isAlive($0) }
      if alive != pids {
        result[key] = alive
      }
    }
    return result
  }

  /// Apply the liveness delta back to state. Pids added between snapshot capture and apply
  /// (e.g. a `.sessionStart` that landed during the off-main hop) are preserved.
  private static func applyLiveness(
    delta: [PresenceKey: Set<pid_t>],
    snapshot: [PresenceKey: Set<pid_t>],
    into state: inout State
  ) -> Set<UUID> {
    var dirtySurfaces: Set<UUID> = []
    for (key, alive) in delta {
      guard var record = state.records[key] else { continue }
      let snapshotPids = snapshot[key] ?? []
      // Subtract only the pids the sweep proved dead; current additions/removals stay authoritative.
      let deadPids = snapshotPids.subtracting(alive)
      let next = record.pids.subtracting(deadPids)
      if next.isEmpty {
        if record.programStatus != nil { endReporting(key, in: &state) }
        state.records.removeValue(forKey: key)
        dirtySurfaces.insert(key.surfaceID)
      } else if record.pids != next {
        record.pids = next
        state.records[key] = record
        dirtySurfaces.insert(key.surfaceID)
      }
    }
    for surfaceID in dirtySurfaces { rebuildPresence(forSurface: surfaceID, in: &state) }
    return dirtySurfaces
  }

  struct StagedRestore: Sendable {
    let pids: Set<pid_t>
  }

  /// Build the staged-restore dict from the persisted v2 layouts file. No
  /// `kill(2)` here; liveness check is the caller's responsibility in `.run`.
  nonisolated static func stageRestore(from file: LayoutsFile) -> [PresenceKey: StagedRestore] {
    stageRestore(fromAgentRecords: file.worktrees.values.map { $0.layout.allAgentRecords() })
  }

  /// Build the staged-restore dict from persisted layouts. No `kill(2)` here;
  /// liveness check is the caller's responsibility in `.run`.
  nonisolated static func stageRestore(
    fromLayouts layouts: some Sequence<TerminalLayoutSnapshot>
  ) -> [PresenceKey: StagedRestore] {
    stageRestore(fromAgentRecords: layouts.map { $0.allAgentRecords() })
  }

  private nonisolated static func stageRestore(
    fromAgentRecords all: [[(surfaceID: UUID, records: [TerminalLayoutSnapshot.SurfaceAgentRecord])]]
  ) -> [PresenceKey: StagedRestore] {
    var staged: [PresenceKey: StagedRestore] = [:]
    for layout in all {
      for (surfaceID, records) in layout {
        for record in records {
          guard let agent = SkillAgent(rawValue: record.agent) else { continue }
          // Pid-less OSC records aren't restore-durable: they persist with no
          // pid, so they drop here and re-seed on the next OSC event post-relaunch.
          let pids = Set(record.pids.filter { $0 > 0 })
          guard !pids.isEmpty else { continue }
          staged[PresenceKey(agent: agent, surfaceID: surfaceID)] = StagedRestore(pids: pids)
        }
      }
    }
    return staged
  }

  /// Rejects non-positive pids; `kill(0, ...)` targets process groups, not
  /// individual processes. Treats EPERM as alive (sandboxes deny signaling
  /// live processes) and anything else as dead. Mirrors `ProcessLiveness.isRunning`.
  nonisolated static func isAlive(_ pid: pid_t) -> Bool {
    guard pid > 0 else { return false }
    let probeSucceeded = kill(pid, 0) == 0
    // Capture errno immediately so a future edit cannot clobber it first.
    let probeErrno = errno
    return probeSucceeded || probeErrno == EPERM
  }

  /// A hook event that raced ahead of the restore takes precedence.
  private static func applyRestore(
    records: [PresenceKey: RestoredRecord],
    into state: inout State
  ) -> Set<UUID> {
    var dirtySurfaces: Set<UUID> = []
    for (key, record) in records {
      if state.records[key] != nil { continue }
      // Restored records always have alive pids (pid-less OSC records are dropped in stageRestore).
      // A turn that ended while the app was closed reported to nobody, so nothing
      // is assumed: the agent reads idle until its next event.
      state.records[key] = PresenceRecord(pids: record.alivePids)
      dirtySurfaces.insert(key.surfaceID)
    }
    for surfaceID in dirtySurfaces { rebuildPresence(forSurface: surfaceID, in: &state) }
    return dirtySurfaces
  }

  /// The agents a surface shows: the one that reports its own state, or all of them.
  private static func rebuildPresence(forSurface surfaceID: UUID, in state: inout State) {
    if let reporting = reportingKey(on: surfaceID, in: state) {
      state.bySurface[surfaceID] = [reporting.agent]
      return
    }
    let agents = Set(
      state.records.compactMap { entry in
        entry.key.surfaceID == surfaceID ? entry.key.agent : nil
      },
    )
    if agents.isEmpty {
      state.bySurface.removeValue(forKey: surfaceID)
    } else {
      state.bySurface[surfaceID] = agents
    }
  }
}

extension AgentPresenceFeature.State {
  /// Sorted output so the persisted JSON stays diff-stable.
  func agentsBySurface() -> [UUID: [TerminalLayoutSnapshot.SurfaceAgentRecord]] {
    guard !records.isEmpty else { return [:] }
    var result: [UUID: [TerminalLayoutSnapshot.SurfaceAgentRecord]] = [:]
    for (key, record) in records {
      let entry = TerminalLayoutSnapshot.SurfaceAgentRecord(
        agent: key.agent.rawValue,
        pids: record.pids.sorted(),
        activity: record.activity.rawValue
      )
      result[key.surfaceID, default: []].append(entry)
    }
    for (id, entries) in result {
      result[id] = entries.sorted { $0.agent < $1.agent }
    }
    return result
  }
}

extension AgentPresenceFeature.State {
  /// False while another agent on the same surface covers this one.
  private func isShown(_ key: AgentPresenceFeature.PresenceKey) -> Bool {
    bySurface[key.surfaceID]?.contains(key.agent) == true
  }

  /// Agents on a single surface.
  func agents(forSurface id: UUID) -> Set<SkillAgent> {
    bySurface[id] ?? []
  }

  /// One `AgentInstance` per (surface, agent) pair across the given surface list.
  /// Duplicates preserved (a tab hosting two surfaces both running Claude shows
  /// two Claude badges). Sorted error-first, then awaiting-input, then by agent
  /// rawValue so iteration is stable across renders.
  func agents(across surfaceIDs: some Sequence<UUID>) -> [AgentPresenceFeature.AgentInstance] {
    surfaceIDs
      .flatMap { surfaceID -> [AgentPresenceFeature.AgentInstance] in
        (bySurface[surfaceID] ?? []).map { agent in
          let activity =
            records[AgentPresenceFeature.PresenceKey(agent: agent, surfaceID: surfaceID)]?.shownActivity ?? .idle
          return AgentPresenceFeature.AgentInstance(agent: agent, activity: activity)
        }
      }
      .sorted { lhs, rhs in
        let lhsError = lhs.activity == .error
        let rhsError = rhs.activity == .error
        if lhsError != rhsError { return lhsError }
        if lhs.awaitingInput != rhs.awaitingInput { return lhs.awaitingInput }
        return lhs.agent.rawValue < rhs.agent.rawValue
      }
  }

  /// The badge lineup and the aggregates a sidebar row derives from it, in a
  /// single pass over `records`.
  func rowSnapshot(across surfaceIDs: some Sequence<UUID>) -> AgentPresenceFeature.RowSnapshot {
    let surfaceSet = Set(surfaceIDs)
    var statuses: [AgentStatus] = []
    var isWorking = false
    for (key, record) in records where surfaceSet.contains(key.surfaceID) && isShown(key) {
      statuses.append(
        AgentStatus(
          agent: key.agent, surfaceID: key.surfaceID, state: record.state, readStatus: record.readStatus))
      if record.activity.isWorking { isWorking = true }
    }
    return AgentPresenceFeature.RowSnapshot(
      agents: agents(across: surfaceSet),
      statuses: statuses.sorted { $0.isBefore($1) },
      isWorking: isWorking
    )
  }

  /// Any agent on the listed surfaces is working (`busy`, or compacting inside a
  /// running turn). Awaiting-input is excluded: the agent is parked on the user,
  /// so it must not shimmer. Not gated by the badge toggle.
  func hasActivity(in surfaceIDs: some Sequence<UUID>) -> Bool {
    let surfaceSet = Set(surfaceIDs)
    return records.contains { entry in
      entry.value.activity.isWorking && surfaceSet.contains(entry.key.surfaceID) && isShown(entry.key)
    }
  }

  /// Any agent on the listed surfaces ended its turn in an API error.
  func hasError(in surfaceIDs: some Sequence<UUID>) -> Bool {
    let surfaceSet = Set(surfaceIDs)
    return records.contains { entry in
      entry.value.shownActivity == .error && surfaceSet.contains(entry.key.surfaceID) && isShown(entry.key)
    }
  }

  /// Any agent on the listed surfaces is compacting its context.
  func isCompacting(in surfaceIDs: some Sequence<UUID>) -> Bool {
    let surfaceSet = Set(surfaceIDs)
    return records.contains { entry in
      entry.value.activity == .compacting && surfaceSet.contains(entry.key.surfaceID) && isShown(entry.key)
    }
  }
}
