// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Braden Bowdish
// The installer's pages: a list of them on the left, one at a time on the right, Back and Continue at the bottom.
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
  @EnvironmentObject var installer: Installer

  var body: some View {
    HStack(spacing: 0) {
      Sidebar()
        .frame(width: 200)
      Divider()
      VStack(spacing: 0) {
        Group {
          switch installer.page {
          case .welcome: WelcomePage()
          case .requirements: RequirementsPage()
          case .game: GamePage()
          case .options: OptionsPage()
          case .install: InstallPage()
          case .finish: FinishPage()
          }
        }
        // long lines are hard to read: a wide window keeps the page at a readable width
        .frame(maxWidth: 820, maxHeight: .infinity, alignment: .topLeading)
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        Divider()
        BottomBar()
          .padding(.horizontal, 20)
          .padding(.vertical, 14)
      }
    }
  }
}

struct Sidebar: View {
  @EnvironmentObject var installer: Installer

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      LogoIcon(size: 84)
        .padding(.bottom, 16)
      ForEach(Installer.Page.allCases, id: \.self) { page in
        let current = page == installer.page
        let past = page.rawValue < installer.page.rawValue
        HStack(spacing: 10) {
          Circle()
            .fill(current ? Color.accentColor : past ? Color.secondary : Color.secondary.opacity(0.3))
            .frame(width: 8, height: 8)
          Text(page.title)
            .fontWeight(current ? .semibold : .regular)
            .foregroundStyle(current ? .primary : .secondary)
        }
        .padding(.vertical, 6)
      }
      Spacer()
    }
    .padding(24)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.background.secondary)
  }
}

struct BottomBar: View {
  @EnvironmentObject var installer: Installer

  var body: some View {
    HStack {
      if let back = backPage {
        Button("Back") { installer.page = back }
          .controlSize(.large)
      }
      Spacer()
      switch installer.page {
      case .welcome:
        Button("Continue") { installer.page = .requirements }
          .primary()
      case .requirements:
        Button("Continue") { installer.page = .game }
          .primary()
          .disabled(!installer.requirementsMet)
      case .game:
        Button("Continue") { installer.page = .options }
          .primary()
          .disabled(installer.inspecting || installer.game?.usable != true)
      case .options:
        Button("Install") { installer.startInstall() }
          .primary()
          .disabled(installer.codeDirProblem != nil)
      case .install:
        if installer.running {
          Button("Stop") { installer.stop() }
            .controlSize(.large)
        } else if installer.failure != nil {
          Button("Copy Details") { installer.copyDetails() }
            .controlSize(.large)
          Button("Try Again") { installer.run() }
            .primary()
        }
      case .finish:
        Button("Quit") { NSApp.terminate(nil) }
          .controlSize(.large)
      }
    }
  }

  private var backPage: Installer.Page? {
    switch installer.page {
    case .welcome, .finish: nil
    case .install: installer.running ? nil : .options
    default: Installer.Page(rawValue: installer.page.rawValue - 1)
    }
  }
}

extension View {
  func primary() -> some View {
    buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
  }
}

struct PageTitle: View {
  let text: String
  var body: some View {
    Text(text).font(.title).fontWeight(.semibold).padding(.bottom, 6)
  }
}

// MARK: - Welcome

struct WelcomePage: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PageTitle(text: "Play BioShock Infinite on your Apple Silicon Mac")
      Text(
        "The Mac version of BioShock Infinite from 2013 is a 32-bit Intel app, and today's macOS can't open it. "
          + "This installer rebuilds it so it runs natively on your Mac. It does all the work. "
          + "You just answer a few questions."
      )
      .fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 12) {
        Text("You'll need:").fontWeight(.semibold)
        Need(icon: "gamecontroller", text: "BioShock Infinite for Mac, installed through Steam")
        Need(icon: "wifi", text: "An internet connection")
        Need(icon: "internaldrive", text: "About 4 GB of free storage space")
        Need(icon: "powerplug", text: "Some time. The first install often takes 10 to 20 minutes, so keep your Mac plugged in")
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
      Text(
        "Why so long? Your Mac rebuilds the game from your own copy. Nothing from the game is downloaded, "
          + "which is also why you need to own it."
      )
      .font(.callout)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct Need: View {
  let icon: String
  let text: String
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: icon).frame(width: 22).foregroundStyle(.teal)
      Text(text)
    }
  }
}

// MARK: - Requirements

