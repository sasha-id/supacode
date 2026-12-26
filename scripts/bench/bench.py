#!/usr/bin/env python3
"""Measures the Release build in scripts/bench/build.sh against Ghostty.

  bench.py isolation     launch once, prove nothing outside the scratch folder changed
  bench.py profile       stack samples of warm tab and worktree switches
  bench.py permissions   show what the helper app has been granted
  bench.py run           the full benchmark; writes .build/bench/results/<time>.json and .md

The app under test starts from an empty environment inside a sandbox, with its own
bundle id, home, config, zmx and socket folders. Nothing here uses the bundled
`supacode` CLI: without a socket it falls back to whichever Supacode is running.
"""
import argparse, collections, concurrent.futures, ctypes, datetime, hashlib, json, os, pathlib, pwd, shutil, signal, socket, statistics, subprocess, tempfile, time

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / ".build/bench"
HELPER = OUT / "SupacodeBenchHelper.app"
APPS = {
    "supacode": OUT / "SupacodeBench.app/Contents/MacOS/supacode",
    "ghostty": OUT / "GhosttyBench.app/Contents/MacOS/ghostty",
}
BUNDLES = {"supacode": "app.supabit.supacode.bench", "ghostty": "com.mitchellh.ghostty.bench"}
COMMAND_SECONDS = 0.6  # one press and release in helper.swift, pauses included
UID = os.getuid()
USER = pwd.getpwuid(UID)
HOME = pathlib.Path(USER.pw_dir)
LIVE_SOCKETS = pathlib.Path(f"/tmp/supacode-{UID}")
# Both apps read this. Opacity and blur are Supacode's bundled defaults, which
# stock Ghostty would not have.
GHOSTTY_CONFIG = """confirm-close-surface = false
unfocused-split-opacity = 1
window-save-state = never
auto-update = off
font-family = Menlo
font-size = 13
background-opacity = 0.9
background-blur = true
"""


def uptime():
    return time.clock_gettime(time.CLOCK_UPTIME_RAW)


def output(*command, **options):
    return subprocess.run(command, capture_output=True, text=True, **options).stdout


# --- What must not change ---------------------------------------------------


def url_handler():
    script = (
        'ObjC.import("AppKit");'
        '$.NSWorkspace.sharedWorkspace.URLForApplicationToOpenURL($.NSURL.URLWithString("supacode://x")).path.js'
    )
    return output("osascript", "-l", "JavaScript", "-e", script).strip()


