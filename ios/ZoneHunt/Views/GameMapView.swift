import SwiftUI
import UIKit
import MapKit

struct GameMapView: UIViewRepresentable {
    let zoneFrame: ZoneGeometry.Frame?
    let players: [Player]
    let isOutside: Bool
    let recenterToken: Int
    let onSelect: (Player) -> Void

    func makeCoordinator() -> Coordinator {
        return Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = false
        map.showsScale = false
        map.pointOfInterestFilter = .excludingAll
        map.overrideUserInterfaceStyle = .dark
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.layoutMargins = UIEdgeInsets(top: 170, left: 24, bottom: 150, right: 24)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(map: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: GameMapView
        private var zoneSignature = ""
        private var playerSignature = ""
        private var lastRecenter = -1
        private var didCenter = false

        init(parent: GameMapView) {
            self.parent = parent
            super.init()
        }

        func update(map: MKMapView) {
            if let frame = parent.zoneFrame {
                let signature = String(format: "%.5f,%.5f,%d|%.5f,%.5f,%d|%@",
                                       frame.current.lat, frame.current.lng, frame.current.radiusMeters,
                                       frame.next.lat, frame.next.lng, frame.next.radiusMeters,
                                       parent.isOutside ? "out" : "in")
                if signature != zoneSignature {
                    zoneSignature = signature
                    map.removeOverlays(map.overlays)
                    let current = MKCircle(center: CLLocationCoordinate2D(latitude: frame.current.lat,
                                                                          longitude: frame.current.lng),
                                           radius: Double(frame.current.radiusMeters))
                    current.title = "current"
                    let next = MKCircle(center: CLLocationCoordinate2D(latitude: frame.next.lat,
                                                                       longitude: frame.next.lng),
                                        radius: Double(frame.next.radiusMeters))
                    next.title = "next"
                    map.addOverlays([next, current], level: .aboveRoads)
                }
            }

            let signature = parent.players.map {
                "\($0.id):\($0.lat):\($0.lng):\($0.isSeeker):\($0.isZombie):\($0.frozen):\($0.isAssassin)"
            }.joined(separator: "|")
            if signature != playerSignature {
                playerSignature = signature
                let existing = map.annotations.compactMap { $0 as? PlayerAnnotation }
                map.removeAnnotations(existing)
                let annotations = parent.players.map { PlayerAnnotation(player: $0) }
                map.addAnnotations(annotations)
            }

            if !didCenter || lastRecenter != parent.recenterToken {
                didCenter = true
                lastRecenter = parent.recenterToken
                center(map: map)
            }
        }

        private func center(map: MKMapView) {
            let coordinate: CLLocationCoordinate2D
            let meters: Double
            if let frame = parent.zoneFrame {
                coordinate = CLLocationCoordinate2D(latitude: frame.current.lat, longitude: frame.current.lng)
                meters = min(6000, max(260, Double(frame.current.radiusMeters) * 3.2))
            } else if map.userLocation.location != nil {
                coordinate = map.userLocation.coordinate
                meters = 600
            } else {
                return
            }
            let region = MKCoordinateRegion(center: coordinate,
                                            latitudinalMeters: meters,
                                            longitudinalMeters: meters)
            map.setRegion(map.regionThatFits(region), animated: true)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let circle = overlay as? MKCircle else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKCircleRenderer(circle: circle)
            if circle.title == "next" {
                renderer.strokeColor = UIColor(Theme.orange).withAlphaComponent(0.9)
                renderer.fillColor = UIColor(Theme.orange).withAlphaComponent(0.04)
                renderer.lineWidth = 1.5
                renderer.lineDashPattern = [6, 6]
            } else {
                let color = parent.isOutside ? Theme.red : Theme.mint
                renderer.strokeColor = UIColor(color).withAlphaComponent(0.95)
                renderer.fillColor = UIColor(color).withAlphaComponent(parent.isOutside ? 0.14 : 0.08)
                renderer.lineWidth = 2.5
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? PlayerAnnotation else { return nil }
            let identifier = "player"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: identifier)
            view.annotation = pin
            view.canShowCallout = false
            view.glyphText = pin.player.initials
            view.glyphTintColor = .black
            view.markerTintColor = UIColor(Theme.color(for: pin.player))
            view.displayPriority = .required
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let pin = view.annotation as? PlayerAnnotation else { return }
            parent.onSelect(pin.player)
            mapView.deselectAnnotation(view.annotation, animated: false)
        }
    }
}

final class PlayerAnnotation: NSObject, MKAnnotation {
    let player: Player
    dynamic var coordinate: CLLocationCoordinate2D

    init(player: Player) {
        self.player = player
        self.coordinate = CLLocationCoordinate2D(latitude: player.lat, longitude: player.lng)
        super.init()
    }
}
