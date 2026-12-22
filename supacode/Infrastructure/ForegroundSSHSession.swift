import Darwin
import Foundation
import SupacodeSettingsShared

/// The `ssh` process a terminal surface is currently showing.
nonisolated struct ForegroundSSHSession: Equatable, Sendable {
  let processID: pid_t
  /// Tells a reused pid apart from the original process.
  let startTime: Date
  let target: SSHSessionTarget
  /// Relative `-i` and `-F` paths resolve against it.
  let workingDirectory: URL?

  /// `nil` when the surface's foreground program is not an `ssh` with a certain
  /// destination. Blocks for at most about 100 ms.
  static func resolve(surfaceID: UUID) -> ForegroundSSHSession? {
    let socketPath = ZmxSocketBudget.socketDir() + "/" + ZmxSessionID.make(surfaceID: surfaceID)
    guard
      let rootPID = ZmxSessionProbe.sessionRootPID(socketPath: socketPath),
      let process = ForegroundSSHProcess.find(sessionRootPID: rootPID),
      let target = SSHSessionTarget(arguments: process.arguments)
    else { return nil }
    return ForegroundSSHSession(
      processID: process.processID,
      startTime: process.startTime,
      target: target,
      workingDirectory: process.workingDirectory
    )
  }
}

/// The `ssh` in the foreground of a terminal session, as the kernel reports it.
nonisolated struct ForegroundSSHProcess: Equatable, Sendable {
  let processID: pid_t
  let startTime: Date
  let arguments: [String]
  let workingDirectory: URL?

  /// One process from the kernel's table.
  struct Snapshot: Equatable, Sendable {
    var processID: pid_t
    var parentID: pid_t
    var groupID: pid_t
    /// Base name of the executable, cut to 16 bytes by the kernel.
    var name: String
    var startTime: Date
    /// Controlling terminal; `nil` without one.
    var terminal: dev_t?
    /// The process group in the foreground of `terminal`.
    var foregroundGroupID: pid_t
  }

  /// `sessionRootPID` is any process on the terminal, normally the session's shell.
  static func find(sessionRootPID: pid_t) -> ForegroundSSHProcess? {
    guard
      let root = Snapshot(processID: sessionRootPID),
      let session = session(among: Snapshot.group(root.foregroundGroupID), root: root),
      // An ssh reading something else runs beside what the terminal shows, like `ssh host &` in a script.
      standardInputDevice(of: session.processID) == root.terminal
    else { return nil }
    return ForegroundSSHProcess(matching: session)
  }

  /// Programs that hand the terminal to an `ssh` they start: shells, and bun, which runs `nyx --host`.
  private static let launcherNames: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "bun"]

  /// The `ssh` that owns the foreground of `root`'s terminal: the group leader, or the only thing a chain
  /// of launchers from the leader down runs. `nil` when anything but its own children shares the group.
  static func session(among processes: [Snapshot], root: Snapshot) -> Snapshot? {
    guard let terminal = root.terminal, root.foregroundGroupID > 0 else { return nil }
    var others = processes.filter {
      $0.terminal == terminal && $0.groupID == root.foregroundGroupID
        && $0.foregroundGroupID == root.foregroundGroupID
    }
    guard let leader = others.firstIndex(where: { $0.processID == root.foregroundGroupID }) else { return nil }
    var session = others.remove(at: leader)
    while session.name != "ssh" {
      guard
        launcherNames.contains(session.name),
        let child = others.firstIndex(where: { $0.parentID == session.processID })
      else { return nil }
      session = others.remove(at: child)
    }
    // ProxyJump and ProxyCommand run below the session's ssh, often as further ssh processes.
    var family: Set = [session.processID]
    while let child = others.firstIndex(where: { family.contains($0.parentID) }) {
      family.insert(others.remove(at: child).processID)
    }
    return others.isEmpty ? session : nil
  }

  /// Parses a `KERN_PROCARGS2` buffer: argc, the executable path NUL-padded to 8 bytes, argc
  /// NUL-terminated arguments, then the environment. `nil` unless every argument is certain.
  static func arguments(parsing buffer: [UInt8]) -> [String]? {
    let countSize = MemoryLayout<Int32>.size
    guard buffer.count > countSize else { return nil }
    let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
    let strings = buffer[countSize...]
    guard count > 0, let pathEnd = strings.firstIndex(of: 0), pathEnd > countSize else { return nil }
    let pathSize = (pathEnd - countSize + 8) / 8 * 8
    // An empty first argument looks like more padding. Skipping it would take a variable for an argument.
    guard
      let first = strings[pathEnd...].firstIndex(where: { $0 != 0 }),
      first == countSize + pathSize
    else { return nil }

    var rest = strings[first...]
    var arguments: [String] = []
    for _ in 0..<count {
      guard
        let end = rest.firstIndex(of: 0),
        let argument = String(validating: rest[..<end], as: UTF8.self)
      else { return nil }
      arguments.append(argument)
      rest = rest[(end + 1)...]
    }
    return arguments
  }

  private static func arguments(of processID: pid_t) -> [String]? {
    var name = [CTL_KERN, KERN_PROCARGS2, processID]
    var buffer = [UInt8](repeating: 0, count: Int(ARG_MAX))
    var size = buffer.count
    guard sysctl(&name, u_int(name.count), &buffer, &size, nil, 0) == 0 else { return nil }
    return arguments(parsing: Array(buffer.prefix(size)))
  }

  private static func workingDirectory(of processID: pid_t) -> URL? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(processID, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    guard let path = string(info.pvi_cdir.vip_path), !path.isEmpty else { return nil }
    return URL(filePath: path, directoryHint: .isDirectory)
  }

  /// Reads a C character array, which Swift imports as a tuple.
  fileprivate static func string<Characters>(_ characters: Characters) -> String? {
    withUnsafeBytes(of: characters) { String(validating: $0.prefix { $0 != 0 }, as: UTF8.self) }
  }

  private static func standardInputDevice(of processID: pid_t) -> dev_t? {
    var info = vnode_fdinfo()
    let size = Int32(MemoryLayout<vnode_fdinfo>.size)
    guard proc_pidfdinfo(processID, STDIN_FILENO, PROC_PIDFDVNODEINFO, &info, size) == size else { return nil }
    return dev_t(bitPattern: info.pvi.vi_stat.vst_rdev)
  }
}

