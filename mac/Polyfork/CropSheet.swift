import AppKit
import SwiftUI

/// Native sheet for cropping an image layer over the whole picture.
///
/// The crop window is kept in the picture's natural pixels — the same units
/// `cropImage` takes — and commits via `EditorModel.applyCrop(_:)` or cancels
/// via `EditorModel.cancelCrop()`.
struct CropSheet: View {
    let model: EditorModel
    let crop: EditorCrop

    @Environment(\.interfaceScale) private var envScale
    @AppStorage(PrefKey.interfaceSize) private var storedInterfaceSize = InterfaceSize.standard.rawValue

    @State private var loadState: LoadState = .loading
    @State private var rect: CropRect?
    @State private var selectedPreset: RatioPreset = .free
    @State private var dragSession: DragSession?
    @State private var hoveredHandle: CropHandle?
    @State private var pushedCursor: CropCursor?
    @State private var isSubmitting = false
    @State private var retryToken = 0

    init(model: EditorModel, crop: EditorCrop) {
        self.model = model
        self.crop = crop
    }

    // MARK: - Constants

    private static let minCropSize: Double = 8
    private static let boxWidth: CGFloat = 640
    private static let boxHeight: CGFloat = 480
    private static let stagePadding: CGFloat = 14
    private static let handleHitRadius: CGFloat = 12

    // MARK: - Derived State

    private var scale: Double {
        envScale != 1 ? envScale : InterfaceSize.from(storedInterfaceSize).rawValue
    }

