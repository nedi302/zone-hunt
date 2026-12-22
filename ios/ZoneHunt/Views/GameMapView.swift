import SwiftUI
import UIKit
import MapKit

// MARK: - Shared marker/visibility rules

/// Map visibility and position-age rules shared by the map and player overview.
/// These mirror GameActivity.java so frozen pings, team-live, radar reveals,
/// zombie sense and the post-round meetup behave exactly like Android.
enum GameVisibility {
    static func isFreshLive(_ player: Player, now: Int64) -> Bool {
        return player.hasLocation && player.lastSeenElapsed > 0
            && now - player.lastSeenElapsed < 15_000
    }

    static func isRevealActive(_ me: Player?, client: GameClient) -> Bool {
        guard let me = me, let rt = client.runtime, !rt.ended, me.alive else { return false }
        return client.isRadarActive || client.isZombieSenseActive
    }

    static func revealShows(_ me: Player?, _ player: Player?, client: GameClient) -> Bool {
        guard let me = me, let player = player,
              isRevealActive(me, client: client), player.id != client.playerId else {
            return false
        }
        if client.isZombieSenseActive {
            return me.isZombie && player.isSurvivor
        }
        return client.isRadarRevealing(player)
    }

    static func teamLiveEligible(_ me: Player?, _ player: Player?, client: GameClient) -> Bool {
        guard let me = me, let player = player,
              !me.role.isEmpty, me.role == player.role else { return false }
        if let settings = client.runtime?.lobby.settings, settings.isAssassin,
           settings.assassinTargetPingOnly {
            return !me.targetId.isEmpty && player.id == me.targetId
        }
        return true
    }

    static func usesLivePosition(_ player: Player, client: GameClient) -> Bool {
        if player.id == client.playerId { return true }
        let now = AppTime.nowMs()
        if client.runtime?.isMeetupActive ?? false {
            return player.hasLocation && isFreshLive(player, now: now)
        }
        if !player.alive { return false }
        let me = client.livePlayers[client.playerId]
        if revealShows(me, player, client: client), isFreshLive(player, now: now) {
            return true
        }
        return client.isTeamLiveActive && me != nil && (me?.alive ?? false)
            && teamLiveEligible(me, player, client: client)
            && isFreshLive(player, now: now)
    }

    static func positionAgeMs(_ player: Player, client: GameClient, now: Int64) -> Int64 {
        if !player.alive { return -1 }
        if player.id == client.playerId { return 0 }
        if usesLivePosition(player, client: client) {
            return max(0, now - player.lastSeenElapsed)
        }
        let pingAt = client.lastPingAtMs
        if pingAt > 0 && client.pingSnapshot.contains(where: { $0.id == player.id }) {
            return max(0, now - pingAt)
        }
        return -1
    }

    static func isHunter(_ player: Player, settings: GameSettings) -> Bool {
        if settings.isZombie { return player.isZombie }
        if settings.isAssassin { return player.isAssassin }
        return player.isSeeker
    }

    static func markerColor(_ player: Player, client: GameClient) -> UIColor {
        guard let settings = client.runtime?.lobby.settings else {
            return player.isSeeker ? UIColor(Theme.orange) : UIColor(Theme.mint)
        }
        if settings.isZombie {
            return player.isZombie ? UIColor(Theme.orange) : UIColor(Theme.mint)
        }
        if settings.isIce {
            if player.frozen { return UIColor(Theme.cyan) }
            return player.isSeeker ? UIColor(Theme.orange) : UIColor(Theme.mint)
        }
        if settings.isAssassin {
            let me = client.livePlayers[client.playerId]
            let isTarget = me != nil && me!.targetId == player.id
            return isTarget ? UIColor(Theme.orange) : UIColor(Theme.mint)
        }
        return player.isSeeker ? UIColor(Theme.orange) : UIColor(Theme.mint)
    }
}

// MARK: - Map annotations

final class GameMapAnnotation: NSObject, MKAnnotation {
    enum Kind {
        case own
        case player
        case decoy
    }

