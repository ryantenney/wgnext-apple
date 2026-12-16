// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// Settings > Acknowledgements: the copyright and licence notices for WGnext and
/// everything it includes. The first entry is WGnext's own GPL notice.
class AcknowledgementsViewController: UITableViewController {

    private let entries = Acknowledgement.loadAll()

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("acknowledgementsViewTitle")
        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.register(ChevronCell.self)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return entries.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
        let entry = entries[indexPath.row]
        cell.message = entry.title
        cell.detailMessage = entry.subtitle
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let detail = AcknowledgementDetailViewController(entry: entries[indexPath.row])
        navigationController?.pushViewController(detail, animated: true)
    }
}

/// The full notice for one entry, selectable so it can be copied.
class AcknowledgementDetailViewController: UIViewController {

    private let entry: Acknowledgement

    init(entry: Acknowledgement) {
        self.entry = entry
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.dataDetectorTypes = .link
        textView.backgroundColor = .systemBackground
        textView.textColor = .label
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        textView.text = entry.text
        view = textView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = entry.title
        navigationItem.largeTitleDisplayMode = .never
    }
}
