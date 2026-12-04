import SwiftUI
import AppKit
import ZJUConnectCore

@MainActor
private final class CodeInputModel: ObservableObject {
    @Published var code: String = ""
}

@MainActor
private final class GraphCaptchaModel: ObservableObject {
    @Published var displayPoints: [CGPoint] = []
    @Published var origPoints: [CaptchaClickPoint] = []
    let decodedImage: NSImage?
    let pixelWidth: Int
    let pixelHeight: Int

    init(imageData: Data) {
        if let rep = NSBitmapImageRep(data: imageData), let img = NSImage(data: imageData) {
            self.decodedImage = img
            self.pixelWidth = rep.pixelsWide
            self.pixelHeight = rep.pixelsHigh
        } else if let img = NSImage(data: imageData) {
            self.decodedImage = img
            self.pixelWidth = Int(img.size.width)
            self.pixelHeight = Int(img.size.height)
        } else {
            self.decodedImage = nil
            self.pixelWidth = 0
            self.pixelHeight = 0
        }
    }
}

public struct SMSCodeSheet: View {
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @StateObject private var model = CodeInputModel()

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("短信验证码")
                .font(.headline)
            Text("短信验证码已发送，请输入：")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("请输入短信验证码", text: $model.code)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitIfValid()
                }

            HStack {
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("确定") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func submitIfValid() {
        let trimmed = model.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
    }
}

public struct RandCodeSheet: View {
    let imageData: Data
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @StateObject private var model = CodeInputModel()

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("请输入图片中的验证码")
                .font(.headline)

            if let nsImage = NSImage(data: imageData) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 400, maxHeight: 180)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Text("无法解码验证码图片")
                    .foregroundStyle(.red)
            }

            TextField("请输入字符串验证码", text: $model.code)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitIfValid()
                }

            HStack {
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("确定") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func submitIfValid() {
        let trimmed = model.code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
    }
}

public struct GraphCaptchaSheet: View {
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @StateObject private var model: GraphCaptchaModel

    private let maxDisplayWidth: CGFloat = 640
    private let maxDisplayHeight: CGFloat = 460

    public init(imageData: Data, onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _model = StateObject(wrappedValue: GraphCaptchaModel(imageData: imageData))
    }

    public var body: some View {
        let displaySize = computeDisplaySize(origWidth: model.pixelWidth, origHeight: model.pixelHeight)
        let scaleX = displaySize.width > 0 ? CGFloat(model.pixelWidth) / displaySize.width : 1.0
        let scaleY = displaySize.height > 0 ? CGFloat(model.pixelHeight) / displaySize.height : 1.0

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("请按顺序点击图片上的文字")
                    .font(.headline)
                Spacer()
                Text("已点击 \(model.origPoints.count) 处")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let nsImage = model.decodedImage {
                ZStack(alignment: .topLeading) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: displaySize.width, height: displaySize.height)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onEnded { value in
                                    let pt = value.location
                                    guard pt.x >= 0, pt.y >= 0,
                                          pt.x <= displaySize.width,
                                          pt.y <= displaySize.height else { return }
                                    model.displayPoints.append(pt)
                                    let maxX = max(0, model.pixelWidth - 1)
                                    let maxY = max(0, model.pixelHeight - 1)
                                    let ox = min(maxX, max(0, Int((pt.x * scaleX).rounded())))
                                    let oy = min(maxY, max(0, Int((pt.y * scaleY).rounded())))
                                    model.origPoints.append(CaptchaClickPoint(x: ox, y: oy))
                                }
                        )

                    ForEach(Array(model.displayPoints.enumerated()), id: \.offset) { idx, pt in
                        ZStack {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 20, height: 20)
                            Circle()
                                .stroke(Color.white, lineWidth: 1.5)
                                .frame(width: 20, height: 20)
                            Text("\(idx + 1)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .position(pt)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: displaySize.width, height: displaySize.height)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                )
            } else {
                Text("无法解码图形验证码图片")
                    .foregroundStyle(.red)
            }

            HStack {
                Button("重置") {
                    model.displayPoints.removeAll()
                    model.origPoints.removeAll()
                }
                Button("撤销") {
                    if !model.displayPoints.isEmpty {
                        model.displayPoints.removeLast()
                        model.origPoints.removeLast()
                    }
                }
                .disabled(model.displayPoints.isEmpty)

                Spacer()

                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("确定") {
                    let json = CaptchaPayloadBuilder.buildJSON(
                        points: model.origPoints,
                        originalWidth: model.pixelWidth,
                        originalHeight: model.pixelHeight
                    )
                    onSubmit(json)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.origPoints.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: max(displaySize.width + 40, 420))
    }

    private func computeDisplaySize(origWidth: Int, origHeight: Int) -> CGSize {
        guard origWidth > 0, origHeight > 0 else {
            return CGSize(width: 400, height: 240)
        }
        let w = CGFloat(origWidth)
        let h = CGFloat(origHeight)
        let ratio = min(1.0, min(maxDisplayWidth / w, maxDisplayHeight / h))
        return CGSize(width: (w * ratio).rounded(), height: (h * ratio).rounded())
    }
}
