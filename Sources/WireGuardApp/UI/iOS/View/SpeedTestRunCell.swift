// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// One direction's readout: a tinted arrow and caption over a large number
/// with its unit.
final class SpeedTestMetricTile: UIView {

    private let valueLabel = UILabel()
    private let unitLabel = UILabel()

    var isDimmed = false {
        didSet { alpha = isDimmed ? 0.45 : 1 }
    }

    init(title: String, symbolName: String, color: UIColor) {
        super.init(frame: .zero)

        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)

        let iconView = UIImageView(image: UIImage(systemName: symbolName))
        iconView.tintColor = color
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .large)
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = UIFont.preferredFont(forTextStyle: .subheadline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel

        let headerStack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        headerStack.axis = .horizontal
        headerStack.alignment = .center
        headerStack.spacing = 6

        valueLabel.font = SpeedTestMetricTile.roundedFont(ofSize: 34, weight: .bold)
        valueLabel.textColor = .label
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.5
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        unitLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
        unitLabel.adjustsFontForContentSizeCategory = true
        unitLabel.textColor = .secondaryLabel
        unitLabel.setContentHuggingPriority(.required, for: .horizontal)
        unitLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let valueStack = UIStackView(arrangedSubviews: [valueLabel, unitLabel])
        valueStack.axis = .horizontal
        valueStack.alignment = .firstBaseline
        valueStack.spacing = 4

        let stack = UIStackView(arrangedSubviews: [headerStack, valueStack])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 6

        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            layoutMarginsGuide.trailingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor),
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            layoutMarginsGuide.bottomAnchor.constraint(equalTo: stack.bottomAnchor)
        ])

        isAccessibilityElement = true
        accessibilityLabel = title
        setSpeed(nil)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func roundedFont(ofSize size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = font.fontDescriptor.withDesign(.rounded) else { return font }
        return UIFont(descriptor: descriptor, size: size)
    }

    func setSpeed(_ mbps: Double?) {
        if let mbps = mbps {
            let components = SpeedTestResult.speedComponents(mbps)
            valueLabel.text = components.value
            unitLabel.text = components.unit
            accessibilityValue = components.value + " " + components.unit
        } else {
            valueLabel.text = "—"
            unitLabel.text = nil
            accessibilityValue = nil
        }
    }
}

/// The speed test's main card: download and upload readouts, a live chart of
/// the run, progress and status, and the Start/Stop button. Its height never
/// changes, so it can be refreshed in place while a test runs.
class SpeedTestRunCell: UITableViewCell {

    struct State {
        var downloadMbps: Double?
        var uploadMbps: Double?
        /// Fade the tile of a direction that has no figure (yet).
        var dimsEmptyTiles = false
        var isRunning = false
        /// 0...1 across the whole run.
        var progress: Float = 0
        var statusText = ""
        var detailText = ""
        var downloadSamples = [SpeedTestChartView.Sample]()
        var uploadSamples = [SpeedTestChartView.Sample]()
    }

    var onStartStopTapped: (() -> Void)?

    private let downloadTile = SpeedTestMetricTile(
        title: tr("speedTestDownloadLabel"),
        symbolName: "arrow.down.circle.fill",
        color: SpeedTestPalette.download
    )

    private let uploadTile = SpeedTestMetricTile(
        title: tr("speedTestUploadLabel"),
        symbolName: "arrow.up.circle.fill",
        color: SpeedTestPalette.upload
    )

    private let chartView = SpeedTestChartView()

    private let progressView: UIProgressView = {
        let progressView = UIProgressView(progressViewStyle: .default)
        progressView.progress = 0
        return progressView
    }()

    private let statusLabel: UILabel = {
        let label = UILabel()
        label.font = UIFont.preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        return label
    }()

    private let detailLabel: UILabel = {
        let label = UILabel()
        label.font = UIFont.preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        return label
    }()

    private let startStopButton: UIButton = {
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.buttonSize = .large
        configuration.imagePadding = 8
        return UIButton(configuration: configuration)
    }()

    private var showsStopButton: Bool?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        let tilesStack = UIStackView(arrangedSubviews: [downloadTile, uploadTile])
        tilesStack.axis = .horizontal
        tilesStack.distribution = .fillEqually
        tilesStack.spacing = 12

        let mainStack = UIStackView(arrangedSubviews: [tilesStack, chartView, progressView, statusLabel, detailLabel, startStopButton])
        mainStack.axis = .vertical
        mainStack.spacing = 12
        mainStack.setCustomSpacing(2, after: statusLabel)
        mainStack.setCustomSpacing(16, after: detailLabel)

        contentView.addSubview(mainStack)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // Below required, so it yields to the table's own height constraint
        // while the cell is being measured.
        let chartHeight = chartView.heightAnchor.constraint(equalToConstant: 104)
        chartHeight.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            contentView.layoutMarginsGuide.trailingAnchor.constraint(equalTo: mainStack.trailingAnchor),
            mainStack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor, constant: 6),
            contentView.layoutMarginsGuide.bottomAnchor.constraint(equalTo: mainStack.bottomAnchor, constant: 6),
            chartHeight
        ])

        startStopButton.addTarget(self, action: #selector(startStopTapped), for: .touchUpInside)
        update(State())
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onStartStopTapped = nil
    }

    @objc private func startStopTapped() {
        onStartStopTapped?()
    }

    func update(_ state: State) {
        downloadTile.setSpeed(state.downloadMbps)
        uploadTile.setSpeed(state.uploadMbps)
        downloadTile.isDimmed = state.dimsEmptyTiles && state.downloadMbps == nil
        uploadTile.isDimmed = state.dimsEmptyTiles && state.uploadMbps == nil

        chartView.downloadSamples = state.downloadSamples
        chartView.uploadSamples = state.uploadSamples

        // Animate only forwards; a new run snaps back to the start.
        progressView.setProgress(state.progress, animated: state.isRunning && state.progress > progressView.progress)

        statusLabel.text = state.statusText
        // A blank keeps the line's height, and with it the cell's.
        detailLabel.text = state.detailText.isEmpty ? " " : state.detailText

        if showsStopButton != state.isRunning {
            showsStopButton = state.isRunning
            var configuration = startStopButton.configuration ?? UIButton.Configuration.filled()
            configuration.title = state.isRunning ? tr("speedTestStopButtonTitle") : tr("speedTestStartButtonTitle")
            configuration.image = UIImage(systemName: state.isRunning ? "stop.fill" : "play.fill")
            configuration.baseBackgroundColor = state.isRunning ? .systemRed : nil
            startStopButton.configuration = configuration
        }
    }
}
