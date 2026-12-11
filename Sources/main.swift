import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

// MARK: - Waveforms

enum Waveform: String, CaseIterable, Identifiable {
    case sine = "Senoidal"
    case square = "Quadrada"
    case triangle = "Triangular"
    case sawtooth = "Dente de serra"
    var id: String { rawValue }

    var code: Int {
        switch self { case .sine: 0; case .square: 1; case .triangle: 2; case .sawtooth: 3 }
    }

    /// phase in [0, 1)
    static func sample(code: Int, phase p: Double) -> Double {
        switch code {
        case 1: return p < 0.5 ? 1 : -1
        case 2: return 1 - 4 * abs(p - 0.5)          // -1..1
        case 3: return 2 * p - 1
        default: return sin(2 * .pi * p)
        }
    }
}

// MARK: - Audio engine

final class SynthState {
    // Written from the UI thread, read from the render thread. Plain doubles
    // are fine here: torn reads are not possible on arm64/x86_64 for 64-bit values.
    var targetFrequency: Double = 440
    var targetAmplitude: Double = 0
    var waveCode: Int = 0
    var volume: Double = 0.5

    // Render-thread only
    var phase: Double = 0
    var frequency: Double = 440
    var amplitude: Double = 0
}

final class ToneEngine {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode!
    let state = SynthState()
    private(set) var sampleRate: Double = 44100

    init() {
        let output = engine.outputNode.inputFormat(forBus: 0)
        sampleRate = output.sampleRate > 0 ? output.sampleRate : 44100
        let sr = sampleRate
        let st = state
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!

        source = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            let freqSmooth = 1 - exp(-1 / (0.03 * sr))   // ~30 ms glide
            let ampSmooth = 1 - exp(-1 / (0.008 * sr))   // ~8 ms fade (no clicks)
            let code = st.waveCode
            let targetF = st.targetFrequency
            let targetA = st.targetAmplitude * st.volume
            for frame in 0..<Int(frameCount) {
                st.frequency += (targetF - st.frequency) * freqSmooth
                st.amplitude += (targetA - st.amplitude) * ampSmooth
                var s = Waveform.sample(code: code, phase: st.phase)
                if code == 1 || code == 3 { s *= 0.6 } // perceived-loudness balance
                let v = Float(s * st.amplitude)
                for b in buffers {
                    b.mData!.assumingMemoryBound(to: Float.self)[frame] = v
                }
                st.phase += st.frequency / sr
                if st.phase >= 1 { st.phase -= floor(st.phase) }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 1
    }

    func start() {
        if !engine.isRunning { try? engine.start() }
    }
}

// MARK: - Notes

struct Note: Identifiable, Hashable {
    let midi: Int
    var id: Int { midi }
    static let names = ["Dó", "Dó♯", "Ré", "Ré♯", "Mi", "Fá", "Fá♯", "Sol", "Sol♯", "Lá", "Lá♯", "Si"]
    static let letters = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    var octave: Int { midi / 12 - 1 }
    var name: String { "\(Note.names[midi % 12])\(octave)" }
    var letter: String { "\(Note.letters[midi % 12])\(octave)" }
    var frequency: Double { 440 * pow(2, Double(midi - 69) / 12) }
    static let all: [Note] = (12...119).map { Note(midi: $0) } // C0 ... B8

    static func nearest(to f: Double) -> (Note, cents: Double) {
        let m = 69 + 12 * log2(max(f, 1) / 440)
        let r = Int(m.rounded())
        let clamped = min(max(r, 0), 127)
        return (Note(midi: clamped), (m - Double(clamped)) * 100)
    }
}

// MARK: - Saved harmonics (Chladni)

struct SavedTone: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var frequency: Double
    var waveform: String
    var notes: String = ""
    var date = Date()
}

