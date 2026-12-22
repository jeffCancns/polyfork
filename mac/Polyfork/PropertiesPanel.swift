#if os(macOS)
import AppKit
#else
import CoreText
import UIKit
#endif
import SwiftUI

// MARK: - PropertiesPanel

/// The native macOS properties inspector on the right edge of the editor window.
/// Shows canvas settings when nothing is selected, multi-layer actions when
/// several layers are selected, and layer properties when one layer is selected.
struct PropertiesPanel: View {
    let model: EditorModel

    @Environment(\.interfaceScale) private var scale
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    #if os(macOS)
    private enum PanelTab: Hashable {
        case properties
        case comments
    }

    private var tabBinding: Binding<PanelTab> {
        Binding(
            get: { model.state.rightPanel == "comments" ? .comments : .properties },
            set: { next in
                switch next {
                case .comments:
                    guard model.state.rightPanel != "comments" else { return }
                    Task { @MainActor in
                        await model.showComments()
                    }
                case .properties:
                    guard model.state.rightPanel != "properties" else { return }
                    Task { @MainActor in
                        await model.showProperties()
                    }
                }
            }
        )
    }
    #endif

    var body: some View {
        if model.connected {
            VStack(spacing: 0) {
                #if os(iOS)
                if horizontalSizeClass == .regular {
                    Text(String(localized: "属性"))
                        .scaledFont(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 14 * scale)
                    Divider()
                }
                #else
                if model.state.viewOnly {
                    // A template on view: its layers can be looked at, not changed.
                    Text(String(localized: "属性"))
                        .scaledFont(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14 * scale)
                        .padding(.top, 12 * scale)
                        .padding(.bottom, 8 * scale)
                } else {
                Picker(String(localized: "面板切换"), selection: tabBinding) {
                    Text(String(localized: "属性"))
                        .scaledFont(.callout)
                        .tag(PanelTab.properties)
                    Text(String(localized: "AI改图"))
                        .scaledFont(.callout)
                        .tag(PanelTab.comments)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .padding(.horizontal, 14 * scale)
                .padding(.top, 10 * scale)
                .padding(.bottom, 8 * scale)
                }

                Divider()
                #endif

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        inspectorContent
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(model.state.viewOnly)
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(String(localized: "完成")) {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder),
                            to: nil,
                            from: nil,
                            for: nil
                        )
                    }
                }
            }
            #endif
        }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        let selection = model.state.selection
        if selection.count > 1 {
            MultiSection(model: model, selection: selection)
        } else if let layer = selection.first {
            LayerSection(model: model, layer: layer)
                .id(layer["id"].string ?? "")
        } else {
            CanvasSection(model: model)
        }
    }
}

// MARK: - CanvasSection

private struct InspectorCanvasPreset: Identifiable {
    let key: String
    let name: String
    let width: Int
    let height: Int
    var id: String { key }
}

private let inspectorCanvasPresets: [InspectorCanvasPreset] = [
    InspectorCanvasPreset(key: "xhs-3-4", name: String(localized: "小红书封面 3:4"), width: 1242, height: 1656),
    InspectorCanvasPreset(key: "xhs-1-1", name: String(localized: "小红书方图 1:1"), width: 1080, height: 1080),
    InspectorCanvasPreset(key: "xhs-4-3", name: String(localized: "小红书宽图 4:3"), width: 1440, height: 1080),
    InspectorCanvasPreset(key: "bili-16-9", name: String(localized: "B站封面 16:9"), width: 1920, height: 1080),
    InspectorCanvasPreset(key: "wx-9-16", name: String(localized: "视频号竖屏 9:16"), width: 1080, height: 1920),
    InspectorCanvasPreset(key: "mp-900-383", name: String(localized: "公众号头图 900:383"), width: 900, height: 383),
    InspectorCanvasPreset(key: "douyin-3-4", name: String(localized: "抖音封面 3:4"), width: 1080, height: 1440),
    InspectorCanvasPreset(key: "yt-16-9", name: String(localized: "YouTube 缩略图 16:9"), width: 1280, height: 720),
    InspectorCanvasPreset(key: "tiktok-9-16", name: String(localized: "TikTok 封面 9:16"), width: 1080, height: 1920),
    InspectorCanvasPreset(key: "ig-reels-9-16", name: "Instagram Reels 9:16", width: 1080, height: 1920),
    InspectorCanvasPreset(key: "ig-4-5", name: String(localized: "Instagram 帖子 4:5"), width: 1080, height: 1350),
]

private struct CanvasSection: View {
    let model: EditorModel

    @Environment(\.interfaceScale) private var scale

    private var canvas: JSONValue { model.state.canvas }
    private var width: Double { canvas["width"].double ?? 1242 }
    private var height: Double { canvas["height"].double ?? 1656 }
    private var background: String? { canvas["background"].string }
    private var backgroundImage: String? {
        guard let image = canvas["backgroundImage"].string,
              !image.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return image
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeader(kicker: String(localized: "没有选中图层")) {
                Text(String(localized: "画布"))
                    .scaledFont(.title3, weight: .semibold)
                    .foregroundStyle(.primary)
            }

            InspectorSection(String(localized: "尺寸")) {
                HStack(spacing: 8 * scale) {
                    InspectorNumberField(
                        String(localized: "宽"),
                        value: width,
                        min: 1,
                        max: 20000,
                        onPreview: { next in
                            Task { @MainActor in
                                await model.preview("", key: "canvasWidth", value: next)
                            }
                        },
                        onCommit: { next in
                            guard numbersDiffer(next, width) else { return }
                            let currentHeight = height
                            Task { @MainActor in
                                await model.run(["type": "setCanvasSize", "width": next, "height": currentHeight])
                            }
                        }
                    )

                    InspectorNumberField(
                        String(localized: "高"),
                        value: height,
                        min: 1,
                        max: 20000,
                        onPreview: { next in
                            Task { @MainActor in
                                await model.preview("", key: "canvasHeight", value: next)
                            }
                        },
                        onCommit: { next in
                            guard numbersDiffer(next, height) else { return }
                            let currentWidth = width
                            Task { @MainActor in
                                await model.run(["type": "setCanvasSize", "width": currentWidth, "height": next])
                            }
                        }
                    )
                }

                Menu {
                    ForEach(inspectorCanvasPresets) { preset in
                        Button {
                            let key = preset.key
                            Task { @MainActor in
                                await model.run(["type": "setCanvasSize", "preset": key])
                            }
                        } label: {
                            Text("\(preset.name) · \(preset.width)×\(preset.height)")
                                .scaledFont(.callout)
                        }
                    }
                } label: {
                    Text(String(localized: "换成常用尺寸…"))
                        .scaledFont(.callout)
                        #if os(macOS)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        #else
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        #endif
                }
                #if os(macOS)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                #else
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .frame(maxWidth: .infinity, minHeight: 44)
                #endif
            }

            InspectorSection(String(localized: "背景")) {
                InspectorColorField(
                    String(localized: "颜色"),
                    color: backgroundImage != nil ? nil : background,
                    allowsClear: true,
                    onCommit: { next in
                        let target = next ?? "transparent"
                        let current = backgroundImage != nil ? "" : (background ?? "transparent")
                        guard target.caseInsensitiveCompare(current) != .orderedSame else { return }
                        Task { @MainActor in
                            await model.run(["type": "setBackground", "color": target])
                        }
                    }
                )

                HStack(spacing: 6 * scale) {
                    InspectorButton(
                        backgroundImage != nil ? String(localized: "更换背景图") : String(localized: "用图片做背景"),
                        systemImage: "photo"
                    ) {
                        Task { @MainActor in
                            await model.pickBackground()
                        }
                    }

                    if backgroundImage != nil {
                        InspectorButton(String(localized: "去掉背景图"), help: String(localized: "移除背景图，回到纯色")) {
                            Task { @MainActor in
                                await model.run(["type": "setBackground", "color": "#ffffff"])
                            }
                        }
                    }
                }
            }

            Divider()

            #if os(macOS)
            Text(String(localized: "点选图层即可编辑，按住 ⇧ 或 ⌘ 可多选。图片可以直接拖进画布或 ⌘V 粘贴，按 ? 查看全部快捷键。"))
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14 * scale)
                .padding(.vertical, 12 * scale)
            #else
            Text(String(localized: "点选画布上的图层即可编辑属性，也可以从右上角打开图层列表切换。"))
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16 * scale)
                .padding(.vertical, 12 * scale)
            #endif
        }
    }
}

// MARK: - MultiSection

private struct MultiSection: View {
    let model: EditorModel
    let selection: [JSONValue]

    @Environment(\.interfaceScale) private var scale
    @State private var alignToCanvas = false

    private var ids: [String] {
        selection.compactMap { $0["id"].string }
    }

    private var groupIDs: [String] {
        selection.filter { $0["type"].string == "group" }.compactMap { $0["id"].string }
    }

    private var namesSummary: String {
        selection.reversed().compactMap { $0["name"].string }.joined(separator: "、")
    }

