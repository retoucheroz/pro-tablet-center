import Charts
import CompanionCore
import SwiftUI

// MARK: MIDI / OSC ayarları

struct OutputSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State var output: OutputSettings

    var body: some View {
        Form {
            Section {
                Text("Kalem basıncı, eğimi ve konumu müzik ve görsel yazılımlara (Ableton, Logic, TouchDesigner, Resolume, Max…) canlı kontrol verisi olarak gönderilir. Basınç, etkin profilin eğrisinden geçmiş değerdir.")
                    .font(.callout).foregroundStyle(.secondary)
                OutputStatusRow(status: model.outputStatus)
            }
            Section("MIDI") {
                Toggle("Sanal MIDI kaynağı “\(PenOutput.sourceName)”", isOn: $output.midiEnabled)
                Stepper("Kanal: \(output.midiChannel)", value: $output.midiChannel, in: 1...16)
                ForEach(PenParam.allCases, id: \.self) { p in
                    CCRow(title: p.title, value: Binding(get: { output.cc(for: p) }, set: { output.setCC($0, for: p) }))
                }
                CCRow(title: "Kalem değince nota", value: $output.penNote, noun: "Nota")
                Text("Hız = değme anındaki basınç. Kalem kalkınca nota kapanır ve basınç CC'si 0'a iner.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("OSC (UDP)") {
                Toggle("OSC gönder", isOn: $output.oscEnabled)
                HStack {
                    TextField("Adres", text: $output.oscHost).textFieldStyle(.roundedBorder).frame(width: 180)
                    Text(":")
                    TextField("Port", value: $output.oscPort, format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder).frame(width: 80)
                }
                TextField("Önek", text: $output.oscPrefix).textFieldStyle(.roundedBorder).frame(width: 180)
                Text("\(output.oscAddress("pressure")) · x · y · tiltX · tiltY (float), \(output.oscAddress("pen")) ve \(output.oscAddress("proximity")) (int 0/1). Basınç ve konum 0…1, eğim −1…1.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Section("Gönderim") {
                Toggle("Kalem havadayken de konum ve eğim gönder", isOn: $output.sendWhileHovering)
                Picker("En fazla", selection: $output.rateHz) {
                    ForEach([30, 60, 120, 240], id: \.self) { Text("\($0) Hz").tag($0) }
                }.frame(width: 200)
                Text("Değer yalnız değiştiğinde gönderilir. Tablet tuşu kurallarında ve radyal menü dilimlerinde “MIDI / OSC gönder” eylemiyle tek seferlik nota, CC veya OSC mesajı da gönderilebilir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: output) { _, new in model.updateOutput(new) }
        .navigationTitle("MIDI / OSC çıkışı")
    }
}

private struct OutputStatusRow: View {
    let status: PenOutput.Status
    var body: some View {
        HStack(spacing: 14) {
            Label(L(status.midiActive ? "MIDI açık" : "MIDI kapalı"), systemImage: status.midiActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(status.midiActive ? .green : .secondary)
            Label(L(status.oscActive ? "OSC açık" : "OSC kapalı"), systemImage: status.oscActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(status.oscActive ? .green : .secondary)
            Text("Gönderilen: \(status.midiMessages) MIDI · \(status.oscMessages) OSC").monospacedDigit().foregroundStyle(.secondary)
        }.font(.callout)
        if let e = status.error { Label(L(e), systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
    }
}

/// CC/nota numarası; kapalı = −1.
private struct CCRow: View {
    let title: String
    @Binding var value: Int
    var noun = "CC"
    var body: some View {
        HStack {
            Toggle(L(title), isOn: Binding(get: { value >= 0 }, set: { value = $0 ? (noun == "Nota" ? 60 : 1) : -1 }))
            Spacer()
            if value >= 0 {
                Stepper("\(noun) \(value)", value: $value, in: 0...127).monospacedDigit().frame(width: 130)
            }
        }
    }
}

/// Tablet tuşu/menü eylemi olarak tek seferlik MIDI/OSC mesajı.
struct OutputEventEditor: View {
    @Binding var event: OutputEvent

    enum Kind: Hashable { case note, cc, osc }
    private var kind: Kind {
        switch event { case .midiNote: return .note; case .midiCC: return .cc; case .osc: return .osc }
    }

    var body: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(get: { kind }, set: { k in
                switch k {
                case .note: event = .midiNote(note: 36, velocity: 100)
                case .cc: event = .midiCC(cc: 20, value: 127)
                case .osc: event = .osc(address: "tetik", value: 1)
                }
            })) {
                Text("Nota").tag(Kind.note); Text("CC").tag(Kind.cc); Text("OSC").tag(Kind.osc)
            }.labelsHidden().frame(width: 80)
            switch event {
            case .midiNote(let n, let v):
                num("Nota", n) { event = .midiNote(note: $0, velocity: v) }
                num("Hız", v) { event = .midiNote(note: n, velocity: $0) }
            case .midiCC(let c, let v):
                num("CC", c) { event = .midiCC(cc: $0, value: v) }
                num("Değer", v) { event = .midiCC(cc: c, value: $0) }
            case .osc(let a, let v):
                TextField("adres", text: Binding(get: { a }, set: { event = .osc(address: $0, value: v) }))
                    .textFieldStyle(.roundedBorder).frame(width: 120)
                TextField("değer", value: Binding(get: { v }, set: { event = .osc(address: a, value: $0) }), format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 60)
            }
        }
    }

    private func num(_ label: String, _ v: Int, _ set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            Text(L(label)).font(.caption).foregroundStyle(.secondary)
            TextField("", value: Binding(get: { v }, set: { set(min(max($0, 0), 127)) }), format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 46)
        }
    }
}

// MARK: Kullanım istatistikleri

struct UsageView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmReset = false

    var body: some View {
        let s = model.usageStats
        let total = s.total
        Form {
            Section {
                HStack(spacing: 28) {
                    stat("Kalem süresi", Self.duration(total.penSeconds))
                    stat("Vuruş", "\(total.strokes)")
                    stat("Çizgi yolu", Self.distance(total.distancePx))
                    stat("Tablet tuşu", "\(total.keyPresses)")
                }
                Text("\(s.since.formatted(date: .long, time: .omitted)) tarihinden beri. Veriler yalnız bu Mac'te (usage.json) tutulur; hiçbir yere gönderilmez.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Son 14 gün") {
                Chart(s.lastDays(14), id: \.day) { d in
                    BarMark(x: .value("Gün", String(d.day.suffix(5))), y: .value("Dakika", d.usage.penSeconds / 60))
                        .foregroundStyle(Color.accentColor)
                }
                .chartYAxisLabel("kalem dakikası")
                .frame(height: 150)
            }
            Section("Uygulamalar") {
                if s.apps.isEmpty { Text("Henüz veri yok").foregroundStyle(.secondary) }
                ForEach(s.topApps(), id: \.id) { a in
                    HStack {
                        Text(L(s.appNames[a.id] ?? a.id)).lineLimit(1)
                        Spacer()
                        Text("\(Self.duration(a.usage.penSeconds)) · \(a.usage.strokes) vuruş · \(a.usage.keyPresses) tuş")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            HStack(alignment: .top, spacing: 16) {
                ranking("En çok basılan tablet tuşları", UsageStats.top(s.keys))
                ranking("En çok çalışan eylemler", UsageStats.top(s.actions))
            }
            Section {
                Button("İstatistikleri sıfırla…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Kullanım istatistikleri")
        .confirmationDialog("Tüm kullanım istatistikleri silinsin mi?", isPresented: $confirmReset) {
            Button("Sıfırla", role: .destructive) { model.resetUsage() }
        } message: { Text("Bu işlem geri alınamaz.") }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L(v)).font(.title2.weight(.semibold)).monospacedDigit()
            Text(L(t)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func ranking(_ title: String, _ rows: [(String, Int)]) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 4) {
                if rows.isEmpty { Text("Henüz veri yok").foregroundStyle(.secondary) }
                ForEach(rows, id: \.0) { r in
                    HStack { Text(L(r.0)).lineLimit(1); Spacer(); Text("\(r.1)").monospacedDigit().foregroundStyle(.secondary) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
    }

    static func duration(_ s: Double) -> String {
        let m = Int(s / 60)
        if m >= 60 { return "\(m / 60) sa \(m % 60) dk" }
        if m >= 1 { return "\(m) dk" }
        return "\(Int(s)) sn"
    }

    static func distance(_ px: Double) -> String {
        px >= 1_000_000 ? String(format: "%.1f M px", px / 1_000_000) : px >= 1000 ? String(format: "%.0f K px", px / 1000) : "\(Int(px)) px"
    }
}