    private var layerName: String? {
        if let row = model.state.rows.first(where: { $0.id == crop.id }) {
            let trimmed = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let layer = model.state.selection.first(where: { $0["id"].string == crop.id }),
           let name = layer["name"].string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        return nil
    }

    private var titleText: String {
        if let layerName {
            return "裁剪 · \(layerName)"
        }
        return "裁剪图片"
    }

    private var validCanvasRatio: Double? {
        crop.canvasRatio.isFinite && crop.canvasRatio > 0 ? crop.canvasRatio : nil
    }

    private var loadedImage: LoadedImage? {
        if case .loaded(let loaded) = loadState { return loaded }
        return nil
    }

    private var loadRequest: LoadRequest {
        LoadRequest(id: crop.id, url: crop.url, base: model.base, retryToken: retryToken)
    }

    private var desiredCursor: CropCursor? {
        guard loadedImage != nil else { return nil }
        if let dragSession {
            switch dragSession {
            case .ignored:
                return nil
            case .active(let handle, _):
                return handle == .move ? .closedHand : handle.cursor
            }
        }
        return hoveredHandle?.cursor
    }

    private var stageWellWidth: CGFloat {
        Self.boxWidth + Self.stagePadding * 2
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * scale) {
            headerRow

            switch loadState {
            case .loading:
                loadingBody
            case .failed(let message):
                failureBody(message: message)
            case .loaded(let loaded):
                if let currentRect = rect {
                    editorBody(loaded: loaded, currentRect: currentRect)
                } else {
                    loadingBody
                }
            }
        }
        .padding(18 * scale)
        .frame(width: stageWellWidth + CGFloat(36 * scale), alignment: .leading)
        .environment(\.interfaceScale, scale)
        .task(id: loadRequest) {
            await loadImage(for: loadRequest)
        }
        .onChange(of: crop.crop) { _, nextCrop in
            guard let loaded = loadedImage else { return }
            selectedPreset = .free
            dragSession = nil
            hoveredHandle = nil
            rect = Self.initialRect(from: nextCrop, natural: loaded.natural)
        }
        .onChange(of: desiredCursor) { _, next in
            updateCursor(next)
        }
        .onDisappear {
            resetCursor()
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12 * scale) {
            Text(titleText)
                .scaledFont(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12 * scale)

            if let loaded = loadedImage, let currentRect = rect {
                let w = Int(currentRect.w.rounded())
                let h = Int(currentRect.h.rounded())
                Text("\(w) × \(h) px（原图 \(loaded.natural.width) × \(loaded.natural.height)）")
                    .scaledFont(.caption, monospacedDigits: true)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    // MARK: - Loading & Failure States

    private var loadingBody: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10 * scale) {
                ProgressView()
                    .controlSize(.regular)
                Text("载入图片…")
                    .scaledFont(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 280)
            .background(stageWellBackground)

            Divider()
                .padding(.top, 12 * scale)

            HStack(spacing: 8 * scale) {
                Spacer()
                cancelButton
            }
            .padding(.top, 12 * scale)
        }
    }

    private func failureBody(message: String) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 10 * scale) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .scaledFont(.title2)
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)

                Text("无法载入图片")
                    .scaledFont(.headline)
                    .foregroundStyle(.primary)

                if !message.isEmpty {
                    Text(message)
                        .scaledFont(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                }
            }
            .padding(24 * scale)
            .frame(maxWidth: .infinity, minHeight: 280)
            .background(stageWellBackground)

            Divider()
                .padding(.top, 12 * scale)

            HStack(spacing: 8 * scale) {
                Button {
                    retryToken += 1
                } label: {
                    HStack(spacing: 4 * scale) {
                        Image(systemName: "arrow.clockwise")
                            .scaledFont(.callout)
                            .accessibilityHidden(true)
                        Text("重试")
                            .scaledFont(.body)
                    }
                }
                .disabled(isSubmitting)

                Spacer()

                cancelButton
            }
            .padding(.top, 12 * scale)
        }
    }

    // MARK: - Loaded Editor

    private func editorBody(loaded: LoadedImage, currentRect: CropRect) -> some View {
        let activeRatio = selectedPreset.ratio(natural: loaded.natural, canvasRatio: validCanvasRatio)
        let activeHandles = activeRatio != nil ? CropHandle.cornerResize : CropHandle.allResize
        let metrics = StageMetrics(natural: loaded.natural, boxWidth: Self.boxWidth, boxHeight: Self.boxHeight)

        return VStack(alignment: .leading, spacing: 12 * scale) {
            presetsRow(natural: loaded.natural)

            cropStage(
                loaded: loaded,
                currentRect: currentRect,
                metrics: metrics,
                activeRatio: activeRatio,
                activeHandles: activeHandles
            )

            Divider()

            footerRow(loaded: loaded, currentRect: currentRect)
        }
    }

    private func presetsRow(natural: NaturalSize) -> some View {
        HStack(spacing: 6 * scale) {
            ForEach(RatioPreset.allCases) { preset in
                let isDisabled = preset == .canvas && validCanvasRatio == nil
                let isSelected = selectedPreset == preset
                RatioPresetButton(
                    label: preset.label,
                    isSelected: isSelected,
                    isDisabled: isDisabled
                ) {
                    choosePreset(preset, natural: natural)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("裁剪比例")
    }

    private func cropStage(
        loaded: LoadedImage,
        currentRect: CropRect,
        metrics: StageMetrics,
        activeRatio: Double?,
        activeHandles: [CropHandle]
    ) -> some View {
        let pad = Self.stagePadding
        let stageWidth = metrics.displayWidth + pad * 2
        let stageHeight = metrics.displayHeight + pad * 2
        let imageCropRect = CGRect(
            x: CGFloat(currentRect.x * metrics.scaleX),
            y: CGFloat(currentRect.y * metrics.scaleY),
            width: CGFloat(currentRect.w * metrics.scaleX),
            height: CGFloat(currentRect.h * metrics.scaleY)
        )
        let stageCropRect = imageCropRect.offsetBy(dx: pad, dy: pad)
        let activeDragHandle: CropHandle? = {
            if case .active(let handle, _) = dragSession { return handle }
            return nil
        }()

        return ZStack {
            ZStack(alignment: .topLeading) {
                // Checkerboard + picture + dimmed exterior, clipped to the image bounds.
                ZStack {
                    CropCheckerboard(tileSize: 8)

                    Image(nsImage: loaded.image)
                        .resizable()
                        .interpolation(.high)

                    Canvas { context, size in
                        var path = Path()
                        path.addRect(CGRect(origin: .zero, size: size))
                        path.addRect(imageCropRect)
                        context.fill(
                            path,
                            with: .color(Color(.sRGB, red: 28.0 / 255.0, green: 27.0 / 255.0, blue: 24.0 / 255.0, opacity: 0.55)),
                            style: FillStyle(eoFill: true)
                        )
                    }

                    Rectangle()
                        .strokeBorder(Color.separatorLine, lineWidth: 1)
                }
                .frame(width: metrics.displayWidth, height: metrics.displayHeight)
                .clipped()
                .position(x: pad + metrics.displayWidth / 2, y: pad + metrics.displayHeight / 2)
                .allowsHitTesting(false)

                // Rule-of-thirds lines, crop frame border, and circular handles (unclipped).
                Canvas { context, _ in
                    // Rule-of-thirds grid lines.
                    if stageCropRect.width >= 12 && stageCropRect.height >= 12 {
                        var grid = Path()
                        for step in 1...2 {
                            let fraction = CGFloat(step) / 3.0
                            let x = stageCropRect.minX + stageCropRect.width * fraction
                            grid.move(to: CGPoint(x: x, y: stageCropRect.minY))
                            grid.addLine(to: CGPoint(x: x, y: stageCropRect.maxY))

                            let y = stageCropRect.minY + stageCropRect.height * fraction
                            grid.move(to: CGPoint(x: stageCropRect.minX, y: y))
                            grid.addLine(to: CGPoint(x: stageCropRect.maxX, y: y))
                        }
                        context.stroke(grid, with: .color(Color.black.opacity(0.18)), lineWidth: 1.5)
                        context.stroke(grid, with: .color(Color.white.opacity(0.45)), lineWidth: 1)
                    }

                    // Crisp crop window outline with subtle contrast backing.
                    let outerBorder = Path(stageCropRect.insetBy(dx: -1, dy: -1))
                    context.stroke(outerBorder, with: .color(Color.black.opacity(0.32)), lineWidth: 1)
                    let border = Path(stageCropRect)
                    context.stroke(border, with: .color(.white), lineWidth: 2)

                    // Resize handles centered on corners (and edges in free mode).
                    for handle in activeHandles {
                        let center = handle.point(in: stageCropRect)
                        let highlighted = (activeDragHandle == handle)
                            || (activeDragHandle == nil && hoveredHandle == handle)
                        let radius: CGFloat = highlighted ? 6.5 : 6.0
                        let circleRect = CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                        let circle = Path(ellipseIn: circleRect)
                        context.drawLayer { layerContext in
                            layerContext.addFilter(.shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1))
                            layerContext.fill(circle, with: .color(.white))
                        }
                        context.stroke(circle, with: .color(Color.accentColor), lineWidth: 2)
                    }
                }
                .frame(width: stageWidth, height: stageHeight)
                .allowsHitTesting(false)

                // Unified hit-testing and drag layer in fixed stage coordinates.
                Color.clear
                    .frame(width: stageWidth, height: stageHeight)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            hoveredHandle = Self.hitTest(
                                point: location,
                                in: stageCropRect,
                                handles: activeHandles,
                                hitRadius: Self.handleHitRadius
                            )
                        case .ended:
                            hoveredHandle = nil
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                handleDragChanged(
                                    value: value,
                                    stageCropRect: stageCropRect,
                                    activeHandles: activeHandles,
                                    activeRatio: activeRatio,
                                    metrics: metrics,
                                    natural: loaded.natural
                                )
                            }
                            .onEnded { value in
                                handleDragEnded(
                                    value: value,
                                    stageSize: CGSize(width: stageWidth, height: stageHeight),
                                    activeHandles: activeHandles,
                                    metrics: metrics
                                )
                            }
                    )
            }
            .frame(width: stageWidth, height: stageHeight)
        }
        .frame(maxWidth: .infinity, minHeight: max(stageHeight, 160))
        .background(stageWellBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("裁剪区域")
        .accessibilityValue("\(Int(currentRect.w.rounded())) × \(Int(currentRect.h.rounded())) 像素")
    }

    private func footerRow(loaded: LoadedImage, currentRect: CropRect) -> some View {
        HStack(spacing: 8 * scale) {
            Button {
                resetCrop()
            } label: {
                HStack(spacing: 4 * scale) {
                    Image(systemName: "arrow.uturn.backward")
                        .scaledFont(.callout)
                        .accessibilityHidden(true)
                    Text("还原")
                        .scaledFont(.body)
                }
            }
            .disabled(isSubmitting)
            .help("恢复完整图片")

            Spacer()

            cancelButton

            Button {
                applyCrop(loaded: loaded, currentRect: currentRect)
            } label: {
                Text("裁剪")
                    .scaledFont(.body, weight: .medium)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isSubmitting)
        }
    }

    private var cancelButton: some View {
        Button(role: .cancel) {
            cancelCrop()
        } label: {
            Text("取消")
                .scaledFont(.body)
        }
        .keyboardShortcut(.cancelAction)
        .disabled(isSubmitting)
    }

    private var stageWellBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(nsColor: .secondarySystemBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.separatorLine.opacity(0.6), lineWidth: 1)
            )
    }

    // MARK: - Interactions

    private func choosePreset(_ preset: RatioPreset, natural: NaturalSize) {
        if preset == .canvas && validCanvasRatio == nil { return }
        selectedPreset = preset
        dragSession = nil
        if let ratio = preset.ratio(natural: natural, canvasRatio: validCanvasRatio) {
            let fullBounds = CropRect(x: 0, y: 0, w: Double(natural.width), h: Double(natural.height))
            rect = Self.fitRatio(inside: fullBounds, ratio: ratio, natural: natural)
        }
    }

    private func handleDragChanged(
        value: DragGesture.Value,
        stageCropRect: CGRect,
        activeHandles: [CropHandle],
        activeRatio: Double?,
        metrics: StageMetrics,
        natural: NaturalSize
    ) {
        if dragSession == nil {
            guard let startRect = rect,
                  let hit = Self.hitTest(
                      point: value.startLocation,
                      in: stageCropRect,
                      handles: activeHandles,
                      hitRadius: Self.handleHitRadius
                  ) else {
                dragSession = .ignored
                return
            }
            dragSession = .active(handle: hit, startRect: startRect)
        }

        guard case .active(let handle, let startRect) = dragSession else { return }
        guard value.translation != .zero else { return }

        let dx = Double(value.translation.width) / metrics.scaleX
        let dy = Double(value.translation.height) / metrics.scaleY
        rect = Self.applyDrag(
            start: startRect,
            handle: handle,
            dx: dx,
            dy: dy,
            natural: natural,
            ratio: activeRatio
        )
    }

    private func handleDragEnded(
        value: DragGesture.Value,
        stageSize: CGSize,
        activeHandles: [CropHandle],
        metrics: StageMetrics
    ) {
        dragSession = nil
        let stageBounds = CGRect(origin: .zero, size: stageSize)
        guard stageBounds.contains(value.location), let currentRect = rect else {
            hoveredHandle = nil
            return
        }
        let updatedStageRect = CGRect(
            x: Self.stagePadding + CGFloat(currentRect.x * metrics.scaleX),
            y: Self.stagePadding + CGFloat(currentRect.y * metrics.scaleY),
            width: CGFloat(currentRect.w * metrics.scaleX),
            height: CGFloat(currentRect.h * metrics.scaleY)
        )
        hoveredHandle = Self.hitTest(
            point: value.location,
            in: updatedStageRect,
            handles: activeHandles,
            hitRadius: Self.handleHitRadius
        )
    }

    // MARK: - Model Commands

    private func applyCrop(loaded: LoadedImage, currentRect: CropRect) {
        guard !isSubmitting else { return }
        isSubmitting = true

        let minW = min(Int(Self.minCropSize), loaded.natural.width)
        let minH = min(Int(Self.minCropSize), loaded.natural.height)
        let rw = min(loaded.natural.width, max(minW, Int(currentRect.w.rounded())))
        let rh = min(loaded.natural.height, max(minH, Int(currentRect.h.rounded())))
        let rx = min(loaded.natural.width - rw, max(0, Int(currentRect.x.rounded())))
        let ry = min(loaded.natural.height - rh, max(0, Int(currentRect.y.rounded())))

        let isFull = rx == 0 && ry == 0 && rw == loaded.natural.width && rh == loaded.natural.height
        let window: EditorCrop.Window? = isFull
            ? nil
            : EditorCrop.Window(x: Double(rx), y: Double(ry), width: Double(rw), height: Double(rh))

        Task { @MainActor in
            defer { isSubmitting = false }
            await model.applyCrop(window)
        }
    }

    private func resetCrop() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task { @MainActor in
            defer { isSubmitting = false }
            await model.applyCrop(nil)
        }
    }

    private func cancelCrop() {
        guard !isSubmitting else { return }
        isSubmitting = true
        Task { @MainActor in
            defer { isSubmitting = false }
            await model.cancelCrop()
        }
    }

    // MARK: - Cursor Management

    private func updateCursor(_ next: CropCursor?) {
        guard next != pushedCursor else { return }
        if pushedCursor != nil {
            NSCursor.pop()
        }
        if let next {
            next.nsCursor.push()
        }
        pushedCursor = next
    }

    private func resetCursor() {
        if pushedCursor != nil {
            NSCursor.pop()
            pushedCursor = nil
        }
    }

    // MARK: - Image Loading

    @MainActor
    private func loadImage(for request: LoadRequest) async {
        loadState = .loading
        rect = nil
        selectedPreset = .free
        dragSession = nil
        hoveredHandle = nil

        let trimmed = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            loadState = .failed(CropLoadError.emptyURL.message)
            return
        }

        do {
            let data: Data
            if trimmed.range(of: "data:", options: [.anchored, .caseInsensitive]) != nil {
                data = try await Task.detached(priority: .userInitiated) {
                    guard let decoded = decodeCropDataURL(trimmed) else {
                        throw CropLoadError.invalidDataURL
                    }
                    return decoded
                }.value
            } else {
                guard let resolved = Self.resolveImageURL(trimmed, base: request.base) else {
                    throw CropLoadError.invalidURL
                }
                if resolved.isFileURL {
                    data = try await Task.detached(priority: .userInitiated) {
                        try Data(contentsOf: resolved)
                    }.value
                } else {
                    var urlRequest = URLRequest(url: resolved)
                    urlRequest.cachePolicy = .returnCacheDataElseLoad
                    let (fetched, response) = try await RemoteImageLoader.session.data(for: urlRequest)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw CropLoadError.httpStatus(http.statusCode)
                    }
                    data = fetched
                }
            }

            guard !Task.isCancelled else { return }
            guard let image = await RemoteImageLoader.decode(data) else {
                throw CropLoadError.decodeFailed
            }
            guard !Task.isCancelled else { return }
            guard let natural = Self.naturalPixelSize(of: image) else {
                throw CropLoadError.decodeFailed
            }

            let loaded = LoadedImage(image: image, natural: natural)
            rect = Self.initialRect(from: crop.crop, natural: natural)
            loadState = .loaded(loaded)
        } catch is CancellationError {
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            return
        } catch let loadError as CropLoadError {
            guard !Task.isCancelled else { return }
            loadState = .failed(loadError.message)
        } catch {
            guard !Task.isCancelled else { return }
            loadState = .failed(error.localizedDescription)
        }
    }

    private static func resolveImageURL(_ trimmed: String, base: URL?) -> URL? {
        if let direct = URL(string: trimmed), let scheme = direct.scheme, !scheme.isEmpty {
            return direct
        }
        if let base, let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL {
            return resolved
        }
        let allowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "#%"))
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) {
            if let direct = URL(string: encoded), let scheme = direct.scheme, !scheme.isEmpty {
                return direct
            }
            if let base, let resolved = URL(string: encoded, relativeTo: base)?.absoluteURL {
                return resolved
            }
        }
        return nil
    }

    private static func naturalPixelSize(of image: NSImage) -> NaturalSize? {
        var bestW = 0
        var bestH = 0
        for rep in image.representations {
            let w = rep.pixelsWide
            let h = rep.pixelsHigh
            if w > 0 && h > 0 && w * h > bestW * bestH {
                bestW = w
                bestH = h
            }
        }
        if bestW > 0 && bestH > 0 {
            return NaturalSize(width: bestW, height: bestH)
        }
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           cg.width > 0 && cg.height > 0 {
            return NaturalSize(width: cg.width, height: cg.height)
        }
        let w = Int(image.size.width.rounded())
        let h = Int(image.size.height.rounded())
        if w > 0 && h > 0 {
            return NaturalSize(width: w, height: h)
        }
        return nil
    }

    // MARK: - Crop Geometry & Math

    private static func initialRect(from window: EditorCrop.Window?, natural: NaturalSize) -> CropRect {
        if let c = window,
           c.x.isFinite, c.y.isFinite, c.width.isFinite, c.height.isFinite,
           c.width > 0, c.height > 0 {
            return clampRect(CropRect(x: c.x, y: c.y, w: c.width, h: c.height), natural: natural)
        }
        return CropRect(x: 0, y: 0, w: Double(natural.width), h: Double(natural.height))
    }

    private static func clampRect(_ r: CropRect, natural: NaturalSize) -> CropRect {
        let natW = Double(natural.width)
        let natH = Double(natural.height)
        let minW = min(minCropSize, natW)
        let minH = min(minCropSize, natH)
        let w = max(minW, min(natW, r.w))
        let h = max(minH, min(natH, r.h))
        let x = max(0, min(natW - w, r.x))
        let y = max(0, min(natH - h, r.y))
        return CropRect(x: x, y: y, w: w, h: h)
    }

    /// The biggest window of `ratio` that fits inside `bounds`, centred on it.
    private static func fitRatio(inside bounds: CropRect, ratio: Double, natural: NaturalSize) -> CropRect {
        guard ratio.isFinite, ratio > 0 else {
            return clampRect(bounds, natural: natural)
        }
        var w = bounds.w
        var h = w / ratio
        if h > bounds.h {
            h = bounds.h
            w = h * ratio
        }
        let centered = CropRect(
            x: bounds.x + (bounds.w - w) / 2,
            y: bounds.y + (bounds.h - h) / 2,
            w: w,
            h: h
        )
        return clampRect(centered, natural: natural)
    }

    private static func applyDrag(
        start s: CropRect,
        handle: CropHandle,
        dx: Double,
        dy: Double,
        natural: NaturalSize,
        ratio: Double?
    ) -> CropRect {
        if handle == .move {
            return clampRect(CropRect(x: s.x + dx, y: s.y + dy, w: s.w, h: s.h), natural: natural)
        }

        let natW = Double(natural.width)
        let natH = Double(natural.height)
        let minW = min(minCropSize, natW)
        let minH = min(minCropSize, natH)

        var x = s.x
        var y = s.y
        var w = s.w
        var h = s.h

        if handle.hasEast {
            w = min(natW - s.x, max(minW, s.w + dx))
        }
        if handle.hasSouth {
            h = min(natH - s.y, max(minH, s.h + dy))
        }
        if handle.hasWest {
            let nx = max(0, min(s.x + s.w - minW, s.x + dx))
            w = s.w + (s.x - nx)
            x = nx
        }
        if handle.hasNorth {
            let ny = max(0, min(s.y + s.h - minH, s.y + dy))
            h = s.h + (s.y - ny)
            y = ny
        }

        if let ratio, ratio.isFinite, ratio > 0 {
            // Keep the ratio from the width, anchored at the corner opposite the handle,
            // then shrink both sides if that runs off the picture.
            h = w / ratio
            if handle.hasNorth {
                y = s.y + s.h - h
            }
            let maxH = handle.hasNorth ? (s.y + s.h) : (natH - y)
            if h > maxH {
                h = maxH
                let nw = h * ratio
                if handle.hasWest {
                    x += w - nw
                }
                w = nw
                if handle.hasNorth {
                    y = s.y + s.h - h
                }
            }
            if h < minH {
                let targetH = min(minH, maxH)
                let maxW = handle.hasWest ? (s.x + s.w) : (natW - x)
                let targetW = min(maxW, targetH * ratio)
                let actualH = targetW / ratio
                if handle.hasWest {
                    x = s.x + s.w - targetW
                }
                w = targetW
                h = actualH
                if handle.hasNorth {
                    y = s.y + s.h - h
                }
            }
        }

        return clampRect(CropRect(x: x, y: y, w: w, h: h), natural: natural)
    }

    private static func hitTest(
        point: CGPoint,
        in rect: CGRect,
        handles: [CropHandle],
        hitRadius: CGFloat
    ) -> CropHandle? {
        let maxDistanceSquared = hitRadius * hitRadius
        var bestHandle: CropHandle?
        var bestDistanceSquared = maxDistanceSquared

        for handle in handles {
            let center = handle.point(in: rect)
            let dx = point.x - center.x
            let dy = point.y - center.y
            let d2 = dx * dx + dy * dy
            if d2 <= bestDistanceSquared {
                bestDistanceSquared = d2
                bestHandle = handle
            }
        }

        if let bestHandle {
            return bestHandle
        }
        if rect.contains(point) {
            return .move
        }
        return nil
    }
}

