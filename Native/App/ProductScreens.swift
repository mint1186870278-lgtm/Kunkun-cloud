import CoreText
import KunkunCore
import SwiftUI

enum ProductLanguage: String {
    case english, chinese
    var locale: Locale { Locale(identifier: self == .chinese ? "zh_CN" : "en_GB") }
    func text(_ english: String, _ chinese: String) -> String { self == .chinese ? chinese : english }
}

enum ProductStyle {
    static let paper = Color(red: 250 / 255, green: 250 / 255, blue: 249 / 255)
    static let ink = Color(red: 28 / 255, green: 31 / 255, blue: 28 / 255)
    static let secondary = Color(red: 99 / 255, green: 102 / 255, blue: 99 / 255)
    static let scrim = Color(red: 218 / 255, green: 218 / 255, blue: 215 / 255)
    static let line = Color(red: 194 / 255, green: 194 / 255, blue: 191 / 255)
    static let handle = Color(red: 201 / 255, green: 204 / 255, blue: 199 / 255)

    private static let fonts: [String: String] = {
        let keys = ["english-title", "dynapuff-semibold", "english-body", "english-medium", "english-bold",
                    "chinese-body", "chinese-medium", "chinese-bold"]
        var names: [String: String] = [:]
        for key in keys {
            guard let url = Bundle.main.url(forResource: key, withExtension: "ttf", subdirectory: "Fonts"),
                  let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let descriptor = descriptors.first,
                  let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            names[key] = name
        }
        return names
    }()

    static func fontName(_ language: ProductLanguage, _ role: String) -> String? {
        switch (language, role) {
        case (.english, "title"): return fonts["english-title"]
        case (.english, "wordmark"): return fonts["dynapuff-semibold"]
        case (.chinese, "title"): return fonts["chinese-bold"]
        default: return fonts[language.rawValue + "-" + role]
        }
    }

    static func font(_ language: ProductLanguage, _ role: String = "body", _ size: CGFloat = 17,
                     relativeTo: Font.TextStyle = .body) -> Font {
        if let name = fontName(language, role) {
            return .custom(name, size: size, relativeTo: relativeTo)
        }
        return .system(size: size, weight: (role == "title" || role == "bold") ? .bold : role == "medium" ? .medium : .regular)
    }
}

struct ProductHeading: View {
    private static let size: CGFloat = 35
    private static let englishLineInsetAtDefaultSize: CGFloat = {
        guard let name = ProductStyle.fontName(.english, "title") else { return 0 }
        let font = CTFontCreateWithName(name as CFString, ProductHeading.size, nil)
        let naturalHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        return (44.8 - naturalHeight) / 2
    }()

    @ScaledMetric(relativeTo: .largeTitle) private var englishLineInset = ProductHeading.englishLineInsetAtDefaultSize
    let title: String
    let language: ProductLanguage

