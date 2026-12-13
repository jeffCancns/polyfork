#if os(macOS)
import AppKit
#else
import PhotosUI
import UIKit
#endif
import SwiftUI
import UniformTypeIdentifiers

/// The image-layer sections of the native properties inspector:
/// crop/replace/cutout/flip, appearance (corner radius, stroke, shadow),
/// and colour adjustments (filters).
struct ImageProperties: View {
    let model: EditorModel
    let layer: JSONValue

    @Environment(\.interfaceScale) private var scale
    @State private var cutoutBusyByLayer: [String: String] = [:]
    @State private var uploadingLayers: Set<String> = []
    #if os(macOS)
    @State private var pickingFile = false
    #else
    @State private var pickingPhoto = false
    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var photoTargetLayerID = ""
    #endif

    init(model: EditorModel, layer: JSONValue) {
        self.model = model
        self.layer = layer
    }

    // MARK: - Derived Layer State

    private var layerID: String { layer["id"].string ?? "" }
    private var style: JSONValue { layer["style"] }
    private var image: JSONValue { layer["image"] }
    private var layerWidth: Double { layer["width"].double ?? 0 }
    private var layerHeight: Double { layer["height"].double ?? 0 }

    private var isCropped: Bool {
        image["crop"].object != nil
    }

    private var isCut: Bool {
        guard let original = image["original"].string else { return false }
        return !original.isEmpty
    }

    private var flipX: Bool { style["flipX"].bool == true }
    private var flipY: Bool { style["flipY"].bool == true }

    private var cornerRadius: Double { style["cornerRadius"].double ?? 0 }

    private var maxCornerRadius: Double {
        let side = min(layerWidth, layerHeight)
        guard side.isFinite, side > 0 else { return 0 }
        return (side / 2).rounded()
    }

    private var strokeColor: String? {
        guard let raw = style["stroke"].string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.lowercased() != "none" else { return nil }
        return raw
    }

    private var strokeWidth: Double { style["strokeWidth"].double ?? 12 }

    private var shadowValue: String? {
        guard let raw = style["shadow"].string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.lowercased() != "none" else { return nil }
        return raw
    }

    private var filters: [String: Double] {
        guard let obj = style["filters"].object else { return [:] }
        var out: [String: Double] = [:]
        for (key, value) in obj {
            if let number = value.double, number.isFinite {
                out[key] = number
            } else if let text = value.string, let number = Double(text), number.isFinite {
                out[key] = number
            }
        }
        return out
    }

