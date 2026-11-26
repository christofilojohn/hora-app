import Foundation
import MachO

/// Reads this process's own entitlements, so Hora can tell whether it was signed with
/// iCloud before touching CloudKit (CloudKit raises an uncatchable exception otherwise,
/// e.g. in an unsigned simulator build or a build from a team without iCloud).
///
/// Simulator builds carry them in a `__TEXT,__entitlements` section; device builds in the
/// code signature's entitlements blob. Returns nil if neither can be read.
nonisolated enum Entitlements {
    static func current() -> [String: Any]? {
        guard let raw = _dyld_get_image_header(0) else { return nil }
        let header = UnsafeRawPointer(raw).assumingMemoryBound(to: mach_header_64.self)

        var size: UInt = 0
        if let section = getsectiondata(header, "__TEXT", "__entitlements", &size), size > 0 {
            return plist(Data(bytes: section, count: Int(size)))
        }
        return fromCodeSignature(header)
    }

    /// Whether CloudKit is enabled for `containerID` in this build's signature.
    static func allowsCloudKit(containerID: String, entitlements: [String: Any]? = current()) -> Bool {
        guard let e = entitlements else { return false }
        let services = e["com.apple.developer.icloud-services"] as? [String] ?? []
        let containers = e["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        return services.contains("CloudKit") && containers.contains(containerID)
    }

    private static func plist(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func fromCodeSignature(_ header: UnsafePointer<mach_header_64>) -> [String: Any]? {
        var linkeditVM: UInt64 = 0, linkeditFile: UInt64 = 0, haveLinkedit = false
        var sigOffset: UInt32 = 0, sigSize: UInt32 = 0
        var cmd = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<header.pointee.ncmds {
            let lc = cmd.load(as: load_command.self)
            if lc.cmd == LC_SEGMENT_64 {
                let seg = cmd.load(as: segment_command_64.self)
                let name = withUnsafeBytes(of: seg.segname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if name == "__LINKEDIT" {
                    linkeditVM = seg.vmaddr
                    linkeditFile = seg.fileoff
                    haveLinkedit = true
                }
            } else if lc.cmd == LC_CODE_SIGNATURE {
                let sig = cmd.load(as: linkedit_data_command.self)
                sigOffset = sig.dataoff
                sigSize = sig.datasize
            }
            cmd = cmd.advanced(by: Int(lc.cmdsize))
        }
        guard haveLinkedit, sigSize > 12 else { return nil }
        let slide = _dyld_get_image_vmaddr_slide(0)
        let address = Int(linkeditVM) + slide + Int(sigOffset) - Int(linkeditFile)
        guard let base = UnsafeRawPointer(bitPattern: address) else { return nil }

        func be32(_ offset: Int) -> UInt32 { UInt32(bigEndian: base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        guard be32(0) == 0xFADE_0CC0 else { return nil } // embedded signature super-blob
        let count = Int(be32(8))
        for i in 0..<count {
            let blobOffset = Int(be32(12 + i * 8 + 4))
            guard blobOffset + 8 <= Int(sigSize) else { continue }
            if be32(blobOffset) == 0xFADE_7171 { // entitlements (XML)
                let length = Int(be32(blobOffset + 4))
                guard length > 8, blobOffset + length <= Int(sigSize) else { return nil }
                return plist(Data(bytes: base.advanced(by: blobOffset + 8), count: length - 8))
            }
        }
        return nil
    }
}
