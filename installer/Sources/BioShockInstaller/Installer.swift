// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Braden Bowdish
// The installer's state, and the build it runs: setup.sh and build_app.sh, one step after another.
import AppKit
import Foundation

struct Step: Identifiable {
  enum Kind { case code, python, ffmpeg, config, translate, compile, app, copy }
  enum State { case waiting, running, done, skipped, failed }
  let kind: Kind
  var id: Kind { kind }
  var title: String
  var note = ""
  var state = State.waiting
  /// nil: no measure of how far along it is
  var progress: Double?
  var started: Date?
  var finished: Date?
}

@MainActor
final class Installer: ObservableObject {
  enum Page: Int, CaseIterable {
    case welcome, requirements, game, options, install, finish
    var title: String {
      switch self {
      case .welcome: "Introduction"
      case .requirements: "Requirements"
      case .game: "Your Game"
      case .options: "Options"
      case .install: "Build"
      case .finish: "Done"
      }
    }
  }

  static let repoURL = "https://github.com/bmbowdish/bioshock-infinite-recomp"
  static let appName = "BioShockInfiniteRecomp.app"
  /// The built app's bundle identifier (scripts/bundle.sh): its settings hold where the game is (GamePath).
  static let appBundleID = "local.recomp.bioshockinfinite"

  @Published var page = Page.welcome

  @Published var requirements: [Requirement] = []
  @Published var checking = false
  var requirementsMet: Bool { !requirements.isEmpty && !requirements.contains { $0.state == .missing } }

  @Published var gameApp: URL? { didSet { inspectGame() } }
  @Published var game: GameReport?
  @Published var inspecting = false

  /// The checkout this app was built in; when there is one, the build uses it.
  let embeddedCheckout = enclosingCheckout()
  @Published var codeDir: URL
  @Published var installFFmpeg = true
  @Published var copyToApplications = true
  @Published var translateAgain = false

  @Published var steps: [Step] = []
  @Published var log: [String] = []
  @Published var running = false
  @Published var failure: String?
  @Published var installedApp: URL?

  private var job: Job?
  private var activity: NSObjectProtocol?
  private var logHandle: FileHandle?
  static let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/BioShock Mac Installer.log")

  init() {
    let d = UserDefaults.standard
    codeDir =
      embeddedCheckout
      ?? d.string(forKey: "codeDir").map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("bioshock-infinite-recomp")
    // the game: the one chosen here before, or one found in the Mac's Steam libraries
    if let p = d.string(forKey: "gameApp"), FileManager.default.fileExists(atPath: p) {
      gameApp = URL(fileURLWithPath: p)
    } else {
      gameApp = GameReport.findGame()
    }
    inspectGame()
  }

  // MARK: Requirements

  func checkRequirements() {
    checking = true
    let dir = codeDir
    Task.detached {
      let r = Requirements.check(codeDir: dir)
      await MainActor.run {
        self.requirements = r
        self.checking = false
      }
    }
  }

  /// Opens Apple's installer for the command line tools (it runs on its own; the page checks again by itself).
  func installCommandLineTools() {
    Shell.capture(["xcode-select", "--install"])
  }

  /// FFmpeg can be added by the installer: Homebrew is there, and FFmpeg isn't yet.
  var canInstallFFmpeg: Bool {
    requirements.first { $0.id == "ffmpeg" }?.state == .warning && Requirements.brew != nil
  }

  // MARK: The game

  /// Reads the game's executable and checks its SHA-256 (about 44 MB) off the main thread.
  func inspectGame() {
    guard let app = gameApp else {
      game = nil
      return
    }
    inspecting = true
    Task.detached {
      let report = GameReport.inspect(app)
      await MainActor.run {
        guard self.gameApp == app else { return }
        self.game = report
        self.inspecting = false
      }
    }
  }

