import Foundation

/// API native interrogate direttamente (senza comandi esterni).
/// Il protocollo permette di simulare sensori SMC, Metal e VideoToolbox
/// nei test su altre configurazioni hardware e nella modalità demo.
protocol NativeProbes: Sendable {
    func smcSnapshot() -> SMCSnapshot
    func metalDevices() -> (defaultDevice: String?, all: [MetalDeviceInfo])
    func videoAcceleration() -> VideoAccelerationInfo
}

/// Implementazione reale: legge il sistema in esecuzione.
struct SystemNativeProbes: NativeProbes {
    func smcSnapshot() -> SMCSnapshot { SMCSnapshot.capture() }
    func metalDevices() -> (defaultDevice: String?, all: [MetalDeviceInfo]) { GraphicsProbe.metalDevices() }
    func videoAcceleration() -> VideoAccelerationInfo { GraphicsProbe.videoAcceleration() }
}

/// Valori fissi, usati dagli scenari simulati.
struct FixedNativeProbes: NativeProbes {
    var smc = SMCSnapshot(available: false)
    var defaultMetalDevice: String? = nil
    var metal: [MetalDeviceInfo] = []
    var video = VideoAccelerationInfo(h264Decode: false, hevcDecode: false,
                                      h264HardwareEncoders: [], hevcHardwareEncoders: [])

    func smcSnapshot() -> SMCSnapshot { smc }
    func metalDevices() -> (defaultDevice: String?, all: [MetalDeviceInfo]) { (defaultMetalDevice, metal) }
    func videoAcceleration() -> VideoAccelerationInfo { video }
}
