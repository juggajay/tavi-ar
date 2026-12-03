import SwiftUI
import RealityKit
import AlignKit

@MainActor
struct ARSurface: UIViewRepresentable {
    let model: AppModel
    func makeUIView(context: Context) -> ARView { model.arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

@MainActor
struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var details = false
    @State private var pieces = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if model.stage != .welcome && model.stage != .loading {
                    ARSurface(model: model)
                        .overlay {
                            if model.stage == .placing {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 38, weight: .bold))
                                    .foregroundStyle(model.hasFloor ? Color.green : Color.white)
                                    .padding(6).background(.black, in: Circle())
                                    .accessibilityLabel(model.hasFloor ? "Floor found" : "Looking for the floor")
                                    .allowsHitTesting(false)
                            }
                        }
                        .ignoresSafeArea()
                }
                if model.stage == .welcome || model.stage == .loading {
                    VStack(spacing: 24) {
                        title
                        if model.stage == .loading {
                            ProgressView().tint(.white)
                            Text("Loading the model")
                        } else {
                            Text("Open a model from Tavi on this phone, then choose Open in Tavi AR")
                                .multilineTextAlignment(.center)
                            if model.supportsAR {
                                Button("Try the sample") { model.sample() }.buttonStyle(ActionButton())
                            } else { Text("This phone does not support AR.") }
                        }
                        if let message = model.message { Text(message).foregroundStyle(.yellow).multilineTextAlignment(.center) }
                    }.padding(28).frame(maxWidth: 520)
                } else if geometry.size.width > geometry.size.height {
                    HStack(alignment: .top) {
                        header.frame(maxWidth: 260)
                        Spacer(minLength: 60)
                        ScrollView { controls }.frame(width: min(340, geometry.size.width * 0.42))
                    }.padding(12)
                } else {
                    VStack {
                        header
                        Spacer(minLength: 70)
                        ScrollView { controls }.frame(maxHeight: geometry.size.height * 0.44)
                    }.padding(12)
                }
            }
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $details) { DetailsView(log: model.diagnostics) }
        .sheet(isPresented: $pieces) { pieceSheet }
    }

    private var title: some View {
        Text("Tavi AR").font(.title2.bold())
            .padding(.vertical, 6)
            .onLongPressGesture(minimumDuration: 1) { details = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: Text("Details")) { details = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            title
            Text(model.manifest?.title ?? "").font(.headline).lineLimit(2)
            Text(model.tracking).font(.subheadline)
            if let message = model.message {
                Text(message).font(.subheadline.bold()).foregroundStyle(.yellow)
                Button("Dismiss message") { model.message = nil }.frame(minHeight: 44)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if model.stage == .placing, let point = model.currentPoint, let manifest = model.manifest {
                HStack(spacing: 12) {
                    PlanView(points: manifest.points, outline: manifest.outline, activeID: point.id)
                        .frame(width: 112, height: 100)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Tap the corner marked \(point.id)").font(.headline)
                        Text(point.label).font(.subheadline)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Walk to the corner. Aim the cross at the floor near your feet.").font(.subheadline)
                Button("Mark \(point.id)") { model.markPoint() }
                    .buttonStyle(ActionButton()).disabled(!model.hasFloor)
                if model.pointIndex == 2 {
                    Button("Skip check and lock") { model.lock() }.buttonStyle(ActionButton(secondary: true))
                }
                if model.pointIndex > 0 {
                    Button("Start points again") { model.realign() }.buttonStyle(ActionButton(secondary: true))
                }
            } else if model.stage == .review {
                Text("Frame placed").font(.headline)
                if let miss = model.checkMiss, let point = model.currentPoint {
                    Text("Check point \(point.id) is \(millimetres(miss)) out")
                    Text("Fit improved using all three points.").font(.subheadline)
                }
                if let fit = model.fit { Text("Overall fit error: \(millimetres(fit.rmsError))") }
                if model.canCheckThird {
                    Text("Two points cannot check every corner. Check a third before locking.").font(.subheadline)
                    Button("Check \(model.manifest?.points[2].id ?? "C")") { model.checkThird() }.buttonStyle(ActionButton())
                }
                Button("Lock") { model.lock() }.buttonStyle(ActionButton())
                Button("Start points again") { model.realign() }.buttonStyle(ActionButton(secondary: true))
            } else if model.stage == .locked {
                HStack {
                    Label("Locked", systemImage: "lock.fill").font(.headline)
                    Spacer()
                    Button(model.adjusting ? "Done" : "Adjust") { model.adjusting.toggle() }
                        .frame(minWidth: 80, minHeight: 48).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                }
                if model.adjusting {
                    Text("Move 10 mm · turn 0.1°").font(.subheadline)
                    HStack {
                        Button("Along −") { model.nudge(along: -0.01) }
                        Button("Along +") { model.nudge(along: 0.01) }
                    }
                    HStack {
                        Button("Across −") { model.nudge(across: -0.01) }
                        Button("Across +") { model.nudge(across: 0.01) }
                    }
                    HStack {
                        Button("Turn −") { model.nudge(turn: -0.1) }
                        Button("Turn +") { model.nudge(turn: 0.1) }
                    }
                    .accessibilityHint("Turns around the centre of the marked points")
                }
                HStack {
                    Button("Pieces") { pieces = true }.disabled(model.manifest?.pieces.isEmpty ?? true)
                    Button("Re-align") { model.realign() }
                }
                if model.supportsMesh { Toggle("Real objects hide frame", isOn: $model.occlusion).frame(minHeight: 48) }
                Button(model.photoBusy ? "Saving photo…" : "Take photo") { model.takePhoto() }
                    .buttonStyle(ActionButton()).disabled(model.photoBusy)
                if let notice = model.notice { Text(notice).font(.subheadline) }
            }
        }
        .buttonStyle(ActionButton(secondary: true))
        .padding(14).background(.black.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
    }

    private var pieceSheet: some View {
        NavigationStack {
            List {
                if let manifest = model.manifest {
                    ForEach(manifest.pieces.indices, id: \.self) { index in
                        Toggle(manifest.pieces[index].name,
                               isOn: Binding(get: { !model.hiddenPieces.contains(index) }, set: { model.setPiece(index, visible: $0) }))
                            .frame(minHeight: 48)
                    }
                }
            }
            .navigationTitle("Pieces")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { pieces = false } } }
        }
    }
}

