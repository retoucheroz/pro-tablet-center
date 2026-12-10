import AppKit
import CompanionCore
import SwiftUI

/// Wacom Center'daki "Display toggle" karşılığı: kalemin sırayla hangi ekranlara geçeceği.
struct DisplayTogglePage: View {
    @EnvironmentObject var model: AppModel
    let go: (DevicePage) -> Void

    private struct Item: Identifiable { let id: String; let title: String; let icon: String }

    private var available: [Item] {
        [Item(id: "all", title: "Tüm ekranlar", icon: "rectangle.on.rectangle")]
            + MapTarget.displays().map { d in
                let info = DisplayInfo.make(id: d.0, name: d.1)
                return Item(id: "d\(d.0)", title: "\(d.1) · \(info.detail)", icon: "display")
            }
            + [Item(id: "window", title: "Öndeki pencere (o anki uygulama)", icon: "macwindow")]
    }

    /// Döngü sırası: ayardaki sıra + ayarda olmayanlar (kapalı) sonda.
    private func ordered(_ available: [Item]) -> [(Item, Bool)] {
        let ids = model.settings.area.cycleIDs
        let on = ids ?? available.map(\.id)
        let first = on.compactMap { id in available.first { $0.id == id } }.map { ($0, true) }
        let rest = available.filter { !on.contains($0.id) }.map { ($0, false) }
        return first + rest
    }

    var body: some View {
        // Ekran listesi bir kez okunur (her satırda yeniden sorgulanmasın)
        let avail = available
        let cycleCount = (model.settings.area.cycleIDs ?? avail.map(\.id)).count
        ArrowScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Ekran değiştir",
                           subtitle: "Bir tuşa basınca kalemin kontrol ettiği alan sıradaki ekrana (ya da öndeki pencereye) geçer. Hangi hedeflerin hangi sırayla döneceğini burada seçin.")
                    .padding(.horizontal, -28)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Döngü").font(.title3.weight(.semibold))
                    ForEach(Array(ordered(avail).enumerated()), id: \.element.0.id) { i, pair in
                        let (item, on) = pair
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { on }, set: { toggle(item.id, $0) })).labelsHidden().toggleStyle(.checkbox)
                            Image(systemName: item.icon).frame(width: 22).foregroundStyle(on ? Color.accentColor : .secondary)
                            Text(L(item.title)).foregroundStyle(on ? .primary : .secondary)
                            if model.currentMapID == item.id { Text("şu an").font(.caption).foregroundStyle(.green) }
                            Spacer()
                            if on {
                                Button { move(item.id, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                                Button { move(item.id, 1) } label: { Image(systemName: "chevron.down") }
                                    .disabled(i >= cycleCount - 1)
                            }
                        }
                    }
                    HStack {
                        Button("Şimdi sıradakine geç") { model.cycleMap() }.buttonStyle(.borderedProminent)
                        Button("Hepsini seç") { model.setCycle(nil) }
                    }
                    Toggle("Oranları koru (daire daire kalsın)", isOn: Binding(get: { model.settings.area.keepAspect }, set: { model.setKeepAspect($0) }))
                }
                .padding(18).frame(maxWidth: 760, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Nasıl tetiklenir").font(.title3.weight(.semibold))
                    Label("Kısayol: ⌃⌥⌘M (her yerde)", systemImage: "keyboard")
                    Label("Bir ExpressKey'e: ExpressKey'ler › tuş › Pro Center'ın ek görevi › Pro Center komutu › Kalem alanını değiştir", systemImage: "circle.grid.cross")
                    Text("Wacom'un kendi “Ekran değiştir” işlevi (tuşun Wacom'daki görevi) Wacom'un kendi listesini kullanır; bu sayfadaki sıra ve öndeki pencere seçeneği yalnız Pro Center'ın döngüsünde vardır.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Eşleme sayfası") { go(.area) }
                }
                .padding(18).frame(maxWidth: 760, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                if let m = model.lastMessage { Text(L(m)).foregroundStyle(Color.accentColor) }
            }
            .padding(28)
        }
        .onAppear { model.refreshDriver() }
    }

    private func toggle(_ id: String, _ on: Bool) {
        var ids = model.settings.area.cycleIDs ?? available.map(\.id)
        if on { if !ids.contains(id) { ids.append(id) } } else { ids.removeAll { $0 == id } }
        model.setCycle(ids.isEmpty ? [available[0].id] : ids)
    }

    private func move(_ id: String, _ d: Int) {
        var ids = model.settings.area.cycleIDs ?? available.map(\.id)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + d) else { return }
        ids.swapAt(i, i + d)
        model.setCycle(ids)
    }
}