    private var targetBinding: Binding<Bool> {
        Binding(
            get: { alignToCanvas },
            set: { alignToCanvas = $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeader(kicker: String(localized: "多选")) {
                Text(String(localized: "\(selection.count) 个图层"))
                    .scaledFont(.title3, weight: .semibold, monospacedDigits: true)
                    .foregroundStyle(.primary)

                if !namesSummary.isEmpty {
                    Text(namesSummary)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            InspectorAccessorySection(String(localized: "对齐")) {
                Picker(String(localized: "对齐参考"), selection: targetBinding) {
                    Text(String(localized: "彼此"))
                        .scaledFont(.caption)
                        .tag(false)
                    Text(String(localized: "画布"))
                        .scaledFont(.caption)
                        .tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                #if os(macOS)
                .controlSize(.mini)
                .frame(width: 92 * scale)
                #else
                .controlSize(.regular)
                .frame(width: 112 * scale)
                .frame(minHeight: 44)
                #endif
                .help(alignToCanvas ? String(localized: "一起对齐到画布") : String(localized: "对齐到选中图层的整体外框"))
            } content: {
                AlignRow { h, v in
                    let layerIDs = ids
                    guard !layerIDs.isEmpty else { return }
                    let target = alignToCanvas ? "canvas" : "selection"
                    Task { @MainActor in
                        var cmd: [String: Any] = ["type": "alignLayers", "ids": layerIDs, "to": target]
                        if let h { cmd["h"] = h }
                        if let v { cmd["v"] = v }
                        await model.run(cmd)
                    }
                }

                HStack(spacing: 8 * scale) {
                    InspectorButton(
                        String(localized: "水平等距"),
                        help: selection.count < 3 ? String(localized: "至少选 3 个图层") : String(localized: "首尾不动，中间等距")
                    ) {
                        let layerIDs = ids
                        guard layerIDs.count >= 3 else { return }
                        Task { @MainActor in
                            await model.run(["type": "distributeLayers", "ids": layerIDs, "axis": "h"])
                        }
                    }
                    .disabled(selection.count < 3)

                    InspectorButton(
                        String(localized: "垂直等距"),
                        help: selection.count < 3 ? String(localized: "至少选 3 个图层") : String(localized: "首尾不动，中间等距")
                    ) {
                        let layerIDs = ids
                        guard layerIDs.count >= 3 else { return }
                        Task { @MainActor in
                            await model.run(["type": "distributeLayers", "ids": layerIDs, "axis": "v"])
                        }
                    }
                    .disabled(selection.count < 3)
                }
            }

            InspectorSection(String(localized: "操作")) {
                HStack(spacing: 8 * scale) {
                    InspectorButton(String(localized: "编组"), help: String(localized: "编组 ⌘G")) {
                        let layerIDs = ids
                        guard !layerIDs.isEmpty else { return }
                        Task { @MainActor in
                            await model.runSelect(["type": "groupLayers", "ids": layerIDs])
                        }
                    }

                    if !groupIDs.isEmpty {
                        InspectorButton(String(localized: "解散编组")) {
                            let targetGroups = groupIDs
                            guard !targetGroups.isEmpty else { return }
                            Task { @MainActor in
                                let commands: [[String: Any]] = targetGroups.map { ["type": "ungroupLayers", "id": $0] }
                                await model.runSelect(["type": "batch", "commands": commands])
                            }
                        }
                    } else {
                        InspectorButton(String(localized: "复制"), help: String(localized: "复制 ⌘D")) {
                            let layerIDs = ids
                            guard !layerIDs.isEmpty else { return }
                            Task { @MainActor in
                                let commands: [[String: Any]] = layerIDs.map { ["type": "duplicateLayer", "id": $0] }
                                await model.runSelect(["type": "batch", "commands": commands])
                            }
                        }
                    }
                }

                InspectorButton(String(localized: "删除这 \(selection.count) 个图层"), role: .destructive) {
                    let layerIDs = ids
                    guard !layerIDs.isEmpty else { return }
                    Task { @MainActor in
                        let commands: [[String: Any]] = layerIDs.map { ["type": "removeLayer", "id": $0] }
                        await model.run(["type": "batch", "commands": commands])
                    }
                }
            }
        }
    }
}

// MARK: - LayerSection

private struct LayerSection: View {
    let model: EditorModel
    let layer: JSONValue

    @Environment(\.interfaceScale) private var scale

    private var layerID: String { layer["id"].string ?? "" }
    private var layerName: String { layer["name"].string ?? "" }
    private var layerType: String { layer["type"].string ?? "" }
    private var visible: Bool { layer["visible"].bool ?? true }
    private var locked: Bool { layer["locked"].bool ?? false }
    private var x: Double { layer["x"].double ?? 0 }
    private var y: Double { layer["y"].double ?? 0 }
    private var width: Double { layer["width"].double ?? 0 }
    private var height: Double { layer["height"].double ?? 0 }
    private var rotation: Double { layer["rotation"].double ?? 0 }
    private var opacity: Double { layer["opacity"].double ?? 1 }
    private var childrenCount: Int { layer["children"].array?.count ?? 0 }
    private var shapeKind: String { layer["shape"]["kind"].string ?? "" }

    private var realRows: [EditorLayerRow] {
        model.state.rows.filter { !$0.isBackground }
    }

    // `model.state.rows` is front-to-back, so first is top and last is bottom.
    private var isTop: Bool { realRows.first?.id == layerID }
    private var isBottom: Bool { realRows.last?.id == layerID }

    private var typeKicker: String {
        switch layerType {
        case "text": String(localized: "文字图层")
        case "image": String(localized: "图片图层")
        case "shape": String(localized: "形状图层")
        case "group": String(localized: "编组 · \(childrenCount) 个图层")
        default: String(localized: "图层")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeader(kicker: typeKicker) {
                LayerNameField(name: layerName) { nextName in
                    let id = layerID
                    Task { @MainActor in
                        await model.run(["type": "renameLayer", "id": id, "name": nextName])
                    }
                }
            } trailing: {
                HStack(spacing: 2 * scale) {
                    InspectorIconButton(
                        systemImage: visible ? "eye" : "eye.slash",
                        isActive: !visible,
                        activeColor: .primary,
                        help: visible ? String(localized: "隐藏") : String(localized: "显示"),
                        accessibilityLabel: visible ? String(localized: "隐藏") : String(localized: "显示")
                    ) {
                        let id = layerID
                        let next = !visible
                        Task { @MainActor in
                            await model.run(["type": "setVisible", "id": id, "visible": next])
                        }
                    }

                    InspectorIconButton(
                        systemImage: locked ? "lock.fill" : "lock.open",
                        isActive: locked,
                        activeColor: .accentColor,
                        help: locked ? String(localized: "解锁") : String(localized: "锁定"),
                        accessibilityLabel: locked ? String(localized: "解锁") : String(localized: "锁定")
                    ) {
                        let id = layerID
                        let next = !locked
                        Task { @MainActor in
                            await model.run(["type": "setLocked", "id": id, "locked": next])
                        }
                    }
                }
                .padding(.top, 10 * scale)
            }

            InspectorSection(String(localized: "层级")) {
                HStack(spacing: 4 * scale) {
                    InspectorButton(String(localized: "置底"), help: String(localized: "置底 ⇧⌘[")) {
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "sendToBack", "id": id])
                        }
                    }
                    .disabled(isBottom)

                    InspectorButton(String(localized: "下移"), help: String(localized: "下移 ⌘[")) {
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "sendBackward", "id": id])
                        }
                    }
                    .disabled(isBottom)

                    InspectorButton(String(localized: "上移"), help: String(localized: "上移 ⌘]")) {
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "bringForward", "id": id])
                        }
                    }
                    .disabled(isTop)

                    InspectorButton(String(localized: "置顶"), help: String(localized: "置顶 ⇧⌘]")) {
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "bringToFront", "id": id])
                        }
                    }
                    .disabled(isTop)
                }
            }

            switch layerType {
            case "text":
                TextProperties(model: model, layer: layer)
            case "image":
                ImageProperties(model: model, layer: layer)
            case "shape":
                if shapeKind == "line" {
                    LineSection(model: model, layer: layer)
                } else {
                    ShapeSection(model: model, layer: layer)
                }
            case "group":
                InspectorSection(String(localized: "编组")) {
                    Text(String(localized: "这几个图层作为一个整体移动、缩放、旋转。要单独改其中某个，先解散。"))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    InspectorButton(String(localized: "解散编组"), help: String(localized: "解散编组 ⇧⌘G")) {
                        let id = layerID
                        Task { @MainActor in
                            await model.runSelect(["type": "ungroupLayers", "id": id])
                        }
                    }
                }
            default:
                EmptyView()
            }

            InspectorSection(String(localized: "位置")) {
                VStack(spacing: 8 * scale) {
                    HStack(spacing: 8 * scale) {
                        InspectorNumberField(
                            "X",
                            value: x,
                            onPreview: { next in
                                let id = layerID
                                Task { @MainActor in
                                    await model.preview(id, key: "x", value: next)
                                }
                            },
                            onCommit: { next in
                                guard numbersDiffer(next, x) else { return }
                                let id = layerID
                                let currentY = y
                                Task { @MainActor in
                                    await model.run(["type": "moveLayer", "id": id, "x": next, "y": currentY])
                                }
                            }
                        )

                        InspectorNumberField(
                            "Y",
                            value: y,
                            onPreview: { next in
                                let id = layerID
                                Task { @MainActor in
                                    await model.preview(id, key: "y", value: next)
                                }
                            },
                            onCommit: { next in
                                guard numbersDiffer(next, y) else { return }
                                let id = layerID
                                let currentX = x
                                Task { @MainActor in
                                    await model.run(["type": "moveLayer", "id": id, "x": currentX, "y": next])
                                }
                            }
                        )
                    }

                    HStack(spacing: 8 * scale) {
                        InspectorNumberField(
                            String(localized: "宽"),
                            value: width,
                            min: 1,
                            onPreview: { next in
                                let id = layerID
                                Task { @MainActor in
                                    await model.preview(id, key: "width", value: next)
                                }
                            },
                            onCommit: { next in
                                guard numbersDiffer(next, width) else { return }
                                let id = layerID
                                Task { @MainActor in
                                    await model.run(["type": "resizeLayer", "id": id, "width": next])
                                }
                            }
                        )

                        if layerType == "text" {
                            rotationField
                        } else {
                            InspectorNumberField(
                                String(localized: "高"),
                                value: height,
                                min: 1,
                                onPreview: { next in
                                    let id = layerID
                                    Task { @MainActor in
                                        await model.preview(id, key: "height", value: next)
                                    }
                                },
                                onCommit: { next in
                                    guard numbersDiffer(next, height) else { return }
                                    let id = layerID
                                    let currentWidth = width
                                    Task { @MainActor in
                                        await model.run(["type": "resizeLayer", "id": id, "width": currentWidth, "height": next])
                                    }
                                }
                            )
                        }
                    }

                    if layerType != "text" {
                        HStack(spacing: 8 * scale) {
                            rotationField
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: 1)
                                .accessibilityHidden(true)
                        }
                    }
                }

                InspectorSlider(
                    String(localized: "不透明度"),
                    value: opacity,
                    range: 0...1,
                    step: 0.01,
                    display: { "\(Int(($0 * 100).rounded()))%" },
                    onPreview: { next in
                        let id = layerID
                        Task { @MainActor in
                            await model.preview(id, key: "opacity", value: next)
                        }
                    },
                    onCommit: { next in
                        guard numbersDiffer(next, opacity) else { return }
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "setOpacity", "id": id, "opacity": next])
                        }
                    }
                )

                VStack(alignment: .leading, spacing: 6 * scale) {
                    Text(String(localized: "对齐到画布"))
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)

                    AlignRow { h, v in
                        let id = layerID
                        Task { @MainActor in
                            var cmd: [String: Any] = ["type": "alignLayer", "id": id]
                            if let h { cmd["h"] = h }
                            if let v { cmd["v"] = v }
                            await model.run(cmd)
                        }
                    }
                }

                if layerType != "text" {
                    HStack(spacing: 8 * scale) {
                        InspectorButton(String(localized: "铺满画布"), help: String(localized: "等比放大到盖满画布，多余部分裁到画布外")) {
                            let id = layerID
                            Task { @MainActor in
                                await model.run(["type": "fitToCanvas", "id": id, "mode": "cover"])
                            }
                        }

                        InspectorButton(String(localized: "完整放入"), help: String(localized: "等比缩放到完整放进画布")) {
                            let id = layerID
                            Task { @MainActor in
                                await model.run(["type": "fitToCanvas", "id": id, "mode": "contain"])
                            }
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 8 * scale) {
                InspectorButton(String(localized: "复制"), help: String(localized: "复制 ⌘D")) {
                    let id = layerID
                    Task { @MainActor in
                        await model.runSelect(["type": "duplicateLayer", "id": id])
                    }
                }

                InspectorButton(String(localized: "删除"), role: .destructive, help: String(localized: "删除 ⌫")) {
                    let id = layerID
                    Task { @MainActor in
                        await model.run(["type": "removeLayer", "id": id])
                    }
                }
            }
            .padding(.horizontal, 14 * scale)
            .padding(.vertical, 12 * scale)
        }
    }

    private var rotationField: some View {
        InspectorNumberField(
            String(localized: "旋转"),
            value: rotation,
            suffix: "°",
            onPreview: { next in
                let id = layerID
                Task { @MainActor in
                    await model.preview(id, key: "rotation", value: next)
                }
            },
            onCommit: { next in
                guard numbersDiffer(next, rotation) else { return }
                let id = layerID
                Task { @MainActor in
                    await model.run(["type": "rotateLayer", "id": id, "rotation": next])
                }
            }
        )
    }
}

private struct LayerNameField: View {
    let name: String
    let onCommit: (String) -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @State private var isFocused = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
        PlainCommitTextField(
            text: name,
            placeholder: String(localized: "图层名"),
            font: .systemFont(ofSize: (Font.TextStyle.title3.macPointSize * scale).rounded(), weight: .semibold),
            isEnabled: isEnabled,
            onFocusChange: { isFocused = $0 },
            onCommit: { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != name else { return nil }
                onCommit(trimmed)
                return trimmed
            }
        )
        .padding(.horizontal, 5 * scale)
        .padding(.vertical, 2 * scale)
        #if os(macOS)
        .background(
            shape.fill(
                isFocused
                    ? Color(nsColor: .textBackgroundColor)
                    : (isHovered && isEnabled ? Color(nsColor: .secondarySystemBackground) : Color.clear)
            )
        )
        #else
        .frame(minHeight: 44)
        .background(
            shape.fill(
                isFocused
                    ? Color(uiColor: .secondarySystemBackground)
                    : Color.clear
            )
        )
        #endif
        .overlay(
            shape.strokeBorder(
                isFocused ? Color.accentColor.opacity(0.7) : Color.clear,
                lineWidth: 1.5
            )
        )
        .padding(.horizontal, -5 * scale)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(String(localized: "点击改名"))
        .accessibilityLabel(String(localized: "图层名"))
    }
}

// MARK: - LineSection

private struct LineSection: View {
    let model: EditorModel
    let layer: JSONValue

    @Environment(\.interfaceScale) private var scale

    private var layerID: String { layer["id"].string ?? "" }
    private var style: JSONValue { layer["style"] }
    private var stroke: String { style["stroke"].string ?? "#1c1b18" }
    private var strokeWidth: Double { style["strokeWidth"].double ?? 4 }
    private var lineStyle: String { style["lineStyle"].string ?? "solid" }
    private var arrow: String { style["arrow"].string ?? "none" }

    var body: some View {
        InspectorSection(String(localized: "线条")) {
            InspectorColorField(
                String(localized: "颜色"),
                color: stroke,
                onCommit: { next in
                    guard let next, !next.isEmpty,
                          next.caseInsensitiveCompare(stroke) != .orderedSame else { return }
                    let id = layerID
                    Task { @MainActor in
                        await model.run(["type": "setShapeProps", "id": id, "stroke": next])
                    }
                }
            )

            HStack(spacing: 8 * scale) {
                InspectorNumberField(
                    String(localized: "粗细"),
                    value: strokeWidth,
                    min: 1,
                    max: 200,
                    onPreview: { next in
                        let id = layerID
                        Task { @MainActor in
                            await model.preview(id, key: "strokeWidth", value: next)
                        }
                    },
                    onCommit: { next in
                        guard numbersDiffer(next, strokeWidth) else { return }
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "setShapeProps", "id": id, "strokeWidth": next])
                        }
                    }
                )

                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
                    .accessibilityHidden(true)
            }

            InspectorSegmented(
                String(localized: "线型"),
                selection: lineStyle,
                options: [("solid", String(localized: "实线")), ("dashed", String(localized: "虚线"))]
            ) { next in
                let id = layerID
                Task { @MainActor in
                    await model.run(["type": "setShapeProps", "id": id, "lineStyle": next])
                }
            }

            InspectorSegmented(
                String(localized: "箭头"),
                selection: arrow,
                options: [("none", String(localized: "无")), ("end", String(localized: "单向")), ("both", String(localized: "双向"))]
            ) { next in
                let id = layerID
                Task { @MainActor in
                    await model.run(["type": "setShapeProps", "id": id, "arrow": next])
                }
            }
        }
    }
}