    let kind: Kind
    let itemId: String
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var initials = "?"
    var color = UIColor.white
    var isOwn = false
    var hasHalo = false
    var renderKey = ""

    init(kind: Kind, itemId: String, coordinate: CLLocationCoordinate2D) {
        self.kind = kind
        self.itemId = itemId
        self.coordinate = coordinate
        super.init()
    }
}

private enum GameMapMarkerRenderer {
    private static let textColor = UIColor(red: 7.0 / 255.0, green: 18.0 / 255.0, blue: 12.0 / 255.0, alpha: 1)

    static func image(initials: String, color: UIColor, own: Bool, halo: Bool) -> UIImage {
        let size = CGSize(width: 48, height: 60)
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            let center = CGPoint(x: size.width / 2, y: 24)
            let radius: CGFloat = own ? 17 : 19

            if halo {
                cg.setFillColor(color.withAlphaComponent(0.22).cgColor)
                cg.fillEllipse(in: CGRect(x: center.x - radius - 7,
                                          y: center.y - radius - 7,
                                          width: (radius + 7) * 2,
                                          height: (radius + 7) * 2))
            }

            let pin = UIBezierPath()
            pin.addArc(withCenter: center, radius: radius,
                       startAngle: 0, endAngle: .pi * 2, clockwise: true)
            pin.move(to: CGPoint(x: center.x - radius * 0.46, y: center.y + radius * 0.82))
            pin.addLine(to: CGPoint(x: center.x, y: size.height - 3))
            pin.addLine(to: CGPoint(x: center.x + radius * 0.46, y: center.y + radius * 0.82))
            pin.close()

            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 3,
                         color: UIColor.black.withAlphaComponent(0.45).cgColor)
            cg.setFillColor(color.cgColor)
            pin.fill()
            cg.restoreGState()

            pin.lineWidth = own ? 3 : 2
            (own ? UIColor.white : textColor.withAlphaComponent(0.86)).setStroke()
            pin.stroke()

            cg.setFillColor(textColor.cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - 2, y: size.height - 5, width: 4, height: 4))

            let label = initials.uppercased()
            let fontSize: CGFloat = own ? 8 : (label.count >= 2 ? 14 : 16)
            let font = UIFont.systemFont(ofSize: fontSize, weight: own ? .heavy : .black)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor
            ]
            let string = NSAttributedString(string: label, attributes: attributes)
            let textSize = string.size()
            string.draw(at: CGPoint(x: center.x - textSize.width / 2,
                                    y: center.y - textSize.height / 2))
        }
    }
}

// MARK: - Game map

struct GameMapView: UIViewRepresentable {
    let client: GameClient
    let zoneFrame: ZoneGeometry.Frame?
    let centerLat: Double
    let centerLng: Double
    let initialRadiusMeters: Int
    let placingDecoy: Bool
    let isOutside: Bool
    let recenterToken: Int
    let meetupFitToken: Int
    let onOwnTap: () -> Void
    let onSelectPlayer: (String) -> Void
    let onSelectDecoy: (String) -> Void
    let onMapTap: (Double, Double) -> Void

