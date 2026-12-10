import CompanionCore
import SwiftUI

/// Kalem sayfası: çizgi sabitleme yöntemi, gücü, basınç yumuşatma ve doğallık (uygulama profiline göre).
struct StabilizationCard: View {
    @Binding var profile: PenProfile

    static func title(_ m: SmoothingMode) -> String {
        switch m {
        case .off: return "Kapalı"
        case .streamLine: return "StreamLine"
        case .stabilizer: return "Sabitleme"
        case .motionFilter: return "Hareket filtresi"
        case .pulledString: return "İp çekme"
        case .oneEuro: return "Hıza duyarlı"
        }
    }

    static func detail(_ m: SmoothingMode) -> String {
        switch m {
        case .off: return "Kalem hareketi olduğu gibi gider."
        case .streamLine: return "Çizgi kalemi birkaç piksel geriden izler; titreme ve kıvrımlar akıcılaşır, hızlı çizince şekil bozulmaz. Kalemi kaldırınca çizgi ucun yerinde biter. Maske ve kontur için."
        case .stabilizer: return "Son anların ortalaması alınır; hızlı çektikçe daha düz olur. Uzun, temiz çizgiler için."
        case .motionFilter: return "Sıçrayan titreşim noktaları atılır, elin karakteri korunur. Dodge & burn ve rötuş için."
        case .pulledString: return "Uç, ip gerilene kadar durur; köşeler keskin, gecikme yok."
        case .oneEuro: return "Yavaşken güçlü, hızlıyken az yumuşatır."
        }
    }

    /// Procreate'teki karşılığı (varsa)
    static func origin(_ m: SmoothingMode) -> String? {
        switch m {
        case .streamLine: return "Procreate: StreamLine"
        case .stabilizer: return "Procreate: Stabilization"
        case .motionFilter: return "Procreate: Motion Filtering"
        case .pulledString: return "Lazy Brush / ip çekme"
        case .oneEuro: return "Hıza göre ayarlanan süzgeç"
        case .off: return nil
        }
    }

    /// Kısa: ne zaman seçilir
    static func useFor(_ m: SmoothingMode) -> String {
        switch m {
        case .off: return "Doğrudan; hiç gecikme yok"
        case .streamLine: return "Akıcı kıvrım, maske, kontur"
        case .stabilizer: return "Uzun, düz, temiz çizgi"
        case .motionFilter: return "Titreyen el, rötuş, dodge & burn"
        case .pulledString: return "Keskin köşe, yazı, mürekkep"
        case .oneEuro: return "Genel kullanım, az gecikme"
        }
    }

    static func icon(_ m: SmoothingMode) -> String {
        switch m {
        case .off: return "scribble"
        case .streamLine: return "point.topleft.down.to.point.bottomright.curvepath"
        case .stabilizer: return "line.diagonal"
        case .motionFilter: return "waveform.path"
        case .pulledString: return "lasso"
        case .oneEuro: return "speedometer"
        }
    }

    /// Kendi yumuşatması olan uygulamalar: iki kez yumuşatmamak için uyarı.
    private var ownSmoothingHint: String? {
        let id = profile.id.lowercased()
        if id.contains("photoshop") { return "Photoshop'un kendi Yumuşatma (Smoothing) değerini %0 yapın; yoksa çizgi iki kez yumuşar ve gecikme artar." }
        if id.contains("krita") { return "Krita'nın Fırça yumuşatma (Stabilizer) ayarını kapatın; yoksa çizgi iki kez yumuşar." }
        if id.contains("celsys") || id.contains("clipstudio") { return "Clip Studio'nun Düzeltme (Stabilization) değerini düşük tutun; yoksa çizgi iki kez yumuşar." }
        if id.contains("illustrator") { return "Illustrator'da Fırça aracı Aslına uygunluk (Fidelity) ayarı da yumuşatır; birini seçin." }
        return nil
    }

    private var strengthText: String {
        let s = profile.smoothing
        switch s.mode {
        case .streamLine: return String(format: L("iz ≈ %.0f px"), s.streamLength)
        case .stabilizer: return String(format: L("pencere %.0f–%.0f ms"), s.stabilizerWindow(speed: 0) * 1000, s.stabilizerWindow(speed: 2000) * 1000)
        case .pulledString: return String(format: L("ip %.0f px"), s.radiusPx)
        default: return String(format: "%%%.0f", s.strength * 100)
        }
    }

    var body: some View {
        Card(title: "Çizgi sabitleme") {
            Text(verbatim: L(profile.id == PenProfile.defaultID ? "Tüm uygulamalar için. Bir uygulamaya özel ayar için alttan uygulamayı seçin." : "Yalnız \(L(profile.displayName)) için."))
                .font(.caption).foregroundStyle(.secondary)
            Text("Kalem hareketini uygulamaya gitmeden önce düzeltir. Bir yöntem seçin ve yukarıdaki test alanında çizin: ince gri çizgi elinizin hareketi, renkli çizgi uygulamaya giden. Aradaki fark yöntemin etkisidir.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(SmoothingMode.allCases, id: \.self) { m in
                    let on = profile.smoothing.mode == m
                    Button {
                        var sm = profile.smoothing
                        sm.mode = m
                        if m != .off { sm.lastMode = m }
                        profile.smoothing = sm
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: Self.icon(m)).font(.system(size: 15)).frame(width: 22).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L(Self.title(m))).font(.callout.weight(on ? .semibold : .medium))
                                Text(L(Self.useFor(m))).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                if let o = Self.origin(m) { Text(L(o)).font(.caption2).foregroundStyle(.tertiary) }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .foregroundStyle(on ? Color.accentColor : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.accentColor.opacity(0.6) : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(L(Self.detail(profile.smoothing.mode))).font(.caption).foregroundStyle(.secondary)

            if profile.smoothing.mode != .off {
                row("Güç", value: $profile.smoothing.strength, text: strengthText)
            }
            if profile.smoothing.mode == .motionFilter {
                row("Doğallık", value: $profile.smoothing.expression, text: String(format: "%%%.0f", profile.smoothing.expression * 100))
                Text("Düşük: titreşim tamamen süzülür. Yüksek: elin doğal dalgalanması korunur.").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            row("Basınç yumuşatma", value: $profile.smoothing.pressure,
                text: profile.smoothing.pressure < 0.01 ? L("Kapalı") : String(format: L("%.0f ms"), profile.smoothing.pressureTau * 1000))
            Text("Basınç vuruş boyunca daha yumuşak değişir; ani kalınlık sıçramaları azalır. Yöntemden bağımsız çalışır.")
                .font(.caption).foregroundStyle(.secondary)
            if let h = ownSmoothingHint, profile.smoothing.mode != .off || profile.smoothing.pressure > 0 {
                Label(L(h), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            Text("Kısayol ⌃⌥⌘L, son seçilen yöntemi açıp kapatır. Yalnız Pro Center'ın kalem işlemesi açıkken çalışır.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, value: Binding<Double>, text: String) -> some View {
        HStack {
            Text(L(title)).frame(width: 150, alignment: .leading)
            Slider(value: value, in: 0...1)
            Text(text).font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 130, alignment: .trailing)
        }
    }
}
