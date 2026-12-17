import Foundation
import Metal
import VideoToolbox
import CoreMedia

/// Informazioni su un dispositivo Metal visto dal sistema.
struct MetalDeviceInfo: Codable, Hashable, Sendable {
    let name: String
    let isLowPower: Bool
    let isHeadless: Bool
    let isRemovable: Bool
    let recommendedWorkingSetMB: Int
    let supportsMac2: Bool
}

/// Capacità di accelerazione video hardware (VideoToolbox).
struct VideoAccelerationInfo: Codable, Hashable, Sendable {
    let h264Decode: Bool
    let hevcDecode: Bool
    let h264HardwareEncoders: [String]
    let hevcHardwareEncoders: [String]

    var h264Encode: Bool { !h264HardwareEncoders.isEmpty }
    var hevcEncode: Bool { !hevcHardwareEncoders.isEmpty }
}

/// Interroga direttamente le API di sistema (non comandi esterni) per Metal e VideoToolbox.
enum GraphicsProbe {

    static func metalDevices() -> (defaultDevice: String?, all: [MetalDeviceInfo]) {
        let defaultName = MTLCreateSystemDefaultDevice()?.name
        let devices = MTLCopyAllDevices().map { d in
            MetalDeviceInfo(
                name: d.name,
                isLowPower: d.isLowPower,
                isHeadless: d.isHeadless,
                isRemovable: d.isRemovable,
                recommendedWorkingSetMB: Int(d.recommendedMaxWorkingSetSize / 1_048_576),
                supportsMac2: d.supportsFamily(.mac2)
            )
        }
        return (defaultName, devices)
    }

    static func videoAcceleration() -> VideoAccelerationInfo {
        let h264Dec = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
        let hevcDec = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)

        var h264Enc: [String] = []
        var hevcEnc: [String] = []
        var listRef: CFArray?
        if VTCopyVideoEncoderList(nil, &listRef) == noErr,
           let list = listRef as? [[String: Any]] {
            for encoder in list {
                let codec = (encoder[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value
                let isHW = (encoder[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool) ?? false
                let name = (encoder[kVTVideoEncoderList_DisplayName as String] as? String)
                    ?? (encoder[kVTVideoEncoderList_EncoderID as String] as? String) ?? "encoder"
                guard isHW, let codec else { continue }
                if codec == kCMVideoCodecType_H264 { h264Enc.append(name) }
                if codec == kCMVideoCodecType_HEVC { hevcEnc.append(name) }
            }
        }
        return VideoAccelerationInfo(h264Decode: h264Dec, hevcDecode: hevcDec,
                                     h264HardwareEncoders: h264Enc, hevcHardwareEncoders: hevcEnc)
    }
}
