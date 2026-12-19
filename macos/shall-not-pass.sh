#!/usr/bin/env bash
# shall-not-pass — quiets Spotify's interruptions without touching system volume
# https://github.com/andrewgwoodruff/shall-not-pass
#
# This file is the whole program. On start it builds the event-driven Swift
# daemon embedded at the bottom of this file (once per version, cached in
# ~/Library/Caches/shall-not-pass) and runs it. Without the Xcode Command Line
# Tools it falls back to the 2-second polling loop below.
#
# Every install and update path only ever copies this one file, so any
# version of install.sh or update.sh can install any version of the daemon.
#
# Usage: shall-not-pass.sh            run the daemon
#        shall-not-pass.sh --build    build the Swift daemon only (exit 1 if unavailable)
#        shall-not-pass.sh --source   print the embedded Swift source
#        shall-not-pass.sh --self-test   build the Swift daemon and run its tests

set -euo pipefail

SELF="${BASH_SOURCE[0]}"
CACHE_DIR="$HOME/Library/Caches/shall-not-pass"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

# Print the embedded block between __NAME__ and __END_NAME__
embedded() {
    sed -n "/^__${1}__\$/,/^__END_${1}__\$/p" "$SELF" | sed '1d;$d'
}

# Build the Swift daemon if this version isn't cached yet; print its path.
build_swift() {
    if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
        # /usr/bin/swiftc exists even without the tools and would pop up an
        # install dialog, so check xcode-select first.
        log "Xcode Command Line Tools not found. Using the shell version (2s polling)." >&2
        log "For near-instant muting: run 'xcode-select --install', then restart shall-not-pass." >&2
        return 1
    fi

    local hash bin tmp
    hash=$({ embedded SWIFT; embedded INFO_PLIST; } | shasum -a 256 | cut -c1-12)
    bin="$CACHE_DIR/$hash/shall-not-pass"
    if [ -x "$bin" ]; then
        echo "$bin"
        return 0
    fi

    log "Building event-driven daemon..." >&2
    tmp=$(mktemp -d)
    embedded SWIFT > "$tmp/shall-not-pass.swift"
    embedded INFO_PLIST > "$tmp/Info.plist"
    # The embedded Info.plist supplies NSAppleEventsUsageDescription; without
    # it macOS can deny Apple Events from the binary without prompting.
    if xcrun swiftc -O -o "$tmp/shall-not-pass" "$tmp/shall-not-pass.swift" \
            -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$tmp/Info.plist" \
            >"$tmp/build.log" 2>&1 \
        && codesign --force --sign - --identifier com.shall-not-pass "$tmp/shall-not-pass" >>"$tmp/build.log" 2>&1; then
        rm -rf "$CACHE_DIR"
        mkdir -p "$CACHE_DIR/$hash"
        mv -f "$tmp/shall-not-pass" "$bin"
        rm -rf "$tmp"
        echo "$bin"
    else
        log "Build failed. Using the shell version (2s polling). Compiler output:" >&2
        tail -20 "$tmp/build.log" | sed 's/^/    /' >&2
        rm -rf "$tmp"
        return 1
    fi
}

case "${1:-}" in
    --build) build_swift >/dev/null; exit $? ;;
    --source) embedded SWIFT; exit 0 ;;
    --self-test) BIN=$(build_swift) || exit 1; exec "$BIN" --self-test ;;
esac

if BIN=$(build_swift); then
    exec "$BIN"
fi

# ---------------------------------------------------------------------------
# Fallback: polling version (v1)
# ---------------------------------------------------------------------------

SAVED_VOLUME=50
INTERRUPTED=false
SPOTIFY_WAS_RUNNING=false
PERMISSION_WARNED=false
ERR_FILE="/tmp/shall-not-pass-$$.err"

restore_volume() {
    if [ "$INTERRUPTED" = true ]; then
        osascript -e "tell application \"Spotify\" to set sound volume to $SAVED_VOLUME" 2>/dev/null || true
        local current_vol diff
        current_vol=$(osascript -e 'tell application "Spotify" to get sound volume' 2>/dev/null || echo "-1")
        # Spotify quantizes volume internally; accept ±1 to avoid an infinite retry loop
        diff=$(( current_vol - SAVED_VOLUME ))
        [ "$diff" -lt 0 ] && diff=$(( -diff ))
        if [ "$diff" -le 1 ]; then
            log "Volume restored to $current_vol"
            INTERRUPTED=false
        else
            log "Volume restore failed (expected $SAVED_VOLUME, got $current_vol). Will retry next poll."
        fi
    fi
}

