import CoreAudio

enum SystemVolume {
    static func outputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        )
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func property(for device: AudioDeviceID) -> AudioObjectPropertyAddress? {
        // 'vmvc' is the historical CoreAudio virtual main volume selector.
        // Some outputs instead expose a writeable main-channel scalar directly.
        let selectors = [AudioObjectPropertySelector(0x766D7663), kAudioDevicePropertyVolumeScalar]
        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var settable = DarwinBoolean(false)
            if AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue {
                return address
            }
        }
        return nil
    }

    static func read() -> Double? {
        guard let device = outputDevice(), var address = property(for: device) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, value.isFinite else {
            return nil
        }
        return Double(value)
    }

    static func write(_ value: Double) -> Bool {
        guard let device = outputDevice(), var address = property(for: device), value.isFinite else { return false }
        var scalar = Float32(min(1, max(0, value)))
        return AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: scalar)), &scalar
        ) == noErr
    }
}
