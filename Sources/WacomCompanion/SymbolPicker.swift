import AppKit
import SwiftUI

/// Radyal menü dilimleri için ikon seçici: kategorili ızgara + arama (Türkçe/İngilizce anahtar sözcük).
/// Kullanıcı SF Symbol adını bilmek zorunda değil; yine de geçerli bir ad yazarsa o da kullanılabilir.
struct SymbolPickerButton: View {
    @Binding var symbol: String
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 6) {
                Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "questionmark.square.dashed" : symbol)
                    .font(.system(size: 15)).frame(width: 22, height: 22)
                Text("İkon").font(.callout)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help("İkon seç")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            SymbolPickerGrid(symbol: $symbol) { open = false }
        }
    }
}

struct SymbolPickerGrid: View {
    @Binding var symbol: String
    var done: () -> Void
    @State private var query = ""
    @State private var category = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Ara: fırça, silgi, geri al, zoom…", text: $query)
                .textFieldStyle(.roundedBorder)
            if query.isEmpty {
                Picker("", selection: $category) {
                    ForEach(SymbolCatalog.categories.indices, id: \.self) { Text(SymbolCatalog.categories[$0].title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            let list = results
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 6), count: 9), spacing: 6) {
                    ForEach(list, id: \.self) { name in
                        Button { symbol = name; done() } label: {
                            Image(systemName: name).font(.system(size: 17))
                                .frame(width: 38, height: 34)
                                .background(RoundedRectangle(cornerRadius: 6).fill(name == symbol ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain).help(name)
                    }
                }
                .padding(2)
                if list.isEmpty {
                    Text("Sonuç yok.").font(.caption).foregroundStyle(.secondary).padding(.top, 20)
                }
            }
            .frame(height: 250)
            // Gelişmiş: SF Symbols adı biliniyorsa doğrudan yazılabilir
            let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
            if !typed.isEmpty, !list.contains(typed), NSImage(systemSymbolName: typed, accessibilityDescription: nil) != nil {
                Button { symbol = typed; done() } label: { Label("“\(typed)” sembolünü kullan", systemImage: typed) }
            }
        }
        .padding(12)
        .frame(width: 400)
    }

    private var results: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased(with: Locale(identifier: "tr"))
        guard !q.isEmpty else { return SymbolCatalog.categories[category].symbols }
        var seen = Set<String>()
        return SymbolCatalog.all.filter { e in
            (e.name.contains(q) || e.keywords.contains { $0.contains(q) }) && seen.insert(e.name).inserted
        }.map(\.name)
    }
}

enum SymbolCatalog {
    struct Category { let title: String; let symbols: [String] }
    struct Entry { let name: String; let keywords: [String] }