cleanup() {
    log "Shutting down. Restoring volume..."
    restore_volume
    rm -f "$ERR_FILE"
    log "Goodbye."
    exit 0
}

trap cleanup SIGTERM SIGINT

log "shall-not-pass is watching. (poll interval: 2s)"

while true; do
    # Check if Spotify is running
    if ! pgrep -x Spotify >/dev/null 2>&1; then
        if [ "$SPOTIFY_WAS_RUNNING" = true ]; then
            log "Spotify closed. Resetting state."
            INTERRUPTED=false
            SPOTIFY_WAS_RUNNING=false
            PERMISSION_WARNED=false
        fi
        sleep 5
        continue
    fi

    if [ "$SPOTIFY_WAS_RUNNING" = false ]; then
        log "Spotify detected. Now watching."
        SPOTIFY_WAS_RUNNING=true
    fi

    CURRENT_URL=$(osascript -e 'tell application "Spotify" to get spotify url of current track' 2>"$ERR_FILE" || echo "")

    # Check for Automation permission denial
    if grep -qi "not authorized\|1743" "$ERR_FILE" 2>/dev/null; then
        if [ "$PERMISSION_WARNED" = false ]; then
            log "ERROR: Automation permission not granted. shall-not-pass cannot control Spotify."
            log "Fix: System Settings -> Privacy & Security -> Automation"
            log "     Enable your terminal app to control Spotify, then restart the daemon."
            PERMISSION_WARNED=true
        fi
        sleep 5
        continue
    fi

    PERMISSION_WARNED=false

    if [[ "$CURRENT_URL" == spotify:ad:* ]]; then
        if [ "$INTERRUPTED" = false ]; then
            SAVED_VOLUME=$(osascript -e 'tell application "Spotify" to get sound volume' 2>/dev/null || echo "50")
            if [ "$SAVED_VOLUME" = "0" ]; then
                log "Captured volume was 0 (possible stale mute). Defaulting to 50."
                SAVED_VOLUME=50
            fi
            osascript -e 'tell application "Spotify" to set sound volume to 0' 2>/dev/null || true
            INTERRUPTED=true
            log "Interruption detected. Muted. (saved volume: $SAVED_VOLUME)"
        fi
    else
        if [ "$INTERRUPTED" = true ]; then
            restore_volume
            if [ "$INTERRUPTED" = false ]; then
                log "Interruption ended. Volume restored."
            fi
        fi
    fi

    sleep 2
done

exit 0

# ---------------------------------------------------------------------------
# Embedded files, read by embedded(). Bash never reaches them (exit above), and
# the quoted heredocs keep the file valid shell for bash -n and editors.
# ---------------------------------------------------------------------------

: <<'__END_INFO_PLIST__'
__INFO_PLIST__
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.shall-not-pass</string>
    <key>CFBundleName</key>
    <string>shall-not-pass</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>shall-not-pass lowers Spotify's volume during interruptions and restores it afterward.</string>
</dict>
</plist>
__END_INFO_PLIST__

: <<'__END_SWIFT__'
__SWIFT__
// shall-not-pass — quiets Spotify's interruptions without touching system volume
// https://github.com/andrewgwoodruff/shall-not-pass
//
// How interruptions are detected: Spotify broadcasts PlaybackStateChanged when
// music resumes after one, but NOT when one starts. They only start where a
// track ends, so the daemon predicts each track's end (from its duration and
// position) and checks the current track every 50ms around that moment. A
// 2-second poll covers everything else (skips, seeks, missed events).
//
// Each Apple Event to Spotify takes about one frame (~17ms), so the hot path
// reads a single property.
//
// Everything runs on the main thread (notifications, timers, launch/quit
// events, signals), so state transitions are strictly serialized.

import AppKit
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let spotifyBundleID = "com.spotify.client"
let playbackNotification = Notification.Name("com.spotify.client.PlaybackStateChanged")
let pollInterval: TimeInterval = 2
let pausedPollEvery = 5              // while paused, only poll every 5th tick (10s)
let trackEndInterval: TimeInterval = 0.05   // fast checks around a predicted track end
let trackEndLead: TimeInterval = 0.75       // start this long before the predicted end
let trackEndGrace: TimeInterval = 2.5       // and give up this long after it
let afterRestoreWatch: TimeInterval = 3     // fast checks after unmuting, for back-to-back interruptions
let debug = ProcessInfo.processInfo.environment["SHALL_NOT_PASS_DEBUG"] == "1"
let defaultVolume = 50

let stateDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/shall-not-pass")
let stateFile = stateDir.appendingPathComponent("state.json")

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("[\(formatter.string(from: Date()))] \(message)")
}

// MARK: - Spotify (AppleScript)

struct Snapshot {
    let isPlaying: Bool
    let trackID: String
    let volume: Int
    let remaining: TimeInterval?   // seconds left in the current track
}

enum ScriptError: Error {
    case notAuthorized
    case notRunning
    case other(String)
}

final class Spotify {
    private var cache: [String: NSAppleScript] = [:]

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: spotifyBundleID).isEmpty
    }

    // Any `tell application "Spotify"` launches Spotify if it's closed,
    // so every call is gated on isRunning.
    private func run(_ source: String) -> Result<NSAppleEventDescriptor, ScriptError> {
        guard isRunning else { return .failure(.notRunning) }
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let compiled = NSAppleScript(source: source) else {
                return .failure(.other("could not create script"))
            }
            var compileError: NSDictionary?
            compiled.compileAndReturnError(&compileError)
            cache[source] = compiled
            script = compiled
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error = error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String ?? "unknown error"
            switch code {
            case -1743: return .failure(.notAuthorized)
            // Only quiet if Spotify really quit; otherwise surface it so a
            // transient connection error is logged rather than swallowed.
            case -600 where !isRunning, -609 where !isRunning: return .failure(.notRunning)
            default: return .failure(.other("\(message) (\(code))"))
            }
        }
        return .success(result)
    }

    func snapshot() -> Result<Snapshot, ScriptError> {
        // With nothing loaded (e.g. just after launch), `current track`
        // raises -1728; report an empty track ID instead of an error.
        run("""
        tell application "Spotify"
            set trackURL to ""
            set trackLength to 0
            try
                set trackURL to spotify url of current track
                set trackLength to duration of current track
            end try
            return {player state as string, trackURL, sound volume, player position, trackLength}
        end tell
        """).map { list in
            let position = list.atIndex(4)?.doubleValue ?? 0
            let durationMs = list.atIndex(5)?.doubleValue ?? 0
            return Snapshot(
                isPlaying: list.atIndex(1)?.stringValue == "playing",
                trackID: list.atIndex(2)?.stringValue ?? "",
                volume: Int(list.atIndex(3)?.int32Value ?? -1),
                remaining: durationMs > 0 ? durationMs / 1000 - position : nil
            )
        }
    }

    // One Apple Event (~17ms): the hot path around track ends.
    func trackID() -> Result<String, ScriptError> {
        run("""
        tell application "Spotify"
            try
                return spotify url of current track
            end try
            return ""
        end tell
        """).map { $0.stringValue ?? "" }
    }

    // Reads the volume and mutes in one script, so muting doesn't wait for
    // a separate round trip. Returns the volume from before muting.
    func muteReturningVolume() -> Result<Int, ScriptError> {
        run("""
        tell application "Spotify"
            set previous to sound volume
            set sound volume to 0
            return previous
        end tell
        """).map { Int($0.int32Value) }
    }

    func volume() -> Result<Int, ScriptError> {
        run("tell application \"Spotify\" to return sound volume").map { Int($0.int32Value) }
    }

    @discardableResult
    func setVolume(_ volume: Int) -> Result<Void, ScriptError> {
        run("tell application \"Spotify\" to set sound volume to \(volume)").map { _ in () }
    }
}

// MARK: - Persisted state

// Written before muting, deleted after a successful restore. If the daemon
// dies mid-interruption (crash, kill, reboot), the next start restores the real volume
// instead of guessing.
struct PersistedState: Codable {
    var savedVolume: Int
}

func loadPersisted() -> PersistedState? {
    guard let data = try? Data(contentsOf: stateFile) else { return nil }
    return try? JSONDecoder().decode(PersistedState.self, from: data)
}

func savePersisted(_ state: PersistedState) {
    try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
        try? data.write(to: stateFile, options: .atomic)
    }
}

func clearPersisted() {
    try? FileManager.default.removeItem(at: stateFile)
}

// MARK: - Decisions (no I/O)

// Spotify's own ID prefix for these tracks.
func isInterruption(_ trackID: String) -> Bool { trackID.hasPrefix("spotify:ad:") }

// Spotify rounds volumes (set 85, read back 84), so two volumes within 1 are the same.
func same(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= 1 }

enum Playing: Equatable {
    case music(playing: Bool)
    case interruption
    case unknown            // empty track ID: transitional or stopped; never acted on
}

