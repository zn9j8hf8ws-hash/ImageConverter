import AppKit
import ImageIO
import UniformTypeIdentifiers

struct FormatInfo { let id: String; let ext: String }

let FORMATS: [FormatInfo] = [
    FormatInfo(id: "PNG", ext: "png"), FormatInfo(id: "JPG", ext: "jpg"),
    FormatInfo(id: "WebP", ext: "webp"), FormatInfo(id: "BMP", ext: "bmp"),
    FormatInfo(id: "TIFF", ext: "tiff"), FormatInfo(id: "GIF", ext: "gif"),
]

let KEEP_TITLE = "保持原格式"
let LOSSLESS_IDS: Set<String> = ["PNG", "BMP", "TIFF", "GIF"]

let READABLE_EXTS: Set<String> = [
    "jpg", "jpeg", "png", "webp", "avif",
    "bmp", "tiff", "tif", "gif"
]

let PANEL_TYPES: [UTType] = [
    .png, .jpeg, UTType("public.webp") ?? .png, .bmp, .tiff, .gif
]

let KEY_QUALITY = "quality"
let KEY_SIZE = "targetSize"
let KEY_LOGO_SEL = "logoSelection"
let KEY_SEED = "didSeedLogos"
let KEY_NONSQ = "nonSquareMode"
let NONSQ_MODES: [(id: String, title: String)] = [
    ("crop", "裁剪"), ("blur", "模糊背景"), ("stretch", "边缘拉伸"), ("white", "白边")
]

enum FileState { case pending, done, failed }

struct ImageFile { let url: URL; var state: FileState = .pending; var note: String = "" }

// MARK: - 根视图（拖拽区 + 背景）
class RootView: NSView {
    weak var dropDelegate: DropZoneDelegate?
    private var isDragOver = false { didSet { needsDisplay = true } }
    private var flashMsg: String? { didSet { needsDisplay = true } }
    private var flashTimer: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([
            .fileURL,
            NSPasteboard.PasteboardType("public.file-url"),
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func showFlash(_ msg: String) {
        flashMsg = msg
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            self?.flashMsg = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); dirtyRect.fill()
        let zone = NSRect(x: 12, y: bounds.height - 112, width: bounds.width - 24, height: 100)
        if isDragOver { NSColor.controlAccentColor.withAlphaComponent(0.08).setFill() }
        else { NSColor.controlBackgroundColor.setFill() }
        NSBezierPath(roundedRect: zone, xRadius: 14, yRadius: 14).fill()
        let inner = zone.insetBy(dx: 8, dy: 8)
        let path = NSBezierPath(roundedRect: inner, xRadius: 12, yRadius: 12)
        path.lineWidth = isDragOver ? 4 : 2
        (isDragOver ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.setLineDash([8, 4], count: 2, phase: isDragOver ? 4 : 0); path.stroke()
        let text: String; let color: NSColor
        if let m = flashMsg { text = m; color = NSColor.controlAccentColor }
        else if isDragOver { text = "松开以添加"; color = NSColor.controlAccentColor }
        else { text = "从访达拖拽图片到此处"; color = NSColor.secondaryLabelColor }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: color]
        let str = NSAttributedString(string: "📁  \(text)", attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: (bounds.width - sz.width)/2, y: zone.midY - sz.height/2 + 10))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDragOver = true; flashMsg = nil; return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { isDragOver = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDragOver = false
        var urls: [URL] = []
        let pb = sender.draggingPasteboard

        // 方法1: NSFilenamesPboardType
        if let paths = pb.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0) }
        }
        // 方法2: pasteboardItems
        if urls.isEmpty, let items = pb.pasteboardItems {
            let ft = NSPasteboard.PasteboardType("public.file-url")
            for item in items {
                if let data = item.data(forType: .fileURL) ?? item.data(forType: ft),
                   let url = URL(dataRepresentation: data, relativeTo: nil) { urls.append(url) }
            }
        }
        // 方法3: readObjects
        if urls.isEmpty, let nsurls = pb.readObjects(forClasses: [NSURL.self]) as? [NSURL] {
            urls = nsurls.map { $0 as URL }
        }

        let imgs = urls.filter { READABLE_EXTS.contains($0.pathExtension.lowercased()) }
        if !imgs.isEmpty { dropDelegate?.dropZoneDidReceiveFiles(imgs) }
        return !imgs.isEmpty
    }
}

protocol DropZoneDelegate: AnyObject { func dropZoneDidReceiveFiles(_ urls: [URL]) }

