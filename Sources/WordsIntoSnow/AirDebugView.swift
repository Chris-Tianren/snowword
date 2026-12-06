#if DEBUG
import AppKit

private final class LabPage: NSView { override var isFlipped: Bool { true } }

private final class LabAction: NSButton {
    var perform: (() -> Void)?
    @objc func invoke() { perform?() }
}

final class AirDebugView: NSVisualEffectView {
    private let store = AirPresetStore()
    private var tuning: AirTuning
    private var layers: AirLayers
    private let changed: (AirTuning) -> Void
    private let visibility: (AirLayers) -> Void
    private let tabs = NSPopUpButton()
    private let scroll = NSScrollView()
    private let page = LabPage()
    private let stats = NSTextField(labelWithString: "等待摄像头数据…")
    private let live = NSTextField(labelWithString: "等待摄像头数据…")
    private let notice = NSTextField(labelWithString: "")
    private let name = NSTextField()
    private var row: CGFloat = 4
    private var labels: [Int: NSTextField] = [:]
    private var lastDisplay = 0.0
    private var rateStart: (time: Double, renders: Int)?
    private var fps: Double?
    private var dragOrigin: CGPoint?

    init(frame: CGRect, tuning: AirTuning, layers: AirLayers, changed: @escaping (AirTuning) -> Void,
         visibility: @escaping (AirLayers) -> Void, close: @escaping () -> Void) {
        self.tuning = tuning
        self.layers = layers
        self.changed = changed
        self.visibility = visibility
        super.init(frame: frame)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        let title = NSTextField(labelWithString: "Air Drawing Lab")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.frame = CGRect(x: 14,y: bounds.height-35,width: 190,height: 22)
        addSubview(title)
        let dismiss = LabAction(title: "关闭", target: nil, action: nil)
        dismiss.perform = close
        dismiss.target = dismiss
        dismiss.action = #selector(LabAction.invoke)
        dismiss.frame = CGRect(x: bounds.width-66,y: bounds.height-39,width: 58,height: 28)
        addSubview(dismiss)
        tabs.addItems(withTitles: ["Performance","Filter","Gesture","Mapping","Stroke","Layers","Presets"])
        tabs.target = self
        tabs.action = #selector(build)
        tabs.frame = CGRect(x: 10,y: bounds.height-71,width: bounds.width-20,height: 27)
        addSubview(tabs)
        scroll.frame = CGRect(x: 8,y: 27,width: bounds.width-16,height: bounds.height-104)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = page
        addSubview(scroll)
        notice.font = .systemFont(ofSize: 11)
        notice.frame = CGRect(x: 12,y: 5,width: bounds.width-24,height: 19)
        addSubview(notice)
        stats.font = .monospacedSystemFont(ofSize: 11,weight: .regular)
        stats.maximumNumberOfLines = 0
        stats.lineBreakMode = .byWordWrapping
        live.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        live.maximumNumberOfLines = 0
        build()
    }
    required init?(coder: NSCoder) { nil }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if p.y > bounds.height-42 { dragOrigin = p }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let dragOrigin, let parent = superview else { return }
        let p = parent.convert(event.locationInWindow, from: nil)
        setFrameOrigin(CGPoint(x: max(0,min(parent.bounds.width-frame.width,p.x-dragOrigin.x)),
                               y: max(0,min(parent.bounds.height-frame.height,p.y-dragOrigin.y))))
    }
    override func mouseUp(with event: NSEvent) { dragOrigin = nil }

    private var width: CGFloat { scroll.bounds.width-20 }
    private func add(_ view: NSView, height: CGFloat = 25) {
        view.frame = CGRect(x: 4,y: row,width: width,height: height)
        page.addSubview(view)
        row += height+5
    }
    private func caption(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        add(label,height: 38)
    }
    private func button(_ text: String, check: Bool? = nil, _ action: @escaping () -> Void) {
        let b = LabAction(title: text, target: nil, action: nil)
        if let check { b.setButtonType(.switch); b.state = check ? .on : .off }
        else { b.bezelStyle = .rounded }
        b.target = b
        b.action = #selector(LabAction.invoke)
        b.perform = action
        add(b)
    }
    private func toggle(_ text: String, _ key: WritableKeyPath<AirTuning,Bool>) {
        button(text, check: tuning[keyPath: key]) { [weak self] in
            guard let self else { return }
            self.tuning[keyPath: key].toggle()
            self.changed(self.tuning)
        }
    }
    private func replace(_ value: AirTuning, message: String) {
        tuning = value
        changed(value)
        build()
        notice.stringValue = message
    }
    @objc private func build() {
        page.subviews.forEach { $0.removeFromSuperview() }
        row = 4
        labels = [:]
        notice.stringValue = ""
        let section = tabs.titleOfSelectedItem ?? ""
        switch section {
        case "Performance":
            add(stats,height: 240)
            caption("延迟从相机样本 PTS 到雪面 Metal 命令提交。空闲雪面按需渲染。")
        case "Filter": toggle("启用 One Euro 滤波", \.smoothing)
        case "Gesture":
            let schemes = NSPopUpButton()
            schemes.addItems(withTitles: AirScheme.allCases.map(\.rawValue))
            schemes.selectItem(withTitle: tuning.scheme.rawValue)
            schemes.target = self
            schemes.action = #selector(schemeChanged(_:))
            add(schemes)
        case "Mapping":
            toggle("全屏书写（捏合时预留边缘）", \.fullFrame)
            toggle("镜像映射与预览", \.mirror)
            caption("自定义活动区和灵敏度在关闭全屏映射后生效。")
        case "Stroke": toggle("在有效采样之间插值", \.interpolate)
        case "Layers":
            for (title,key): (String,WritableKeyPath<AirLayers,Bool>) in [
                ("显示全屏摄像头底图",\.camera),("放大活动区，与雪面落点对齐",\.aligned),
                ("骨骼与关键点",\.skeleton),("原始指尖（橙色）",\.raw),("滤波位置（青色）",\.filtered),
                ("原始映射轨迹",\.rawTrace),("滤波轨迹",\.filteredTrace),("落笔 / 抬笔",\.state),("有效活动区域",\.region)
            ] {
                button(title,check: layers[keyPath: key]) { [weak self] in
                    guard let self else { return }
                    self.layers[keyPath: key].toggle()
                    self.visibility(self.layers)
                }
            }
            caption("底图可见度（5%–65%）")
            add(NSSlider(value: layers.opacity,minValue: 0.05,maxValue: 0.65,target: self,action: #selector(opacity(_:))))
        case "Presets": presets()
        default: break
        }
        if section == "Gesture" || section == "Mapping" { add(live,height: 58) }
        for (index,dial) in AirTuning.dials.enumerated() where dial.section == section {
            let label = NSTextField(labelWithString: "")
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            labels[index] = label
            updateLabel(index)
            add(label,height: 18)
            let slider = NSSlider(value: tuning[keyPath: dial.key],minValue: dial.range.lowerBound,
                                  maxValue: dial.range.upperBound,target: self,action: #selector(slid(_:)))
            slider.tag = index
            slider.isContinuous = true
            slider.isEnabled = dial.key != \.planeTolerance || tuning.usesWritingPlane
            slider.setAccessibilityLabel(dial.label)
            add(slider,height: 19)
        }
        page.setFrameSize(CGSize(width: width+8,height: max(row,scroll.bounds.height)))
        page.scroll(.zero)
    }

    @objc private func opacity(_ slider: NSSlider) { layers.opacity = slider.doubleValue; visibility(layers) }
    private func updateLabel(_ i: Int) {
        let d = AirTuning.dials[i]
        labels[i]?.stringValue = String(format: "%@   %.3g %@   [%.3g…%.3g]", d.label,tuning[keyPath: d.key],d.unit,d.range.lowerBound,d.range.upperBound)
    }
    @objc private func slid(_ slider: NSSlider) {
        let i = slider.tag
        tuning[keyPath: AirTuning.dials[i].key] = slider.doubleValue
        updateLabel(i)
        changed(tuning)
    }
    @objc private func schemeChanged(_ menu: NSPopUpButton) {
        guard let scheme = AirScheme(rawValue: menu.titleOfSelectedItem ?? "") else { return }
        tuning.scheme = scheme
        changed(tuning)
        build()
        window?.makeFirstResponder(window?.contentView)
    }
    private func presets() {
        let choices = NSPopUpButton()
        choices.addItem(withTitle: "选择实验配置…")
        for (title,t) in AirTuning.experiments {
            choices.addItem(withTitle: title)
            choices.lastItem?.representedObject = try? store.export(t)
        }
        for (title,data) in store.named.sorted(by: { $0.key < $1.key }) {
            choices.addItem(withTitle: "自定义 · " + title)
            choices.lastItem?.representedObject = data
        }
        choices.target = self
        choices.action = #selector(loadPreset(_:))
        add(choices)
        button("保存为下次启动参数") { [weak self] in
            guard let self else { return }
            do { try self.store.saveCurrent(self.tuning); self.notice.stringValue = "已保存下次使用的参数" }
            catch { self.notice.stringValue = "保存失败" }
        }
        name.placeholderString = "自定义预设名称"
        add(name)
        button("保存 / 更新同名预设") { [weak self] in
            guard let self else { return }
            let title = self.name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 60 else { self.notice.stringValue = "请输入 1–60 字的名称"; return }
            do { try self.store.save(title,tuning: self.tuning); self.build(); self.notice.stringValue = "已保存 · " + title }
            catch { self.notice.stringValue = "保存失败" }
        }
        button("复制参数 JSON") { [weak self] in
            guard let self, let data = try? self.store.export(self.tuning), let text = String(data: data,encoding: .utf8) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text,forType: .string)
            self.notice.stringValue = "JSON 已复制"
        }
        button("从剪贴板导入 JSON") { [weak self] in
            guard let self else { return }
            guard let text = NSPasteboard.general.string(forType: .string), let value = try? self.store.parse(Data(text.utf8))
            else { self.notice.stringValue = "格式、版本或参数范围无效"; return }
            self.replace(value,message: "已应用导入参数")
        }
        button("恢复默认参数") { [weak self] in self?.replace(AirTuning(),message: "已应用默认值") }
    }
    @objc private func loadPreset(_ choices: NSPopUpButton) {
        guard let data = choices.selectedItem?.representedObject as? Data, let value = try? store.parse(data) else { return }
        replace(value,message: "已应用 · " + (choices.titleOfSelectedItem ?? ""))
    }

    func update(frame: AirFrame, gesture: AirGesture, canvas: SnowfieldCanvas, received: Double, plane: AirWritingPlane) {
        let now = ProcessInfo.processInfo.systemUptime
        if rateStart == nil { rateStart = (now,canvas.renderedFrames) }
        if let start = rateStart, now-start.time >= 1 {
            fps = Double(canvas.renderedFrames-start.renders)/(now-start.time)
            rateStart = (now,canvas.renderedFrames)
        }
        guard now-lastDisplay > 0.15 else { return }
        lastDisplay = now
        func n(_ v: Double?) -> String { v.map { String(format: "%.1f",$0) } ?? "—" }
        func xy(_ p: CGPoint?) -> String { p.map { String(format: "%.3f, %.3f",$0.x,$0.y) } ?? "—" }
        let m = frame.metrics
        let tip = (gesture.hand ?? frame.hands.first)?.joints[.indexTip]
        let recent = now-(canvas.lastSubmitTime ?? 0) < 1
        let distance = plane.relativeDistance.map { n($0*100) + "%" } ?? "—"
        let controlReading = gesture.tuning.usesWritingPlane
            ? "相对距离 " + distance + "    " + String(describing: plane.state)
            : "两指间距 " + n(gesture.pinchRatio.map { $0*100 }) + "% 掌长"
        let control = gesture.eraserFootprint != nil ? "掌心" : (gesture.tuning.scheme == .pinch ? "捏合中点" : "食指")
        live.stringValue = gesture.intent.rawValue + " → " + gesture.state.rawValue + "   " + n(gesture.transitionTime.map { $0*1000 }) + " ms\n"
            + xy(tip?.position) + " → " + xy(gesture.mapped) + "\n" + controlReading
        stats.stringValue = [
            "Camera  " + n(m.cameraFPS) + " FPS     Vision  " + n(m.visionFPS) + " FPS",
            "Vision  " + n(m.inferenceMS) + " ms      Metal  " + n(fps) + " FPS",
            "样本 → Metal 提交   " + n(recent ? canvas.sampleToSubmitMS : nil) + " ms",
            "制作底图 " + n(m.previewMS) + " ms   等待主线程 " + n(frame.analysisFinished.map { (received-$0)*1000 }) + " ms",
            "主线程输入处理 " + n((now-received)*1000) + " ms",
            "系统丢帧 " + String(m.systemDrops) + "    最新帧替换 " + String(m.replaced),
            "等待识别 " + String(m.pending) + " / 1（结果交付时）",
            gesture.tuning.scheme.rawValue + "    控制点 " + (gesture.position == nil ? "—" : control),
            controlReading,
            "意图 " + gesture.intent.rawValue + "    状态 " + gesture.state.rawValue,
            "写入 " + (gesture.writing ? "↓" : "↑") + "    最近切换 " + n(gesture.transitionTime.map { $0*1000 }) + " ms",
            "最近中断  " + (gesture.lastInterruption ?? "—"),
            "食指置信度  " + n(tip.map { Double($0.confidence) }),
            "Vision    " + xy(tip?.position), "Mapped    " + xy(gesture.mapped),
            "Filtered  " + xy(gesture.position)
        ].joined(separator: "\n")
    }
}
#endif