struct RequirementsPage: View {
  @EnvironmentObject var installer: Installer
  @State private var askedForTools = false
  /// While Apple's developer tools are missing the page checks again every few seconds, so it notices when they arrive.
  private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PageTitle(text: "Checking your Mac")
      if installer.requirements.isEmpty {
        ProgressView("Checking…")
      }
      ForEach(installer.requirements) { r in
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: icon(r.state))
            .font(.title2)
            .foregroundStyle(color(r.state))
            .frame(width: 28)
          VStack(alignment: .leading, spacing: 3) {
            Text(r.title).fontWeight(.semibold)
            Text(r.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if r.id == "clt" && r.state == .missing {
              toolsHelp.padding(.top, 6)
            }
          }
        }
      }
      if installer.requirementsMet {
        Label("Your Mac is ready. Click Continue.", systemImage: "hand.thumbsup.fill")
          .foregroundStyle(.green)
          .padding(.top, 8)
      }
    }
    .onAppear { installer.checkRequirements() }
    .onReceive(timer) { _ in
      if !installer.requirementsMet && !installer.checking { installer.checkRequirements() }
    }
  }

  @ViewBuilder private var toolsHelp: some View {
    VStack(alignment: .leading, spacing: 8) {
      Button("Install Developer Tools") {
        installer.installCommandLineTools()
        askedForTools = true
      }
      .buttonStyle(.borderedProminent)
      if askedForTools {
        Text(
          "A box from Apple should pop up. Click Install, then Agree. It downloads for about 5 to 15 minutes. "
            + "Leave this window open: it will notice by itself when they're done."
        )
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Waiting for the developer tools…").font(.callout).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func icon(_ s: Requirement.State) -> String {
    switch s {
    case .ok: "checkmark.circle.fill"
    case .warning: "exclamationmark.triangle.fill"
    case .missing: "xmark.circle.fill"
    }
  }

  private func color(_ s: Requirement.State) -> Color {
    switch s {
    case .ok: .green
    case .warning: .orange
    case .missing: .red
    }
  }
}

// MARK: - The game

struct GamePage: View {
  @EnvironmentObject var installer: Installer
  @State private var dropping = false
  @State private var showHelp = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      PageTitle(text: "Where's your game?")
      Text(
        "The installer looks in your Steam libraries for BioShock3.app. If it didn't find it, drag the game in, "
          + "or the folder it's in."
      )
      .fixedSize(horizontal: false, vertical: true)

      VStack(spacing: 10) {
        Image(systemName: "folder.fill")
          .font(.system(size: 38))
          .foregroundStyle(dropping ? Color.accentColor : .secondary)
        Text("Drag BioShock3.app here").font(.headline)
        Button("or Choose…") { installer.chooseGame() }
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 22)
      .background(
        RoundedRectangle(cornerRadius: 12)
          .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7]))
          .foregroundStyle(dropping ? Color.accentColor : .secondary.opacity(0.5))
      )
      .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
          guard let url else { return }
          Task { @MainActor in installer.gameApp = GameReport.gameApp(from: url) }
        }
        return true
      }

      if installer.inspecting {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Checking the game…").foregroundStyle(.secondary)
        }
      } else if let app = installer.gameApp, let game = installer.game {
        GameResult(app: app, game: game)
      }

      DisclosureGroup("Where does Steam put it?", isExpanded: $showHelp) {
        Text(
          "In Steam, right-click BioShock Infinite in your library, then Manage, then Browse local files. "
            + "That opens the folder with BioShock3.app in it. If the game isn't installed yet, install it in "
            + "Steam on this Mac first."
        )
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 6)
      }
      .font(.callout)
    }
  }
}

struct GameResult: View {
  let app: URL
  let game: GameReport

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: game.usable ? "checkmark.circle.fill" : "xmark.circle.fill")
        .font(.title2)
        .foregroundStyle(game.usable ? .green : .red)
      VStack(alignment: .leading, spacing: 4) {
        Text(headline).fontWeight(.semibold)
        Text(app.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        if let detail {
          Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private var headline: String {
    if game.usable { return "Found it! This is the right version of the game." }
    if !game.found { return "That isn't the Mac version of BioShock Infinite." }
    return "This is a different version of the game."
  }

  private var detail: String? {
    if game.usable { return nil }
    if !game.found {
      return "There's no BioShock3 program inside it. Choose BioShock3.app, or the folder Steam installed it in."
    }
    return "The port only works with the Steam version for Mac (by Aspyr). Copies from other stores, "
      + "and the Windows version, are different builds. If Steam shows an update for the game, let it finish, "
      + "then choose the game again."
  }
}

// MARK: - Options

struct OptionsPage: View {
  @EnvironmentObject var installer: Installer
  @State private var advanced = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PageTitle(text: "Ready to install")
      Text("Click Install to start. You can use your Mac for other things while it works.")
      VStack(alignment: .leading, spacing: 12) {
        Toggle(isOn: $installer.copyToApplications) {
          VStack(alignment: .leading) {
            Text("Put the game in my Applications folder")
            Text("So you can open it from Launchpad or the Applications folder, like any app.")
              .font(.callout).foregroundStyle(.secondary)
          }
        }
        if installer.canInstallFFmpeg {
          Toggle(isOn: $installer.installFFmpeg) {
            VStack(alignment: .leading) {
              Text("Install FFmpeg, so the game's videos play")
              Text("Adds FFmpeg with Homebrew. Without it, the videos stay black and silent.")
                .font(.callout).foregroundStyle(.secondary)
            }
          }
        }
      }
      .toggleStyle(.checkbox)

      DisclosureGroup("Advanced", isExpanded: $advanced) {
        VStack(alignment: .leading, spacing: 10) {
          if installer.embeddedCheckout == nil {
            LabeledContent("Code folder") {
              HStack {
                Text(installer.codeDir.path).lineLimit(1).truncationMode(.middle)
                Button("Change…") { installer.chooseCodeFolder() }
              }
            }
          } else {
            LabeledContent("Code folder") {
              Text(installer.codeDir.path).lineLimit(1).truncationMode(.middle)
            }
          }
          if let p = installer.codeDirProblem {
            Text(p).foregroundStyle(.red).font(.callout)
          }
          if installer.hasTranslation {
            Toggle("Convert the game again, even if it was converted before", isOn: $installer.translateAgain)
              .toggleStyle(.checkbox)
          }
        }
        .padding(.top, 8)
      }
      // a problem with the code folder blocks Install, so it is shown even with Advanced closed
      .onAppear { if installer.codeDirProblem != nil { advanced = true } }
    }
  }
}