    var body: some View {
        let inset = language == .english ? englishLineInset : 0
        Text(title)
            .font(ProductStyle.font(language, "title", Self.size, relativeTo: .largeTitle))
            .lineSpacing(2 * inset)
            .padding(.vertical, inset)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ProductHome: View {
    @AppStorage("product-language") private var savedLanguage = ""
    @State private var demo = ProcessInfo.processInfo.arguments.contains("-product-ui-mock")
    @State private var showHarness = false

    private var language: ProductLanguage {
        if ProcessInfo.processInfo.arguments.contains("-product-ui-zh") { return .chinese }
        if ProcessInfo.processInfo.arguments.contains("-product-ui-en") { return .english }
        return ProductLanguage(rawValue: savedLanguage)
            ?? (Locale.current.identifier.hasPrefix("zh") ? .chinese : .english)
    }

    var body: some View {
        ProductRoot(demo: demo, language: language, mode: $demo, localization: $savedLanguage,
                    showHarness: $showHarness)
            .id(demo)
            .preferredColorScheme(.light)
            .sheet(isPresented: $showHarness) { ScreenTimeHarness() }
    }
}

private struct ProductRoot: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var flow: ProductFlow
    @State private var showControls = false
    let language: ProductLanguage
    @Binding var mode: Bool
    @Binding var localization: String
    @Binding var showHarness: Bool

    init(demo: Bool, language: ProductLanguage, mode: Binding<Bool>, localization: Binding<String>,
         showHarness: Binding<Bool>) {
        self.language = language
        _mode = mode
        _localization = localization
        _showHarness = showHarness
        _flow = StateObject(wrappedValue: ProductFlow(demo: demo,
            testing: ProcessInfo.processInfo.arguments.contains("-product-ui-test")))
    }

    var body: some View {
        ZStack {
            (flow.page == .welcome || flow.page == .bedtime ? Color.white : ProductStyle.paper)
                .ignoresSafeArea()
            page.id(flow.page).transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: flow.page)
        .foregroundStyle(ProductStyle.ink)
        .overlay(alignment: .topTrailing) { controls.padding(.trailing, 17) }
        .overlay(alignment: .topLeading) {
            if flow.demo {
                Text(demoStatus)
                    .font(ProductStyle.font(language, "medium", 12, relativeTo: .caption))
                    .foregroundStyle(ProductStyle.secondary)
                    .padding(.horizontal, 16).padding(.top, 12).accessibilityIdentifier("demoStatus")
                    .allowsHitTesting(false)
            }
        }
        .task { await flow.observeDevice() }
        .task(id: BoundaryTask(phase: phase, schedule: flow.savedPlan)) {
            if phase == .active { await flow.refreshAtSystemBoundaries() }
        }
        .alert(item: $flow.message) { message in
            Alert(title: Text(language.text("Kunkun", "困困云")),
                  message: Text(messageText(message)), dismissButton: .default(Text(language.text("OK", "好"))))
        }
        .confirmationDialog(language.text("Controls", "控制选项"), isPresented: $showControls) {
            controlActions
        }
    }

    private struct BoundaryTask: Equatable {
        let phase: ScenePhase
        let schedule: KunkunCore.SleepSchedule?
    }

    private var demoStatus: String {
        switch flow.restriction {
        case .restricted: language.text("Mock demo · Restricted", "模拟演示 · 限制中")
        case .temporarilyUnlocked: language.text("Mock demo · Temporarily unlocked", "模拟演示 · 临时放行")
        case .unrestricted: language.text("Mock demo · Unrestricted", "模拟演示 · 未限制")
        default: language.text("Mock demo", "模拟演示")
        }
    }

    @ViewBuilder private var page: some View {
        switch flow.page {
        case .welcome:
            hero(primary: language.text("Get started", "开始"), id: "start", action: flow.begin)
        case .connect, .finding, .connected:
            connection
        case .bedtime:
            hero(primary: language.text("Set bedtime", "设定睡觉时间"), id: "setBedtime", action: flow.setBedtime)
        case .wake:
            hero(primary: language.text("Set wake-up time", "设定起床时间"), id: "setWake") {
                Task { await flow.saveSchedule() }
            }
        case .monitoring:
            hero(primary: language.text("Edit bedtime", "修改睡觉时间"), id: "editBedtime", outlined: true, action: flow.edit)
        case .reminder, .secondReminder:
            hero(primary: language.text("Good night", "晚安"), id: "goodNight",
                 secondary: (language.text("5 more minutes", "再等五分钟"), flow.snooze), action: flow.dismissReminder)
        case .snoozed:
            hero(primary: language.text("Good night", "晚安"), id: "goodNight", bottomSpace: 86, action: flow.dismissReminder)
        case .disconnected:
            hero(primary: language.text("Reconnect", "重新连接"), id: "reconnect", action: flow.connectAgain)
        case .report:
            if let report = flow.report {
                ProductReport(report: report, language: language, close: flow.dismissReminder)
            }
        case .noData:
            hero(primary: language.text("See you tonight", "今晚见"), id: "closeReport", action: flow.dismissReminder)
        }
    }

    private func hero(primary: String, id: String, outlined: Bool = false, bottomSpace: CGFloat = 50,
                      secondary: (String, () -> Void)? = nil, action: @escaping () -> Void) -> some View {
        ProductHero(language: language, contents: heroContents, time: flow.page == .bedtime ? $flow.bedtime : $flow.wakeTime,
                    primary: primary, id: id, outlined: outlined, bottomSpace: bottomSpace,
                    busy: flow.authorizing, secondary: secondary, action: action)
    }

    private var heroContents: HeroContents {
        switch flow.page {
        case .welcome:
            return .init(art: "welcome", width: 320, height: 300, artY: 142, titleY: 468, wordmark: true,
                         title: language.text("A little better\nsleep.", "今晚，\n睡个好觉。"),
                         subtitle: language.text("Your little bedtime companion.", "你的睡前小伙伴。"))
        case .bedtime:
            return .init(art: "drowsy", width: 308, height: 173, artY: 149.5, titleY: 354, wheel: true,
                         title: language.text("When shall we\ngo to sleep?", "我们几点\n睡觉呢？"))
        case .wake:
            return .init(art: "wake", width: 230, height: 165.3125, artY: 153, titleY: 354, wheel: true,
                         title: language.text("When shall we\nwake up?", "我们几点\n起床呢？"))
        case .monitoring:
            let scheduled = flow.savedPlan.map { String(format: "%02d:%02d", $0.bedtime.hour, $0.bedtime.minute) } ?? "—"
            let systemStopped = !flow.demo && !flow.hasSystemPlan
            return .init(art: "monitor", width: 320, height: 300, artY: 142, titleY: 498, subtitleY: 657,
                         title: language.text("I'll be here.", "我会陪着你。"),
                         subtitle: systemStopped ? language.text("Schedule saved · System stopped", "作息已保存 · 系统限制已停用")
                            : language.text("● Bedtime · \(scheduled)", "● 睡觉时间 · \(scheduled)"))
        case .reminder:
            return .init(art: "reminder", width: 320, height: 300, artY: 142, titleY: 468,
                         title: language.text("It's time\nfor bed.", "该睡觉啦。"),
                         subtitle: language.text("You've done enough today.", "今天已经很努力了。"))
        case .snoozed:
            let time = flow.deadline.map { $0.formatted(.dateTime.hour().minute().locale(language.locale)) } ?? "—"
            return .init(art: "snoozed", width: 320, height: 300, artY: 142, titleY: 468,
                         title: language.text("Five more\nminutes.", "再等五分钟。"),
                         subtitle: language.text("See you at \(time).", "\(time) 再见。"))
        case .secondReminder:
            return .init(art: "second", width: 320, height: 300, artY: 142, titleY: 490,
                         title: language.text("Ready now?", "现在可以睡了吗？"),
                         subtitle: language.text("Your five minutes are up.", "五分钟到啦。"))
        case .disconnected:
            return .init(art: "disconnect", width: 320, height: 280, artY: 155, titleY: 468,
                         title: language.text("Let's\nreconnect.", "重新连上吧。"),
                         subtitle: language.text("Device disconnected", "设备已断开"))
        default:
            return .init(art: "empty", width: 320, height: 230, artY: 205, titleY: 468,
                         title: language.text("A fresh start\ntonight.", "今晚再试试吧。"),
                         subtitle: language.text("No sleep data recorded", "昨晚未记录到睡眠数据"))
        }
    }

    private var connection: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Capsule().fill(ProductStyle.handle).frame(width: 44, height: 4).accessibilityHidden(true)
                        .padding(.bottom, 24)
                    Image(flow.page == .connected ? "connection-done" :
                          flow.page == .finding ? "connection-finding" : "connection-ready")
                        .resizable().scaledToFit().frame(width: 48, height: 48).accessibilityHidden(true)
                        .padding(.bottom, 24)
                    Text(connectionTitle)
                        .font(ProductStyle.font(language, "bold", 28, relativeTo: .title2))
                        .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 24)
                    ProductButton(title: connectionAction, id: flow.page == .connected ? "connectedContinue" : "connectDevice") {
                        if flow.page == .connected { flow.finishConnection() }
                        else { Task { await flow.connect() } }
                    }.disabled(flow.page == .finding)
                    if !flow.showConnection {
                        Button(language.text("Set up bedtime without a device", "先设定作息")) { flow.skipConnection() }
                            .font(ProductStyle.font(language, "body", 17)).buttonStyle(.plain)
                            .foregroundStyle(ProductStyle.secondary).frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: 337)
                .padding(.horizontal, 28).padding(.top, 19)
                .padding(.bottom, max(16, 50 - geometry.safeAreaInsets.bottom))
                .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxHeight: geometry.size.height)
            .background(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 32).fill(ProductStyle.paper)
                    .overlay(alignment: .bottom) { Rectangle().fill(ProductStyle.paper).frame(height: 32) }
                    .ignoresSafeArea(edges: .bottom)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .background { ProductStyle.scrim.ignoresSafeArea() }
        }
    }

    private var connectionTitle: String {
        switch flow.page {
        case .finding: language.text("Finding Kunkun...", "正在寻找困困云…")
        case .connected: language.text("We're connected!", "已连接")
        default: language.text("Connect Kunkun", "连接困困云")
        }
    }

    private var connectionAction: String {
        switch flow.page {
        case .finding: language.text("Searching...", "搜索中…")
        case .connected: language.text("Continue", "继续")
        default: language.text("Connect", "连接")
        }
    }

    private var controls: some View {
        Button { showControls = true } label: {
            Image(systemName: "ellipsis").font(.system(size: 20, weight: .medium))
                .foregroundStyle(ProductStyle.ink).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("Controls", "控制选项")).accessibilityIdentifier("productControls")
        .disabled(flow.authorizing)
    }

    @ViewBuilder private var controlActions: some View {
            Button(flow.demo ? language.text("Use System", "使用系统模式") : language.text("Use Mock demo", "使用模拟演示")) {
                mode.toggle()
            }
            Button("English") { localization = ProductLanguage.english.rawValue }
            Button("简体中文") { localization = ProductLanguage.chinese.rawValue }
            if flow.demo {
                if flow.savedPlan != nil {
                    if flow.page == .snoozed {
                        Button(language.text("Advance five minutes", "推进至五分钟到期")) { flow.advanceToExpiry() }
                    } else {
                        Button(language.text("Advance to bedtime", "推进到睡觉时间")) { flow.advanceToBedtime() }
                        Button(language.text("Wake with report", "起床并显示晨报")) { Task { await flow.advanceToMorning(withData: true) } }
                        Button(language.text("Wake without data", "起床但无数据")) { Task { await flow.advanceToMorning(withData: false) } }
                    }
                    Button(language.text("Simulate disconnection", "模拟断线")) { flow.disconnectDemo() }
                }
            } else {
                Button(language.text("Stop Kunkun restrictions", "停用困困云限制"), role: .destructive) {
                    Task { await flow.stopSystem(revoke: false) }
                }
                Button(language.text("Revoke Screen Time access", "撤销屏幕使用时间权限"), role: .destructive) {
                    Task { await flow.stopSystem(revoke: true) }
                }
            }
            Button(language.text("Development diagnostics", "开发验证入口")) { showHarness = true }
    }

    private func messageText(_ message: ProductMessage) -> String {
        switch message {
        case .deviceUnavailable: language.text("No device adapter is available. You can continue with bedtime setup.", "设备通信尚未接入，可继续设定作息。")
        case .scheduleUnavailable: language.text("Choose different sleep and wake times, at least 15 minutes apart.", "请设置不同的睡觉和起床时间，间隔至少 15 分钟。")
        case .snoozePending: language.text("In-app snooze is awaiting confirmation. System Shield controls temporary access.", "App 内延迟行为待确认，系统 Shield 负责临时放行。")
        case .demoUnlockUnavailable: language.text("The demo can only grant access inside the current bedtime window.", "模拟放行只在当前睡觉时段内可用。")
        case .reportUnavailable: language.text("The sleep report could not be read.", "暂时无法读取晨报。")
        case .systemError(let message): message
        }
    }
}