// MARK: - Supporting Types

private struct NaturalSize: Equatable, Sendable {
    let width: Int
    let height: Int
}

private struct CropRect: Equatable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

private struct LoadedImage {
    let image: NSImage
    let natural: NaturalSize
}

private enum LoadState {
    case loading
    case failed(String)
    case loaded(LoadedImage)
}

private struct LoadRequest: Equatable {
    let id: String
    let url: String
    let base: URL?
    let retryToken: Int
}

private enum DragSession {
    case ignored
    case active(handle: CropHandle, startRect: CropRect)
}

private struct StageMetrics {
    let displayWidth: CGFloat
    let displayHeight: CGFloat
    let scaleX: Double
    let scaleY: Double

    init(natural: NaturalSize, boxWidth: CGFloat, boxHeight: CGFloat) {
        let natW = Double(natural.width)
        let natH = Double(natural.height)
        let k = min(Double(boxWidth) / natW, Double(boxHeight) / natH)
        let dw = max(1.0, (natW * k).rounded())
        let dh = max(1.0, (natH * k).rounded())
        self.displayWidth = CGFloat(dw)
        self.displayHeight = CGFloat(dh)
        self.scaleX = dw / natW
        self.scaleY = dh / natH
    }
}

private enum RatioPreset: String, CaseIterable, Identifiable {
    case free
    case original
    case canvas
    case ratio1x1
    case ratio3x4
    case ratio4x3
    case ratio16x9
    case ratio9x16

