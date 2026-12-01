import AppKit
import Carbon
import Combine
import EventKit
import ImageIO
import FleetBridgeCore
import FleetBridgeMacTransport

protocol CalendarReading: Sendable {
    func authorizationStatus() -> EKAuthorizationStatus
    func read(authorizationRevision: UUID) async -> CalendarInfo
    func requestAccess() async -> CalendarInfo
}

enum CalendarDataState { case loading, ready, unavailable }

/// A bounded EventKit query result; authorization generation is supplied by its consumer.
struct CalendarReadCache {
    private var entry: (info: CalendarInfo, revision: UUID, fetchedAt: Date)?
    func value(for revision: UUID, at now: Date) -> CalendarInfo? {
        guard let entry, entry.revision == revision, now.timeIntervalSince(entry.fetchedAt) < 60 else { return nil }
        return entry.info
    }
    mutating func store(_ info: CalendarInfo, revision: UUID, at now: Date) {
        entry = (info, revision, now)
    }
    mutating func invalidate() { entry = nil }
}


private func calendarPermissionInfo(_ status: EKAuthorizationStatus) -> CalendarInfo {
    switch status {
    case .fullAccess: return CalendarInfo(status: "Loading Calendar…", authorized: true)
    case .notDetermined: return CalendarInfo()
    case .denied: return CalendarInfo(status: "Calendar access denied. Enable it in System Settings → Privacy & Security → Calendars")
    case .restricted: return CalendarInfo(status: "Calendar access is restricted on this Mac")
    case .writeOnly: return CalendarInfo(status: "Enable full Calendar access to read upcoming events")
    @unknown default: return CalendarInfo(status: "Calendar access unavailable")
    }
}

/// Permission requests are confined to explicit Connect / Enable actions.
@MainActor final class NativeSources: ObservableObject {
    @Published var music = NowPlayingInfo()
    @Published private var weatherState = WeatherWidgetState()
    private var weatherWidgets: [Widget] = []
    var weather: WeatherInfo { weatherWidgets.first.map { weather(for: $0) } ?? WeatherInfo() }
    @Published private(set) var musicConnected = false
    @Published private(set) var musicConnectionKnown = false
    @Published private(set) var calendar = CalendarInfo()
    @Published private(set) var calendarDataState = CalendarDataState.unavailable
    var calendarLoading: Bool { calendarDataState == .loading }
    @Published var musicEnabled: Bool {
        didSet {
            defaults.set(musicEnabled, forKey: Self.musicOptInKey)
            musicConnectionRevision = UUID()
            musicReadTask?.cancel()
            if !musicEnabled { music=NowPlayingInfo(status:"Apple Music reading is off") }
            else if !music.hasTrack { music.status="Waiting for Apple Music" }
        }
    }

    @Published var musicCatalogArtworkEnabled: Bool {
        didSet {
            defaults.set(musicCatalogArtworkEnabled, forKey: Self.catalogArtworkKey)
            musicConnectionRevision = UUID()
            musicReadTask?.cancel()
            // Discard a possibly catalog-supplied cover immediately when lookup is disabled.
            music.artworkURL = nil
            music.artworkStatus = ""
        }
    }

    private static let musicOptInKey = "wokintosh.musicEnabled"
    private static let catalogArtworkKey = "wokintosh.catalogArtworkEnabled"
    private let defaults: UserDefaults
    private let musicReader = MusicSource()
    private let calendarReader: any CalendarReading
    private let musicPermissionCheck: @Sendable () async -> Bool?
    private let weatherReader = WeatherSource()
    private var musicRefreshing = false
    private var musicReadTask: Task<NowPlayingInfo, Error>?
    private var calendarRefreshing = false
    private var calendarRefreshPending = false
    private var calendarAccessRequesting = false
    private var calendarAuthorization: EKAuthorizationStatus?
    private var musicConnectionRevision = UUID()
    private var calendarConnectionRevision = UUID()

    init(defaults: UserDefaults = .standard, calendarReader: (any CalendarReading)? = nil,
         musicPermissionCheck: (@Sendable () async -> Bool?)? = nil) {
        self.defaults = defaults
        self.calendarReader = calendarReader ?? CalendarSource()
        let musicReader = self.musicReader
        self.musicPermissionCheck = musicPermissionCheck ?? { await musicReader.hasPermission() }
        musicEnabled = defaults.bool(forKey: Self.musicOptInKey)
        musicCatalogArtworkEnabled = defaults.object(forKey: Self.catalogArtworkKey) as? Bool ?? true
        refreshCalendarAuthorization()
    }

