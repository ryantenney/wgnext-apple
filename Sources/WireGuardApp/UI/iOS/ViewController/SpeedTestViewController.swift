// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// The Speed Test tab: a card with the live chart, readouts and Start button,
/// the test's configuration, and the most recent results.
class SpeedTestViewController: UITableViewController {

    /// Injected by RootTabBarController; returns the name of the currently
    /// active VPN tunnel or failover group, if any.
    var activeTunnelNameProvider: (() -> String?)?

    private enum Section {
        case test
        case configuration
        case results
    }

    private enum Row {
        case run
        case server
        case direction
        case duration
        case streams
        case recentResult(SpeedTestResult)
        case history
    }

    private var sections = [(section: Section, rows: [Row])]()

    static let durationChoices = [5, 10, 15, 30, 60]
    static let streamChoices = [1, 2, 4, 8, 16]
    private static let recentResultCount = 3

    private static let selectedServerIdKey = "speedTestSelectedServerId"
    private static let directionKey = "speedTestDirection"
    private static let durationKey = "speedTestDuration"
    private static let streamsKey = "speedTestStreams"

    private var selectedServer: SpeedTestServer?
    private var direction: SpeedTestDirection = .bidirectional
    private var durationSeconds = 10
    private var parallelStreams = 4

    private let engine = SpeedTestEngine.shared
    private var lastProgress: SpeedTestProgress?
    private var lastResult: SpeedTestResult?
    private var statusText = ""
    private var downloadSamples = [SpeedTestChartView.Sample]()
    private var uploadSamples = [SpeedTestChartView.Sample]()
    private var resultCount = 0

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("speedTestViewTitle")
        statusText = tr("speedTestStatusIdle")

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(ChevronCell.self)
        tableView.register(SpeedTestServerCell.self)
        tableView.register(SpeedTestRunCell.self)

