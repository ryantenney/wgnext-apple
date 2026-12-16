// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// A title with an optional second line below it, both wrapping.
class SubtitleCell: UITableViewCell {
    var message: String {
        get { return textLabel?.text ?? "" }
        set(value) { textLabel?.text = value }
    }

    /// Hidden when empty.
    var detailMessage: String {
        get { return detailTextLabel?.text ?? "" }
        set(value) { detailTextLabel?.text = value.isEmpty ? nil : value }
    }

    var detailColor: UIColor {
        get { return detailTextLabel?.textColor ?? .secondaryLabel }
        set(value) { detailTextLabel?.textColor = value }
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .subtitle, reuseIdentifier: reuseIdentifier)
        textLabel?.numberOfLines = 0
        detailTextLabel?.numberOfLines = 0
        detailTextLabel?.textColor = .secondaryLabel
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        message = ""
        detailMessage = ""
        detailColor = .secondaryLabel
        accessoryType = .none
        selectionStyle = .default
    }
}
