import SwiftUI
import UIKit
import MapKit

// MARK: - Track preparation

struct ReplayTrackData: Identifiable {
    let id: String
    let name: String
    let role: String
    let color: UIColor
    let samples: [GameReplay.Sample]

    var initials: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "?" }
        let parts = clean.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if parts.isEmpty { return "?" }
        if parts.count == 1 {
            return String(parts[0].prefix(2)).uppercased(with: Locale(identifier: "de_DE"))
        }
        let first = parts[0].prefix(1)
        let last = parts[parts.count - 1].prefix(1)
        return (String(first) + String(last)).uppercased(with: Locale(identifier: "de_DE"))
    }
}

enum ReplayPathBuilder {
    private static let hiderColors: [UIColor] = [
        UIColor(red: 0x5D / 255.0, green: 0xE8 / 255.0, blue: 0xB6 / 255.0, alpha: 1),
        UIColor(red: 0x63 / 255.0, green: 0xB9 / 255.0, blue: 0xFF / 255.0, alpha: 1),
        UIColor(red: 0xD7 / 255.0, green: 0xFF / 255.0, blue: 0x5F / 255.0, alpha: 1),
        UIColor(red: 0xFF / 255.0, green: 0x5E / 255.0, blue: 0x6C / 255.0, alpha: 1),
        UIColor(red: 0xC7 / 255.0, green: 0x9B / 255.0, blue: 0xFF / 255.0, alpha: 1),
        UIColor(red: 0xFF / 255.0, green: 0xD1 / 255.0, blue: 0x66 / 255.0, alpha: 1),
        UIColor(red: 0x4D / 255.0, green: 0xD0 / 255.0, blue: 0xE1 / 255.0, alpha: 1),
        UIColor(red: 0xFF / 255.0, green: 0x9E / 255.0, blue: 0xC4 / 255.0, alpha: 1)
    ]

    private static let seekerColor = UIColor(red: 1.0, green: 0.62, blue: 0.26, alpha: 1)

    static func makeTracks(_ replay: GameReplay) -> [ReplayTrackData] {
        var result: [ReplayTrackData] = []
        var hiderIndex = 0
        for track in replay.players {
            let seeker = track.role == "SEEKER"
            let color: UIColor
            if seeker {
                color = seekerColor
            } else {
                color = hiderColors[hiderIndex % hiderColors.count]
                hiderIndex += 1
            }
            result.append(ReplayTrackData(id: track.id,
                                          name: track.name,
                                          role: track.role,
                                          color: color,
                                          samples: cleanSamples(replay, track)))
        }
        return result
    }

