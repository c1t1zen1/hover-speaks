import Foundation
@testable import DiveKit

/// A Mac whose headset goes on playing music for a while after its microphone was opened.
private final class Headset {
    var microphone: HeadsetHold.Microphone? = .init(id: 1, uid: "A4-C1:input")
    var opens = true
    /// What was opened and closed, in order.
    var log: [String] = []
    var musicFor: TimeInterval = 0.8
    var waited: TimeInterval = 0

    var devices: HeadsetHold.Devices {
        .init(
            microphone: { self.microphone },
            playsMusic: { _ in self.waited < self.musicFor },
            open: { microphone in
                guard self.opens else { return nil }
                self.log.append("open \(microphone.id)")
                return { self.log.append("close \(microphone.id)") }
            },
            sleep: { self.waited += $0 })
    }
}

// A Bluetooth headset is in its headset mode before Hover's engine is built, and stays in it while Hover listens.
func headsetHoldChecks() {
    do {
        let mac = Headset(), hold = HeadsetHold(mac.devices)
        hold.hold()
        check(mac.log == ["open 1"] && abs(mac.waited - 0.8) < 0.1, "the engine waits until the headset has changed its mode: \(mac.waited) s")
        hold.hold()
        check(mac.log == ["open 1"], "the microphone opened again: the headset does not go back to music in between")
        hold.letGo()
        hold.letGo()
        check(mac.log == ["open 1", "close 1"], "Hover stops listening: the headset plays music again")
        hold.hold()
        check(mac.log.last == "open 1" && mac.log.count == 3, "and is held the next time")
    }
    do {
        let mac = Headset(), hold = HeadsetHold(mac.devices)
        mac.musicFor = 60
        hold.hold()
        check(mac.waited <= HeadsetHold.patience + 0.1, "a headset that never changes does not keep Hover waiting: \(mac.waited) s")
    }
    do {
        let mac = Headset(), hold = HeadsetHold(mac.devices)
        hold.hold()
        mac.microphone = .init(id: 2, uid: "B5-D2:input")
        hold.hold()
        check(mac.log == ["open 1", "close 1", "open 2"], "another headset: the first is let go")
        mac.microphone = nil
        hold.hold()
        check(mac.log.last == "close 2" && mac.log.count == 4, "the Mac's own microphone: no headset is held")
    }
    do {
        let mac = Headset(), hold = HeadsetHold(mac.devices)
        mac.microphone = nil
        hold.hold()
        check(mac.log.isEmpty && mac.waited == 0, "without a headset nothing is opened, and nothing waits")
        mac.microphone = .init(id: 1, uid: "A4-C1:input")
        mac.opens = false
        hold.hold()
        check(mac.log.isEmpty && mac.waited == 0, "a headset that cannot be held: Hover tries its microphone at once")
    }
    do {
        let mac = Headset()
        var hold: HeadsetHold? = HeadsetHold(mac.devices)
        hold?.hold()
        hold = nil
        check(mac.log == ["open 1", "close 1"], "nothing holds a headset after Hover's microphone is gone")
    }
    let mine = HeadsetHold.Microphone(id: 1, uid: "A4-C1-39:input")
    check(
        mine.shares("A4-C1-39:output") && !mine.shares("B5-D2-40:output") && !mine.shares("BuiltInSpeakerDevice"),
        "the two sides of a headset are told from other devices")
}
