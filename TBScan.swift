// TB Scan — проста програма для сканера Canon LiDE 210 на macOS (через SANE / scanimage)
// Функції: сканування в пул, поворот, вибір сканів, збереження вибраних у PDF.

import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import PDFKit

// MARK: - Кнопки сканера

enum ScanButton: String, CaseIterable, Identifiable {
    case file, extra, scan, copy, email
    var id: String { rawValue }
    var title: String {
        switch self {
        case .file:  return "PDF"
        case .extra: return "FINISH (PDF)"
        case .scan:  return "AUTO SCAN"
        case .copy:  return "COPY"
        case .email: return "E-MAIL"
        }
    }
    var defaultAction: ButtonAction {
        switch self {
        case .file:  return .scanAndSelect
        case .extra: return .savePDF
        case .scan:  return .scanToPool
        case .copy:  return .scanAndPrint
        case .email: return .emailPDF
        }
    }
}

enum ButtonAction: String, CaseIterable, Identifiable {
    case none, scanToPool, scanAndSelect, savePDF, emailPDF, scanAndPrint, printSelected
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none:          return "Нічого"
        case .scanToPool:    return "Скан у пул"
        case .scanAndSelect: return "Скан у пул + вибрати для PDF"
        case .savePDF:       return "Зберегти вибрані в PDF"
        case .emailPDF:      return "PDF з вибраних → новий лист у Пошті"
        case .scanAndPrint:  return "Скан і одразу друк (копія)"
        case .printSelected: return "Друк вибраних"
        }
    }
}

// MARK: - Модель

struct ScanItem: Identifiable, Codable, Equatable {
    var id: UUID
    var fileName: String
    var rotation: Int      // 0, 90, 180, 270 (за годинниковою стрілкою)
    var dpi: Int
    var date: Date
}

struct PreviewID: Identifiable { let id: UUID }

struct CellFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

// MARK: - Робота із зображеннями

enum ImageTools {
    static func loadCG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func thumbnail(_ url: URL, rotation: Int, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let t = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return rotate(t, degrees: rotation)
    }

    /// Поворот за годинниковою стрілкою на 0/90/180/270 градусів
    static func rotate(_ image: CGImage, degrees: Int) -> CGImage? {
        let d = ((degrees % 360) + 360) % 360
        if d == 0 { return image }
        let w = image.width, h = image.height
        let nw = (d == 180) ? w : h
        let nh = (d == 180) ? h : w
        let isGray = image.colorSpace?.model == .monochrome
        let cs: CGColorSpace = isGray ? CGColorSpaceCreateDeviceGray()
                                      : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        let info: UInt32 = isGray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: cs, bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .high
        switch d {
        case 90:
            ctx.translateBy(x: 0, y: CGFloat(nh))
            ctx.rotate(by: -.pi / 2)
        case 180:
            ctx.translateBy(x: CGFloat(nw), y: CGFloat(nh))
            ctx.rotate(by: .pi)
        case 270:
            ctx.translateBy(x: CGFloat(nw), y: 0)
            ctx.rotate(by: .pi / 2)
        default:
            break
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Перекодування в JPEG, щоб PDF не був величезним
    static func jpegRoundTrip(_ img: CGImage, quality: Double = 0.85) -> CGImage? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData,
                                                          UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

// MARK: - PDF

enum PDFMaker {
    /// Повертає nil, якщо все добре, або текст помилки
    static func make(items: [ScanItem], folder: URL, to url: URL) -> String? {
        var defaultBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &defaultBox, nil) else {
            return "Не вдалося створити PDF-файл."
        }
        var pages = 0
        for item in items {
            let fileURL = folder.appendingPathComponent(item.fileName)
            guard let original = ImageTools.loadCG(fileURL) else { continue }
            var pageImage = original
            if item.rotation % 360 != 0 {
                guard let r = ImageTools.rotate(original, degrees: item.rotation),
                      let j = ImageTools.jpegRoundTrip(r) else { continue }
                pageImage = j
            }
            let dpi = CGFloat(item.dpi > 0 ? item.dpi : 300)
            var box = CGRect(x: 0, y: 0,
                             width: CGFloat(pageImage.width) / dpi * 72,
                             height: CGFloat(pageImage.height) / dpi * 72)
            ctx.beginPage(mediaBox: &box)
            ctx.interpolationQuality = .high
            ctx.draw(pageImage, in: box)
            ctx.endPage()
            pages += 1
        }
        ctx.closePDF()
        if pages == 0 {
            try? FileManager.default.removeItem(at: url)
            return "Не вдалося прочитати жодного скану."
        }
        return nil
    }
}

// MARK: - Сканер (scanimage з SANE)

enum ScannerTool {
    /// Усі звернення до сканера йдуть по черзі, щоб опитування кнопок не заважало скану
    static let deviceQueue = DispatchQueue(label: "tbscan.device")

    static func scanAsync(tool: String, output: URL, resolution: Int, mode: String) async -> String? {
        await withCheckedContinuation { c in
            deviceQueue.async { c.resume(returning: scan(tool: tool, output: output, resolution: resolution, mode: mode)) }
        }
    }

    static func readButtonsAsync(tool: String) async -> Set<String> {
        await withCheckedContinuation { c in
            deviceQueue.async { c.resume(returning: readButtons(tool: tool)) }
        }
    }

    /// Читає стан кнопок через `scanimage -A`
    static func readButtons(tool: String) -> Set<String> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-A"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        var pressed = Set<String>()
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            for b in ScanButton.allCases where t.hasPrefix("--\(b.rawValue)[") && t.contains("] [yes]") {
                pressed.insert(b.rawValue)
            }
        }
        return pressed
    }

