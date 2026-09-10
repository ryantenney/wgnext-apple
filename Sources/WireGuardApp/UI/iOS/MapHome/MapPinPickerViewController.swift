// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit
import MapKit

/// Drop-a-pin location picker: a real MapKit map where tapping places (or
/// moves) a pin, with the pin reverse-geocoded to a city/country label. Used
/// for endpoint locations whose city isn't in the bundled database, and for
/// setting "my location" precisely.
///
/// Reached from `LocationPickerViewController`'s "Choose on Map…" row.
class MapPinPickerViewController: UIViewController {

    private let onSelect: (EndpointLocation) -> Void

    private let mapView = MKMapView()
    private let calloutLabel = UILabel()
    private let calloutContainer = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let annotation = MKPointAnnotation()

    private let geocoder = CLGeocoder()
    /// Latest placemark for the dropped pin; nil until geocoding lands.
    private var resolvedPlacemark: CLPlacemark?
    /// Bumped on every drop so a slow geocode for an old pin can't overwrite a newer one.
    private var geocodeGeneration = 0
    private var hasPin = false

    /// - Parameters:
    ///   - initialLocation: existing assignment to centre on and pre-pin.
    ///   - onSelect: called with the chosen location when the user taps Save.
    init(initialLocation: EndpointLocation?, onSelect: @escaping (EndpointLocation) -> Void) {
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)

        if let initialLocation = initialLocation {
            let coordinate = CLLocationCoordinate2D(latitude: initialLocation.latitude, longitude: initialLocation.longitude)
            annotation.coordinate = coordinate
            hasPin = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self,
                                                            action: #selector(saveTapped))
        navigationItem.rightBarButtonItem?.isEnabled = hasPin
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                               action: #selector(cancelTapped))
        }

        configureMapView()
        configureCallout()
        configureLocateButton()

        if hasPin {
            mapView.addAnnotation(annotation)
            mapView.setRegion(MKCoordinateRegion(center: annotation.coordinate,
                                                 latitudinalMeters: 400_000,
                                                 longitudinalMeters: 400_000), animated: false)
            reverseGeocodePin()
        } else {
            updateCallout(text: tr("mapHomePinPickerHint"))
        }
    }

    private func configureMapView() {
        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.showsUserLocation = DeviceLocationProvider.shared.isAuthorized
        mapView.delegate = self
        view.addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(mapTapped(_:)))
        mapView.addGestureRecognizer(tap)
    }

    private func configureCallout() {
        calloutContainer.translatesAutoresizingMaskIntoConstraints = false
        calloutContainer.layer.cornerRadius = 14
        calloutContainer.layer.cornerCurve = .continuous
        calloutContainer.clipsToBounds = true
        view.addSubview(calloutContainer)

        calloutLabel.translatesAutoresizingMaskIntoConstraints = false
        calloutLabel.font = .preferredFont(forTextStyle: .subheadline)
        calloutLabel.adjustsFontForContentSizeCategory = true
        calloutLabel.textColor = .white
        calloutLabel.textAlignment = .center
        calloutLabel.numberOfLines = 2
        calloutContainer.contentView.addSubview(calloutLabel)

        NSLayoutConstraint.activate([
            calloutContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            calloutContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            calloutContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            calloutContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),

            calloutLabel.leadingAnchor.constraint(equalTo: calloutContainer.contentView.leadingAnchor, constant: 16),
            calloutLabel.trailingAnchor.constraint(equalTo: calloutContainer.contentView.trailingAnchor, constant: -16),
            calloutLabel.topAnchor.constraint(equalTo: calloutContainer.contentView.topAnchor, constant: 11),
            calloutLabel.bottomAnchor.constraint(equalTo: calloutContainer.contentView.bottomAnchor, constant: -11)
        ])
    }

    private func configureLocateButton() {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: "location.fill"), for: .normal)
        button.tintColor = .label
        button.backgroundColor = .systemBackground
        button.layer.cornerRadius = 8
        button.layer.cornerCurve = .continuous
        button.accessibilityLabel = tr("mapHomePinPickerLocateMe")
        button.addTarget(self, action: #selector(locateMeTapped), for: .touchUpInside)
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            button.widthAnchor.constraint(equalToConstant: 42),
            button.heightAnchor.constraint(equalToConstant: 42)
        ])
    }

    // MARK: - Actions

    @objc private func cancelTapped() {
        dismiss(animated: true)
    }

    @objc private func mapTapped(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: mapView)
        let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
        dropPin(at: coordinate)
    }

    @objc private func locateMeTapped() {
        DeviceLocationProvider.shared.requestLocation { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let location):
                self.mapView.showsUserLocation = true
                let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
                self.mapView.setRegion(MKCoordinateRegion(center: coordinate,
                                                          latitudinalMeters: 50_000,
                                                          longitudinalMeters: 50_000), animated: true)
                self.dropPin(at: coordinate)
            case .failure(let failure):
                self.presentLocationFailure(failure)
            }
        }
    }

    private func dropPin(at coordinate: CLLocationCoordinate2D) {
        annotation.coordinate = coordinate
        if !hasPin {
            hasPin = true
            mapView.addAnnotation(annotation)
            navigationItem.rightBarButtonItem?.isEnabled = true
        }
        resolvedPlacemark = nil
        updateCallout(text: EndpointLocation.coordinateLabel(latitude: coordinate.latitude, longitude: coordinate.longitude))
        reverseGeocodePin()
    }

    private func reverseGeocodePin() {
        geocodeGeneration += 1
        let generation = geocodeGeneration
        let coordinate = annotation.coordinate
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                guard let self = self, generation == self.geocodeGeneration else { return }
                self.resolvedPlacemark = placemarks?.first
                self.updateCallout(text: self.currentLocation().flaggedDisplayName)
            }
        }
    }

    /// The location the Save button would commit.
    private func currentLocation() -> EndpointLocation {
        return EndpointLocation(placemark: resolvedPlacemark, coordinate: annotation.coordinate)
    }

    private func updateCallout(text: String) {
        calloutLabel.text = text
        annotation.title = hasPin ? text : nil
    }

    @objc private func saveTapped() {
        guard hasPin else { return }
        onSelect(currentLocation())
        if let navController = navigationController, navController.viewControllers.first !== self {
            navController.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    private func presentLocationFailure(_ failure: DeviceLocationProvider.Failure) {
        let message = failure == .notAuthorized
            ? tr("mapHomeLocationDeniedMessage")
            : tr("mapHomeLocationUnavailableMessage")
        let alert = UIAlertController(title: tr("mapHomeLocationUnavailableTitle"), message: message,
                                      preferredStyle: .alert)
        if failure == .notAuthorized, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            alert.addAction(UIAlertAction(title: tr("mapHomeOpenSettings"), style: .default) { _ in
                UIApplication.shared.open(settingsURL)
            })
        }
        alert.addAction(UIAlertAction(title: tr("actionOK"), style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: - MKMapViewDelegate

extension MapPinPickerViewController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard !(annotation is MKUserLocation) else { return nil }
        let identifier = "MapHomePin"
        let markerView = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
        markerView.annotation = annotation
        markerView.isDraggable = true
        markerView.canShowCallout = false
        markerView.animatesWhenAdded = true
        return markerView
    }

    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView,
                 didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
        guard newState == .ending || newState == .canceling else { return }
        dropPin(at: annotation.coordinate)
    }
}
