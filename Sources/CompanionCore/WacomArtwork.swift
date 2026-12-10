import Compression
import Foundation

/// Wacom Center'ın kaynak dosyalarındaki cihaz görsellerini PDF'e çevirir.
/// Biçim (gözlem): dosya adı base64 ("Orochi_M" → "T3JvY2hpX00.pdf"); içerik "Wacm" başlıklı kap + zlib.
/// Açılan veride PDF'in ilk ~150 baytı (başlık ve kök nesne) karıştırılmış; geri kalanı düz PDF.
/// Kök nesne, xref ofsetleri değişmeyecek şekilde yeniden yazılır.
public enum WacomArtwork {
    public static let tablet = "Orochi_M"      // Intuos Pro M (PTK-670)
    public static let pen = "Pro-pen-3"

    public static var resourceDir: URL {
        URL(fileURLWithPath: "/Applications/Wacom Tablet.localized/Wacom Center.app/Contents/Resources")
    }

    public static func fileName(for name: String) -> String {
        Data(name.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") + ".pdf"
    }

    /// Kurulu Wacom Center'dan okuyup PDF verisi döndürür.
    public static func loadPDF(_ name: String, dir: URL = resourceDir) -> Data? {
        guard let raw = try? Data(contentsOf: dir.appendingPathComponent(fileName(for: name))) else { return nil }
        return pdf(fromResource: raw)
    }

    public static func pdf(fromResource raw: Data) -> Data? {
        let b = [UInt8](raw)
        guard b.count > 32, let z = (0..<min(64, b.count - 1)).first(where: { b[$0] == 0x78 && b[$0 + 1] == 0x9C }),
              let inflated = inflate(Array(b[(z + 2)...])) else { return nil }
        return repairPDF(inflated)
    }

    /// Ham DEFLATE akışını açar; akış bittiğinde sondaki fazla baytları yok sayar.
    static func inflate(_ input: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = []
        let dstSize = 1 << 16
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstSize)
        defer { dst.deallocate() }
        var stream = compression_stream(dst_ptr: dst, dst_size: dstSize, src_ptr: dst, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return nil }
        defer { compression_stream_destroy(&stream) }
        return input.withUnsafeBufferPointer { src -> [UInt8]? in
            stream.src_ptr = src.baseAddress!
            stream.src_size = src.count
            while true {
                stream.dst_ptr = dst; stream.dst_size = dstSize
                let st = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                out.append(contentsOf: UnsafeBufferPointer(start: dst, count: dstSize - stream.dst_size))
                switch st {
                case COMPRESSION_STATUS_OK: if stream.src_size == 0 && stream.dst_size == dstSize { return out }
                case COMPRESSION_STATUS_END: return out
                default: return out.isEmpty ? nil : out
                }
            }
        }
    }

    static func repairPDF(_ d: [UInt8]) -> Data? {
        let bytes = d   // ikili veri; ofsetler bayt cinsinden
        // startxref değeri ve gerçek xref konumu → PDF'in başlangıcı
        guard let sx = bytes.lastRange(of: Array("startxref".utf8)) else { return nil }
        var i = sx.upperBound
        while i < bytes.count, !(bytes[i] >= 0x30 && bytes[i] <= 0x39) { i += 1 }
        var j = i; while j < bytes.count, bytes[j] >= 0x30, bytes[j] <= 0x39 { j += 1 }
        guard let xrefOff = Int(String(decoding: bytes[i..<j], as: UTF8.self)) else { return nil }
        // "xref" + satır sonu (startxref değil) son geçiş
        var xrefPos: Int?
        var k = 0
        let pat = Array("xref".utf8)
        while let r = bytes.range(of: pat, from: k) {
            let next = r.upperBound < bytes.count ? bytes[r.upperBound] : 0
            let isStart = r.lowerBound >= 5 && Array(bytes[(r.lowerBound - 5)..<r.lowerBound]) == Array("start".utf8)
            if !isStart, next == 0x0D || next == 0x0A { xrefPos = r.lowerBound }
            k = r.upperBound
        }
        guard let xp = xrefPos, xp - xrefOff >= 0 else { return nil }
        var pdf = Array(bytes[(xp - xrefOff)...])
        // xref tablosundaki 1. nesnenin ofseti
        let table = String(decoding: pdf[xrefOff...], as: UTF8.self)
        let entryRe = try! Regex("(\\d{10}) (\\d{5}) [nf]")
        let entries = table.matches(of: entryRe).compactMap { $0.output[1].substring.map(String.init) }
        guard entries.count > 1, let obj1 = Int(entries[1]),
              let end = pdf.range(of: Array("endobj".utf8), from: 0)?.lowerBound else { return nil }
        let head = Array("%PDF-1.6\r".utf8)
        var pages = "3"
        let catArea = String(decoding: pdf[0..<min(pdf.count, end + 600)], as: UTF8.self)
        if let m = catArea.firstMatch(of: try! Regex("/Pages (\\d+) 0 R")), let g = m.output[1].substring { pages = String(g) }
        let body = Array("1 0 obj\r<</Pages \(pages) 0 R/Type/Catalog>>".utf8)
        guard head.count < obj1, obj1 + body.count < end else { return nil }
        var fresh = head + Array(repeating: 0x20, count: obj1 - head.count - 1) + [0x0D] + body
        fresh += Array(repeating: 0x20, count: end - fresh.count - 1) + [0x0D]
        pdf.replaceSubrange(0..<end, with: fresh)
        return Data(pdf)
    }
}

extension Array where Element == UInt8 {
    func range(of p: [UInt8], from start: Int) -> Range<Int>? {
        guard !p.isEmpty, count >= p.count, start <= count - p.count else { return nil }
        var i = start
        while i <= count - p.count {
            if self[i] == p[0], Array(self[i..<i + p.count]) == p { return i..<i + p.count }
            i += 1
        }
        return nil
    }
    func lastRange(of p: [UInt8]) -> Range<Int>? {
        guard count >= p.count else { return nil }
        var i = count - p.count
        while i >= 0 { if Array(self[i..<i + p.count]) == p { return i..<i + p.count }; i -= 1 }
        return nil
    }
}