    static func find() -> String? {
        let paths = ["/opt/homebrew/bin/scanimage", "/usr/local/bin/scanimage"]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Повертає nil, якщо скан вдався, або текст помилки
    static func scan(tool: String, output: URL, resolution: Int, mode: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["--format=jpeg",
                       "--resolution", String(resolution),
                       "--mode", mode,
                       "--output-file", output.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = Pipe()
        do { try p.run() } catch {
            return "Не вдалося запустити scanimage: \(error.localizedDescription)"
        }
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let errText = String(decoding: errData, as: UTF8.self)
        let attrs = try? FileManager.default.attributesOfItem(atPath: output.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if p.terminationStatus != 0 || size == 0 {
            try? FileManager.default.removeItem(at: output)
            var msg = "Сканування не вдалося.\n\n" + errText
            if errText.lowercased().contains("no sane devices") || errText.lowercased().contains("invalid argument") {
                msg += "\n\nПеревір, чи сканер підключений по USB (краще напряму або через простий адаптер USB-C → USB-A), і спробуй ще раз."
            }
            return msg
        }
        return nil
    }
}

// MARK: - Сховище

@MainActor
final class ScanStore: ObservableObject {
    @Published var items: [ScanItem] = []
    @Published var selected: Set<UUID> = []
    @Published var thumbnails: [UUID: NSImage] = [:]
    @Published var isScanning = false
    @Published var status = ""
    @Published var errorMessage: String?
    @Published var resolution: Int = 300 {
        didSet { UserDefaults.standard.set(resolution, forKey: "resolution") }
    }
    @Published var colorMode: String = "Color" {
        didSet { UserDefaults.standard.set(colorMode, forKey: "colorMode") }
    }
    @Published var isExporting = false
    @Published var buttonsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(buttonsEnabled, forKey: "buttonsEnabled") }
    }
    @Published var buttonMap: [String: String] = [:] {
        didSet { UserDefaults.standard.set(buttonMap, forKey: "buttonMap") }
    }
    @Published var lastButtonInfo = ""

    let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("pool.json") }
    private var previousPressed = Set<String>()
    private var lastPressed: [String: Date] = [:]
    private var pollTask: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("TB Scan/Pool", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let r = UserDefaults.standard.integer(forKey: "resolution")
        if r > 0 { resolution = r }
        if let m = UserDefaults.standard.string(forKey: "colorMode") { colorMode = m }
        if UserDefaults.standard.object(forKey: "buttonsEnabled") != nil {
            buttonsEnabled = UserDefaults.standard.bool(forKey: "buttonsEnabled")
        }
        if let map = UserDefaults.standard.dictionary(forKey: "buttonMap") as? [String: String] {
            buttonMap = map
        }
        load()
        // Щоб macOS не «присипляла» опитування кнопок, коли програма у фоні
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Опитування кнопок сканера")
        startPolling()
    }