final class SavedStore: ObservableObject {
    private let key = "savedHarmonics.v1"
    @Published var items: [SavedTone] = [] { didSet { persist() } }

    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let v = try? JSONDecoder().decode([SavedTone].self, from: d) {
            items = v
        }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: key) }
    }

    func add(frequency: Double, waveform: Waveform) {
        let n = items.count + 1
        items.append(SavedTone(name: "Harmônico \(n)", frequency: frequency, waveform: waveform.rawValue))
        sortByFrequency()
    }

    func sortByFrequency() { items.sort { $0.frequency < $1.frequency } }

    func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.commaSeparatedText]
        panel.nameFieldStringValue = "harmonicos-chladni.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let df = ISO8601DateFormatter()
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var csv = "nome;frequencia_hz;nota;onda;observacoes;data\n"
        for t in items {
            let (note, cents) = Note.nearest(to: t.frequency)
            let fr = String(format: "%.2f", t.frequency).replacingOccurrences(of: ".", with: ",")
            csv += [q(t.name), fr, q("\(note.name) \(cents >= 0 ? "+" : "")\(Int(cents.rounded()))¢"),
                    q(t.waveform), q(t.notes), df.string(from: t.date)].joined(separator: ";") + "\n"
        }
        // BOM so Excel opens accents correctly
        try? ("\u{FEFF}" + csv).data(using: .utf8)?.write(to: url)
    }

    func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.commaSeparatedText, UTType.plainText]
        guard panel.runModal() == .OK, let url = panel.url,
              var text = try? String(contentsOf: url, encoding: .utf8) else { return }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var added: [SavedTone] = []
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let cols = parseCSVLine(String(line))
            guard cols.count >= 2,
                  let f = Double(cols[1].replacingOccurrences(of: ",", with: ".")) else { continue }
            added.append(SavedTone(name: cols[0], frequency: f,
                                   waveform: cols.count > 3 ? cols[3] : Waveform.sine.rawValue,
                                   notes: cols.count > 4 ? cols[4] : ""))
        }
        items.append(contentsOf: added)
        sortByFrequency()
    }

    private func parseCSVLine(_ s: String) -> [String] {
        var out: [String] = [], cur = "", inQ = false
        var it = Array(s), i = 0
        while i < it.count {
            let c = it[i]
            if inQ {
                if c == "\"" {
                    if i + 1 < it.count && it[i + 1] == "\"" { cur.append("\""); i += 1 } else { inQ = false }
                } else { cur.append(c) }
            } else if c == "\"" { inQ = true }
            else if c == ";" { out.append(cur); cur = "" }
            else { cur.append(c) }
            i += 1
        }
        out.append(cur)
        it = []
        return out
    }
}

// MARK: - View model

final class ToneModel: ObservableObject {
    static let minF = 1.0, maxF = 20000.0
    let audio = ToneEngine()

    @Published var frequency: Double = 440 { didSet { audio.state.targetFrequency = frequency } }
    @Published var waveform: Waveform = .sine { didSet { audio.state.waveCode = waveform.code } }
    @Published var volume: Double = 0.5 { didSet { audio.state.volume = volume * volume } }
    @Published var isPlaying = false {
        didSet {
            if isPlaying { audio.start() }
            audio.state.targetAmplitude = isPlaying ? 1 : 0
        }
    }

    init() {
        audio.state.volume = volume * volume
    }

    /// Slider position 0...1 mapped logarithmically to 1...20000 Hz
    var sliderPosition: Double {
        get { log(frequency / Self.minF) / log(Self.maxF / Self.minF) }
        set {
            let f = Self.minF * pow(Self.maxF / Self.minF, newValue)
            frequency = f < 100 ? (f * 10).rounded() / 10 : f.rounded()
        }
    }

    func setFrequency(_ f: Double) {
        frequency = min(max(f, Self.minF), Self.maxF)
    }

    func nudge(semitones: Double) {
        setFrequency((frequency * pow(2, semitones / 12) * 100).rounded() / 100)
    }