// MARK: - ShapeSection & ShapeFill

private struct ShapeSection: View {
    let model: EditorModel
    let layer: JSONValue

    @Environment(\.interfaceScale) private var scale

    private var layerID: String { layer["id"].string ?? "" }
    private var style: JSONValue { layer["style"] }
    private var shapeKind: String { layer["shape"]["kind"].string ?? "" }
    private var width: Double { layer["width"].double ?? 0 }
    private var height: Double { layer["height"].double ?? 0 }
    private var strokeColor: String? {
        guard let s = style["stroke"].string, !isNoneCSSColor(s) else { return nil }
        return s
    }
    private var strokeWidth: Double { style["strokeWidth"].double ?? 0 }
    private var hasStroke: Bool { strokeColor != nil && strokeWidth > 0 }
    private var cornerRadius: Double { style["cornerRadius"].double ?? 0 }
    private var maxCornerRadius: Double { max(0, (min(width, height) / 2).rounded()) }

    var body: some View {
        InspectorSection(String(localized: "外观")) {
            ShapeFillControl(model: model, layerID: layerID, style: style)

            InspectorColorField(
                String(localized: "描边"),
                color: hasStroke ? strokeColor : nil,
                allowsClear: true,
                onCommit: { next in
                    let id = layerID
                    if let next, !isNoneCSSColor(next) {
                        if hasStroke, let current = strokeColor,
                           next.caseInsensitiveCompare(current) == .orderedSame {
                            return
                        }
                        let targetWidth = strokeWidth > 0 ? strokeWidth : 4
                        Task { @MainActor in
                            await model.run(["type": "setShapeProps", "id": id, "stroke": next, "strokeWidth": targetWidth])
                        }
                    } else {
                        guard hasStroke else { return }
                        Task { @MainActor in
                            await model.run(["type": "setShapeProps", "id": id, "stroke": "", "strokeWidth": 0])
                        }
                    }
                }
            )

            if hasStroke || shapeKind == "rect" {
                HStack(spacing: 8 * scale) {
                    if hasStroke {
                        InspectorNumberField(
                            String(localized: "描边粗细"),
                            value: strokeWidth,
                            min: 0,
                            onPreview: { next in
                                let id = layerID
                                Task { @MainActor in
                                    await model.preview(id, key: "strokeWidth", value: next)
                                }
                            },
                            onCommit: { next in
                                guard numbersDiffer(next, strokeWidth) else { return }
                                let id = layerID
                                Task { @MainActor in
                                    await model.run(["type": "setShapeProps", "id": id, "strokeWidth": next])
                                }
                            }
                        )
                    }

                    if shapeKind == "rect" {
                        InspectorNumberField(
                            String(localized: "圆角"),
                            value: cornerRadius,
                            min: 0,
                            max: maxCornerRadius,
                            onPreview: { next in
                                let id = layerID
                                Task { @MainActor in
                                    await model.preview(id, key: "cornerRadius", value: next)
                                }
                            },
                            onCommit: { next in
                                guard numbersDiffer(next, cornerRadius) else { return }
                                let id = layerID
                                Task { @MainActor in
                                    await model.run(["type": "setShapeProps", "id": id, "cornerRadius": next])
                                }
                            }
                        )
                    }

                    if !(hasStroke && shapeKind == "rect") {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

private struct ShapeGradientStop: Equatable, Sendable {
    var color: String
    var opacity: Double

    var json: [String: Any] {
        ["color": color, "opacity": opacity]
    }
}

private struct ShapeLinearGradient: Equatable, Sendable {
    var angle: Double
    var stops: [ShapeGradientStop]

    var json: [String: Any] {
        [
            "type": "linear",
            "angle": angle,
            "stops": stops.map(\.json),
        ]
    }

    static func parse(_ value: JSONValue) -> ShapeLinearGradient? {
        guard value["type"].string == "linear",
              let angle = value["angle"].double, angle.isFinite,
              let rawStops = value["stops"].array, rawStops.count == 2 else {
            return nil
        }
        var parsed: [ShapeGradientStop] = []
        parsed.reserveCapacity(2)
        for item in rawStops {
            guard let color = item["color"].string,
                  !color.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let opacity = item["opacity"].double,
                  opacity.isFinite, opacity >= 0, opacity <= 1 else {
                return nil
            }
            parsed.append(ShapeGradientStop(color: color, opacity: opacity))
        }
        return ShapeLinearGradient(angle: angle, stops: parsed)
    }
}

private struct ShapeFillControl: View {
    let model: EditorModel
    let layerID: String
    let style: JSONValue

    @Environment(\.interfaceScale) private var scale
    @State private var rememberedGradient: ShapeLinearGradient?
    @State private var previewGradient: ShapeLinearGradient?
    @State private var clearPreviewTask: Task<Void, Never>?

    private var gradient: ShapeLinearGradient? {
        ShapeLinearGradient.parse(style["fillGradient"])
    }

    private var baseColor: String {
        if let fill = style["fill"].string, !isNoneCSSColor(fill) {
            return fill
        }
        return "#000000"
    }

    private var solidFill: String {
        style["fill"].string ?? "#000000"
    }

    private var activeGradient: ShapeLinearGradient? {
        previewGradient ?? gradient
    }

    private struct DirectionPreset: Identifiable {
        let angle: Double
        let name: String
        let symbol: String
        var id: Double { angle }
    }

    private static let directionPresets: [DirectionPreset] = [
        DirectionPreset(angle: 90, name: String(localized: "从左到右"), symbol: "arrow.right"),
        DirectionPreset(angle: 180, name: String(localized: "从上到下"), symbol: "arrow.down"),
        DirectionPreset(angle: 135, name: String(localized: "从左上到右下"), symbol: "arrow.down.right"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            InspectorSegmented(
                String(localized: "填充"),
                selection: gradient != nil ? "gradient" : "solid",
                options: [("solid", String(localized: "纯色")), ("gradient", String(localized: "渐变"))]
            ) { mode in
                if mode == "solid" {
                    if let gradient {
                        rememberedGradient = gradient
                    }
                    let hadPreview = previewGradient != nil
                    clearPreview()
                    let id = layerID
                    Task { @MainActor in
                        if hadPreview {
                            await model.preview(id, key: "fillGradient", value: nil)
                        }
                        await model.run(["type": "setShapeProps", "id": id, "fillGradient": NSNull()])
                    }
                } else {
                    let target = rememberedGradient ?? ShapeLinearGradient(
                        angle: 180,
                        stops: [
                            ShapeGradientStop(color: baseColor, opacity: 1),
                            ShapeGradientStop(color: baseColor, opacity: 0),
                        ]
                    )
                    commitGradient(target)
                }
            }

            if let gradient {
                let shown = activeGradient ?? gradient

                HStack(spacing: 6 * scale) {
                    ShapeGradientBar(gradient: shown)
                        .frame(height: 22 * scale)
                        .frame(maxWidth: .infinity)

                    InspectorIconButton(
                        systemImage: "arrow.left.arrow.right",
                        help: String(localized: "交换颜色"),
                        accessibilityLabel: String(localized: "交换渐变颜色")
                    ) {
                        var next = gradient
                        next.stops = [next.stops[1], next.stops[0]]
                        commitGradient(next)
                    }
                }

                VStack(alignment: .leading, spacing: 8 * scale) {
                    ForEach(0..<2, id: \.self) { index in
                        let stop = gradient.stops[index]
                        let stopLabel = index == 0 ? String(localized: "起点") : String(localized: "终点")
                        HStack(alignment: .bottom, spacing: 6 * scale) {
                            InspectorColorField(
                                stopLabel,
                                color: stop.color,
                                onPreview: { nextColor in
                                    guard let nextColor else {
                                        sendGradientPreview(nil)
                                        return
                                    }
                                    guard inspectorColor(nextColor) != nil else { return }
                                    var next = gradient
                                    next.stops[index].color = nextColor
                                    sendGradientPreview(next)
                                },
                                onCommit: { nextColor in
                                    guard let nextColor, inspectorColor(nextColor) != nil else { return }
                                    guard nextColor.caseInsensitiveCompare(stop.color) != .orderedSame else {
                                        sendGradientPreview(nil)
                                        return
                                    }
                                    var next = gradient
                                    next.stops[index].color = nextColor
                                    commitGradient(next)
                                }
                            )

                            VStack(alignment: .leading, spacing: 4 * scale) {
                                Text(String(localized: "不透明度"))
                                    .scaledFont(.caption)
                                    .foregroundStyle(.secondary)

                                InspectorNumberField(
                                    "",
                                    value: (stop.opacity * 100).rounded(),
                                    min: 0,
                                    max: 100,
                                    step: 1,
                                    suffix: "%",
                                    onPreview: { pct in
                                        guard let pct else {
                                            sendGradientPreview(nil)
                                            return
                                        }
                                        var next = gradient
                                        next.stops[index].opacity = clampOpacityPercent(pct)
                                        sendGradientPreview(next)
                                    },
                                    onCommit: { pct in
                                        let nextOpacity = clampOpacityPercent(pct)
                                        guard numbersDiffer(nextOpacity, stop.opacity) else {
                                            sendGradientPreview(nil)
                                            return
                                        }
                                        var next = gradient
                                        next.stops[index].opacity = nextOpacity
                                        commitGradient(next)
                                    }
                                )
                                .accessibilityLabel(String(localized: "\(stopLabel)不透明度"))
                            }
                            #if os(macOS)
                            .frame(width: 64 * scale)
                            #else
                            .frame(width: 84 * scale)
                            #endif
                        }
                    }
                }

                HStack(spacing: 6 * scale) {
                    InspectorNumberField(
                        String(localized: "角度"),
                        value: gradient.angle,
                        min: 0,
                        max: 360,
                        step: 1,
                        suffix: "°",
                        onPreview: { angle in
                            guard let angle else {
                                sendGradientPreview(nil)
                                return
                            }
                            var next = gradient
                            next.angle = angle
                            sendGradientPreview(next)
                        },
                        onCommit: { angle in
                            guard numbersDiffer(angle, gradient.angle) else {
                                sendGradientPreview(nil)
                                return
                            }
                            var next = gradient
                            next.angle = angle
                            commitGradient(next)
                        }
                    )

                    HStack(spacing: 2 * scale) {
                        ForEach(Self.directionPresets) { preset in
                            let selected = !numbersDiffer(shown.angle, preset.angle)
                            InspectorDirectionButton(
                                systemImage: preset.symbol,
                                isSelected: selected,
                                help: preset.name
                            ) {
                                guard numbersDiffer(gradient.angle, preset.angle) else { return }
                                var next = gradient
                                next.angle = preset.angle
                                commitGradient(next)
                            }
                        }
                    }
                    .padding(2 * scale)
                    #if os(macOS)
                    .background(
                        RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                            .fill(Color(nsColor: .secondarySystemBackground))
                    )
                    #else
                    .background(
                        RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemBackground))
                    )
                    #endif
                    .overlay(
                        RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                            .strokeBorder(Color.separatorLine.opacity(0.45), lineWidth: 1)
                    )
                }
            } else {
                InspectorColorField(
                    String(localized: "颜色"),
                    color: solidFill,
                    onCommit: { next in
                        guard let next, !isNoneCSSColor(next),
                              next.caseInsensitiveCompare(solidFill) != .orderedSame else { return }
                        let id = layerID
                        Task { @MainActor in
                            await model.run(["type": "setShapeProps", "id": id, "fill": next])
                        }
                    }
                )
            }
        }
        .onAppear {
            if let gradient {
                rememberedGradient = gradient
            }
        }
        .onChange(of: gradient) { _, next in
            if let next {
                rememberedGradient = next
            }
            clearPreview()
        }
        .onDisappear {
            clearPreviewTask?.cancel()
            clearPreviewTask = nil
        }
    }

    private func clampOpacityPercent(_ pct: Double) -> Double {
        ((min(max(pct, 0), 100)).rounded()) / 100.0
    }

    private func sendGradientPreview(_ next: ShapeLinearGradient?) {
        clearPreviewTask?.cancel()
        clearPreviewTask = nil
        previewGradient = next
        let id = layerID
        Task { @MainActor in
            await model.preview(id, key: "fillGradient", value: next?.json)
        }
    }

    private func commitGradient(_ next: ShapeLinearGradient) {
        rememberedGradient = next
        previewGradient = next
        clearPreviewTask?.cancel()
        clearPreviewTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            previewGradient = nil
        }
        let id = layerID
        Task { @MainActor in
            await model.run(["type": "setShapeProps", "id": id, "fillGradient": next.json])
        }
    }

    private func clearPreview() {
        clearPreviewTask?.cancel()
        clearPreviewTask = nil
        previewGradient = nil
    }
}

private struct ShapeGradientBar: View {
    let gradient: ShapeLinearGradient

    @Environment(\.interfaceScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
        ZStack {
            InspectorCheckerboard(tileSize: CGFloat(5 * scale))
            Canvas { context, size in
                guard gradient.stops.count == 2 else { return }
                let radians = gradient.angle * .pi / 180
                let dx = CGFloat(sin(radians))
                let dy = CGFloat(-cos(radians))
                let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
                let cx = size.width / 2
                let cy = size.height / 2
                let start = CGPoint(x: cx - dx * half, y: cy - dy * half)
                let end = CGPoint(x: cx + dx * half, y: cy + dy * half)
                let c0 = (inspectorColor(gradient.stops[0].color) ?? .black).opacity(gradient.stops[0].opacity)
                let c1 = (inspectorColor(gradient.stops[1].color) ?? .black).opacity(gradient.stops[1].opacity)
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(Gradient(colors: [c0, c1]), startPoint: start, endPoint: end)
                )
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.65), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

private struct InspectorDirectionButton: View {
    let systemImage: String
    let isSelected: Bool
    let help: String
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
        Button(action: action) {
            Image(systemName: systemImage)
                .scaledFont(.caption, weight: isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected || isHovered ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                #if os(macOS)
                .frame(width: 22 * scale, height: 20 * scale)
                .background(
                    shape.fill(
                        isSelected
                            ? Color(nsColor: .controlBackgroundColor)
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
                )
                #else
                .frame(width: 40, height: 44)
                .background(
                    shape.fill(
                        isSelected
                            ? Color(uiColor: .tertiarySystemBackground)
                            : Color.clear
                    )
                )
                #endif
                .shadow(color: isSelected ? Color.black.opacity(0.12) : .clear, radius: 1, y: 0.5)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Shared Inspector Controls (Internal Contract)

/// A titled inspector section with a divider above it.
struct InspectorSection<Content: View>: View {
    private let title: String
    private let content: () -> Content

    @Environment(\.interfaceScale) private var scale

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            #if os(macOS)
            VStack(alignment: .leading, spacing: 8 * scale) {
                if !title.isEmpty {
                    Text(title)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
                content()
            }
            .padding(.horizontal, 14 * scale)
            .padding(.top, 10 * scale)
            .padding(.bottom, 12 * scale)
            #else
            VStack(alignment: .leading, spacing: 10 * scale) {
                if !title.isEmpty {
                    Text(title)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
                content()
            }
            .padding(.horizontal, 16 * scale)
            .padding(.top, 12 * scale)
            .padding(.bottom, 14 * scale)
            #endif
        }
    }
}

/// A labelled number box (label inside on the left, like web NumField); drag on the label scrubs the value with preview;
/// typing previews nothing and commits on Return/blur; arrow keys ±1 (⇧ ±10) commit.
struct InspectorNumberField: View {
    private let label: String
    private let value: Double
    private let minValue: Double?
    private let maxValue: Double?
    private let step: Double
    private let suffix: String
    private let onPreview: ((Double?) -> Void)?
    private let onCommit: (Double) -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    @State private var isFocused = false
    @State private var isLabelHovered = false
    @State private var isScrubbing = false
    @State private var scrubStartValue: Double = 0
    @State private var scrubValue: Double?
    @State private var pendingScrubCommit: Double?
    @State private var pendingScrubResetTask: Task<Void, Never>?
    @State private var didSendScrubPreview = false
    #if os(macOS)
    @State private var cursorPushed = false
    #endif
    @State private var focusTrigger = 0

    init(
        _ label: String,
        value: Double,
        min: Double? = nil,
        max: Double? = nil,
        step: Double = 1,
        suffix: String = "",
        onPreview: ((Double?) -> Void)? = nil,
        onCommit: @escaping (Double) -> Void
    ) {
        self.label = label
        self.value = value
        self.minValue = min
        self.maxValue = max
        self.step = step
        self.suffix = suffix
        self.onPreview = onPreview
        self.onCommit = onCommit
    }

    private var displayedValue: Double {
        scrubValue ?? pendingScrubCommit ?? value
    }

    #if os(macOS)
    private var wantsResizeCursor: Bool {
        isEnabled && !label.isEmpty && (isLabelHovered || isScrubbing)
    }
    #endif

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)

        HStack(spacing: 4 * scale) {
            if !label.isEmpty {
                Text(label)
                    .scaledFont(.caption)
                    .foregroundStyle(
                        isScrubbing
                            ? AnyShapeStyle(Color.accentColor)
                            : (isLabelHovered && isEnabled
                                ? AnyShapeStyle(HierarchicalShapeStyle.primary)
                                : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    )
                    .fixedSize()
                    #if !os(macOS)
                    .frame(maxHeight: .infinity)
                    #endif
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onHover { isLabelHovered = $0 }
                    #endif
                    .onTapGesture {
                        guard isEnabled else { return }
                        focusTrigger += 1
                    }
                    .highPriorityGesture(scrubGesture)
            }

            NumberTextField(
                value: displayedValue,
                minValue: minValue,
                maxValue: maxValue,
                step: step,
                suffix: suffix,
                fontSize: (Font.TextStyle.callout.macPointSize * scale).rounded(),
                isEnabled: isEnabled,
                focusTrigger: focusTrigger,
                onFocusChange: { isFocused = $0 },
                onCommit: { committed in
                    pendingScrubResetTask?.cancel()
                    pendingScrubResetTask = nil
                    pendingScrubCommit = nil
                    onCommit(committed)
                }
            )
            #if os(macOS)
            .frame(maxWidth: .infinity)
            #else
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif

            if !suffix.isEmpty {
                Text(suffix)
                    .scaledFont(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard isEnabled else { return }
                        focusTrigger += 1
                    }
            }
        }
        .padding(.horizontal, 7 * scale)
        #if os(macOS)
        .frame(height: 24 * scale)
        .background(
            shape.fill(Color(nsColor: .textBackgroundColor))
                .onTapGesture {
                    guard isEnabled else { return }
                    focusTrigger += 1
                }
        )
        #else
        .frame(height: 44)
        .background(
            shape.fill(Color(uiColor: .secondarySystemBackground))
                .onTapGesture {
                    guard isEnabled else { return }
                    focusTrigger += 1
                }
        )
        #endif
        .overlay(
            shape.strokeBorder(
                isFocused ? Color.accentColor.opacity(0.75) : Color.separatorLine.opacity(0.75),
                lineWidth: isFocused ? 1.5 : 1
            )
        )
        .opacity(isEnabled ? 1 : 0.55)
        .onChange(of: value) { _, _ in
            pendingScrubResetTask?.cancel()
            pendingScrubResetTask = nil
            pendingScrubCommit = nil
        }
        #if os(macOS)
        .onChange(of: wantsResizeCursor) { _, wants in
            if wants && !cursorPushed {
                NSCursor.resizeLeftRight.push()
                cursorPushed = true
            } else if !wants && cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        #endif
        .onDisappear {
            pendingScrubResetTask?.cancel()
            pendingScrubResetTask = nil
            if isScrubbing || didSendScrubPreview {
                onPreview?(nil)
                isScrubbing = false
                scrubValue = nil
                didSendScrubPreview = false
            }
            #if os(macOS)
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var scrubGesture: some Gesture {
        #if os(macOS)
        let minDistance: CGFloat = 2
        #else
        let minDistance: CGFloat = 6
        #endif
        return DragGesture(minimumDistance: minDistance, coordinateSpace: .global)
            .onChanged { gesture in
                guard isEnabled else { return }
                if !isScrubbing {
                    isScrubbing = true
                    scrubStartValue = value
                    scrubValue = value
                    #if os(macOS)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #else
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                    #endif
                }
                let stepSize = (step > 0 && step.isFinite) ? step : 1
                #if os(macOS)
                let pointsPerStep: CGFloat = stepSize < 1 ? 4 : 1.5
                let multiplier: Double = NSEvent.modifierFlags.contains(.shift) ? 10 : 1
                #else
                let pointsPerStep: CGFloat = stepSize < 1 ? 6 : 2
                let multiplier: Double = 1
                #endif
                let deltaSteps = (gesture.translation.width / pointsPerStep).rounded()
                let rawNext = scrubStartValue + Double(deltaSteps) * stepSize * multiplier
                let next = clampAndQuantizeNumber(rawNext, min: minValue, max: maxValue, step: stepSize)
                if scrubValue == nil || numbersDiffer(next, scrubValue!) {
                    scrubValue = next
                    didSendScrubPreview = true
                    onPreview?(next)
                }
            }
            .onEnded { _ in
                guard isScrubbing else { return }
                let finalValue = scrubValue ?? scrubStartValue
                let changed = numbersDiffer(finalValue, scrubStartValue)
                isScrubbing = false
                scrubValue = nil
                if changed {
                    didSendScrubPreview = false
                    pendingScrubCommit = finalValue
                    pendingScrubResetTask?.cancel()
                    pendingScrubResetTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled else { return }
                        pendingScrubCommit = nil
                    }
                    onCommit(finalValue)
                } else {
                    if didSendScrubPreview {
                        onPreview?(nil)
                        didSendScrubPreview = false
                    }
                }
            }
    }
}

/// A label, a native Slider and the value text; previews while dragging (onPreview(nil) when cancelled), commits on release.
struct InspectorSlider: View {
    private let label: String
    private let value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let display: (Double) -> String
    private let onPreview: ((Double?) -> Void)?
    private let onCommit: (Double) -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isEditing = false
    @State private var dragStartValue: Double = 0
    @State private var dragValue: Double?
    @State private var pendingCommitValue: Double?
    @State private var pendingResetTask: Task<Void, Never>?
    @State private var didSendPreview = false

    init(
        _ label: String,
        value: Double,
        range: ClosedRange<Double>,
        step: Double = 0.01,
        display: @escaping (Double) -> String,
        onPreview: ((Double?) -> Void)? = nil,
        onCommit: @escaping (Double) -> Void
    ) {
        self.label = label
        self.value = value
        self.range = range
        self.step = step
        self.display = display
        self.onPreview = onPreview
        self.onCommit = onCommit
    }

    private var shownValue: Double {
        if isEditing, let dragValue {
            return dragValue
        }
        return pendingCommitValue ?? value
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { min(max(shownValue, range.lowerBound), range.upperBound) },
            set: { raw in
                let snapped = quantizeSliderValue(raw, in: range, step: step)
                if isEditing {
                    if dragValue == nil || numbersDiffer(snapped, dragValue!) {
                        dragValue = snapped
                        didSendPreview = true
                        onPreview?(snapped)
                    }
                } else {
                    let baseline = pendingCommitValue ?? value
                    guard numbersDiffer(snapped, baseline) else { return }
                    commitValue(snapped)
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                Text(label)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4 * scale)
                Text(display(shownValue))
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(.primary)
            }

            Slider(value: sliderBinding, in: range, onEditingChanged: handleEditingChanged)
                .labelsHidden()
                #if os(macOS)
                .controlSize(.small)
                #else
                .controlSize(.regular)
                .frame(minHeight: 44)
                #endif
                .accessibilityLabel(label)
                .accessibilityValue(display(shownValue))
        }
        .onChange(of: value) { _, _ in
            pendingResetTask?.cancel()
            pendingResetTask = nil
            pendingCommitValue = nil
        }
        .onDisappear {
            pendingResetTask?.cancel()
            pendingResetTask = nil
            if isEditing || didSendPreview {
                onPreview?(nil)
                isEditing = false
                dragValue = nil
                didSendPreview = false
            }
        }
    }

    private func handleEditingChanged(_ editing: Bool) {
        if editing {
            isEditing = true
            dragStartValue = value
            dragValue = value
            didSendPreview = false
        } else {
            let finalValue = dragValue ?? value
            let changed = numbersDiffer(finalValue, dragStartValue)
            isEditing = false
            dragValue = nil
            if changed {
                didSendPreview = false
                commitValue(finalValue)
            } else if didSendPreview {
                didSendPreview = false
                onPreview?(nil)
            }
        }
    }

    private func commitValue(_ next: Double) {
        pendingCommitValue = next
        pendingResetTask?.cancel()
        pendingResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            pendingCommitValue = nil
        }
        onCommit(next)
    }
}

/// A colour well (ColorPicker) plus a hex text field; `color` is a CSS colour string ("#rrggbb", "#rrggbbaa", "rgba(…)", nil = none).
/// allowsAlpha shows an opacity percent field; allowsClear shows an × that commits nil.
struct InspectorColorField: View {
    private let label: String
    private let color: String?
    private let allowsAlpha: Bool
    private let allowsClear: Bool
    private let onPreview: ((String?) -> Void)?
    private let onCommit: (String?) -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    @State private var pendingCSS: String?
    @State private var debounceTask: Task<Void, Never>?
    @State private var clearPendingTask: Task<Void, Never>?
    @State private var didPreview = false
    @State private var isHexFocused = false
    @State private var hexFocusTrigger = 0

    init(
        _ label: String,
        color: String?,
        allowsAlpha: Bool = false,
        allowsClear: Bool = false,
        onPreview: ((String?) -> Void)? = nil,
        onCommit: @escaping (String?) -> Void
    ) {
        self.label = label
        self.color = color
        self.allowsAlpha = allowsAlpha
        self.allowsClear = allowsClear
        self.onPreview = onPreview
        self.onCommit = onCommit
    }

    private var normalizedSource: String? {
        guard let color, !isNoneCSSColor(color) else { return nil }
        return color.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveCSS: String? {
        pendingCSS ?? normalizedSource
    }

    private var parsedEffective: ParsedCSSColor? {
        parseCSSColorValue(effectiveCSS)
    }

    private var isNone: Bool {
        effectiveCSS == nil
    }

    private var hexDisplayText: String {
        guard let effectiveCSS else { return "" }
        if allowsAlpha, let parsed = parsedEffective {
            return parsed.hex
        }
        return effectiveCSS
    }

    private var currentAlphaPercent: Double {
        ((parsedEffective?.a ?? 1) * 100).rounded()
    }

    private var pickerBinding: Binding<Color> {
        Binding(
            get: {
                if let parsed = parsedEffective {
                    return parsed.swiftUIColor
                }
                return Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)
            },
            set: { newColor in
                let nextCSS = inspectorCSS(newColor, alpha: allowsAlpha)
                if let current = effectiveCSS,
                   current.caseInsensitiveCompare(nextCSS) == .orderedSame {
                    return
                }
                pendingCSS = nextCSS
                didPreview = true
                onPreview?(nextCSS)
                debounceTask?.cancel()
                clearPendingTask?.cancel()
                debounceTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    finishDebouncedCommit(nextCSS)
                }
            }
        )
    }

    var body: some View {
        let fieldShape = RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)

        VStack(alignment: .leading, spacing: 4 * scale) {
            if !label.isEmpty {
                Text(label)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6 * scale) {
                ColorPicker(label.isEmpty ? String(localized: "颜色") : label, selection: pickerBinding, supportsOpacity: allowsAlpha)
                    .labelsHidden()
                    #if os(macOS)
                    .controlSize(.small)
                    #else
                    .controlSize(.regular)
                    #endif
                    .overlay {
                        if isNone {
                            NoneColorWellSlash()
                                .allowsHitTesting(false)
                        }
                    }
                    #if !os(macOS)
                    .frame(minHeight: 44)
                    #endif

                PlainCommitTextField(
                    text: hexDisplayText,
                    placeholder: allowsClear ? String(localized: "无") : "#000000",
                    font: .monospacedSystemFont(ofSize: (Font.TextStyle.callout.macPointSize * scale).rounded(), weight: .regular),
                    isEnabled: isEnabled,
                    focusTrigger: hexFocusTrigger,
                    onFocusChange: { isHexFocused = $0 },
                    onCommit: handleHexCommit
                )
                .padding(.horizontal, 7 * scale)
                .frame(maxWidth: .infinity)
                #if os(macOS)
                .frame(height: 24 * scale)
                .background(
                    fieldShape.fill(Color(nsColor: .textBackgroundColor))
                        .onTapGesture {
                            guard isEnabled else { return }
                            hexFocusTrigger += 1
                        }
                )
                #else
                .frame(height: 44)
                .background(
                    fieldShape.fill(Color(uiColor: .secondarySystemBackground))
                        .onTapGesture {
                            guard isEnabled else { return }
                            hexFocusTrigger += 1
                        }
                )
                #endif
                .overlay(
                    fieldShape.strokeBorder(
                        isHexFocused ? Color.accentColor.opacity(0.75) : Color.separatorLine.opacity(0.75),
                        lineWidth: isHexFocused ? 1.5 : 1
                    )
                )
                .accessibilityLabel(label.isEmpty ? String(localized: "色值") : String(localized: "\(label)（色值）"))

                if allowsAlpha && !isNone {
                    InspectorNumberField(
                        "",
                        value: currentAlphaPercent,
                        min: 0,
                        max: 100,
                        step: 1,
                        suffix: "%",
                        onPreview: { pct in
                            guard let pct else {
                                pendingCSS = nil
                                didPreview = false
                                onPreview?(nil)
                                return
                            }
                            let base = parsedEffective ?? ParsedCSSColor(r: 0, g: 0, b: 0, a: 1)
                            let next = ParsedCSSColor(r: base.r, g: base.g, b: base.b, a: min(max(pct, 0), 100) / 100)
                                .css(alpha: true)
                            pendingCSS = next
                            didPreview = true
                            onPreview?(next)
                        },
                        onCommit: { pct in
                            debounceTask?.cancel()
                            debounceTask = nil
                            let base = parsedEffective ?? ParsedCSSColor(r: 0, g: 0, b: 0, a: 1)
                            let next = ParsedCSSColor(r: base.r, g: base.g, b: base.b, a: min(max(pct, 0), 100) / 100)
                                .css(alpha: true)
                            commitImmediate(next)
                        }
                    )
                    #if os(macOS)
                    .frame(width: 58 * scale)
                    #else
                    .frame(width: 82 * scale)
                    #endif
                    .accessibilityLabel(label.isEmpty ? String(localized: "不透明度") : String(localized: "\(label)不透明度"))
                }

                if allowsClear && !isNone {
                    InspectorIconButton(
                        systemImage: "xmark.circle.fill",
                        help: String(localized: "去掉颜色"),
                        accessibilityLabel: String(localized: "去掉颜色")
                    ) {
                        debounceTask?.cancel()
                        debounceTask = nil
                        clearPendingTask?.cancel()
                        clearPendingTask = nil
                        pendingCSS = nil
                        if didPreview {
                            didPreview = false
                            onPreview?(nil)
                        }
                        if normalizedSource != nil {
                            onCommit(nil)
                        }
                    }
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.55)
        .onChange(of: color) { _, _ in
            debounceTask?.cancel()
            debounceTask = nil
            clearPendingTask?.cancel()
            clearPendingTask = nil
            pendingCSS = nil
            didPreview = false
        }
        .onDisappear {
            debounceTask?.cancel()
            debounceTask = nil
            clearPendingTask?.cancel()
            clearPendingTask = nil
            if didPreview {
                didPreview = false
                onPreview?(nil)
            }
        }
    }

    private func handleHexCommit(_ raw: String) -> String? {
        debounceTask?.cancel()
        debounceTask = nil

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard allowsClear else { return nil }
            pendingCSS = nil
            if didPreview {
                didPreview = false
                onPreview?(nil)
            }
            guard normalizedSource != nil else { return nil }
            onCommit(nil)
            return ""
        }

        let candidate: String
        if !trimmed.hasPrefix("#"),
           (trimmed.count == 3 || trimmed.count == 4 || trimmed.count == 6 || trimmed.count == 8),
           trimmed.allSatisfy(\.isHexDigit) {
            candidate = "#" + trimmed
        } else {
            candidate = trimmed
        }

        guard let parsed = parseCSSColorValue(candidate) else {
            return nil
        }

        let finalCSS: String
        if allowsAlpha {
            if cssStringHasExplicitAlpha(candidate) {
                finalCSS = parsed.css(alpha: true)
            } else {
                let alpha = parsedEffective?.a ?? 1
                finalCSS = ParsedCSSColor(r: parsed.r, g: parsed.g, b: parsed.b, a: alpha).css(alpha: true)
            }
        } else {
            finalCSS = cssStringHasExplicitAlpha(candidate) ? parsed.css(alpha: true) : parsed.hex
        }

        guard commitImmediate(finalCSS) else { return nil }
        return allowsAlpha ? parsed.hex : finalCSS
    }

    private func finishDebouncedCommit(_ css: String) {
        debounceTask = nil
        if let source = normalizedSource,
           source.caseInsensitiveCompare(css) == .orderedSame {
            pendingCSS = nil
            if didPreview {
                didPreview = false
                onPreview?(nil)
            }
            return
        }
        didPreview = false
        schedulePendingReset()
        onCommit(css)
    }

    @discardableResult
    private func commitImmediate(_ css: String) -> Bool {
        if let source = normalizedSource,
           source.caseInsensitiveCompare(css) == .orderedSame {
            pendingCSS = nil
            if didPreview {
                didPreview = false
                onPreview?(nil)
            }
            return false
        }
        pendingCSS = css
        didPreview = false
        schedulePendingReset()
        onCommit(css)
        return true
    }

    private func schedulePendingReset() {
        clearPendingTask?.cancel()
        clearPendingTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            pendingCSS = nil
        }
    }
}

/// A native segmented Picker with a small label above.
struct InspectorSegmented<Value: Hashable>: View {
    private let label: String
    private let selection: Value
    private let options: [(Value, String)]
    private let onChange: (Value) -> Void

    @Environment(\.interfaceScale) private var scale

    init(_ label: String, selection: Value, options: [(Value, String)], onChange: @escaping (Value) -> Void) {
        self.label = label
        self.selection = selection
        self.options = options
        self.onChange = onChange
    }

    private var binding: Binding<Value> {
        Binding(
            get: { selection },
            set: { next in
                guard next != selection else { return }
                onChange(next)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            if !label.isEmpty {
                Text(label)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker(label.isEmpty ? String(localized: "选项") : label, selection: binding) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index].1)
                        .scaledFont(.callout)
                        .tag(options[index].0)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            #if os(macOS)
            .controlSize(.small)
            #else
            .controlSize(.regular)
            .frame(minHeight: 44)
            #endif
        }
    }
}

/// The web ShadowFields: on/off, colour, blur, x/y offsets; value is the layer's CSS-ish shadow string (see style.ts parseShadow).
struct InspectorShadowFields: View {
    private let value: String?
    private let fallbackColor: String
    private let onPreview: ((String?) -> Void)?
    private let onCommit: (String) -> Void

    @Environment(\.interfaceScale) private var scale

    init(
        value: String?,
        fallbackColor: String,
        onPreview: ((String?) -> Void)? = nil,
        onCommit: @escaping (String) -> Void
    ) {
        self.value = value
        self.fallbackColor = fallbackColor
        self.onPreview = onPreview
        self.onCommit = onCommit
    }

    private var shadow: ParsedShadow? {
        parseShadowString(value)
    }

    private var fallbackShadowString: String {
        let trimmed = fallbackColor.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(":") {
            return trimmed
        }
        let color = trimmed.isEmpty ? "rgba(0,0,0,0.5)" : trimmed
        return "\(color):12:0:6"
    }

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { shadow != nil },
            set: { isOn in
                guard isOn != (shadow != nil) else { return }
                onCommit(isOn ? fallbackShadowString : "")
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            HStack {
                Text(String(localized: "投影"))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle(String(localized: "投影"), isOn: toggleBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    #if os(macOS)
                    .controlSize(.mini)
                    #else
                    .controlSize(.regular)
                    #endif
            }
            #if !os(macOS)
            .frame(minHeight: 44)
            #endif

            if let shadow {
                let colorParts = splitCSSColorAlpha(shadow.color)

                InspectorColorField(
                    String(localized: "颜色"),
                    color: colorParts.hex,
                    onPreview: { nextColor in
                        guard let onPreview else { return }
                        guard let nextColor else {
                            onPreview(nil)
                            return
                        }
                        if cssStringHasExplicitAlpha(nextColor), let parsed = parseCSSColorValue(nextColor) {
                            onPreview(encodeShadow(shadow, hex: parsed.hex, alpha: parsed.a))
                        } else {
                            onPreview(encodeShadow(shadow, hex: nextColor, alpha: colorParts.alpha))
                        }
                    },
                    onCommit: { nextColor in
                        guard let nextColor, !nextColor.isEmpty else { return }
                        let encoded: String
                        if cssStringHasExplicitAlpha(nextColor), let parsed = parseCSSColorValue(nextColor) {
                            encoded = encodeShadow(shadow, hex: parsed.hex, alpha: parsed.a)
                        } else {
                            encoded = encodeShadow(shadow, hex: nextColor, alpha: colorParts.alpha)
                        }
                        guard encoded != (value ?? "") else { return }
                        onCommit(encoded)
                    }
                )

                VStack(spacing: 8 * scale) {
                    HStack(spacing: 8 * scale) {
                        InspectorNumberField(
                            String(localized: "不透明度"),
                            value: (colorParts.alpha * 100).rounded(),
                            min: 0,
                            max: 100,
                            step: 1,
                            suffix: "%",
                            onPreview: { pct in
                                guard let onPreview else { return }
                                guard let pct else {
                                    onPreview(nil)
                                    return
                                }
                                let nextAlpha = min(max(pct, 0), 100) / 100
                                onPreview(encodeShadow(shadow, hex: colorParts.hex, alpha: nextAlpha))
                            },
                            onCommit: { pct in
                                let nextAlpha = min(max(pct, 0), 100) / 100
                                let encoded = encodeShadow(shadow, hex: colorParts.hex, alpha: nextAlpha)
                                guard encoded != (value ?? "") else { return }
                                onCommit(encoded)
                            }
                        )

                        InspectorNumberField(
                            String(localized: "模糊"),
                            value: shadow.blur,
                            min: 0,
                            onPreview: { blur in
                                guard let onPreview else { return }
                                guard let blur else {
                                    onPreview(nil)
                                    return
                                }
                                onPreview(encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, blur: blur))
                            },
                            onCommit: { blur in
                                let encoded = encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, blur: blur)
                                guard encoded != (value ?? "") else { return }
                                onCommit(encoded)
                            }
                        )
                    }

                    HStack(spacing: 8 * scale) {
                        InspectorNumberField(
                            "X",
                            value: shadow.offsetX,
                            onPreview: { offsetX in
                                guard let onPreview else { return }
                                guard let offsetX else {
                                    onPreview(nil)
                                    return
                                }
                                onPreview(encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, offsetX: offsetX))
                            },
                            onCommit: { offsetX in
                                let encoded = encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, offsetX: offsetX)
                                guard encoded != (value ?? "") else { return }
                                onCommit(encoded)
                            }
                        )

                        InspectorNumberField(
                            "Y",
                            value: shadow.offsetY,
                            onPreview: { offsetY in
                                guard let onPreview else { return }
                                guard let offsetY else {
                                    onPreview(nil)
                                    return
                                }
                                onPreview(encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, offsetY: offsetY))
                            },
                            onCommit: { offsetY in
                                let encoded = encodeShadow(shadow, hex: colorParts.hex, alpha: colorParts.alpha, offsetY: offsetY)
                                guard encoded != (value ?? "") else { return }
                                onCommit(encoded)
                            }
                        )
                    }
                }
            }
        }
    }

    private func encodeShadow(
        _ base: ParsedShadow,
        hex: String,
        alpha: Double,
        blur: Double? = nil,
        offsetX: Double? = nil,
        offsetY: Double? = nil
    ) -> String {
        let color = joinHexAlpha(hex, alpha: alpha)
        let b = formatInspectorNumber(blur ?? base.blur, step: 1)
        let ox = formatInspectorNumber(offsetX ?? base.offsetX, step: 1)
        let oy = formatInspectorNumber(offsetY ?? base.offsetY, step: 1)
        return "\(color):\(b):\(ox):\(oy)"
    }
}

/// A full-width bordered small button.
struct InspectorButton: View {
    private let title: String
    private let systemImage: String?
    private let role: ButtonRole?
    private let helpText: String?
    private let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        systemImage: String? = nil,
        role: ButtonRole? = nil,
        help: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.role = role
        self.helpText = help
        self.action = action
    }

