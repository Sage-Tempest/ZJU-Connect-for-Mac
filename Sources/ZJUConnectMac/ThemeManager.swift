import SwiftUI
import AppKit
import ZJUConnectCore

/// Manages live macOS Appearance (System / Light / Dark), Accent Color integration
/// (Multicolor -> default ZJU Blue, explicit macOS Accent -> live system accent),
/// and selective-blue-channel icon tinting so both Dock icon & in-app mascot harmonize
/// with the user's macOS theme while keeping warm skin, amber eyes, gold trim, and white hair untouched.
@MainActor
public final class ThemeManager: ObservableObject {
    public static let shared = ThemeManager()

    // Signature ZJU Sapphire default palette (used when macOS is Multicolor or user picks "默认蓝色")
    public static let defaultAccentBlue = Color(red: 0.05, green: 0.43, blue: 0.86)
    public static let defaultBrandDeepBlue = Color(red: 0.02, green: 0.25, blue: 0.58)
    public static let defaultBrandBrightBlue = Color(red: 0.08, green: 0.51, blue: 0.88)

    @Published public private(set) var accentColor: Color = defaultAccentBlue
    @Published public private(set) var brandDeepColor: Color = defaultBrandDeepBlue
    @Published public private(set) var brandBrightColor: Color = defaultBrandBrightBlue
    @Published public private(set) var isUsingCustomSystemAccent: Bool = false
    @Published public private(set) var mascotImage: NSImage?
    @Published public private(set) var headerIconImage: NSImage?

    public private(set) var appearanceMode: AppearanceMode = .system
    public private(set) var accentColorMode: AccentColorMode = .followSystem

    private let baseMascotImage: NSImage?
    private var defaultBundleIcon: NSImage?
    private var lastAppliedAccentCacheKey: String?
    private var observers: [NSObjectProtocol] = []

