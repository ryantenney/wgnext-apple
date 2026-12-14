// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import UIKit

class TunnelEditKeyValueCell: KeyValueCell {

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        keyLabel.textAlignment = .right
        valueTextField.textAlignment = .left

        let widthRatioConstraint = NSLayoutConstraint(item: keyLabel, attribute: .width, relatedBy: .equal, toItem: self, attribute: .width, multiplier: 0.4, constant: 0)
        // In case the key doesn't fit into 0.4 * width,
        // set a CR priority > the 0.4-constraint's priority.
        widthRatioConstraint.priority = .defaultHigh + 1
        widthRatioConstraint.isActive = true

        // On wide layouts (iPhone Duo inner display, landscape, iPad) 40% of
        // the row puts the right-aligned key in the middle of the screen, far
        // from its value. Cap the key column; the key's compression
        // resistance outranks the cap, so a long or localized key still fits.
        let maxWidthConstraint = keyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 180)
        maxWidthConstraint.priority = .defaultHigh + 2
        maxWidthConstraint.isActive = true
        keyLabel.setContentCompressionResistancePriority(.defaultHigh + 3, for: .horizontal)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}

class TunnelEditEditableKeyValueCell: TunnelEditKeyValueCell {

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        copyableGesture = false
        valueTextField.textColor = .label
        valueTextField.isEnabled = true
        valueLabelScrollView.isScrollEnabled = false
        valueTextField.widthAnchor.constraint(equalTo: valueLabelScrollView.widthAnchor).isActive = true
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        copyableGesture = false
    }

}