    var body: some View {
        let button = Button(role: role, action: action) {
            HStack(spacing: 4 * scale) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .scaledFont(.callout)
                }
                Text(title)
                    .scaledFont(.callout)
                    .lineLimit(1)
            }
            .foregroundStyle(labelForeground)
            #if os(macOS)
            .frame(maxWidth: .infinity)
            #else
            .frame(maxWidth: .infinity, minHeight: 28)
            #endif
        }
        .buttonStyle(.bordered)
        #if os(macOS)
        .controlSize(.small)
        #else
        .controlSize(.regular)
        .frame(minHeight: 44)
        #endif

        if let helpText, !helpText.isEmpty {
            button.help(helpText)
        } else {
            button
        }
    }

    private var labelForeground: AnyShapeStyle {
        if role == .destructive {
            return AnyShapeStyle(isEnabled ? Color.red : Color.red.opacity(0.4))
        }
        return AnyShapeStyle(isEnabled ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.tertiary)
    }
}

/// CSS colour string → Color (nil if unparseable / transparent), and Color → "#rrggbb" or "rgba(r,g,b,a)".
func inspectorColor(_ css: String?) -> Color? {
    parseCSSColorValue(css)?.swiftUIColor
}

func inspectorCSS(_ color: Color, alpha: Bool) -> String {
    #if os(macOS)
    let ns = NSColor(color).usingColorSpace(.sRGB)
        ?? NSColor(color).usingColorSpace(.deviceRGB)
        ?? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    let r = Int((min(max(Double(ns.redComponent), 0), 1) * 255).rounded())
    let g = Int((min(max(Double(ns.greenComponent), 0), 1) * 255).rounded())
    let b = Int((min(max(Double(ns.blueComponent), 0), 1) * 255).rounded())
    let a = (min(max(Double(ns.alphaComponent), 0), 1) * 100).rounded() / 100
    #else
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var opacity: CGFloat = 1
    let ui = UIColor(color)
    if !ui.getRed(&red, green: &green, blue: &blue, alpha: &opacity) {
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = ui.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let c = converted.components, c.count >= 3 {
            red = c[0]
            green = c[1]
            blue = c[2]
            opacity = c.count >= 4 ? c[3] : converted.alpha
        }
    }
    let r = Int((min(max(Double(red), 0), 1) * 255).rounded())
    let g = Int((min(max(Double(green), 0), 1) * 255).rounded())
    let b = Int((min(max(Double(blue), 0), 1) * 255).rounded())
    let a = (min(max(Double(opacity), 0), 1) * 100).rounded() / 100
    #endif
    if alpha && a < 1 {
        return "rgba(\(r),\(g),\(b),\(formatCSSAlpha(a)))"
    }
    return String(format: "#%02x%02x%02x", r, g, b)
}

