// 通过显示器控制通道（DDC/CI）读写显示器自身的设置，例如锐利度。
// 用的是 Apple 芯片上苹果没有公开的 IOAVService 函数，运行时按名字查找；
// 找不到（如 Intel Mac）或显示器不支持时，相关菜单自动隐藏。

import Foundation
import IOKit

enum DDC {
    typealias CreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias I2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    private static func sym<T>(_ name: String, _ type: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: type)
    }
    private static let create = sym("IOAVServiceCreateWithService", CreateFn.self)
    private static let readI2C = sym("IOAVServiceReadI2C", I2CFn.self)
    private static let writeI2C = sym("IOAVServiceWriteI2C", I2CFn.self)

    static let sharpness: UInt8 = 0x87
    static let inputSource: UInt8 = 0x60

    /// 输入源编号对应的名字（MCCS 标准）
    static func inputName(_ v: Int) -> String {
        switch v {
        case 0x01: return "VGA 1"
        case 0x02: return "VGA 2"
        case 0x03: return "DVI 1"
        case 0x04: return "DVI 2"
        case 0x0F: return "DisplayPort 1"
        case 0x10: return "DisplayPort 2"
        case 0x11: return "HDMI 1"
        case 0x12: return "HDMI 2"
        case 0x1B: return "USB-C"
        default: return String(format: "输入源 0x%02X", v)
        }
    }

    /// 读取显示器的能力说明（Capabilities 字符串），用来知道它有哪些输入口
    static func capabilities(_ av: CFTypeRef) -> String? {
        guard let readI2C, let writeI2C else { return nil }
        var caps = [UInt8]()
        var offset = 0
        var tries = 0
        while offset < 2048 && tries < 300 {
            tries += 1
            var pkt: [UInt8] = [0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xff), 0]
            pkt[4] = 0x6E ^ 0x51 ^ pkt[0] ^ pkt[1] ^ pkt[2] ^ pkt[3]
            _ = writeI2C(av, 0x37, 0x51, &pkt, UInt32(pkt.count))
            usleep(60_000)
            var r = [UInt8](repeating: 0, count: 38)
            guard readI2C(av, 0x37, 0x51, &r, UInt32(r.count)) == kIOReturnSuccess else { continue }
            let len = Int(r[1] & 0x7f) - 3
            guard r[2] == 0xE3, len >= 0, len <= 32, (Int(r[3]) << 8 | Int(r[4])) == offset else { continue }
            if len == 0 { break }
            caps += r[5..<(5 + len)]
            offset += len
        }
        return caps.isEmpty ? nil : String(bytes: caps.filter { $0 != 0 }, encoding: .ascii)
    }

    /// 从能力说明里取出支持的输入源列表，例如 "60(0F 10 11 12)" → [0x0F, 0x10, 0x11, 0x12]
    static func supportedInputs(_ caps: String) -> [Int] {
        guard let r = caps.range(of: #"\b60\(([0-9A-Fa-f ]+)\)"#, options: .regularExpression) else { return [] }
        let inner = caps[r].dropFirst(3).dropLast()
        return inner.split(separator: " ").compactMap { Int($0, radix: 16) }
    }

    /// 第一台外接显示器的控制通道
    static func externalService() -> CFTypeRef? {
        guard let create else { return nil }
        var iter = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        while case let s = IOIteratorNext(iter), s != 0 {
            defer { IOObjectRelease(s) }
            let loc = IORegistryEntryCreateCFProperty(s, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if loc == "External", let av = create(kCFAllocatorDefault, s)?.takeRetainedValue() { return av }
        }
        return nil
    }

    /// 读取一项设置，返回（当前值，显示器报告的最大值）
    static func read(_ av: CFTypeRef, _ code: UInt8) -> (current: Int, max: Int)? {
        guard let readI2C, let writeI2C else { return nil }
        for _ in 0..<4 {
            var pkt: [UInt8] = [0x82, 0x01, code, 0]
            pkt[3] = 0x6E ^ 0x51 ^ pkt[0] ^ pkt[1] ^ pkt[2]
            _ = writeI2C(av, 0x37, 0x51, &pkt, UInt32(pkt.count))
            usleep(50_000)
            var r = [UInt8](repeating: 0, count: 12)
            if readI2C(av, 0x37, 0x51, &r, UInt32(r.count)) == kIOReturnSuccess,
               r[2] == 0x02, r[3] == 0x00, r[4] == code {
                return (Int(r[8]) << 8 | Int(r[9]), Int(r[6]) << 8 | Int(r[7]))
            }
            usleep(50_000)
        }
        return nil
    }

    /// 写入一项设置
    @discardableResult
    static func write(_ av: CFTypeRef, _ code: UInt8, _ value: Int) -> Bool {
        guard let writeI2C else { return false }
        var pkt: [UInt8] = [0x84, 0x03, code, UInt8((value >> 8) & 0xff), UInt8(value & 0xff), 0]
        pkt[5] = 0x6E ^ 0x51 ^ pkt[0] ^ pkt[1] ^ pkt[2] ^ pkt[3] ^ pkt[4]
        var ok = false
        for _ in 0..<2 {
            ok = writeI2C(av, 0x37, 0x51, &pkt, UInt32(pkt.count)) == kIOReturnSuccess
            usleep(50_000)
        }
        return ok
    }
}
