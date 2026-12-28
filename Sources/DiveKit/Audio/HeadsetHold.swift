import CoreAudio
import Foundation

/// Keeps a Bluetooth headset in its headset mode while Hover listens, by holding its microphone open. A headset plays music until something
/// listens to it, then takes about a second to change mode. An engine built before that is stopped by macOS as the mode changes, and the
/// headset is back to music by the time the next one is built: so it went on until Hover gave up. (With the Sound settings open, whose level
/// meter holds the microphone, it worked.) What this hears is thrown away. Used on one queue.
final class HeadsetHold {
    /// A Bluetooth microphone. macOS names the two sides of a headset "A4-C1-39-…:input" and "A4-C1-39-…:output".
    struct Microphone: Equatable {
        let id: AudioObjectID
        let uid: String

        /// Whether a sound output is on the same headset.
        func shares(_ output: String) -> Bool {
            guard let mine = uid.lastIndex(of: ":"), let other = output.lastIndex(of: ":") else { return false }
            return uid[..<mine] == output[..<other]
        }
    }

    /// The Mac's sound devices. The self-tests bring their own.
    struct Devices {
        /// The Mac's microphone when it is a Bluetooth one.
        var microphone: () -> Microphone?
        /// Whether the headset of this microphone still plays in its music mode.
        var playsMusic: (Microphone) -> Bool
        /// Opens the microphone and gives what closes it. Nil: it could not.
        var open: (Microphone) -> (() -> Void)?
        var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    }

    /// How long a headset may take to change its mode. After that Hover opens the microphone all the same.
    static let patience: TimeInterval = 2.5
    private static let step: TimeInterval = 0.05

    private let devices: Devices
    private var held: (microphone: Microphone, close: () -> Void)?

    init(_ devices: Devices = .mac) { self.devices = devices }
    deinit { letGo() }

    /// Before an engine is built: the Mac's microphone is held if it is a headset's, and its mode has changed. Any other is let go.
    func hold() {
        let microphone = devices.microphone()
        if held?.microphone != microphone { letGo() }
        guard let microphone else { return }
        if held == nil, let close = devices.open(microphone) { held = (microphone, close) }
        guard held != nil else { return }
        var left = Self.patience
        while left > 0, devices.playsMusic(microphone) {
            devices.sleep(Self.step)
            left -= Self.step
        }
    }

    /// The headset may play music again.
    func letGo() {
        held?.close()
        held = nil
    }
}

extension HeadsetHold.Devices {
    static let mac = Self(
        microphone: {
            guard let id = device(kAudioHardwarePropertyDefaultInputDevice), let uid = uid(id) else { return nil }
            let transport = number(id, kAudioDevicePropertyTransportType, UInt32(0))
            guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { return nil }
            return .init(id: id, uid: uid)
        },
        playsMusic: { microphone in
            // In headset mode both sides run at the microphone's rate.
            guard let output = device(kAudioHardwarePropertyDefaultOutputDevice), let uid = uid(output), microphone.shares(uid) else { return false }
            return number(output, kAudioDevicePropertyNominalSampleRate, 0.0) != number(microphone.id, kAudioDevicePropertyNominalSampleRate, 0.0)
        },
        open: { microphone in
            var reader: AudioDeviceIOProcID?
            guard AudioDeviceCreateIOProcIDWithBlock(&reader, microphone.id, nil, { _, _, _, _, _ in }) == noErr, let reader else { return nil }
            guard AudioDeviceStart(microphone.id, reader) == noErr else {
                AudioDeviceDestroyIOProcID(microphone.id, reader)
                return nil
            }
            return {
                AudioDeviceStop(microphone.id, reader)
                AudioDeviceDestroyIOProcID(microphone.id, reader)
            }
        })

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func number<T: Numeric>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ none: T) -> T {
        var address = address(selector), value = none, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : none
    }

    private static func device(_ selector: AudioObjectPropertySelector) -> AudioObjectID? {
        let id = number(AudioObjectID(kAudioObjectSystemObject), selector, AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : id
    }

    private static func uid(_ id: AudioObjectID) -> String? {
        var address = address(kAudioDevicePropertyDeviceUID), uid: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }
}