struct ActionButton: ButtonStyle {
    var secondary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 8)
            .foregroundStyle(secondary ? Color.white : Color.black)
            .background(secondary ? Color(white: 0.23) : Color.white, in: RoundedRectangle(cornerRadius: 10))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

struct PlanView: View {
    let points: [NamedPoint]
    let outline: [Vec3]
    let activeID: String
    var body: some View {
        Canvas { context, size in
            let all = points.map(\.at) + outline
            let minX = all.map(\.x).min() ?? 0; let maxX = all.map(\.x).max() ?? 1
            let minZ = all.map(\.z).min() ?? 0; let maxZ = all.map(\.z).max() ?? 1
            let scale = min((size.width - 32) / max(CGFloat(maxX - minX), 0.1),
                            (size.height - 32) / max(CGFloat(maxZ - minZ), 0.1))
            func position(_ p: Vec3) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat(p.x - (minX + maxX) / 2) * scale,
                        y: size.height / 2 + CGFloat(p.z - (minZ + maxZ) / 2) * scale)
            }
            let border = outline.count >= 3 ? outline : convexFloorOutline(points.map(\.at))
            var path = Path()
            if let first = border.first {
                path.move(to: position(first))
                for point in border.dropFirst() { path.addLine(to: position(point)) }
                path.closeSubpath()
            }
            context.stroke(path, with: .color(.white), lineWidth: 2)
            for point in points {
                let p = position(point.at)
                let active = point.id == activeID
                let circle = Path(ellipseIn: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24))
                context.fill(circle, with: .color(active ? .yellow : .white))
                context.draw(Text(point.id).font(.system(size: 13, weight: .bold)).foregroundColor(.black), at: p)
            }
        }
        .accessibilityLabel("Plan, corner \(activeID) highlighted")
    }
}

@MainActor
struct DetailsView: View {
    @ObservedObject var log: Diagnostics
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(log.events.reversed()) { event in
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.event).font(.headline)
                    Text(event.at).font(.caption)
                    ForEach(event.detail.keys.sorted(), id: \.self) { key in
                        Text("\(key): \(event.detail[key] ?? "")").font(.caption.monospaced())
                    }
                }.textSelection(.enabled)
            }
            .navigationTitle("Details")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
