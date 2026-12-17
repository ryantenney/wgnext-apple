// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// The two series colours shared by the speed test readout and its chart.
enum SpeedTestPalette {
    static let download = UIColor.systemTeal
    static let upload = UIColor.systemPurple
}

/// Live throughput chart for the speed test: one filled line per direction,
/// plotted against progress through the whole run, so a download-then-upload
/// test draws its two phases side by side. The host lays the speed readouts
/// over the top corners (see `plotTopInset`).
final class SpeedTestChartView: UIView {

    struct Sample {
        /// 0...1 across the whole run.
        var position: Double
        var mbps: Double
    }

    var downloadSamples = [Sample]() {
        didSet { setNeedsDisplay() }
    }

    var uploadSamples = [Sample]() {
        didSet { setNeedsDisplay() }
    }

    /// Space left above the plot's ceiling (the axis maximum) for whatever
    /// the host lays over the top of the chart.
    var plotTopInset: CGFloat = 0 {
        didSet { setNeedsDisplay() }
    }

    /// Grid lines at every quarter of the axis; the half-way one is labelled.
    private static let gridDivisions = 4

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = false
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The next 1, 2 or 5 × 10ⁿ above `value`, for a readable axis maximum.
    static func axisMaximum(for value: Double) -> Double {
        guard value > 0 else { return 1 }
        let magnitude = pow(10, floor(log10(value)))
        let fraction = value / magnitude
        let step: Double
        if fraction <= 1 {
            step = 1
        } else if fraction <= 2 {
            step = 2
        } else if fraction <= 5 {
            step = 5
        } else {
            step = 10
        }
        return step * magnitude
    }

    private static func axisLabel(for mbps: Double) -> String {
        if mbps >= 1000 {
            return String.localizedStringWithFormat("%g Gbps", mbps / 1000)
        }
        return String.localizedStringWithFormat("%g Mbps", mbps)
    }

    override func draw(_ rect: CGRect) {
        // Inset so the line's width and the leading dot stay inside the view.
        var plot = bounds.insetBy(dx: 4, dy: 4)
        plot.origin.y += plotTopInset
        plot.size.height -= plotTopInset
        guard plot.width > 0, plot.height > 0 else { return }

        let peak = (downloadSamples + uploadSamples).reduce(0.0) { max($0, $1.mbps) }
        // A little headroom keeps the peak off the ceiling.
        let maximum = SpeedTestChartView.axisMaximum(for: peak * 1.05)

        let grid = UIBezierPath()
        for index in 0...SpeedTestChartView.gridDivisions {
            let y = plot.minY + plot.height * CGFloat(index) / CGFloat(SpeedTestChartView.gridDivisions)
            grid.move(to: CGPoint(x: plot.minX, y: y))
            grid.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        grid.lineWidth = 0.5
        UIColor.separator.setStroke()
        grid.stroke()

        drawSeries(downloadSamples, color: SpeedTestPalette.download, in: plot, maximum: maximum)
        drawSeries(uploadSamples, color: SpeedTestPalette.upload, in: plot, maximum: maximum)

        if peak > 0 {
            // The top corners belong to the readouts, so the scale is given
            // on the half-way line instead of the ceiling.
            let font = UIFont.preferredFont(forTextStyle: .caption2)
            let label = SpeedTestChartView.axisLabel(for: maximum / 2) as NSString
            label.draw(at: CGPoint(x: plot.minX + 2, y: plot.midY - font.lineHeight - 1), withAttributes: [
                .font: font,
                .foregroundColor: UIColor.tertiaryLabel
            ])
        }
    }

    private func drawSeries(_ samples: [Sample], color: UIColor, in plot: CGRect, maximum: Double) {
        guard let first = samples.first, let last = samples.last else { return }

        let points = samples.map { sample -> CGPoint in
            let x = plot.minX + plot.width * CGFloat(min(max(sample.position, 0), 1))
            let y = plot.maxY - plot.height * CGFloat(min(max(sample.mbps / maximum, 0), 1))
            return CGPoint(x: x, y: y)
        }
        guard let firstPoint = points.first, let lastPoint = points.last else { return }

        let line = UIBezierPath()
        line.move(to: firstPoint)
        for point in points.dropFirst() {
            line.addLine(to: point)
        }

        if first.position < last.position {
            let area = UIBezierPath()
            area.append(line)
            area.addLine(to: CGPoint(x: lastPoint.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: firstPoint.x, y: plot.maxY))
            area.close()
            color.withAlphaComponent(0.18).setFill()
            area.fill()
        }

        line.lineWidth = 2
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        color.setStroke()
        line.stroke()

        let dot = UIBezierPath(arcCenter: lastPoint, radius: 3, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        color.setFill()
        dot.fill()
    }
}