    /// Drops impossible GPS jumps and smooths the remaining routes, matching
    /// ReplayActivity.cleanSamples on Android.
    static func cleanSamples(_ replay: GameReplay, _ track: GameReplay.PlayerTrack) -> [GameReplay.Sample] {
        var kept: [GameReplay.Sample] = []
        let hasCenter = abs(replay.centerLat) > 0.0001 || abs(replay.centerLng) > 0.0001
        let maxDistance = max(3000.0, Double(replay.initialRadiusMeters) * 10.0)

        var startIndex = 0
        if track.samples.count >= 3 {
            let first = track.samples[0]
            let second = track.samples[1]
            let third = track.samples[2]
            let dtFirst = second.t - first.t
            let dtSecond = third.t - second.t
            if dtFirst > 0 && dtSecond > 0 {
                let jump = Geo.distance(first.lat, first.lng, second.lat, second.lng)
                let later = Geo.distance(second.lat, second.lng, third.lat, third.lng)
                if jump > 20 && jump / (Double(dtFirst) / 1000.0) > 25.0
                    && later / (Double(dtSecond) / 1000.0) <= 15.0 {
                    // A stale last-known fix right at the start; the next
                    // two samples agree with each other.
                    startIndex = 1
                }
            }
        }

        for index in startIndex..<track.samples.count {
            let sample = track.samples[index]
            if sample.lat < -90 || sample.lat > 90 || sample.lng < -180 || sample.lng > 180 {
                continue
            }
            if abs(sample.lat) < 0.0001 && abs(sample.lng) < 0.0001 {
                continue
            }
            if hasCenter && Geo.distance(replay.centerLat, replay.centerLng,
                                         sample.lat, sample.lng) > maxDistance {
                continue
            }
            if let previous = kept.last {
                let deltaMs = sample.t - previous.t
                if deltaMs <= 0 { continue }
                let distance = Geo.distance(previous.lat, previous.lng, sample.lat, sample.lng)
                let speed = distance / max(0.001, Double(deltaMs) / 1000.0)
                if distance > 8 && speed > 25.0 { continue }
                if distance < 0.75 && deltaMs < 8000 { continue }
            }
            kept.append(sample)
        }

        if kept.count < 3 { return kept }
        var smoothed: [GameReplay.Sample] = [kept[0]]
        for index in 1..<(kept.count - 1) {
            let before = kept[index - 1]
            let current = kept[index]
            let after = kept[index + 1]
            let gapBefore = current.t - before.t
            let gapAfter = after.t - current.t
            if gapBefore > 15000 || gapAfter > 15000 {
                smoothed.append(current)
                continue
            }
            let lat = before.lat * 0.2 + current.lat * 0.6 + after.lat * 0.2
            let lng = before.lng * 0.2 + current.lng * 0.6 + after.lng * 0.2
            smoothed.append(GameReplay.Sample(t: current.t, lat: lat, lng: lng))
        }
        smoothed.append(kept[kept.count - 1])
        return smoothed
    }
}

// MARK: - Replay map

private final class ReplayMarkerAnnotation: NSObject, MKAnnotation {
    let trackId: String
    let initials: String
    let color: UIColor
    let markerTitle: String
    @objc dynamic var coordinate: CLLocationCoordinate2D

    var title: String? { markerTitle }

    init(trackId: String, initials: String, color: UIColor, title: String,
         coordinate: CLLocationCoordinate2D) {
        self.trackId = trackId
        self.initials = initials
        self.color = color
        self.markerTitle = title
        self.coordinate = coordinate
    }
}

private struct ReplayPolylineStyle {
    let color: UIColor
    let width: CGFloat
}

private struct ReplayPlaybackMap: UIViewRepresentable {
    let replayId: String
    let mode: String
    let centerLat: Double
    let centerLng: Double
    let initialRadiusMeters: Int
    let tracks: [ReplayTrackData]
    let zoneFrame: ZoneGeometry.Frame
    let currentMs: Int64
    let fitToken: Int