    private var anyFilter: Bool {
        filters.values.contains { $0 != 0 }
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            imageSection
            appearanceSection
            colorAdjustSection
        }
        .id(layerID)
        .onChange(of: model.connected) { _, connected in
            if !connected {
                cutoutBusyByLayer.removeAll()
                uploadingLayers.removeAll()
                #if !os(macOS)
                pickingPhoto = false
                pickedPhotoItem = nil
                photoTargetLayerID = ""
                #endif
            }
        }
        #if !os(macOS)
        .photosPicker(isPresented: $pickingPhoto, selection: $pickedPhotoItem, matching: .images)
        .onChange(of: pickedPhotoItem) { _, item in
            guard let item else { return }
            let targetID = photoTargetLayerID.isEmpty ? layerID : photoTargetLayerID
            pickedPhotoItem = nil
            photoTargetLayerID = ""
            uploadReplacementPhoto(item, for: targetID)
        }
        #endif
    }

    // MARK: - 图片

    private var imageSection: some View {
        let model = self.model
        let id = layerID

        return InspectorSection(String(localized: "图片")) {
            HStack(spacing: 8 * scale) {
                InspectorButton(String(localized: "裁剪"), systemImage: "crop", help: String(localized: "也可以在画布上双击图片")) {
                    guard !id.isEmpty else { return }
                    Task { @MainActor in
                        await model.crop(id)
                    }
                }

                replaceMenu
            }

            cutoutControl

            HStack(spacing: 8 * scale) {
                ImageToggleButton(
                    String(localized: "水平翻转"),
                    systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    isOn: flipBinding(key: "flipX", current: flipX)
                )

                ImageToggleButton(
                    String(localized: "垂直翻转"),
                    systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                    isOn: flipBinding(key: "flipY", current: flipY)
                )
            }

            if isCropped {
                InspectorButton(String(localized: "恢复完整图片"), systemImage: "arrow.uturn.backward") {
                    guard !id.isEmpty else { return }
                    Task { @MainActor in
                        await model.run(["type": "cropImage", "id": id, "reset": true])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var replaceMenu: some View {
        let model = self.model
        let id = layerID
        let uploading = uploadingLayers.contains(id)

        if uploading {
            Button {} label: {
                HStack(spacing: 5 * scale) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(String(localized: "上传中…"))
                        .scaledFont(.callout)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            #if os(macOS)
            .controlSize(.small)
            .disabled(true)
            .frame(maxWidth: .infinity)
            #else
            .controlSize(.regular)
            .disabled(true)
            .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .accessibilityLabel(String(localized: "上传中"))
        } else {
            Menu {
                Button {
                    guard !id.isEmpty else { return }
                    Task { @MainActor in
                        await model.pickFromLibrary(id)
                    }
                } label: {
                    Label {
                        Text(String(localized: "从素材库选择"))
                            .scaledFont(.body)
                    } icon: {
                        Image(systemName: "photo.on.rectangle")
                    }
                }

                Button {
                    uploadReplacement(for: id)
                } label: {
                    Label {
                        #if os(macOS)
                        Text(String(localized: "从本地上传…"))
                            .scaledFont(.body)
                        #else
                        Text(String(localized: "从相册选择…"))
                            .scaledFont(.body)
                        #endif
                    } icon: {
                        #if os(macOS)
                        Image(systemName: "arrow.up.doc")
                        #else
                        Image(systemName: "photo")
                        #endif
                    }
                }
            } label: {
                Label {
                    Text(String(localized: "换一张图"))
                        .scaledFont(.callout)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "photo.on.rectangle")
                        .scaledFont(.subheadline)
                }
                .labelStyle(.titleAndIcon)
                #if os(macOS)
                .frame(maxWidth: .infinity)
                #else
                .frame(maxWidth: .infinity, minHeight: 28)
                #endif
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            #if os(macOS)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            #else
            .controlSize(.regular)
            .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .help(String(localized: "从素材库选择或从本地上传替换图片"))
        }
    }

    @ViewBuilder
    private var cutoutControl: some View {
        let id = layerID
        let cut = isCut

        if let busy = cutoutBusyByLayer[id] {
            Button {} label: {
                HStack(spacing: 6 * scale) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(busy)
                        .scaledFont(.callout)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            #if os(macOS)
            .controlSize(.small)
            .disabled(true)
            .frame(maxWidth: .infinity)
            #else
            .controlSize(.regular)
            .disabled(true)
            .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .accessibilityLabel(busy)
        } else {
            Menu {
                Button {
                    runCutout(for: id, action: .general)
                } label: {
                    Text(String(localized: "通用抠图"))
                        .scaledFont(.body)
                    Text(String(localized: "物品、插画"))
                        .scaledFont(.caption)
                }

                Button {
                    runCutout(for: id, action: .portrait)
                } label: {
                    Text(String(localized: "人像抠图"))
                        .scaledFont(.body)
                    Text(String(localized: "头发更细"))
                        .scaledFont(.caption)
                }

                if cut {
                    Divider()

                    Button {
                        runCutout(for: id, action: .restore)
                    } label: {
                        Label {
                            Text(String(localized: "恢复原图"))
                                .scaledFont(.body)
                        } icon: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                    }
                }
            } label: {
                Label {
                    Text(cut ? String(localized: "已去背景") : String(localized: "去除背景"))
                        .scaledFont(.callout)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: cut ? "checkmark.circle" : "wand.and.sparkles")
                        .scaledFont(.subheadline)
                }
                .labelStyle(.titleAndIcon)
                #if os(macOS)
                .frame(maxWidth: .infinity)
                #else
                .frame(maxWidth: .infinity, minHeight: 28)
                #endif
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            #if os(macOS)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            #else
            .controlSize(.regular)
            .frame(maxWidth: .infinity, minHeight: 44)
            #endif
            .help(cut ? String(localized: "重新抠图或恢复原图") : String(localized: "自动去除图片背景"))
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        let model = self.model
        let id = layerID
        let currentRadius = cornerRadius
        let currentStroke = strokeColor
        let currentStrokeWidth = strokeWidth
        let currentShadow = shadowValue

        return InspectorSection(String(localized: "外观")) {
            HStack(spacing: 8 * scale) {
                InspectorNumberField(
                    String(localized: "圆角"),
                    value: currentRadius,
                    min: 0,
                    max: maxCornerRadius,
                    onPreview: { value in
                        guard !id.isEmpty else { return }
                        let cleaned = value.map(normalizeZero)
                        Task { @MainActor in
                            await model.preview(id, key: "cornerRadius", value: cleaned.map { $0 as Any })
                        }
                    },
                    onCommit: { value in
                        guard !id.isEmpty else { return }
                        let next = normalizeZero(value)
                        Task { @MainActor in
                            if abs(next - currentRadius) < 1e-9 {
                                await model.preview(id, key: "cornerRadius", value: nil)
                                return
                            }
                            await model.run(["type": "setImageProps", "id": id, "cornerRadius": next])
                        }
                    }
                )
                .frame(maxWidth: .infinity)

                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 0)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 8 * scale) {
                HStack {
                    Text(String(localized: "描边"))
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8 * scale)
                    Toggle(String(localized: "描边"), isOn: strokeToggleBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        #if os(macOS)
                        .controlSize(.small)
                        #else
                        .controlSize(.regular)
                        #endif
                }
                #if !os(macOS)
                .frame(minHeight: 44)
                #endif

                if let stroke = currentStroke {
                    InspectorColorField(
                        String(localized: "颜色"),
                        color: stroke,
                        onCommit: { next in
                            guard !id.isEmpty,
                                  let trimmed = next?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !trimmed.isEmpty,
                                  trimmed != stroke else { return }
                            Task { @MainActor in
                                await model.run(["type": "setImageProps", "id": id, "stroke": trimmed])
                            }
                        }
                    )

                    HStack(spacing: 8 * scale) {
                        InspectorNumberField(
                            String(localized: "粗细"),
                            value: currentStrokeWidth,
                            min: 0,
                            onPreview: { value in
                                guard !id.isEmpty else { return }
                                let cleaned = value.map(normalizeZero)
                                Task { @MainActor in
                                    await model.preview(id, key: "strokeWidth", value: cleaned.map { $0 as Any })
                                }
                            },
                            onCommit: { value in
                                guard !id.isEmpty else { return }
                                let next = normalizeZero(value)
                                Task { @MainActor in
                                    if next > 0 {
                                        if abs(next - currentStrokeWidth) < 1e-9 {
                                            await model.preview(id, key: "strokeWidth", value: nil)
                                            return
                                        }
                                        await model.run(["type": "setImageProps", "id": id, "strokeWidth": next])
                                    } else {
                                        await model.run(["type": "setImageProps", "id": id, "stroke": "none"])
                                    }
                                }
                            }
                        )
                        .frame(maxWidth: .infinity)

                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 0)
                            .accessibilityHidden(true)
                    }
                }
            }

            InspectorShadowFields(
                value: currentShadow,
                fallbackColor: "rgba(0,0,0,0.35):40:0:16",
                onPreview: { shadow in
                    guard !id.isEmpty else { return }
                    Task { @MainActor in
                        await model.preview(id, key: "shadow", value: shadow.map { $0 as Any })
                    }
                },
                onCommit: { shadow in
                    guard !id.isEmpty else { return }
                    let trimmed = shadow.trimmingCharacters(in: .whitespacesAndNewlines)
                    let next = trimmed.isEmpty ? "none" : trimmed
                    let existing = currentShadow ?? "none"
                    Task { @MainActor in
                        if next == existing {
                            await model.preview(id, key: "shadow", value: nil)
                            return
                        }
                        await model.run(["type": "setImageProps", "id": id, "shadow": next])
                    }
                }
            )
        }
    }

    // MARK: - 调色

    private var colorAdjustSection: some View {
        let model = self.model
        let id = layerID
        let currentFilters = filters

        return InspectorSection(String(localized: "调色")) {
            ForEach(Self.filterSpecs) { spec in
                let current = currentFilters[spec.key] ?? 0
                InspectorSlider(
                    spec.label,
                    value: current,
                    range: spec.range,
                    step: 0.02,
                    display: formatFilterPercent,
                    onPreview: { value in
                        guard !id.isEmpty else { return }
                        if let value {
                            let next = mergingFilter(currentFilters, key: spec.key, value: cleanFilterValue(value))
                            Task { @MainActor in
                                await model.preview(id, key: "filters", value: next)
                            }
                        } else {
                            Task { @MainActor in
                                await model.preview(id, key: "filters", value: nil)
                            }
                        }
                    },
                    onCommit: { value in
                        guard !id.isEmpty else { return }
                        let cleaned = cleanFilterValue(value)
                        Task { @MainActor in
                            if abs(cleaned - current) < 1e-6 {
                                await model.preview(id, key: "filters", value: nil)
                                return
                            }
                            let next = mergingFilter(currentFilters, key: spec.key, value: cleaned)
                            await model.run(["type": "setImageProps", "id": id, "filters": next])
                        }
                    }
                )
            }

            HStack(spacing: 8 * scale) {
                ImageToggleButton(
                    String(localized: "黑白"),
                    systemImage: "circle.lefthalf.filled",
                    isOn: filterToggleBinding(key: "grayscale", currentFilters: currentFilters)
                )

                ImageToggleButton(
                    String(localized: "复古"),
                    systemImage: "camera.filters",
                    isOn: filterToggleBinding(key: "sepia", currentFilters: currentFilters)
                )
            }

            if anyFilter {
                InspectorButton(String(localized: "全部还原"), systemImage: "arrow.counterclockwise") {
                    guard !id.isEmpty else { return }
                    Task { @MainActor in
                        await model.preview(id, key: "filters", value: nil)
                        await model.run([
                            "type": "setImageProps",
                            "id": id,
                            "filters": Self.zeroFilters,
                        ])
                    }
                }
            }
        }
    }

    // MARK: - Bindings & Actions

    private func flipBinding(key: String, current: Bool) -> Binding<Bool> {
        let model = self.model
        let id = layerID
        return Binding(
            get: { current },
            set: { next in
                guard !id.isEmpty, next != current else { return }
                Task { @MainActor in
                    await model.run(["type": "setImageProps", "id": id, key: next])
                }
            }
        )
    }

    private var strokeToggleBinding: Binding<Bool> {
        let model = self.model
        let id = layerID
        let currentOn = strokeColor != nil
        return Binding(
            get: { currentOn },
            set: { next in
                guard !id.isEmpty, next != currentOn else { return }
                Task { @MainActor in
                    if next {
                        await model.run([
                            "type": "setImageProps",
                            "id": id,
                            "stroke": "#ffffff",
                            "strokeWidth": 16,
                        ])
                    } else {
                        await model.run([
                            "type": "setImageProps",
                            "id": id,
                            "stroke": "none",
                        ])
                    }
                }
            }
        )
    }

    private func filterToggleBinding(key: String, currentFilters: [String: Double]) -> Binding<Bool> {
        let model = self.model
        let id = layerID
        let currentOn = (currentFilters[key] ?? 0) > 0
        return Binding(
            get: { currentOn },
            set: { next in
                guard !id.isEmpty, next != currentOn else { return }
                let updated = mergingFilter(currentFilters, key: key, value: next ? 1 : 0)
                Task { @MainActor in
                    await model.run(["type": "setImageProps", "id": id, "filters": updated])
                }
            }
        )
    }

    private func runCutout(for id: String, action: CutoutAction) {
        guard !id.isEmpty, cutoutBusyByLayer[id] == nil else { return }
        cutoutBusyByLayer[id] = action.busyLabel
        Task {
            defer { cutoutBusyByLayer.removeValue(forKey: id) }
            await model.run(action.command(id: id))
        }
    }

    private func uploadReplacement(for id: String) {
        #if os(macOS)
        guard !id.isEmpty, !pickingFile, !uploadingLayers.contains(id) else { return }
        pickingFile = true
        Task {
            let fileURL: URL?
            do {
                defer { pickingFile = false }
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.allowedContentTypes = [.image]

                let response: NSApplication.ModalResponse
                if let window = model.web?.window ?? NSApp.keyWindow {
                    response = await panel.beginSheetModal(for: window)
                } else {
                    response = panel.runModal()
                }
                fileURL = response == .OK ? panel.url : nil
            }
            guard let fileURL else { return }

            guard model.base != nil else {
                model.error = String(localized: "服务尚未就绪，请稍后再试")
                return
            }

            uploadingLayers.insert(id)
            defer { uploadingLayers.remove(id) }

            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try readLocalImageFile(at: fileURL)
                }.value
                let url = try await model.uploadAsset(file.data, filename: file.filename, mime: file.mime)
                guard !url.isEmpty else { return }
                await model.run(["type": "replaceImage", "id": id, "url": url])
            } catch is CancellationError {
                return
            } catch {
                model.error = error.localizedDescription
            }
        }
        #else
        guard !id.isEmpty, !pickingPhoto, !uploadingLayers.contains(id) else { return }
        photoTargetLayerID = id
        pickingPhoto = true
        #endif
    }

    #if !os(macOS)
    private func uploadReplacementPhoto(_ item: PhotosPickerItem, for id: String) {
        guard !id.isEmpty, !uploadingLayers.contains(id) else { return }
        guard model.base != nil else {
            model.error = String(localized: "服务尚未就绪，请稍后再试")
            return
        }

        uploadingLayers.insert(id)
        Task {
            defer { uploadingLayers.remove(id) }
            do {
                guard let raw = try await item.loadTransferable(type: Data.self) else {
                    model.error = String(localized: "读不到这张照片")
                    return
                }
                let types = item.supportedContentTypes
                let file = await Task.detached(priority: .userInitiated) {
                    prepareReplacementPhoto(raw, types: types)
                }.value
                let url = try await model.uploadAsset(file.data, filename: file.filename, mime: file.mime)
                guard !url.isEmpty else { return }
                await model.run(["type": "replaceImage", "id": id, "url": url])
            } catch is CancellationError {
                return
            } catch {
                model.error = error.localizedDescription
            }
        }
    }
    #endif

    // MARK: - Constants

    private static let filterSpecs: [ImageFilterSpec] = [
        ImageFilterSpec(key: "brightness", label: String(localized: "亮度"), range: -1...1),
        ImageFilterSpec(key: "contrast", label: String(localized: "对比度"), range: -1...1),
        ImageFilterSpec(key: "saturation", label: String(localized: "饱和度"), range: -1...1),
        ImageFilterSpec(key: "blur", label: String(localized: "模糊"), range: 0...1),
    ]

    private static let zeroFilters: [String: Double] = [
        "brightness": 0,
        "contrast": 0,
        "saturation": 0,
        "blur": 0,
        "grayscale": 0,
        "sepia": 0,
    ]
}

// MARK: - Supporting Views & Helpers

private struct ImageFilterSpec: Identifiable {
    let key: String
    let label: String
    let range: ClosedRange<Double>
    var id: String { key }
}

private enum CutoutAction: Sendable {
    case general
    case portrait
    case restore

    var busyLabel: String {
        switch self {
        case .general, .portrait: String(localized: "抠图中…")
        case .restore: String(localized: "恢复中…")
        }
    }

    func command(id: String) -> [String: Any] {
        switch self {
        case .general: ["type": "removeBackground", "id": id, "model": "general"]
        case .portrait: ["type": "removeBackground", "id": id, "model": "portrait"]
        case .restore: ["type": "removeBackground", "id": id, "restore": true]
        }
    }
}

private struct ImageToggleButton: View {
    let title: String
    let systemImage: String?
    @Binding var isOn: Bool

    @Environment(\.interfaceScale) private var scale

    init(_ title: String, systemImage: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.systemImage = systemImage
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 4 * scale) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .scaledFont(.subheadline)
                }
                Text(title)
                    .scaledFont(.callout)
                    .lineLimit(1)
            }
            #if os(macOS)
            .frame(maxWidth: .infinity)
            #else
            .frame(maxWidth: .infinity, minHeight: 28)
            #endif
        }
        .toggleStyle(.button)
        #if os(macOS)
        .controlSize(.small)
        .frame(maxWidth: .infinity)
        #else
        .controlSize(.regular)
        .frame(maxWidth: .infinity, minHeight: 44)
        #endif
    }
}

