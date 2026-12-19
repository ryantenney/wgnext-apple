// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class OnboardingFlowTests: XCTestCase {

    // MARK: - Steps

    func testDefaultSelectionProducesItsPagesInConfigurationOrder() {
        let flow = OnboardingFlow(includesAddTunnel: true)
        XCTAssertEqual(flow.steps, [.welcome, .chooseTopics, .topic(.appearance), .topic(.notifications), .addTunnel])
    }

    func testPageOrderFollowsConfigurationNotSelectionOrder() {
        var flow = OnboardingFlow(selectedTopics: [], includesAddTunnel: false)
        flow.toggle(.privacy)
        flow.toggle(.appearance)
        flow.toggle(.failover)
        XCTAssertEqual(flow.steps, [.welcome, .chooseTopics, .topic(.appearance), .topic(.privacy), .topic(.failover)])
    }

    func testNoTopicsSelectedGoesStraightToAddTunnel() {
        let flow = OnboardingFlow(selectedTopics: [], includesAddTunnel: true)
        XCTAssertEqual(flow.steps, [.welcome, .chooseTopics, .addTunnel])
    }

    func testAddTunnelPageOmittedWhenTunnelsExist() {
        let flow = OnboardingFlow(selectedTopics: [.mapHome], includesAddTunnel: false)
        XCTAssertEqual(flow.steps, [.welcome, .chooseTopics, .topic(.mapHome)])
    }

    func testConfigurationWithoutTopicsHasNoChooserPage() {
        let configuration = OnboardingConfiguration(topics: [], defaultSelection: [])
        let flow = OnboardingFlow(configuration: configuration, includesAddTunnel: true)
        XCTAssertEqual(flow.steps, [.welcome, .addTunnel])
    }

    func testSelectionIsLimitedToOfferedTopics() {
        let configuration = OnboardingConfiguration(topics: [.privacy, .appearance], defaultSelection: [.appearance, .failover])
        var flow = OnboardingFlow(configuration: configuration, includesAddTunnel: false)
        XCTAssertEqual(flow.selectedTopics, [.appearance])

        let restored = OnboardingFlow(configuration: configuration, selectedTopics: [.mapHome, .privacy], includesAddTunnel: false)
        XCTAssertEqual(restored.steps, [.welcome, .chooseTopics, .topic(.privacy)])

        flow.toggle(.mapHome)
        XCTAssertEqual(flow.selectedTopics, [.appearance])
    }

    // MARK: - Navigation

    func testAdvanceWalksEveryPageThenStops() {
        var flow = OnboardingFlow(selectedTopics: [.failover], includesAddTunnel: true)
        var visited = [flow.current]
        while flow.advance() {
            visited.append(flow.current)
        }
        XCTAssertEqual(visited, [.welcome, .chooseTopics, .topic(.failover), .addTunnel])
        XCTAssertTrue(flow.isLastStep)
        XCTAssertFalse(flow.advance())
        XCTAssertEqual(flow.current, .addTunnel)
    }

    func testGoBackStopsAtWelcome() {
        var flow = OnboardingFlow(includesAddTunnel: true)
        XCTAssertTrue(flow.isFirstStep)
        XCTAssertFalse(flow.goBack())
        flow.advance()
        flow.advance()
        XCTAssertEqual(flow.current, .topic(.appearance))
        XCTAssertTrue(flow.goBack())
        XCTAssertEqual(flow.current, .chooseTopics)
    }

    func testChangingSelectionOnChooserChangesWhatComesNext() {
        var flow = OnboardingFlow(includesAddTunnel: true)
        flow.advance()
        XCTAssertEqual(flow.current, .chooseTopics)
        flow.toggle(.appearance)
        flow.toggle(.notifications)
        flow.toggle(.mapHome)
        flow.advance()
        XCTAssertEqual(flow.current, .topic(.mapHome))
        flow.advance()
        XCTAssertEqual(flow.current, .addTunnel)
    }

    func testDeselectingTheVisibleTopicReturnsToChooser() {
        var flow = OnboardingFlow(selectedTopics: [.appearance, .privacy], includesAddTunnel: false)
        flow.advance()
        flow.advance()
        XCTAssertEqual(flow.current, .topic(.appearance))
        flow.toggle(.appearance)
        XCTAssertEqual(flow.current, .chooseTopics)
        XCTAssertEqual(flow.steps, [.welcome, .chooseTopics, .topic(.privacy)])
    }

    // MARK: - Progress

    func testProgressReachesOneOnTheLastPage() {
        var flow = OnboardingFlow(selectedTopics: [.appearance, .privacy], includesAddTunnel: false)
        XCTAssertEqual(flow.progress, 0.25, accuracy: 0.0001)
        var last = flow.progress
        while flow.advance() {
            XCTAssertGreaterThan(flow.progress, last)
            last = flow.progress
        }
        XCTAssertEqual(flow.progress, 1, accuracy: 0.0001)
    }

    func testLastStepWithOnlyWelcomeAndChooser() {
        var flow = OnboardingFlow(selectedTopics: [], includesAddTunnel: false)
        XCTAssertFalse(flow.isLastStep)
        flow.advance()
        XCTAssertTrue(flow.isLastStep)
    }

    // MARK: - Launch decision

    func testNewUserWithNoTunnelsSeesOnboarding() {
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: false, hasTunnels: false, hasPendingLaunchAction: false), .present)
    }

    func testCompletedNeverShowsAgain() {
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: true, hasTunnels: false, hasPendingLaunchAction: false), .skip)
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: true, hasTunnels: true, hasPendingLaunchAction: true), .skip)
    }

    func testExistingUserIsMarkedCompletedWithoutSeeingIt() {
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: false, hasTunnels: true, hasPendingLaunchAction: false), .markCompleted)
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: false, hasTunnels: true, hasPendingLaunchAction: true), .markCompleted)
    }

    func testLaunchForSpecificActionDefersOnboarding() {
        XCTAssertEqual(OnboardingFlow.launchDecision(isCompleted: false, hasTunnels: false, hasPendingLaunchAction: true), .skip)
    }
}
