import AVFoundation
import CoreAudio
import Foundation

/// One selectable audio input, as shown in the picker.
struct AudioInputDevice: Identifiable, Hashable {
    /// `AVCaptureDevice.uniqueID`, which for audio devices is the same string
    /// CoreAudio reports as `kAudioDevicePropertyDeviceUID`.
    let uid: String
    let name: String

    var id: String { uid }
}

/// The list of microphones the user can record from, and the machinery for
/// turning a remembered choice back into a live device.
///
/// Selections are stored by UID rather than by name or index: names collide
/// ("MacBook Pro Microphone" on two machines syncing defaults) and indices shift
/// whenever anything is plugged in, so both would silently point at the wrong
/// microphone — which is the exact class of bug this file exists to prevent.
@MainActor
final class AudioDevices: ObservableObject {

    /// Shared instance; the settings UI and the recorder must agree on what is
    /// currently plugged in.
    static let shared = AudioDevices()

    /// Stored in settings to mean "whatever macOS currently calls the default".
    /// This stays the out-of-the-box behaviour — picking a device is opt-in.
    nonisolated static let systemDefaultUID = ""

    @Published private(set) var devices: [AudioInputDevice] = []

    private var observers: [NSObjectProtocol] = []

    init() {
        refresh()

        // Devices come and go mid-session — AirPods connect, a headset is
        // unplugged, a conferencing app installs a virtual device. A stale list
        // would let the user pick something that no longer exists.
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            )
        }
    }

    deinit {
        let center = NotificationCenter.default
        for observer in observers {
            center.removeObserver(observer)
        }
    }

    /// Re-reads the list of connected audio inputs.
    func refresh() {
        devices = Self.discover().map {
            AudioInputDevice(uid: $0.uniqueID, name: $0.localizedName)
        }
    }

    /// Every connected audio input, including virtual devices (Teams, BlackHole,
    /// and friends) — those are legitimate things to record from, and hiding
    /// them would just push the user back to guessing.
    ///
    /// `nonisolated` because `AudioRecorder` has to resolve a device from
    /// AVFoundation's own delegate queue; this only queries AVFoundation and
    /// touches no instance state.
    /// `.microphone` alone is enough on macOS 14+: verified against this machine
    /// it returns built-in, USB and virtual inputs alike. Adding `.external`
    /// would only pull in the Continuity Camera deprecation warning.
    nonisolated static func discover() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone],
            mediaType: .audio,
            position: .unspecified
        ).devices
    }

    /// The result of turning a stored UID into something we can record from.
    struct Resolution {
        let device: AVCaptureDevice
        /// True when the user's chosen device was unavailable and we fell back
        /// to the system default. The caller is expected to *show* this rather
        /// than quietly record from the wrong microphone.
        let didFallBack: Bool
    }

    /// Resolves a stored UID to a live device, falling back to the system
    /// default. Returns `nil` only when the machine has no audio input at all.
    nonisolated static func resolve(uid: String) -> Resolution? {
        if uid != systemDefaultUID,
           let match = discover().first(where: { $0.uniqueID == uid }) {
            return Resolution(device: match, didFallBack: false)
        }
        guard let fallback = AVCaptureDevice.default(for: .audio) else { return nil }
        // Asking for the default and getting it is not a fallback.
        return Resolution(device: fallback, didFallBack: uid != systemDefaultUID)
    }

    /// A human name for a stored UID, for menus and status rows.
    func displayName(for uid: String) -> String {
        if uid == Self.systemDefaultUID {
            let name = AVCaptureDevice.default(for: .audio)?.localizedName
            return name.map { "System Default (\($0))" } ?? "System Default"
        }
        return devices.first(where: { $0.uid == uid })?.name ?? "Unavailable device"
    }
}

// MARK: - Hog mode

/// CoreAudio-level checks that `AVFoundation` does not surface.
enum AudioDeviceInspector {

    /// Returns the pid that has taken exclusive ("hog mode") ownership of the
    /// device, or `nil` when nobody has.
    ///
    /// This is the check that would have caught the 2026-08-02 data loss at
    /// second zero. When another process hogs the input, CoreAudio still starts
    /// our capture successfully and then feeds it nothing but zeros — there is
    /// no error to catch on the AVFoundation side, so we have to ask the HAL
    /// directly before we start believing the recording is real.
    static func hogModeOwner(deviceUID: String) -> pid_t? {
        guard let deviceID = audioDeviceID(forUID: deviceUID) else { return nil }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var owner: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &owner)

        // -1 is CoreAudio's "not hogged". Our own pid means we took it, which is
        // fine. Anything else is somebody else holding the microphone.
        guard status == noErr, owner != -1, owner != getpid() else { return nil }
        return owner
    }

    /// Best-effort process name for a pid, so the warning can name the culprit.
    static func processName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(cString: buffer)
        return path.isEmpty ? nil : (path as NSString).lastPathComponent
    }

    /// Finds the CoreAudio device id whose UID matches `uid`.
    private static func audioDeviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize
        ) == noErr else { return nil }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return nil }

        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids
        ) == noErr else { return nil }

        for id in ids where deviceUID(id) == uid {
            return id
        }
        return nil
    }

    /// Reads `kAudioDevicePropertyDeviceUID` for one device.
    private static func deviceUID(_ id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        // `Unmanaged` rather than a plain `CFString`: CoreAudio writes a +1
        // retained reference straight into this memory, which bypasses ARC.
        // Binding it to a managed `CFString` would over-release the placeholder
        // and leak the value CoreAudio handed back.
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &uid) == noErr,
              let uid else {
            return nil
        }
        return uid.takeRetainedValue() as String
    }
}
