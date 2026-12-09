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