    func refresh(document: DashboardDocument, sharing:SourceSharingOptions=SourceSharingOptions(), localHostID:String?=nil) async {
        refreshCalendarAuthorization()
        let kinds = Set(document.widgets.filter{$0.hostID == nil || $0.hostID == localHostID}.map(\.kind))
        // Snapshot choices before the first suspension, so later document edits can invalidate them.
        weatherWidgets = document.widgets.filter { $0.kind == .weather }
        let requests = weatherState.synchronize(widgets: document.widgets)
        async let musicUpdate: Void = refreshMusicIfVisible(kinds.contains(.music) || sharing.shareMusic)
        async let calendarUpdate: Void = refreshCalendarIfVisible(kinds.contains(.calendar) || sharing.shareCalendar)
        async let weatherUpdate: Void = refreshWeather(requests: requests)
        _ = await (musicUpdate, calendarUpdate, weatherUpdate)
    }

    func connectMusic() async {
        musicConnectionRevision = UUID()
        musicEnabled = true
        await updateMusic(allowPrompt: true)
    }

    /// Current authorization is independent of EventKit data, Music, remote feeds, and visible widgets.
    @discardableResult
    func refreshCalendarAuthorization() -> Bool {
        let status = calendarReader.authorizationStatus()
        if calendarAuthorization != status {
            calendarAuthorization = status
            calendarConnectionRevision = UUID()
            // Coalesce changes during an old read into one read of the latest granted generation.
            calendarRefreshPending = status == .fullAccess && calendarRefreshing
            calendar = calendarPermissionInfo(status)
            calendarDataState = status == .fullAccess ? .loading : .unavailable
        }
        return status == .fullAccess
    }

    /// Permission preflight never prompts; Calendar inventory is an explicit caller choice.
    func refreshConnectionStatus(readCalendarData:Bool=true) async {
        refreshCalendarAuthorization()
        async let calendarUpdate: Void = refreshCalendarIfVisible(readCalendarData)
        async let musicUpdate: Void = refreshMusicConnectionStatus()
        _ = await (calendarUpdate, musicUpdate)
    }

    private func refreshMusicConnectionStatus() async {
        let revision = musicConnectionRevision
        let permission = await musicPermissionCheck()
        guard musicConnectionRevision == revision else { return }
        musicConnectionKnown = permission != nil
        if let permission {
            musicConnected = permission
            if permission && !musicEnabled { music=NowPlayingInfo(status:"Apple Music reading is off") }
        }
    }

    func weather(for widget: Widget) -> WeatherInfo { weatherState.weather(for: widget) }

    /// Synchronous invalidation for document edits; fetching stays on the normal refresh path.
    func updateWidgets(_ widgets: [Widget]) {
        weatherWidgets = widgets.filter { $0.kind == .weather }
        weatherState.setWidgets(widgets)
    }

    func requestCalendarAccess() async {
        // A grant may have changed since the button was drawn. Never ask again for an existing grant.
        if refreshCalendarAuthorization() {
            await refreshCalendarIfVisible(true)
            return
        }
        guard !calendarAccessRequesting else { return }
        calendarAccessRequesting = true
        calendarConnectionRevision = UUID()
        let revision = calendarConnectionRevision
        defer { calendarAccessRequesting = false }
        let info = await calendarReader.requestAccess()
        let unchanged = revision == calendarConnectionRevision
        guard refreshCalendarAuthorization() else {
            // Preserve an operational failure only while this still-current request has no OS decision.
            if unchanged, calendarAuthorization == .notDetermined, !info.authorized {
                calendar = CalendarInfo(status: info.status)
                calendarDataState = .unavailable
            }
            return
        }
        if unchanged { applyCalendar(info, revision: calendarConnectionRevision) }
        else { await refreshCalendarIfVisible(true) }
    }

    func performPlayback(_ action: String) async {
        guard ["playpause", "next", "previous"].contains(action) else { return }
        guard musicIsRunning else {
            musicConnectionKnown = false
            music = NowPlayingInfo(status: "Open Apple Music to use playback controls")
            return
        }
        do {
            // This user click authorizes the selected media action and any required consent prompt.
            musicConnectionRevision = UUID()
            try await musicReader.playback(action)
            musicEnabled = true
            await updateMusic(allowPrompt: false)
        } catch {
            music.status = error.localizedDescription
        }
    }