nonisolated extension ForegroundSSHProcess {
  /// Reads the rest of `snapshot`'s process; `nil` when its pid, group or terminal changed meanwhile.
  init?(matching snapshot: Snapshot) {
    guard let arguments = Self.arguments(of: snapshot.processID) else { return nil }
    let workingDirectory = Self.workingDirectory(of: snapshot.processID)
    guard Snapshot(processID: snapshot.processID) == snapshot else { return nil }
    self.init(
      processID: snapshot.processID,
      startTime: snapshot.startTime,
      arguments: arguments,
      workingDirectory: workingDirectory
    )
  }
}

nonisolated extension ForegroundSSHProcess.Snapshot {
  init?(processID: pid_t) {
    guard let process = Self.query(KERN_PROC_PID, processID).first else { return nil }
    self = process
  }

  static func group(_ groupID: pid_t) -> [Self] {
    query(KERN_PROC_PGRP, groupID)
  }

  private static func query(_ selector: Int32, _ argument: Int32) -> [Self] {
    var name = [CTL_KERN, KERN_PROC, selector, argument]
    let stride = MemoryLayout<kinfo_proc>.stride
    var size = 0
    // The size the kernel asks for leaves room for a few new processes.
    guard sysctl(&name, u_int(name.count), nil, &size, nil, 0) == 0 else { return [] }
    var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
    guard sysctl(&name, u_int(name.count), &processes, &size, nil, 0) == 0 else { return [] }
    return processes.prefix(size / stride).map(Self.init)
  }

  private init(_ info: kinfo_proc) {
    let started = info.kp_proc.p_un.__p_starttime
    self.init(
      processID: info.kp_proc.p_pid,
      parentID: info.kp_eproc.e_ppid,
      groupID: info.kp_eproc.e_pgid,
      name: ForegroundSSHProcess.string(info.kp_proc.p_comm) ?? "",
      startTime: Date(timeIntervalSince1970: Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000),
      // NODEV
      terminal: info.kp_eproc.e_tdev == -1 ? nil : info.kp_eproc.e_tdev,
      foregroundGroupID: info.kp_eproc.e_tpgid
    )
  }
}