// MARK: - App Delegate
class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let m = NSMenu()
        let a = NSMenuItem(); m.addItem(a); let am = NSMenu(); a.submenu = am
        am.addItem(withTitle: "关于图片格式转换", action: nil, keyEquivalent: "")
        am.addItem(.separator())
        am.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let f = NSMenuItem(); m.addItem(f); let fm = NSMenu(title: "文件"); f.submenu = fm
        fm.addItem(withTitle: "打开图片...", action: #selector(MainVC.pickFiles), keyEquivalent: "o")
        fm.addItem(.separator())
        fm.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        let e = NSMenuItem(); m.addItem(e); let em = NSMenu(title: "编辑"); e.submenu = em
        em.addItem(withTitle: "全选", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = m

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "图片格式转换"
        window.minSize = NSSize(width: 680, height: 520)
        window.contentViewController = MainVC()
        window.center(); window.makeKeyAndOrderFront(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}

// MARK: - 缩略图单元格（含 logo 预览）
class ThumbnailCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("ThumbnailCell")

    private let imgView = NSImageView()
    private let logoView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let mark = NSTextField(labelWithString: "")

    private var imgSize: NSSize = .zero
    private var imgPixelW: CGFloat = 0
    private var logoSrcW: CGFloat = 0
    private var targetW: CGFloat = 0

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 110, height: 140))
        v.wantsLayer = true
        v.layer?.cornerRadius = 8

        imgView.imageScaling = .scaleAxesIndependently
        logoView.imageScaling = .scaleAxesIndependently
        logoView.isHidden = true

        nameLabel.font = NSFont.systemFont(ofSize: 10)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle

        mark.font = NSFont.systemFont(ofSize: 11)
        mark.alignment = .center
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 10
        mark.isHidden = true

        v.addSubview(imgView)
        v.addSubview(logoView)
        v.addSubview(nameLabel)
        v.addSubview(mark)
        view = v
    }

    func configure(with url: URL, state: FileState, logo: NSImage?, logoWidth: CGFloat, targetWidth: CGFloat) {
        nameLabel.stringValue = url.lastPathComponent
        let img = NSImage(contentsOf: url)
        imgView.image = img
        imgSize = img?.size ?? .zero
        imgPixelW = Self.pixelWidth(of: url) ?? imgSize.width
        logoView.image = logo
        logoSrcW = logoWidth
        targetW = targetWidth

        switch state {
        case .pending:
            mark.isHidden = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
        case .done:
            mark.isHidden = false
            mark.stringValue = "✅"
            mark.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.9).cgColor
            view.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.06).cgColor
        case .failed:
            mark.isHidden = false
            mark.stringValue = "❗"
            mark.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.9).cgColor
            view.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.06).cgColor
        }

        layoutFrames()
    }

    private static func pixelWidth(of url: URL) -> CGFloat? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double else { return nil }
        return CGFloat(w)
    }

    private func layoutFrames() {
        let boxSide: CGFloat = 100
        let boxX: CGFloat = 5
        let boxTop: CGFloat = 4
        let boxY = view.bounds.height - boxTop - boxSide

        var dw = boxSide, dh = boxSide
        if imgSize.width > 0, imgSize.height > 0 {
            let s = min(boxSide / imgSize.width, boxSide / imgSize.height)
            dw = imgSize.width * s
            dh = imgSize.height * s
        }
        let ox = (boxSide - dw) / 2
        let oy = (boxSide - dh) / 2

        imgView.frame = NSRect(x: boxX + ox, y: boxY + oy, width: dw, height: dh)

        // logo 预览：按“最终输出像素”换算成缩略图里的比例
        if let li = logoView.image {
            // 没填尺寸时以原图像素宽度为基准，不能用缩略图绘制宽度
            // 填了尺寸时输出是正方形画布（非正方形补边），logo 相对整块画布定位
            let tw = targetW > 0 ? targetW : max(imgPixelW, 1)
            let baseX = targetW > 0 ? boxX : boxX + ox
            let baseY = targetW > 0 ? boxY : boxY + oy
            let baseSide = targetW > 0 ? boxSide : dw
            let k = baseSide / tw
            let lw = min(logoSrcW * k, baseSide)
            let lh = max(1, lw * li.size.height / max(1, li.size.width))
            let off = 20 * k
            logoView.frame = NSRect(x: baseX + off,
                                    y: baseY + baseSide - off - lh,
                                    width: lw, height: lh)
            logoView.isHidden = false
        } else {
            logoView.isHidden = true
        }

        nameLabel.frame = NSRect(x: 2, y: 14, width: 106, height: 14)
        mark.frame = NSRect(x: 110 - 27, y: 140 - 27, width: 22, height: 22)
    }
}

// MARK: - 主控制器
class MainVC: NSViewController, DropZoneDelegate, NSTextFieldDelegate, NSMenuDelegate {
    private var rv: RootView { view as! RootView }