// MARK: - Private Support Views

private struct InspectorHeader<Content: View, Trailing: View>: View {
    let kicker: String
    let content: () -> Content
    let trailing: () -> Trailing

    @Environment(\.interfaceScale) private var scale

    init(
        kicker: String,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.kicker = kicker
        self.content = content
        self.trailing = trailing
    }

    init(kicker: String, @ViewBuilder content: @escaping () -> Content) where Trailing == EmptyView {
        self.init(kicker: kicker, content: content, trailing: { EmptyView() })
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8 * scale) {
            VStack(alignment: .leading, spacing: 3 * scale) {
                Text(kicker)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing()
        }
        .padding(.horizontal, 14 * scale)
        .padding(.vertical, 10 * scale)
    }
}

private struct InspectorAccessorySection<Accessory: View, Content: View>: View {
    let title: String
    let accessory: () -> Accessory
    let content: () -> Content

    @Environment(\.interfaceScale) private var scale

    init(
        _ title: String,
        @ViewBuilder accessory: @escaping () -> Accessory,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            #if os(macOS)
            VStack(alignment: .leading, spacing: 8 * scale) {
                HStack(alignment: .center, spacing: 8 * scale) {
                    Text(title)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4 * scale)
                    accessory()
                }
                content()
            }
            .padding(.horizontal, 14 * scale)
            .padding(.top, 10 * scale)
            .padding(.bottom, 12 * scale)
            #else
            VStack(alignment: .leading, spacing: 10 * scale) {
                HStack(alignment: .center, spacing: 8 * scale) {
                    Text(title)
                        .scaledFont(.subheadline, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4 * scale)
                    accessory()
                }
                content()
            }
            .padding(.horizontal, 16 * scale)
            .padding(.top, 12 * scale)
            .padding(.bottom, 14 * scale)
            #endif
        }
    }
}

