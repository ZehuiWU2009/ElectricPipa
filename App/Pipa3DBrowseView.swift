// Created by Zehui Wu (吴泽荟) on 2026/11/16.

import SwiftUI

/// Viewing page: the 3D instrument surface serves only as a visual asset here.
///
/// Drag left and right to turn the Pipa to its front, side and back, each with its own hotspots and notes;
/// pinch to zoom, tap a hotspot to show only its name, then tap the name to expand the bilingual detail. No pluck or sweep
/// callback is wired on this page — it makes no sound at all. All real playing goes to the 2D PipaBoardView:
/// on a tilted surface a horizontal swipe is hard to tell from a camera rotation, so separating the two means view gestures can never
/// steal a sweep.
///
/// The instrument surface owns a full-view layer; titles, names and notes float above it without taking away its height.
/// Both front and back carry photos of the real instrument; the side ribs are drawn analytically for now. This is the fallback Canvas photo-projection
/// page; the main entry is the 3DGS splat, and this page opens only when a lightweight preview is wanted.

private struct BrowsePinchState {
    var scale: CGFloat = 1
}

private struct BrowseDragState {
    var translation: CGSize = .zero
}

private let browseYawLimit: Double = .pi
private let browseDragSensitivity: Double = 0.0045
/// The initial frame shifts the Pipa down slightly to leave room for the top title, while staying within the vertical margin left by the 0.9 zoom
/// so the tail is never clipped by the screen edge. Drawing, hotspots and hit testing share one camera.
private let browseHeaderClearance: Double = 0.045

struct Pipa3DBrowseView: View {
    let onEnterPlay: () -> Void

    private let frontPhoto = Image("PipaInstrument")
    private let backPhoto = Image("PipaInstrumentBack")

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var yaw: Double = 0
    @State private var pitch: Double = 0
    @State private var baseZoom: Double = 0.9
    @GestureState private var pinch = BrowsePinchState()
    @GestureState private var drag = BrowseDragState()

    /// First level: the part name after tapping a hotspot. nil means nothing tapped yet and the surface is completely unobstructed.
    @State private var selected: PipaPart? = nil
    /// Second level: the full note expanded after tapping the name.
    @State private var showDetail = false

    /// On-device 3DGS scan model: the real Pipa reconstructed from video and cropped, rendered with WebGL.
    @State private var showSplat = false

    private var zoom: Double {
        min(max(baseZoom * Double(pinch.scale), Pipa3DCamera.minZoom),
            Pipa3DCamera.maxZoom)
    }

