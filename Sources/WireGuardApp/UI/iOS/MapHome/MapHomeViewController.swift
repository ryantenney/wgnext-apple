// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import UIKit

/// A pill-shaped button that pads its intrinsic size, replacing the
/// deprecated contentEdgeInsets.
/// How the Map Home card shows its action: title, colors, and whether it is
/// the full-width button or the compact pill in the tunnel row.
private struct CardActionStyle {
    let title: String
    let isEnabled: Bool
    let background: UIColor
    let titleColor: UIColor
    let compact: Bool
}

private class ChipButton: UIButton {
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 28, height: size.height + 12)
    }
}

/// The map-based landing page: a stylized world map showing the user's
/// approximate position, the selected tunnel's endpoints, and animated arcs
/// for the traffic path — including both legs of a tunnel-in-tunnel chain and
/// the standby/hot-spare connections of a failover group.
///
/// This screen is additive: the classic tunnels list remains the default
/// landing page unless "Open at launch" is enabled here.
class MapHomeViewController: UIViewController {

    private let tunnelsManager: TunnelsManager

    private var selectedTunnel: TunnelContainer?
    private var lastGroupState: [String: Any]?
    private var lastScene: MapScene?
    private var runtimeStatsText: String?
    private var tunnelObservations = [NSKeyValueObservation]()
    private var pollTimer: Timer?
    private weak var previousActivationDelegate: TunnelsManagerActivationDelegate?

    // MARK: - Views

    private let mapView = ConnectionMapView()

    private let gradientView = UIView()
    private let gradientLayer = CAGradientLayer()
    private var statusStackView: UIStackView?

    // MARK: Fold-aware panes
    //
    // The map (with the status header) frames itself in `mapPaneGuide`; the
    // card sits in `controlPaneGuide`. Both cover the whole view unless an
    // iPhone Duo is partially open, when they move to either side of the fold:
    // map above / card below in the laptop pose, map leading / card trailing
    // in the book pose.

    private let mapPaneGuide = UILayoutGuide()
    private let controlPaneGuide = UILayoutGuide()
    private let visibleMapGuide = UILayoutGuide()
    private let visibleControlGuide = UILayoutGuide()

    /// Widest the card gets on wide displays (iPhone Duo inner display,
    /// landscape).
    private static let maxCardWidth: CGFloat = 560

    // The status header centers on the card when they share a pane (no fold,
    // laptop pose) and on the map pane in the book pose; `applyFold` switches.
    private var headerCenteredOnCard: NSLayoutConstraint?
    private var headerCenteredOnMapPane: NSLayoutConstraint?
    private var mapPaneLeft: NSLayoutConstraint?
    private var mapPaneRight: NSLayoutConstraint?
    private var mapPaneBottom: NSLayoutConstraint?
    private var controlPaneLeft: NSLayoutConstraint?
    private var controlPaneRight: NSLayoutConstraint?
    private var controlPaneTop: NSLayoutConstraint?