private struct AlignRow: View {
    let onAlign: (String?, String?) -> Void

    @Environment(\.interfaceScale) private var scale

    private struct AlignAction: Identifiable {
        let id: String
        let h: String?
        let v: String?
        let symbol: String
        let title: String
    }

    private static let actions: [AlignAction] = [
        AlignAction(id: "left", h: "left", v: nil, symbol: "align.horizontal.left", title: String(localized: "左对齐")),
        AlignAction(id: "center", h: "center", v: nil, symbol: "align.horizontal.center", title: String(localized: "水平居中")),
        AlignAction(id: "right", h: "right", v: nil, symbol: "align.horizontal.right", title: String(localized: "右对齐")),
        AlignAction(id: "top", h: nil, v: "top", symbol: "align.vertical.top", title: String(localized: "顶对齐")),
        AlignAction(id: "middle", h: nil, v: "middle", symbol: "align.vertical.center", title: String(localized: "垂直居中")),
        AlignAction(id: "bottom", h: nil, v: "bottom", symbol: "align.vertical.bottom", title: String(localized: "底对齐")),
    ]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
        HStack(spacing: 2 * scale) {
            ForEach(Self.actions) { item in
                AlignIconButton(symbol: item.symbol, title: item.title) {
                    onAlign(item.h, item.v)
                }
            }
        }
        .padding(2 * scale)
        #if os(macOS)
        .background(shape.fill(Color(nsColor: .secondarySystemBackground)))
        #else
        .background(shape.fill(Color(uiColor: .secondarySystemBackground)))
        #endif
        .overlay(shape.strokeBorder(Color.separatorLine.opacity(0.45), lineWidth: 1))
    }
}