private struct LocalImagePayload: Sendable {
    let data: Data
    let filename: String
    let mime: String
}

#if os(macOS)
private func readLocalImageFile(at url: URL) throws -> LocalImagePayload {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
        if accessed {
            url.stopAccessingSecurityScopedResource()
        }
    }
    let data = try Data(contentsOf: url)
    let filename = url.lastPathComponent.isEmpty ? "image.png" : url.lastPathComponent
    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        ?? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.preferredMIMEType
        ?? "image/png"
    return LocalImagePayload(data: data, filename: filename, mime: mime)
}
#else
private func prepareReplacementPhoto(_ raw: Data, types: [UTType]) -> LocalImagePayload {
    let stamp = Int(Date().timeIntervalSince1970)
    if types.contains(where: { $0.conforms(to: .png) }) {
        return LocalImagePayload(data: raw, filename: "IMG_\(stamp).png", mime: "image/png")
    }
    if types.contains(where: { $0.conforms(to: .jpeg) }) {
        return LocalImagePayload(data: raw, filename: "IMG_\(stamp).jpg", mime: "image/jpeg")
    }
    if let image = UIImage(data: raw), let jpeg = image.jpegData(compressionQuality: 0.9) {
        return LocalImagePayload(data: jpeg, filename: "IMG_\(stamp).jpg", mime: "image/jpeg")
    }
    return LocalImagePayload(data: raw, filename: "IMG_\(stamp).jpg", mime: "image/jpeg")
}
#endif

private func normalizeZero(_ value: Double) -> Double {
    value == 0 ? 0 : value
}

private func cleanFilterValue(_ value: Double) -> Double {
    let rounded = (value * 1000).rounded() / 1000
    return rounded == 0 ? 0 : rounded
}

private func formatFilterPercent(_ value: Double) -> String {
    let percent = Int((value * 100).rounded())
    return percent > 0 ? "+\(percent)" : "\(percent)"
}

private func mergingFilter(_ base: [String: Double], key: String, value: Double) -> [String: Double] {
    var next = base
    next[key] = value
    return next
}