    func makeCoordinator() -> Coordinator {
        return Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.showsCompass = false
        map.showsScale = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        let center = CLLocationCoordinate2D(latitude: centerLat, longitude: centerLng)
        let region = MKCoordinateRegion(center: center,
                                        latitudinalMeters: 900,
                                        longitudinalMeters: 900)
        map.setRegion(region, animated: false)
        context.coordinator.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ReplayPlaybackMap
        weak var map: MKMapView?
        private var configuredKey = ""
        private var styleByOverlay: [ObjectIdentifier: ReplayPolylineStyle] = [:]
        private var annotationsByTrack: [String: ReplayMarkerAnnotation] = [:]
        private var currentCircle: MKCircle?
        private var nextCircle: MKCircle?
        private var currentCircleKey = ""
        private var nextCircleKey = ""
        private var lastFitToken = 0
        private var didInitialFit = false

        init(parent: ReplayPlaybackMap) {
            self.parent = parent
        }

        func update(_ map: MKMapView) {
            let key = parent.replayId + "|" + parent.tracks.map { "\($0.id):\($0.samples.count)" }
                .joined(separator: ",")
            if key != configuredKey {
                configuredKey = key
                rebuildTracks(map)
            }
            updateZone(map)
            updateMarkers(map)
            if parent.fitToken != lastFitToken {
                lastFitToken = parent.fitToken
                fitAll(map)
            }
            if !didInitialFit {
                didInitialFit = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self, weak map] in
                    guard let self = self, let map = map else { return }
                    self.fitAll(map)
                }
            }
        }

        private func rebuildTracks(_ map: MKMapView) {
            let overlays = map.overlays
            if !overlays.isEmpty {
                map.removeOverlays(overlays)
            }
            let annotations = map.annotations
            if !annotations.isEmpty {
                map.removeAnnotations(annotations)
            }
            styleByOverlay.removeAll()
            annotationsByTrack.removeAll()
            currentCircle = nil
            nextCircle = nil
            currentCircleKey = ""
            nextCircleKey = ""

            var shadows: [MKPolyline] = []
            var lines: [MKPolyline] = []
            for track in parent.tracks where track.samples.count >= 2 {
                let coordinates = track.samples.map {
                    CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng)
                }
                let seeker = track.role == "SEEKER"
                let shadow = MKPolyline(coordinates: coordinates, count: coordinates.count)
                shadow.title = "shadow-\(track.id)"
                styleByOverlay[ObjectIdentifier(shadow)] = ReplayPolylineStyle(
                    color: UIColor(red: 7.0 / 255.0, green: 18.0 / 255.0,
                                   blue: 12.0 / 255.0, alpha: 120.0 / 255.0),
                    width: seeker ? 9.5 : 8.0)
                let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
                line.title = "line-\(track.id)"
                styleByOverlay[ObjectIdentifier(line)] = ReplayPolylineStyle(
                    color: track.color.withAlphaComponent(225.0 / 255.0),
                    width: seeker ? 6.0 : 4.5)
                shadows.append(shadow)
                lines.append(line)
            }
            if !shadows.isEmpty {
                map.addOverlays(shadows, level: .aboveLabels)
            }
            if !lines.isEmpty {
                map.addOverlays(lines, level: .aboveLabels)
            }
        }

        private func updateZone(_ map: MKMapView) {
            let frame = parent.zoneFrame
            let currentKey = String(format: "%.7f,%.7f,%d",
                                    frame.current.lat, frame.current.lng,
                                    frame.current.radiusMeters)
            if currentKey != currentCircleKey || currentCircle == nil {
                currentCircleKey = currentKey
                if let old = currentCircle {
                    map.removeOverlay(old)
                }
                let circle = MKCircle(center: CLLocationCoordinate2D(latitude: frame.current.lat,
                                                                      longitude: frame.current.lng),
                                      radius: Double(frame.current.radiusMeters))
                circle.title = "replay-current"
                currentCircle = circle
                map.addOverlay(circle, level: .aboveRoads)
            }
            let sameZone = frame.current.radiusMeters == frame.next.radiusMeters
                && abs(frame.current.lat - frame.next.lat) < 1e-7
                && abs(frame.current.lng - frame.next.lng) < 1e-7
            if sameZone {
                if let old = nextCircle {
                    map.removeOverlay(old)
                    nextCircle = nil
                    nextCircleKey = ""
                }
                return
            }
            let nextKey = String(format: "%.7f,%.7f,%d",
                                 frame.next.lat, frame.next.lng, frame.next.radiusMeters)
            if nextKey != nextCircleKey || nextCircle == nil {
                nextCircleKey = nextKey
                if let old = nextCircle {
                    map.removeOverlay(old)
                }
                let circle = MKCircle(center: CLLocationCoordinate2D(latitude: frame.next.lat,
                                                                      longitude: frame.next.lng),
                                      radius: Double(frame.next.radiusMeters))
                circle.title = "replay-next"
                nextCircle = circle
                map.addOverlay(circle, level: .aboveRoads)
            }
        }

        private func updateMarkers(_ map: MKMapView) {
            for track in parent.tracks {
                let index = indexAt(track.samples, parent.currentMs)
                if index < 0 {
                    if let existing = annotationsByTrack[track.id],
                       map.annotations.contains(where: { $0 === existing }) {
                        map.removeAnnotation(existing)
                    }
                    continue
                }
                let sample = track.samples[index]
                let coordinate = CLLocationCoordinate2D(latitude: sample.lat, longitude: sample.lng)
                if let annotation = annotationsByTrack[track.id] {
                    annotation.coordinate = coordinate
                    if !map.annotations.contains(where: { $0 === annotation }) {
                        map.addAnnotation(annotation)
                    }
                } else {
                    let title = track.name + " · " + ReplayTexts.roleLabel(parent.mode, track.role)
                    let annotation = ReplayMarkerAnnotation(trackId: track.id,
                                                            initials: track.initials,
                                                            color: track.color,
                                                            title: title,
                                                            coordinate: coordinate)
                    annotationsByTrack[track.id] = annotation
                    map.addAnnotation(annotation)
                }
            }
        }

        private func indexAt(_ samples: [GameReplay.Sample], _ timeMs: Int64) -> Int {
            var low = 0
            var high = samples.count - 1
            var result = -1
            while low <= high {
                let mid = (low + high) >> 1
                if samples[mid].t <= timeMs {
                    result = mid
                    low = mid + 1
                } else {
                    high = mid - 1
                }
            }
            return result
        }

        private func fitAll(_ map: MKMapView) {
            let initialRadius = Double(max(50, parent.initialRadiusMeters))
            let latOff = Geo.latitudeOffset(initialRadius)
            let lngOff = Geo.longitudeOffset(parent.centerLat, initialRadius)
            var minLat = parent.centerLat - latOff
            var maxLat = parent.centerLat + latOff
            var minLng = parent.centerLng - lngOff
            var maxLng = parent.centerLng + lngOff
            for track in parent.tracks {
                for sample in track.samples {
                    if sample.lat.isFinite { minLat = min(minLat, sample.lat); maxLat = max(maxLat, sample.lat) }
                    if sample.lng.isFinite { minLng = min(minLng, sample.lng); maxLng = max(maxLng, sample.lng) }
                }
            }
            let centerLat = (minLat + maxLat) / 2.0
            let centerLng = (minLng + maxLng) / 2.0
            let latSpan = max(0.0009, (maxLat - minLat) * 1.35)
            let lngSpan = max(0.0009, (maxLng - minLng) * 1.35)
            let span = MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)
            let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: centerLat,
                                                                          longitude: centerLng),
                                            span: span)
            map.setRegion(region, animated: true)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle)
                if circle.title == "replay-next" {
                    let orange = UIColor(red: 255.0 / 255.0, green: 139.0 / 255.0,
                                         blue: 76.0 / 255.0, alpha: 1)
                    renderer.strokeColor = orange.withAlphaComponent(225.0 / 255.0)
                    renderer.fillColor = orange.withAlphaComponent(14.0 / 255.0)
                    renderer.lineWidth = 1.8
                    renderer.lineDashPattern = [NSNumber(value: 8), NSNumber(value: 6)]
                } else {
                    let lime = UIColor(red: 215.0 / 255.0, green: 255.0 / 255.0,
                                       blue: 95.0 / 255.0, alpha: 1)
                    renderer.strokeColor = lime.withAlphaComponent(230.0 / 255.0)
                    renderer.fillColor = lime.withAlphaComponent(28.0 / 255.0)
                    renderer.lineWidth = 2.2
                }
                return renderer
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                if let style = styleByOverlay[ObjectIdentifier(polyline)] {
                    renderer.strokeColor = style.color
                    renderer.lineWidth = style.width
                } else {
                    renderer.strokeColor = UIColor.white.withAlphaComponent(0.7)
                    renderer.lineWidth = 3
                }
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let marker = annotation as? ReplayMarkerAnnotation else { return nil }
            let identifier = "ReplayMarker"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                        as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: marker, reuseIdentifier: identifier)
            view.annotation = marker
            view.glyphText = marker.initials
            view.markerTintColor = marker.color
            view.glyphTintColor = UIColor(red: 0.03, green: 0.08, blue: 0.06, alpha: 1)
            view.displayPriority = .required
            view.canShowCallout = true
            view.animatesWhenAdded = false
            return view
        }
    }
}