    /// Sistemde bulunmayan adlar (eski macOS) otomatik elenir.
    static let categories: [Category] = raw.map { c in
        Category(title: L(c.0), symbols: c.1.map(\.0).filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }

    static let all: [Entry] = raw.flatMap { c in
        c.1.filter { NSImage(systemSymbolName: $0.0, accessibilityDescription: nil) != nil }
            .map { Entry(name: $0.0, keywords: ($0.1 + " " + c.0).lowercased(with: Locale(identifier: "tr")).split(separator: " ").map(String.init)) }
    }

    private static let raw: [(String, [(String, String)])] = [
        ("Araçlar", [
            ("paintbrush", "fırça brush boya"), ("paintbrush.pointed", "fırça ince brush"), ("pencil", "kalem pencil çizim"),
            ("pencil.tip", "kalem uç pen"), ("eraser", "silgi eraser sil"), ("eraser.line.dashed", "silgi eraser"),
            ("scribble", "karalama scribble"), ("lasso", "kement lasso seçim"), ("lasso.badge.sparkles", "akıllı seçim select subject"),
            ("crop", "kırp crop"), ("eyedropper", "damlalık renk seç eyedropper color picker"), ("eyedropper.halffull", "damlalık renk"),
            ("wand.and.stars", "sihirli değnek magic wand"), ("wand.and.rays", "sihirli otomatik auto"), ("bandage", "yara bandı healing iyileştir rötuş"),
            ("drop", "damla sıvı blur bulanık"), ("drop.fill", "damla doldur fill"), ("paintpalette", "palet renk color"),
            ("swatchpalette", "renk örnek swatch"), ("hand.raised", "el taşı pan hand"), ("hand.point.up.left", "taşı move işaretçi"),
            ("arrow.up.and.down.and.arrow.left.and.right", "taşı move"), ("move.3d", "taşı 3d"), ("cursorarrow", "imleç cursor seçim"),
            ("text.cursor", "metin yazı text type"), ("textformat", "yazı metin text font"), ("ruler", "cetvel ölçü ruler"),
            ("pencil.and.ruler", "çizim cetvel"), ("perspective", "perspektif"), ("skew", "eğ skew"), ("scissors", "makas kes cut"),
            ("seal.fill", "damga klon clone stamp"), ("square.on.square.dashed", "kopyala klon seçim"), ("selection.pin.in.out", "seçim"),
            ("circle.lefthalf.filled", "dodge burn ton yarım kontrast"), ("sun.max", "parlaklık brightness dodge"), ("moon", "karart burn koyu"),
            ("camera.filters", "filtre filter"), ("camera.aperture", "diyafram lens"), ("trapezoid.and.line.vertical", "perspektif kırp"),
        ]),
        ("Düzen", [
            ("arrow.uturn.backward", "geri al undo"), ("arrow.uturn.forward", "yinele redo ileri"), ("arrow.counterclockwise", "geri döndür undo"),
            ("arrow.clockwise", "yenile redo"), ("doc.on.doc", "kopyala copy"), ("doc.on.clipboard", "yapıştır paste"),
            ("trash", "sil çöp delete"), ("square.and.arrow.down", "kaydet save"), ("square.and.arrow.up", "paylaş dışa aktar export share"),
            ("folder", "klasör aç open"), ("doc", "belge dosya yeni new"), ("plus", "ekle yeni add"), ("minus", "çıkar azalt"),
            ("xmark", "kapat iptal close"), ("checkmark", "tamam onay ok"), ("arrow.left.arrow.right", "çevir değiştir swap flip"),
            ("arrow.up.left.and.arrow.down.right", "büyüt tam ekran fullscreen"), ("rectangle.3.group", "pencereler grup"),
            ("magnifyingglass", "ara büyüteç search zoom"), ("plus.magnifyingglass", "yakınlaş zoom in"), ("minus.magnifyingglass", "uzaklaş zoom out"),
            ("1.magnifyingglass", "gerçek boyut %100 zoom"), ("arrow.down.right.and.arrow.up.left", "sığdır fit küçült"),
            ("rotate.left", "döndür sola rotate"), ("rotate.right", "döndür sağa rotate"), ("arrow.triangle.2.circlepath", "döndür sıfırla reset"),
            ("flip.horizontal", "yatay çevir aynala flip mirror"), ("square.and.pencil", "düzenle edit"), ("slider.horizontal.3", "ayarlar ayar kaydırıcı"),
            ("gearshape", "ayarlar settings dişli"), ("command", "komut cmd kısayol"), ("option", "option alt"), ("shift", "shift büyük harf"),
            ("control", "control ctrl"), ("keyboard", "klavye keyboard"), ("return", "enter return"), ("escape", "esc kaçış iptal"),
            ("space", "boşluk space"), ("delete.left", "sil backspace"),
        ]),
        ("Katman", [
            ("square.3.layers.3d", "katman layers"), ("square.2.layers.3d", "katman layer"), ("square.stack.3d.up", "yığın katman"),
            ("square.on.square", "çoğalt duplicate"), ("rectangle.on.rectangle", "kopya katman"), ("eye", "göster görünür visible"),
            ("eye.slash", "gizle hidden"), ("lock", "kilit lock"), ("lock.open", "kilit aç unlock"), ("link", "bağla link"),
            ("theatermasks", "maske mask"), ("circle.dashed", "maske seçim"), ("square.dashed", "seçim kutusu marquee"),
            ("rectangle.dashed", "seçim alanı"), ("circle.grid.cross", "ızgara grid"), ("grid", "ızgara grid"),
            ("square.grid.3x3", "ızgara 3x3"), ("rectangle.split.2x1", "böl split"), ("square.split.diagonal", "çapraz"),
            ("circle.righthalf.filled", "ters çevir invert"), ("circle.circle", "halka"), ("drop.halffull", "opaklık opacity saydamlık"),
            ("dial.low", "akış flow"), ("dial.high", "yoğunluk"), ("speedometer", "hız speed"), ("gauge.with.needle", "ölçü gösterge"),
            ("chart.bar", "grafik histogram"), ("waveform", "dalga ses"), ("camera.metering.matrix", "ölçüm"),
        ]),
        ("Uygulama", [
            ("app", "uygulama app"), ("macwindow", "pencere window"), ("menubar.rectangle", "menü"), ("dock.rectangle", "dock"),
            ("display", "ekran monitör display"), ("display.2", "iki ekran monitör"), ("rectangle.on.rectangle.angled", "ekran değiştir"),
            ("camera", "kamera fotoğraf"), ("camera.viewfinder", "ekran görüntüsü screenshot"), ("photo", "fotoğraf resim image"),
            ("photo.on.rectangle", "görsel galeri"), ("film", "video film"), ("music.note", "müzik müzik"), ("play.fill", "oynat play"),
            ("pause.fill", "duraklat pause"), ("playpause.fill", "oynat duraklat"), ("forward.fill", "ileri sar"), ("backward.fill", "geri sar"),
            ("speaker.wave.2", "ses volume"), ("speaker.slash", "sessiz mute"), ("mic", "mikrofon"), ("globe", "web tarayıcı internet"),
            ("safari", "safari tarayıcı"), ("envelope", "posta mail"), ("message", "mesaj"), ("bell", "bildirim"), ("calendar", "takvim"),
            ("clock", "saat zaman"), ("timer", "zamanlayıcı"), ("house", "ev ana sayfa home"), ("star", "yıldız favori"),
            ("heart", "kalp beğen"), ("bookmark", "yer imi"), ("flag", "bayrak işaret"), ("tag", "etiket"), ("bolt", "şimşek hızlı"),
            ("lightbulb", "ampul fikir"), ("sparkles", "parıltı yapay zeka ai"), ("moon.stars", "gece mod karanlık"),
            ("rectangle.grid.2x2", "mission control pencereler"), ("square.grid.2x2", "launchpad uygulamalar"), ("power", "güç kapat"),
        ]),
        ("Şekil", [
            ("circle", "daire çember"), ("circle.fill", "dolu daire"), ("square", "kare"), ("square.fill", "dolu kare"),
            ("triangle", "üçgen"), ("diamond", "elmas"), ("hexagon", "altıgen"), ("pentagon", "beşgen"), ("octagon", "sekizgen"),
            ("seal", "mühür"), ("capsule", "kapsül"), ("oval", "oval elips"), ("rectangle", "dikdörtgen"),
            ("line.diagonal", "çizgi line"), ("scribble.variable", "serbest çizgi"), ("point.topleft.down.to.point.bottomright.curvepath", "eğri yol path"),
            ("arrow.up", "yukarı ok"), ("arrow.down", "aşağı ok"), ("arrow.left", "sol ok"), ("arrow.right", "sağ ok"),
            ("chevron.up", "yukarı"), ("chevron.down", "aşağı"), ("chevron.left", "sol önceki"), ("chevron.right", "sağ sonraki"),
            ("1.circle", "bir 1"), ("2.circle", "iki 2"), ("3.circle", "üç 3"), ("4.circle", "dört 4"), ("5.circle", "beş 5"),
            ("a.circle", "a harf"), ("b.circle", "b harf"), ("c.circle", "c harf"), ("number", "sayı numara"),
            ("questionmark.circle", "soru yardım"), ("exclamationmark.triangle", "uyarı"), ("info.circle", "bilgi"),
        ]),
    ]
}