        loadPreferences()
        rebuildSections()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The selected server may have been edited or deleted elsewhere, and
        // results may have been deleted from the history screen.
        if let selectedServer = selectedServer {
            self.selectedServer = SpeedTestServerStore.server(withId: selectedServer.id)
        }
        if selectedServer == nil {
            selectedServer = SpeedTestServerStore.loadServers().first
        }
        rebuildSections()
        tableView.reloadData()
    }

    private func rebuildSections() {
        let results = SpeedTestResultsStore.loadResults()
        resultCount = results.count
        var resultRows: [Row] = results.prefix(SpeedTestViewController.recentResultCount).map { .recentResult($0) }
        resultRows.append(.history)
        sections = [
            (.test, [.run]),
            (.configuration, [.server, .direction, .duration, .streams]),
            (.results, resultRows)
        ]
    }

    private func loadPreferences() {
        let defaults = UserDefaults.standard
        if let idString = defaults.string(forKey: SpeedTestViewController.selectedServerIdKey),
           let id = UUID(uuidString: idString) {
            selectedServer = SpeedTestServerStore.server(withId: id)
        }
        if selectedServer == nil {
            selectedServer = SpeedTestServerStore.loadServers().first
        }
        if let directionString = defaults.string(forKey: SpeedTestViewController.directionKey),
           let savedDirection = SpeedTestDirection(rawValue: directionString) {
            direction = savedDirection
        }
        let savedDuration = defaults.integer(forKey: SpeedTestViewController.durationKey)
        if SpeedTestViewController.durationChoices.contains(savedDuration) {
            durationSeconds = savedDuration
        }
        let savedStreams = defaults.integer(forKey: SpeedTestViewController.streamsKey)
        if SpeedTestViewController.streamChoices.contains(savedStreams) {
            parallelStreams = savedStreams
        }
    }

    private func savePreferences() {
        let defaults = UserDefaults.standard
        defaults.set(selectedServer?.id.uuidString, forKey: SpeedTestViewController.selectedServerIdKey)
        defaults.set(direction.rawValue, forKey: SpeedTestViewController.directionKey)
        defaults.set(durationSeconds, forKey: SpeedTestViewController.durationKey)
        defaults.set(parallelStreams, forKey: SpeedTestViewController.streamsKey)
    }

    // MARK: - Running the test

    private func startStopTapped() {
        if engine.isRunning {
            // The engine's completion handler puts the screen back to idle.
            engine.cancel()
        } else {
            startTest()
        }
    }

    private func startTest() {
        guard !engine.isRunning else { return }
        guard let server = selectedServer else {
            let alert = UIAlertController(title: tr("speedTestAlertNoServerTitle"), message: tr("speedTestAlertNoServerMessage"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: tr("actionOK"), style: .default))
            present(alert, animated: true)
            return
        }

        lastProgress = nil
        lastResult = nil
        downloadSamples.removeAll()
        uploadSamples.removeAll()
        statusText = tr("speedTestStatusConnecting")
        UIApplication.shared.isIdleTimerDisabled = true

        engine.start(server: server,
                     direction: direction,
                     durationSeconds: durationSeconds,
                     parallelStreams: parallelStreams,
                     activeTunnelName: activeTunnelNameProvider?(),
                     onProgress: { [weak self] progress in
                         self?.testProgressed(progress)
                     },
                     completion: { [weak self] result in
                         self?.testFinished(result)
                     })

        // Reloading every section dims the configuration rows and refreshes
        // the tunnel footer; the run cell keeps its height throughout.
        tableView.reloadData()
    }

    private func testProgressed(_ progress: SpeedTestProgress) {
        lastProgress = progress

        let isUpload = progress.phase == .upload
        if let mbps = isUpload ? progress.uploadMbps : progress.downloadMbps {
            let sample = SpeedTestChartView.Sample(position: progress.overallFraction, mbps: mbps)
            if isUpload {
                uploadSamples.append(sample)
            } else {
                downloadSamples.append(sample)
            }
        }

        if progress.isWarmingUp {
            statusText = tr(isUpload ? "speedTestStatusWarmingUpUpload" : "speedTestStatusWarmingUpDownload")
        } else {
            let total = Int(progress.totalSeconds)
            let elapsed = min(Int(progress.elapsedSeconds), total)
            statusText = tr(format: isUpload ? "speedTestStatusUploading (%d) (%d)" : "speedTestStatusDownloading (%d) (%d)", elapsed, total)
        }
        updateRunCell()
    }

    private func testFinished(_ result: Result<SpeedTestResult, SpeedTestError>) {
        UIApplication.shared.isIdleTimerDisabled = false
        lastProgress = nil
        switch result {
        case .success(let testResult):
            lastResult = testResult
            statusText = tr("speedTestStatusDone")
        case .failure(let error):
            statusText = tr("speedTestStatusIdle")
            downloadSamples.removeAll()
            uploadSamples.removeAll()
            if !engine.lastRunWasCancelled {
                ErrorPresenter.showErrorAlert(error: error, from: self)
            }
        }
        rebuildSections()
        tableView.reloadData()
    }

    private func updateRunCell() {
        guard let cell = tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? SpeedTestRunCell else { return }
        cell.update(makeRunState())
    }

    private func makeRunState() -> SpeedTestRunCell.State {
        var state = SpeedTestRunCell.State()
        state.isRunning = engine.isRunning
        state.dimsEmptyReadouts = engine.isRunning || lastResult != nil
        state.statusText = statusText
        state.downloadSamples = downloadSamples
        state.uploadSamples = uploadSamples
        if let progress = lastProgress {
            state.downloadMbps = progress.downloadMbps
            state.uploadMbps = progress.uploadMbps
            state.progress = Float(progress.overallFraction)
        } else if let result = lastResult {
            state.downloadMbps = result.downloadMbps
            state.uploadMbps = result.uploadMbps
            state.progress = 1
            state.detailText = summaryText(for: result)
        }
        return state
    }

    private func summaryText(for result: SpeedTestResult) -> String {
        var parts = [String]()
        if let latencyMs = result.latencyMs {
            parts.append(tr(format: "speedTestSummaryLatency (%@)", SpeedTestResult.formatLatency(latencyMs)))
        }
        if let parallelStreams = result.parallelStreams {
            parts.append(tr(format: "speedTestSummaryStreams (%d)", parallelStreams))
        }
        if let downloadRetransmits = result.downloadRetransmits {
            parts.append(tr(format: "speedTestSummaryRetransmits (%d)", downloadRetransmits))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Table view data source

    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section].section {
        case .test:
            return nil
        case .configuration:
            return tr("speedTestSectionTitleConfiguration")
        case .results:
            return tr("speedTestSectionTitleResults")
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch sections[section].section {
        case .test:
            if let tunnelName = activeTunnelNameProvider?() {
                return tr(format: "speedTestTunnelFooterActive (%@)", tunnelName)
            }
            return tr("speedTestTunnelFooterInactive")
        case .configuration:
            return tr(format: "speedTestConfigurationFooter (%d)", SpeedTestEngine.warmupSeconds)
        case .results:
            return nil
        }
    }

    /// A settings-style row; the configuration rows fade while a test runs.
    private func chevronCell(for indexPath: IndexPath, title: String, value: String, isEnabled: Bool = true) -> ChevronCell {
        let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = title
        cell.detailMessage = value
        cell.textLabel?.isEnabled = isEnabled
        cell.detailTextLabel?.isEnabled = isEnabled
        cell.selectionStyle = isEnabled ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let canConfigure = !engine.isRunning
        switch sections[indexPath.section].rows[indexPath.row] {
        case .run:
            let cell: SpeedTestRunCell = tableView.dequeueReusableCell(for: indexPath)
            cell.onStartStopTapped = { [weak self] in
                self?.startStopTapped()
            }
            cell.update(makeRunState())
            return cell
        case .server:
            return chevronCell(for: indexPath, title: tr("speedTestFieldServer"), value: selectedServer?.name ?? tr("speedTestNoServerSelected"), isEnabled: canConfigure)
        case .direction:
            return chevronCell(for: indexPath, title: tr("speedTestFieldDirection"), value: direction.localizedName, isEnabled: canConfigure)
        case .duration:
            return chevronCell(for: indexPath, title: tr("speedTestFieldDuration"), value: tr(format: "speedTestDurationValue (%d)", durationSeconds), isEnabled: canConfigure)
        case .streams:
            return chevronCell(for: indexPath, title: tr("speedTestFieldStreams"), value: "\(parallelStreams)", isEnabled: canConfigure)
        case .recentResult(let result):
            let cell: SpeedTestServerCell = tableView.dequeueReusableCell(for: indexPath)
            cell.name = result.summaryLine
            cell.detail = result.detailLine(dateFormatter: dateFormatter)
            cell.accessoryType = .disclosureIndicator
            return cell
        case .history:
            return chevronCell(for: indexPath, title: tr("speedTestHistoryButtonTitle"), value: resultCount > 0 ? "\(resultCount)" : "")
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section].rows[indexPath.row] {
        case .run:
            break
        case .server:
            guard !engine.isRunning else { return }
            let serverListVC = SpeedTestServerListViewController(selectedServerId: selectedServer?.id)
            serverListVC.onSelectionChanged = { [weak self] server in
                guard let self = self else { return }
                self.selectedServer = server
                self.savePreferences()
                self.tableView.reloadData()
            }
            navigationController?.pushViewController(serverListVC, animated: true)
        case .direction:
            guard !engine.isRunning else { return }
            let options = SpeedTestDirection.allCases
            pushPicker(title: tr("speedTestFieldDirection"),
                       options: options.map { $0.localizedName },
                       selectedIndex: options.firstIndex(of: direction) ?? 0) { [weak self] index in
                self?.direction = options[index]
            }
        case .duration:
            guard !engine.isRunning else { return }
            let choices = SpeedTestViewController.durationChoices
            pushPicker(title: tr("speedTestFieldDuration"),
                       options: choices.map { tr(format: "speedTestDurationValue (%d)", $0) },
                       selectedIndex: choices.firstIndex(of: durationSeconds) ?? 1) { [weak self] index in
                self?.durationSeconds = choices[index]
            }
        case .streams:
            guard !engine.isRunning else { return }
            let choices = SpeedTestViewController.streamChoices
            pushPicker(title: tr("speedTestFieldStreams"),
                       options: choices.map { "\($0)" },
                       selectedIndex: choices.firstIndex(of: parallelStreams) ?? 2) { [weak self] index in
                self?.parallelStreams = choices[index]
            }
        case .recentResult(let result):
            navigationController?.pushViewController(SpeedTestResultDetailViewController(result: result), animated: true)
        case .history:
            navigationController?.pushViewController(SpeedTestResultsViewController(), animated: true)
        }
    }

    private func pushPicker(title: String, options: [String], selectedIndex: Int, onSelect: @escaping (Int) -> Void) {
        let picker = SpeedTestPickerViewController(title: title, options: options, selectedIndex: selectedIndex)
        picker.onSelect = { [weak self] index in
            guard let self = self else { return }
            onSelect(index)
            self.savePreferences()
            self.tableView.reloadData()
        }
        navigationController?.pushViewController(picker, animated: true)
    }
}
