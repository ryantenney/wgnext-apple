// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// Root view that reports the fold of a partially open iPhone Duo (an active
/// `division` reserved region) so a view controller can lay its content out on
/// either side of it.
///
/// UIKit tracks the reserved regions read in `updateConstraints()` and runs it
/// again when they change, so this is where the region is read. `division` is
/// in this view's coordinate space and already includes the region's margins;
/// it is nil when there is no active fold (closed, fully open, other devices,
/// or iOS before 27.1).
final class FoldTrackingView: UIView {

    /// Called during the constraint pass whenever the active division changes.
    var onDivisionChange: ((CGRect?) -> Void)?

    private(set) var division: CGRect?
    private var lastBoundsSize: CGSize = .zero

    override class var requiresConstraintBasedLayout: Bool { true }

    override func updateConstraints() {
        var newDivision: CGRect?
        if #available(iOS 27.1, *) {
            newDivision = reservedRegions(kind: .division).first?.frame
        }
        if newDivision != division {
            division = newDivision
            onDivisionChange?(newDivision)
        }
        super.updateConstraints()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The region's frame is in our coordinates, so re-read it after a resize.
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            setNeedsUpdateConstraints()
        }
    }
}