    // MARK: WAV export
    func exportWAV(seconds: Double) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.wav]
        let fStr = frequency == frequency.rounded() ? String(Int(frequency)) : String(format: "%.1f", frequency)
        panel.nameFieldStringValue = "tom-\(fStr)Hz-\(waveform.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")).wav"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let sr = 44100.0
        let n = Int(seconds * sr)
        let code = waveform.code
        let f = frequency
        let fade = Int(0.01 * sr)
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        let dataSize = UInt32(n * 2)
        data.append("RIFF".data(using: .ascii)!); u32(36 + dataSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1)
        u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
        data.append("data".data(using: .ascii)!); u32(dataSize)
        var samples = [Int16](repeating: 0, count: n)
        var phase = 0.0
        let amp = 0.8 * ((code == 1 || code == 3) ? 0.6 : 1)
        for i in 0..<n {
            var env = 1.0
            if i < fade { env = Double(i) / Double(fade) }
            if i > n - fade { env = Double(n - i) / Double(fade) }
            samples[i] = Int16(Waveform.sample(code: code, phase: phase) * amp * env * 32767)
            phase += f / sr
            phase -= floor(phase)
        }
        samples.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        try? data.write(to: url)
    }
}

// MARK: - Views

struct Palette {
    static let bg = Color(red: 0.09, green: 0.10, blue: 0.13)
    static let card = Color(red: 0.13, green: 0.14, blue: 0.18)
    static let field = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let accent = Color(red: 0.25, green: 0.52, blue: 1.0)
    static let text = Color(white: 0.93)
    static let muted = Color(white: 0.6)
}

struct WaveformView: View {
    let waveform: Waveform
    let frequency: Double
    let playing: Bool

    var body: some View {
        TimelineView(.animation(paused: !playing)) { tl in
            Canvas { ctx, size in
                // grid
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: size.height / 2))
                grid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)

                // show between ~1 and ~8 cycles depending on frequency
                let cycles = min(8, max(1, 1 + log2(max(frequency, 1)) / 2))
                let t = tl.date.timeIntervalSinceReferenceDate
                let offset = playing ? (t * 0.5).truncatingRemainder(dividingBy: 1) : 0
                let code = waveform.code
                var path = Path()
                let steps = Int(size.width)
                for i in 0...steps {
                    let x = Double(i) / Double(steps)
                    var p = (x * cycles + offset).truncatingRemainder(dividingBy: 1)
                    if p < 0 { p += 1 }
                    let y = Waveform.sample(code: code, phase: p)
                    let pt = CGPoint(x: x * size.width, y: size.height / 2 - y * size.height * 0.38)
                    i == 0 ? path.move(to: pt) : path.addLine(to: pt)
                }
                ctx.stroke(path, with: .linearGradient(
                    Gradient(colors: [Palette.accent, Color(red: 0.55, green: 0.4, blue: 1)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            .opacity(playing ? 1 : 0.45)
        }
    }
}

struct Label2: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text)
    }
}

struct ContentView: View {
    @StateObject private var model = ToneModel()
    @StateObject private var store = SavedStore()
    @State private var freqText = "440"
    @State private var exportSeconds = 5.0
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Gerador de tons")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Palette.text)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                WaveformView(waveform: model.waveform, frequency: model.frequency, playing: model.isPlaying)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.field))
                    .overlay(alignment: .topTrailing) {
                        let (note, cents) = Note.nearest(to: model.frequency)
                        Text("\(note.name)  \(cents >= 0 ? "+" : "")\(Int(cents.rounded())) ¢")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .padding(8)
                    }

