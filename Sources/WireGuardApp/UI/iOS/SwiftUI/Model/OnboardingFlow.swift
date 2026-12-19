// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// An optional part of first-run setup. The user picks topics on the
/// "choose topics" page and the flow gains one page per pick.
enum OnboardingTopic: String, CaseIterable, Codable {
    case appearance
    case notifications
    case failover
    case mapHome
    case privacy
}

/// One page of the onboarding flow.
enum OnboardingStep: Hashable {
    case welcome
    case chooseTopics
    case topic(OnboardingTopic)
    case addTunnel
}

/// What the flow offers, in one place: edit `standard` to add, drop or
/// reorder topics, or to change which ones start out selected.
struct OnboardingConfiguration: Equatable {
    /// Topics offered on the "choose topics" page, in page order.
    var topics: [OnboardingTopic]
    /// Topics selected before the user has made a choice.
    var defaultSelection: Set<OnboardingTopic>

    static let standard = OnboardingConfiguration(
        // Privacy comes before Map so a strict privacy choice is already in
        // effect on the Map page.
        topics: [.appearance, .privacy, .notifications, .failover, .mapHome],
        defaultSelection: [.appearance, .notifications])

    /// `selection` limited to the topics this configuration offers.
    func sanitized(_ selection: Set<OnboardingTopic>) -> Set<OnboardingTopic> {
        return selection.intersection(topics)
    }
}

/// What to do about onboarding once the tunnels manager has loaded.
enum OnboardingLaunchDecision: Equatable {
    /// Show the flow.
    case present
    /// Someone who already has tunnels is not a new user: record the flow as
    /// done without showing it.
    case markCompleted
    /// Don't show it and don't record anything.
    case skip
}

/// Navigation state of the onboarding flow: which pages exist for the current
/// topic selection and which one is showing. Pure value type, no UI.
struct OnboardingFlow: Equatable {
    let configuration: OnboardingConfiguration
    /// False when the user already has tunnels (replaying from Settings), in
    /// which case the flow doesn't end on the "add your first tunnel" page.
    let includesAddTunnel: Bool
    private(set) var selectedTopics: Set<OnboardingTopic>
    private(set) var current: OnboardingStep = .welcome

    init(configuration: OnboardingConfiguration = .standard,
         selectedTopics: Set<OnboardingTopic>? = nil,
         includesAddTunnel: Bool) {
        self.configuration = configuration
        self.includesAddTunnel = includesAddTunnel
        self.selectedTopics = configuration.sanitized(selectedTopics ?? configuration.defaultSelection)
    }

    /// The pages of the flow for the current selection, in order.
    var steps: [OnboardingStep] {
        var steps: [OnboardingStep] = [.welcome]
        if !configuration.topics.isEmpty {
            steps.append(.chooseTopics)
        }
        steps += configuration.topics.filter { selectedTopics.contains($0) }.map { .topic($0) }
        if includesAddTunnel {
            steps.append(.addTunnel)
        }
        return steps
    }

    var currentIndex: Int {
        return steps.firstIndex(of: current) ?? 0
    }

    var isFirstStep: Bool {
        return currentIndex == 0
    }

    var isLastStep: Bool {
        return currentIndex == steps.count - 1
    }

    /// Fraction of the flow reached so far, counting the page on screen:
    /// 1 on the last page.
    var progress: Double {
        return Double(currentIndex + 1) / Double(steps.count)
    }

    func isSelected(_ topic: OnboardingTopic) -> Bool {
        return selectedTopics.contains(topic)
    }

    /// Adds or removes a topic. Removing the topic whose page is showing
    /// moves back to the "choose topics" page.
    mutating func toggle(_ topic: OnboardingTopic) {
        guard configuration.topics.contains(topic) else { return }
        if selectedTopics.contains(topic) {
            selectedTopics.remove(topic)
            if current == .topic(topic) {
                current = .chooseTopics
            }
        } else {
            selectedTopics.insert(topic)
        }
    }

    /// Moves to the next page. Returns false on the last page, where the
    /// caller finishes the flow instead.
    @discardableResult
    mutating func advance() -> Bool {
        let steps = self.steps
        let index = currentIndex
        guard index + 1 < steps.count else { return false }
        current = steps[index + 1]
        return true
    }

    /// Moves to the previous page. Returns false on the first page.
    @discardableResult
    mutating func goBack() -> Bool {
        let index = currentIndex
        guard index > 0 else { return false }
        current = steps[index - 1]
        return true
    }

    /// Whether to show onboarding at launch.
    ///
    /// - Parameters:
    ///   - isCompleted: the flow was finished or skipped before.
    ///   - hasTunnels: at least one tunnel or group exists.
    ///   - hasPendingLaunchAction: the app was opened to do something specific
    ///     (a config file, a quick action, a notification). Onboarding waits
    ///     for a plain launch rather than getting in the way.
    static func launchDecision(isCompleted: Bool, hasTunnels: Bool, hasPendingLaunchAction: Bool) -> OnboardingLaunchDecision {
        if isCompleted { return .skip }
        if hasTunnels { return .markCompleted }
        if hasPendingLaunchAction { return .skip }
        return .present
    }
}