def digest(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()[:16]
    except OSError:
        return None


def live_state():
    """Everything a second Supacode could disturb on this machine."""
    live = output("pgrep", "-f", "^/Applications/supacode.app/Contents/MacOS/supacode").split()
    zmx = pathlib.Path(output("getconf", "DARWIN_USER_TEMP_DIR").strip()) / f"zmx-{UID}"
    watched = [HOME / p for p in (
        ".claude/settings.json", ".codex/config.toml", ".codex/hooks.json", ".gemini/config/hooks.json",
        ".copilot/config.json", ".config/supacode/config.json", ".config/supacode/routes.json",
        ".config/supacode/repos.json", ".config/ghostty/config", ".zshrc")]
    def stamp(path):
        return (digest(path), path.stat().st_mtime) if path.exists() else None
    return {
        "live app pids": live,
        "live sockets": sorted((p.name, p.stat().st_ino) for p in LIVE_SOCKETS.iterdir()) if LIVE_SOCKETS.exists() else [],
        "live zmx sessions": sorted(p.name for p in zmx.iterdir() if p.is_socket()) if zmx.exists() else [],
        "supacode:// handler": url_handler(),
        "settings files": {str(p): stamp(p) for p in watched},
    }


# --- One isolated installation ----------------------------------------------


class RUsage(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(n, ctypes.c_uint64) for n in (
        "user", "system", "idle_wakeups", "interrupt_wakeups", "pageins", "wired", "resident",
        "footprint", "started", "exited")]


def usage(pid):
    info = RUsage()
    if ctypes.CDLL(None).proc_pid_rusage(pid, 0, ctypes.byref(info)) != 0:
        raise RuntimeError(f"cannot read usage of {pid}")
    seconds = (info.user + info.system) * 125 / 3 / 1e9  # mach ticks on Apple silicon
    return seconds, info.footprint / 2**20


class Install:
    sandboxed = True

    def __init__(self, kind, worktrees=1):
        self.kind = kind
        # Short: zmx session sockets must fit in sun_path.
        self.dir = pathlib.Path(tempfile.mkdtemp(prefix="scb.", dir="/private/tmp"))
        self.pid = None
        self.forget_preferences()
        for name in ("home", "config/ghostty", "config/supacode", "zdot", "tmp", "z", "state", "s"):
            (self.dir / name).mkdir(parents=True)
        (self.dir / "config/ghostty/config").write_text(GHOSTTY_CONFIG)
        # Only a plain interactive shell becomes a bench pane; the app's own
        # `zsh -l -c` helpers stay ordinary shells.
        (self.dir / "zdot/.zshrc").write_text(
            f'HISTFILE={self.dir}/zdot/history\n[[ -t 0 && -z $ZSH_EXECUTION_STRING ]] && BENCH_STATE={self.dir}/state exec {OUT}/pane\n')
        self.environment = {
            "HOME": f"{self.dir}/home", "CFFIXED_USER_HOME": f"{self.dir}/home", "USER": USER.pw_name,
            "LOGNAME": USER.pw_name, "SHELL": "/bin/zsh", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8", "TMPDIR": f"{self.dir}/tmp/", "ZDOTDIR": f"{self.dir}/zdot",
            "XDG_CONFIG_HOME": f"{self.dir}/config", "GIT_CONFIG_GLOBAL": "/dev/null",
            "ZMX_DIR": f"{self.dir}/z", "SUPACODE_BENCH_SOCKET_PATH": f"{self.dir}/s/app",
            "SUPACODE_PROFILE_TERMINAL": "1",
        }
        real_zmx = pathlib.Path(output("getconf", "DARWIN_USER_TEMP_DIR").strip()).resolve() / f"zmx-{UID}"
        (self.dir / "sandbox.sb").write_text(f"""(version 1)
(allow default)
(deny file-write* (subpath "{HOME}") (subpath "/private{LIVE_SOCKETS}") (subpath "{real_zmx}"))
(deny network* (subpath "/private{LIVE_SOCKETS}") (subpath "{real_zmx}"))
(deny network-outbound (remote ip))
; login is setuid and cannot run sandboxed; it only starts the bench pane.
(allow process-exec* (literal "/usr/bin/login") (with no-sandbox))
(deny file-read* (subpath "{HOME}/Library/Keychains"))
(deny mach-lookup (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc")
  (global-name "com.apple.secd"))
""")
        if kind == "supacode":
            self.seed(worktrees)

    def forget_preferences(self):
        """cfprefsd files these under the real home, whatever HOME says, but by bundle id."""
        subprocess.run(["defaults", "delete", BUNDLES[self.kind]], capture_output=True)

    def seed(self, count):
        repo = self.dir / "demo"
        git = ["git", "-c", "user.name=bench", "-c", "user.email=bench@example.invalid"]
        environment = {**self.environment}
        def run(*arguments):
            subprocess.run([*git, *arguments], check=True, capture_output=True, env=environment)
        run("init", "-b", "main", str(repo))
        (repo / "README.md").write_text("bench\n")
        run("-C", str(repo), "add", "README.md")
        tree = output(*git, "-C", str(repo), "write-tree", env=environment).strip()
        commit = output(*git, "-C", str(repo), "commit-tree", tree, "-m", "bench", env=environment).strip()
        run("-C", str(repo), "update-ref", "refs/heads/main", commit)
        for index in range(1, count):
            run("-C", str(repo), "worktree", "add", "-b", f"work-{index}", str(self.dir / f"w/{index:02}"))
        config = self.dir / "config/supacode"
        (config / "routes.json").write_text(json.dumps({"local": [str(repo)], "remote": []}))
        (config / "config.json").write_text(json.dumps({
            "appearanceMode": "dark", "analyticsEnabled": False, "crashReportsEnabled": False,
            "confirmQuitMode": "never", "confirmCloseSurface": False, "confirmCloseTab": "never",
            "systemNotificationsEnabled": False, "githubIntegrationEnabled": False,
            "terminateSessionsOnQuit": False}))

    def require_isolation(self):
        """The four settings that keep the app away from the live installation."""
        scratch = self.dir.resolve()
        for name in ("ZMX_DIR", "SUPACODE_BENCH_SOCKET_PATH", "XDG_CONFIG_HOME", "CFFIXED_USER_HOME", "ZDOTDIR"):
            value = self.environment.get(name)
            if not value or not pathlib.Path(value).resolve().is_relative_to(scratch):
                raise SystemExit(f"refusing to launch: {name}={value!r} is not inside {scratch}")
        if len(self.environment["SUPACODE_BENCH_SOCKET_PATH"] + "-signals") > 100:
            raise SystemExit("refusing to launch: the socket path is too long")

    def panes(self):
        return len(list((self.dir / "state").glob("pane-*")))

    def launch(self):
        self.require_isolation()
        self.signposts = open(self.dir / "signposts.ndjson", "ab")
        self.stream = subprocess.Popen(
            ["log", "stream", "--signpost", "--style", "ndjson", "--predicate",
             'subsystem == "app.supabit.supacode" AND category == "TerminalPerformance"'],
            stdout=self.signposts, stderr=subprocess.DEVNULL)
        time.sleep(1)
        started = uptime()
        self.wall_offset = time.time() - started
        with open(self.dir / "app.log", "ab") as log:
            wrapper = ["/usr/bin/sandbox-exec", "-f", str(self.dir / "sandbox.sb")] if self.sandboxed else []
            self.process = subprocess.Popen(
                # macOS keeps window state by bundle id outside the scratch folder, and
                # restoring "no window" starts the app without one. Ghostty has its own setting.
                [*wrapper, str(APPS[self.kind]), *(["-ApplePersistenceIgnoreState", "YES"] if self.kind == "supacode" else [])],
                env=self.environment, cwd=self.dir / "home", stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        self.pid = self.process.pid  # sandbox-exec execs in place
        return started

    def timed_launch(self, pane):
        """Launches with the helper already waiting."""
        file, result = self.dir / "launch", self.dir / "result.json"
        ready = self.dir / "launch.ready"
        for path in (file, result, ready):
            path.unlink(missing_ok=True)
        with concurrent.futures.ThreadPoolExecutor() as pool:
            helper = pool.submit(run_helper, [
                "--scenario", "launch", "--launchfile", str(file), "--state", f"{self.dir}/state",
                "--kind", self.kind, "--out", str(result), "--pane", str(pane)], result)
            deadline = time.time() + 20
            while not ready.exists() and not helper.done() and time.time() < deadline:
                time.sleep(0.02)
            started = self.launch()
            partial = self.dir / "launch.partial"
            partial.write_text(f"{self.pid} {started}")
            partial.rename(file)
            return helper.result()

    def float_window(self):
        """A tiling window manager would undo the common window size, so take the bench
        window, and only that one, out of its layout."""
        yabai = shutil.which("yabai")
        deadline = time.time() + 15
        while yabai and time.time() < deadline:
            windows = json.loads(output(yabai, "-m", "query", "--windows") or "[]")
            own = [w for w in windows if w["pid"] == self.pid and w["role"] == "AXWindow"]
            for window in own:
                if not window["is-floating"]:
                    subprocess.run([yabai, "-m", "window", str(window["id"]), "--toggle", "float"], capture_output=True)
            if own:
                return
            time.sleep(0.3)

    def helper(self, scenario, **options):
        self.float_window()
        result = self.dir / "result.json"
        result.unlink(missing_ok=True)
        arguments = ["--scenario", scenario, "--pid", str(self.pid), "--state", f"{self.dir}/state",
                     "--kind", self.kind, "--out", str(result)]
        for name, value in options.items():
            arguments += [f"--{name}", str(value)]
        return run_helper(arguments, result)

    def agent_status_changes(self, count):
        """Status changes over the socket agent hooks use, one autosave apart. Without
        a pid, because the app ignores one that never announced a session."""
        surfaces = [p.name.removeprefix("supa-") for p in (self.dir / "z").glob("supa-*")]
        for index in range(count):
            event = "busy" if index % 2 == 0 else "idle"
            with socket.socket(socket.AF_UNIX) as connection:
                connection.connect(self.environment["SUPACODE_BENCH_SOCKET_PATH"])
                connection.sendall(json.dumps({"signal": "claude", "surface_id": surfaces[0],
                                               "metadata": f"event={event}"}).encode())
                connection.shutdown(socket.SHUT_WR)
                connection.recv(64)
            time.sleep(2)

    def quit(self):
        if self.pid is None:
            return
        # Autosave is debounced by a second; a restored launch needs that write.
        time.sleep(2)
        self.process.send_signal(signal.SIGTERM)
        try:
            self.process.wait(10)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.stream.terminate()
        self.stream.wait()
        self.signposts.close()
        self.pid = None

    def busy_turns(self):
        """Start and end of each long main-thread turn, on the helper's clock."""
        turns = []
        for line in (self.dir / "signposts.ndjson").read_text(errors="replace").splitlines():
            try:
                entry = json.loads(line)
                if entry.get("signpostName") == "Main thread busy":
                    end = datetime.datetime.strptime(entry["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z").timestamp() - self.wall_offset
                    turns.append((end - float(entry["eventMessage"]) / 1000, end))
            except (ValueError, KeyError):
                continue
        return turns

    def signpost_values(self):
        values = collections.defaultdict(list)
        for line in (self.dir / "signposts.ndjson").read_text(errors="replace").splitlines():
            try:
                entry = json.loads(line)
                if entry.get("signpostType") == "event":
                    values[entry["signpostName"]].append(float(entry["eventMessage"]))
            except (ValueError, KeyError):
                continue
        return values

    def close(self):
        self.quit()
        if self.kind == "supacode":
            zmx = APPS["supacode"].parents[1] / "Resources/zmx/zmx"
            environment = {**self.environment}
            for session in (self.dir / "z").glob("supa-*"):
                if session.is_socket():
                    subprocess.run([zmx, "kill", session.name], env=environment, capture_output=True)
            left = [p.name for p in (self.dir / "z").glob("supa-*") if p.is_socket()]
            if left:
                print(f"warning: kept {self.dir}, these bench sessions did not end: {left}")
                return
        self.forget_preferences()
        shutil.rmtree(self.dir)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


def run_helper(arguments, result):
    # Through LaunchServices, so macOS checks the helper's own permissions
    # instead of those of the terminal this script runs in.
    subprocess.run(["open", "-n", "-W", "-g", str(HELPER), "--args", *arguments], check=True)
    return json.loads(result.read_text()) if result.exists() else {"error": "the helper wrote no result"}


# --- Commands ---------------------------------------------------------------


def permissions():
    with tempfile.TemporaryDirectory(dir="/private/tmp") as folder:
        result = pathlib.Path(folder) / "result.json"
        return run_helper(["--scenario", "permissions", "--out", str(result)], result)["permissions"]


def isolation():
    before = live_state()
    with Install("supacode", worktrees=2) as install:
        install.launch()
        time.sleep(12)
        alive = install.process.poll() is None
        files = output("lsof", "-nP", "-p", str(install.pid))
        real_home = [l for l in files.splitlines() if f" {HOME}/" in l]
        sockets = sorted(str(p.relative_to(install.dir)) for p in (install.dir / "s").iterdir())
        print("app running:", alive)
        print("own sockets:", sockets)
        print("files written under the scratch home:")
        for path in sorted((install.dir / "home").rglob("*")):
            if path.is_file():
                print("  ", path.relative_to(install.dir))
        print("open files under the real home:", *(real_home or ["none"]), sep="\n   ")
        print("app log tail:", (install.dir / "app.log").read_text(errors="replace")[-1500:])
        during = live_state()
    after = live_state()
    for name in before:
        same = before[name] == during[name] == after[name]
        print(("unchanged" if same else "CHANGED  "), name)
        if not same:
            print("   before", before[name], "\n   during", during[name], "\n   after ", after[name])
    return 0 if alive and before == during == after and sockets else 1


def load():
    top = output("top", "-l", "2", "-n", "0", "-s", "1").splitlines()
    cpu = [l for l in top if l.startswith("CPU usage")][-1]
    return {"load average": [round(v, 1) for v in os.getloadavg()], "cpu": cpu.removeprefix("CPU usage: ")}


def summary(values):
    ordered = sorted(values)
    def percentile(fraction):
        return ordered[min(len(ordered) - 1, max(0, -(-len(ordered) * fraction // 100) - 1))]
    return {"n": len(ordered), "p50": round(statistics.median(ordered), 2),
            "p95": round(percentile(95), 2), "max": round(ordered[-1], 2)}


class Results:
    def __init__(self):
        self.samples = collections.defaultdict(lambda: collections.defaultdict(list))
        self.commands = []
        self.main_thread = collections.defaultdict(list)
        self.misses, self.busy, self.idle, self.loads, self.displays, self.errors = {}, {}, [], [], set(), []

    def scenario(self, install, scenario, **options):
        machine = load()
        result = install.timed_launch(**options) if scenario == "launch" else install.helper(scenario, **options)
        if install.kind == "supacode" and result.get("timeline"):
            time.sleep(2)  # `log stream` lags
            turns = install.busy_turns()
            for name, start, shown in result["timeline"]:
                self.main_thread[name].append(
                    sum(max(0, min(end, shown) - max(begin, start)) for begin, end in turns) * 1000)
        self.loads.append({"app": install.kind, "scenario": scenario, "before": machine, "after": load()})
        for name, values in result.get("samples", {}).items():
            self.samples[name][install.kind] += values
        for name, count in result.get("misses", {}).items():
            key = f"{install.kind}: {name}"
            self.misses[key] = self.misses.get(key, 0) + count
        if "display" in result:
            self.displays.add(result["display"])
        if "error" in result:
            self.errors.append(f"{install.kind} {scenario}: {result['error']}")
            print("   ", self.errors[-1])
        return "error" not in result

    def busy_during(self, install, name, action):
        """Main-thread turns caused by `action` alone. `log stream` lags by up to a second or two."""
        time.sleep(2)
        seen = len(install.signpost_values()["Main thread busy"])
        action()
        time.sleep(2)
        self.busy[name] = install.signpost_values()["Main thread busy"][seen:]

    def command_key(self, install, worktrees, count, idle, **options):
        """CPU per Command press; the one-press run cancels out what the helper itself
        causes, and the idle use measured just before is taken off."""
        spent = []
        for presses in (1, count + 1):
            start, _ = usage(install.pid)
            if not self.scenario(install, "command", count=presses, **options):
                return
            spent.append(usage(install.pid)[0] - start)
        self.commands.append({"worktrees": worktrees, "presses": count,
                              "cpu ms": round((spent[1] - spent[0]) / count * 1000 - idle * COMMAND_SECONDS * 10, 2)})

    def collect_signposts(self, install, scenario):
        for name, values in install.signpost_values().items():
            if name == "Main thread busy":
                self.busy.setdefault(scenario, []).extend(values)
            else:
                self.samples[f"in-app: {name}"][install.kind] += values

    def write(self, options):
        folder = OUT / "results"
        folder.mkdir(parents=True, exist_ok=True)
        table = {n: {k: summary(v) for k, v in kinds.items() if v} for n, kinds in self.samples.items()}
        busy = {s: {**summary(v), "over 50 ms": sum(x > 50 for x in v), "over 250 ms": sum(x > 250 for x in v)}
                for s, v in self.busy.items() if v}
        document = {
            "commit": output("git", "-C", str(ROOT), "rev-parse", "HEAD").strip(),
            "uncommitted changes": bool(output("git", "-C", str(ROOT), "status", "--porcelain").strip()),
            "machine": output("sysctl", "-n", "machdep.cpu.brand_string").strip(),
            "macOS": output("sw_vers", "-productVersion").strip(),
            "power": output("pmset", "-g", "batt").splitlines()[0],
            "Ghostty": output("defaults", "read", "/Applications/Ghostty.app/Contents/Info", "CFBundleShortVersionString").strip(),
            "options": vars(options), "displays": sorted(self.displays), "milliseconds": table,
            "main thread busy between key and frame": {n: summary(v) for n, v in self.main_thread.items()},
            "main thread turns over 8.3 ms": busy, "idle": self.idle, "Command key": self.commands, "missed": self.misses,
            "errors": self.errors, "load": self.loads, "raw": self.samples,
            "raw main thread": self.main_thread,
        }
        path = folder / f"{datetime.datetime.now():%Y-%m-%d_%H-%M-%S}.json"
        path.write_text(json.dumps(document, indent=1))
        lines = [f"# Performance baseline, {document['commit'][:8]}", "",
                 f"{document['machine']}, macOS {document['macOS']}, {'; '.join(document['displays'])}", "",
                 "| Milliseconds | App | n | p50 | p95 | max |", "| --- | --- | --- | --- | --- | --- |"]
        for name, kinds in table.items():
            for kind, s in kinds.items():
                lines.append(f"| {name} | {kind} | {s['n']} | {s['p50']} | {s['p95']} | {s['max']} |")
        lines += ["", "| Of that, main thread busy in turns over 8.3 ms (Supacode) | p50 | p95 | max |",
                  "| --- | --- | --- | --- |"]
        for name, values in self.main_thread.items():
            s = summary(values)
            lines.append(f"| {name} | {s['p50']} | {s['p95']} | {s['max']} |")
        lines += ["", "| Main thread busy (Supacode) | turns over 8.3 ms | p95 | max | over 50 ms | over 250 ms |",
                  "| --- | --- | --- | --- | --- | --- |"]
        for name, s in busy.items():
            lines.append(f"| {name} | {s['n']} | {s['p95']} | {s['max']} | {s['over 50 ms']} | {s['over 250 ms']} |")
        lines += ["", "| Idle | worktrees | CPU % of one core | memory MiB |", "| --- | --- | --- | --- |"]
        for row in self.idle:
            lines.append(f"| {row['app']} | {row['worktrees']} | {row['cpu']} | {row['memory']} |")
        lines += ["", "| Command key press and release (Supacode) | presses | CPU ms each |", "| --- | --- | --- |"]
        for row in self.commands:
            lines.append(f"| {row['worktrees']} worktrees | {row['presses']} | {row['cpu ms']} |")
        lines += ["", f"No main thread turn over 8.3 ms: {', '.join(s for s, v in self.busy.items() if not v) or 'none'}."]
        loads = [l["before"]["load average"][0] for l in self.loads] or [0]
        lines += ["", f"Load average during the run: {min(loads)} to {max(loads)} on {os.cpu_count()} cores.",
                  f"Missed (no matching frame within 3 s): {self.misses or 'none'}.", f"Errors: {self.errors or 'none'}.", ""]
        path.with_suffix(".md").write_text("\n".join(lines))
        print("\n".join(lines))
        print(path)


def run(options):
    granted = permissions()
    if not all(granted.values()):
        raise SystemExit(f"{HELPER} still needs: {', '.join(k for k, v in granted.items() if not v)}")
    before = live_state()
    Install.sandboxed = not options.no_sandbox
    results = Results()
    fast, slow = (20, 5) if options.quick else (200, 30)
    display = {"display": options.display}
    try:
        for kind in options.apps.split(","):
            for scenario, count in (("typing", fast), ("busy", fast), ("tabs", fast), ("focus", fast),
                                    ("splits", slow), ("newtabs", slow)):
                print(kind, scenario)
                with Install(kind) as install:
                    install.launch()
                    time.sleep(5)
                    results.scenario(install, scenario, count=count, **display)
                    results.collect_signposts(install, scenario)
                    if scenario == "tabs" and kind == "supacode":
                        for _ in range(1 if options.quick else 7):
                            install.quit()
                            install.launch()
                            time.sleep(5)
                            results.scenario(install, "coldtabs", **display)
            print(kind, "launch")
            with Install(kind) as install:
                install.launch()
                time.sleep(5)
                install.helper("typing", count=1, **display)
                for _ in range(3 if options.quick else 15):
                    install.quit()
                    pane = 0 if kind == "supacode" else install.panes()
                    results.scenario(install, "launch", pane=pane)
            if kind == "supacode":
                print(kind, "worktrees")
                with Install(kind, worktrees=8) as install:
                    install.launch()
                    time.sleep(5)
                    results.scenario(install, "worktrees", count=fast, **display)
                    results.collect_signposts(install, "worktrees")
                    for _ in range(1 if options.quick else 5):
                        install.quit()
                        install.launch()
                        time.sleep(5)
                        results.scenario(install, "cold", **display)
            for count in (1, 8, 30) if kind == "supacode" else (1,):
                print(kind, "idle with", count)
                with Install(kind, worktrees=count) as install:
                    install.launch()
                    time.sleep(5)
                    if not results.scenario(install, "visit" if kind == "supacode" else "typing", count=count, **display):
                        continue
                    time.sleep(10)
                    seconds = 5 if options.quick else 30
                    start, _ = usage(install.pid)
                    time.sleep(seconds)
                    end, memory = usage(install.pid)
                    results.idle.append({"app": kind, "worktrees": count, "memory": round(memory),
                                         "cpu": round((end - start) / seconds * 100, 2)})
                    if kind == "supacode":
                        results.command_key(install, count, 10 if options.quick else 100,
                                            idle=results.idle[-1]["cpu"], **display)
                        results.busy_during(install, f"agent status changes, {count} worktrees",
                                            lambda: install.agent_status_changes(4 if options.quick else 20))
    finally:
        after = live_state()
        for name in before:
            if before[name] != after[name]:
                results.errors.append(f"changed during the run: {name}")
        results.write(options)


def profile(options):
    """Samples Supacode's stacks while it only switches; apart from `run`, as sampling slows it down."""
    folder = OUT / "results"
    folder.mkdir(parents=True, exist_ok=True)
    Install.sandboxed = not options.no_sandbox
    for scenario, worktrees in (("tabs", 1), ("worktrees", 8)):
        with Install("supacode", worktrees=worktrees) as install:
            install.launch()
            time.sleep(5)
            with concurrent.futures.ThreadPoolExecutor() as pool:
                helper = pool.submit(install.helper, scenario, count=200, display=options.display)
                time.sleep(25)  # opening the tabs or worktrees comes first
                path = folder / f"profile-{scenario}.txt"
                subprocess.run(["sample", str(install.pid), "12", "1", "-mayDie", "-file", str(path)], capture_output=True)
                result = helper.result()
            print(path, result.get("error", ""), {n: summary(v) for n, v in result.get("samples", {}).items()})


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["run", "profile", "isolation", "permissions"])
    parser.add_argument("--display", choices=["builtin", "external"], default="external")
    parser.add_argument("--apps", default="supacode,ghostty")
    parser.add_argument("--quick", action="store_true", help="few samples, to check that everything works")
    parser.add_argument("--no-sandbox", action="store_true",
                        help="drop the second barrier, to see whether it costs latency")
    options = parser.parse_args()
    if options.command == "permissions":
        print(permissions())
    elif options.command == "isolation":
        raise SystemExit(isolation())
    elif options.command == "profile":
        profile(options)
    else:
        run(options)


if __name__ == "__main__":
    main()