private struct AlignIconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .scaledFont(.callout)
                .foregroundStyle(isHovered ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                .frame(maxWidth: .infinity)
                #if os(macOS)
                .frame(height: 24 * scale)
                #else
                .frame(height: 44)
                #endif
                .background(shape.fill(isHovered ? Color.primary.opacity(0.08) : Color.clear))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct InspectorIconButton: View {
    let systemImage: String
    var isActive: Bool = false
    var activeColor: Color = .accentColor
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @State private var isHovered = false

    private var foreground: AnyShapeStyle {
        if isActive {
            return AnyShapeStyle(activeColor)
        }
        return isHovered
            ? AnyShapeStyle(HierarchicalShapeStyle.primary)
            : AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    var body: some View {
        #if os(macOS)
        let size = 24 * scale
        #else
        let size: CGFloat = 44
        #endif
        let shape = RoundedRectangle(cornerRadius: 5 * scale, style: .continuous)
        Button(action: action) {
            Image(systemName: systemImage)
                .scaledFont(.callout)
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(shape.fill(isHovered ? Color.primary.opacity(0.08) : Color.clear))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct NoneColorWellSlash: View {
    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 3
            var path = Path()
            path.move(to: CGPoint(x: inset, y: size.height - inset))
            path.addLine(to: CGPoint(x: size.width - inset, y: inset))
            context.stroke(path, with: .color(Color.red.opacity(0.8)), lineWidth: 1.5)
        }
    }
}

private struct InspectorCheckerboard: View {
    var tileSize: CGFloat = 5

    var body: some View {
        Canvas { context, size in
            let step = max(tileSize, 2)
            let cols = max(0, Int(ceil(size.width / step)))
            let rows = max(0, Int(ceil(size.height / step)))
            var path = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    path.addRect(CGRect(
                        x: CGFloat(col) * step,
                        y: CGFloat(row) * step,
                        width: step,
                        height: step
                    ))
                }
            }
            context.fill(path, with: .color(Color.primary.opacity(0.08)))
        }
        #if os(macOS)
        .background(Color(nsColor: .controlBackgroundColor))
        #else
        .background(Color(uiColor: .secondarySystemBackground))
        #endif
    }
}

// MARK: - AppKit Text Field Bridges

#if os(macOS)

/// Single-line right-aligned numeric NSTextField:
/// - Typing does not preview; commits on Return or focus loss; reverts on Escape.
/// - Arrow keys nudge by ±step (⇧ ±10×step) and commit immediately.
/// - Resyncs whenever the external source value changes.
private struct NumberTextField: NSViewRepresentable {
    let value: Double
    let minValue: Double?
    let maxValue: Double?
    let step: Double
    let suffix: String
    let fontSize: CGFloat
    let isEnabled: Bool
    let focusTrigger: Int
    let onFocusChange: (Bool) -> Void
    let onCommit: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            value: value,
            minValue: minValue,
            maxValue: maxValue,
            step: step,
            suffix: suffix,
            focusTrigger: focusTrigger,
            onFocusChange: onFocusChange,
            onCommit: onCommit
        )
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        field.isEditable = isEnabled
        field.isSelectable = isEnabled
        field.isEnabled = isEnabled
        field.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        field.stringValue = formatInspectorNumber(value, step: step)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.field = field
        coordinator.minValue = minValue
        coordinator.maxValue = maxValue
        coordinator.step = step
        coordinator.suffix = suffix
        coordinator.onFocusChange = onFocusChange
        coordinator.onCommit = onCommit

        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
        if field.font != font {
            field.font = font
        }
        if field.isEnabled != isEnabled {
            field.isEnabled = isEnabled
            field.isEditable = isEnabled
            field.isSelectable = isEnabled
            field.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        }

        let valueChanged = numbersDiffer(value, coordinator.lastSyncedValue)
        if valueChanged {
            coordinator.lastSyncedValue = value
            coordinator.lastCommittedValue = nil
            coordinator.revertTask?.cancel()
            coordinator.revertTask = nil
        }

        let formatted = formatInspectorNumber(value, step: step)
        if !coordinator.isEditing {
            if valueChanged || coordinator.lastCommittedValue == nil {
                if field.stringValue != formatted {
                    field.stringValue = formatted
                }
            }
        } else if valueChanged {
            if field.stringValue != formatted {
                field.stringValue = formatted
                if let editor = field.currentEditor() as? NSTextView {
                    editor.string = formatted
                    editor.selectAll(nil)
                }
            }
        }

        if coordinator.lastFocusTrigger != focusTrigger {
            coordinator.lastFocusTrigger = focusTrigger
            if isEnabled, let window = field.window {
                Task { @MainActor [weak field, weak window] in
                    guard let field, let window, field.window === window else { return }
                    window.makeFirstResponder(field)
                    field.currentEditor()?.selectAll(nil)
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let height = nsView.fittingSize.height
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = max(proposed, 16)
        } else {
            width = min(max(nsView.fittingSize.width, 28), 160)
        }
        return CGSize(width: width, height: height)
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.finished = true
        coordinator.revertTask?.cancel()
        coordinator.revertTask = nil
        field.delegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var field: NSTextField?
        var lastSyncedValue: Double
        var lastCommittedValue: Double?
        var minValue: Double?
        var maxValue: Double?
        var step: Double
        var suffix: String
        var lastFocusTrigger: Int
        var onFocusChange: (Bool) -> Void
        var onCommit: (Double) -> Void
        var isEditing = false
        var finished = false
        var revertTask: Task<Void, Never>?

        init(
            value: Double,
            minValue: Double?,
            maxValue: Double?,
            step: Double,
            suffix: String,
            focusTrigger: Int,
            onFocusChange: @escaping (Bool) -> Void,
            onCommit: @escaping (Double) -> Void
        ) {
            self.lastSyncedValue = value
            self.minValue = minValue
            self.maxValue = maxValue
            self.step = step
            self.suffix = suffix
            self.lastFocusTrigger = focusTrigger
            self.onFocusChange = onFocusChange
            self.onCommit = onCommit
        }

        private var baselineValue: Double {
            lastCommittedValue ?? lastSyncedValue
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
            finished = false
            onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            let wasFinished = finished
            isEditing = false
            finished = false
            onFocusChange(false)
            if !wasFinished, let field = obj.object as? NSTextField {
                commitTyped(field.stringValue, in: field)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !finished else { return true }
                finished = true
                commitTyped(textView.string, in: field)
                control.window?.makeFirstResponder(nil)
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !finished else { return true }
                finished = true
                revert(in: field)
                control.window?.makeFirstResponder(nil)
                return true
            }

            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                let shift = NSEvent.modifierFlags.contains(.shift)
                nudge(direction: 1, multiplier: shift ? 10 : 1, in: field, textView: textView)
                return true
            }

            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                let shift = NSEvent.modifierFlags.contains(.shift)
                nudge(direction: -1, multiplier: shift ? 10 : 1, in: field, textView: textView)
                return true
            }

            if commandSelector == #selector(NSResponder.moveUpAndModifySelection(_:)) {
                nudge(direction: 1, multiplier: 10, in: field, textView: textView)
                return true
            }

            if commandSelector == #selector(NSResponder.moveDownAndModifySelection(_:)) {
                nudge(direction: -1, multiplier: 10, in: field, textView: textView)
                return true
            }

            return false
        }

        private func parseRaw(_ raw: String) -> Double? {
            var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty, trimmed.hasSuffix(suffix) {
                trimmed = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !trimmed.isEmpty, let parsed = Double(trimmed), parsed.isFinite else {
                return nil
            }
            return clampNumber(parsed, min: minValue, max: maxValue)
        }

        private func commitTyped(_ raw: String, in field: NSTextField) {
            guard let next = parseRaw(raw) else {
                revert(in: field)
                return
            }
            let formatted = formatInspectorNumber(next, step: step)
            field.stringValue = formatted
            if numbersDiffer(next, baselineValue) {
                lastCommittedValue = next
                scheduleRevertCheck()
                onCommit(next)
            }
        }

        private func nudge(direction: Double, multiplier: Double, in field: NSTextField, textView: NSTextView) {
            let stepSize = (step > 0 && step.isFinite) ? step : 1
            let current = parseRaw(textView.string) ?? baselineValue
            let rawNext = current + direction * stepSize * multiplier
            let next = clampAndQuantizeNumber(rawNext, min: minValue, max: maxValue, step: stepSize)
            let formatted = formatInspectorNumber(next, step: stepSize)
            textView.string = formatted
            field.stringValue = formatted
            textView.selectAll(nil)
            if numbersDiffer(next, baselineValue) {
                lastCommittedValue = next
                scheduleRevertCheck()
                onCommit(next)
            }
        }

        private func revert(in field: NSTextField) {
            let formatted = formatInspectorNumber(baselineValue, step: step)
            field.stringValue = formatted
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = formatted
            }
        }

        private func scheduleRevertCheck() {
            revertTask?.cancel()
            revertTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let self else { return }
                self.lastCommittedValue = nil
                if !self.isEditing, let field = self.field {
                    let formatted = formatInspectorNumber(self.lastSyncedValue, step: self.step)
                    if field.stringValue != formatted {
                        field.stringValue = formatted
                    }
                }
            }
        }
    }
}

/// Single-line text NSTextField that commits on Return or focus loss, cancels on Escape,
/// and resyncs whenever its external source string changes.
private struct PlainCommitTextField: NSViewRepresentable {
    let text: String
    let placeholder: String
    let font: NSFont
    let isEnabled: Bool
    var focusTrigger: Int = 0
    let onFocusChange: (Bool) -> Void
    /// Returns the normalized accepted string if committed, or nil to revert to the source value.
    let onCommit: (String) -> String?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: text, focusTrigger: focusTrigger, onFocusChange: onFocusChange, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.alignment = .left
        field.font = font
        field.placeholderString = placeholder
        field.isEditable = isEnabled
        field.isSelectable = isEnabled
        field.isEnabled = isEnabled
        field.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        field.stringValue = text
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.field = field
        coordinator.onFocusChange = onFocusChange
        coordinator.onCommit = onCommit

        if field.font != font {
            field.font = font
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        if field.isEnabled != isEnabled {
            field.isEnabled = isEnabled
            field.isEditable = isEnabled
            field.isSelectable = isEnabled
            field.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        }

        let textChanged = text != coordinator.lastSyncedText
        if textChanged {
            coordinator.lastSyncedText = text
            coordinator.lastCommittedText = nil
            coordinator.revertTask?.cancel()
            coordinator.revertTask = nil
        }

        if !coordinator.isEditing {
            if textChanged || coordinator.lastCommittedText == nil {
                if field.stringValue != text {
                    field.stringValue = text
                }
            }
        } else if textChanged {
            if field.stringValue != text {
                field.stringValue = text
                if let editor = field.currentEditor() as? NSTextView {
                    editor.string = text
                    editor.selectAll(nil)
                }
            }
        }

        if coordinator.lastFocusTrigger != focusTrigger {
            coordinator.lastFocusTrigger = focusTrigger
            if isEnabled, let window = field.window {
                Task { @MainActor [weak field, weak window] in
                    guard let field, let window, field.window === window else { return }
                    window.makeFirstResponder(field)
                    field.currentEditor()?.selectAll(nil)
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let height = nsView.fittingSize.height
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = max(proposed, 24)
        } else {
            width = min(max(nsView.fittingSize.width, 48), 220)
        }
        return CGSize(width: width, height: height)
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        coordinator.finished = true
        coordinator.revertTask?.cancel()
        coordinator.revertTask = nil
        field.delegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var field: NSTextField?
        var lastSyncedText: String
        var lastCommittedText: String?
        var lastFocusTrigger: Int
        var onFocusChange: (Bool) -> Void
        var onCommit: (String) -> String?
        var isEditing = false
        var finished = false
        var revertTask: Task<Void, Never>?

        init(text: String, focusTrigger: Int, onFocusChange: @escaping (Bool) -> Void, onCommit: @escaping (String) -> String?) {
            self.lastSyncedText = text
            self.lastFocusTrigger = focusTrigger
            self.onFocusChange = onFocusChange
            self.onCommit = onCommit
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
            finished = false
            onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            let wasFinished = finished
            isEditing = false
            finished = false
            onFocusChange(false)
            if !wasFinished, let field = obj.object as? NSTextField {
                commit(field.stringValue, in: field)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let field = control as? NSTextField else { return false }

            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                guard !finished else { return true }
                finished = true
                commit(textView.string, in: field)
                control.window?.makeFirstResponder(nil)
                return true
            }

            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !finished else { return true }
                finished = true
                revert(in: field)
                control.window?.makeFirstResponder(nil)
                return true
            }

            return false
        }

        private func commit(_ raw: String, in field: NSTextField) {
            let baseline = lastCommittedText ?? lastSyncedText
            if raw == baseline {
                return
            }
            if let accepted = onCommit(raw) {
                field.stringValue = accepted
                lastCommittedText = accepted
                revertTask?.cancel()
                revertTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled, let self else { return }
                    self.lastCommittedText = nil
                    if !self.isEditing, let field = self.field, field.stringValue != self.lastSyncedText {
                        field.stringValue = self.lastSyncedText
                    }
                }
            } else {
                revert(in: field)
            }
        }

        private func revert(in field: NSTextField) {
            let target = lastCommittedText ?? lastSyncedText
            field.stringValue = target
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = target
            }
        }
    }
}

#else

private struct NumberTextField: View {
    let value: Double
    let minValue: Double?
    let maxValue: Double?
    let step: Double
    let suffix: String
    let fontSize: CGFloat
    let isEnabled: Bool
    let focusTrigger: Int
    let onFocusChange: (Bool) -> Void
    let onCommit: (Double) -> Void

    @State private var text: String
    @State private var lastSyncedValue: Double
    @State private var lastCommittedValue: Double?
    @State private var revertTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    init(
        value: Double,
        minValue: Double?,
        maxValue: Double?,
        step: Double,
        suffix: String,
        fontSize: CGFloat,
        isEnabled: Bool,
        focusTrigger: Int,
        onFocusChange: @escaping (Bool) -> Void,
        onCommit: @escaping (Double) -> Void
    ) {
        self.value = value
        self.minValue = minValue
        self.maxValue = maxValue
        self.step = step
        self.suffix = suffix
        self.fontSize = fontSize
        self.isEnabled = isEnabled
        self.focusTrigger = focusTrigger
        self.onFocusChange = onFocusChange
        self.onCommit = onCommit
        _text = State(initialValue: formatInspectorNumber(value, step: step))
        _lastSyncedValue = State(initialValue: value)
    }

    private var allowsNegative: Bool {
        guard let minValue else { return true }
        return minValue < 0
    }

    private var baselineValue: Double {
        lastCommittedValue ?? lastSyncedValue
    }

    var body: some View {
        TextField("", text: $text)
            .font(.system(size: fontSize, weight: .regular).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .keyboardType(allowsNegative ? .numbersAndPunctuation : .decimalPad)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .submitLabel(.done)
            .disabled(!isEnabled)
            .focused($isFocused)
            .onSubmit {
                commitTyped()
                isFocused = false
            }
            .onChange(of: isFocused) { wasFocused, nowFocused in
                onFocusChange(nowFocused)
                if wasFocused && !nowFocused {
                    commitTyped()
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                guard isEnabled else { return }
                isFocused = true
            }
            .onChange(of: value) { _, newValue in
                let valueChanged = numbersDiffer(newValue, lastSyncedValue)
                if valueChanged {
                    lastSyncedValue = newValue
                    lastCommittedValue = nil
                    revertTask?.cancel()
                    revertTask = nil
                    let formatted = formatInspectorNumber(newValue, step: step)
                    if text != formatted {
                        text = formatted
                    }
                } else if !isFocused, lastCommittedValue == nil {
                    let formatted = formatInspectorNumber(newValue, step: step)
                    if text != formatted {
                        text = formatted
                    }
                }
            }
            .onDisappear {
                revertTask?.cancel()
                revertTask = nil
                if isFocused {
                    commitTyped()
                }
            }
    }

    private func parseRaw(_ raw: String) -> Double? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !suffix.isEmpty, trimmed.hasSuffix(suffix) {
            trimmed = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty, let parsed = Double(normalized), parsed.isFinite else {
            return nil
        }
        return clampNumber(parsed, min: minValue, max: maxValue)
    }

    private func commitTyped() {
        guard let next = parseRaw(text) else {
            text = formatInspectorNumber(baselineValue, step: step)
            return
        }
        let formatted = formatInspectorNumber(next, step: step)
        text = formatted
        if numbersDiffer(next, baselineValue) {
            lastCommittedValue = next
            scheduleRevertCheck()
            onCommit(next)
        }
    }

    private func scheduleRevertCheck() {
        revertTask?.cancel()
        revertTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            lastCommittedValue = nil
            if !isFocused {
                let formatted = formatInspectorNumber(lastSyncedValue, step: step)
                if text != formatted {
                    text = formatted
                }
            }
        }
    }
}

private struct PlainCommitTextField: View {
    let text: String
    let placeholder: String
    let font: UIFont
    let isEnabled: Bool
    var focusTrigger: Int = 0
    let onFocusChange: (Bool) -> Void
    /// Returns the normalized accepted string if committed, or nil to revert to the source value.
    let onCommit: (String) -> String?