    func searchPlaces(query: String) async throws -> [PlaceResult] {
        try await weatherReader.search(query: query)
    }

    private var musicIsRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" && !$0.isTerminated }
    }

    private func refreshMusicIfVisible(_ visible: Bool) async {
        guard visible, musicEnabled else { return }
        await updateMusic(allowPrompt: false)
    }

    private func updateMusic(allowPrompt: Bool) async {
        guard !musicRefreshing else { return }
        guard musicIsRunning else {
            musicConnectionKnown = false
            music = NowPlayingInfo(status: "Open Apple Music to show Now Playing")
            return
        }
        musicRefreshing = true
        let revision = musicConnectionRevision
        let allowCatalogArtwork = musicCatalogArtworkEnabled
        let readTask = Task { [musicReader] in
            try await musicReader.read(allowPrompt: allowPrompt, allowCatalogArtwork: allowCatalogArtwork)
        }
        musicReadTask = readTask
        defer { musicReadTask = nil; musicRefreshing = false }
        do {
            let result = try await readTask.value
            guard revision == musicConnectionRevision, allowCatalogArtwork == musicCatalogArtworkEnabled else { return }
            musicConnectionKnown = true
            musicConnected = true
            guard musicEnabled else { return }
            music = result
        } catch is CancellationError {
            return
        } catch let error as MusicPermissionError {
            guard revision == musicConnectionRevision else { return }
            // A stopped target cannot be preflighted; that is distinct from a denied grant.
            if case .unavailable = error {
                musicConnectionKnown = false
            } else {
                musicConnectionKnown = true
                musicConnected = false
                musicEnabled = false
            }
            music = NowPlayingInfo(status: error.localizedDescription)
        } catch {
            guard revision == musicConnectionRevision else { return }
            music = NowPlayingInfo(status: "Apple Music unavailable: \(error.localizedDescription)")
        }
    }

    private func refreshCalendarIfVisible(_ visible: Bool) async {
        guard refreshCalendarAuthorization(), visible, !calendarRefreshing else { return }
        calendarRefreshing = true
        defer { calendarRefreshing = false }
        repeat {
            calendarRefreshPending = false
            let revision = calendarConnectionRevision
            if calendarDataState != .ready {
                calendarDataState = .loading
                calendar.status = "Loading Calendar…"
            }
            let info = await calendarReader.read(authorizationRevision: revision)
            applyCalendar(info, revision: revision)
        } while calendarRefreshPending && refreshCalendarAuthorization()
    }

    private func applyCalendar(_ info: CalendarInfo, revision: UUID) {
        // Recheck after suspension: old event reads cannot resurrect revoked access or stale events.
        guard refreshCalendarAuthorization(), revision == calendarConnectionRevision else { return }
        if info.authorized {
            calendar = info
            calendarDataState = .ready
        } else {
            // EventKit may have begun this read with an older grant. The current OS grant wins.
            calendar = CalendarInfo(status: "Calendar access is granted. Event data is unavailable; refresh to try again.", authorized: true)
            calendarDataState = .unavailable
        }
    }

    private func refreshWeather(requests: [WeatherWidgetRequest]) async {
        await withTaskGroup(of: (WeatherWidgetRequest, WeatherInfo).self) { group in
            for request in requests {
                group.addTask { [weatherReader] in
                    (request, await weatherReader.read(url: request.url, place: ""))
                }
            }
            for await (request, info) in group {
                weatherState.complete(request, with: info)
            }
        }
    }
}

private enum MusicPermissionError: LocalizedError {
    case needsConsent, denied, unavailable
    var errorDescription: String? {
        switch self {
        case .needsConsent: return "Connect Apple Music to allow access"
        case .denied: return "Allow Wokintosh in System Settings → Privacy & Security → Automation, then connect again"
        case .unavailable: return "Apple Music is no longer running"
        }
    }
}