    // MARK: Кнопки сканера

    func action(for button: ScanButton) -> ButtonAction {
        if let raw = buttonMap[button.rawValue], let a = ButtonAction(rawValue: raw) { return a }
        return button.defaultAction
    }

    func actionBinding(_ button: ScanButton) -> Binding<ButtonAction> {
        Binding(get: { self.action(for: button) },
                set: { self.buttonMap[button.rawValue] = $0.rawValue })
    }

    func resetButtonMap() { buttonMap = [:] }

    private func startPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.buttonsEnabled, !self.isScanning, !self.isExporting, let tool = ScannerTool.find() {
                    let pressed = await ScannerTool.readButtonsAsync(tool: tool)
                    self.handleButtons(pressed)
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
        }
    }

    private func handleButtons(_ pressed: Set<String>) {
        let now = Date()
        for name in pressed where !previousPressed.contains(name) {
            if let last = lastPressed[name], now.timeIntervalSince(last) < 2 { continue }
            lastPressed[name] = now
            guard let button = ScanButton(rawValue: name) else { continue }
            let act = action(for: button)
            lastButtonInfo = "Кнопка \(button.title) (\(name)) → \(act.title)"
            status = lastButtonInfo
            if act != .none { NSSound(named: NSSound.Name("Tink"))?.play() }
            perform(act)
        }
        previousPressed = pressed
    }

    func perform(_ act: ButtonAction) {
        switch act {
        case .none:          break
        case .scanToPool:    scan()
        case .scanAndSelect: scan(select: true)
        case .savePDF:       autoSavePDF(email: false)
        case .emailPDF:      autoSavePDF(email: true)
        case .scanAndPrint:  scan { item in self.printItems([item]) }
        case .printSelected:
            let chosen = items.filter { selected.contains($0.id) }
            if chosen.isEmpty { status = "Немає вибраних сканів для друку"; NSSound.beep() }
            else { printItems(chosen) }
        }
    }

    private var pdfFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("TB Scan PDF", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Збереження без діалогу (для кнопок сканера): Документи / TB Scan PDF
    func autoSavePDF(email: Bool) {
        let chosen = items.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else {
            status = "Немає вибраних сканів для PDF"
            NSSound.beep()
            return
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let url = pdfFolder.appendingPathComponent("Scan \(f.string(from: Date())).pdf")
        isExporting = true
        status = "Створюю PDF…"
        let folder = self.folder
        Task.detached(priority: .userInitiated) {
            let error = PDFMaker.make(items: chosen, folder: folder, to: url)
            await MainActor.run {
                self.isExporting = false
                if let error { self.status = ""; self.errorMessage = error; return }
                self.selected.removeAll()   // наступний документ починається з чистого вибору
                self.status = "PDF збережено: \(url.lastPathComponent) (\(chosen.count) стор.)"
                if email {
                    if let s = NSSharingService(named: .composeEmail), s.canPerform(withItems: [url]) {
                        s.perform(withItems: [url])
                    } else {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        self.errorMessage = "Не вдалося відкрити програму Пошта. PDF збережено, файл показано у Finder."
                    }
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }

    func printItems(_ list: [ScanItem]) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("TBScan-print-\(UUID().uuidString).pdf")
        let folder = self.folder
        isExporting = true
        Task.detached(priority: .userInitiated) {
            let error = PDFMaker.make(items: list, folder: folder, to: tmp)
            await MainActor.run {
                self.isExporting = false
                if let error { self.errorMessage = error; return }
                guard let doc = PDFDocument(url: tmp),
                      let op = doc.printOperation(for: NSPrintInfo.shared,
                                                  scalingMode: .pageScaleToFit, autoRotate: true) else {
                    self.errorMessage = "Не вдалося підготувати друк."
                    return
                }
                op.showsPrintPanel = true
                op.showsProgressPanel = true
                NSApp.activate(ignoringOtherApps: true)
                op.run()
            }
        }
    }

    // Збереження списку
    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([ScanItem].self, from: data) else { return }
        items = list.filter { FileManager.default.fileExists(atPath: fileURL($0).path) }
        items.forEach { makeThumb($0) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func fileURL(_ item: ScanItem) -> URL { folder.appendingPathComponent(item.fileName) }

    func makeThumb(_ item: ScanItem) {
        let url = fileURL(item), rot = item.rotation, id = item.id
        Task.detached(priority: .userInitiated) {
            let cg = ImageTools.thumbnail(url, rotation: rot, maxPixel: 500)
            await MainActor.run {
                guard let cg, self.items.first(where: { $0.id == id })?.rotation == rot else { return }
                self.thumbnails[id] = NSImage(cgImage: cg, size: .zero)
            }
        }
    }

    // Номери сторінок майбутнього PDF (у порядку пулу)
    var pageNumbers: [UUID: Int] {
        var d: [UUID: Int] = [:]
        var n = 0
        for it in items where selected.contains(it.id) { n += 1; d[it.id] = n }
        return d
    }

    // Сканування
    func scan(select: Bool = false, completion: ((ScanItem) -> Void)? = nil) {
        guard !isScanning else { return }
        guard let tool = ScannerTool.find() else {
            errorMessage = "Не знайдено scanimage.\n\nВідкрий Термінал і виконай:\nbrew install sane-backends"
            return
        }
        isScanning = true
        status = "Сканую… (перший скан довший через калібрування)"
        let id = UUID()
        let name = "\(id.uuidString).jpg"
        let out = folder.appendingPathComponent(name)
        let res = resolution, mode = colorMode
        Task {
            let error = await ScannerTool.scanAsync(tool: tool, output: out, resolution: res, mode: mode)
            self.isScanning = false
            if let error {
                self.status = ""
                self.errorMessage = error
            } else {
                let item = ScanItem(id: id, fileName: name, rotation: 0, dpi: res, date: Date())
                self.items.append(item)
                if select { self.selected.insert(id) }
                self.save()
                self.makeThumb(item)
                self.status = "Готово. Сканів у пулі: \(self.items.count)"
                completion?(item)
            }
        }
    }

    // Вибір
    private var lastClicked: UUID?

    func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    /// Клік по скану: звичайний — вибрати/зняти; з Shift — вибрати діапазон від попереднього кліку
    func click(_ id: UUID) {
        if NSEvent.modifierFlags.contains(.shift),
           let last = lastClicked,
           let a = items.firstIndex(where: { $0.id == last }),
           let b = items.firstIndex(where: { $0.id == id }) {
            for i in min(a, b)...max(a, b) { selected.insert(items[i].id) }
        } else {
            toggle(id)
        }
        lastClicked = id
    }
    func selectAll() { selected = Set(items.map(\.id)) }

    // Поворот
    func rotate(_ id: UUID, by deg: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].rotation = ((items[i].rotation + deg) % 360 + 360) % 360
        save()
        makeThumb(items[i])
    }
    func rotateSelected(by deg: Int) {
        for id in selected { rotate(id, by: deg) }
    }

    // Порядок
    func move(_ id: UUID, by offset: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = i + offset
        guard j >= 0, j < items.count else { return }
        items.swapAt(i, j)
        save()
    }

    // Видалення
    func delete(_ ids: Set<UUID>) {
        for item in items where ids.contains(item.id) {
            try? FileManager.default.removeItem(at: fileURL(item))
            thumbnails[item.id] = nil
        }
        items.removeAll { ids.contains($0.id) }
        selected.subtract(ids)
        save()
        status = "Видалено. Сканів у пулі: \(items.count)"
    }

    // PDF
    func exportSelected() {
        let chosen = items.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Scan \(f.string(from: Date())).pdf"
        panel.directoryURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        status = "Створюю PDF…"
        isExporting = true
        let folder = self.folder
        Task.detached(priority: .userInitiated) {
            let error = PDFMaker.make(items: chosen, folder: folder, to: url)
            await MainActor.run {
                self.isExporting = false
                if let error {
                    self.status = ""
                    self.errorMessage = error
                } else {
                    self.status = "PDF збережено: \(url.lastPathComponent) (\(chosen.count) стор.)"
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }

    func openPoolFolder() { NSWorkspace.shared.open(folder) }

    // MARK: Оновлення з GitHub

    @Published var isUpdating = false
    static let updateScriptURL = "https://raw.githubusercontent.com/TarasBek/tb-scan/main/update.sh"
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    func update() {
        guard !isUpdating else { return }
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let logURL = logs.appendingPathComponent("TBScan-update.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: logURL) else {
            errorMessage = "Не вдалося створити журнал оновлення."
            return
        }
        isUpdating = true
        status = "Оновлюю… (збирання триває близько хвилини, потім програма перезапуститься)"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "curl -fsSL '\(Self.updateScriptURL)' | bash"]
        // Вивід у файл, а не в канал: скрипт сам закриє і перезапустить програму
        p.standardOutput = fh
        p.standardError = fh
        p.terminationHandler = { proc in
            let code = proc.terminationStatus
            Task { @MainActor in
                self.isUpdating = false
                switch code {
                case 0:  self.status = "Оновлено."
                case 10: self.status = "У тебе вже остання версія (\(Self.version))."
                default:
                    self.status = ""
                    self.errorMessage = "Оновлення не вдалося. Відкриваю журнал з деталями — надішли його текст."
                    NSWorkspace.shared.open(logURL)
                }
            }
        }
        do { try p.run() } catch {
            isUpdating = false
            errorMessage = "Не вдалося запустити оновлення: \(error.localizedDescription)"
        }
    }
}

// MARK: - Інтерфейс

@main
struct TBScanApp: App {
    @StateObject private var store = ScanStore()
    var body: some Scene {
        WindowGroup("TB Scan") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 860, minHeight: 560)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: ScanStore
    @State private var preview: PreviewID?
    @State private var confirmDelete = false
    @State private var showButtons = false
    @State private var cellFrames: [UUID: CGRect] = [:]
    @State private var dragRect: CGRect?
    @State private var dragBase: Set<UUID> = []
    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 14)]

    /// Рамка виділення: затиснути й тягнути (з Cmd або Shift — додати до вже вибраних)
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("grid"))
            .onChanged { v in
                if dragRect == nil {
                    let flags = NSEvent.modifierFlags
                    dragBase = (flags.contains(.command) || flags.contains(.shift)) ? store.selected : []
                }
                let r = CGRect(x: min(v.startLocation.x, v.location.x),
                               y: min(v.startLocation.y, v.location.y),
                               width: abs(v.location.x - v.startLocation.x),
                               height: abs(v.location.y - v.startLocation.y))
                dragRect = r
                let hit = cellFrames.filter { $0.value.intersects(r) }.map(\.key)
                store.selected = dragBase.union(hit)
            }
            .onEnded { _ in
                dragRect = nil
            }
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } })
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if store.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "scanner").font(.system(size: 48)).foregroundColor(.secondary)
                    Text("Пул порожній").font(.title2)
                    Text("Поклади документ на сканер і натисни «Сканувати» (або Enter).")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let pages = store.pageNumbers
                GeometryReader { geo in
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(store.items) { item in
                                ScanCell(item: item, page: pages[item.id]) {
                                    preview = PreviewID(id: item.id)
                                }
                                .background(
                                    GeometryReader { g in
                                        Color.clear.preference(key: CellFramesKey.self,
                                                               value: [item.id: g.frame(in: .named("grid"))])
                                    }
                                )
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                        .contentShape(Rectangle())
                        .coordinateSpace(name: "grid")
                        .onPreferenceChange(CellFramesKey.self) { cellFrames = $0 }
                        .simultaneousGesture(marqueeGesture)
                        .overlay(alignment: .topLeading) {
                            if let r = dragRect {
                                Rectangle()
                                    .fill(Color.accentColor.opacity(0.15))
                                    .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                                    .frame(width: r.width, height: r.height)
                                    .offset(x: r.minX, y: r.minY)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            Divider()
            bottomBar
        }
        .sheet(item: $preview) { p in
            PreviewView(id: p.id).environmentObject(store)
        }
        .sheet(isPresented: $showButtons) {
            ButtonsSettingsView().environmentObject(store)
        }
        .alert("Помилка", isPresented: errorShown) {
            Button("OK") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .confirmationDialog("Видалити вибрані скани (\(store.selected.count))?",
                            isPresented: $confirmDelete) {
            Button("Видалити", role: .destructive) { store.delete(store.selected) }
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                store.scan()
            } label: {
                Label(store.isScanning ? "Сканую…" : "Сканувати", systemImage: "scanner")
                    .padding(.horizontal, 6)
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
            .disabled(store.isScanning)

            if store.isScanning { ProgressView().controlSize(.small) }

            Picker("Якість:", selection: $store.resolution) {
                Text("150 dpi").tag(150)
                Text("300 dpi").tag(300)
                Text("600 dpi").tag(600)
            }
            .frame(width: 170)

            Picker("Колір:", selection: $store.colorMode) {
                Text("Кольоровий").tag("Color")
                Text("Сірий").tag("Gray")
            }
            .frame(width: 190)

            Spacer()

            Button { showButtons = true } label: {
                Label("Кнопки", systemImage: store.buttonsEnabled ? "button.programmable" : "slash.circle")
            }
            .help("Налаштування кнопок на сканері")

            Button { store.openPoolFolder() } label: {
                Label("Папка", systemImage: "folder")
            }
            Button { store.update() } label: {
                Label(store.isUpdating ? "Оновлюю…" : "Оновити", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(store.isUpdating)
            .help("Завантажити нову версію з GitHub (зараз \(ScanStore.version))")
            Text("Сканів: \(store.items.count)").foregroundColor(.secondary)
        }
        .padding(12)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button("Вибрати всі") { store.selectAll() }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(store.items.isEmpty)
            Button("Зняти вибір") { store.selected.removeAll() }
                .disabled(store.selected.isEmpty)
            Button { store.rotateSelected(by: 90) } label: {
                Label("Повернути вибрані", systemImage: "rotate.right")
            }
            .disabled(store.selected.isEmpty)
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Видалити вибрані", systemImage: "trash")
            }
            .disabled(store.selected.isEmpty)

            Spacer()
            Text(store.status).foregroundColor(.secondary).lineLimit(1)

            Button { store.exportSelected() } label: {
                Label("Зберегти PDF (\(store.selected.count))", systemImage: "doc.richtext")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(store.selected.isEmpty)
        }
        .padding(12)
    }
}

struct ScanCell: View {
    @EnvironmentObject var store: ScanStore
    let item: ScanItem
    let page: Int?
    let onOpen: () -> Void

    private var isSelected: Bool { store.selected.contains(item.id) }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = store.thumbnails[item.id] {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .background(Color(nsColor: .textBackgroundColor))

                HStack(spacing: 4) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundColor(isSelected ? .accentColor : .secondary)
                    if let page {
                        Text("стор. \(page)")
                            .font(.caption.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                            .foregroundColor(.white)
                    }
                }
                .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor : Color.gray.opacity(0.35),
                            lineWidth: isSelected ? 3 : 1)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onOpen() }
            .onTapGesture { store.click(item.id) }

            HStack {
                Button { store.rotate(item.id, by: -90) } label: {
                    Image(systemName: "rotate.left").font(.title3)
                }
                .help("Повернути вліво")
                Spacer()
                Text(item.date, style: .time).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button { store.rotate(item.id, by: 90) } label: {
                    Image(systemName: "rotate.right").font(.title3)
                }
                .help("Повернути вправо")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 4)
        }
        .contextMenu {
            Button("Відкрити великим") { onOpen() }
            Button("Повернути вправо") { store.rotate(item.id, by: 90) }
            Button("Повернути вліво") { store.rotate(item.id, by: -90) }
            Button("Перевернути на 180°") { store.rotate(item.id, by: 180) }
            Divider()
            Button("Перемістити вліво") { store.move(item.id, by: -1) }
            Button("Перемістити вправо") { store.move(item.id, by: 1) }
            Divider()
            Button("Видалити", role: .destructive) { store.delete([item.id]) }
        }
    }
}