    @State private var draft: String
    @State private var lastSyncedText: String
    @State private var lastCommittedText: String?
    @State private var revertTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    init(
        text: String,
        placeholder: String,
        font: UIFont,
        isEnabled: Bool,
        focusTrigger: Int = 0,
        onFocusChange: @escaping (Bool) -> Void,
        onCommit: @escaping (String) -> String?
    ) {
        self.text = text
        self.placeholder = placeholder
        self.font = font
        self.isEnabled = isEnabled
        self.focusTrigger = focusTrigger
        self.onFocusChange = onFocusChange
        self.onCommit = onCommit
        _draft = State(initialValue: text)
        _lastSyncedText = State(initialValue: text)
    }

    private var isMonospace: Bool {
        font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
    }

    var body: some View {
        TextField(placeholder, text: $draft)
            .font(Font(font as CTFont))
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled(isMonospace)
            .textInputAutocapitalization(isMonospace ? .never : .sentences)
            .keyboardType(isMonospace ? .asciiCapable : .default)
            .submitLabel(.done)
            .disabled(!isEnabled)
            .focused($isFocused)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onSubmit {
                commit()
                isFocused = false
            }
            .onChange(of: isFocused) { wasFocused, nowFocused in
                onFocusChange(nowFocused)
                if wasFocused && !nowFocused {
                    commit()
                }
            }
            .onChange(of: focusTrigger) { _, _ in
                guard isEnabled else { return }
                isFocused = true
            }
            .onChange(of: text) { _, newText in
                let textChanged = newText != lastSyncedText
                if textChanged {
                    lastSyncedText = newText
                    lastCommittedText = nil
                    revertTask?.cancel()
                    revertTask = nil
                    if draft != newText {
                        draft = newText
                    }
                } else if !isFocused, lastCommittedText == nil, draft != newText {
                    draft = newText
                }
            }
            .onDisappear {
                revertTask?.cancel()
                revertTask = nil
                if isFocused {
                    commit()
                }
            }
    }

    private func commit() {
        let baseline = lastCommittedText ?? lastSyncedText
        if draft == baseline {
            return
        }
        if let accepted = onCommit(draft) {
            draft = accepted
            lastCommittedText = accepted
            revertTask?.cancel()
            revertTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                lastCommittedText = nil
                if !isFocused, draft != lastSyncedText {
                    draft = lastSyncedText
                }
            }
        } else {
            draft = baseline
        }
    }
}

#endif

// MARK: - Parsing & Formatting Helpers

private func numbersDiffer(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) > 1e-6
}

private func clampNumber(_ value: Double, min minVal: Double?, max maxVal: Double?) -> Double {
    var result = value
    if let minVal { result = Swift.max(minVal, result) }
    if let maxVal { result = Swift.min(maxVal, result) }
    return result == 0 ? 0 : result
}

private func numberDecimalPlaces(for step: Double) -> Int {
    guard step > 0, step.isFinite else { return 2 }
    if step >= 1 { return 2 }
    let s = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), step)
    guard let dot = s.firstIndex(of: ".") else { return 2 }
    let frac = s[s.index(after: dot)...].reversed().drop(while: { $0 == "0" })
    return max(2, min(4, frac.count))
}

private func clampAndQuantizeNumber(_ raw: Double, min minVal: Double?, max maxVal: Double?, step: Double) -> Double {
    let clamped = clampNumber(raw, min: minVal, max: maxVal)
    guard step > 0, step.isFinite else { return clamped }
    let snapped = (clamped / step).rounded() * step
    let decimals = numberDecimalPlaces(for: step)
    let factor = pow(10.0, Double(decimals))
    let cleaned = (snapped * factor).rounded() / factor
    return clampNumber(cleaned, min: minVal, max: maxVal)
}

private func quantizeSliderValue(_ raw: Double, in range: ClosedRange<Double>, step: Double) -> Double {
    let clamped = min(max(raw, range.lowerBound), range.upperBound)
    guard step > 0, step.isFinite else { return clamped == 0 ? 0 : clamped }
    let steps = ((clamped - range.lowerBound) / step).rounded()
    let snapped = range.lowerBound + steps * step
    let decimals = numberDecimalPlaces(for: step)
    let factor = pow(10.0, Double(decimals))
    let cleaned = (snapped * factor).rounded() / factor
    let bounded = min(max(cleaned, range.lowerBound), range.upperBound)
    return bounded == 0 ? 0 : bounded
}

private func formatInspectorNumber(_ value: Double, step: Double) -> String {
    guard value.isFinite else { return "0" }
    let decimals = numberDecimalPlaces(for: step)
    let factor = pow(10.0, Double(decimals))
    let rounded = (value * factor).rounded() / factor
    let clean = rounded == 0 ? 0 : rounded
    if clean.truncatingRemainder(dividingBy: 1) == 0, abs(clean) < 1e15 {
        return String(Int(clean))
    }
    var text = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), clean)
    while text.contains(".") && text.hasSuffix("0") {
        text.removeLast()
    }
    if text.hasSuffix(".") {
        text.removeLast()
    }
    return text
}

private func formatCSSAlpha(_ alpha: Double) -> String {
    let clean = (min(max(alpha, 0), 1) * 100).rounded() / 100
    if clean <= 0 { return "0" }
    if clean >= 1 { return "1" }
    var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), clean)
    while text.hasSuffix("0") {
        text.removeLast()
    }
    if text.hasSuffix(".") {
        text.removeLast()
    }
    return text
}

// MARK: - CSS Colour & Shadow Helpers

private struct ParsedCSSColor {
    let r: Double
    let g: Double
    let b: Double
    let a: Double

    var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    var hex: String {
        let ri = Int((min(max(r, 0), 1) * 255).rounded())
        let gi = Int((min(max(g, 0), 1) * 255).rounded())
        let bi = Int((min(max(b, 0), 1) * 255).rounded())
        return String(format: "#%02x%02x%02x", ri, gi, bi)
    }

    func css(alpha: Bool) -> String {
        let aClean = (min(max(a, 0), 1) * 100).rounded() / 100
        if alpha && aClean < 1 {
            let ri = Int((min(max(r, 0), 1) * 255).rounded())
            let gi = Int((min(max(g, 0), 1) * 255).rounded())
            let bi = Int((min(max(b, 0), 1) * 255).rounded())
            return "rgba(\(ri),\(gi),\(bi),\(formatCSSAlpha(aClean)))"
        }
        return hex
    }
}

private func isNoneCSSColor(_ raw: String?) -> Bool {
    guard let raw else { return true }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return s.isEmpty || s == "transparent" || s == "none"
}

private func cssStringHasExplicitAlpha(_ raw: String) -> Bool {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if s.hasPrefix("#") {
        let count = s.count - 1
        return count == 4 || count == 8
    }
    if s.hasPrefix("rgba(") {
        return true
    }
    if s.hasPrefix("rgb("), s.contains("/") {
        return true
    }
    return false
}

private let namedCSSColors: [String: (Double, Double, Double)] = [
    "black": (0, 0, 0),
    "white": (1, 1, 1),
    "red": (1, 0, 0),
    "green": (0, 128.0 / 255.0, 0),
    "blue": (0, 0, 1),
    "gray": (128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0),
    "grey": (128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0),
    "silver": (192.0 / 255.0, 192.0 / 255.0, 192.0 / 255.0),
    "yellow": (1, 1, 0),
    "orange": (1, 165.0 / 255.0, 0),
    "purple": (128.0 / 255.0, 0, 128.0 / 255.0),
    "pink": (1, 192.0 / 255.0, 203.0 / 255.0),
    "cyan": (0, 1, 1),
    "magenta": (1, 0, 1),
]

private func parseCSSColorValue(_ raw: String?) -> ParsedCSSColor? {
    guard let raw else { return nil }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !s.isEmpty, s != "transparent", s != "none" else { return nil }

    if let named = namedCSSColors[s] {
        return ParsedCSSColor(r: named.0, g: named.1, b: named.2, a: 1)
    }

    if s.hasPrefix("#") {
        let hex = String(s.dropFirst())
        guard hex.allSatisfy(\.isHexDigit), let value = UInt64(hex, radix: 16) else { return nil }
        switch hex.count {
        case 3:
            let r = Double((value >> 8) & 0xF) / 15.0
            let g = Double((value >> 4) & 0xF) / 15.0
            let b = Double(value & 0xF) / 15.0
            return ParsedCSSColor(r: r, g: g, b: b, a: 1)
        case 4:
            let r = Double((value >> 12) & 0xF) / 15.0
            let g = Double((value >> 8) & 0xF) / 15.0
            let b = Double((value >> 4) & 0xF) / 15.0
            let a = Double(value & 0xF) / 15.0
            return ParsedCSSColor(r: r, g: g, b: b, a: a)
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return ParsedCSSColor(r: r, g: g, b: b, a: 1)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return ParsedCSSColor(r: r, g: g, b: b, a: a)
        default:
            return nil
        }
    }

    let inner: Substring
    if s.hasPrefix("rgba("), s.hasSuffix(")") {
        inner = s.dropFirst(5).dropLast()
    } else if s.hasPrefix("rgb("), s.hasSuffix(")") {
        inner = s.dropFirst(4).dropLast()
    } else {
        return nil
    }

    let rgbTokens: [String]
    let alphaToken: String?

    if inner.contains(",") {
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 3 || parts.count == 4, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        rgbTokens = Array(parts.prefix(3))
        alphaToken = parts.count == 4 ? parts[3] : nil
    } else {
        let slashParts = inner.split(separator: "/", omittingEmptySubsequences: false)
        guard slashParts.count == 1 || slashParts.count == 2 else { return nil }
        let colorParts = slashParts[0].split(whereSeparator: \.isWhitespace).map(String.init)
        guard colorParts.count == 3 else { return nil }
        rgbTokens = colorParts
        if slashParts.count == 2 {
            let trimmedAlpha = slashParts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedAlpha.isEmpty else { return nil }
            alphaToken = trimmedAlpha
        } else {
            alphaToken = nil
        }
    }

    guard let r = parseCSSRGBChannel(rgbTokens[0]),
          let g = parseCSSRGBChannel(rgbTokens[1]),
          let b = parseCSSRGBChannel(rgbTokens[2]) else {
        return nil
    }

    let a: Double
    if let alphaToken {
        guard let parsedAlpha = parseCSSAlphaValue(alphaToken) else { return nil }
        a = parsedAlpha
    } else {
        a = 1
    }

    return ParsedCSSColor(r: r, g: g, b: b, a: a)
}

private func parseCSSRGBChannel(_ token: String) -> Double? {
    if token.hasSuffix("%") {
        guard let v = Double(token.dropLast()), v.isFinite else { return nil }
        return min(max(v / 100.0, 0), 1)
    }
    guard let v = Double(token), v.isFinite else { return nil }
    return min(max(v / 255.0, 0), 1)
}

private func parseCSSAlphaValue(_ token: String) -> Double? {
    if token.hasSuffix("%") {
        guard let v = Double(token.dropLast()), v.isFinite else { return nil }
        return min(max(v / 100.0, 0), 1)
    }
    guard let v = Double(token), v.isFinite else { return nil }
    return min(max(v, 0), 1)
}

private func splitCSSColorAlpha(_ css: String) -> (hex: String, alpha: Double) {
    if let parsed = parseCSSColorValue(css) {
        return (parsed.hex, parsed.a)
    }
    return (css.trimmingCharacters(in: .whitespacesAndNewlines), 1)
}

private func joinHexAlpha(_ hex: String, alpha: Double) -> String {
    let cleanAlpha = (min(max(alpha, 0), 1) * 100).rounded() / 100
    guard let parsed = parseCSSColorValue(hex) else { return hex }
    if cleanAlpha >= 1 {
        return parsed.hex
    }
    return ParsedCSSColor(r: parsed.r, g: parsed.g, b: parsed.b, a: cleanAlpha).css(alpha: true)
}

private struct ParsedShadow {
    let color: String
    let blur: Double
    let offsetX: Double
    let offsetY: Double
}

/// "colour:blur:offsetX:offsetY" → its parts (matches `web/style.ts` `parseShadow`).
private func parseShadowString(_ raw: String?) -> ParsedShadow? {
    guard let raw else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.lowercased() != "none" else { return nil }
    let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    let color = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "rgba(0,0,0,0.6)"
    func number(at index: Int, default fallback: Double) -> Double {
        guard parts.indices.contains(index),
              let v = Double(parts[index].trimmingCharacters(in: .whitespacesAndNewlines)),
              v.isFinite else {
            return fallback
        }
        return v
    }
    return ParsedShadow(
        color: color,
        blur: number(at: 1, default: 12),
        offsetX: number(at: 2, default: 0),
        offsetY: number(at: 3, default: 0)
    )
}
