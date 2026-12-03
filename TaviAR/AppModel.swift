import SwiftUI
import ARKit
import RealityKit
import Photos
import AlignKit

@MainActor
final class AppModel: ObservableObject {
    enum Stage { case welcome, loading, placing, review, locked }
    @Published var stage: Stage = .welcome
    @Published var manifest: Manifest?
    @Published var message: String?
    @Published var tracking = "Move the phone slowly to find the floor."
    @Published var hasFloor = false
    @Published var pointIndex = 0
    @Published var fit: Alignment?
    @Published var checkMiss: Double?
    @Published var adjusting = false
    @Published var occlusion = false { didSet { updateOcclusion() } }
    @Published var hiddenPieces: Set<Int> = []
    @Published var photoBusy = false
    @Published var notice: String?
    let diagnostics = Diagnostics()
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    let supportsMesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    var supportsAR: Bool { ARWorldTrackingConfiguration.isSupported }
    private var anchor: AnchorEntity?
    private var root: Entity?
    private var pairs: [PointPair] = []
    private var loadTask: Task<Void, Never>?
    private var loadID = UUID()
    private var sessionRunning = false
    private lazy var delegate = SessionObserver(model: self)
    private lazy var network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.urlCache = nil
        return URLSession(configuration: config, delegate: HTTPSRedirectGuard(), delegateQueue: nil)
    }()

    var currentPoint: NamedPoint? {
        guard let points = manifest?.points, points.indices.contains(pointIndex) else { return nil }
        return points[pointIndex]
    }

    func startSession() {
        guard supportsAR, !sessionRunning else { return }
        sessionRunning = true
        arView.session.delegate = delegate
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        if supportsMesh { config.sceneReconstruction = .mesh }
        arView.session.run(config)
        updateOcclusion()
    }

    private func updateOcclusion() {
        if supportsMesh && occlusion { arView.environment.sceneUnderstanding.options.insert(.occlusion) }
        else { arView.environment.sceneUnderstanding.options.remove(.occlusion) }
    }

    func floorHit() -> Vec3? {
        guard arView.bounds.width > 0, arView.bounds.height > 0 else { return nil }
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let hits = arView.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal)
        let hit = hits.first ?? arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal).first
        guard let hit else { return nil }
        let p = hit.worldTransform.columns.3
        return Vec3(Double(p.x), Double(p.y), Double(p.z))
    }

    private func clearModel() {
        if let anchor { arView.scene.removeAnchor(anchor) }
        anchor = nil; root = nil; manifest = nil
        pairs = []; pointIndex = 0; fit = nil; checkMiss = nil
        hiddenPieces = []; adjusting = false; message = nil; notice = nil
        diagnostics.endpoint = nil
    }

    func open(_ link: URL) {
        loadTask?.cancel()
        let id = UUID(); loadID = id
        clearModel()
        stage = .loading
        let openedEvent = diagnostics.record("app_opened_with_link")
        loadTask = Task {
            var status: Int?
            var downloading = false
            do {
                let url = try DeepLink.manifestURL(from: link)
                let (data, response) = try await network.data(from: url)
                try Task.checkCancellation()
                guard loadID == id else { return }
                status = (response as? HTTPURLResponse)?.statusCode
                guard status == 200 else { throw InputError.message("Could not get the model details. Open it from Tavi again.") }
                let base = response.url ?? url
                _ = try SafeURL.validate(base)
                let info = try Manifest.parse(data, relativeTo: base)
                diagnostics.endpoint = info.logURL
                // The manifest is needed before the remote log address is known.
                diagnostics.post(openedEvent)
                guard let modelURL = info.modelURL else { throw InputError.message("The model address is missing.") }
                status = nil; downloading = true
                diagnostics.record("download_started")
                let (temporary, modelResponse) = try await network.download(from: modelURL)
                try Task.checkCancellation()
                guard loadID == id else { return }
                status = (modelResponse as? HTTPURLResponse)?.statusCode
                guard status == 200 else { throw InputError.message("Could not download the model. Check that Tavi is still open.") }
                let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                let file = cache.appendingPathComponent(UUID().uuidString).appendingPathExtension("usdz")
                try FileManager.default.moveItem(at: temporary, to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                diagnostics.record("download_finished", ["http_status": String(status ?? 0)])
                downloading = false
                let entity = try await Self.loadEntity(file)
                try Task.checkCancellation()
                guard loadID == id else { return }
                install(entity, manifest: info)
            } catch {
                guard loadID == id, !Task.isCancelled else { return }
                if downloading { diagnostics.record("download_failed", ["http_status": status.map { String($0) } ?? "none"]) }
                diagnostics.record("open_failed", ["stage": downloading ? "download" : "details_or_model"])
                message = (error as? InputError)?.localizedDescription ?? "The model could not be opened. Check the connection and ask Tavi for a fresh link."
                stage = .welcome
                diagnostics.endpoint = nil
            }
        }
    }

    private static func loadEntity(_ url: URL) async throws -> Entity {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try Entity.load(contentsOf: url)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    func sample() {
        loadTask?.cancel(); loadID = UUID(); clearModel()
        install(makeSample(), manifest: .sample)
    }

    private func install(_ entity: Entity, manifest: Manifest) {
        self.manifest = manifest
        root = entity
        let anchor = AnchorEntity(world: SIMD3<Float>(repeating: 0))
        anchor.addChild(entity)
        anchor.isEnabled = false
        arView.scene.addAnchor(anchor)
        self.anchor = anchor
        func count(_ e: Entity) -> Int { 1 + e.children.reduce(0) { $0 + count($1) } }
        diagnostics.record("model_loaded", ["entity_count": String(count(entity))])
        startSession()
        stage = .placing
    }

    func markPoint() {
        guard stage == .placing, let point = currentPoint, let world = floorHit() else {
            message = "Aim the cross at the floor and move the phone slowly until it turns green."
            return
        }
        message = nil
        diagnostics.record("point_tapped", ["id": point.id, "x": String(world.x), "y": String(world.y), "z": String(world.z)])
        let pair = PointPair(id: point.id, model: point.at, world: world)
        if pairs.count == 2, let fit { checkMiss = (fit.apply(point.at) - world).length }
        let proposed = pairs + [pair]
        if proposed.count >= 2 {
            do {
                let solved = try AlignmentSolver.solve(proposed)
                fit = solved; anchor?.transform = solved.realityTransform; anchor?.isEnabled = true
                diagnostics.record("solve_result", ["yaw_radians": String(solved.yaw), "rms_metres": String(solved.rmsError)])
            } catch {
                checkMiss = nil
                message = error.localizedDescription
                return
            }
        }
        pairs = proposed
        if pairs.count == 1 { pointIndex = 1 }
        else { stage = .review }
    }

    func checkThird() {
        guard (manifest?.points.count ?? 0) >= 3 else { return }
        pointIndex = 2; stage = .placing; message = nil
    }
    var canCheckThird: Bool { pairs.count == 2 && (manifest?.points.count ?? 0) >= 3 }

    func lock() {
        guard fit != nil else { return }
        adjusting = false; stage = .locked
        diagnostics.record("lock")
    }

    func realign() {
        pairs = []; pointIndex = 0; fit = nil; checkMiss = nil; adjusting = false
        anchor?.isEnabled = false; message = nil; stage = .placing
        diagnostics.record("re_align")
    }

    func nudge(along: Double = 0, across: Double = 0, turn: Double = 0) {
        guard stage == .locked, adjusting, var fit else { return }
        // Along follows model X; across follows model Z. Turn around the fitted points' centre.
        let pivot = pairs.reduce(Vec3.zero) { $0 + $1.model } / Double(max(1, pairs.count))
        let previous = fit.apply(pivot)
        let movement = fit.rotate(Vec3(along, 0, across))
        fit.yaw += turn * .pi / 180
        fit.translation = previous + movement - fit.rotate(pivot)
        self.fit = fit; anchor?.transform = fit.realityTransform
    }

    func setPiece(_ index: Int, visible: Bool) {
        guard let manifest, manifest.pieces.indices.contains(index), let root else { return }
        if visible { hiddenPieces.remove(index) } else { hiddenPieces.insert(index) }
        // Apply all switches together so overlapping groups keep a hidden piece hidden.
        func visit(_ e: Entity) {
            let groups = manifest.pieces.indices.filter { i in
                manifest.pieces[i].entities.contains { entityNameMatches(e.name, requested: $0) }
            }
            if !groups.isEmpty { e.isEnabled = !groups.contains { hiddenPieces.contains($0) } }
            for child in e.children { visit(child) }
        }
        visit(root)
    }

    func takePhoto() {
        guard !photoBusy else { return }
        photoBusy = true; notice = nil
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                guard status == .authorized || status == .limited else {
                    self.photoBusy = false; self.notice = "Allow adding photos in Settings to save a photo."; return
                }
                self.arView.snapshot(saveToHDR: false) { [weak self] image in
                    guard let image else {
                        Task { @MainActor in self?.photoBusy = false; self?.notice = "Could not take the photo. Try again." }
                        return
                    }
                    PHPhotoLibrary.shared().performChanges({ _ = PHAssetChangeRequest.creationRequestForAsset(from: image) }) { success, _ in
                        Task { @MainActor in self?.photoBusy = false; self?.notice = success ? "Photo saved." : "Could not save the photo. Try again." }
                    }
                }
            }
        }
    }

    private func makeSample() -> Entity {
        let root = Entity()
        let posts = Entity(); posts.name = "Posts"; root.addChild(posts)
        let rails = Entity(); rails.name = "Top rails"; root.addChild(rails)
        let timber = SimpleMaterial(color: .init(red: 0.85, green: 0.55, blue: 0.22, alpha: 1), isMetallic: false)
        func box(_ size: SIMD3<Float>, _ position: SIMD3<Float>, parent: Entity) {
            let e = ModelEntity(mesh: .generateBox(size: size), materials: [timber])
            e.position = position; parent.addChild(e)
        }
        for x in [Float(0), Float(3)] {
            for z in [Float(0), Float(-2)] { box(SIMD3(0.09, 2.4, 0.09), SIMD3(x, 1.2, z), parent: posts) }
        }
        for z in [Float(0), Float(-2)] { box(SIMD3(3.09, 0.14, 0.09), SIMD3(1.5, 2.4, z), parent: rails) }
        for x in [Float(0), Float(3)] { box(SIMD3(0.09, 0.14, 2.09), SIMD3(x, 2.4, -1), parent: rails) }
        return root
    }
}