struct ButtonsSettingsView: View {
    @EnvironmentObject var store: ScanStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Кнопки на сканері").font(.title2.bold())
            Toggle("Реагувати на кнопки сканера", isOn: $store.buttonsEnabled)

            Form {
                ForEach(ScanButton.allCases) { b in
                    Picker("\(b.title)  (\(b.rawValue))", selection: store.actionBinding(b)) {
                        ForEach(ButtonAction.allCases) { a in
                            Text(a.title).tag(a)
                        }
                    }
                }
            }
            .disabled(!store.buttonsEnabled)

            Text("Натисни кнопку на сканері, і тут з'явиться, яка саме спрацювала:")
                .font(.callout).foregroundColor(.secondary)
            Text(store.lastButtonInfo.isEmpty ? "—" : store.lastButtonInfo)
                .font(.callout.bold())

            Text("PDF, збережені кнопками, лежать у Документи → TB Scan PDF. Після збереження вибір знімається, щоб наступний документ почати з нуля.")
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Скинути за замовчуванням") { store.resetButtonMap() }
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

struct PreviewView: View {
    @EnvironmentObject var store: ScanStore
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var image: NSImage?

    private var item: ScanItem? { store.items.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 12) {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 12) {
                Button { store.rotate(id, by: -90) } label: { Label("Вліво", systemImage: "rotate.left") }
                Button { store.rotate(id, by: 90) } label: { Label("Вправо", systemImage: "rotate.right") }
                Button { store.rotate(id, by: 180) } label: { Label("180°", systemImage: "arrow.up.arrow.down") }
                Spacer()
                Toggle("Вибрати для PDF", isOn: Binding(
                    get: { store.selected.contains(id) },
                    set: { on in if on { store.selected.insert(id) } else { store.selected.remove(id) } }
                ))
                Button("Закрити") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(minWidth: 680, idealWidth: 760, minHeight: 640, idealHeight: 820)
        .task(id: item?.rotation) { await load() }
    }

    private func load() async {
        guard let item else { return }
        let url = store.fileURL(item), rot = item.rotation
        let cg = await Task.detached(priority: .userInitiated) {
            ImageTools.thumbnail(url, rotation: rot, maxPixel: 1800)
        }.value
        if let cg { image = NSImage(cgImage: cg, size: .zero) }
    }
}
