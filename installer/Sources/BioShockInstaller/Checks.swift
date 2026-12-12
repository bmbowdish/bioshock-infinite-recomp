// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Braden Bowdish
// What the build needs from the Mac, and what it needs from the player's copy of the game.
import CryptoKit
import Foundation

struct Requirement: Identifiable {
  enum State { case ok, warning, missing }
  let id: String
  let title: String
  let detail: String
  let state: State
}

enum Requirements {
  /// The Xcode command line tools (clang, make, git, swift): xcode-select points at them and clang runs.
  static var hasCommandLineTools: Bool {
    Shell.capture(["xcode-select", "-p"]).status == 0
      && Shell.capture(["xcrun", "--find", "clang"]).status == 0
  }

  /// The Python the build's environment is made from: Homebrew's when there is one, else the command line tools'.
  static var python: (path: String, version: String)? {
    for path in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
    where FileManager.default.isExecutableFile(atPath: path) {
      let r = Shell.capture([path, "-c", "import sys; print('%d.%d' % sys.version_info[:2])"])
      if r.status == 0 { return (path, r.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    return nil
  }

  /// Homebrew's brew command, if it is installed.
  static var brew: String? {
    ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  /// FFmpeg's libraries as the Makefile looks for them (pkg-config): with them, the game's videos play.
  static var hasFFmpeg: Bool {
    Shell.capture(["pkg-config", "--exists", "libavcodec", "libavformat", "libavutil"]).status == 0
  }

  static func freeSpace(at url: URL) -> Int64? {
    var dir = url
    while !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" { dir.deleteLastPathComponent() }
    let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return v?.volumeAvailableCapacityForImportantUsage
  }

  /// The build needs about 3 GB (the translated C, its objects, the app) and the download some more.
  static let neededBytes: Int64 = 4_000_000_000

  static func check(codeDir: URL) -> [Requirement] {
    var out: [Requirement] = []
    var sys = utsname()
    uname(&sys)
    let machine = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    out.append(
      machine == "arm64"
        ? Requirement(id: "mac", title: "A Mac with an Apple chip", detail: "Yours has one.", state: .ok)
        : Requirement(
          id: "mac", title: "A Mac with an Apple chip",
          detail: "Sorry: this only works on Macs with an Apple chip (M1 or newer).", state: .missing))

    let v = ProcessInfo.processInfo.operatingSystemVersion
    out.append(
      Requirement(
        id: "os", title: "macOS 14 Sonoma or newer",
        detail: v.majorVersion >= 14
          ? "You have macOS \(v.majorVersion)."
          : "You have macOS \(v.majorVersion). Update it in System Settings, General, Software Update.",
        state: v.majorVersion >= 14 ? .ok : .missing))

    out.append(
      hasCommandLineTools
        ? Requirement(
          id: "clt", title: "Apple's developer tools", detail: "Installed. Your Mac uses these to build the game.",
          state: .ok)
        : Requirement(
          id: "clt", title: "Apple's developer tools",
          detail: "Free from Apple. Your Mac uses them to build the game.", state: .missing))

    if hasFFmpeg {
      out.append(
        Requirement(id: "ffmpeg", title: "FFmpeg, for the game's videos", detail: "Installed.", state: .ok))
    } else if brew != nil {
      out.append(
        Requirement(
          id: "ffmpeg", title: "FFmpeg, for the game's videos",
          detail: "Not installed yet. The installer can add it with Homebrew (an option on a later page). "
            + "Without it the game runs, but its videos stay black and silent.",
          state: .warning))
    } else {
      out.append(
        Requirement(
          id: "ffmpeg", title: "FFmpeg, for the game's videos",
          detail: "Not installed. Without it the game runs, but its videos stay black and silent. It's optional: "
            + "to add it, install Homebrew from brew.sh, then open this installer again.",
          state: .warning))
    }

    if let free = freeSpace(at: codeDir) {
      let gb = Double(free) / 1e9
      out.append(
        Requirement(
          id: "disk", title: "Storage space",
          detail: free >= neededBytes
            ? String(format: "%.0f GB free. Enough.", gb)
            : String(format: "Only %.1f GB free. It needs about 4 GB: delete some things first.", gb),
          state: free >= neededBytes ? .ok : .warning))
    }
    return out
  }
}

/// What a copy of the game holds, and whether the build can use it.
struct GameReport {
  /// The game's executable inside the app (BioShock3.app/Contents/MacOS/BioShock3).
  var exe: URL
  var found = false
  /// The executable's SHA-256 is the one the port was made from.
  var matches = false

  static let appName = "BioShock3.app"
  static let exeName = "BioShock3"
  static let steamFolder = "BioShock Infinite"
  /// The one build of the game the port fits: the Steam Mac release by Aspyr (game/game32.c, GAME_EXE_SHA256).
  static let wantedSHA256 = "ed65b2c936d8b4d92a851e7bb676cfc0e9f9e88617564263d62651c2f68ce74b"

  var usable: Bool { found && matches }

  static func executable(in app: URL) -> URL {
    app.appendingPathComponent("Contents/MacOS").appendingPathComponent(exeName)
  }

  static func inspect(_ app: URL) -> GameReport {
    let exe = executable(in: app)
    var r = GameReport(exe: exe)
    guard let data = try? Data(contentsOf: exe, options: .alwaysMapped) else { return r }
    r.found = true
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    r.matches = digest == wantedSHA256
    return r
  }

  /// A dropped or chosen item: the game's app itself, or a folder with it inside (the Steam folder, or one above).
  static func gameApp(from url: URL) -> URL {
    if url.lastPathComponent == appName { return url }
    let inside = url.appendingPathComponent(appName)
    if FileManager.default.fileExists(atPath: inside.path) { return inside }
    let steam = url.appendingPathComponent("steamapps/common").appendingPathComponent(steamFolder)
      .appendingPathComponent(appName)
    if FileManager.default.fileExists(atPath: steam.path) { return steam }
    return url
  }

  /// The game in each of the Mac's Steam libraries: the default one, and the others Steam lists in
  /// libraryfolders.vdf (on other drives, for example). The first one that is the right build wins.
  static func findGame() -> URL? {
    let steam = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/Steam")
    var libraries = [steam.path]
    let vdf = steam.appendingPathComponent("steamapps/libraryfolders.vdf")
    if let text = try? String(contentsOf: vdf, encoding: .utf8) {
      for line in text.split(separator: "\n") {
        let parts = line.split(separator: "\"").map(String.init).filter {
          !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }
        if parts.count == 2, parts[0] == "path", !libraries.contains(parts[1]) { libraries.append(parts[1]) }
      }
    }
    let candidates = libraries.map {
      URL(fileURLWithPath: $0).appendingPathComponent("steamapps/common").appendingPathComponent(steamFolder)
        .appendingPathComponent(appName)
    }
    let installed = candidates.filter { FileManager.default.fileExists(atPath: executable(in: $0).path) }
    return installed.first { inspect($0).usable } ?? installed.first
  }
}

/// A folder holding the port's code: its Makefile beside game/game32.c and build_app.sh.
func isCheckout(_ dir: URL) -> Bool {
  ["Makefile", "game/game32.c", "build_app.sh"].allSatisfy {
    FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
  }
}

/// The checkout this app sits in (built with installer/build.sh, the app is in installer/build/), if it is in one.
func enclosingCheckout() -> URL? {
  var dir = Bundle.main.bundleURL.deletingLastPathComponent()
  while dir.path != "/" {
    if isCheckout(dir) { return dir }
    dir.deleteLastPathComponent()
  }
  return nil
}