final class SessionObserver: NSObject, ARSessionDelegate {
    weak var model: AppModel?
    private var lastUpdate: TimeInterval = 0
    init(model: AppModel) { self.model = model }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard frame.timestamp - lastUpdate > 0.15 else { return }
        lastUpdate = frame.timestamp
        Task { @MainActor [weak self] in
            guard let model = self?.model else { return }
            model.hasFloor = model.floorHit() != nil
        }
    }
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let text: String
        switch camera.trackingState {
        case .normal: text = "Ready. Aim at the floor."
        case .notAvailable: text = "Camera tracking is unavailable."
        case .limited(let reason):
            switch reason {
            case .excessiveMotion: text = "Move the phone more slowly."
            case .insufficientFeatures: text = "Aim at a textured, well-lit part of the floor."
            case .relocalizing: text = "Finding the frame again. Check its corners before continuing."
            case .initializing: text = "Move the phone slowly to find the floor."
            @unknown default: text = "Move the phone slowly to find the floor."
            }
        }
        Task { @MainActor [weak self] in
            self?.model?.tracking = text
            self?.model?.diagnostics.record("tracking_changed", ["state": text])
        }
    }
    func session(_ session: ARSession, didFailWithError error: Error) {
        let code = (error as NSError).code
        Task { @MainActor [weak self] in
            self?.model?.message = "The camera session stopped. Close and reopen the app, then re-align."
            self?.model?.diagnostics.record("ar_session_error", ["code": String(code)])
        }
    }
    func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor [weak self] in
            self?.model?.tracking = "Camera paused. Check alignment when you return."
            self?.model?.hasFloor = false
            self?.model?.diagnostics.record("ar_session_interrupted")
        }
    }
    func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor [weak self] in
            self?.model?.message = "Camera resumed. Check the corners and re-align if the frame has moved."
            self?.model?.diagnostics.record("ar_session_interruption_ended")
        }
    }
}