    private let closeButton: UIButton = {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "xmark"), for: .normal)
        button.tintColor = UIColor(white: 1, alpha: 0.8)
        button.backgroundColor = UIColor(white: 1, alpha: 0.12)
        button.layer.cornerRadius = 17
        return button
    }()

    private let menuButton: UIButton = {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        button.tintColor = UIColor(white: 1, alpha: 0.8)
        button.backgroundColor = UIColor(white: 1, alpha: 0.12)
        button.layer.cornerRadius = 17
        button.showsMenuAsPrimaryAction = true
        return button
    }()

    private let statusIconContainer: UIView = {
        let view = UIView()
        view.layer.cornerRadius = 27
        return view
    }()

    private let statusIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        imageView.contentMode = .center
        return imageView
    }()

    private let statusTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 22, weight: .bold)
        label.textColor = .white
        label.textAlignment = .center
        // Narrow displays (the iPhone Duo outer display, long translations)
        // shrink the title rather than truncate it.
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        return label
    }()

    private let statusPillLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = UIColor(white: 1, alpha: 0.75)
        label.textAlignment = .center
        return label
    }()

    private let statusPillContainer: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(white: 0.1, alpha: 0.72)
        view.layer.cornerRadius = 14
        return view
    }()

    private let cardView: UIView = {
        let view = UIView()
        view.backgroundColor = MapPalette.backgroundElevated.withAlphaComponent(0.96)
        view.layer.cornerRadius = 20
        view.layer.borderWidth = 1
        view.layer.borderColor = UIColor(white: 1, alpha: 0.07).cgColor
        return view
    }()

    private let kindIconContainer: UIView = {
        let view = UIView()
        view.backgroundColor = MapPalette.accent.withAlphaComponent(0.16)
        view.layer.cornerRadius = 10
        return view
    }()

    private let kindIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.tintColor = MapPalette.accent
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        imageView.contentMode = .center
        return imageView
    }()

    private let selectionNameLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 17, weight: .semibold)
        label.textColor = .white
        return label
    }()

    private let selectionDetailLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = UIColor(white: 1, alpha: 0.55)
        return label
    }()

    /// Live traffic for an active connection, on its own line so the
    /// location or route in `selectionDetailLabel` never truncates it.
    private let selectionStatsLabel: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = UIColor(white: 1, alpha: 0.55)
        label.isHidden = true
        return label
    }()

    private let selectorChevronView: UIImageView = {
        let imageView = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))
        imageView.tintColor = UIColor(white: 1, alpha: 0.45)
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        imageView.contentMode = .center
        return imageView
    }()

    private let selectorButton: UIButton = {
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = true
        return button
    }()

    private let connectButton: UIButton = {
        let button = UIButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        button.layer.cornerRadius = 14
        return button
    }()

    /// Stands in for `connectButton` once a connection is under way
    /// (Cancel, Disconnect): a small pill in the tunnel row, so the card's
    /// space goes to the connection's details rather than to its off switch.
    private let compactActionButton: UIButton = {
        let button = ChipButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        button.titleLabel?.adjustsFontForContentSizeCategory = false
        button.layer.cornerRadius = 15
        button.isHidden = true
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }()

    /// Keeps the row's text clear of `compactActionButton` while it shows.
    private var textClearsCompactAction: NSLayoutConstraint?

    private let unlocatedChipButton: UIButton = {
        let button = ChipButton(type: .system)
        button.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        button.setTitleColor(.white, for: .normal)
        button.backgroundColor = UIColor(white: 0.1, alpha: 0.85)
        button.layer.cornerRadius = 15
        button.layer.borderWidth = 1
        button.layer.borderColor = MapPalette.accent.withAlphaComponent(0.5).cgColor
        button.isHidden = true
        return button
    }()

    // MARK: - Lifecycle

    init(tunnelsManager: TunnelsManager) {
        self.tunnelsManager = tunnelsManager
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        pollTimer?.invalidate()
        if tunnelsManager.activationDelegate === self {
            tunnelsManager.activationDelegate = previousActivationDelegate
        }
    }

    override func loadView() {
        let foldTrackingView = FoldTrackingView()
        foldTrackingView.onDivisionChange = { [weak self] division in
            self?.applyFold(division)
        }
        view = foldTrackingView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = MapPalette.background

        buildViewHierarchy()

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        connectButton.addTarget(self, action: #selector(connectTapped), for: .touchUpInside)
        compactActionButton.addTarget(self, action: #selector(connectTapped), for: .touchUpInside)
        unlocatedChipButton.addTarget(self, action: #selector(unlocatedChipTapped), for: .touchUpInside)
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.buildOptionsMenuItems() ?? [])
            }
        ])
        selectorButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.buildSelectionMenuItems() ?? [])
            }
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(locationsDidChange),
                                               name: EndpointLocationStore.locationsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)

        selectTunnel(initialSelection(), animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        gradientLayer.frame = gradientView.bounds

        // Frame the map inside its pane, clear of the status header and, when
        // the card shares the pane (no fold, or laptop pose), clear of the card.
        // Use the safe-area part of the pane so the pin stays in what is
        // visible.
        var pane = visibleMapGuide.layoutFrame
        let card = cardView.frame
        let cardSharesPane = card.minX < pane.maxX && card.maxX > pane.minX
        if cardSharesPane {
            // Narrow the frame to be symmetric about the card's center, so
            // the pin lines up with the card and the header.
            let halfWidth = max(0, min(card.midX - pane.minX, pane.maxX - card.midX))
            pane = CGRect(x: card.midX - halfWidth, y: pane.minY, width: halfWidth * 2, height: pane.height)
        }
        let bottomEdge = cardSharesPane ? min(card.minY, pane.maxY) : pane.maxY
        let topInset = max((statusStackView?.frame.maxY ?? 130) + 28, pane.minY + 28)
        let bottomInset = max(view.bounds.height - bottomEdge + 36, view.safeAreaInsets.bottom + 24)
        let insets = UIEdgeInsets(top: topInset,
                                  left: pane.minX + 44,
                                  bottom: bottomInset,
                                  right: view.bounds.width - pane.maxX + 44)
        if mapView.cameraInsets != insets {
            mapView.cameraInsets = insets
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if tunnelsManager.activationDelegate !== self {
            previousActivationDelegate = tunnelsManager.activationDelegate
            tunnelsManager.activationDelegate = self
        }
        startPolling()
        refreshUI(animated: false)
        // In device-location mode the dot should reflect where the user is now,
        // not where they were when they last opened the map. No-op otherwise.
        UserLocationProvider.refreshDeviceLocationIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed {
            stopPolling()
            if tunnelsManager.activationDelegate === self {
                tunnelsManager.activationDelegate = previousActivationDelegate
            }
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    // MARK: - View hierarchy

    private func buildViewHierarchy() {
        view.addSubview(mapView)
        mapView.translatesAutoresizingMaskIntoConstraints = false

        gradientLayer.colors = [MapPalette.unprotectedTint.withAlphaComponent(0.3).cgColor, UIColor.clear.cgColor]
        gradientLayer.locations = [0, 0.45]
        gradientView.layer.addSublayer(gradientLayer)
        gradientView.isUserInteractionEnabled = false
        view.addSubview(gradientView)
        gradientView.translatesAutoresizingMaskIntoConstraints = false

        statusIconContainer.addSubview(statusIconView)
        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusPillContainer.addSubview(statusPillLabel)
        statusPillLabel.translatesAutoresizingMaskIntoConstraints = false

        let statusStack = UIStackView(arrangedSubviews: [statusIconContainer, statusTitleLabel, statusPillContainer])
        statusStack.axis = .vertical
        statusStack.alignment = .center
        statusStack.spacing = 10
        view.addSubview(statusStack)
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        statusStackView = statusStack

        view.addSubview(closeButton)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(menuButton)
        menuButton.translatesAutoresizingMaskIntoConstraints = false

        let selectionTextStack = UIStackView(arrangedSubviews: [selectionNameLabel, selectionDetailLabel])
        selectionTextStack.axis = .vertical
        selectionTextStack.alignment = .leading
        selectionTextStack.spacing = 2

        kindIconContainer.addSubview(kindIconView)
        kindIconView.translatesAutoresizingMaskIntoConstraints = false

        let selectorRow = UIView()
        selectorRow.addSubview(kindIconContainer)
        kindIconContainer.translatesAutoresizingMaskIntoConstraints = false
        // Name and route on top, beside the action and chevron; traffic
        // underneath across the row's full width.
        let selectionTextColumn = UIStackView(arrangedSubviews: [selectionTextStack, selectionStatsLabel])
        selectionTextColumn.axis = .vertical
        selectionTextColumn.alignment = .leading
        selectionTextColumn.spacing = 2
        selectorRow.addSubview(selectionTextColumn)
        selectionTextColumn.translatesAutoresizingMaskIntoConstraints = false
        selectorRow.addSubview(selectorChevronView)
        selectorChevronView.translatesAutoresizingMaskIntoConstraints = false
        selectorRow.addSubview(selectorButton)
        selectorButton.translatesAutoresizingMaskIntoConstraints = false
        selectorRow.addSubview(compactActionButton)
        compactActionButton.translatesAutoresizingMaskIntoConstraints = false
        textClearsCompactAction = selectionTextStack.trailingAnchor.constraint(lessThanOrEqualTo: compactActionButton.leadingAnchor, constant: -10)

        let cardStack = UIStackView(arrangedSubviews: [selectorRow, connectButton])
        cardStack.axis = .vertical
        cardStack.spacing = 14
        cardView.addSubview(cardStack)
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)
        cardView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(unlocatedChipButton)
        unlocatedChipButton.translatesAutoresizingMaskIntoConstraints = false

        view.addLayoutGuide(mapPaneGuide)
        view.addLayoutGuide(controlPaneGuide)
        let mapPaneLeft = mapPaneGuide.leftAnchor.constraint(equalTo: view.leftAnchor)
        let mapPaneRight = mapPaneGuide.rightAnchor.constraint(equalTo: view.rightAnchor)
        let mapPaneBottom = mapPaneGuide.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        let controlPaneLeft = controlPaneGuide.leftAnchor.constraint(equalTo: view.leftAnchor)
        let controlPaneRight = controlPaneGuide.rightAnchor.constraint(equalTo: view.rightAnchor)
        let controlPaneTop = controlPaneGuide.topAnchor.constraint(equalTo: view.topAnchor)
        self.mapPaneLeft = mapPaneLeft
        self.mapPaneRight = mapPaneRight
        self.mapPaneBottom = mapPaneBottom
        self.controlPaneLeft = controlPaneLeft
        self.controlPaneRight = controlPaneRight
        self.controlPaneTop = controlPaneTop

        // Below required so the card stack can collapse it while hidden.
        let connectButtonHeight = connectButton.heightAnchor.constraint(equalToConstant: 52)
        connectButtonHeight.priority = .required - 1

        // 48 pt unless the text needs more (the stats line while connected).
        let selectorRowCompact = selectorRow.heightAnchor.constraint(equalToConstant: 48)
        selectorRowCompact.priority = .defaultLow

        // The part of the control pane outside the safe-area insets. The card
        // fills it, up to `maxCardWidth`, and centers on it.
        view.addLayoutGuide(visibleControlGuide)
        let visibleControlLeftHug = visibleControlGuide.leftAnchor.constraint(equalTo: controlPaneGuide.leftAnchor)
        visibleControlLeftHug.priority = .defaultLow
        let visibleControlRightHug = visibleControlGuide.rightAnchor.constraint(equalTo: controlPaneGuide.rightAnchor)
        visibleControlRightHug.priority = .defaultLow
        let cardFillsPane = cardView.widthAnchor.constraint(equalTo: visibleControlGuide.widthAnchor, constant: -32)
        cardFillsPane.priority = .defaultHigh
        // Once capped, the card centers on the whole pane (the screen when
        // there is no fold) rather than the safe area, moving aside only as
        // far as a side inset requires.
        let cardCenteredOnPane = cardView.centerXAnchor.constraint(equalTo: controlPaneGuide.centerXAnchor)
        cardCenteredOnPane.priority = .defaultHigh - 10

        // Header and card share an axis; the header moves off it only as far
        // as the close/menu buttons or a side inset require.
        let headerCenteredOnCard = statusStack.centerXAnchor.constraint(equalTo: cardView.centerXAnchor)
        headerCenteredOnCard.priority = .defaultHigh - 10
        let headerCenteredOnMapPane = statusStack.centerXAnchor.constraint(equalTo: visibleMapGuide.centerXAnchor)
        headerCenteredOnMapPane.priority = .defaultHigh - 10
        self.headerCenteredOnCard = headerCenteredOnCard
        self.headerCenteredOnMapPane = headerCenteredOnMapPane
        // Laptop pose: keep the card below the fold if it fits.
        let cardBelowFold = cardView.topAnchor.constraint(greaterThanOrEqualTo: controlPaneGuide.topAnchor, constant: 12)
        cardBelowFold.priority = .defaultHigh

        // The part of the map pane outside the safe-area insets. The status
        // header centers on it, so a side inset (the iPhone Duo outer display
        // puts the status bar in a vertical strip) doesn't push the title
        // into the menu button.
        view.addLayoutGuide(visibleMapGuide)
        let visibleLeftHug = visibleMapGuide.leftAnchor.constraint(equalTo: mapPaneGuide.leftAnchor)
        visibleLeftHug.priority = .defaultLow
        let visibleRightHug = visibleMapGuide.rightAnchor.constraint(equalTo: mapPaneGuide.rightAnchor)
        visibleRightHug.priority = .defaultLow

        NSLayoutConstraint.activate([
            visibleMapGuide.leftAnchor.constraint(greaterThanOrEqualTo: mapPaneGuide.leftAnchor),
            visibleMapGuide.leftAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leftAnchor),
            visibleMapGuide.rightAnchor.constraint(lessThanOrEqualTo: mapPaneGuide.rightAnchor),
            visibleMapGuide.rightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.rightAnchor),
            visibleMapGuide.topAnchor.constraint(equalTo: mapPaneGuide.topAnchor),
            visibleMapGuide.bottomAnchor.constraint(equalTo: mapPaneGuide.bottomAnchor),
            visibleLeftHug, visibleRightHug,

            mapPaneLeft, mapPaneRight, mapPaneBottom,
            mapPaneGuide.topAnchor.constraint(equalTo: view.topAnchor),
            controlPaneLeft, controlPaneRight, controlPaneTop,
            controlPaneGuide.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            visibleControlGuide.leftAnchor.constraint(greaterThanOrEqualTo: controlPaneGuide.leftAnchor),
            visibleControlGuide.leftAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leftAnchor),
            visibleControlGuide.rightAnchor.constraint(lessThanOrEqualTo: controlPaneGuide.rightAnchor),
            visibleControlGuide.rightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.rightAnchor),
            visibleControlGuide.topAnchor.constraint(equalTo: controlPaneGuide.topAnchor),
            visibleControlGuide.bottomAnchor.constraint(equalTo: controlPaneGuide.bottomAnchor),
            visibleControlLeftHug, visibleControlRightHug,

            cardView.leftAnchor.constraint(greaterThanOrEqualTo: visibleControlGuide.leftAnchor, constant: 16),
            cardView.rightAnchor.constraint(lessThanOrEqualTo: visibleControlGuide.rightAnchor, constant: -16),
            cardCenteredOnPane,
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: MapHomeViewController.maxCardWidth),
            cardFillsPane,
            cardBelowFold,

            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            gradientView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gradientView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gradientView.topAnchor.constraint(equalTo: view.topAnchor),
            gradientView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.widthAnchor.constraint(equalToConstant: 34),
            closeButton.heightAnchor.constraint(equalToConstant: 34),

            menuButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            menuButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            menuButton.widthAnchor.constraint(equalToConstant: 34),
            menuButton.heightAnchor.constraint(equalToConstant: 34),

            statusStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            headerCenteredOnCard,
            statusStack.leftAnchor.constraint(greaterThanOrEqualTo: visibleMapGuide.leftAnchor),
            statusStack.rightAnchor.constraint(lessThanOrEqualTo: visibleMapGuide.rightAnchor),
            statusStack.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: 8),
            statusStack.trailingAnchor.constraint(lessThanOrEqualTo: menuButton.leadingAnchor, constant: -8),

            statusIconContainer.widthAnchor.constraint(equalToConstant: 54),
            statusIconContainer.heightAnchor.constraint(equalToConstant: 54),
            statusIconView.centerXAnchor.constraint(equalTo: statusIconContainer.centerXAnchor),
            statusIconView.centerYAnchor.constraint(equalTo: statusIconContainer.centerYAnchor),

            statusPillLabel.leadingAnchor.constraint(equalTo: statusPillContainer.leadingAnchor, constant: 14),
            statusPillLabel.trailingAnchor.constraint(equalTo: statusPillContainer.trailingAnchor, constant: -14),
            statusPillLabel.topAnchor.constraint(equalTo: statusPillContainer.topAnchor, constant: 6),
            statusPillLabel.bottomAnchor.constraint(equalTo: statusPillContainer.bottomAnchor, constant: -6),

            kindIconContainer.leadingAnchor.constraint(equalTo: selectorRow.leadingAnchor),
            kindIconContainer.centerYAnchor.constraint(equalTo: selectionTextStack.centerYAnchor),
            kindIconContainer.widthAnchor.constraint(equalToConstant: 36),
            kindIconContainer.heightAnchor.constraint(equalToConstant: 36),
            kindIconView.centerXAnchor.constraint(equalTo: kindIconContainer.centerXAnchor),
            kindIconView.centerYAnchor.constraint(equalTo: kindIconContainer.centerYAnchor),

            selectionTextColumn.leadingAnchor.constraint(equalTo: kindIconContainer.trailingAnchor, constant: 12),
            selectionTextColumn.centerYAnchor.constraint(equalTo: selectorRow.centerYAnchor),
            selectionTextColumn.topAnchor.constraint(greaterThanOrEqualTo: selectorRow.topAnchor),
            selectionTextColumn.trailingAnchor.constraint(lessThanOrEqualTo: selectorRow.trailingAnchor, constant: -4),
            kindIconContainer.topAnchor.constraint(greaterThanOrEqualTo: selectorRow.topAnchor),
            selectionTextStack.trailingAnchor.constraint(lessThanOrEqualTo: selectorChevronView.leadingAnchor, constant: -8),

            selectorChevronView.trailingAnchor.constraint(equalTo: selectorRow.trailingAnchor, constant: -4),
            selectorChevronView.centerYAnchor.constraint(equalTo: selectionTextStack.centerYAnchor),

            compactActionButton.trailingAnchor.constraint(equalTo: selectorChevronView.leadingAnchor, constant: -12),
            compactActionButton.centerYAnchor.constraint(equalTo: selectionTextStack.centerYAnchor),
            compactActionButton.heightAnchor.constraint(equalToConstant: 30),

            selectorButton.leadingAnchor.constraint(equalTo: selectorRow.leadingAnchor),
            selectorButton.trailingAnchor.constraint(equalTo: selectorRow.trailingAnchor),
            selectorButton.topAnchor.constraint(equalTo: selectorRow.topAnchor),
            selectorButton.bottomAnchor.constraint(equalTo: selectorRow.bottomAnchor),

            selectorRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
            selectorRowCompact,
            connectButtonHeight,

            cardStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            cardStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            cardStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 14),
            cardStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -14),

            cardView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            unlocatedChipButton.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            unlocatedChipButton.bottomAnchor.constraint(equalTo: cardView.topAnchor, constant: -12)
        ])
    }

    // MARK: - Fold

    /// Moves the panes to either side of an iPhone Duo fold, or back to the
    /// whole view when there is none. Called from the root view's constraint
    /// pass, so only constants change here.
    private func applyFold(_ division: CGRect?) {
        let bounds = view.bounds
        var mapLeft: CGFloat = 0, mapRight: CGFloat = 0, mapBottom: CGFloat = 0
        var controlLeft: CGFloat = 0, controlRight: CGFloat = 0, controlTop: CGFloat = 0
        var isBookPose = false

        if let fold = division, !fold.isEmpty {
            if fold.width >= fold.height {
                // Laptop pose: map on the upper half, card on the lower half.
                mapBottom = -(bounds.height - fold.minY)
                controlTop = fold.maxY
            } else if view.effectiveUserInterfaceLayoutDirection == .leftToRight {
                // Book pose: map on the leading side, card on the trailing side.
                isBookPose = true
                mapRight = -(bounds.width - fold.minX)
                controlLeft = fold.maxX
            } else {
                isBookPose = true
                mapLeft = fold.maxX
                controlRight = -(bounds.width - fold.minX)
            }
        }

        mapPaneLeft?.constant = mapLeft
        mapPaneRight?.constant = mapRight
        mapPaneBottom?.constant = mapBottom
        controlPaneLeft?.constant = controlLeft
        controlPaneRight?.constant = controlRight
        controlPaneTop?.constant = controlTop
        // Deactivate first so the two are never active together.
        if isBookPose {
            headerCenteredOnCard?.isActive = false
            headerCenteredOnMapPane?.isActive = true
        } else {
            headerCenteredOnMapPane?.isActive = false
            headerCenteredOnCard?.isActive = true
        }
        view.setNeedsLayout()
    }

    // MARK: - Selection

    private func initialSelection() -> TunnelContainer? {
        let allSelectable = tunnelsManager.failoverGroupTunnels + tunnelsManager.titGroupTunnels + tunnelsManager.tunnels
        if let persistedName = MapHomeSettings.selectedTunnelName,
           let persisted = allSelectable.first(where: { $0.name == persistedName }) {
            return persisted
        }
        if let operating = tunnelsManager.tunnelInOperation() {
            return operating
        }
        return allSelectable.first
    }

    private func selectTunnel(_ tunnel: TunnelContainer?, animated: Bool) {
        selectedTunnel = tunnel
        MapHomeSettings.selectedTunnelName = tunnel?.name
        lastGroupState = nil
        runtimeStatsText = nil
        tunnelObservations = []
        if let tunnel = tunnel {
            tunnelObservations.append(tunnel.observe(\.status) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.runtimeStatsText = nil
                    self?.refreshUI(animated: true)
                }
            })
            // On-demand changes move the card between Connect, standby and
            // paused without any status change.
            let onDemandChanged: () -> Void = { [weak self] in
                DispatchQueue.main.async { self?.refreshUI(animated: true) }
            }
            tunnelObservations.append(tunnel.observe(\.isActivateOnDemandEnabled) { _, _ in onDemandChanged() })
            tunnelObservations.append(tunnel.observe(\.isOnDemandSuspended) { _, _ in onDemandChanged() })
            tunnelObservations.append(tunnel.observe(\.hasOnDemandRules) { _, _ in onDemandChanged() })
        }
        refreshUI(animated: animated)
        pollLiveState()
    }

    private func buildSelectionMenuItems() -> [UIMenuElement] {
        var sections = [UIMenuElement]()

        func actions(for tunnels: [TunnelContainer], image: UIImage?) -> [UIAction] {
            return tunnels.map { tunnel in
                UIAction(title: tunnel.name, image: image,
                         state: tunnel === selectedTunnel ? .on : .off) { [weak self] _ in
                    self?.selectTunnel(tunnel, animated: true)
                }
            }
        }

        let failoverActions = actions(for: tunnelsManager.failoverGroupTunnels,
                                      image: UIImage(systemName: "arrow.triangle.2.circlepath"))
        if !failoverActions.isEmpty {
            sections.append(UIMenu(title: tr("mapHomeMenuFailoverGroups"), options: .displayInline, children: failoverActions))
        }

        let titActions = actions(for: tunnelsManager.titGroupTunnels,
                                 image: UIImage(systemName: "smallcircle.filled.circle"))
        if !titActions.isEmpty {
            sections.append(UIMenu(title: tr("mapHomeMenuTiTGroups"), options: .displayInline, children: titActions))
        }

        let tunnelActions = actions(for: tunnelsManager.tunnels, image: UIImage(systemName: "lock.shield"))
        if !tunnelActions.isEmpty {
            sections.append(UIMenu(title: tr("mapHomeMenuTunnels"), options: .displayInline, children: tunnelActions))
        }

        if sections.isEmpty {
            sections.append(UIAction(title: tr("mapHomeMenuNoTunnels"), attributes: .disabled) { _ in })
        }
        return sections
    }

    private func buildOptionsMenuItems() -> [UIMenuElement] {
        let myLocation = UIAction(title: tr("mapHomeMenuSetMyLocation"),
                                  image: UIImage(systemName: "location")) { [weak self] _ in
            self?.presentMyLocationPicker()
        }
        let endpointLocations = UIAction(title: tr("mapHomeMenuEndpointLocations"),
                                         image: UIImage(systemName: "mappin.and.ellipse")) { [weak self] _ in
            self?.presentEndpointLocationsList()
        }
        let showAtLaunch = UIAction(title: tr("mapHomeMenuOpenAtLaunch"),
                                    image: UIImage(systemName: "house"),
                                    state: MapHomeSettings.isShownAtLaunch ? .on : .off) { _ in
            MapHomeSettings.isShownAtLaunch.toggle()
        }
        return [myLocation, endpointLocations, UIMenu(options: .displayInline, children: [showAtLaunch])]
    }

    // MARK: - Live state polling

    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.pollLiveState()
        }
        pollLiveState()
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollLiveState() {
        guard let tunnel = selectedTunnel, tunnel.status == .active else { return }

        if let kind = tunnel.groupKind {
            tunnelsManager.getGroupState(kind: kind, for: tunnel) { [weak self] state in
                DispatchQueue.main.async {
                    guard let self = self, let state = state, self.selectedTunnel === tunnel else { return }
                    self.lastGroupState = state
                    self.refreshUI(animated: true)
                }
            }
        } else {
            tunnel.getRuntimeTunnelConfiguration { [weak self] runtimeConfig in
                DispatchQueue.main.async {
                    guard let self = self, self.selectedTunnel === tunnel else { return }
                    if let peers = runtimeConfig?.peers, !peers.isEmpty {
                        let rxTotal = peers.reduce(UInt64(0)) { $0 + ($1.rxBytes ?? 0) }
                        let txTotal = peers.reduce(UInt64(0)) { $0 + ($1.txBytes ?? 0) }
                        self.runtimeStatsText = MapHomeViewController.statsText(rxBytes: rxTotal, txBytes: txTotal)
                    }
                    self.updateCard()
                }
            }
        }
    }

    private static func statsText(rxBytes: UInt64, txBytes: UInt64) -> String? {
        guard rxBytes > 0 || txBytes > 0 else { return nil }
        return "↓ \(FormattingHelpers.prettyBytes(rxBytes))  ↑ \(FormattingHelpers.prettyBytes(txBytes))"
    }

    // MARK: - UI refresh

    private func refreshUI(animated: Bool) {
        updateHeader(animated: animated)
        updateCard(animated: animated)
        refreshScene(animated: animated)
    }

    private func refreshScene(animated: Bool) {
        let scene = MapSceneBuilder.scene(for: selectedTunnel,
                                          groupState: lastGroupState,
                                          userLocation: UserLocationProvider.current())
        if scene != lastScene {
            mapView.setScene(scene, animated: animated && lastScene != nil)
            lastScene = scene
        }
        updateUnlocatedChip(unlocatedNames: scene.unlocatedTunnelNames)
    }

    private enum ProtectionState {
        case protected
        case connecting
        /// On-demand is armed but its rules keep the tunnel down on the
        /// current network (a trusted SSID, say): switched on, not connected.
        case standby
        case unprotected
    }

    private var protectionState: ProtectionState {
        guard let tunnel = selectedTunnel else { return .unprotected }
        switch tunnel.status {
        case .active, .reasserting, .restarting:
            return .protected
        case .activating, .waiting:
            return .connecting
        case .inactive:
            return tunnel.isOnDemandStandingBy ? .standby : .unprotected
        case .deactivating:
            return .unprotected
        }
    }

    private func updateHeader(animated: Bool) {
        let tint: UIColor
        switch protectionState {
        case .protected:
            tint = MapPalette.protectedTint
            statusIconView.image = UIImage(systemName: "lock.fill")
            statusTitleLabel.text = tr("mapHomeStatusProtected")
        case .connecting:
            tint = MapPalette.connectingTint
            statusIconView.image = UIImage(systemName: "lock.rotation")
            statusTitleLabel.text = selectedTunnel?.status == .waiting ? tr("mapHomeStatusWaiting") : tr("mapHomeStatusConnecting")
        case .standby:
            tint = MapPalette.standbyTint
            statusIconView.image = UIImage(systemName: "shield.lefthalf.filled")
            statusTitleLabel.text = tr("mapHomeStatusStandby")
        case .unprotected:
            tint = MapPalette.unprotectedTint
            statusIconView.image = UIImage(systemName: "lock.open.fill")
            statusTitleLabel.text = tr("mapHomeStatusUnprotected")
        }
        statusIconView.tintColor = tint
        statusIconContainer.backgroundColor = tint.withAlphaComponent(0.16)
        statusPillLabel.text = pillText()

        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.4 : 0)
        gradientLayer.colors = [tint.withAlphaComponent(0.28).cgColor, UIColor.clear.cgColor]
        CATransaction.commit()
    }

    private func pillText() -> String {
        if let tunnel = selectedTunnel, tunnel.status == .active {
            var parts = [String]()
            if let exitLocation = currentExitLocation() {
                parts.append(exitLocation.flaggedDisplayName)
            }
            if IPDiscoverySettings.isEnabled, let discoveredIP = IPDiscoverySettings.discoveredIP {
                parts.append(discoveredIP)
            }
            if parts.isEmpty {
                parts.append(tunnel.name)
            }
            return parts.joined(separator: " · ")
        }
        let userLocation = UserLocationProvider.current()
        return userLocation.isManualOverride ? userLocation.label : tr(format: "mapHomeLocationApproximate (%@)", userLocation.label)
    }

    /// The location traffic exits from: the active failover member, the inner
    /// (exit) hop of a tunnel-in-tunnel chain, or the tunnel's own endpoint.
    private func currentExitLocation() -> EndpointLocation? {
        guard let tunnel = selectedTunnel else { return nil }
        let locations = EndpointLocationStore.locationsByTunnelName()
        switch tunnel.groupKind {
        case .failover:
            let members = tunnel.mapHomeFailoverMemberNames
            let activeName = (lastGroupState?["activeConfig"] as? String) ?? members.first
            return activeName.flatMap { locations[$0] }
        case .tunnelInTunnel:
            if let innerName = tunnel.mapHomeTiTInnerName, let location = locations[innerName] {
                return location
            }
            return tunnel.mapHomeTiTOuterName.flatMap { locations[$0] }
        case nil:
            return locations[tunnel.name]
        }
    }

    private func updateCard(animated: Bool = false) {
        guard let tunnel = selectedTunnel else {
            kindIconView.image = UIImage(systemName: "lock.shield")
            selectionNameLabel.text = tr("mapHomeNoTunnelsTitle")
            selectionDetailLabel.text = tr("mapHomeNoTunnelsDetail")
            setSelectionStats(nil)
            setAction(CardActionStyle(title: tr("mapHomeActionConnect"), isEnabled: false, background: UIColor(white: 1, alpha: 0.1),
                                      titleColor: UIColor(white: 1, alpha: 0.4), compact: false), animated: animated)
            return
        }

        selectionNameLabel.text = tunnel.name
        switch tunnel.groupKind {
        case .failover:
            kindIconView.image = UIImage(systemName: "arrow.triangle.2.circlepath")
        case .tunnelInTunnel:
            kindIconView.image = UIImage(systemName: "smallcircle.filled.circle")
        case nil:
            kindIconView.image = UIImage(systemName: "lock.shield")
        }
        let detail = selectionDetailText(for: tunnel)
        selectionDetailLabel.text = detail.text
        setSelectionStats(detail.stats)

        // Connect is the card's main action; once a connection is under way
        // its controls shrink into the row.
        switch tunnel.status {
        case .inactive where tunnel.isOnDemandStandingBy:
            // Switched on but idle: the only thing to do is switch it off,
            // the same as the yellow switch in the tunnels list.
            setAction(CardActionStyle(title: tr("mapHomeActionTurnOffOnDemand"), isEnabled: true,
                                      background: MapPalette.standbyTint.withAlphaComponent(0.22),
                                      titleColor: MapPalette.standbyTint, compact: false), animated: animated)
        case .inactive:
            setAction(CardActionStyle(title: tr("mapHomeActionConnect"), isEnabled: true, background: MapPalette.accent,
                                      titleColor: .white, compact: false), animated: animated)
        case .activating, .waiting:
            setAction(CardActionStyle(title: tr("actionCancel"), isEnabled: true, background: MapPalette.accent.withAlphaComponent(0.5),
                                      titleColor: .white, compact: true), animated: animated)
        case .active, .restarting, .reasserting:
            setAction(CardActionStyle(title: tr("mapHomeActionDisconnect"), isEnabled: true, background: UIColor(white: 1, alpha: 0.14),
                                      titleColor: .white, compact: true), animated: animated)
        case .deactivating:
            setAction(CardActionStyle(title: tr("mapHomeActionDisconnecting"), isEnabled: false, background: UIColor(white: 1, alpha: 0.1),
                                      titleColor: UIColor(white: 1, alpha: 0.5), compact: true), animated: animated)
        }
    }

    /// Styles the card's action and shows it either as the full-width
    /// `connectButton` or as `compactActionButton` in the tunnel row.
    private func setAction(_ style: CardActionStyle, animated: Bool) {
        let compact = style.compact
        let button = compact ? compactActionButton : connectButton
        button.setTitle(style.title, for: .normal)
        button.isEnabled = style.isEnabled
        button.backgroundColor = style.background
        button.setTitleColor(style.titleColor, for: .normal)

        guard compactActionButton.isHidden == compact else { return }
        let changes = {
            self.connectButton.isHidden = compact
            self.connectButton.alpha = compact ? 0 : 1
            self.compactActionButton.isHidden = !compact
            self.compactActionButton.alpha = compact ? 1 : 0
            self.textClearsCompactAction?.isActive = compact
            self.view.layoutIfNeeded()
        }
        if animated && view.window != nil {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState], animations: changes)
        } else {
            changes()
        }
    }

    private func setSelectionStats(_ stats: String?) {
        selectionStatsLabel.text = stats
        if selectionStatsLabel.isHidden != (stats == nil) {
            selectionStatsLabel.isHidden = stats == nil
        }
    }

    /// The card's second line (location, route or group state) and, for an
    /// active connection, its traffic for the third line.
    private func selectionDetailText(for tunnel: TunnelContainer) -> (text: String, stats: String?) {
        let locations = EndpointLocationStore.locationsByTunnelName()
        var parts = [String]()
        var stats: String?

        switch tunnel.groupKind {
        case .failover:
            let members = tunnel.mapHomeFailoverMemberNames
            if tunnel.status == .active {
                let activeName = (lastGroupState?["activeConfig"] as? String) ?? members.first ?? "?"
                let display = locations[activeName]?.flaggedDisplayName ?? activeName
                parts.append(tr(format: "mapHomeDetailVia (%@)", display))
                if let spareIndex = lastGroupState?["hotSpareConfigIndex"] as? Int,
                   let spareAge = lastGroupState?["hotSpareHandshakeAge"] as? Double,
                   spareAge < 180, spareIndex < members.count {
                    parts.append(tr("mapHomeDetailSpareReady"))
                }
                if let rxBytes = lastGroupState?["rxBytes"] as? UInt64,
                   let txBytes = lastGroupState?["txBytes"] as? UInt64 {
                    stats = MapHomeViewController.statsText(rxBytes: rxBytes, txBytes: txBytes)
                }
            } else {
                parts.append(tr(format: "mapHomeDetailFailoverConnections (%d)", members.count))
            }
        case .tunnelInTunnel:
            let outerName = tunnel.mapHomeTiTOuterName ?? "?"
            let innerName = tunnel.mapHomeTiTInnerName ?? "?"
            let outerDisplay = locations[outerName]?.displayName ?? outerName
            let innerDisplay = locations[innerName]?.displayName ?? innerName
            parts.append(tr(format: "mapHomeDetailViaChain (%1$@ to %2$@)", outerDisplay, innerDisplay))
            if tunnel.status == .active,
               let rxBytes = lastGroupState?["innerRxBytes"] as? UInt64,
               let txBytes = lastGroupState?["innerTxBytes"] as? UInt64 {
                stats = MapHomeViewController.statsText(rxBytes: rxBytes, txBytes: txBytes)
            }
        case nil:
            if let location = locations[tunnel.name] {
                parts.append(location.flaggedDisplayName)
            } else {
                parts.append(tr("mapHomeDetailNoLocation"))
            }
            if tunnel.status == .active {
                stats = runtimeStatsText
            }
        }
        if tunnel.hasOnDemandRules {
            if tunnel.isActivateOnDemandEnabled {
                parts.append(tr("mapHomeDetailOnDemand"))
            } else if tunnel.isOnDemandSuspended {
                parts.append(tr("mapHomeDetailOnDemandPaused"))
            }
        }
        return (parts.joined(separator: " · "), stats)
    }

    private func updateUnlocatedChip(unlocatedNames: [String]) {
        guard let firstName = unlocatedNames.first else {
            unlocatedChipButton.isHidden = true
            return
        }
        var title = tr(format: "mapHomeSetLocationTitle (%@)", firstName)
        if unlocatedNames.count > 1 {
            title = tr(format: "mapHomeSetLocationTitleMore (%1$@ and %2$d)", title, unlocatedNames.count - 1)
        }
        unlocatedChipButton.setTitle(title, for: .normal)
        unlocatedChipButton.isHidden = false
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func connectTapped() {
        guard let tunnel = selectedTunnel else { return }
        switch tunnel.status {
        case .inactive where tunnel.isOnDemandStandingBy:
            tunnelsManager.setOnDemandEnabled(false, on: tunnel) { _ in }
        case .inactive where tunnel.hasOnDemandRules:
            // Same as switching it on in the tunnels list: arm on-demand and
            // let its rules decide. Where they keep the tunnel down, the card
            // moves to standby instead of looking as if nothing happened.
            tunnelsManager.setOnDemandEnabled(true, on: tunnel) { _ in }
        case .inactive:
            tunnelsManager.startActivation(of: tunnel)
        case .active, .activating, .waiting, .restarting, .reasserting:
            if tunnel.isActivateOnDemandEnabled {
                tunnelsManager.setOnDemandEnabled(false, on: tunnel) { [weak self] error in
                    guard error == nil, let self = self else { return }
                    self.tunnelsManager.startDeactivation(of: tunnel)
                }
            } else {
                tunnelsManager.startDeactivation(of: tunnel)
            }
        case .deactivating:
            break
        }
    }

    @objc private func unlocatedChipTapped() {
        guard let firstName = lastScene?.unlocatedTunnelNames.first else { return }
        presentLocationPicker(title: firstName, clearOptionTitle: nil) { choice in
            EndpointLocationStore.applyEndpointChoice(choice, forTunnelNamed: firstName)
        }
    }

    @objc private func locationsDidChange() {
        refreshUI(animated: true)
    }

    @objc private func applicationDidBecomeActive() {
        mapView.restartAnimations()
        refreshUI(animated: false)
    }

    // MARK: - Pickers

    private func presentMyLocationPicker() {
        presentLocationPicker(title: tr("mapHomeMyLocationTitle"),
                              clearOptionTitle: tr("mapHomeAutomaticTimeZone"),
                              offersCurrentLocation: true,
                              initialLocation: EndpointLocationStore.userLocationOverride) { choice in
            EndpointLocationStore.applyUserLocationChoice(choice)
        }
    }

    private func presentEndpointLocationsList() {
        let locationsVC = EndpointLocationsViewController(tunnelsManager: tunnelsManager)
        presentInDarkNavigationController(locationsVC)
    }

    private func presentLocationPicker(title: String,
                                       clearOptionTitle: String?,
                                       offersCurrentLocation: Bool = false,
                                       initialLocation: EndpointLocation? = nil,
                                       onSelect: @escaping (LocationChoice) -> Void) {
        let pickerVC = LocationPickerViewController(clearOptionTitle: clearOptionTitle,
                                                    offersCurrentLocation: offersCurrentLocation,
                                                    initialLocation: initialLocation,
                                                    onSelect: onSelect)
        pickerVC.title = title
        presentInDarkNavigationController(pickerVC)
    }

    private func presentInDarkNavigationController(_ viewController: UIViewController) {
        let navController = UINavigationController(rootViewController: viewController)
        navController.modalPresentationStyle = .formSheet
        navController.overrideUserInterfaceStyle = .dark
        present(navController, animated: true)
    }
}

// MARK: - TunnelsManagerActivationDelegate

extension MapHomeViewController: TunnelsManagerActivationDelegate {
    func tunnelActivationAttemptFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationAttemptError) {
        ErrorPresenter.showErrorAlert(error: error, from: self)
    }

    func tunnelActivationAttemptSucceeded(tunnel: TunnelContainer) {
        // Nothing to do
    }

    func tunnelActivationFailed(tunnel: TunnelContainer, error: TunnelsManagerActivationError) {
        ErrorPresenter.showErrorAlert(error: error, from: self)
    }

    func tunnelActivationSucceeded(tunnel: TunnelContainer) {
        // Nothing to do
    }
}

private extension TunnelContainer {
    /// On-demand is armed and the tunnel is down because its rules say so:
    /// the yellow switch state in the tunnels list.
    var isOnDemandStandingBy: Bool {
        return status == .inactive && hasOnDemandRules && isActivateOnDemandEnabled
    }
}