    var id: String { rawValue }

    var label: String {
        switch self {
        case .free: "自由"
        case .original: "原图"
        case .canvas: "画布"
        case .ratio1x1: "1:1"
        case .ratio3x4: "3:4"
        case .ratio4x3: "4:3"
        case .ratio16x9: "16:9"
        case .ratio9x16: "9:16"
        }
    }

    func ratio(natural: NaturalSize, canvasRatio: Double?) -> Double? {
        switch self {
        case .free: nil
        case .original: Double(natural.width) / Double(natural.height)
        case .canvas: canvasRatio
        case .ratio1x1: 1
        case .ratio3x4: 3.0 / 4.0
        case .ratio4x3: 4.0 / 3.0
        case .ratio16x9: 16.0 / 9.0
        case .ratio9x16: 9.0 / 16.0
        }
    }
}

private enum CropHandle: Equatable {
    case move
    case nw, n, ne, e, se, s, sw, w

    static let allResize: [CropHandle] = [.nw, .n, .ne, .e, .se, .s, .sw, .w]
    static let cornerResize: [CropHandle] = [.nw, .ne, .se, .sw]

    var hasNorth: Bool { self == .nw || self == .n || self == .ne }
    var hasSouth: Bool { self == .sw || self == .s || self == .se }
    var hasWest: Bool { self == .nw || self == .w || self == .sw }
    var hasEast: Bool { self == .ne || self == .e || self == .se }

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .move: CGPoint(x: rect.midX, y: rect.midY)
        case .nw: CGPoint(x: rect.minX, y: rect.minY)
        case .n: CGPoint(x: rect.midX, y: rect.minY)
        case .ne: CGPoint(x: rect.maxX, y: rect.minY)
        case .e: CGPoint(x: rect.maxX, y: rect.midY)
        case .se: CGPoint(x: rect.maxX, y: rect.maxY)
        case .s: CGPoint(x: rect.midX, y: rect.maxY)
        case .sw: CGPoint(x: rect.minX, y: rect.maxY)
        case .w: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    var cursor: CropCursor {
        switch self {
        case .move: .openHand
        case .nw: .topLeft
        case .n: .top
        case .ne: .topRight
        case .e: .right
        case .se: .bottomRight
        case .s: .bottom
        case .sw: .bottomLeft
        case .w: .left
        }
    }
}

