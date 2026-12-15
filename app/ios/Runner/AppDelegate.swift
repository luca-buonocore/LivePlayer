import AppIntents
import BackgroundTasks
import Flutter
import Security
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    ReleaseChecker.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LivePlayerSiri") {
      SiriBridge.shared.attach(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LivePlayerReleases") {
      ReleaseChecker.shared.attach(messenger: registrar.messenger())
    }
  }
}

// MARK: - New releases
//
// The favourite artists' new singles and albums. While the app is open the
// Dart side asks the server (lib/features/releases/releases.dart); while it
// is closed iOS wakes it up now and then (BGAppRefreshTask, when iOS likes)
// and this asks. The notifications are local ones: no push, so a free Apple
// ID is enough. The question itself ("Vuoi scaricarlo?") is in the app.

final class ReleaseChecker {
  static let shared = ReleaseChecker()

  private static let taskId = "com.luca.liveplayer.releases"
  private static let notifiedKey = "releases.notified"
  private static let serverKey = "releases.server"
  private static let accountKey = "releases.account"

  private struct Release: Decodable {
    let albumId: String
    let name: String
    let artist: String
    let recordType: String?

    var kind: String {
      switch recordType {
      case "single": return "Singolo"
      case "ep": return "EP"
      default: return "Album"
      }
    }
  }

  /// Before the app has finished launching, as iOS wants.
  func start() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskId, using: .main) { task in
      self.schedule()
      let check = self.check { ok in task.setTaskCompleted(success: ok) }
      task.expirationHandler = { check?.cancel() }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in self.schedule() }
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "liveplayer/releases", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "configure":
        let defaults = UserDefaults.standard
        defaults.set(arguments["server"] as? String, forKey: Self.serverKey)
        defaults.set(arguments["account"] as? String, forKey: Self.accountKey)
        ServerKey.save(arguments["key"] as? String ?? "")
        result(nil)
      case "askPermission":
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
          _, _ in
          DispatchQueue.main.async { result(nil) }
        }
      case "update":
        if let json = arguments["releases"] as? String, let data = json.data(using: .utf8),
          let releases = try? JSONDecoder().decode([Release].self, from: data)
        {
          self?.notify(releases, quiet: arguments["quiet"] as? Bool ?? false)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func schedule() {
    guard !(UserDefaults.standard.string(forKey: Self.serverKey) ?? "").isEmpty else { return }
    let request = BGAppRefreshTaskRequest(identifier: Self.taskId)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
    try? BGTaskScheduler.shared.submit(request)
  }

  private func check(done: @escaping (Bool) -> Void) -> URLSessionTask? {
    let defaults = UserDefaults.standard
    guard let server = defaults.string(forKey: Self.serverKey), !server.isEmpty,
      let account = defaults.string(forKey: Self.accountKey),
      let key = ServerKey.load(),
      let url = URL(string: server + "/favorites/releases")
    else {
      done(false)
      return nil
    }
    var request = URLRequest(url: url, timeoutInterval: 25)
    request.setValue(key, forHTTPHeaderField: "X-Api-Key")
    request.setValue(account, forHTTPHeaderField: "X-LP-Account")
    let task = URLSession.shared.dataTask(with: request) { data, response, _ in
      let releases = data.flatMap { try? JSONDecoder().decode([Release].self, from: $0) }
      DispatchQueue.main.async {
        guard (response as? HTTPURLResponse)?.statusCode == 200, let releases else {
          done(false)
          return
        }
        self.notify(releases, quiet: false)
        done(true)
      }
    }
    task.resume()
    return task
  }

  /// Each release once; `quiet`: the user is looking at the app.
  private func notify(_ releases: [Release], quiet: Bool) {
    let defaults = UserDefaults.standard
    var known = defaults.stringArray(forKey: Self.notifiedKey) ?? []
    for release in releases where !known.contains(release.albumId) {
      known.append(release.albumId)
      if quiet { continue }
      let content = UNMutableNotificationContent()
      content.title = release.artist
      content.body = "\(release.kind) appena uscito: \(release.name). Vuoi scaricarlo?"
      content.sound = .default
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(
          identifier: "release-\(release.albumId)", content: content, trigger: nil))
    }
    defaults.set(Array(known.suffix(500)), forKey: Self.notifiedKey)
  }
}

/// The server's key for the check in the background, in the Keychain: also
/// readable with the phone locked (after the first unlock), as that is when
/// iOS runs it.
private enum ServerKey {
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "liveplayer.releases",
    kSecAttrAccount as String: "server-key",
  ]

  static func save(_ key: String) {
    if key == load() { return }
    SecItemDelete(query as CFDictionary)
    if key.isEmpty { return }
    var item = query
    item[kSecValueData as String] = Data(key.utf8)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(item as CFDictionary, nil)
  }

  static func load() -> String? {
    var wanted = query
    wanted[kSecReturnData as String] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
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
      throw needsToContinueInForegroundError("Apertura di LivePlayer.") {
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
      empty: "Album \(album.name) non trovato.")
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
