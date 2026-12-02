import AppIntents
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LivePlayerSiri") {
      SiriBridge.shared.attach(messenger: registrar.messenger())
    }
  }
}

// MARK: - Siri
//
// "Ehi Siri, riproduci i miei preferiti su LivePlayer" and the like: App
// Intents, which work without the Siri entitlement (so with a free Apple ID
// and Sideloadly too). Playback itself is in Dart (lib/features/siri/
// siri_bridge.dart); the intents reach it on the `liveplayer/siri` channel.

/// The channel to the Dart side. Used on the main thread only.
final class SiriBridge {
  static let shared = SiriBridge()

  private var channel: FlutterMethodChannel?

  /// The Dart side is up and can play. False when iOS started the app just
  /// to run an intent: then the app has to come to the front first.
  private(set) var isReady = false

  /// A command that waits for the Dart side to be ready.
  private var pending: (kind: String, id: String?)?

  /// The song playing, as the Dart side reported it.
  private(set) var nowPlaying: NowPlayingInfo?

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "liveplayer/siri", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "ready":
        self.isReady = true
        if let command = self.pending {
          self.pending = nil
          self.invoke(kind: command.kind, id: command.id, completion: nil)
        }
        result(nil)
      case "setCatalog":
        if let json = call.arguments as? String {
          UserDefaults.standard.set(json, forKey: SiriCatalog.key)
          if #available(iOS 17.0, *) {
            LivePlayerShortcuts.updateAppShortcutParameters()
          }
        }
        result(nil)
      case "setNowPlaying":
        if let json = call.arguments as? String, let data = json.data(using: .utf8) {
          self.nowPlaying = try? JSONDecoder().decode(NowPlayingInfo.self, from: data)
        } else {
          self.nowPlaying = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Runs the command now, or as soon as the Dart side is ready.
  func queue(kind: String, id: String?) {
    if isReady {
      invoke(kind: kind, id: id, completion: nil)
    } else {
      pending = (kind, id)
    }
  }

  /// Runs the command; false when there was nothing to play.
  func play(kind: String, id: String?) async -> Bool {
    await withCheckedContinuation { continuation in
      invoke(kind: kind, id: id) { continuation.resume(returning: $0) }
    }
  }

  private func invoke(kind: String, id: String?, completion: ((Bool) -> Void)?) {
    guard let channel else {
      completion?(false)
      return
    }
    let arguments: [String: Any] = ["kind": kind, "id": id ?? NSNull()]
    channel.invokeMethod("play", arguments: arguments) { result in
      completion?((result as? Bool) ?? false)
    }
  }
}

struct NowPlayingInfo: Codable {
  let title: String
  let artist: String
}

/// The playlist and album names Siri can match, as the Dart side sent them.
/// Kept in UserDefaults: iOS may ask for them while the app is not running.
struct SiriCatalog: Codable {
  struct Item: Codable {
    let id: String
    let name: String
    let artist: String?
  }

  let playlists: [Item]
  let albums: [Item]

  static let key = "siri.catalog"

  static func load() -> SiriCatalog {
    guard let json = UserDefaults.standard.string(forKey: key),
      let data = json.data(using: .utf8),
      let catalog = try? JSONDecoder().decode(SiriCatalog.self, from: data)
    else { return SiriCatalog(playlists: [], albums: []) }
    return catalog
  }

  /// "re mida" finds "Re Mida (Deluxe)"; accents and case do not count.
  static func matches(_ name: String, _ query: String) -> Bool {
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if query.isEmpty { return false }
    return name.range(of: query, options: options) != nil
      || query.range(of: name, options: options) != nil
  }
}

@available(iOS 17.0, *)
struct PlaylistEntity: AppEntity {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playlist")
  static let defaultQuery = PlaylistQuery()

  let id: String
  let name: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)")
  }
}

@available(iOS 17.0, *)
struct PlaylistQuery: EntityStringQuery {
  private func all() -> [PlaylistEntity] {
    SiriCatalog.load().playlists.map { PlaylistEntity(id: $0.id, name: $0.name) }
  }

  func entities(for identifiers: [String]) async throws -> [PlaylistEntity] {
    all().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [PlaylistEntity] {
    all().filter { SiriCatalog.matches($0.name, string) }
  }

  func suggestedEntities() async throws -> [PlaylistEntity] {
    all()
  }
}

@available(iOS 17.0, *)
struct AlbumEntity: AppEntity {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Album")
  static let defaultQuery = AlbumQuery()

  let id: String
  let name: String
  let artist: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", subtitle: "\(artist)")
  }
}

@available(iOS 17.0, *)
struct AlbumQuery: EntityStringQuery {
  private func all() -> [AlbumEntity] {
    SiriCatalog.load().albums.map {
      AlbumEntity(id: $0.id, name: $0.name, artist: $0.artist ?? "")
    }
  }