    var body: some View {
        GeometryReader { geo in
            let rect = Pipa3DGeometry.instrumentRect(
                in: CGRect(origin: .zero, size: geo.size))
            // The live drag is folded into the camera while the finger is down,
            // and committed to yaw/pitch only when the gesture ends. Rebuilding
            // the camera from the base angle each frame keeps a long drag from
            // accelerating.
            let liveYaw = clampAngle(yaw + Double(drag.translation.width) * browseDragSensitivity,
                                     limit: browseYawLimit)
            let livePitch = clampAngle(pitch - Double(drag.translation.height) * browseDragSensitivity,
                                       limit: Pipa3DCamera.maxPitch)
            let camera = Pipa3DGeometry.camera(for: rect, yaw: liveYaw,
                                               pitch: livePitch, zoom: zoom,
                                               panY: Double(geo.size.height) * browseHeaderClearance)
            let face = PipaViewFace.fromYaw(liveYaw)

            ZStack {
                // The instrument owns the whole view. Its rectangle is fitted
                // to the full frame, so no bar can crop its lower half.
                Canvas { canvas, _ in
                    switch face {
                    case .front:
                        drawPhotograph(&canvas, photo: frontPhoto, camera: camera,
                                       z: 0)
                        drawFrets(&canvas, camera: camera)
                        drawStrings(&canvas, camera: camera)
                    case .back:
                        drawPhotograph(&canvas, photo: backPhoto, camera: camera,
                                       z: -Pipa3DGeometry.bodyThickness, flipX: true)
                    case .side:
                        drawRibs(&canvas, camera: camera)
                    }
                }
                .allowsHitTesting(false)

                // Hotspots breathe on their own clock. Keeping them in a
                // separate animation layer means the 32-band photo is drawn
                // only when the camera changes, not on every twinkle frame.
                TimelineView(.animation(paused: reduceMotion)) { timeline in
                    Canvas { canvas, _ in
                        drawHotspots(&canvas, camera: camera, face: face,
                                     time: timeline.date)
                    }
                    .allowsHitTesting(false)
                }

                // A dedicated transparent touch layer sits above the drawing
                // but below every control, so taps on the name/detail buttons
                // never also start a rotation.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture(camera: camera)
                        .simultaneously(with: pinchGesture))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("三维琵琶观琴区")
                    .accessibilityHint("轻点琴身部位看名称，再点名称看介绍。左右拖动可看正面、侧面与背面，双指缩放。这里不发声，演奏请按开始演奏。")

                header(face: face)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                // Two-level disclosure: name first, full text only on request.
                VStack(spacing: 0) {
                    if let part = selected {
                        if showDetail {
                            detailCard(for: part, face: face)
                        } else {
                            nameChip(for: part, face: face)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(PipaPalette.paper)
        .foregroundStyle(PipaPalette.ink)
        .fullScreenCover(isPresented: $showSplat) {
            PipaSplatSheet { showSplat = false; onEnterPlay() }
        }
    }

    // MARK: - Face

    // MARK: - Header

    private func header(face: PipaViewFace) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("认识这把 Pipa").font(.system(size: 20, weight: .medium, design: .serif))
                Text("轻点热点看名称 · 左右拖动看三面 · 双指缩放")
                    .font(.system(size: 10)).foregroundStyle(PipaPalette.muted)
            }
            Spacer(minLength: 6)
            Button {
                yaw = 0
                pitch = 0
                baseZoom = 0.9
                selected = nil
                showDetail = false
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.66), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复位视角")

            Button { showSplat = true } label: {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.66), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看三维扫描模型")

            Button(action: onEnterPlay) {
                HStack(spacing: 5) {
                    Text("开始演奏").font(.system(size: 13, weight: .medium, design: .serif))
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(PipaPalette.paper)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(PipaPalette.cinnabar, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("进入二维演奏")
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 22)
        .background(
            LinearGradient(colors: [PipaPalette.paper, PipaPalette.paper.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - Gestures (view only, never pluck)

    /// The whole surface is a rotation zone; a long horizontal drag keeps turning all the way to the back. Small drags count as taps.
    private func dragGesture(camera: Pipa3DCamera) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($drag) { value, state, _ in
                state = BrowseDragState(translation: value.translation)
            }
            .onEnded { value in
                yaw = clampAngle(yaw + Double(value.translation.width) * browseDragSensitivity,
                                 limit: browseYawLimit)
                pitch = clampAngle(pitch - Double(value.translation.height) * browseDragSensitivity,
                                   limit: Pipa3DCamera.maxPitch)
                guard abs(value.translation.width) < 12,
                      abs(value.translation.height) < 12 else {
                    // Turning the instrument puts a different set of parts in
                    // view, so a real drag closes any name/detail card.
                    selected = nil
                    showDetail = false
                    return
                }
                let tappedFace = PipaViewFace.fromYaw(yaw)
                if let part = part(at: value.startLocation, camera: camera, face: tappedFace) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selected = part
                        showDetail = false
                    }
                }
            }
    }

    private func clampAngle(_ value: Double, limit: Double) -> Double {
        min(max(value, -limit), limit)
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in
                state = BrowsePinchState(scale: value)
            }
            .onEnded { value in
                baseZoom = min(max(baseZoom * Double(value), Pipa3DCamera.minZoom),
                               Pipa3DCamera.maxZoom)
            }
    }

    private func part(at screen: CGPoint, camera: Pipa3DCamera,
                      face: PipaViewFace) -> PipaPart? {
        // A tap on a hotspot dot selects the part that dot promises. The
        // semantic hit puts frets ahead of the soundboard, so without this
        // the "xiang" dot could jump to a neighboring part and feel broken.
        var nearest: PipaPart?
        var nearestDist: CGFloat = 16
        for info in PipaPartAnnotations.entries(on: face) {
            let p = camera.project(PipaPartAnnotations.anchorLocal(info.part, face: face))
            let d = hypot(screen.x - p.x, screen.y - p.y)
            if d < nearestDist { nearestDist = d; nearest = info.part }
        }
        if let nearest { return nearest }

        // Elsewhere on the instrument, fall back to the semantic layer.
        let z = face == .front ? 0.0
              : face == .back ? -Pipa3DGeometry.bodyThickness
              : -Pipa3DGeometry.bodyThickness / 2
        guard let local = camera.unproject(screen, planeZ: z) else { return nil }
        let (x, y) = Pipa3DGeometry.pixel(local)
        return PipaPartAnnotations.hit(x: x, y: y, face: face)
    }

    // MARK: - Level 1: name only

    private func nameChip(for part: PipaPart, face: PipaViewFace) -> some View {
        let info = PipaPartAnnotations.info(part, face: face)
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { showDetail = true }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(PipaPalette.cinnabar).frame(width: 6, height: 6)
                Text(info.zhName)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(PipaPalette.cinnabar)
                Text(info.enName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PipaPalette.muted)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PipaPalette.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(PipaPalette.gold.opacity(0.28), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.bottom, 14)
        .accessibilityLabel("\(info.zhName)，点按查看介绍")
    }

    // MARK: - Level 2: full introduction

    private func detailCard(for part: PipaPart, face: PipaViewFace) -> some View {
        let info = PipaPartAnnotations.info(part, face: face)
        let others = PipaPartAnnotations.listedParts(on: face)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(info.zhName)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(PipaPalette.cinnabar)
                Text(info.enName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PipaPalette.muted)
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showDetail = false }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起介绍")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(info.zhDetail)
                        .font(.system(size: 12, weight: .regular, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(info.enDetail)
                        .font(.system(size: 10)).foregroundStyle(PipaPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxHeight: 150)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(others, id: \.self) { other in
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                selected = other
                                showDetail = true
                            }
                        } label: {
                            Text(PipaPartAnnotations.info(other, face: face).zhName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(other == part
                                                 ? PipaPalette.paper : PipaPalette.ink)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(other == part
                                            ? PipaPalette.cinnabar.opacity(0.85)
                                            : Color.white.opacity(0.72),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PipaPartAnnotations.info(other, face: face).zhName)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(PipaPalette.gold.opacity(0.22), lineWidth: 0.7))
        .padding(.horizontal, 12).padding(.bottom, 12)
    }

    // MARK: - Canvas drawing, photographed faces

    /// Photo body, shared by front and back. Canvas has no perspective-correct texturing, so following Pipa3DBoardView
    /// the reference image is sliced into 32 horizontal bands, each fitted to its four corners by least-squares affine,
    /// degenerating to a single draw when viewed head-on. z = 0 maps the front, z = -bodyThickness the back;
    /// both photos are cropped to 506 × 1557 and share the same reference pixels.
    private func drawPhotograph(_ ctx: inout GraphicsContext, photo: Image,
                                camera: Pipa3DCamera, z: Double,
                                flipX: Bool = false) {
        let width = CGFloat(Pipa3DGeometry.referenceWidth)
        let height = CGFloat(Pipa3DGeometry.referenceHeight)
        let imageRect = CGRect(x: 0, y: 0, width: width, height: height)
        let flat = abs(camera.yaw) < 1e-4 && abs(camera.pitch) < 1e-4
        let bands = flat ? 1 : 32
        let bandHeight = height / CGFloat(bands)
        // The back view is reached by yawing past 90 degrees, which mirrors
        // local x on screen. The back photo was shot from that side already,
        // so its columns must be swapped to appear the right way round.
        let leftPixel = flipX ? width : 0
        let rightPixel = flipX ? 0 : width

        for band in 0..<bands {
            let y0 = CGFloat(band) * bandHeight
            let y1 = y0 + bandHeight
            let topLeft = camera.project(Pipa3DGeometry.local(
                xPixel: leftPixel, yPixel: Double(y0), z: z))
            let topRight = camera.project(Pipa3DGeometry.local(
                xPixel: rightPixel, yPixel: Double(y0), z: z))
            let bottomRight = camera.project(Pipa3DGeometry.local(
                xPixel: rightPixel, yPixel: Double(y1), z: z))
            let bottomLeft = camera.project(Pipa3DGeometry.local(
                xPixel: leftPixel, yPixel: Double(y1), z: z))

            var quad = Path()
            quad.move(to: topLeft)
            quad.addLine(to: topRight)
            quad.addLine(to: bottomRight)
            quad.addLine(to: bottomLeft)
            quad.closeSubpath()

            let centre = CGPoint(
                x: (topLeft.x + topRight.x + bottomRight.x + bottomLeft.x) / 4,
                y: (topLeft.y + topRight.y + bottomRight.y + bottomLeft.y) / 4)
            let a = ((topRight.x - topLeft.x)
                     + (bottomRight.x - bottomLeft.x)) / (2 * width)
            let b = ((topRight.y - topLeft.y)
                     + (bottomRight.y - bottomLeft.y)) / (2 * width)
            let c = ((bottomLeft.x - topLeft.x)
                     + (bottomRight.x - topRight.x)) / (2 * bandHeight)
            let d = ((bottomLeft.y - topLeft.y)
                     + (bottomRight.y - topRight.y)) / (2 * bandHeight)
            let midY = (y0 + y1) / 2
            let transform = CGAffineTransform(
                a: a, b: b, c: c, d: d,
                tx: centre.x - a * width / 2 - c * midY,
                ty: centre.y - b * width / 2 - d * midY)

            ctx.drawLayer { layer in
                layer.clip(to: quad)
                layer.concatenate(transform)
                layer.draw(photo, in: imageRect)
            }
        }
    }

    /// Fret lines are annotation only: the real frets are already in the photo; these mark the 32 playable positions that can be introduced.
    private func drawFrets(_ ctx: inout GraphicsContext, camera: Pipa3DCamera) {
        for fret in 0..<Pipa3DGeometry.positionCount {
            let (a, b) = Pipa3DGeometry.fretLine(fret)
            var path = Path()
            path.move(to: camera.project(a))
            path.addLine(to: camera.project(b))
            let emphasis = fret < 6 || fret % 6 == 0
            ctx.stroke(path,
                       with: .color(PipaPalette.cinnabar.opacity(emphasis ? 0.38 : 0.18)),
                       lineWidth: (emphasis ? 1.1 : 0.7) * CGFloat(zoom))
        }
    }

    /// Four static strings. The viewing page does not vibrate or glow — that belongs to the playing page.
    private func drawStrings(_ ctx: inout GraphicsContext, camera: Pipa3DCamera) {
        for string in 0..<Pipa3DGeometry.stringCount {
            let (a, b) = Pipa3DGeometry.stringLine(string)
            var path = Path()
            path.move(to: camera.project(a))
            path.addLine(to: camera.project(b))
            ctx.stroke(path,
                       with: .color(Color(red: 0.42, green: 0.35, blue: 0.25).opacity(0.82)),
                       lineWidth: CGFloat(4 - string) * 0.16 + 0.5)
        }
    }

    // MARK: - Canvas drawing, side

    /// The side view draws only one rib band bounded by the top and back outer edges, with the body hotspot at its centre.
    private func drawRibs(_ ctx: inout GraphicsContext, camera: Pipa3DCamera) {
        let near = camera.yaw >= 0 ? -1.0 : 1.0
        let steps = 48
        var rib = Path()
        var first = true
        for i in 0...steps {
            let y = Double(i) / Double(steps) * Pipa3DGeometry.referenceHeight
            let x = 247 + near * Pipa3DGeometry.bodyHalfWidth(atY: y)
            let p = camera.project(Pipa3DGeometry.local(xPixel: x, yPixel: y, z: 0))
            if first { rib.move(to: p); first = false } else { rib.addLine(to: p) }
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let y = Double(i) / Double(steps) * Pipa3DGeometry.referenceHeight
            let x = 247 + near * Pipa3DGeometry.bodyHalfWidth(atY: y)
            rib.addLine(to: camera.project(Pipa3DGeometry.local(
                xPixel: x, yPixel: y, z: -Pipa3DGeometry.bodyThickness)))
        }
        rib.closeSubpath()

        let wood = Gradient(colors: [
            Color(red: 0.52, green: 0.30, blue: 0.17),
            Color(red: 0.31, green: 0.16, blue: 0.09),
            Color(red: 0.46, green: 0.25, blue: 0.13)
        ])
        ctx.fill(rib, with: .linearGradient(
            wood, startPoint: CGPoint(x: 0, y: 0),
            endPoint: CGPoint(x: 0, y: camera.project(Pipa3DGeometry.local(
                xPixel: 247, yPixel: 1557, z: 0)).y)))
        ctx.stroke(rib, with: .color(Color(red: 0.20, green: 0.10, blue: 0.06)),
                   lineWidth: 1.2)

        ctx.drawLayer { layer in
            layer.clip(to: rib)
            for i in 1..<6 {
                let z = -Pipa3DGeometry.bodyThickness * Double(i) / 6
                var grain = Path()
                for step in 0...steps {
                    let y = Double(step) / Double(steps) * Pipa3DGeometry.referenceHeight
                    let x = 247 + near * Pipa3DGeometry.bodyHalfWidth(atY: y)
                    let p = camera.project(Pipa3DGeometry.local(xPixel: x, yPixel: y, z: z))
                    if step == 0 { grain.move(to: p) } else { grain.addLine(to: p) }
                }
                layer.stroke(grain, with: .color(
                    Color(red: 0.18, green: 0.09, blue: 0.05).opacity(0.24)),
                    lineWidth: 0.7)
            }
        }
    }

    /// Breathing glow: a warm-white core, a ring of vermilion soft light, and four star rays.
    /// Each part has its own fixed phase, with brightness and size rising and falling out of step, like stars twinkling across the night sky.
    /// The selected point holds at its brightest and keeps a white outline so it is clear which part was just tapped.
    private func drawHotspots(_ ctx: inout GraphicsContext,
                              camera: Pipa3DCamera,
                              face: PipaViewFace,
                              time: Date) {
        let entries = PipaPartAnnotations.entries(on: face)
        let clock = time.timeIntervalSinceReferenceDate
        for (index, info) in entries.enumerated() {
            let point = camera.project(
                PipaPartAnnotations.anchorLocal(info.part, face: face))
            let active = selected == info.part
            let phase = clock * 1.9 + Double(index) * 1.37
            let pulse = 0.5 + 0.5 * sin(phase)              // 0...1 breathing
            let spark = pow(max(0, sin(phase * 1.7)), 6)   // Narrow flash spike
            let glow = active ? 1 : 0.42 + 0.5 * pulse

            // Soft glow: three translucent circles from large to small, simulating light spreading on paper.
            for layer in stride(from: 3, through: 1, by: -1) {
                let radius = (5.2 + 2.6 * pulse) * CGFloat(layer)
                let halo = Path(ellipseIn: CGRect(
                    x: point.x - radius, y: point.y - radius,
                    width: radius * 2, height: radius * 2))
                ctx.fill(halo, with: .color(PipaPalette.gold.opacity(
                    0.045 * glow / CGFloat(layer))))
            }

            // Star rays: a thin cross at the four corners of the glow, lengthening only near the flash spike.
            let arm = (4.2 + 4.8 * spark) * (active ? 1.15 : 1)
            let stx = PipaPalette.gold.opacity((0.25 + 0.55 * spark) * glow)
            var horizontal = Path()
            horizontal.move(to: CGPoint(x: point.x - arm, y: point.y))
            horizontal.addLine(to: CGPoint(x: point.x + arm, y: point.y))
            var vertical = Path()
            vertical.move(to: CGPoint(x: point.x, y: point.y - arm))
            vertical.addLine(to: CGPoint(x: point.x, y: point.y + arm))
            ctx.stroke(horizontal, with: .color(stx), lineWidth: 0.7)
            ctx.stroke(vertical, with: .color(stx), lineWidth: 0.7)

            // Core: warm-white centre with a vermilion rim, radius changed by breathing.
            let r: CGFloat = (2.6 + 0.9 * pulse) * (active ? 1.35 : 1)
            let core = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r,
                                              width: r * 2, height: r * 2))
            ctx.fill(core, with: .color(Color.white.opacity(0.9 * glow)))
            ctx.stroke(core, with: .color(PipaPalette.cinnabar.opacity(glow)),
                       lineWidth: active ? 1.5 : 0.9)
        }
    }
}

struct Pipa3DBrowseView_Previews: PreviewProvider {
    static var previews: some View {
        Pipa3DBrowseView(onEnterPlay: {})
    }
}