/// Process execution, artwork I/O, and Apple Events consent preflight all run off the main actor.
private actor MusicSource {
    /// IDs are optional for streams; metadata also guards reused library IDs and catalog matches.
    private struct ArtworkIdentity: Hashable {
        var persistentID: String
        var title: String
        var artist: String
        var album: String
        var duration: Double
        var arguments: [String] { [persistentID, title, artist, album, String(duration)] }
        var catalogTrack: MusicArtworkTrack { .init(title: title, artist: artist, album: album, duration: duration) }
    }
    private struct ArtworkRequest: Hashable { var identity: ArtworkIdentity; var allowCatalog: Bool }
    private struct ArtworkAttempt { var at: Date; var status: String; var retryAfter: TimeInterval }
    private struct ArtworkCacheEntry { var url: URL; var fromCatalog: Bool }
    private enum ArtworkResult { case available(URL, fromCatalog: Bool), missing, noCatalogMatch, changed }
    private enum ArtworkError: Error { case incomplete, invalidImage, oversized, catalogUnavailable, catalogThrottled }
    private var artworkCache: [ArtworkIdentity: ArtworkCacheEntry] = [:]
    private var artworkAttempts: [ArtworkRequest: ArtworkAttempt] = [:]
    private var artworkDirectory: URL?
    private let catalogHTTP = MusicArtworkHTTPClient()
    private var nextCatalogRequest = Date.distantPast

    deinit {
        if let directory = artworkDirectory { try? FileManager.default.removeItem(at: directory) }
    }

    private func checkPermission(allowPrompt: Bool) throws {
        var target = AEAddressDesc()
        let bundleID = "com.apple.Music"
        let result = bundleID.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, bundleID.utf8.count, &target) }
        guard result == noErr else { throw MusicPermissionError.unavailable }
        defer { AEDisposeDesc(&target) }
        let status = AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), allowPrompt)
        switch status {
        case noErr: return
        case OSStatus(errAEEventWouldRequireUserConsent): throw MusicPermissionError.needsConsent
        case OSStatus(errAEEventNotPermitted): throw MusicPermissionError.denied
        default: throw MusicPermissionError.unavailable
        }
    }

    func hasPermission() -> Bool? {
        do { try checkPermission(allowPrompt: false); return true }
        catch MusicPermissionError.unavailable { return nil }
        catch { return false }
    }

    private func identity(from data: Data, info: NowPlayingInfo) throws -> ArtworkIdentity {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return ArtworkIdentity(persistentID: object?["trackID"] as? String ?? "", title: info.title,
                               artist: info.artist, album: info.album, duration: info.duration)
    }

    func read(allowPrompt: Bool, allowCatalogArtwork: Bool = false) async throws -> NowPlayingInfo {
        try Task.checkCancellation()
        try checkPermission(allowPrompt: allowPrompt)
        let data = try CommandRunner.run("/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", Self.metadataScript], timeout: 4, maxBytes: 256 * 1024)
        var info = try NativeSourceParser.music(from: data)
        guard info.hasTrack else { return info }
        let key = try identity(from: data, info: info)
        let request = ArtworkRequest(identity: key, allowCatalog: allowCatalogArtwork)
        if !allowCatalogArtwork {
            for (oldKey, entry) in artworkCache where entry.fromCatalog {
                try? FileManager.default.removeItem(at: entry.url)
                artworkCache.removeValue(forKey: oldKey)
            }
        }
        if let cached = artworkCache[key], FileManager.default.fileExists(atPath: cached.url.path) {
            info.artworkURL = cached.url
            return info
        }
        let now = Date()
        if let attempt = artworkAttempts[request], now.timeIntervalSince(attempt.at) < attempt.retryAfter {
            info.artworkStatus = attempt.status
            return info
        }
        let status: String
        let retryAfter: TimeInterval
        do {
            switch try await fetchArtwork(identity: key, allowCatalog: allowCatalogArtwork) {
            case .available(let url, let fromCatalog):
                info.artworkURL = url
                artworkCache[key] = ArtworkCacheEntry(url: url, fromCatalog: fromCatalog)
                status = ""
                retryAfter = 0
            case .missing:
                status = "Music did not expose artwork for this track. Enable Apple catalog artwork in Connections to look for a matching cover."
                retryAfter = 30
            case .noCatalogMatch:
                status = "Music did not expose artwork, and no exact Apple catalog match was found."
                retryAfter = 60
            case .changed:
                status = "The track changed while artwork was loading."
                retryAfter = 0
            }
        } catch {
            try Task.checkCancellation()
            status = Self.artworkErrorStatus(error)
            if case ArtworkError.catalogThrottled = error { retryAfter = 3 } else { retryAfter = 30 }
        }
        info.artworkStatus = status
        artworkAttempts[request] = ArtworkAttempt(at: now, status: status, retryAfter: retryAfter)
        if artworkCache.count > 12 {
            for (oldKey, entry) in artworkCache where oldKey != key {
                try? FileManager.default.removeItem(at: entry.url)
                artworkCache.removeValue(forKey: oldKey)
            }
        }
        if artworkAttempts.count > 100 { artworkAttempts = [request: ArtworkAttempt(at: now, status: status, retryAfter: retryAfter)] }
        return info
    }

    func playback(_ action: String) throws {
        let command: String
        switch action {
        case "playpause": command = "playpause"
        case "next": command = "next track"
        case "previous": command = "previous track"
        default: return
        }
        try checkPermission(allowPrompt: true)
        _ = try CommandRunner.run("/usr/bin/osascript", arguments: ["-e", "tell application id \"com.apple.Music\" to \(command)"], timeout: 4, maxBytes: 32 * 1024)
    }

    private func fetchArtwork(identity: ArtworkIdentity, allowCatalog: Bool) async throws -> ArtworkResult {
        if artworkDirectory == nil {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wokintosh-artwork-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            artworkDirectory = directory
        }
        guard let directory = artworkDirectory else { throw ArtworkError.incomplete }
        let rawURL = directory.appendingPathComponent(UUID().uuidString + ".raw")
        defer { try? FileManager.default.removeItem(at: rawURL) }
        do {
            let response = try CommandRunner.run("/usr/bin/osascript", arguments: ["-e", Self.artworkScript, rawURL.path] + identity.arguments,
                                                 timeout: 4, maxBytes: 32 * 1024)
            switch String(data: response, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "missing": break
            case "changed": return .changed
            case "exported":
                let size = try rawURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0 else { throw ArtworkError.incomplete }
                guard size <= 16 * 1024 * 1024 else { throw ArtworkError.oversized }
                return .available(try cacheImage(Data(contentsOf: rawURL), directory: directory), fromCatalog: false)
            default: throw ArtworkError.incomplete
            }
        } catch {
            // A streaming item can expose an empty collection or fail artwork export while
            // Music's own UI still has a cover. Catalog lookup is explicitly user controlled.
            if !allowCatalog { throw error }
        }
        guard allowCatalog else { return .missing }
        guard MusicArtworkCatalog.searchURL(for: identity.catalogTrack) != nil else { return .noCatalogMatch }
        guard Date() >= nextCatalogRequest else { throw ArtworkError.catalogThrottled }
        nextCatalogRequest = Date().addingTimeInterval(3) // At most 20 searches per minute, including rapid skips.
        let lookup = MusicArtworkLookup { [catalogHTTP] url, limit in try await catalogHTTP.fetch(url, maxBytes: limit) }
        let image: Data
        do {
            guard let found = try await lookup.artwork(for: identity.catalogTrack) else { return .noCatalogMatch }
            image = found
        } catch {
            try Task.checkCancellation()
            throw ArtworkError.catalogUnavailable
        }
        // Network results may arrive after a skip. Re-read actual Music metadata before caching.
        try Task.checkCancellation()
        let latestData = try CommandRunner.run("/usr/bin/osascript", arguments: ["-l", "JavaScript", "-e", Self.metadataScript], timeout: 4, maxBytes: 256 * 1024)
        let latestInfo = try NativeSourceParser.music(from: latestData)
        try Task.checkCancellation()
        guard latestInfo.hasTrack, try self.identity(from: latestData, info: latestInfo) == identity else { return .changed }
        return .available(try cacheImage(image, directory: directory), fromCatalog: true)
    }

    private func cacheImage(_ raw: Data, directory: URL) throws -> URL {
        guard !raw.isEmpty, raw.count <= 16 * 1024 * 1024 else { throw ArtworkError.oversized }
        guard let imageSource = CGImageSourceCreateWithData(raw as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= 16 * 1024 * 1024 else { throw ArtworkError.invalidImage }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 1024]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw ArtworkError.invalidImage }
        let url = directory.appendingPathComponent(UUID().uuidString + ".png")
        try png.write(to: url, options: .atomic)
        return url
    }

    private static func artworkErrorStatus(_ error: Error) -> String {
        if case ArtworkError.catalogThrottled = error { return "Apple catalog artwork is waiting to retry." }
        if case ArtworkError.catalogUnavailable = error { return "Apple catalog artwork is unavailable. Wokintosh will retry." }
        if case RunnerError.timedOut = error { return "Artwork request timed out. Wokintosh will retry." }
        if case ArtworkError.oversized = error { return "Apple Music artwork is too large to display." }
        if case ArtworkError.invalidImage = error { return "Apple Music artwork could not be decoded." }
        return "Artwork could not be read from Apple Music. Wokintosh will retry."
    }

    private static let metadataScript = #"""
    function run() {
        const music = Application('com.apple.Music');
        const state = music.playerState();
        if (state === 'stopped') return JSON.stringify({title:'',isPlaying:false,position:0,duration:0});
        const track = music.currentTrack();
        if (!track.exists()) return JSON.stringify({title:'',isPlaying:false,position:0,duration:0});
        function text(getter) { try { return String(getter() || ''); } catch (_) { return ''; } }
        function number(getter) { try { const n = Number(getter()); return isFinite(n) ? n : 0; } catch (_) { return 0; } }
        return JSON.stringify({title:text(() => track.name()),artist:text(() => track.artist()),
            album:text(() => track.album()),trackID:text(() => track.persistentID()),isPlaying:state === 'playing',
            position:number(() => music.playerPosition()),duration:number(() => track.duration())});
    }
    """#

    private static let artworkScript = #"""
    on textValue(value)
        if value is missing value then return ""
        return value as text
    end textValue

    on matchesTrack(candidate, expectedID, expectedTitle, expectedArtist, expectedAlbum, expectedDuration)
        tell application id "com.apple.Music"
            if expectedID is not "" then
                try
                    if (persistent ID of candidate as text) is not expectedID then return false
                on error
                    return false
                end try
            end if
            set actualTitle to ""
            set actualArtist to ""
            set actualAlbum to ""
            set actualDuration to 0
            try
                set actualTitle to my textValue(name of candidate)
            end try
            try
                set actualArtist to my textValue(artist of candidate)
            end try
            try
                set actualAlbum to my textValue(album of candidate)
            end try
            try
                set durationValue to duration of candidate
                if durationValue is not missing value then set actualDuration to durationValue
            end try
        end tell
        considering case
            if actualTitle is not expectedTitle or actualArtist is not expectedArtist or actualAlbum is not expectedAlbum then return false
        end considering
        if actualDuration < 0 then set actualDuration to 0
        if actualDuration < expectedDuration - 0.01 or actualDuration > expectedDuration + 0.01 then return false
        return true
    end matchesTrack

    on run argv
        set outputPath to item 1 of argv
        set expectedID to item 2 of argv
        set expectedTitle to item 3 of argv
        set expectedArtist to item 4 of argv
        set expectedAlbum to item 5 of argv
        set expectedDuration to (item 6 of argv) as real
        tell application id "com.apple.Music"
            if player state is stopped then return "changed"
            set currentSong to current track
        end tell
        if not my matchesTrack(currentSong, expectedID, expectedTitle, expectedArtist, expectedAlbum, expectedDuration) then return "changed"
        tell application id "com.apple.Music"
            if (count artworks of currentSong) is 0 then return "missing"
            set imageBytes to raw data of artwork 1 of currentSong
            if player state is stopped then return "changed"
            set latestSong to current track
        end tell
        if not my matchesTrack(latestSong, expectedID, expectedTitle, expectedArtist, expectedAlbum, expectedDuration) then return "changed"
        set outputFile to open for access POSIX file outputPath with write permission
        try
            set eof outputFile to 0
            write imageBytes to outputFile
            close access outputFile
        on error messageText number errorNumber
            try
                close access outputFile
            end try
            error messageText number errorNumber
        end try
        return "exported"
    end run
    """#
}

private actor CalendarSource: CalendarReading {
    nonisolated func authorizationStatus() -> EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    private lazy var store = EKEventStore()
    private var cache = CalendarReadCache()
    private var changeObserver: NSObjectProtocol?

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    private func observeStoreChangesIfNeeded() {
        guard changeObserver == nil else { return }
        // The callback transfers only this actor reference, never EventKit objects or the notification.
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: nil) { [weak self] _ in
            Task { await self?.invalidateCache() }
        }
    }

    private func invalidateCache() {
        cache.invalidate()
    }

    func requestAccess() async -> CalendarInfo {
        do {
            guard try await store.requestFullAccessToEvents() else {
                return CalendarInfo(status: "Calendar access denied. Enable it in System Settings → Privacy & Security → Calendars")
            }
            // Explicit Enable refreshes inventory even when no Calendar widget is visible.
            invalidateCache()
            return read(authorizationRevision: UUID())
        } catch {
            return CalendarInfo(status: "Calendar access unavailable: \(error.localizedDescription)")
        }
    }

    func read(authorizationRevision: UUID) -> CalendarInfo {
        let permission = authorizationStatus()
        guard permission == .fullAccess else {
            invalidateCache()
            return calendarPermissionInfo(permission)
        }
        observeStoreChangesIfNeeded()
        let now = Date()
        if let cached = cache.value(for: authorizationRevision, at: now) { return cached }
        let calendars = store.calendars(for: .event).map { calendar in
            CalendarDescriptor(id: calendar.calendarIdentifier, title: calendar.title, sourceTitle: calendar.source.title)
        }.sorted { first, second in
            if first.sourceTitle != second.sourceTitle { return first.sourceTitle < second.sourceTitle }
            if first.title != second.title { return first.title < second.title }
            return first.id < second.id
        }
        let end = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400)
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { $0.startDate == $1.startDate ? ($0.title ?? "") < ($1.title ?? "") : $0.startDate < $1.startDate }
            .map { event in CalendarEntry(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier):\(event.startDate.timeIntervalSince1970)",
                                         title: event.title?.isEmpty == false ? event.title : "Untitled event",
                                         startDate: event.startDate, endDate: event.endDate, isAllDay: event.isAllDay,
                                         calendarID: event.calendar.calendarIdentifier, calendarTitle: event.calendar.title) }
        // Keep every candidate in this bounded seven-day window; widgets filter before applying their own limits.
        let result = CalendarInfo(events: events, status: events.isEmpty ? "No events in the next 7 days" : "Upcoming · next 7 days", authorized: true, calendars: calendars)
        cache.store(result, revision: authorizationRevision, at: now)
        return result
    }
}

private actor WeatherSource {
    private struct CacheEntry { var info: WeatherInfo; var fetchedAt: Date }
    private var cache: [URL: CacheEntry] = [:]
    private var failures: [URL: Date] = [:]
    private var inFlight: [URL: Task<WeatherInfo, Never>] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    func read(url: URL, place: String) async -> WeatherInfo {
        let task: Task<WeatherInfo, Never>
        let ownsRequest: Bool
        if let pending = inFlight[url] {
            task = pending
            ownsRequest = false
        } else {
            task = Task { await self.readUnshared(url: url) }
            inFlight[url] = task
            ownsRequest = true
        }
        var info = await task.value
        if ownsRequest { inFlight.removeValue(forKey: url) }
        info.place = place
        return info
    }

    private func readUnshared(url: URL) async -> WeatherInfo {
        let place = ""
        let now = Date()
        if let cached = cache[url], now.timeIntervalSince(cached.fetchedAt) < 600 {
            var info = cached.info
            info.place = place
            return info
        }
        // A failed endpoint should not be retried every dashboard tick.
        if let failedAt = failures[url], now.timeIntervalSince(failedAt) < 60 { return unavailable(url: url, place: place) }
        do {
            let data = try await fetch(url)
            let info = try NativeSourceParser.weather(from: data, place: place)
            cache[url] = CacheEntry(info: info, fetchedAt: now)
            failures.removeValue(forKey: url)
            if cache.count > 12 { cache = [url: CacheEntry(info: info, fetchedAt: now)] }
            return info
        } catch {
            failures[url] = Date()
            if failures.count > 24 { failures = [url: Date()] }
            return unavailable(url: url, place: place)
        }
    }

    private func unavailable(url: URL, place: String) -> WeatherInfo {
        var info = cache[url]?.info ?? WeatherInfo(place: place)
        info.place = place
        info.status = info.temperature == nil ? "Weather unavailable. Check the network; retrying shortly" : "Weather unavailable · showing last update"
        return info
    }

    func search(query: String) async throws -> [PlaceResult] {
        guard let url = NativeSourceRequest.geocodingURL(query: query) else { return [] }
        return try NativeSourceParser.places(from: await fetch(url))
    }

    private func fetch(_ url: URL) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw NativeSourceError.service("Weather service unavailable")
        }
        guard response.expectedContentLength <= 512 * 1024 else { throw NativeSourceError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512 * 1024 else { throw NativeSourceError.invalidResponse }
            data.append(byte)
        }
        return data
    }
}
