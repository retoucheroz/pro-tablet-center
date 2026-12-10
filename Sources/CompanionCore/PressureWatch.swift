import Foundation

/// Basınç sağlığı: macOS uykudan uyanınca ya da sürücü bağlantısı yarım kalınca Wacom kalemi
/// ucu değdiği halde basınç 0 gönderebilir (fırça hep en ince / hiç çizmez).
/// Kural: kalem ucuyla yapılan, yeterince uzun ve hareketli iki ardışık vuruşun tamamında basınç 0 ise "kayıp".
/// Arada normal (basınçlı) bir vuruş gelirse sayaç sıfırlanır.
public struct PressureWatch: Sendable {
    public enum Phase: Sendable { case down, drag, up }

    public var minEvents = 12
    public var minDuration = 0.35
    public var minTravel = 25.0
    public var strokesNeeded = 2

    private var open = false
    private var count = 0
    private var anyPressure = false
    private var start = 0.0
    private var last: (Double, Double)?
    private var travel = 0.0
    private var zeroStrokes = 0

    public init() {}

    /// Bir kalem ucu olayı. Basınç kaybı kesinleşen vuruşun sonunda `true` döner (bir kez).
    public mutating func feed(_ phase: Phase, pressure: Double, t: Double, x: Double, y: Double) -> Bool {
        switch phase {
        case .down:
            open = true; count = 1; anyPressure = pressure > 0; start = t; last = (x, y); travel = 0
            return false
        case .drag:
            guard open else { return false }
            count += 1
            if pressure > 0 { anyPressure = true }
            if let l = last { travel += ((x - l.0) * (x - l.0) + (y - l.1) * (y - l.1)).squareRoot() }
            last = (x, y)
            return false
        case .up:
            guard open else { return false }
            open = false
            if anyPressure { zeroStrokes = 0; return false }
            guard count >= minEvents, t - start >= minDuration, travel >= minTravel else { return false }
            zeroStrokes += 1
            if zeroStrokes >= strokesNeeded { zeroStrokes = 0; return true }
            return false
        }
    }

    public mutating func reset() { open = false; zeroStrokes = 0 }
}