private enum CropCursor: Equatable {
    case openHand
    case closedHand
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    var nsCursor: NSCursor {
        switch self {
        case .openHand: NSCursor.openHand
        case .closedHand: NSCursor.closedHand
        case .topLeft: NSCursor.frameResize(position: .topLeft, directions: .all)
        case .top: NSCursor.frameResize(position: .top, directions: .all)
        case .topRight: NSCursor.frameResize(position: .topRight, directions: .all)
        case .right: NSCursor.frameResize(position: .right, directions: .all)
        case .bottomRight: NSCursor.frameResize(position: .bottomRight, directions: .all)
        case .bottom: NSCursor.frameResize(position: .bottom, directions: .all)
        case .bottomLeft: NSCursor.frameResize(position: .bottomLeft, directions: .all)
        case .left: NSCursor.frameResize(position: .left, directions: .all)
        }
    }
}

private enum CropLoadError: Error, Sendable {
    case emptyURL
    case invalidURL
    case invalidDataURL
    case httpStatus(Int)
    case decodeFailed

    var message: String {
        switch self {
        case .emptyURL: "图片地址为空"
        case .invalidURL: "无法解析图片地址"
        case .invalidDataURL: "无法解码图片数据"
        case .httpStatus(let code): "图片请求失败（HTTP \(code)）"
        case .decodeFailed: "无法解码该图片格式"
        }
    }
}