// MARK: - Install

struct InstallPage: View {
  @EnvironmentObject var installer: Installer
  @State private var showDetails = false

  var body: some View {
    // the bar and the list of steps always stay in view; the details fill only the room left under them
    VStack(alignment: .leading, spacing: 14) {
      PageTitle(text: installer.failure == nil ? "Installing…" : "The install stopped")

      if let failure = installer.failure {
        Label {
          Text(failure).fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
      } else {
        VStack(alignment: .leading, spacing: 6) {
          ProgressView(value: installer.overallProgress)
          Text(String(format: "%.0f%% done", installer.overallProgress * 100))
            .font(.callout).foregroundStyle(.secondary)
        }
      }

      VStack(alignment: .leading, spacing: showDetails ? 4 : 8) {
        ForEach(installer.steps) { StepRow(step: $0) }
      }
      .font(showDetails ? .callout : .body)

      Button {
        withAnimation(.easeInOut(duration: 0.2)) { showDetails.toggle() }
      } label: {
        Label(showDetails ? "Hide details" : "Show details", systemImage: showDetails ? "chevron.down" : "chevron.right")
          .font(.callout)
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)

      if showDetails {
        LogView(lines: installer.log)
          .frame(minHeight: 80, maxHeight: .infinity)
      } else {
        Spacer(minLength: 0)
      }
    }
  }
}

struct StepRow: View {
  let step: Step

  var body: some View {
    HStack(spacing: 10) {
      Group {
        switch step.state {
        case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.small)
        case .done, .skipped: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
      }
      .frame(width: 18)
      Text(step.title)
        .fontWeight(step.state == .running ? .semibold : .regular)
        .foregroundStyle(step.state == .waiting ? .secondary : .primary)
      if !step.note.isEmpty {
        Text(step.note).font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      if step.state == .running, let started = step.started {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
          Text(duration(ctx.date.timeIntervalSince(started)))
            .monospacedDigit().font(.callout).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func duration(_ t: TimeInterval) -> String {
    let s = Int(t)
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct LogView: View {
  let lines: [String]

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 1) {
          ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
            Text(line)
              .font(.system(size: 11, design: .monospaced))
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .id(i)
          }
        }
        .padding(8)
      }
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
      .onChange(of: lines.count) { _, n in proxy.scrollTo(n - 1, anchor: .bottom) }
      .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
    }
  }
}

// MARK: - Finish

struct FinishPage: View {
  @EnvironmentObject var installer: Installer

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Image(systemName: "checkmark.seal.fill").font(.system(size: 48)).foregroundStyle(.green)
      PageTitle(text: "All done!")
      Text(whereItIs).fixedSize(horizontal: false, vertical: true)
      Button {
        installer.open(installer.installedApp)
      } label: {
        Label("Play BioShock Infinite", systemImage: "play.fill").padding(.horizontal, 8)
      }
      .primary()
      VStack(alignment: .leading, spacing: 8) {
        Text("Good to know").fontWeight(.semibold)
        Text("• Set the resolution and full screen in the game's own graphics menu.")
        Text("• Controllers work: connect one before or while the game runs. Xbox controllers rumble too.")
        Text("• fn+F12 shows or hides a performance overlay.")
        Text("• The app is built from your copy of the game, so it's for you only: please don't share it.")
      }
      .font(.callout)
      .fixedSize(horizontal: false, vertical: true)
      Button("Show in Finder") { installer.reveal(installer.installedApp) }
    }
  }

  private var whereItIs: String {
    let folder = installer.installedApp?.deletingLastPathComponent().path ?? ""
    if folder.hasSuffix("/Applications") {
      return "BioShock Infinite is in your Applications folder, as BioShockInfiniteRecomp. "
        + "Open it from there or from Launchpad any time."
    }
    return "BioShock Infinite is ready. It's in \(folder)."
  }
}
