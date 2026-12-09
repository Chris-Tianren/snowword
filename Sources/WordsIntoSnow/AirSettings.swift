import Foundation

enum AirScheme: String, CaseIterable, Codable {
    case openPalm = "A · Open palm lifts"
    case bend = "B · Bend to lift"
    case pinch = "C · Pinch to write"
    case space = "D · Hold Space"
}

struct AirTuning: Codable, Equatable {
    // Optional storage lets version-one presets adopt the new defaults on decode.
    private var customArea: Bool?
    private var tolerancePercent: Double?
    var fullFrame: Bool {
        get { customArea != true }
        set { customArea = newValue ? nil : true }
    }
    var planeTolerance: Double {
        get { tolerancePercent ?? 6 }
        set { tolerancePercent = newValue == 6 ? nil : newValue }
    }
    var scheme = AirScheme.pinch
    var usesWritingPlane: Bool { scheme == .bend || scheme == .openPalm }
    var smoothing = true
    var mirror = true
    var interpolate = true
    var confidence = 0.42
    var activeWidth = 0.60
    var activeHeight = 0.55
    var sensitivityX = 1.0, sensitivityY = 1.0
    var offsetX = 0.0, offsetY = -0.04
    var minCutoff = 1.7, beta = 8.0, derivativeCutoff = 1.0
    var confirmTime = 0.065, liftTime = 0.0, maxGap = 0.20
    var pointingStraightness = 0.90, foldedReach = 0.82
    var sweepSpeed = 0.95
    var pinchDistance = 0.09, jump = 1.25
    var spacing = 2.3, minMove = 0.0

#if DEBUG
    struct Dial {
        let section: String, label: String, unit: String
        let key: WritableKeyPath<AirTuning, Double>
        let range: ClosedRange<Double>
        init(_ section: String, _ label: String, _ unit: String, _ key: WritableKeyPath<AirTuning, Double>, _ range: ClosedRange<Double>) {
            self.section = section
            self.label = label
            self.unit = unit
            self.key = key
            self.range = range
        }
    }
    static let dials = [
        Dial("Filter","Min cutoff","Hz",\.minCutoff,0.3...8), Dial("Filter","Beta","Hz/(画幅/s)",\.beta,0...30),
        Dial("Filter","Derivative cutoff","Hz",\.derivativeCutoff,0.2...8),
        Dial("Gesture","书写面距离容差","±%",\.planeTolerance,2...15),
        Dial("Gesture","落笔确认","s",\.confirmTime,0...0.25), Dial("Gesture","抬笔确认","s",\.liftTime,0...0.20),
        Dial("Gesture","置信度","0–1",\.confidence,0.15...0.95), Dial("Gesture","伸直率","弦/弧",\.pointingStraightness,0.70...0.995),
        Dial("Gesture","收指距离","掌长",\.foldedReach,0.35...1.20), Dial("Gesture","捏合距离","掌长",\.pinchDistance,0.035...0.10),
        Dial("Gesture","挥掌启动距离","×",\.sweepSpeed,0.20...3.0),
        Dial("Mapping","横向灵敏度","×",\.sensitivityX,0.5...2), Dial("Mapping","纵向灵敏度","×",\.sensitivityY,0.5...2),
        Dial("Mapping","区域最大宽","画幅比",\.activeWidth,0.25...1), Dial("Mapping","区域最大高","画幅比",\.activeHeight,0.25...1),
        Dial("Mapping","水平偏移","画幅比",\.offsetX,-0.35...0.35), Dial("Mapping","垂直偏移","画幅比",\.offsetY,-0.35...0.35),
        Dial("Stroke","采样间距","pt",\.spacing,1...15), Dial("Stroke","最小位移","pt",\.minMove,0...12),
        Dial("Stroke","最大跳跃","掌长/帧",\.jump,0.4...3), Dial("Stroke","追踪超时","s",\.maxGap,0.08...0.40)
    ]
    static var experiments: [(String, Self)] {
        let balanced = Self()
        var stable = balanced, fast = balanced
        stable.minCutoff = 1
        stable.beta = 5
        stable.confirmTime = 0.10
        fast.minCutoff = 3
        fast.beta = 12
        fast.confirmTime = 0.035
        return [("Stability First", stable), ("Balanced", balanced), ("Responsiveness First", fast)]
    }
#endif
}

#if DEBUG
struct AirPresetStore {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    struct File: Codable { let version: Int; let tuning: AirTuning }
    enum Invalid: Error { case parameters }
    func export(_ tuning: AirTuning) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(version: 3, tuning: tuning))
    }
    func parse(_ data: Data) throws -> AirTuning {
        try validatedPreset(from: data).tuning
    }

    private func validatedPreset(from data: Data) throws -> File {
        guard data.count <= 32768 else { throw Invalid.parameters }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard (1...3).contains(file.version) else { throw Invalid.parameters }
        var tuning = file.tuning
        if file.version < 3 {
            guard (0.10...0.80).contains(tuning.pinchDistance) else { throw Invalid.parameters }
            let oldDefault = file.version == 1 ? 0.34 : 0.17
            tuning.pinchDistance = min(0.10,max(0.035,AirTuning().pinchDistance * (tuning.pinchDistance / oldDefault)))
        }
        guard AirTuning.dials.allSatisfy({ $0.range.contains(tuning[keyPath: $0.key]) }) else { throw Invalid.parameters }
        return File(version: file.version, tuning: tuning)
    }
    var current: AirTuning {
        guard let data = defaults.data(forKey: "AirLab.current"),
              let preset = try? validatedPreset(from: data) else { return AirTuning() }
        var tuning = preset.tuning
        if preset.version == 1 { tuning.scheme = .pinch }
        return tuning
    }
    func saveCurrent(_ tuning: AirTuning) throws { defaults.set(try export(tuning), forKey: "AirLab.current") }
    var named: [String: Data] { defaults.dictionary(forKey: "AirLab.presets") as? [String: Data] ?? [:] }
    func save(_ name: String, tuning: AirTuning) throws {
        var all = named
        all[name] = try export(tuning)
        defaults.set(all, forKey: "AirLab.presets")
    }
}
#endif
