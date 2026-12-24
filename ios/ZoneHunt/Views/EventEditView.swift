import SwiftUI
import MapKit

struct EventEditView: View {
    @ObservedObject var social: SocialClient
    let initialGroupId: String?
    let onCreated: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedGroupId: String?
    @State private var title = ""
    @State private var titleError = false
    @State private var startsAt: Date = EventEditView.defaultStartDate()
    @State private var selectedLat: Double?
    @State private var selectedLng: Double?
    @State private var radiusProgress: Double = 12
    @State private var recenterToken = 0

    @State private var toastText: String?
    @State private var toastToken = UUID()
    @FocusState private var titleFocused: Bool

    private var groups: [SocialGroup] {
        return social.groups
    }

    private var currentRadius: Int {
        return 30 + Int(radiusProgress.rounded()) * 10
    }

    private var selectedCoordinate: CLLocationCoordinate2D? {
        guard let lat = selectedLat, let lng = selectedLng else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private var initialCenter: CLLocationCoordinate2D {
        if let lat = social.lastLat, let lng = social.lastLng {
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        if let lat = selectedLat, let lng = selectedLng {
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        return CLLocationCoordinate2D(latitude: 52.5200, longitude: 13.4050)
    }

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                header
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        groupSection
                        titleSection
                        whenSection
                        locationSection
                        radiusSection
                        Text(L10n.t("social_event_window_note"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            createEvent()
                        } label: {
                            Text(L10n.t("social_event_create_action"))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .padding(.top, 2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
            }

            if let toast = toastText {
                VStack {
                    Spacer()
                    ToastPill(text: toast)
                        .padding(.bottom, 28)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            if selectedGroupId == nil {
                selectedGroupId = preferredGroupId()
            }
            if social.hasLocation, selectedLat == nil, selectedLng == nil {
                selectedLat = social.lastLat
                selectedLng = social.lastLng
            }
        }
        .onChange(of: title) { value in
            if value.count > 60 {
                title = String(value.prefix(60))
            }
            if titleError && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                titleError = false
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.cardStrong))
            }
            .buttonStyle(.plain)

            Text(L10n.t("social_event_create_title"))
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var groupSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_event_group"))
            if groups.isEmpty {
                Text(L10n.t("social_no_groups"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(groups) { group in
                            let selected = group.gid == selectedGroupId
                            Button {
                                selectedGroupId = group.gid
                            } label: {
                                Text(group.name)
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                    .foregroundColor(selected ? Color(red: 0.02, green: 0.10, blue: 0.07) : .white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selected ? Theme.mint : Theme.surface2)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(selected ? Color.clear : Theme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var titleSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_event_title_hint"))
            TextField(L10n.t("social_event_title_hint"), text: $title)
                .focused($titleFocused)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(fieldBackground(error: titleError))
                .submitLabel(.done)
            if titleError {
                Text(L10n.t("social_event_title_required"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.red)
            }
        }
    }

    private var whenSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_event_when"))
            HStack(spacing: 10) {
                Image(systemName: "calendar")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.mint)
                Text(L10n.t("social_event_pick_time"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Spacer(minLength: 4)
                DatePicker("", selection: $startsAt,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .tint(Theme.mint)
                    .environment(\.locale, appLocale)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(fieldBackground(error: false))
            Text(DateText.mediumDateTime(Int64(startsAt.timeIntervalSince1970 * 1000)))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(Theme.mint)
        }
    }

    private var locationSection: some View {
        sectionCard {
            SectionTitle(text: L10n.t("social_event_location"))
            Text(L10n.t("social_event_location_hint"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            EventLocationMapView(coordinate: selectedCoordinate,
                                 initialCenter: initialCenter,
                                 recenterToken: recenterToken) { lat, lng in
                selectedLat = lat
                selectedLng = lng
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )

            if let lat = selectedLat, let lng = selectedLng {
                Text(L10n.t("social_event_coords", coordText(lat), coordText(lng)))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.mint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L10n.t("social_event_location_none"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.orange)
            }

            Button {
                useCurrentLocation()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(L10n.t("social_event_use_location"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                }
                .foregroundColor(Theme.mint)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(Theme.mint.opacity(0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Theme.mint.opacity(0.28), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var radiusSection: some View {
        sectionCard {
            HStack {
                SectionTitle(text: L10n.t("social_event_radius"))
                Spacer(minLength: 8)
                Text(L10n.t("social_event_radius_value", currentRadius))
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundColor(Theme.mint)
            }
            Slider(value: $radiusProgress, in: 0...497, step: 1)
                .tint(Theme.mint)
            Text(L10n.t("social_event_radius_hint"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Helpers

    private static func defaultStartDate() -> Date {
        let nowMs = AppTime.wallMs()
        let hourMs: Int64 = 60 * 60 * 1000
        let minuteMs: Int64 = 60 * 1000
        let raw = nowMs + hourMs
        let rounded = (raw / minuteMs) * minuteMs
        return Date(timeIntervalSince1970: Double(rounded) / 1000.0)
    }

    private var appLocale: Locale {
        return Locale(identifier: AppLanguage.effectiveCode)
    }

    private func preferredGroupId() -> String? {
        if let initial = initialGroupId,
           groups.contains(where: { $0.gid == initial }) {
            return initial
        }
        return groups.first?.gid
    }

    private func sectionCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
    }

    private func fieldBackground(error: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Theme.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(error ? Theme.red : Theme.border, lineWidth: 1)
            )
    }

    private func coordText(_ value: Double) -> String {
        return String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private func useCurrentLocation() {
        guard let lat = social.lastLat, let lng = social.lastLng else {
            showToast(L10n.t("social_event_location_missing"))
            return
        }
        selectedLat = lat
        selectedLng = lng
        recenterToken += 1
    }

    private func createEvent() {
        titleFocused = false
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty {
            titleError = true
            showToast(L10n.t("social_event_title_required"))
            return
        }
        titleError = false
        guard let gid = selectedGroupId ?? groups.first?.gid,
              groups.contains(where: { $0.gid == gid }) else {
            showToast(L10n.t("social_no_groups"))
            return
        }
        guard let lat = selectedLat, let lng = selectedLng else {
            showToast(L10n.t("social_event_location_required"))
            return
        }
        let startsAtMs = Int64(startsAt.timeIntervalSince1970 * 1000)
        if startsAtMs <= AppTime.wallMs() {
            showToast(L10n.t("social_event_time_past"))
            return
        }
        guard social.connected else {
            showToast(L10n.t("social_offline"))
            return
        }
        guard social.createEvent(gid: gid, rawTitle: cleanTitle, startsAt: startsAtMs,
                                 lat: lat, lng: lng, radiusMeters: currentRadius) != nil else {
            showToast(L10n.t("social_offline"))
            return
        }
        onCreated()
        dismiss()
    }

    private func showToast(_ text: String) {
        let token = UUID()
        toastToken = token
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if toastToken == token {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastText = nil
                }
            }
        }
    }
}

// MARK: - MapKit location picker

private struct EventLocationMapView: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D?
    let initialCenter: CLLocationCoordinate2D
    let recenterToken: Int
    let onTap: (Double, Double) -> Void

    func makeCoordinator() -> Coordinator {
        return Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        let region = MKCoordinateRegion(center: initialCenter,
                                        latitudinalMeters: 1400,
                                        longitudinalMeters: 1400)
        map.setRegion(region, animated: false)

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        context.coordinator.lastRecenterToken = recenterToken
        context.coordinator.updatePin(map, coordinate: coordinate)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updatePin(map, coordinate: coordinate)
        if context.coordinator.lastRecenterToken != recenterToken,
           let target = coordinate {
            context.coordinator.lastRecenterToken = recenterToken
            let region = MKCoordinateRegion(center: target,
                                            latitudinalMeters: 1200,
                                            longitudinalMeters: 1200)
            map.setRegion(region, animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: EventLocationMapView
        var lastRecenterToken = -1
        private var pin: MKPointAnnotation?

        init(parent: EventLocationMapView) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: map)
            let coord = map.convert(point, toCoordinateFrom: map)
            parent.onTap(coord.latitude, coord.longitude)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        func updatePin(_ map: MKMapView, coordinate: CLLocationCoordinate2D?) {
            guard let coordinate = coordinate else {
                if let pin = pin {
                    map.removeAnnotation(pin)
                    self.pin = nil
                }
                return
            }
            if let pin = pin {
                if abs(pin.coordinate.latitude - coordinate.latitude) > 0.0000001
                    || abs(pin.coordinate.longitude - coordinate.longitude) > 0.0000001 {
                    pin.coordinate = coordinate
                }
            } else {
                let annotation = MKPointAnnotation()
                annotation.coordinate = coordinate
                annotation.title = L10n.t("social_event_location")
                map.addAnnotation(annotation)
                pin = annotation
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MKPointAnnotation else { return nil }
            let identifier = "eventPin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.markerTintColor = UIColor(red: 0.463, green: 0.902, blue: 0.765, alpha: 1.0)
            view.glyphTintColor = UIColor(red: 0.02, green: 0.10, blue: 0.07, alpha: 1.0)
            view.canShowCallout = false
            return view
        }
    }
}