    func makeCoordinator() -> Coordinator {
        return Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsUserLocation = false
        map.showsCompass = false
        map.showsScale = false
        map.showsTraffic = false
        map.pointOfInterestFilter = .excludingAll
        map.overrideUserInterfaceStyle = .dark
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        map.backgroundColor = UIColor(Theme.background)
        let center = CLLocationCoordinate2D(latitude: centerLat, longitude: centerLng)
        let span = fitSpan(lat: centerLat, lng: centerLng, radius: initialRadiusMeters)
        map.setRegion(MKCoordinateRegion(center: center, span: span), animated: false)
        context.coordinator.map = map

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleMapTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak map, weak coordinator = context.coordinator] in
            guard let map = map, let coordinator = coordinator, map.superview != nil else { return }
            coordinator.fitZone(map, animated: false)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(map)
    }

    private func fitSpan(lat: Double, lng: Double, radius: Int) -> MKCoordinateSpan {
        let meters = Double(max(120, radius))
        let latOff = Geo.latitudeOffset(meters * 1.45)
        let lngOff = Geo.longitudeOffset(lat, meters * 1.45)
        return MKCoordinateSpan(latitudeDelta: max(0.0002, latOff * 2),
                                longitudeDelta: max(0.0002, lngOff * 2))
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: GameMapView
        weak var map: MKMapView?

        private var zoneSignature = ""
        private var currentCircle: MKCircle?
        private var nextCircle: MKCircle?
        private var ownAnnotation: GameMapAnnotation?
        private var playerAnnotations: [String: GameMapAnnotation] = [:]
        private var decoyAnnotations: [String: GameMapAnnotation] = [:]
        private var zoneCentered = false
        private var lastRecenterToken: Int
        private var lastMeetupFitToken: Int

        init(parent: GameMapView) {
            self.parent = parent
            self.lastRecenterToken = parent.recenterToken
            self.lastMeetupFitToken = parent.meetupFitToken
            super.init()
        }

        // MARK: Update cycle

        func update(_ map: MKMapView) {
            updateZone(map)
            updateOwnAnnotation(map)
            updatePlayerAndDecoyAnnotations(map)
            if parent.recenterToken != lastRecenterToken {
                lastRecenterToken = parent.recenterToken
                recenter(map, animated: true)
            }
            if parent.meetupFitToken != lastMeetupFitToken {
                lastMeetupFitToken = parent.meetupFitToken
                fitMeetup(map)
            }
        }

        func fitZone(_ map: MKMapView, animated: Bool) {
            guard !zoneCentered else { return }
            zoneCentered = true
            let radius = max(120, parent.initialRadiusMeters)
            let lat = parent.centerLat
            let lng = parent.centerLng
            let latOff = Geo.latitudeOffset(Double(radius) * 1.45)
            let lngOff = Geo.longitudeOffset(lat, Double(radius) * 1.45)
            let span = MKCoordinateSpan(latitudeDelta: max(0.0002, latOff * 2),
                                        longitudeDelta: max(0.0002, lngOff * 2))
            let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                                            span: span)
            map.setRegion(map.regionThatFits(region), animated: animated)
        }

        private func recenter(_ map: MKMapView, animated: Bool) {
            if let location = parent.client.lastLocation {
                let center = CLLocationCoordinate2D(latitude: location.lat, longitude: location.lng)
                let region = MKCoordinateRegion(center: center,
                                                latitudinalMeters: 500,
                                                longitudinalMeters: 500)
                map.setRegion(map.regionThatFits(region), animated: animated)
                return
            }
            if let frame = parent.zoneFrame {
                let center = CLLocationCoordinate2D(latitude: frame.current.lat,
                                                     longitude: frame.current.lng)
                let region = MKCoordinateRegion(center: center, span: map.region.span)
                map.setRegion(map.regionThatFits(region), animated: animated)
            }
        }

        private func fitMeetup(_ map: MKMapView) {
            guard let rt = parent.client.runtime, rt.isMeetupActive else { return }
            let now = AppTime.nowMs()
            var north = -90.0
            var south = 90.0
            var east = -180.0
            var west = 180.0
            var count = 0
            for player in parent.client.livePlayers.values {
                if player.id == parent.client.playerId || !player.hasLocation
                    || !GameVisibility.isFreshLive(player, now: now) {
                    continue
                }
                north = max(north, player.lat)
                south = min(south, player.lat)
                east = max(east, player.lng)
                west = min(west, player.lng)
                count += 1
            }
            if count == 0 {
                recenter(map, animated: false)
                return
            }
            let pad = 0.0025
            let center = CLLocationCoordinate2D(latitude: (north + south) / 2,
                                                 longitude: (east + west) / 2)
            let span = MKCoordinateSpan(latitudeDelta: max(0.002, north - south + pad * 2),
                                        longitudeDelta: max(0.002, east - west + pad * 2))
            map.setRegion(map.regionThatFits(MKCoordinateRegion(center: center, span: span)),
                          animated: false)
        }

        // MARK: Zone overlays

        private func updateZone(_ map: MKMapView) {
            guard let frame = parent.zoneFrame else {
                if !zoneSignature.isEmpty {
                    zoneSignature = ""
                    if let current = currentCircle { map.removeOverlay(current) }
                    if let next = nextCircle { map.removeOverlay(next) }
                    currentCircle = nil
                    nextCircle = nil
                }
                return
            }
            let signature = String(format: "%.6f,%.6f,%d|%.6f,%.6f,%d|%@",
                                   frame.current.lat, frame.current.lng, frame.current.radiusMeters,
                                   frame.next.lat, frame.next.lng, frame.next.radiusMeters,
                                   parent.isOutside ? "out" : "in")
            if signature == zoneSignature { return }
            zoneSignature = signature
            if let current = currentCircle { map.removeOverlay(current) }
            if let next = nextCircle { map.removeOverlay(next) }
            let current = MKCircle(center: CLLocationCoordinate2D(latitude: frame.current.lat,
                                                                 longitude: frame.current.lng),
                                   radius: max(1, Double(frame.current.radiusMeters)))
            current.title = "current"
            let next = MKCircle(center: CLLocationCoordinate2D(latitude: frame.next.lat,
                                                              longitude: frame.next.lng),
                                radius: max(1, Double(frame.next.radiusMeters)))
            next.title = "next"
            currentCircle = current
            nextCircle = next
            map.addOverlays([next, current], level: .aboveRoads)
        }

        // MARK: Own marker

        private func updateOwnAnnotation(_ map: MKMapView) {
            guard let location = parent.client.lastLocation else {
                if let own = ownAnnotation {
                    map.removeAnnotation(own)
                    ownAnnotation = nil
                }
                return
            }
            let coordinate = CLLocationCoordinate2D(latitude: location.lat, longitude: location.lng)
            if let own = ownAnnotation {
                if own.coordinate.latitude != coordinate.latitude
                    || own.coordinate.longitude != coordinate.longitude {
                    own.coordinate = coordinate
                }
                return
            }
            let own = GameMapAnnotation(kind: .own, itemId: parent.client.playerId, coordinate: coordinate)
            ownAnnotation = own
            apply(own, initials: L10n.t("game_you_marker"), color: Self.ownColor,
                  isOwn: true, halo: false, map: map)
            map.addAnnotation(own)
        }

        private static let ownColor = UIColor(red: 0.27, green: 0.65, blue: 1.0, alpha: 1.0)
        private static let limeColor = UIColor(red: 0.82, green: 1.0, blue: 0.38, alpha: 1.0)
        private static let mintColor = UIColor(Theme.mint)

        // MARK: Player and decoy markers

        private struct MarkerSpec {
            let player: Player
            let coordinate: CLLocationCoordinate2D
        }

        private func updatePlayerAndDecoyAnnotations(_ map: MKMapView) {
            let now = AppTime.nowMs()
            var desiredPlayers: [String: MarkerSpec] = [:]
            if !parent.placingDecoy {
                desiredPlayers = computeVisiblePlayers(now: now)
            }
            reconcilePlayers(desiredPlayers, map: map)
            let desiredDecoys: [String: DecoyMarker] = parent.placingDecoy ? [:] : computeVisibleDecoys()
            reconcileDecoys(desiredDecoys, map: map)
        }

        private func computeVisiblePlayers(now: Int64) -> [String: MarkerSpec] {
            let client = parent.client
            guard let rt = client.runtime else { return [:] }
            var result: [String: MarkerSpec] = [:]
            if rt.isMeetupActive {
                for player in client.livePlayers.values {
                    if player.id == client.playerId || !player.hasLocation
                        || !GameVisibility.isFreshLive(player, now: now) {
                        continue
                    }
                    result[player.id] = MarkerSpec(player: player,
                                                   coordinate: CLLocationCoordinate2D(latitude: player.lat,
                                                                                      longitude: player.lng))
                }
                return result
            }

            let snapshot = client.pingSnapshot
            let me = client.livePlayers[client.playerId] ?? client.me
            let teamLive = client.isTeamLiveActive && me != nil && (me?.alive ?? false)
            let reveal = GameVisibility.isRevealActive(me, client: client)
            if snapshot.isEmpty && !teamLive && !reveal {
                return [:]
            }
            let live = client.livePlayers
            var shown = Set<String>()
            for pinged in snapshot {
                if pinged.id == client.playerId { continue }
                guard let current = live[pinged.id], current.alive else { continue }
                let coordinate: CLLocationCoordinate2D
                if GameVisibility.revealShows(me, current, client: client)
                    && GameVisibility.isFreshLive(current, now: now) {
                    coordinate = CLLocationCoordinate2D(latitude: current.lat, longitude: current.lng)
                } else if teamLive && GameVisibility.teamLiveEligible(me, current, client: client)
                    && GameVisibility.isFreshLive(current, now: now) {
                    coordinate = CLLocationCoordinate2D(latitude: current.lat, longitude: current.lng)
                } else {
                    coordinate = CLLocationCoordinate2D(latitude: pinged.lat, longitude: pinged.lng)
                }
                result[current.id] = MarkerSpec(player: current, coordinate: coordinate)
                shown.insert(current.id)
            }
            if teamLive {
                for current in live.values {
                    if current.id == client.playerId || shown.contains(current.id)
                        || !current.alive || !current.hasLocation
                        || !GameVisibility.teamLiveEligible(me, current, client: client)
                        || !GameVisibility.isFreshLive(current, now: now) {
                        continue
                    }
                    result[current.id] = MarkerSpec(player: current,
                                                   coordinate: CLLocationCoordinate2D(latitude: current.lat,
                                                                                      longitude: current.lng))
                }
            }
            if reveal {
                for current in live.values {
                    if current.id == client.playerId || shown.contains(current.id)
                        || !current.alive || !current.hasLocation
                        || !GameVisibility.revealShows(me, current, client: client)
                        || !GameVisibility.isFreshLive(current, now: now) {
                        continue
                    }
                    result[current.id] = MarkerSpec(player: current,
                                                   coordinate: CLLocationCoordinate2D(latitude: current.lat,
                                                                                      longitude: current.lng))
                }
            }
            return result
        }

        private func reconcilePlayers(_ desired: [String: MarkerSpec], map: MKMapView) {
            let removed = playerAnnotations.keys.filter { desired[$0] == nil }
            for id in removed {
                if let annotation = playerAnnotations.removeValue(forKey: id) {
                    map.removeAnnotation(annotation)
                }
            }
            for (id, spec) in desired {
                let color = GameVisibility.markerColor(spec.player, client: parent.client)
                if let annotation = playerAnnotations[id] {
                    if annotation.coordinate.latitude != spec.coordinate.latitude
                        || annotation.coordinate.longitude != spec.coordinate.longitude {
                        annotation.coordinate = spec.coordinate
                    }
                    apply(annotation, initials: spec.player.initials, color: color,
                          isOwn: false, halo: false, map: map)
                } else {
                    let annotation = GameMapAnnotation(kind: .player, itemId: id,
                                                       coordinate: spec.coordinate)
                    playerAnnotations[id] = annotation
                    apply(annotation, initials: spec.player.initials, color: color,
                          isOwn: false, halo: false, map: map)
                    map.addAnnotation(annotation)
                }
            }
        }

        private func computeVisibleDecoys() -> [DecoyMarker] {
            let client = parent.client
            guard let rt = client.runtime, !rt.ended, !parent.placingDecoy,
                  let me = client.livePlayers[client.playerId] ?? client.me,
                  me.alive else { return [] }
            let all = client.activeDecoyMarkers()
            let settings = rt.lobby.settings
            if GameVisibility.isHunter(me, settings: settings) {
                return all
            }
            return all.filter { $0.ownerId == client.playerId }
        }

        private func reconcileDecoys(_ desiredList: [DecoyMarker], map: MKMapView) {
            var desired: [String: DecoyMarker] = [:]
            for decoy in desiredList { desired[decoy.id] = decoy }
            let removed = decoyAnnotations.keys.filter { desired[$0] == nil }
            for id in removed {
                if let annotation = decoyAnnotations.removeValue(forKey: id) {
                    map.removeAnnotation(annotation)
                }
            }
            for (id, decoy) in desired {
                let own = decoy.ownerId == parent.client.playerId
                let color = own ? Self.limeColor : Self.mintColor
                let coordinate = CLLocationCoordinate2D(latitude: decoy.lat, longitude: decoy.lng)
                if let annotation = decoyAnnotations[id] {
                    if annotation.coordinate.latitude != coordinate.latitude
                        || annotation.coordinate.longitude != coordinate.longitude {
                        annotation.coordinate = coordinate
                    }
                    apply(annotation, initials: decoy.initials, color: color,
                          isOwn: false, halo: false, map: map)
                } else {
                    let annotation = GameMapAnnotation(kind: .decoy, itemId: id, coordinate: coordinate)
                    decoyAnnotations[id] = annotation
                    apply(annotation, initials: decoy.initials, color: color,
                          isOwn: false, halo: false, map: map)
                    map.addAnnotation(annotation)
                }
            }
        }

        private func apply(_ annotation: GameMapAnnotation, initials: String, color: UIColor,
                           isOwn: Bool, halo: Bool, map: MKMapView) {
            let key = initials + "|" + (isOwn ? "own" : "pin")
            if annotation.renderKey == key && annotation.color == color && annotation.hasHalo == halo {
                return
            }
            annotation.initials = initials
            annotation.color = color
            annotation.isOwn = isOwn
            annotation.hasHalo = halo
            annotation.renderKey = key
            if let view = map.view(for: annotation) {
                applyImage(to: view, annotation: annotation)
            }
        }

        private func applyImage(to view: MKAnnotationView, annotation: GameMapAnnotation) {
            let image = GameMapMarkerRenderer.image(initials: annotation.initials,
                                                    color: annotation.color,
                                                    own: annotation.isOwn,
                                                    halo: annotation.hasHalo)
            view.image = image
            view.canShowCallout = false
            view.isEnabled = true
            view.displayPriority = .required
            view.centerOffset = CGPoint(x: 0, y: -image.size.height / 2)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let circle = overlay as? MKCircle else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKCircleRenderer(circle: circle)
            if circle.title == "next" {
                let color = UIColor(Theme.orange)
                renderer.strokeColor = color.withAlphaComponent(0.9)
                renderer.fillColor = color.withAlphaComponent(0.04)
                renderer.lineWidth = 2
                renderer.lineDashPattern = [7, 7]
            } else {
                let color = parent.isOutside ? UIColor(Theme.red) : UIColor(Theme.mint)
                renderer.strokeColor = color.withAlphaComponent(0.95)
                renderer.fillColor = color.withAlphaComponent(parent.isOutside ? 0.14 : 0.08)
                renderer.lineWidth = 2.5
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? GameMapAnnotation else { return nil }
            let identifier = "gamePin"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: pin, reuseIdentifier: identifier)
            view.annotation = pin
            applyImage(to: view, annotation: pin)
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation as? GameMapAnnotation else { return }
            mapView.deselectAnnotation(annotation, animated: false)
            if parent.placingDecoy {
                parent.onMapTap(annotation.coordinate.latitude, annotation.coordinate.longitude)
                return
            }
            switch annotation.kind {
            case .own:
                parent.onOwnTap()
            case .player:
                parent.onSelectPlayer(annotation.itemId)
            case .decoy:
                parent.onSelectDecoy(annotation.itemId)
            }
        }

        // MARK: Map tap (decoy placement)

        @objc func handleMapTap(_ recognizer: UITapGestureRecognizer) {
            guard parent.placingDecoy, let map = map, recognizer.state == .ended else { return }
            let point = recognizer.location(in: map)
            var hit: UIView? = map.hitTest(point, with: nil)
            while let current = hit {
                if current is MKAnnotationView { return }
                hit = current.superview
            }
            let coordinate = map.convert(point, toCoordinateFrom: map)
            parent.onMapTap(coordinate.latitude, coordinate.longitude)
        }
    }
}