    private let pickBtn = NSButton(title: "选择文件...", target: nil, action: nil)
    private let sv = NSScrollView()
    private let cv = NSCollectionView()

    private let fmtPop = NSPopUpButton()
    private let sizeField = NSTextField()
    private let b800 = NSButton(title: "800", target: nil, action: nil)
    private let b1000 = NSButton(title: "1000", target: nil, action: nil)
    private let b1200 = NSButton(title: "1200", target: nil, action: nil)
    private let modePop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qSlider = NSSlider()
    private let qLabel = NSTextField(labelWithString: "90")

    private let logoPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private let delLogoBtn = NSButton(title: "✕", target: nil, action: nil)
    private let logoThumb = NSImageView()
    private let logoName = NSTextField(labelWithString: "不加")

    private let progress = NSProgressIndicator()
    private let convBtn = NSButton(title: "执行", target: nil, action: nil)
    private let clrBtn = NSButton(title: "清空", target: nil, action: nil)
    private let st = NSTextField(labelWithString: "拖拽图片到上方区域开始")

    private var files: [ImageFile] = []
    private var logoImage: NSImage?
    private var logoPixelW: CGFloat = 0
    private var logoURL: URL?          // 当前选中的 logo；nil 表示不加
    private var customLogoURL: URL?    // 通过“自定义”临时选的文件
    private var logoDir: URL?          // 模板目录
    private var busy = false

    override func loadView() { view = RootView(frame: NSRect(x: 0, y: 0, width: 720, height: 560)) }

    private func rowLabel(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = NSFont.systemFont(ofSize: 13)
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        rv.dropDelegate = self

        // 拖拽区下方按钮
        pickBtn.bezelStyle = .rounded
        pickBtn.target = self; pickBtn.action = #selector(pickFiles)
        pickBtn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pickBtn)

