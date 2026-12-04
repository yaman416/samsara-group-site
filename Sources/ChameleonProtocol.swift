import Foundation

/// Bluetooth protocol of the XbotGo Chameleon gimbal.
/// Based on the public protocol notes of the open-source CamLeon project (MIT licence):
/// https://github.com/christianduerselen/CamLeon/blob/main/docs/ble-protocol.md
///
/// Frame: AA 55 | len (u16 LE, payload + 1) | opcode | payload | CRC16 (LE)
/// CRC-16, polynomial 0x1021, start value 0x0000, over every byte before the CRC.
enum Chameleon {
    static let serviceUUID = "AE30"
    static let writeUUID = "AE01"
    static let notifyUUID = "AE02"

    enum Axis: UInt8 {
        case yaw = 0
        case pitch = 1
    }

    struct Frame {
        let opcode: UInt8
        let payload: [UInt8]
        let crcOK: Bool
    }

    struct Sport: Identifiable, Hashable {
        let name: String
        let adultMode: UInt8
        let youthMode: UInt8
        var id: String { name }
    }

    /// Tracking modes the gimbal accepts (first id: 14 and older, second: under 14).
    static let sports: [Sport] = [
        Sport(name: "Soccer 11 v 11", adultMode: 11, youthMode: 12),
        Sport(name: "Soccer 7 v 7", adultMode: 3, youthMode: 4),
        Sport(name: "Soccer 5 v 5 / futsal", adultMode: 1, youthMode: 2),
        Sport(name: "Basketball full court (raised camera)", adultMode: 36, youthMode: 37),
        Sport(name: "Basketball full court (low camera)", adultMode: 5, youthMode: 6),
        Sport(name: "Basketball half court (raised camera)", adultMode: 38, youthMode: 39),
        Sport(name: "Basketball half court (low camera)", adultMode: 7, youthMode: 8),
        Sport(name: "Handball full field", adultMode: 25, youthMode: 26),
        Sport(name: "Handball half field", adultMode: 27, youthMode: 28),
        Sport(name: "Ice hockey", adultMode: 17, youthMode: 18),
        Sport(name: "Lacrosse", adultMode: 15, youthMode: 16),
        Sport(name: "American football", adultMode: 13, youthMode: 14),
        Sport(name: "Volleyball", adultMode: 40, youthMode: 40)
    ]

    static func crc16(_ bytes: [UInt8], initial: UInt16 = 0) -> UInt16 {
        var crc = initial
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc = crc << 1
                }
            }
        }
        return crc
    }

    static func frame(_ opcode: UInt8, _ payload: [UInt8] = []) -> Data {
        let length = payload.count + 1
        var bytes: [UInt8] = [0xAA, 0x55, UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), opcode]
        bytes.append(contentsOf: payload)
        let crc = crc16(bytes)
        bytes.append(UInt8(crc & 0xFF))
        bytes.append(UInt8(crc >> 8))
        return Data(bytes)
    }

    private static func u16(_ value: Int) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    /// Move at a signed percentage, -100...100. Yaw: positive turns right. Pitch: positive tilts up.
    /// One frame moves for about a second, so repeat it while moving and send a stop when done.
    static func move(_ axis: Axis, percent: Int) -> Data {
        let p = max(-100, min(100, percent))
        if p == 0 { return stop(axis) }
        let speed = 100 + 900 * (abs(p) - 1) / 99
        let forward: Bool
        switch axis {
        case .yaw: forward = p > 0      // 'f' turns the camera right
        case .pitch: forward = p < 0    // 'b' tilts the camera up
        }
        let direction: UInt8 = forward ? 0x66 : 0x62
        return frame(0x41, [axis.rawValue, direction] + u16(speed) + u16(250))
    }

    static func stop(_ axis: Axis) -> Data {
        frame(0x41, [axis.rawValue, 0x73, 0, 0, 0, 0])
    }

    static func angleReporting(_ on: Bool) -> Data { frame(0x7A, [on ? 1 : 0]) }
    static func chooseMode(_ mode: UInt8) -> Data { frame(0x70, [mode]) }
    static func tracking(_ on: Bool) -> Data { frame(0x6F, [on ? 1 : 0]) }

    /// Acceleration 200...1000, camera rotation range 60...150 degrees. Only applied when tracking starts.
    static func trackingParams(acceleration: Int, yawLimit: Int) -> Data {
        let a = max(200, min(1000, acceleration))
        let y = max(60, min(150, yawLimit))
        return frame(0x72, u16(a) + u16(0) + u16(y) + u16(0))
    }

    /// Frames sent once after connecting.
    static func handshake() -> [Data] {
        [frame(0x76, [1]), frame(0x58, [1]), frame(0x62, [1]), frame(0x6B, [8]), frame(0x47, [1])]
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Turns notification chunks back into whole frames.
    struct Reassembler {
        private var buffer: [UInt8] = []

        mutating func reset() { buffer = [] }

        mutating func feed(_ chunk: Data) -> [Frame] {
            buffer.append(contentsOf: chunk)
            if buffer.count > 2000 {
                buffer = []
                return []
            }
            var frames: [Frame] = []
            while true {
                var start = 0
                while start + 1 < buffer.count && !(buffer[start] == 0xAA && buffer[start + 1] == 0x55) {
                    start += 1
                }
                if start > 0 { buffer.removeFirst(start) }
                if buffer.count < 4 { break }
                let length = Int(buffer[2]) | (Int(buffer[3]) << 8)
                if length < 1 || length > 500 {
                    buffer.removeFirst(2)
                    continue
                }
                let total = length + 6
                if buffer.count < total { break }
                let raw = Array(buffer[0..<total])
                buffer.removeFirst(total)
                let expected = UInt16(raw[total - 2]) | (UInt16(raw[total - 1]) << 8)
                let ok = crc16(Array(raw[0..<(total - 2)])) == expected
                frames.append(Frame(opcode: raw[4], payload: Array(raw[5..<(total - 2)]), crcOK: ok))
            }
            return frames
        }
    }
}