    private init() {
        if let url = BinaryLocator.locateResource(subpath: "Icons/EagleMascot.jpeg"),
           let img = NSImage(contentsOf: url) {
            self.baseMascotImage = img
        } else if let url = BinaryLocator.locateResource(subpath: "Icons/AppIconSource.jpeg"),
                  let img = NSImage(contentsOf: url) {
            self.baseMascotImage = img
        } else {
            self.baseMascotImage = nil
        }

        self.mascotImage = baseMascotImage

        let obs1 = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAccentColors()
            }
        }
        let obs2 = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleColorPreferencesChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Small delay so macOS commits the new AppleAccentColor to global defaults before we read it
                try? await Task.sleep(nanoseconds: 120_000_000)
                self?.refreshAccentColors()
            }
        }
        observers = [obs1, obs2]
    }

    public func captureDefaultBundleIconIfNeeded() {
        if defaultBundleIcon == nil {
            defaultBundleIcon = NSApp.applicationIconImage?.copy() as? NSImage
        }
        if headerIconImage == nil {
            headerIconImage = defaultBundleIcon ?? baseMascotImage
        }
    }

    public func apply(appearance: AppearanceMode, accentMode: AccentColorMode) {
        self.appearanceMode = appearance
        self.accentColorMode = accentMode

        applyAppearance(appearance)
        refreshAccentColors()
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Reads macOS global `AppleAccentColor`.
    /// Returns `nil` when macOS is set to default "Multicolor" (多色).
    /// Returns `-1` for Graphite, `0` Red, `1` Orange, `2` Yellow, `3` Green, `4` Blue, `5` Purple, `6` Pink.
    public static func currentSystemAccentPreferenceCode() -> Int? {
        guard let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain),
              let raw = global["AppleAccentColor"] else {
            return nil
        }
        if let num = raw as? NSNumber {
            return num.intValue
        }
        if let str = raw as? String, let val = Int(str) {
            return val
        }
        return nil
    }

    public static func systemAccentDisplayName(for code: Int?) -> String {
        guard let code else { return "多色（使用默认蓝色）" }
        switch code {
        case -1: return "石墨色"
        case 0: return "红色"
        case 1: return "橙色"
        case 2: return "黄色"
        case 3: return "绿色"
        case 4: return "蓝色"
        case 5: return "紫色"
        case 6: return "粉色"
        default: return "自定义强调色"
        }
    }

    public func refreshAccentColors() {
        captureDefaultBundleIconIfNeeded()

        let systemCode = Self.currentSystemAccentPreferenceCode()
        // If user selected "默认蓝色", OR macOS is on default "多色" (AppleAccentColor == nil),
        // use our signature ZJU Sapphire blue & untouched original artwork!
        guard accentColorMode == .followSystem, let code = systemCode else {
            accentColor = Self.defaultAccentBlue
            brandDeepColor = Self.defaultBrandDeepBlue
            brandBrightColor = Self.defaultBrandBrightBlue
            isUsingCustomSystemAccent = false

            if lastAppliedAccentCacheKey != "default" {
                lastAppliedAccentCacheKey = "default"
                mascotImage = baseMascotImage
                if let orig = defaultBundleIcon {
                    NSApp.applicationIconImage = orig
                    headerIconImage = orig
                } else {
                    headerIconImage = baseMascotImage
                }
            }
            return
        }

        let isGraphite = (code == -1)
        let nsAccent = resolvedSystemNSColor(for: code)
        let srgb = nsAccent.usingColorSpace(.sRGB) ?? nsAccent
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let deepNS = NSColor(
            hue: h,
            saturation: min(1.0, s * 1.08),
            brightness: max(0.24, b * 0.72),
            alpha: 1.0
        )
        let brightNS = NSColor(
            hue: h,
            saturation: max(0.0, s * 0.90),
            brightness: min(0.96, b * 1.12),
            alpha: 1.0
        )

        accentColor = Color(nsColor: srgb)
        brandDeepColor = Color(nsColor: deepNS)
        brandBrightColor = Color(nsColor: brightNS)
        isUsingCustomSystemAccent = true

        let cacheKey = String(format: "sys-%d-%.2f-%.2f-%.2f", code, h, s, b)
        guard lastAppliedAccentCacheKey != cacheKey else { return }
        lastAppliedAccentCacheKey = cacheKey

        guard let baseMascot = baseMascotImage else { return }
        let tintedMascot = Self.tintBlueRegions(of: baseMascot, targetColor: srgb, isGraphite: isGraphite, outputDimension: 512)
        self.mascotImage = tintedMascot

        let dockSquircle = Self.makeMacOSSquircleIcon(from: tintedMascot, dimension: 512)
        self.headerIconImage = dockSquircle
        NSApp.applicationIconImage = dockSquircle
    }

    private func resolvedSystemNSColor(for code: Int) -> NSColor {
        // Prefer live NSColor.controlAccentColor calibrated to sRGB; fall back to Apple standard values if needed
        let live = NSColor.controlAccentColor.usingColorSpace(.sRGB)
        if let live {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            live.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            if code == -1 || s > 0.08 {
                return live
            }
        }
        switch code {
        case -1: return NSColor(srgbRed: 0.50, green: 0.51, blue: 0.54, alpha: 1.0)
        case 0: return NSColor(srgbRed: 0.88, green: 0.22, blue: 0.24, alpha: 1.0)
        case 1: return NSColor(srgbRed: 0.95, green: 0.52, blue: 0.12, alpha: 1.0)
        case 2: return NSColor(srgbRed: 0.88, green: 0.68, blue: 0.12, alpha: 1.0)
        case 3: return NSColor(srgbRed: 0.17, green: 0.68, blue: 0.38, alpha: 1.0)
        case 4: return NSColor(srgbRed: 0.05, green: 0.43, blue: 0.86, alpha: 1.0)
        case 5: return NSColor(srgbRed: 0.58, green: 0.30, blue: 0.84, alpha: 1.0)
        case 6: return NSColor(srgbRed: 0.92, green: 0.28, blue: 0.58, alpha: 1.0)
        default: return NSColor(srgbRed: 0.05, green: 0.43, blue: 0.86, alpha: 1.0)
        }
    }

    /// Selectively remaps ONLY pixels in the blue hue band (175°–258°) to the target macOS accent hue
    /// (or titanium graphite when `isGraphite == true`), preserving warm skin, rosy cheeks, amber eyes,
    /// gold trim/star, and pure snow-white hair untouched.
    public static func tintBlueRegions(
        of image: NSImage,
        targetColor: NSColor,
        isGraphite: Bool,
        outputDimension: Int = 512
    ) -> NSImage {
        let targetRGB = targetColor.usingColorSpace(.sRGB) ?? targetColor
        var th: CGFloat = 0, ts: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        targetRGB.getHue(&th, saturation: &ts, brightness: &tb, alpha: &ta)

        let size = NSSize(width: outputDimension, height: outputDimension)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: outputDimension,
            pixelsHigh: outputDimension,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            return image
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return image }
        let bpr = rep.bytesPerRow
        let baseBlueHue: Double = 212.0 / 360.0
        let targetHue = Double(th)
        let targetSat = Double(ts)

        for y in 0..<outputDimension {
            let row = data.advanced(by: y * bpr)
            for x in 0..<outputDimension {
                let p = row.advanced(by: x * 4)
                let r = Double(p[0]) / 255.0
                let g = Double(p[1]) / 255.0
                let b = Double(p[2]) / 255.0

                let maxC = max(r, g, b)
                let minC = min(r, g, b)
                let delta = maxC - minC
                guard delta > 0.004 else { continue }
                let sat = maxC > 0 ? (delta / maxC) : 0
                guard sat >= 0.04 else { continue }

                var hue: Double = 0
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    hue = ((b - r) / delta) + 2.0
                } else {
                    hue = ((r - g) / delta) + 4.0
                }
                hue /= 6.0
                if hue < 0 { hue += 1.0 }
                let deg = hue * 360.0

                let weight: Double
                if deg >= 192 && deg <= 238 {
                    weight = 1.0
                } else if deg > 175 && deg < 192 {
                    weight = (deg - 175.0) / 17.0
                } else if deg > 238 && deg < 258 {
                    weight = (258.0 - deg) / 20.0
                } else {
                    continue
                }

                let newHue: Double
                let newSat: Double
                let newVal = maxC
                if isGraphite {
                    newHue = hue
                    newSat = sat * (1.0 - 0.88 * weight)
                } else {
                    var shifted = targetHue + (hue - baseBlueHue) * 0.45
                    shifted = shifted.truncatingRemainder(dividingBy: 1.0)
                    if shifted < 0 { shifted += 1.0 }
                    var diff = shifted - hue
                    if diff > 0.5 { diff -= 1.0 }
                    if diff < -0.5 { diff += 1.0 }
                    newHue = (hue + diff * weight + 1.0).truncatingRemainder(dividingBy: 1.0)
                    let satScale = min(1.08, max(0.78, targetSat / 0.82))
                    newSat = min(1.0, sat * (1.0 + (satScale - 1.0) * weight))
                }

                let c = newVal * newSat
                let xVal = c * (1.0 - abs((newHue * 6.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
                let m = newVal - c
                let (nr, ng, nb): (Double, Double, Double)
                switch Int(newHue * 6.0) % 6 {
                case 0: (nr, ng, nb) = (c, xVal, 0)
                case 1: (nr, ng, nb) = (xVal, c, 0)
                case 2: (nr, ng, nb) = (0, c, xVal)
                case 3: (nr, ng, nb) = (0, xVal, c)
                case 4: (nr, ng, nb) = (xVal, 0, c)
                default: (nr, ng, nb) = (c, 0, xVal)
                }
                p[0] = UInt8(max(0, min(255, Int(((nr + m) * 255.0).rounded()))))
                p[1] = UInt8(max(0, min(255, Int(((ng + m) * 255.0).rounded()))))
                p[2] = UInt8(max(0, min(255, Int(((nb + m) * 255.0).rounded()))))
            }
        }

        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
    }

    /// Renders a standard macOS squircle Dock icon (matching `Scripts/generate_icon.swift` metrics).
    public static func makeMacOSSquircleIcon(from artwork: NSImage, dimension: Int = 512) -> NSImage {
        let size = CGFloat(dimension)
        let inset = size * (96.0 / 1024.0)
        let radius = size * (186.0 / 1024.0)
        let cardRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)

        return NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
            shadow.shadowOffset = NSSize(width: 0, height: -size * (16.0 / 1024.0))
            shadow.shadowBlurRadius = size * (28.0 / 1024.0)
            shadow.set()
            NSColor.white.setFill()
            cardPath.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            cardPath.addClip()
            artwork.draw(in: cardRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()

            NSGraphicsContext.saveGraphicsState()
            cardPath.addClip()
            let rimInset = size * (3.0 / 1024.0)
            let rimPath = NSBezierPath(
                roundedRect: cardRect.insetBy(dx: rimInset, dy: rimInset),
                xRadius: radius - rimInset,
                yRadius: radius - rimInset
            )
            NSColor(calibratedWhite: 1.0, alpha: 0.30).setStroke()
            rimPath.lineWidth = size * (6.0 / 1024.0)
            rimPath.stroke()
            NSGraphicsContext.restoreGraphicsState()

            return true
        }
    }
}