// MARK: - Supporting Views & Helpers

private struct RatioPresetButton: View {
    let label: String
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.interfaceScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)

        Button(action: action) {
            Text(label)
                .scaledFont(.callout, weight: isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10 * scale)
                .padding(.vertical, 5 * scale)
                .background {
                    if isSelected {
                        shape.fill(Color.accentColor)
                    } else {
                        shape
                            .fill(Color(nsColor: .secondarySystemBackground))
                            .overlay(shape.fill(Color.primary.opacity(isHovered ? 0.06 : 0)))
                            .overlay(
                                shape.strokeBorder(
                                    Color.separatorLine.opacity(isHovered ? 0.85 : 0.45),
                                    lineWidth: 1
                                )
                            )
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(Pressable())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CropCheckerboard: View {
    var tileSize: CGFloat = 8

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
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private func decodeCropDataURL(_ raw: String) -> Data? {
    guard let comma = raw.firstIndex(of: ",") else { return nil }
    let header = raw[raw.startIndex..<comma].lowercased()
    let payload = String(raw[raw.index(after: comma)...])
    if header.contains(";base64") {
        if let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) {
            return data
        }
        if let unescaped = payload.removingPercentEncoding {
            return Data(base64Encoded: unescaped, options: .ignoreUnknownCharacters)
        }
        return nil
    }
    if let decoded = payload.removingPercentEncoding {
        return decoded.data(using: .utf8)
    }
    return payload.data(using: .utf8)
}