enum Action: Equatable {
    case mute               // set the volume to 0; the shell reports the volume from just before
    case setVolume(Int)     // give the volume back
    case persist(Int)       // save the volume to give back, in case the daemon dies first
    case clearPersisted
    case log(String)
}

// Every decision lives here, with no clocks and no Spotify calls, so the tests
// can replay exact sequences of events. Two rules keep it free of races:
//
// 1. A volume reading only means "you changed it" if the daemon didn't cause
//    it. Spotify applies volume changes some time after they're sent, so each
//    change the daemon sends waits in `sent` until Spotify reports it, however
//    long that takes. A reading that matches one is the daemon's own.
//
// 2. The volume is decided from what's playing now, every time anything is
//    observed: 0 during an interruption, the volume owed back once music
//    plays. Nothing is decided on an earlier check that may have gone stale.
struct Controller {
    enum Phase: Equatable {
        case music
        case interruption
        case handsOff       // you turned it up during an interruption; left alone until it ends
    }

    private(set) var phase: Phase = .music
    private(set) var userVolume: Int?
    private(set) var owed: Int?        // to give back once music plays; persisted while set
    private(set) var lastSeen: Int?    // the last volume Spotify reported
    private(set) var sent: [Int] = []  // sent by the daemon, not yet reported by Spotify, oldest first
    private var lastCommand: Int?      // the most recent volume sent
    private var owedFromRestore = false
    private var pendingTicks = 0

    init(persisted: Int? = nil) {
        if let persisted = persisted {
            owed = persisted
            phase = .interruption   // until something says music is playing again
        }
    }

    var desired: Int? {
        switch phase {
        case .interruption: return 0
        case .handsOff: return nil
        case .music: return owed
        }
    }

    // What's playing now.
    mutating func observe(_ playing: Playing) -> [Action] {
        var actions: [Action] = []
        switch playing {
        case .unknown:
            return []
        case .interruption:
            if phase == .music {
                phase = .interruption
                // Back-to-back interruptions keep the volume still owed from the last one.
                owedFromRestore = owed != nil
                let save = owed ?? userVolume ?? defaultVolume
                owed = save
                actions.append(.persist(save))
            }
        case .music(let isPlaying):
            switch phase {
            case .handsOff:
                phase = .music
                actions.append(.log("Interruption ended."))
            case .interruption where isPlaying:
                phase = .music
            default:
                break
            }
        }
        return actions + reconcile()
    }

    // A volume Spotify reported.
    mutating func observe(volume v: Int) -> [Action] {
        var actions: [Action] = []
        if let i = sent.firstIndex(where: { same($0, v) }) {
            // The daemon's own change, now applied. Spotify applies changes in
            // order, so anything sent before it was applied (or overwritten) too.
            sent.removeFirst(i + 1)
            pendingTicks = 0
        } else if let seen = lastSeen, !same(seen, v) {
            // Changed, and not by the daemon: by you.
            switch phase {
            case .interruption where v > 1:
                phase = .handsOff
                owed = nil
                forgetSent()
                if v > 0 { userVolume = v }
                actions += [.clearPersisted, .log("Volume changed to \(v) during interruption. Respecting your change until it ends.")]
            case .music:
                if v > 0 { userVolume = v }
                if owed != nil {
                    // You set a volume before the daemon's restore arrived; yours wins.
                    owed = nil
                    forgetSent()
                    actions.append(.clearPersisted)
                }
            case .handsOff:
                if v > 0 { userVolume = v }
            default:
                break
            }
        } else if lastSeen == nil, phase == .music, owed == nil, v > 0 {
            userVolume = v   // first look
        }
        lastSeen = v
        return actions + reconcile()
    }

    // The volume from just before a mute took effect (muting reads it in the same step).
    mutating func muted(previous p: Int) -> [Action] {
        if let i = sent.dropLast().firstIndex(where: { same($0, p) }) {
            sent.removeFirst(i + 1)   // an earlier change of the daemon's had already applied
        } else if p > 1, !owedFromRestore, let o = owed, !same(o, p) {
            // Changed during the song without a reading in between: that's your volume.
            userVolume = p
            owed = p
            lastSeen = p
            return [.persist(p)]
        }
        lastSeen = p
        return p <= 1 && !owedFromRestore
            ? [.log("Volume was already 0 (possible stale mute). Will restore to \(owed ?? defaultVolume).")]
            : []
    }

    // The 2-second poll. A change Spotify never reports (dropped) is sent again.
    mutating func tick() -> [Action] {
        guard !sent.isEmpty else { return [] }
        pendingTicks += 1
        guard pendingTicks >= 2 else { return [] }
        forgetSent()
        return reconcile()
    }