  func entities(for identifiers: [String]) async throws -> [AlbumEntity] {
    all().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [AlbumEntity] {
    all().filter {
      SiriCatalog.matches($0.name, string) || SiriCatalog.matches("\($0.name) \($0.artist)", string)
    }
  }

  func suggestedEntities() async throws -> [AlbumEntity] {
    all()
  }
}

@available(iOS 17.0, *)
extension ForegroundContinuableIntent {
  /// Plays in the app and returns what Siri says. When iOS started the app
  /// just for this, Siri first asks to open it; the command runs once open.
  @MainActor
  func runInPlayer(kind: String, id: String? = nil, done: String, empty: String) async throws
    -> String
  {
    let bridge = SiriBridge.shared
    guard bridge.isReady else {
      throw needsToContinueInForegroundError("Apro LivePlayer.") {
        bridge.queue(kind: kind, id: id)
      }
    }
    return await bridge.play(kind: kind, id: id) ? done : empty
  }
}

@available(iOS 17.0, *)
struct PlayFavoritesIntent: AppIntent, ForegroundContinuableIntent {
  static let title: LocalizedStringResource = "Riproduci i preferiti"
  static let description = IntentDescription("Riproduce i brani con il mi piace.")
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await runInPlayer(
      kind: "favorites", done: "Riproduco i tuoi preferiti.",
      empty: "Non hai ancora brani con il mi piace.")
    return .result(dialog: "\(message)")
  }
}

@available(iOS 17.0, *)
struct ShuffleLibraryIntent: AppIntent, ForegroundContinuableIntent {
  static let title: LocalizedStringResource = "Shuffle della libreria"
  static let description = IntentDescription("Riproduce tutta la libreria in ordine casuale.")
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await runInPlayer(
      kind: "shuffle", done: "Riproduco la libreria in ordine casuale.",
      empty: "La libreria è vuota.")
    return .result(dialog: "\(message)")
  }
}

@available(iOS 17.0, *)
struct PlayPlaylistIntent: AppIntent, ForegroundContinuableIntent {
  static let title: LocalizedStringResource = "Riproduci una playlist"
  static let openAppWhenRun = false

  @Parameter(title: "Playlist")
  var playlist: PlaylistEntity

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await runInPlayer(
      kind: "playlist", id: playlist.id, done: "Riproduco \(playlist.name).",
      empty: "La playlist \(playlist.name) è vuota.")
    return .result(dialog: "\(message)")
  }
}

@available(iOS 17.0, *)
struct PlayAlbumIntent: AppIntent, ForegroundContinuableIntent {
  static let title: LocalizedStringResource = "Riproduci un album"
  static let openAppWhenRun = false

  @Parameter(title: "Album")
  var album: AlbumEntity

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await runInPlayer(
      kind: "album", id: album.id, done: "Riproduco \(album.name) di \(album.artist).",
      empty: "Non trovo l'album \(album.name).")
    return .result(dialog: "\(message)")
  }
}

@available(iOS 17.0, *)
struct NowPlayingIntent: AppIntent {
  static let title: LocalizedStringResource = "Cosa sta suonando"
  static let openAppWhenRun = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    // Not ready: iOS has just started the app, so nothing is playing.
    let bridge = SiriBridge.shared
    guard bridge.isReady, let song = bridge.nowPlaying else {
      return .result(dialog: "Su LivePlayer non sta suonando niente.")
    }
    return .result(dialog: "Sta suonando \(song.title) di \(song.artist).")
  }
}

@available(iOS 17.0, *)
struct LivePlayerShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: PlayFavoritesIntent(),
      phrases: [
        "Riproduci i miei preferiti su \(.applicationName)",
        "Metti i preferiti su \(.applicationName)",
        "Fai partire i preferiti su \(.applicationName)",
      ],
      shortTitle: "Preferiti",
      systemImageName: "heart.fill")
    AppShortcut(
      intent: ShuffleLibraryIntent(),
      phrases: [
        "Shuffle della libreria su \(.applicationName)",
        "Riproduci la libreria in ordine casuale su \(.applicationName)",
        "Metti musica a caso su \(.applicationName)",
      ],
      shortTitle: "Shuffle libreria",
      systemImageName: "shuffle")
    AppShortcut(
      intent: PlayPlaylistIntent(),
      phrases: [
        "Riproduci la playlist \(\.$playlist) su \(.applicationName)",
        "Metti la playlist \(\.$playlist) su \(.applicationName)",
        "Riproduci una playlist su \(.applicationName)",
      ],
      shortTitle: "Playlist",
      systemImageName: "music.note.list")
    AppShortcut(
      intent: PlayAlbumIntent(),
      phrases: [
        "Riproduci l'album \(\.$album) su \(.applicationName)",
        "Metti l'album \(\.$album) su \(.applicationName)",
        "Riproduci un album su \(.applicationName)",
      ],
      shortTitle: "Album",
      systemImageName: "square.stack")
    AppShortcut(
      intent: NowPlayingIntent(),
      phrases: [
        "Cosa sta suonando su \(.applicationName)",
        "Che canzone è su \(.applicationName)",
      ],
      shortTitle: "Cosa sta suonando",
      systemImageName: "waveform")
  }
}