                // Frequency
                VStack(alignment: .leading, spacing: 8) {
                    Label2(text: "Hertz")
                    Slider(value: Binding(get: { model.sliderPosition },
                                          set: { model.sliderPosition = $0 }), in: 0...1)
                        .tint(Palette.accent)
                    HStack(spacing: 8) {
                        stepButton("−½", help: "Descer um semitom") { model.nudge(semitones: -1) }
                        stepButton("−1", help: "−1 Hz") { model.setFrequency(model.frequency - 1) }
                        stepButton("−.1", help: "−0,1 Hz (ajuste fino)") { model.setFrequency(((model.frequency - 0.1) * 10).rounded() / 10) }
                        TextField("", text: $freqText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.field))
                            .focused($fieldFocused)
                            .onSubmit(commitText)
                        Text("Hz").foregroundStyle(Palette.muted)
                        stepButton("+.1", help: "+0,1 Hz (ajuste fino)") { model.setFrequency(((model.frequency + 0.1) * 10).rounded() / 10) }
                        stepButton("+1", help: "+1 Hz") { model.setFrequency(model.frequency + 1) }
                        stepButton("+½", help: "Subir um semitom") { model.nudge(semitones: 1) }
                    }
                }

                // Oscillator + note
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label2(text: "Oscilador")
                        Picker("", selection: $model.waveform) {
                            ForEach(Waveform.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label2(text: "Nota")
                        Menu(Note.nearest(to: model.frequency).0.name) {
                            ForEach(0..<9) { octave in
                                Menu("Oitava \(octave)") {
                                    ForEach(Note.all.filter { $0.octave == octave }) { n in
                                        Button("\(n.name) (\(n.letter)) – \(String(format: "%.2f", n.frequency)) Hz") {
                                            model.setFrequency((n.frequency * 100).rounded() / 100)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: 120)
                }

                // Volume
                VStack(alignment: .leading, spacing: 8) {
                    Label2(text: "Volume")
                    HStack {
                        Image(systemName: "speaker.fill").foregroundStyle(Palette.muted)
                        Slider(value: $model.volume, in: 0...1).tint(Palette.accent)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(Palette.muted)
                    }
                }

                // Play
                HStack {
                    Spacer()
                    Button { model.isPlaying.toggle() } label: {
                        Image(systemName: model.isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 44)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accent))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.space, modifiers: [])
                    .help("Iniciar / parar (espaço)")
                    Spacer()
                }

                // Download + save
                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        store.add(frequency: model.frequency, waveform: model.waveform)
                    } label: {
                        Label("Salvar harmônico", systemImage: "bookmark.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Palette.accent.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("s", modifiers: .command)
                    .help("Salvar a frequência atual (⌘S)")
                    Picker("", selection: $exportSeconds) {
                        Text("1 s").tag(1.0); Text("5 s").tag(5.0)
                        Text("10 s").tag(10.0); Text("30 s").tag(30.0); Text("60 s").tag(60.0)
                    }
                    .labelsHidden().frame(width: 80)
                    Button {
                        model.exportWAV(seconds: exportSeconds)
                    } label: {
                        Label("Baixar .wav", systemImage: "arrow.down.circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.28)))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }

                Text("Gere tons de 1 a 20000 Hz com ondas senoidais, quadradas, triangulares e dente de serra. Espaço inicia/para · ↑/↓ semitom · ←/→ 1 Hz (⇧ = 0,1 Hz) · ⌘S salva o harmônico.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(width: 500)
            Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1)
            SavedPanel(store: store, model: model)
                .frame(minWidth: 300, maxWidth: .infinity)
            }
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 820, minHeight: 680)
        .onChange(of: model.frequency) { _, f in
            if !fieldFocused { freqText = format(f) }
        }
        .onChange(of: fieldFocused) { _, focused in
            if !focused { commitText() }
        }
        .background(KeyHandler(model: model, isEditing: { fieldFocused }))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
    }

    private func stepButton(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.text)
            .frame(width: 36, height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.card))
            .help(help)
    }

    private func commitText() {
        let cleaned = freqText.replacingOccurrences(of: ",", with: ".")
        if let v = Double(cleaned) { model.setFrequency(v) }
        freqText = format(model.frequency)
    }

    private func format(_ f: Double) -> String {
        f == f.rounded() ? String(Int(f)) : String(format: "%.2f", f)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
    }
}

// MARK: - Saved panel