    // Spotify quit: nothing sent will arrive, and its volume on relaunch is unknown.
    mutating func spotifyQuit() {
        forgetSent()
        lastSeen = nil
    }

    private mutating func forgetSent() {
        sent.removeAll()
        lastCommand = nil
        pendingTicks = 0
    }

    // Move Spotify toward the volume that's right for what's playing now.
    private mutating func reconcile() -> [Action] {
        guard let target = desired else { return [] }
        let inFlight = lastCommand.map { same($0, target) } ?? false
        let there = sent.isEmpty && (lastSeen.map { same($0, target) } ?? false)
        if there {
            if phase == .music, let o = owed {
                // The volume is back where it belongs.
                owed = nil
                userVolume = o
                owedFromRestore = false
                lastCommand = nil
                return [.clearPersisted]
            }
            return []
        }
        if inFlight { return [] }
        lastCommand = target
        sent.append(target)
        pendingTicks = 0
        return [target == 0 ? .mute : .setVolume(target)]
    }
}

enum Source: String {
    case notification, trackEnd, afterRestore, poll, startup, retry
}

// The shell around Controller: talks to Spotify, runs the timers, and carries
// out what the controller decides. It makes no decisions of its own.
final class Suppressor {
    private let spotify = Spotify()
    private var core: Controller
    private var lastKnownPlaying = true
    private var permissionWarned = false
    private var pollTick = 0
    private var trackEndTimer: Timer?    // fires shortly before the predicted end
    private var trackEndWatch: Timer?    // fast checks around the end
    private var predictedEnd: Date?
    private var restoredAt: Date?

    init() {
        let persisted = loadPersisted()?.savedVolume
        core = Controller(persisted: persisted)
        if let persisted = persisted {
            log("Found saved volume \(persisted) from a previous run. Will restore when the interruption ends.")
        }
    }