        // 图片列表
        let lo = NSCollectionViewFlowLayout()
        lo.itemSize = NSSize(width: 110, height: 140)
        lo.minimumInteritemSpacing = 6
        lo.minimumLineSpacing = 8
        lo.sectionInset = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        cv.collectionViewLayout = lo
        cv.dataSource = self
        cv.register(ThumbnailCell.self, forItemWithIdentifier: ThumbnailCell.id)
        cv.backgroundColors = [.clear]
        sv.documentView = cv
        sv.hasVerticalScroller = true
        sv.borderType = .noBorder
        sv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sv)

        // 第一行：格式 + 尺寸 + 预设
        let fLab = rowLabel("目标格式:")
        let sLab = rowLabel("尺寸:")
        let pxLab = rowLabel("px")
        view.addSubview(fLab); view.addSubview(sLab); view.addSubview(pxLab)

        fmtPop.addItems(withTitles: FORMATS.map { $0.id } + [KEEP_TITLE])
        fmtPop.selectItem(at: 0)
        fmtPop.bezelStyle = .rounded
        fmtPop.target = self; fmtPop.action = #selector(fmtChanged)
        fmtPop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(fmtPop)

        sizeField.isEditable = true
        sizeField.isBezeled = true
        sizeField.bezelStyle = .roundedBezel
        sizeField.drawsBackground = true
        sizeField.alignment = .center
        sizeField.font = NSFont.systemFont(ofSize: 13)
        sizeField.placeholderString = "不改"
        sizeField.delegate = self
        sizeField.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sizeField)

        for (b, v) in [(b800, 800), (b1000, 1000), (b1200, 1200)] {
            b.bezelStyle = .rounded
            b.tag = v
            b.target = self; b.action = #selector(sizePreset(_:))
            b.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(b)
        }

        // 非正方形图的处理方式
        let modeLab = rowLabel("非方图:")
        view.addSubview(modeLab)
        modePop.addItems(withTitles: NONSQ_MODES.map { $0.title })
        modePop.bezelStyle = .rounded
        modePop.target = self; modePop.action = #selector(modeChanged)
        modePop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(modePop)

        // 第二行：质量 + 执行/清空
        let qLab = rowLabel("质量:")
        view.addSubview(qLab)
        qSlider.minValue = 50
        qSlider.maxValue = 100
        qSlider.doubleValue = 90
        qSlider.isContinuous = true
        qSlider.target = self; qSlider.action = #selector(qualityChanged)
        qSlider.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(qSlider)
        qLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        qLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(qLabel)

        convBtn.bezelStyle = .rounded
        convBtn.keyEquivalent = "\r"
        convBtn.target = self; convBtn.action = #selector(startConvert)
        convBtn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(convBtn)
        clrBtn.bezelStyle = .rounded
        clrBtn.target = self; clrBtn.action = #selector(clearAll)
        clrBtn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(clrBtn)

        // 第三行：logo 下拉
        let lLab = rowLabel("Logo:")
        view.addSubview(lLab)
        logoPop.bezelStyle = .rounded
        logoPop.target = self
        logoPop.action = #selector(logoChanged)
        logoPop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logoPop)
        delLogoBtn.bezelStyle = .rounded
        delLogoBtn.target = self
        delLogoBtn.action = #selector(deleteTemplate)
        delLogoBtn.toolTip = "删除当前模板（连同文件）"
        delLogoBtn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(delLogoBtn)
        logoThumb.imageScaling = .scaleProportionallyUpOrDown
        logoThumb.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logoThumb)
        logoName.font = NSFont.systemFont(ofSize: 12)
        logoName.textColor = .secondaryLabelColor
        logoName.lineBreakMode = .byTruncatingMiddle
        logoName.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(logoName)

        // 进度条 + 状态
        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progress)

        st.font = NSFont.systemFont(ofSize: 12)
        st.textColor = .secondaryLabelColor
        st.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(st)

        let m: CGFloat = 16
        NSLayoutConstraint.activate([
            pickBtn.topAnchor.constraint(equalTo: view.topAnchor, constant: 120),
            pickBtn.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            sv.topAnchor.constraint(equalTo: pickBtn.bottomAnchor, constant: 10),
            sv.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            sv.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            st.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            st.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            progress.bottomAnchor.constraint(equalTo: st.topAnchor, constant: -8),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -m),
            progress.heightAnchor.constraint(equalToConstant: 8),

            lLab.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            lLab.bottomAnchor.constraint(equalTo: progress.topAnchor, constant: -14),
            logoPop.leadingAnchor.constraint(equalTo: lLab.trailingAnchor, constant: 8),
            logoPop.centerYAnchor.constraint(equalTo: lLab.centerYAnchor),
            logoPop.widthAnchor.constraint(equalToConstant: 130),
            delLogoBtn.leadingAnchor.constraint(equalTo: logoPop.trailingAnchor, constant: 4),
            delLogoBtn.centerYAnchor.constraint(equalTo: lLab.centerYAnchor),
            delLogoBtn.widthAnchor.constraint(equalToConstant: 26),
            logoThumb.leadingAnchor.constraint(equalTo: delLogoBtn.trailingAnchor, constant: 10),
            logoThumb.centerYAnchor.constraint(equalTo: lLab.centerYAnchor),
            logoThumb.widthAnchor.constraint(equalToConstant: 22),
            logoThumb.heightAnchor.constraint(equalToConstant: 22),
            logoName.leadingAnchor.constraint(equalTo: logoThumb.trailingAnchor, constant: 8),
            logoName.centerYAnchor.constraint(equalTo: lLab.centerYAnchor),
            logoName.widthAnchor.constraint(equalToConstant: 170),

            qLab.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            qLab.bottomAnchor.constraint(equalTo: lLab.topAnchor, constant: -14),
            qSlider.leadingAnchor.constraint(equalTo: qLab.trailingAnchor, constant: 8),
            qSlider.centerYAnchor.constraint(equalTo: qLab.centerYAnchor),
            qSlider.widthAnchor.constraint(equalToConstant: 200),
            qLabel.leadingAnchor.constraint(equalTo: qSlider.trailingAnchor, constant: 8),
            qLabel.centerYAnchor.constraint(equalTo: qLab.centerYAnchor),
            qLabel.widthAnchor.constraint(equalToConstant: 34),

            convBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -m),
            convBtn.centerYAnchor.constraint(equalTo: qLab.centerYAnchor),
            clrBtn.trailingAnchor.constraint(equalTo: convBtn.leadingAnchor, constant: -8),
            clrBtn.centerYAnchor.constraint(equalTo: qLab.centerYAnchor),

            fLab.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: m),
            fLab.bottomAnchor.constraint(equalTo: qLab.topAnchor, constant: -14),
            fmtPop.leadingAnchor.constraint(equalTo: fLab.trailingAnchor, constant: 8),
            fmtPop.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            fmtPop.widthAnchor.constraint(equalToConstant: 110),
            sLab.leadingAnchor.constraint(equalTo: fmtPop.trailingAnchor, constant: 20),
            sLab.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            sizeField.leadingAnchor.constraint(equalTo: sLab.trailingAnchor, constant: 8),
            sizeField.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            sizeField.widthAnchor.constraint(equalToConstant: 66),
            pxLab.leadingAnchor.constraint(equalTo: sizeField.trailingAnchor, constant: 4),
            pxLab.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            b800.leadingAnchor.constraint(equalTo: pxLab.trailingAnchor, constant: 14),
            b800.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            b800.widthAnchor.constraint(equalToConstant: 52),
            b1000.leadingAnchor.constraint(equalTo: b800.trailingAnchor, constant: 6),
            b1000.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            b1000.widthAnchor.constraint(equalToConstant: 52),
            b1200.leadingAnchor.constraint(equalTo: b1000.trailingAnchor, constant: 6),
            b1200.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            b1200.widthAnchor.constraint(equalToConstant: 52),

            modePop.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -m),
            modePop.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),
            modePop.widthAnchor.constraint(equalToConstant: 100),
            modeLab.trailingAnchor.constraint(equalTo: modePop.leadingAnchor, constant: -6),
            modeLab.centerYAnchor.constraint(equalTo: fLab.centerYAnchor),

            sv.bottomAnchor.constraint(equalTo: fLab.topAnchor, constant: -12),
        ])

        // 恢复上次的设置
        let d = UserDefaults.standard
        if let q = d.object(forKey: KEY_QUALITY) as? Int { qSlider.doubleValue = Double(min(100, max(50, q))) }
        if let s = d.string(forKey: KEY_SIZE), !s.isEmpty { sizeField.stringValue = s }
        if let savedMode = d.string(forKey: KEY_NONSQ),
           let mi = NONSQ_MODES.firstIndex(where: { $0.id == savedMode }) {
            modePop.selectItem(at: mi)
        } else {
            modePop.selectItem(at: 1)   // 默认：模糊背景
        }
        prepareLogoDir()
        rebuildLogoMenu()
        if let saved = d.string(forKey: KEY_LOGO_SEL), saved != "none",
           FileManager.default.fileExists(atPath: saved) {
            applyLogo(url: URL(fileURLWithPath: saved))
        } else {
            applyLogo(url: nil)
        }
        qLabel.stringValue = "\(Int(qSlider.doubleValue))"
        updateQualityEnabled()
    }

    // MARK: 参数读取
    private enum SizeInput { case empty, invalid, ok(Int) }

    private func parseSizeInput() -> SizeInput {
        var t = sizeField.stringValue.trimmingCharacters(in: .whitespaces)
        t = t.lowercased().replacingOccurrences(of: "×", with: "x")
        if t.isEmpty || t == "-" { return .empty }
        if let v = Int(t) { return (v > 0 && v <= 20000) ? .ok(v) : .invalid }
        if t.contains("x") {
            let p = t.split(separator: "x").map(String.init)
            if p.count == 2, let a = Int(p[0]), let b = Int(p[1]), a > 0, b > 0, a == b { return .ok(a) }
        }
        return .invalid
    }

    private func targetWidthPixels() -> CGFloat? {
        if case .ok(let v) = parseSizeInput() { return CGFloat(v) }
        return nil
    }

    // MARK: 交互
    @objc func pickFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = PANEL_TYPES
        p.begin { [weak self] r in
            guard r == .OK else { return }
            self?.addFiles(p.urls)
        }
    }

    func dropZoneDidReceiveFiles(_ urls: [URL]) {
        guard !busy else { return }
        let c = urls.filter { READABLE_EXTS.contains($0.pathExtension.lowercased()) }.count
        if c > 0 { rv.showFlash("已添加 \(c) 张图片") }
        addFiles(urls)
    }

    private func addFiles(_ urls: [URL]) {
        let f = urls.filter { READABLE_EXTS.contains($0.pathExtension.lowercased()) }
        guard !f.isEmpty else { return }
        let exist = Set(files.map { $0.url.path })
        for u in f where !exist.contains(u.path) {
            files.append(ImageFile(url: u))
        }
        cv.reloadData(); updateUI()
    }

    @objc func fmtChanged() { updateQualityEnabled(); cv.reloadData() }

    @objc func modeChanged() {
        let i = modePop.indexOfSelectedItem
        guard i >= 0, i < NONSQ_MODES.count else { return }
        UserDefaults.standard.set(NONSQ_MODES[i].id, forKey: KEY_NONSQ)
        cv.reloadData()
    }

    @objc func qualityChanged() {
        qLabel.stringValue = "\(Int(qSlider.doubleValue))"
        UserDefaults.standard.set(Int(qSlider.doubleValue), forKey: KEY_QUALITY)
    }

    @objc func sizePreset(_ sender: NSButton) {
        sizeField.stringValue = "\(sender.tag)"
        UserDefaults.standard.set(sizeField.stringValue, forKey: KEY_SIZE)
        cv.reloadData()
    }

    func controlTextDidChange(_ obj: Notification) {
        UserDefaults.standard.set(sizeField.stringValue, forKey: KEY_SIZE)
        cv.reloadData()
    }

    // MARK: Logo 模板
    private func prepareLogoDir() {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let dir = base.appendingPathComponent("图片格式转换/logos", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        logoDir = dir

        // 只在第一次运行时把内置 logo 放进去，之后用户删掉就不再补
        let d = UserDefaults.standard
        guard !d.bool(forKey: KEY_SEED) else { return }
        if let seed = Bundle.main.url(forResource: "SeedLogos", withExtension: nil) {
            let items = (try? fm.contentsOfDirectory(at: seed, includingPropertiesForKeys: nil)) ?? []
            for f in items where f.pathExtension.lowercased() == "png" {
                let dst = dir.appendingPathComponent(f.lastPathComponent)
                if !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: f, to: dst) }
            }
        }
        d.set(true, forKey: KEY_SEED)
    }

    private func templateFiles() -> [URL] {
        guard let dir = logoDir else { return [] }
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// 用 NSPopUpButton 自带 API 重建菜单，保证点击能触发 action
    private func buildLogoMenu() {
        if logoPop.menu == nil { logoPop.menu = NSMenu() }
        logoPop.removeAllItems()
        logoPop.autoenablesItems = false

        logoPop.addItem(withTitle: "不加")
        logoPop.lastItem?.representedObject = "none"

        for f in templateFiles() {
            logoPop.addItem(withTitle: f.deletingPathExtension().lastPathComponent)
            logoPop.lastItem?.representedObject = "tpl:" + f.lastPathComponent
        }

        if let c = customLogoURL {
            logoPop.menu?.addItem(.separator())
            logoPop.addItem(withTitle: "自定义：" + c.deletingPathExtension().lastPathComponent)
            logoPop.lastItem?.representedObject = "custom"
        }

        logoPop.menu?.addItem(.separator())
        logoPop.addItem(withTitle: "自定义...")
        logoPop.lastItem?.representedObject = "pick"

        // addItem 会把 item 的 target/action 指到下拉框自己，这里统一改成处理函数
        for it in logoPop.itemArray {
            it.target = self
            it.action = #selector(logoChanged)
        }
    }

    private func rebuildLogoMenu() {
        buildLogoMenu()
        logoPop.menu?.delegate = self
        syncPopSelection()
        updateDeleteButton()
    }

    private func syncPopSelection() {
        let key: String
        if let u = logoURL {
            if let dir = logoDir, u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL {
                key = "tpl:" + u.lastPathComponent
            } else {
                key = "custom"
            }
        } else {
            key = "none"
        }
        for it in logoPop.itemArray where (it.representedObject as? String) == key {
            logoPop.select(it)
            return
        }
        if let first = logoPop.itemArray.first { logoPop.select(first) }
    }

    private func updateDeleteButton() {
        var inside = false
        if let u = logoURL, let dir = logoDir {
            inside = u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL
        }
        delLogoBtn.isEnabled = inside
    }

    @objc func logoChanged() {
        guard let key = logoPop.selectedItem?.representedObject as? String else { return }
        if key == "none" {
            applyLogo(url: nil)
        } else if key == "pick" {
            pickCustomLogo()
        } else if key == "custom" {
            applyLogo(url: customLogoURL)
        } else if key.hasPrefix("tpl:"), let dir = logoDir {
            applyLogo(url: dir.appendingPathComponent(String(key.dropFirst(4))))
        }
    }

    private func pickCustomLogo() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.allowedContentTypes = [.png, .jpeg, .tiff]
        p.begin { [weak self] r in
            guard let self = self else { return }
            guard r == .OK, let u = p.url else { self.syncPopSelection(); return }
            self.customLogoURL = u
            self.applyLogo(url: u)
            self.rebuildLogoMenu()
            self.offerSaveAsTemplate(url: u)
        }
    }

    private func applyLogo(url: URL?) {
        guard let u = url else {
            logoURL = nil
            logoImage = nil
            logoPixelW = 0
            logoThumb.image = nil
            logoName.stringValue = "不加"
            UserDefaults.standard.set("none", forKey: KEY_LOGO_SEL)
            syncPopSelection()
            updateDeleteButton()
            cv.reloadData()
            return
        }
        guard let img = NSImage(contentsOf: u) else { syncPopSelection(); return }
        logoURL = u
        logoImage = img
        logoPixelW = pixelWidth(of: u) ?? img.size.width
        let h = pixelHeight(of: u) ?? img.size.height
        logoThumb.image = img
        logoName.stringValue = "\(Int(logoPixelW))×\(Int(h))"
        UserDefaults.standard.set(u.path, forKey: KEY_LOGO_SEL)
        syncPopSelection()
        updateDeleteButton()
        cv.reloadData()
    }

    private func offerSaveAsTemplate(url: URL) {
        let alert = NSAlert()
        alert.messageText = "要把它保存为模板吗？"
        alert.informativeText = "保存后可以直接从下拉里选，不用每次重新找文件。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = url.deletingPathExtension().lastPathComponent
        alert.accessoryView = field
        alert.addButton(withTitle: "保存为模板")
        alert.addButton(withTitle: "这次不用")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        guard let dir = logoDir else { return }
        let dst = dir.appendingPathComponent(name + ".png")

        if FileManager.default.fileExists(atPath: dst.path) {
            let q = NSAlert()
            q.messageText = "已有同名模板"
            q.informativeText = "「\(name)」已存在，要覆盖吗？"
            q.addButton(withTitle: "覆盖")
            q.addButton(withTitle: "取消")
            guard q.runModal() == .alertFirstButtonReturn else { return }
        }

        do {
            try saveAsPNG(from: url, to: dst)
            applyLogo(url: dst)
            rebuildLogoMenu()
            st.textColor = .secondaryLabelColor
            st.stringValue = "已保存模板「\(name)」"
        } catch {
            let e = NSAlert()
            e.messageText = "保存失败"
            e.informativeText = error.localizedDescription
            e.runModal()
        }
    }

    private func saveAsPNG(from url: URL, to dst: URL) throws {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "logo", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法读取或转换该图片"])
        }
        try png.write(to: dst)
    }

    @objc func deleteTemplate() {
        guard let u = logoURL, let dir = logoDir,
              u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL else { return }
        let name = u.deletingPathExtension().lastPathComponent
        let a = NSAlert()
        a.messageText = "删除模板「\(name)」？"
        a.informativeText = "文件 \(u.path) 会被一并删除，无法恢复。"
        a.alertStyle = .warning
        a.addButton(withTitle: "删除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        do {
            try FileManager.default.removeItem(at: u)
            applyLogo(url: nil)
            rebuildLogoMenu()
            st.textColor = .secondaryLabelColor
            st.stringValue = "已删除模板「\(name)」"
        } catch {
            let e = NSAlert()
            e.messageText = "删除失败"
            e.informativeText = error.localizedDescription
            e.runModal()
        }
    }

    private func pixelWidth(of url: URL) -> CGFloat? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double else { return nil }
        return CGFloat(w)
    }

    private func pixelHeight(of url: URL) -> CGFloat? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let h = props[kCGImagePropertyPixelHeight] as? Double else { return nil }
        return CGFloat(h)
    }

    private func updateQualityEnabled() {
        let lossless = LOSSLESS_IDS.contains(fmtPop.titleOfSelectedItem ?? "PNG")
        qSlider.isEnabled = !lossless
        qLabel.textColor = lossless ? .tertiaryLabelColor : .labelColor
        qLabel.stringValue = lossless ? "—" : "\(Int(qSlider.doubleValue))"
    }

    private func updateUI() {
        st.textColor = .secondaryLabelColor
        st.stringValue = files.isEmpty ? "拖拽图片到上方区域开始" : "共 \(files.count) 张图片"
        refreshButtonTitle()
    }

    private func refreshButtonTitle() {
        guard !busy else { return }
        let allDone = !files.isEmpty && files.allSatisfy { $0.state == .done }
        convBtn.title = allDone ? "重新处理" : "执行"
    }

    // MARK: 执行
    @objc func startConvert() {
        guard !files.isEmpty, !busy else { return }

        var sizeArg = "-"
        switch parseSizeInput() {
        case .empty:
            sizeArg = "-"
        case .invalid:
            let a = NSAlert()
            a.messageText = "尺寸填写有误"
            a.informativeText = "请填写正方形边长（例如 800），留空表示不改尺寸。"
            a.alertStyle = .warning
            a.runModal()
            return
        case .ok(let v):
            sizeArg = String(v)
        }

        let title = fmtPop.titleOfSelectedItem ?? "PNG"
        let fmtArg: String
        if title == KEEP_TITLE {
            fmtArg = "keep"
        } else {
            fmtArg = FORMATS.first { $0.id == title }?.ext ?? "png"
        }
        let q = Int(qSlider.doubleValue)
        UserDefaults.standard.set(q, forKey: KEY_QUALITY)

        // 全部已完成时，先重置状态再整体重跑
        if files.allSatisfy({ $0.state == .done }) {
            for i in files.indices { files[i].state = .pending; files[i].note = "" }
        }
        let pending = files.indices.filter { files[$0].state != .done }
        guard !pending.isEmpty else { updateUI(); return }

        let urls = pending.map { files[$0].url }
        busy = true
        convBtn.isEnabled = false
        clrBtn.isEnabled = false
        progress.isHidden = false
        progress.minValue = 0
        progress.maxValue = Double(urls.count)
        progress.doubleValue = 0
        st.textColor = .secondaryLabelColor
        st.stringValue = "正在处理 0/\(urls.count)"
        cv.reloadData()

        let logoArg = (logoImage != nil ? logoURL?.path : nil) ?? "-"
        let mi = modePop.indexOfSelectedItem
        let modeArg = (mi >= 0 && mi < NONSQ_MODES.count) ? NONSQ_MODES[mi].id : "blur"

        DispatchQueue.global().async { [weak self] in
            guard let self = self else { return }
            let sc = Bundle.main.url(forResource: "converter", withExtension: "py")
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/converter.py")
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            task.arguments = ["python3", sc.path, fmtArg, sizeArg, String(q), logoArg, modeArg] + urls.map { $0.path }
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice

            var done: Set<String> = []
            var failed: [String: String] = [:]
            var noop: Set<String> = []
            var log = ""

            do {
                try task.run()
            } catch {
                DispatchQueue.main.async { self.finish(message: "启动失败：\(error.localizedDescription)") }
                return
            }

            // 逐行读取，实时推进度
            var buf = Data()
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buf.append(chunk)
                while let nl = buf.firstIndex(of: 10) {
                    let raw = Data(buf[buf.startIndex..<nl])
                    buf = Data(buf[buf.index(after: nl)...])
                    guard let line = String(data: raw, encoding: .utf8) else { continue }
                    log += line + "\n"
                    let parts = line.split(separator: ":", maxSplits: 2).map(String.init)
                    guard let head = parts.first else { continue }
                    switch head {
                    case "PROGRESS":
                        if parts.count >= 2, let n = Double(parts[1]) {
                            DispatchQueue.main.async {
                                self.progress.doubleValue = n
                                self.st.stringValue = "正在处理 \(Int(n))/\(urls.count)"
                            }
                        }
                    case "OK":
                        if parts.count >= 2 { done.insert(parts[1]) }
                    case "NONE":
                        if parts.count >= 2 { noop.insert(parts[1]) }
                    case "SKIP":
                        if parts.count >= 2 { failed[parts[1]] = parts.count > 2 ? parts[2] : "失败" }
                    default:
                        break
                    }
                }
            }
            task.waitUntilExit()

            DispatchQueue.main.async {
                self.apply(done: done, noop: noop, failed: failed)
            }
        }
    }

    private func apply(done: Set<String>, noop: Set<String>, failed: [String: String]) {
        for i in files.indices {
            let n = files[i].url.lastPathComponent
            if done.contains(n) {
                files[i].state = .done; files[i].note = ""
            } else if let r = failed[n] {
                files[i].state = .failed; files[i].note = r
            } else if noop.contains(n) {
                files[i].state = .pending; files[i].note = "格式与尺寸均未变化"
            }
        }
        cv.reloadData()

        let okCount = files.filter { $0.state == .done }.count
        let failCount = files.filter { $0.state == .failed }.count
        var msg = "完成 \(okCount) 张"
        if failCount > 0 {
            let reason = files.first { $0.state == .failed }?.note ?? ""
            msg += "，跳过 \(failCount) 张（\(reason)）"
        }
        if !noop.isEmpty { msg += "，\(noop.count) 张无需处理" }
        finish(message: msg)
    }

    private func finish(message: String) {
        busy = false
        st.stringValue = message
        st.textColor = message.contains("跳过") ? .systemRed : .secondaryLabelColor
        progress.isHidden = true
        convBtn.isEnabled = true
        clrBtn.isEnabled = true
        refreshButtonTitle()
    }

    @objc func clearAll() {
        guard !busy else { return }
        files.removeAll()
        cv.reloadData()
        updateUI()
    }
}

extension MainVC {
    // 每次展开下拉都重新扫一遍模板目录
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === logoPop.menu else { return }
        buildLogoMenu()
        syncPopSelection()
        updateDeleteButton()
    }
}

extension MainVC: NSCollectionViewDataSource {    func collectionView(_: NSCollectionView, numberOfItemsInSection _: Int) -> Int { files.count }

    func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt ip: IndexPath) -> NSCollectionViewItem {
        let it = cv.makeItem(withIdentifier: ThumbnailCell.id, for: ip) as! ThumbnailCell
        let f = files[ip.item]
        it.configure(with: f.url,
                     state: f.state,
                     logo: logoImage,
                     logoWidth: logoPixelW,
                     targetWidth: targetWidthPixels() ?? 0)
        return it
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
app.run()