// MARK: - Replay player

struct ReplayPlayerView: View {
    @Environment(\.dismiss) private var dismiss

    private let replay: GameReplay?
    private let durationMs: Int64
    private let tracks: [ReplayTrackData]
    private let zoneGeometry: ZoneGeometry?

    @State private var currentMs: Int64 = 0
    @State private var playing = false
    @State private var speed = 1
    @State private var playBaseWall: TimeInterval = 0
    @State private var fitToken = 0

    private let timer = Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()

    init(replayId: String) {
        let loaded = ReplayStore.load(replayId)
        replay = loaded
        if let replay = loaded {
            let duration = max(1000, max(replay.durationMs, replay.maxSampleTime()))
            durationMs = duration
            tracks = ReplayPathBuilder.makeTracks(replay)
            let huntingDuration = replay.roundDurationMs > 0
                ? replay.roundDurationMs
                : max(0, replay.durationMs - max(0, replay.hidePhaseMs))
            let legacyZone = replay.zoneSeed == Int64.min
            let seed = legacyZone ? Int64(0) : replay.zoneSeed
            zoneGeometry = ZoneGeometry(originLat: replay.centerLat,
                                        originLng: replay.centerLng,
                                        initialRadiusMeters: max(GameSettings.absoluteMinRadius,
                                                                 replay.initialRadiusMeters),
                                        shrinkMetersPerMinute: max(0, replay.shrinkMetersPerMinute),
                                        roundDurationMs: huntingDuration,
                                        seed: seed,
                                        moveCenter: !legacyZone)
        } else {
            durationMs = 1000
            tracks = []
            zoneGeometry = nil
        }
    }