  func chooseGame() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.treatsFilePackagesAsDirectories = false
    panel.message = "Choose BioShock3.app, the game Steam installed (or the folder it is in)."
    panel.prompt = "Choose"
    if let gameApp { panel.directoryURL = gameApp.deletingLastPathComponent() }
    if panel.runModal() == .OK, let url = panel.url { gameApp = GameReport.gameApp(from: url) }
  }

  // MARK: Where the code goes

  /// nil when the folder will do: it holds the code already, or it is empty or not there yet.
  var codeDirProblem: String? {
    if isCheckout(codeDir) { return nil }
    let fm = FileManager.default
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: codeDir.path, isDirectory: &isDir) {
      if !isDir.boolValue { return "There is a file with that name." }
      let kids = ((try? fm.contentsOfDirectory(atPath: codeDir.path)) ?? []).filter { $0 != ".DS_Store" }
      if !kids.isEmpty { return "This folder has other things in it. Choose an empty folder, or a new one." }
    }
    if codeDir.path.contains(" ") { return "The build can't work in a folder whose path has spaces in it." }
    return nil
  }

  func chooseCodeFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.message = "Choose where the port's code goes. A folder named bioshock-infinite-recomp is made in it."
    panel.prompt = "Choose"
    if panel.runModal() == .OK, let url = panel.url {
      codeDir = isCheckout(url) ? url : url.appendingPathComponent("bioshock-infinite-recomp")
    }
  }

  var hasTranslation: Bool {
    FileManager.default.fileExists(atPath: codeDir.appendingPathComponent("gen2/tables.c").path)
  }

  // MARK: The build

  func startInstall() {
    guard let gameApp else { return }
    let d = UserDefaults.standard
    d.set(gameApp.path, forKey: "gameApp")
    if embeddedCheckout == nil { d.set(codeDir.path, forKey: "codeDir") }
    var s: [Step] = [
      Step(kind: .code, title: isCheckout(codeDir) ? "Download the rest of the port" : "Download the port"),
      Step(kind: .python, title: "Set up the build tools"),
    ]
    if installFFmpeg && canInstallFFmpeg { s.append(Step(kind: .ffmpeg, title: "Install FFmpeg, for the videos")) }
    s += [
      Step(kind: .config, title: "Connect to your game"),
      Step(kind: .translate, title: "Convert the game"),
      Step(kind: .compile, title: "Build the game (the longest step)"),
      Step(kind: .app, title: "Make the app"),
    ]
    if copyToApplications { s.append(Step(kind: .copy, title: "Put it in your Applications folder")) }
    steps = s
    log = []
    page = .install
    run()
  }

  /// Runs the steps not done yet: from the start, or from the one that failed.
  func run() {
    guard !running else { return }
    running = true
    failure = nil
    openLog()
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiated, .idleSystemSleepDisabled], reason: "Building BioShock Infinite")
    Task {
      for i in steps.indices where steps[i].state != .done && steps[i].state != .skipped {
        steps[i].state = .running
        steps[i].started = Date()
        steps[i].finished = nil
        steps[i].note = ""
        steps[i].progress = nil
        append("==> \(steps[i].title)")
        let ok = await perform(i)
        steps[i].finished = Date()
        if job?.stopped == true {
          steps[i].state = .failed
          failure = "You stopped the install. Click Try Again to pick up where it left off."
          break
        }
        if !ok {
          steps[i].state = .failed
          if failure == nil { failure = diagnose(steps[i]) }
          break
        }
        if steps[i].state == .running { steps[i].state = .done }
      }
      job = nil
      running = false
      if let activity { ProcessInfo.processInfo.endActivity(activity) }
      activity = nil
      try? logHandle?.close()
      logHandle = nil
      if failure == nil {
        page = .finish
        NSApp.requestUserAttention(.informationalRequest)
      }
    }
  }

  func stop() { job?.stop() }

  /// How much of the whole install is done, from 0 to 1: each step weighted by about how long it takes.
  var overallProgress: Double {
    func weight(_ k: Step.Kind) -> Double {
      switch k {
      case .code: 5
      case .python: 4
      case .ffmpeg: 10
      case .config: 1
      case .translate: 15
      case .compile: 60
      case .app: 4
      case .copy: 1
      }
    }
    let total = steps.reduce(0) { $0 + weight($1.kind) }
    guard total > 0 else { return 0 }
    let done = steps.reduce(0.0) { sum, s in
      switch s.state {
      case .done, .skipped: sum + weight(s.kind)
      case .running: sum + weight(s.kind) * (s.progress ?? 0.3)
      default: sum
      }
    }
    return done / total
  }

  /// A plain-words reason for a failed step, from the end of its output.
  private func diagnose(_ step: Step) -> String {
    let tail = log.suffix(80).joined(separator: "\n").lowercased()
    if tail.contains("could not resolve host") || tail.contains("failed to connect")
      || tail.contains("network is unreachable")
      || tail.contains("connection") && (step.kind == .code || step.kind == .python || step.kind == .ffmpeg)
    {
      return "Couldn't reach the internet. Check your Wi-Fi, then click Try Again."
    }
    if tail.contains("no space left") {
      return "Your Mac ran out of storage space. Free up some space (about 4 GB), then click Try Again."
    }
    if tail.contains("xcrun: error") || tail.contains("invalid active developer path") {
      return "Apple's developer tools aren't working. Go back to Requirements and install them again."
    }
    if tail.contains("version check failed") {
      return "Your copy of the game is a different version from the one this port was made for. "
        + "Go back to Your Game and choose the Steam copy of BioShock Infinite for Mac."
    }
    return "Something went wrong while doing \"\(step.title.lowercased())\". Click Try Again. "
      + "If it fails again, click Copy Details and send them to whoever is helping you, "
      + "or post them in an issue on the project's GitHub page."
  }

  /// The end of the log, to paste into a message asking for help.
  func copyDetails() {
    let text = "BioShock Mac Installer: \(failure ?? "")\n\n" + log.suffix(200).joined(separator: "\n")
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  private func perform(_ i: Int) async -> Bool {
    let q = Self.quote
    switch steps[i].kind {
    case .code:
      var script = "set -e\n"
      if !isCheckout(codeDir) {
        if let p = codeDirProblem { failure = p; return false }
        try? FileManager.default.createDirectory(
          at: codeDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        script += "git clone --progress \(q(Self.repoURL)) \(q(codeDir.path))\n"
      }
      let existing = isCheckout(codeDir)
      script += "cd \(q(codeDir.path))\n"
      if existing && embeddedCheckout == nil {
        // an install stopped while git was checking out can leave files missing: they are put back, and a framework
        // missing files is checked out again at its pinned commit
        script += #"""
          n=$(git diff HEAD --name-only --diff-filter=D | wc -l | tr -d " ")
          if [ "$n" != 0 ]; then
            echo "Putting back $n missing files in the port"
            git diff HEAD -z --name-only --diff-filter=D | xargs -0 git checkout HEAD --
          fi
          if [ -e framework/.git ]; then
            n=$(git -C framework diff HEAD --name-only --diff-filter=D | wc -l | tr -d " ")
            if [ "$n" != 0 ]; then
              echo "Putting back $n missing files in the framework"
              git -c advice.detachedHead=false submodule update --init --force framework
            fi
          fi

          """#
        // a checkout made before (not the one this app was built in: that one is someone's work) moves up to the newest
        // main, so installing again brings the fixes. Only fast-forwards, and only a checkout on main with no changes
        // or commits of its own: anything else stays as it is, with a note.
        script += """
          update_code() {
            local branch old new
            branch=$(git symbolic-ref -q --short HEAD || true)
            if [ "$branch" != main ]; then
              echo "Not updating the code: it's on ${branch:-a detached commit}, not main."; return 0
            fi
            if [ -n "$(git status --porcelain --untracked-files=no --ignore-submodules=none)" ]; then
              echo "Not updating the code: it has changes of its own."; return 0
            fi
            if ! git fetch --quiet origin main; then
              echo "Couldn't check for a newer version of the code: building the one that's here."; return 0
            fi
            old=$(git rev-parse --short HEAD); new=$(git rev-parse --short FETCH_HEAD)
            if [ "$old" = "$new" ]; then echo "The code is up to date ($old)."; return 0; fi
            if ! git merge-base --is-ancestor HEAD FETCH_HEAD; then
              echo "Not updating the code: it has commits of its own."; return 0
            fi
            git merge --ff-only --quiet FETCH_HEAD
            echo "Updated the code from $old to $new."
            if [ -e framework/.git ]; then
              git -c advice.detachedHead=false submodule update --init --progress framework
            fi
          }
          update_code

          """
      }
      // the framework, if it isn't checked out yet (mac32 needs none of the framework's own submodules)
      if !FileManager.default.fileExists(atPath: codeDir.appendingPathComponent("framework/.git").path) {
        script += "git -c advice.detachedHead=false submodule update --init --progress framework\n"
      }
      script += "echo 'The code is in place.'\n"
      // git's output in plain words: what it is fetching, and how far along
      var part = "the port"
      let ok = await sh(script, in: URL(fileURLWithPath: "/"), step: i) { line, step in
        if let r = line.range(of: "Cloning into '") {
          let last = String(line[r.upperBound...].prefix { $0 != "'" }.split(separator: "/").last ?? "")
          part = last == "framework" ? "the game engine" : "the port"
        }
        for (prefix, verb) in [("Receiving objects:", "Downloading"), ("Resolving deltas:", "Unpacking")] {
          if line.hasPrefix(prefix), let pct = line.dropFirst(prefix.count).split(separator: "%").first,
            let n = Double(pct.trimmingCharacters(in: .whitespaces))
          {
            step.note = "\(verb) \(part): \(Int(n))%"
          }
        }
      }
      steps[i].note = ""
      return ok

    case .python:
      guard let py = Requirements.python else {
        failure = "Apple's developer tools are missing. Go back to Requirements and install them."
        return false
      }
      let script = """
        set -e
        if [ ! -x .venv/bin/python3 ]; then echo "Making .venv from \(py.path) (Python \(py.version))"; \(q(py.path)) -m venv .venv; fi
        if .venv/bin/python3 -c 'import capstone, lief' 2>/dev/null; then echo 'capstone and lief are installed'
        else .venv/bin/python3 -m pip install --progress-bar off -r requirements.txt; fi
        """
      return await sh(script, step: i)

    case .ffmpeg:
      guard let brew = Requirements.brew else {
        steps[i].state = .skipped
        steps[i].note = "Homebrew isn't installed"
        return true
      }
      if Requirements.hasFFmpeg {
        steps[i].state = .skipped
        steps[i].note = "Already installed"
        return true
      }
      let ok = await sh("\(q(brew)) install ffmpeg pkg-config", step: i) { line, step in
        if line.hasPrefix("==> Pouring ") || line.hasPrefix("==> Fetching ") {
          step.note = String(line.dropFirst(4).prefix(60))
        }
      }
      steps[i].note = ""
      return ok

    case .config:
      guard let gameApp else { return false }
      let exe = GameReport.executable(in: gameApp)
      // orig.bin, the translator's input, links to the game's executable (as setup.sh makes it); the port's own
      // check compares it with the build the port was made for. The app is told where the game is (GamePath), so
      // a game in a Steam library on another drive is found without asking.
      let script = """
        set -e
        ln -sfn \(q(exe.path)) orig.bin
        echo "orig.bin -> \(exe.path)"
        source scripts/_common.sh
        check_game_binary
        defaults write \(Self.appBundleID) GamePath \(q(gameApp.path))
        """
      return await sh(script, step: i)

    case .translate:
      if !translateAgain && translationIsCurrent() {
        steps[i].state = .skipped
        steps[i].note = "Already converted from this copy of the game"
        append("The translation is up to date: skipped.")
        return true
      }
      // as build_app.sh does it: the old C and its objects go, then the translator writes gen2/ (about a minute)
      let script = """
        set -e
        rm -rf gen2 build/gen2 \(q(translatedStamp.path))
        RECOMP_EXTRA_STARTS=game/starts.txt .venv/bin/python3 framework/mac32/tools/recomp32.py \\
          orig.bin 2cd0 13ec120 gen2 --hle game/hle.txt 2>&1 | grep -v '^UNSUPPORTED'
        [ -f gen2/tables.c ] || { echo "translation failed: gen2/tables.c was not produced"; exit 1; }
        """
      steps[i].note = "About a minute"
      let ok = await sh(script, step: i)
      steps[i].note = ""
      if ok {
        try? FileManager.default.createDirectory(
          at: codeDir.appendingPathComponent("build"), withIntermediateDirectories: true)
        try? (stampContents + "\n").write(to: translatedStamp, atomically: true, encoding: .utf8)
      }
      return ok

    case .compile:
      let total = objectsToBuild()
      let cpus = ProcessInfo.processInfo.activeProcessorCount
      var done = 0
      if total > 0 { steps[i].progress = 0 }
      // the Python the Makefile runs (glgen.py) is the build tools' one
      return await sh("PATH=\"$PWD/.venv/bin:$PATH\" make -j\(cpus) app", step: i) { line, step in
        guard total > 0, line.contains(" -c gen2/") else { return }
        done += 1
        step.progress = min(Double(done) / Double(total), 1)
        step.note = "\(min(done, total)) of \(total) files"
      }

    case .app:
      let ok = await sh(
        "bash scripts/bundle.sh && [ -d build/\(Self.appName) ] || { echo 'the app was not made: see logs/bundle.log'; exit 1; }",
        step: i)
      if ok { installedApp = codeDir.appendingPathComponent("build/\(Self.appName)") }
      return ok

    case .copy:
      let fm = FileManager.default
      guard let src = installedApp else { return false }
      var dest = URL(fileURLWithPath: "/Applications")
      if !fm.isWritableFile(atPath: dest.path) {
        dest = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
      }
      let to = dest.appendingPathComponent(src.lastPathComponent)
      let script = """
        set -e
        mkdir -p \(q(dest.path))
        rm -rf \(q(to.path))
        ditto \(q(src.path)) \(q(to.path))
        echo \(q("Copied to \(to.path)"))
        """
      let ok = await sh(script, step: i)
      if ok {
        installedApp = to
        steps[i].note = dest.path
      }
      return ok
    }
  }

  // MARK: Helpers for the steps

  /// Runs a script in the code's folder (or `dir`), its output to the log; `parse` sees each line to show progress.
  private func sh(
    _ script: String, in dir: URL? = nil, step i: Int,
    parse: ((String, inout Step) -> Void)? = nil
  ) async -> Bool {
    let job = Job()
    self.job = job
    let status = await job.run(script: script, in: dir ?? codeDir) { line, progress in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self.append(line, progress: progress)
          if let parse, self.steps.indices.contains(i) { parse(line, &self.steps[i]) }
        }
      }
    }
    // let the lines still queued for the main thread land before the step is marked done or failed
    await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
    if status != 0 { append("(exit status \(status))") }
    return status == 0
  }

  /// The last line shown was a progress line: the next line takes its place.
  private var lastWasProgress = false

  /// Adds a line to the log. A progress line ("Receiving objects: 45%") replaces the one before it on screen and
  /// stays out of the log file, which gets the finished line ("...: 100%, done.") instead.
  private func append(_ line: String, progress: Bool = false) {
    if lastWasProgress, !log.isEmpty { log[log.count - 1] = line } else { log.append(line) }
    lastWasProgress = progress
    if log.count > 4000 { log.removeFirst(log.count - 3000) }
    if !progress { logHandle?.write(Data((line + "\n").utf8)) }
  }

  private func openLog() {
    let fm = FileManager.default
    try? fm.createDirectory(at: Self.logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !fm.fileExists(atPath: Self.logURL.path) { fm.createFile(atPath: Self.logURL.path, contents: nil) }
    logHandle = try? FileHandle(forWritingTo: Self.logURL)
    _ = try? logHandle?.seekToEnd()
    logHandle?.write(Data("\n---- \(Date()) ----\n".utf8))
  }

  private func mtime(_ path: String) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
  }

  /// Written after the translator succeeds, with the game it read. (The age of gen2/'s files says nothing about which
  /// copy of the game they came from.)
  private var translatedStamp: URL { codeDir.appendingPathComponent("build/installer-translated.stamp") }

  private var stampContents: String {
    (gameApp.map { GameReport.executable(in: $0).path } ?? "") + " " + GameReport.wantedSHA256
  }

  /// The C in gen2/ came from this copy of the game, by a translation newer than everything the translation reads.
  private func translationIsCurrent() -> Bool {
    let root = codeDir.path
    guard FileManager.default.fileExists(atPath: root + "/gen2/tables.c"),
      let made = mtime(translatedStamp.path),
      let stamp = try? String(contentsOf: translatedStamp, encoding: .utf8),
      stamp.trimmingCharacters(in: .newlines) == stampContents
    else { return false }
    var inputs = ["game/starts.txt", "game/hle.txt", "Makefile"].map { root + "/" + $0 }
    let tools = root + "/framework/mac32/tools"
    if let walk = FileManager.default.enumerator(atPath: tools) {
      for case let f as String in walk where f.hasSuffix(".py") { inputs.append(tools + "/" + f) }
    }
    return inputs.allSatisfy { p in mtime(p).map { $0 <= made } ?? true }
  }

  /// How many of the translated C files have no object yet, or an older one: what `make app` will compile.
  private func objectsToBuild() -> Int {
    let dir = codeDir.appendingPathComponent("gen2")
    var n = 0
    for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasSuffix(".c") {
      guard let s = mtime(codeDir.path + "/gen2/" + f) else { continue }
      if let o = mtime(codeDir.path + "/build/gen2/" + f.dropLast(2) + ".o"), o >= s { continue }
      n += 1
    }
    return n
  }

  static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

  // MARK: Done

  func open(_ url: URL?) {
    guard let url else { return }
    NSWorkspace.shared.open(url)
  }

  func reveal(_ url: URL?) {
    guard let url else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }
}