    func start() {
        DistributedNotificationCenter.default().addObserver(
            forName: playbackNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.handleNotification(note.userInfo ?? [:])
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard Self.isSpotify(note) else { return }
            log("Spotify launched. Now watching.")
            self?.poll(force: true)
        }
        workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self = self, Self.isSpotify(note) else { return }
            self.core.spotifyQuit()
            self.permissionWarned = false
            if self.core.owed != nil {
                // Spotify remembers volume 0 across launches; keep the saved
                // volume so it's restored once music plays again.
                log("Spotify closed during an interruption. Will restore volume when it's back.")
            } else {
                log("Spotify closed.")
            }
        }

        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in self?.poll() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)

        log("shall-not-pass is watching. (event-driven, backup poll: \(Int(pollInterval))s)")
        if spotify.isRunning {
            log("Spotify detected. Now watching.")
            poll(force: true, source: .startup)
        }
    }

    private static func isSpotify(_ note: Notification) -> Bool {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == spotifyBundleID
    }

    // MARK: Inputs

    private func playing(_ trackID: String, _ isPlaying: Bool) -> Playing {
        if trackID.isEmpty { return .unknown }
        return isInterruption(trackID) ? .interruption : .music(playing: isPlaying)
    }

    // What's playing first, then the volume: a reading is judged against what's playing.
    private func update(_ now: Playing, volume: Int?, source: Source) {
        carryOut(core.observe(now), source: source)
        if let volume = volume {
            carryOut(core.observe(volume: volume), source: source)
        }
    }

    private func handleNotification(_ info: [AnyHashable: Any]) {
        let trackID = info["Track ID"] as? String ?? ""
        let state = info["Player State"] as? String ?? ""
        if debug {
            let position = info["Playback Position"] as? Double ?? -1
            let duration = info["Duration"] as? Double ?? -1
            log("debug: notification \(state) \(trackID) position=\(position)s duration=\(Int(duration))ms")
        }
        lastKnownPlaying = state == "Playing"
        update(playing(trackID, lastKnownPlaying), volume: nil, source: .notification)

        var remaining: TimeInterval?
        if let durationMs = info["Duration"] as? Double, durationMs > 0 {
            remaining = durationMs / 1000 - (info["Playback Position"] as? Double ?? 0)
        }
        planTrackEnd(trackID: trackID, isPlaying: lastKnownPlaying, remaining: remaining)
    }

    private func poll(force: Bool = false, source: Source = .poll) {
        guard spotify.isRunning else { return }
        pollTick += 1
        carryOut(core.tick(), source: .retry)
        // Nothing changes while paused, and resuming sends a notification;
        // still check occasionally in case that notification is missed.
        if !force && !lastKnownPlaying && pollTick % pausedPollEvery != 0 { return }

        switch spotify.snapshot() {
        case .success(let snap):
            permissionWarned = false
            lastKnownPlaying = snap.isPlaying
            update(playing(snap.trackID, snap.isPlaying), volume: snap.volume, source: source)
            planTrackEnd(trackID: snap.trackID, isPlaying: snap.isPlaying, remaining: snap.remaining)
        case .failure(let error):
            handle(error)
        }
    }

    // MARK: Track-end watch

    // Re-planned on every poll and notification, so seeks, skips and pauses
    // correct the prediction within 2 seconds.
    private func planTrackEnd(trackID: String, isPlaying: Bool, remaining: TimeInterval?) {
        trackEndTimer?.invalidate()
        trackEndTimer = nil
        // Only needed while music plays: interruption -> interruption needs
        // nothing, and interruption -> music is announced by a notification.
        guard isPlaying, core.phase == .music, !trackID.isEmpty, !isInterruption(trackID),
              let remaining = remaining, remaining > 0 else { return }
        if trackEndWatch != nil { return }

        predictedEnd = Date().addingTimeInterval(remaining)
        let timer = Timer(timeInterval: max(0, remaining - trackEndLead), repeats: false) { [weak self] _ in
            self?.watchTrackEnd(from: trackID)
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        trackEndTimer = timer
    }

    private func watchTrackEnd(from trackID: String) {
        trackEndTimer = nil
        let giveUp = (predictedEnd ?? Date()).addingTimeInterval(trackEndGrace)
        if debug { log("debug: watching for the end of \(trackID)") }

        let watch = Timer(timeInterval: trackEndInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            switch self.spotify.trackID() {
            case .success(let current) where current != trackID && !current.isEmpty:
                self.stopTrackEndWatch()
                if debug, let end = self.predictedEnd {
                    log("debug: track changed \(Int(Date().timeIntervalSince(end) * 1000))ms after predicted end -> \(current)")
                }
                // The new track is playing (it just advanced); anything else
                // is re-checked by the next poll.
                self.update(self.playing(current, true), volume: nil, source: .trackEnd)
            case .failure(let error):
                self.stopTrackEndWatch()
                self.handle(error)
            default:
                if Date() > giveUp {
                    // Repeat-one, a pause, or a bad prediction; the poll takes over.
                    if debug { log("debug: no track change by predicted end + \(trackEndGrace)s") }
                    self.stopTrackEndWatch()
                }
            }
        }
        watch.tolerance = 0.005
        RunLoop.main.add(watch, forMode: .common)
        trackEndWatch = watch
    }

    // Spotify can report a song between two interruptions and then start the
    // second one without a notification. Checking fast for a few seconds after
    // unmuting catches that within ~100ms instead of at the next 2s poll.
    private func watchAfterRestore() {
        stopTrackEndWatch()
        let until = Date().addingTimeInterval(afterRestoreWatch)
        let watch = Timer(timeInterval: trackEndInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            switch self.spotify.trackID() {
            case .success(let current) where isInterruption(current):
                self.stopTrackEndWatch()
                self.update(.interruption, volume: nil, source: .afterRestore)
            case .failure(let error):
                self.stopTrackEndWatch()
                self.handle(error)
            default:
                if Date() > until { self.stopTrackEndWatch() }
            }
        }
        watch.tolerance = 0.005
        RunLoop.main.add(watch, forMode: .common)
        trackEndWatch = watch
    }

    private func stopTrackEndWatch() {
        trackEndWatch?.invalidate()
        trackEndWatch = nil
    }

    // MARK: Outputs

    private func carryOut(_ actions: [Action], source: Source) {
        for action in actions {
            switch action {
            case .log(let message):
                log(message)
            case .persist(let volume):
                savePersisted(PersistedState(savedVolume: volume))
            case .clearPersisted:
                clearPersisted()
            case .mute:
                stopTrackEndWatch()
                switch spotify.muteReturningVolume() {
                case .success(let previous):
                    carryOut(core.muted(previous: previous), source: source)
                    logMute(source)
                case .failure(let error):
                    handle(error)   // still counted as sent; the poll sends it again
                }
            case .setVolume(let volume):
                if case .failure(let error) = spotify.setVolume(volume) {
                    handle(error)
                    continue
                }
                logRestore(volume, source)
                restoredAt = Date()
                watchAfterRestore()
                // Spotify may already report it; if not, a later reading will.
                if case .success(let now) = spotify.volume() {
                    carryOut(core.observe(volume: now), source: source)
                }
            }
        }
    }

    private func logMute(_ source: Source) {
        let saved = core.owed ?? defaultVolume
        switch source {
        case .trackEnd:
            if let end = predictedEnd {
                let ms = max(0, Int(Date().timeIntervalSince(end) * 1000))
                log("Interruption detected at track end. Muted within \(ms)ms. (saved volume: \(saved))")
            } else {
                log("Interruption detected at track end. Muted. (saved volume: \(saved))")
            }
        case .afterRestore:
            let ms = Int(Date().timeIntervalSince(restoredAt ?? Date()) * 1000)
            log("Interruption detected \(ms)ms after music resumed. Muted. (saved volume: \(saved))")
        case .poll:
            log("Interruption detected by the 2s check (not at a track end). Muted. (saved volume: \(saved))")
        case .retry:
            log("Spotify didn't apply the mute. Muted again.")
        case .notification, .startup:
            log("Interruption detected. Muted. (saved volume: \(saved))")
        }
    }

    private func logRestore(_ volume: Int, _ source: Source) {
        switch source {
        case .poll:
            log("Interruption ended (detected by backup poll; notification was missed). Volume restored to \(volume).")
        case .retry:
            log("Spotify didn't apply the restore. Restored to \(volume) again.")
        default:
            log("Interruption ended. Volume restored to \(volume).")
        }
    }

    private func handle(_ error: ScriptError) {
        switch error {
        case .notRunning:
            break
        case .notAuthorized:
            if !permissionWarned {
                log("ERROR: Automation permission not granted. shall-not-pass cannot control Spotify.")
                log("Fix: System Settings -> Privacy & Security -> Automation")
                log("     Enable shall-not-pass to control Spotify, then restart the daemon.")
                permissionWarned = true
            }
        case .other(let message):
            log("AppleScript error: \(message)")
        }
    }

    func shutdown() {
        log("Shutting down. Restoring volume...")
        stopTrackEndWatch()
        if let owed = core.owed {
            // If this fails (or Spotify isn't running), the saved volume stays
            // on disk and the next start restores it.
            var restored = false
            for attempt in 1...3 where !restored {
                if attempt > 1 { usleep(300_000) }
                if case .success = spotify.setVolume(owed),
                   case .success(let now) = spotify.volume(), same(now, owed) {
                    restored = true
                }
            }
            if restored {
                clearPersisted()
                log("Volume restored to \(owed).")
            } else {
                log("Could not confirm the volume before exiting. It will be restored to \(owed) on next start.")
            }
        }
        log("Goodbye.")
        exit(0)
    }
}