struct ProductButton: View {
    let title: String
    let id: String
    var outlined = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ProductStyle.font(title.unicodeScalars.contains { $0.value > 0x2E80 } ? .chinese : .english, "medium", 18))
                .multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(outlined ? ProductStyle.ink : .white)
                .background(outlined ? Color.clear : ProductStyle.ink, in: Capsule())
                .overlay { if outlined { Capsule().strokeBorder(ProductStyle.ink, lineWidth: 1.25) } }
        }
        .buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

private struct HeroContents {
    let art: String
    let width: CGFloat
    let height: CGFloat
    let artY: CGFloat
    let titleY: CGFloat
    var subtitleY: CGFloat = 595
    var wordmark = false
    var wheel = false
    let title: String
    var subtitle: String? = nil
}

private struct ProductHero: View {
    @Environment(\.dynamicTypeSize) private var dynamicType
    let language: ProductLanguage
    let contents: HeroContents
    @Binding var time: Date
    let primary: String
    let id: String
    let outlined: Bool
    let bottomSpace: CGFloat
    let busy: Bool
    let secondary: (String, () -> Void)?
    let action: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            if geometry.size.height < 645 || dynamicType.isAccessibilitySize {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 20) {
                            if contents.wordmark { wordmark }
                            art(available: min(geometry.size.width - 48, 250), scale: 0.75)
                            title
                            if let line = contents.subtitle { subtitle(line) }
                            if contents.wheel { wheel }
                        }
                        .padding(.horizontal, 24).padding(.vertical, 44)
                        .frame(maxWidth: .infinity)
                    }
                    actions.padding(.bottom, 16)
                }
            } else {
                let scale = min(1, viewport / 852, geometry.size.width / 393)
                let origin = (viewport - 852 * scale) / 2 - geometry.safeAreaInsets.top
                let actionTop: CGFloat = secondary == nil ? 852 - bottomSpace - 56 : 710
                ZStack(alignment: .top) {
                    if contents.wordmark { wordmark.padding(.top, max(0, origin + 78 * scale)) }
                    art(available: geometry.size.width - 48, scale: scale)
                        .padding(.top, max(0, origin + contents.artY * scale))
                    title.padding(.top, max(0, origin + contents.titleY * scale))
                    if let line = contents.subtitle {
                        subtitle(line).padding(.top, max(0, origin + contents.subtitleY * scale))
                    }
                    if contents.wheel { wheel.padding(.top, max(0, origin + 514 * scale)) }
                    actions.padding(.top, max(0, origin + actionTop * scale))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 6) {
            ProductButton(title: primary, id: id, outlined: outlined, action: action).disabled(busy)
            if let secondary {
                Button(action: secondary.1) {
                    Text(secondary.0).font(ProductStyle.font(language, "body", 17))
                        .underline().foregroundStyle(ProductStyle.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.plain).accessibilityIdentifier("snooze")
            }
        }
        .frame(maxWidth: 337).padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private var wordmark: some View {
        Text("kunkun.").font(ProductStyle.font(.english, "wordmark", 25, relativeTo: .title3))
    }

    private var title: some View {
        ProductHeading(title: contents.title, language: language)
            .padding(.horizontal, 24).fixedSize(horizontal: false, vertical: true)
    }

    private func subtitle(_ line: String) -> some View {
        let isStatus = ["disconnect", "empty", "snoozed", "second"].contains(contents.art)
        return Text(line).font(ProductStyle.font(language, "body", isStatus || outlined ? 18 : 17))
            .foregroundStyle(isStatus ? ProductStyle.secondary : ProductStyle.ink)
            .multilineTextAlignment(.center).padding(.horizontal, 24)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func art(available: CGFloat, scale: CGFloat) -> some View {
        let width = min(contents.width * scale, available)
        return Image(contents.art).resizable().scaledToFit()
            .frame(width: width, height: width * contents.height / contents.width).accessibilityHidden(true)
    }

    private var wheel: some View {
        CustomTimeWheelPicker(time: $time, language: language)
            .id(id)
    }
}