    var body: some View {
        ZStack {
            AppBackground()
            if let replay = replay, let geometry = zoneGeometry {
                content(replay, geometry)
            } else {
                VStack(spacing: 14) {
                    ToastPill(text: L10n.t("replay_not_found"))
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.t("back"))
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 160)
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        dismiss()
                    }
                }
            }
        }
        .onReceive(timer) { _ in
            tick()
        }
        .onDisappear {
            playing = false
        }
    }

    private func content(_ replay: GameReplay, _ geometry: ZoneGeometry) -> some View {
        let frame = zoneGeometryFrame(replay, geometry)
        return ZStack {
            ReplayPlaybackMap(replayId: replay.id,
                              mode: replay.mode,
                              centerLat: replay.centerLat,
                              centerLng: replay.centerLng,
                              initialRadiusMeters: replay.initialRadiusMeters,
                              tracks: tracks,
                              zoneFrame: frame,
                              currentMs: currentMs,
                              fitToken: fitToken)
                .ignoresSafeArea()

            LinearGradient(colors: [Color.black.opacity(0.80), Color.black.opacity(0.25), Color.clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 270)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar(replay, frame)
                Spacer()
                bottomControls(replay, frame)
            }
        }
    }

    private func topBar(_ replay: GameReplay, _ frame: ZoneGeometry.Frame) -> some View {
        let timestamp = replay.startedAt > 0 ? replay.startedAt : replay.endedAt
        let titleText = timestamp > 0
            ? L10n.t("replay_hunt_from", DateText.mediumDate(timestamp))
            : L10n.t("replay_recorded")
        let metaText = L10n.t("replay_meta", replay.code,
                              L10n.plural("players_count", replay.players.count),
                              Geo.formatClock(durationMs))
            + " · " + ReplayTexts.modeLabel(replay.mode)
        return HStack(alignment: .top, spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("back"))

            VStack(alignment: .leading, spacing: 1) {
                KickerText(text: L10n.t("replay_label"))
                Text(titleText)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(metaText)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(ReplayTexts.outcome(replay))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.mint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(zoneText(replay, frame))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)

            Button {
                fitToken += 1
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.cardStrong)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("replay_fit_desc"))
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private func bottomControls(_ replay: GameReplay, _ frame: ZoneGeometry.Frame) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(tracks) { track in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color(uiColor: track.color))
                                .frame(width: 9, height: 9)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white.opacity(120.0 / 255.0), lineWidth: 1)
                                )
                            Text(track.name + ReplayTexts.legendSuffix(replay.mode, track.role))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundColor(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.trailing, 8)
            }

            HStack(spacing: 8) {
                Button {
                    togglePlay()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(L10n.t(playing ? "replay_pause" : "replay_play"))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(Color(red: 0.02, green: 0.10, blue: 0.07))
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.mint)
                    )
                }
                .buttonStyle(.plain)

                Text(Geo.formatClock(currentMs))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)

                Slider(value: Binding(get: {
                    Double(currentMs * 1000 / max(1, durationMs))
                }, set: { value in
                    let clamped = max(0.0, min(1000.0, value))
                    currentMs = durationMs * Int64(clamped) / 1000
                }), in: 0...1000, onEditingChanged: { editing in
                    if editing {
                        pausePlayback()
                    }
                })
                .tint(Theme.mint)
                .frame(maxWidth: .infinity)

                Text(Geo.formatClock(durationMs))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }

            HStack(spacing: 4) {
                Button {
                    cycleSpeed()
                } label: {
                    Text("\(speed)×")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.cardStrong)
                        )
                }
                .buttonStyle(.plain)

                Text(L10n.t("replay_hint"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                Button {
                    if let url = URL(string: "https://www.openstreetmap.org/copyright") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text(L10n.t("replay_attribution"))
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(red: 0.05, green: 0.09, blue: 0.08).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func zoneGeometryFrame(_ replay: GameReplay, _ geometry: ZoneGeometry) -> ZoneGeometry.Frame {
        let huntingMs = max(0, currentMs - max(0, replay.hidePhaseMs))
        return geometry.frameAt(huntingMs)
    }

    private func zoneText(_ replay: GameReplay, _ frame: ZoneGeometry.Frame) -> String {
        var text = L10n.t("replay_zone_now_next",
                          Geo.formatDistance(frame.current.radiusMeters),
                          Geo.formatDistance(frame.next.radiusMeters))
        var until = frame.remainingMs
        if currentMs < replay.hidePhaseMs {
            until += replay.hidePhaseMs - currentMs
        }
        let stays = replay.shrinkMetersPerMinute <= 0
            || frame.next.radiusMeters >= frame.current.radiusMeters
        if stays {
            text += L10n.t("replay_zone_stays")
        } else if frame.lastStage {
            text += until > 0
                ? L10n.t("replay_zone_endzone", Geo.formatClock(until))
                : L10n.t("replay_zone_endzone_no_time")
        } else {
            text += L10n.t("replay_zone_in", Geo.formatClock(until))
        }
        return text
    }

    private func tick() {
        guard playing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let next = Int64(max(0, (now - playBaseWall) * Double(speed) * 1000.0))
        if next >= durationMs {
            currentMs = durationMs
            playing = false
        } else {
            currentMs = next
        }
    }

    private func togglePlay() {
        if playing {
            pausePlayback()
            return
        }
        if currentMs >= durationMs - 100 {
            currentMs = 0
        }
        playing = true
        playBaseWall = ProcessInfo.processInfo.systemUptime
            - (Double(currentMs) / 1000.0 / Double(speed))
    }

    private func pausePlayback() {
        playing = false
    }

    private func cycleSpeed() {
        speed = speed == 1 ? 2 : speed == 2 ? 4 : 1
        if playing {
            playBaseWall = ProcessInfo.processInfo.systemUptime
                - (Double(currentMs) / 1000.0 / Double(speed))
        }
    }
}
