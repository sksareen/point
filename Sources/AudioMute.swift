// Silences the Mac's output while you talk, so the mic doesn't hear your music or video.
// Only ever undoes a mute Point made itself: if you were already muted, you stay muted.

import CoreAudio
import Foundation

enum AudioMute {
    static let settingKey = "muteWhileTalking"
    /// UID of the device Point muted. Persisted, so a crash mid-recording is undone at next launch.
    private static let mutedKey = "mutedOutputDevice"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: settingKey) }
    }

    static func mute() {
        // A mute left over from a device that has since gone (AirPods taken out mid-sentence):
        // undo it if the device is back, and either way stop it blocking every later mute.
        if UserDefaults.standard.string(forKey: mutedKey) != nil {
            restore()
            UserDefaults.standard.removeObject(forKey: mutedKey)
        }
        guard enabled,
              let device = defaultOutput(), let uid = uid(of: device),
              isMuted(device) == false else { return }  // nil: this output has no mute switch
        if setMuted(device, true) { UserDefaults.standard.set(uid, forKey: mutedKey) }
    }

    static func restore() {
        guard let uid = UserDefaults.standard.string(forKey: mutedKey) else { return }
        // Look the device up by UID: the default may have changed while you were talking.
        // If it was unplugged, keep the note and try again next time.
        guard let device = device(uid: uid), setMuted(device, false) else { return }
        UserDefaults.standard.removeObject(forKey: mutedKey)
    }

    // ─── CoreAudio ───────────────────────────────────────────────────────────

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutput() -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    private static func uid(of device: AudioDeviceID) -> String? {
        var addr = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func device(uid wanted: String) -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { uid(of: $0) == wanted }
    }

    private static func isMuted(_ device: AudioDeviceID) -> Bool? {
        var addr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    private static func setMuted(_ device: AudioDeviceID, _ muted: Bool) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &addr, 0, nil,
                                          UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
