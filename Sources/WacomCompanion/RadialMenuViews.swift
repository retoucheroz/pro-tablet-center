import CompanionCore
import SwiftUI

/// Radyal menü düzenleyici (ayarlar penceresi).
struct RadialMenuEditor: View {
    @EnvironmentObject var model: AppModel
    @State var menu: RadialMenu
    var onDelete: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("Menü adı", text: $menu.name)
                HStack {
                    Button { model.radial.show(menu) } label: { Label("Önizle", systemImage: "eye") }
                    Text("Önizleme imlecin olduğu yerde açılır; Esc veya dışarı tıklama kapatır.").font(.caption).foregroundStyle(.secondary)
                }
                let users = model.settings.appMenus.filter { $0.value == menu.id }.map { k, _ in
                    model.settings.profiles.first { $0.id == k }?.displayName ?? k }
                Text(verbatim: users.isEmpty ? L("Hiçbir profile atanmadı (profil ayarından ⌃⌥⌘R menüsü olarak seçin).") : L("⌃⌥⌘R ile açılır: ") + users.map(L).sorted().joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Dilimler (en çok \(RadialMenu.maxItems), ilki tepede, saat yönünde)") {
                ForEach(Array(menu.items.enumerated()), id: \.element.id) { i, item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            SymbolPickerButton(symbol: $menu.items[i].symbol)
                            TextField("Etiket", text: $menu.items[i].label).textFieldStyle(.roundedBorder).frame(width: 200)
                            Spacer()
                            Button { if i > 0 { menu.items.swapAt(i, i - 1) } } label: { Image(systemName: "arrow.up") }.disabled(i == 0)
                            Button { menu.items.remove(at: i) } label: { Image(systemName: "trash") }
                        }.buttonStyle(.borderless)
                        ActionPicker(title: "", action: $menu.items[i].action, trigger: KeyChord(keyCode: 6, modifiers: 0x10_0000), allowPass: false)
                        if case .radialMenu(let sub) = item.action, sub == menu.id {
                            Text("Bir menü kendini alt menü olarak açamaz.").font(.caption).foregroundStyle(.orange)
                        }
                    }.padding(.vertical, 3)
                }
                Button { menu.items.append(RadialItem(label: "Yeni", symbol: "star", action: .nothing)) } label: {
                    Label("Dilim ekle", systemImage: "plus")
                }.disabled(menu.items.count >= RadialMenu.maxItems)
            }
            Section {
                Button("Menüyü sil", role: .destructive, action: onDelete)
            }
        }
        .formStyle(.grouped)
        .onChange(of: menu) { _, m in model.updateMenu(m) }
    }
}

/// Profil düzenleyicide ⌃⌥⌘R menüsü ataması.
struct ProfileMenuPicker: View {
    @EnvironmentObject var model: AppModel
    let appID: String
    var body: some View {
        Section("Radyal menü") {
            Picker("⌃⌥⌘R ile açılan menü", selection: Binding(
                get: { model.settings.appMenus[appID] },
                set: { model.assignMenu($0, to: appID) })) {
                Text(L(appID == PenProfile.defaultID ? "Yok" : "Varsayılan profildeki")).tag(UUID?.none)
                ForEach(model.settings.radialMenus) { Text(L($0.name)).tag(UUID?.some($0.id)) }
            }
            Text("Bir tablet tuşu kuralının eylemini “Radyal menü aç” yaparak da açabilirsiniz (ör. basılı tutunca).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
