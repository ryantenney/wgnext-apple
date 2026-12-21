// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// What the user picked on the location picker.
enum LocationChoice {
    /// The "no specific location" row — clears the assignment.
    case clear
    /// A city from the bundled database.
    case city(MapCity)
    /// A pin dropped on the map, already reverse-geocoded.
    case pinned(EndpointLocation)
    /// Track the device's own position via CoreLocation ("my location" only).
    case currentDevice
}

/// Searchable city picker used to assign a location to a tunnel endpoint or to
/// set the user's own location on the Map Home screen. Above the city list it
/// offers the clear option, optionally "Use Current Location", and a
/// "Choose on Map…" row that pushes `MapPinPickerViewController`.
class LocationPickerViewController: UITableViewController {

    /// Title for the "no specific location" row shown above the city list
    /// (e.g. "Automatic (Time Zone)"), or nil to offer no such row.
    private let clearOptionTitle: String?
    /// Whether to offer the CoreLocation option (only meaningful for "my location").
    private let offersCurrentLocation: Bool
    /// Existing assignment, used to centre the map picker.
    private let initialLocation: EndpointLocation?
    private let onSelect: (LocationChoice) -> Void

    private let searchController = UISearchController(searchResultsController: nil)
    private var filteredCities = MapCityDatabase.cities

    /// Rows in the section above the city list, in display order.
    private enum OptionRow {
        case clear(String)
        case currentDevice
        case chooseOnMap
    }

    private var isSearching: Bool {
        let searchText = searchController.searchBar.text ?? ""
        return !searchText.isEmpty
    }

    /// The options section is hidden while searching so results fill the screen.
    private var optionRows: [OptionRow] {
        guard !isSearching else { return [] }
        var rows = [OptionRow]()
        if let clearOptionTitle = clearOptionTitle {
            rows.append(.clear(clearOptionTitle))
        }
        // Strict privacy hides both: device location ends in a place-name
        // lookup at Apple, and the map picker loads Apple map tiles for the
        // area being placed. City search uses the built-in list.
        guard !PrivacySettings.isStrict else { return rows }
        if offersCurrentLocation {
            rows.append(.currentDevice)
        }
        rows.append(.chooseOnMap)
        return rows
    }

    private var hasOptionSection: Bool {
        return !optionRows.isEmpty
    }

    init(clearOptionTitle: String?,
         offersCurrentLocation: Bool = false,
         initialLocation: EndpointLocation? = nil,
         onSelect: @escaping (LocationChoice) -> Void) {
        self.clearOptionTitle = clearOptionTitle
        self.offersCurrentLocation = offersCurrentLocation
        self.initialLocation = initialLocation
        self.onSelect = onSelect
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        if navigationController?.viewControllers.first === self {
            navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                                action: #selector(cancelTapped))
        }
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = tr("mapHomeSearchPlaceholder")
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
    }

    @objc private func cancelTapped() {
        dismiss(animated: true)
    }

    private func finish(with choice: LocationChoice) {
        onSelect(choice)
        if let navController = navigationController, navController.viewControllers.first !== self {
            navController.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    private func presentMapPinPicker() {
        let pinPickerVC = MapPinPickerViewController(initialLocation: initialLocation) { [weak self] location in
            // The pin picker pops itself; hand the result on without popping again.
            self?.onSelect(.pinned(location))
        }
        pinPickerVC.title = title
        navigationController?.pushViewController(pinPickerVC, animated: true)
    }

    /// Choosing device location is only useful if it can actually be read, so
    /// send the user to Settings rather than silently doing nothing.
    private func selectCurrentDeviceLocation() {
        guard !DeviceLocationProvider.shared.isDenied else {
            let alert = UIAlertController(title: tr("mapHomeLocationUnavailableTitle"),
                                          message: tr("mapHomeLocationDeniedMessage"),
                                          preferredStyle: .alert)
            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                alert.addAction(UIAlertAction(title: tr("mapHomeOpenSettings"), style: .default) { _ in
                    UIApplication.shared.open(settingsURL)
                })
            }
            alert.addAction(UIAlertAction(title: tr("actionOK"), style: .cancel))
            present(alert, animated: true)
            return
        }
        finish(with: .currentDevice)
    }

    // MARK: - Table view

    override func numberOfSections(in tableView: UITableView) -> Int {
        return hasOptionSection ? 2 : 1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if hasOptionSection && section == 0 {
            return optionRows.count
        }
        return filteredCities.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "LocationCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "LocationCell")
        cell.accessoryType = .none

        if hasOptionSection && indexPath.section == 0 {
            switch optionRows[indexPath.row] {
            case .clear(let title):
                cell.textLabel?.text = title
                cell.detailTextLabel?.text = nil
                cell.imageView?.image = UIImage(systemName: "location.slash")
            case .currentDevice:
                cell.textLabel?.text = tr("mapHomeUseCurrentLocation")
                cell.detailTextLabel?.text = tr("mapHomeUseCurrentLocationSubtitle")
                cell.imageView?.image = UIImage(systemName: "location.fill")
            case .chooseOnMap:
                cell.textLabel?.text = tr("mapHomeChooseOnMap")
                cell.detailTextLabel?.text = nil
                cell.imageView?.image = UIImage(systemName: "mappin.and.ellipse")
                cell.accessoryType = .disclosureIndicator
            }
            cell.detailTextLabel?.textColor = .secondaryLabel
            return cell
        }

        let city = filteredCities[indexPath.row]
        let flag = city.flagEmoji
        cell.textLabel?.text = flag.isEmpty ? city.name : "\(flag) \(city.name)"
        cell.detailTextLabel?.text = city.country
        cell.detailTextLabel?.textColor = .secondaryLabel
        cell.imageView?.image = nil
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if hasOptionSection && indexPath.section == 0 {
            switch optionRows[indexPath.row] {
            case .clear:
                finish(with: .clear)
            case .currentDevice:
                selectCurrentDeviceLocation()
            case .chooseOnMap:
                presentMapPinPicker()
            }
        } else {
            finish(with: .city(filteredCities[indexPath.row]))
        }
    }
}

// MARK: - UISearchResultsUpdating

extension LocationPickerViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text ?? ""
        if query.isEmpty {
            filteredCities = MapCityDatabase.cities
        } else {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            filteredCities = MapCityDatabase.cities.filter {
                $0.name.range(of: query, options: options) != nil
                    || $0.country.range(of: query, options: options) != nil
            }
        }
        tableView.reloadData()
    }
}