struct SavedPanel: View {
    @ObservedObject var store: SavedStore
    @ObservedObject var model: ToneModel
    @State private var editing: SavedTone.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Harmônicos salvos")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.text)
                Spacer()
                Text("\(store.items.count)").font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path").font(.system(size: 28)).foregroundStyle(Palette.muted)
                    Text("Ajuste a frequência até a placa formar uma figura nítida e clique em “Salvar harmônico” (⌘S).")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach($store.items) { $item in
                            row($item)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                smallButton("Exportar CSV", "square.and.arrow.up") { store.exportCSV() }
                    .disabled(store.items.isEmpty)
                smallButton("Importar", "square.and.arrow.down") { store.importCSV() }
                Spacer()
                smallButton("Limpar", "trash") {
                    let a = NSAlert()
                    a.messageText = "Apagar todos os harmônicos salvos?"
                    a.addButton(withTitle: "Apagar"); a.addButton(withTitle: "Cancelar")
                    if a.runModal() == .alertFirstButtonReturn { store.items.removeAll() }
                }
                .disabled(store.items.isEmpty)
            }
        }
        .padding(20)
        .background(Palette.card.opacity(0.5))
    }

    private func row(_ item: Binding<SavedTone>) -> some View {
        let t = item.wrappedValue
        let active = model.isPlaying && abs(model.frequency - t.frequency) < 0.001
        let (note, cents) = Note.nearest(to: t.frequency)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    if active { model.isPlaying = false; return }
                    model.setFrequency(t.frequency)
                    if let w = Waveform(rawValue: t.waveform) { model.waveform = w }
                    model.isPlaying = true
                } label: {
                    Image(systemName: active ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(active ? Color.orange : Palette.accent))
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Nome", text: item.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                    Text("\(String(format: "%.2f", t.frequency)) Hz · \(note.name) \(cents >= 0 ? "+" : "")\(Int(cents.rounded()))¢ · \(t.waveform)")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button {
                    item.wrappedValue.frequency = model.frequency
                    item.wrappedValue.waveform = model.waveform.rawValue
                    store.sortByFrequency()
                } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .buttonStyle(.plain).foregroundStyle(Palette.muted)
                .help("Substituir pela frequência atual (\(String(format: "%.2f", model.frequency)) Hz)")
                Button {
                    editing = editing == t.id ? nil : t.id
                } label: { Image(systemName: "note.text") }
                .buttonStyle(.plain).foregroundStyle(t.notes.isEmpty ? Palette.muted : Palette.accent)
                .help("Observações")
                Button {
                    store.items.removeAll { $0.id == t.id }
                } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Palette.muted)
                .help("Remover")
            }
            if editing == t.id {
                TextField("Observações (ex.: placa quadrada 30 cm, areia fina, 4 linhas nodais)", text: item.notes, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12)).foregroundStyle(Palette.text)
                    .lineLimit(2...5)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Palette.field))
            } else if !t.notes.isEmpty {
                Text(t.notes).font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(2)
                    .padding(.leading, 38)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(active ? Palette.accent.opacity(0.15) : Palette.field))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Palette.accent.opacity(0.6) : .clear))
    }

    private func smallButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.text)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.24)))
        }
        .buttonStyle(.plain)
    }
}

/// Arrow keys change a semitone when the text field isn't focused.
struct KeyHandler: NSViewRepresentable {
    let model: ToneModel
    let isEditing: () -> Bool

    final class Coordinator { var monitor: Any? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if isEditing() { return e }
            switch e.keyCode {
            case 126: model.nudge(semitones: 1); return nil   // up
            case 125: model.nudge(semitones: -1); return nil  // down
            case 124, 123:
                let step = e.modifierFlags.contains(.shift) ? 0.1 : 1.0
                let f = model.frequency + (e.keyCode == 124 ? step : -step)
                model.setFrequency((f * 10).rounded() / 10); return nil
            default: return e
            }
        }
        return NSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let m = coordinator.monitor { NSEvent.removeMonitor(m) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct GeradorDeTonsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup("Gerador de tons") { ContentView() }
            .windowResizability(.contentMinSize)
    }
}
