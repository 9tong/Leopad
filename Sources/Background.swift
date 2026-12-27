import AppKit
import CoreImage
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Blurs whatever is behind a window, with an adjustable radius and no tint. The public NSVisualEffectView
/// has a fixed radius and lays a grey film over the colours. Private API, looked up at run time; if it goes
/// away, `available` is false and the window falls back to NSVisualEffectView.
enum BackdropBlur {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetRadius = @convention(c) (Int32, Int32, Int32) -> Int32
    private static let functions: (Connection, SetRadius)? = {
        guard let lib = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let c = dlsym(lib, "CGSDefaultConnectionForThread"), let s = dlsym(lib, "CGSSetWindowBackgroundBlurRadius") else { return nil }
        return (unsafeBitCast(c, to: Connection.self), unsafeBitCast(s, to: SetRadius.self))
    }()
    static var available: Bool { functions != nil }
    static func set(_ radius: Int, for window: NSWindow) {
        guard let (connection, set) = functions, window.windowNumber > 0 else { return }
        _ = set(connection(), Int32(window.windowNumber), Int32(radius))
    }
}

/// The user's background photo. Keeps its own copy, so the original can move or be deleted.
@Observable
final class BackgroundPhoto {
    static let shared = BackgroundPhoto()
    private(set) var image: CGImage?
    @ObservationIgnored private var source: CIImage?
    @ObservationIgnored private var request = 0
    @ObservationIgnored private let queue = DispatchQueue(label: "app.leopad.photo", qos: .userInitiated)
    @ObservationIgnored private let context = CIContext(options: [.cacheIntermediates: false])
    @ObservationIgnored private let file = Settings.dataFolder.appendingPathComponent("background.jpg")

    private init() { if FileManager.default.fileExists(atPath: file.path) { load() } }

    var exists: Bool { image != nil || FileManager.default.fileExists(atPath: file.path) }

    /// Returns false when the file is not a readable picture.
    func use(_ url: URL) -> Bool {
        // Large enough for a 5K display. The thumbnail call also applies the photo's rotation.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 5120] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateThumbnailAtIndex(src, 0, options),
              let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, img, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return false }
        load()
        return true
    }

    private func load() { source = CIImage(contentsOf: file); render() }

    /// Blurs once per change instead of on every frame.
    func render() {
        guard let source else { return }
        request += 1
        let id = request, blur = Settings.shared.blur
        queue.async { [self] in
            guard id == request else { return }
            // Blurred pictures hold no fine detail, so a smaller copy looks the same and is much faster.
            let scale = min(1, (blur > 0.25 ? 1280 : 3840) / max(source.extent.width, source.extent.height))
            let small = source.transformed(by: .init(scaleX: scale, y: scale))
            let radius = blur * 0.035 * max(small.extent.width, small.extent.height)
            let out = radius < 0.5 ? small : small.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: small.extent)
            let done = context.createCGImage(out, from: small.extent)
            DispatchQueue.main.async { if id == self.request { self.image = done } }
        }
    }
}

struct BackgroundView: View {
    let model: Model
    @Environment(\.accessibilityReduceTransparency) private var solid
    private let settings = Settings.shared

    var body: some View {
        ZStack {
            if settings.background == .photo, let image = BackgroundPhoto.shared.image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: model.size.width, height: model.size.height).clipped()
                    .opacity(1 - settings.photoClear)
            }
            // Never fully clear: macOS passes clicks through empty pixels to the windows below.
            Color.black.opacity(solid && settings.background == .desktop ? 0.92 : max(settings.dim, 0.02))
        }
        .frame(width: model.size.width, height: model.size.height)
        .onChange(of: [settings.blur, settings.photoClear]) { model.refreshBackdrop(); BackgroundPhoto.shared.render() }
        .onChange(of: settings.background) { model.refreshBackdrop() }
        .accessibilityHidden(true)
    }
}

/// The same controls in Settings and in the panel inside Leopad, where changes show at once.
struct BackgroundControls: View {
    let choosePhoto: () -> Void
    @Bindable private var settings = Settings.shared

    var body: some View {
        Picker(L("背景", "Background"), selection: Binding(
            get: { settings.background },
            set: { if $0 == .photo, !BackgroundPhoto.shared.exists { choosePhoto() } else { settings.background = $0 } })) {
            Text(L("桌面", "Desktop")).tag(BackgroundKind.desktop)
            Text(L("照片", "Photo")).tag(BackgroundKind.photo)
        }
        .pickerStyle(.segmented)
        if settings.background == .photo {
            LabeledContent(L("照片", "Photo")) { Button(L("更换照片…", "Choose Photo…"), action: choosePhoto) }
            slider(L("照片透明度", "Photo transparency"), $settings.photoClear, 0...0.9)
        }
        slider(L("模糊", "Blur"), $settings.blur, 0...1)
        slider(L("压暗", "Darken"), $settings.dim, 0...0.8)
        Picker(L("液态玻璃", "Liquid Glass"), selection: $settings.glass) {
            Text(L("通透", "Clear")).tag(GlassStyle.clear)
            Text(L("标准", "Regular")).tag(GlassStyle.regular)
        }
        .pickerStyle(.segmented)
        slider(L("玻璃浓度", "Glass tint"), $settings.glassTint, 0...1)
        LabeledContent("") { Button(L("恢复默认外观", "Restore Defaults")) { settings.resetLook() } }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range) { Text(title) }.labelsHidden().frame(width: 190)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
}

struct LookPanel: View {
    let model: Model
    var body: some View {
        Form { BackgroundControls(choosePhoto: { model.choosePhoto() }) }
            .formStyle(.columns)
            .controlSize(.regular)
            .padding(20)
            .frame(width: 400)
            .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 24)) }
    }
}