// MARK: - Self-test

// Replays exact sequences of events through Controller. Run with --self-test.
func runSelfTests() -> Bool {
    var failures = 0
    var current = ""
    func check(_ ok: Bool, _ what: String, line: Int = #line) {
        if !ok {
            failures += 1
            print("FAIL [\(current)] line \(line): \(what)")
        }
    }
    func test(_ name: String, _ body: () -> Void) {
        current = name
        let before = failures
        body()
        print("\(failures == before ? "ok  " : "FAIL") \(name)")
    }
    // Music playing at 72, then an interruption muted and the mute applied.
    func mutedAt72() -> Controller {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        _ = c.observe(.interruption)
        _ = c.muted(previous: 72)
        _ = c.observe(volume: 0)
        return c
    }

    test("mutes an interruption and restores the volume after") {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        check(c.observe(.interruption) == [.persist(72), .mute], "mute on interruption")
        check(c.muted(previous: 72) == [], "nothing more to do")
        check(c.observe(volume: 0) == [], "the mute is the daemon's own")
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restore when music plays")
        check(c.observe(volume: 71) == [.clearPersisted], "restore applied (Spotify rounds to 71)")
        check(c.owed == nil && c.userVolume == 72 && c.phase == .music, "back to normal at 72")
    }

    // 2026-12-19: interruption A ends, the restore is sent but Spotify still
    // reports 0, interruption B starts, and only then does Spotify apply the
    // restore. The old daemon read that as you turning it up and let B play.
    test("a restore applied late, during the next interruption, isn't mistaken for you") {
        var c = mutedAt72()
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restore sent")
        check(c.observe(volume: 0) == [], "Spotify hasn't applied it yet")
        check(c.observe(.interruption) == [.persist(72), .mute], "B is muted at once, even with the restore in flight")
        check(c.muted(previous: 0) == [], "no 'stale mute' warning")
        check(c.observe(volume: 71) == [], "the late restore is the daemon's own")
        check(c.phase == .interruption, "still muting B, not hands-off")
        check(c.observe(volume: 0) == [], "the mute lands")
        check(c.owed == 72, "still owes your 72")
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restored after B")
    }

    test("the same race, when the late restore lands before the mute is sent") {
        var c = mutedAt72()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 0)
        _ = c.observe(.interruption)
        check(c.muted(previous: 71) == [], "the volume just before muting was the daemon's restore")
        check(c.sent == [0], "only the mute is still on its way")
        check(c.observe(volume: 0) == [] && c.phase == .interruption, "B stays muted")
    }

    test("a reading from just before the mute applied isn't mistaken for you") {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        _ = c.observe(.interruption)
        _ = c.muted(previous: 72)
        check(c.observe(volume: 71) == [], "71 is still your 72, unchanged")
        check(c.phase == .interruption, "still muting")
    }

    test("turning it up yourself during an interruption is respected until it ends") {
        var c = mutedAt72()
        let a = c.observe(volume: 40)
        check(a.first == .clearPersisted && c.phase == .handsOff, "hands off")
        check(c.observe(volume: 45) == [], "and stays hands off")
        check(c.observe(.interruption) == [], "even into the next interruption")
        check(c.observe(.music(playing: true)) == [.log("Interruption ended.")], "no restore over your choice")
        check(c.userVolume == 45 && c.owed == nil, "your 45 stands")
    }

    test("a volume you set during music is the one restored") {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        _ = c.observe(volume: 50)
        check(c.observe(.interruption) == [.persist(50), .mute], "saves 50")
    }

    test("a volume you changed between readings is picked up when muting") {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        _ = c.observe(.interruption)
        check(c.muted(previous: 60) == [.persist(60)], "saves 60, the volume just before the mute")
        _ = c.observe(volume: 0)
        check(c.observe(.music(playing: true)) == [.setVolume(60)], "restores 60")
    }

    test("a volume you set before the restore lands wins") {
        var c = mutedAt72()
        _ = c.observe(.music(playing: true))
        check(c.observe(volume: 30) == [.clearPersisted], "your 30 replaces the restore")
        check(c.owed == nil && c.userVolume == 30, "nothing owed")
        check(c.observe(.music(playing: true)) == [], "no further changes")
    }

    test("a change Spotify never applies is sent again by the poll") {
        var c = Controller()
        _ = c.observe(.music(playing: true))
        _ = c.observe(volume: 72)
        _ = c.observe(.interruption)
        _ = c.muted(previous: 72)
        _ = c.observe(volume: 72)
        check(c.tick() == [], "give it one more poll")
        check(c.tick() == [.mute], "then mute again")
    }

    test("paused on a song after an interruption: no restore until it plays") {
        var c = mutedAt72()
        check(c.observe(.music(playing: false)) == [], "still quiet while paused")
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restored when it plays")
    }

    test("a volume saved by a previous run is restored when music plays") {
        var c = Controller(persisted: 72)
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restore")
        check(c.observe(volume: 72) == [.clearPersisted], "done")
    }

    test("a volume saved by a previous run, mid-interruption, keeps it muted") {
        var c = Controller(persisted: 72)
        check(c.observe(.interruption) == [.mute], "mute")
        check(c.muted(previous: 0).count == 1, "notes the volume was already 0")
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restore after")
    }

    test("Spotify quits mid-interruption and comes back") {
        var c = mutedAt72()
        c.spotifyQuit()
        check(c.observe(.music(playing: true)) == [.setVolume(72)], "restore on return")
        check(c.observe(volume: 72) == [.clearPersisted], "done")
    }

    test("nothing is done on an unknown track") {
        var c = mutedAt72()
        check(c.observe(.unknown) == [], "no change")
        check(c.phase == .interruption, "still muted")
    }

    print(failures == 0 ? "All tests passed." : "\(failures) check(s) failed.")
    return failures == 0
}

// MARK: - Main

if CommandLine.arguments.dropFirst().first == "--self-test" {
    exit(runSelfTests() ? 0 : 1)
}

// Keep macOS from coalescing or throttling the poll timer (App Nap).
let activity = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiatedAllowingIdleSystemSleep],
    reason: "Watching Spotify for interruptions"
)

let suppressor = Suppressor()

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler { suppressor.shutdown() }
    source.resume()
    signalSources.append(source)
}

suppressor.start()
RunLoop.main.run()
__END_SWIFT__
