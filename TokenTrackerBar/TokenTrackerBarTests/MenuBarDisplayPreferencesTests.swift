import XCTest

final class MenuBarDisplayPreferencesTests: XCTestCase {

    func testNoneCanOccupyEitherOrBothSlots() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayMetric.codex5h.rawValue,
            ]),
            [MenuBarDisplayPreferences.noneID, MenuBarDisplayMetric.codex5h.rawValue]
        )
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayPreferences.noneID,
            ]),
            [MenuBarDisplayPreferences.noneID, MenuBarDisplayPreferences.noneID]
        )
    }

    func testSingleNoneSlotIsPaddedWithARealDefault() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([MenuBarDisplayPreferences.noneID]),
            [MenuBarDisplayPreferences.noneID, MenuBarDisplayMetric.todayTokens.rawValue]
        )
    }

    func testAvailablePayloadAlwaysStartsWithLocalizedNoneEntry() {
        let payload = MenuBarDisplayPreferences.availableItemsPayload()

        XCTAssertEqual(payload.first?["id"], MenuBarDisplayPreferences.noneID)
        XCTAssertEqual(payload.first?["category"], "none")
        XCTAssertFalse(payload.first?["label"]?.isEmpty ?? true)
    }

    func testSurfacePolicyNeverHidesIconWithoutIsland() {
        XCTAssertTrue(
            MenuBarSurfacePolicy.isIconVisible(hideRequested: true, islandEnabled: false)
        )
        XCTAssertFalse(
            MenuBarSurfacePolicy.isIconVisible(hideRequested: true, islandEnabled: true)
        )
        XCTAssertTrue(
            MenuBarSurfacePolicy.isIconVisible(hideRequested: false, islandEnabled: true)
        )
    }

    func testHideIconPromptOnlyAppearsForAVisibleIconAfterIslandEnable() {
        XCTAssertTrue(
            MenuBarSurfacePolicy.shouldOfferHidePrompt(
                promptShown: false,
                hideRequested: false,
                islandEnabled: true
            )
        )
        XCTAssertFalse(
            MenuBarSurfacePolicy.shouldOfferHidePrompt(
                promptShown: true,
                hideRequested: false,
                islandEnabled: true
            )
        )
        XCTAssertFalse(
            MenuBarSurfacePolicy.shouldOfferHidePrompt(
                promptShown: false,
                hideRequested: true,
                islandEnabled: true
            )
        )
        XCTAssertFalse(
            MenuBarSurfacePolicy.shouldOfferHidePrompt(
                promptShown: false,
                hideRequested: false,
                islandEnabled: false
            )
        )
    }

    func testHiddenProviderExcludedEvenWhenSelected() {
        let ids = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [MenuBarDisplayMetric.claude5h.rawValue],
            hiddenProviders: ["claude"]
        )

        XCTAssertFalse(ids.contains(MenuBarDisplayMetric.claude5h.rawValue))
        XCTAssertFalse(ids.contains(MenuBarDisplayMetric.claude7d.rawValue))
    }

    func testHiddenProviderDoesNotAffectTokenCostMetrics() {
        let ids = MenuBarDisplayPreferences.availableItemIDs(
            hiddenProviders: Set(LimitsSettingsStore.allProviders)
        )

        XCTAssertEqual(ids, [
            MenuBarDisplayMetric.todayTokens.rawValue,
            MenuBarDisplayMetric.todayCost.rawValue,
            MenuBarDisplayMetric.last7dTokens.rawValue,
            MenuBarDisplayMetric.totalTokens.rawValue,
            MenuBarDisplayMetric.totalCost.rawValue,
        ])
    }

    func testHiddenProviderOnlyRemovesItsOwnMetrics() {
        let withoutHidden = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [
                MenuBarDisplayMetric.claude5h.rawValue,
                MenuBarDisplayMetric.codex5h.rawValue,
            ]
        )
        let withHidden = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [
                MenuBarDisplayMetric.claude5h.rawValue,
                MenuBarDisplayMetric.codex5h.rawValue,
            ],
            hiddenProviders: ["claude"]
        )

        XCTAssertTrue(withoutHidden.contains(MenuBarDisplayMetric.claude5h.rawValue))
        XCTAssertEqual(
            withHidden,
            withoutHidden.filter { MenuBarDisplayMetric(rawValue: $0)?.providerKey != "claude" }
        )
        XCTAssertTrue(withHidden.contains(MenuBarDisplayMetric.codex5h.rawValue))
    }

    func testDefaultKeepsSelectedMetricWhileLimitsUnknown() {
        let ids = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [MenuBarDisplayMetric.claude5h.rawValue]
        )

        XCTAssertTrue(ids.contains(MenuBarDisplayMetric.claude5h.rawValue))
    }

    func testCodexCreditMetricAppearsWhenCreditWindowExists() throws {
        let limits = try decodeResponse(overrides: [
            "codex": [
                "configured": true,
                "credit_window": [
                    "used_percent": 0.14,
                    "limit_credits": 37_500,
                    "used_credits": 51.03,
                    "remaining_credits": 37_448.97,
                    "reset_at": 1_785_542_400,
                ],
            ],
        ])

        let ids = MenuBarDisplayPreferences.availableItemIDs(for: limits)

        XCTAssertTrue(ids.contains(MenuBarDisplayMetric.codexCredits.rawValue))
        XCTAssertFalse(ids.contains(MenuBarDisplayMetric.codex5h.rawValue))
        XCTAssertFalse(ids.contains(MenuBarDisplayMetric.codex7d.rawValue))
    }

    func testDevinMetricsAppearOnlyForPresentWindows() throws {
        let limits = try decodeResponse(overrides: [
            "devin": [
                "configured": true,
                "primary_window": ["used_percent": 40, "reset_at": "2026-09-13T08:00:00Z", "limit_window_seconds": 86_400],
                "secondary_window": ["used_percent": 90, "reset_at": "2026-09-20T08:00:00Z", "limit_window_seconds": 604_800],
            ],
        ])

        let ids = MenuBarDisplayPreferences.availableItemIDs(for: limits)

        XCTAssertTrue(ids.contains(MenuBarDisplayMetric.devinDaily.rawValue))
        XCTAssertTrue(ids.contains(MenuBarDisplayMetric.devinWeekly.rawValue))
    }

    func testDevinDailyMetricHiddenWhenDailyWindowAbsent() throws {
        // A weekly-only plan reports primary_window: null — the menu-bar slot
        // for a missing window must not be selectable.
        let limits = try decodeResponse(overrides: [
            "devin": [
                "configured": true,
                "secondary_window": ["used_percent": 90, "reset_at": "2026-09-20T08:00:00Z"],
            ],
        ])

        let ids = MenuBarDisplayPreferences.availableItemIDs(for: limits)

        XCTAssertFalse(ids.contains(MenuBarDisplayMetric.devinDaily.rawValue))
        XCTAssertTrue(ids.contains(MenuBarDisplayMetric.devinWeekly.rawValue))
    }

    /// Every limit metric's providerKey must be a known LimitsSettingsStore
    /// provider id, or visibility filtering silently never matches it.
    func testProviderKeysMatchLimitsSettingsStoreProviders() {
        let known = Set(LimitsSettingsStore.allProviders)
        for metric in MenuBarDisplayMetric.allCases {
            guard let provider = metric.providerKey else { continue }
            XCTAssertTrue(
                known.contains(provider),
                "providerKey \(provider) for \(metric.rawValue) missing from LimitsSettingsStore.allProviders"
            )
        }
    }

    /// Tool-speed slots are offered only for tools that measured a positive rate
    /// today; a selected slot survives a load that has no data yet.
    func testToolSpeedMetricsRequireMeasuredSamples() {
        let none = MenuBarDisplayPreferences.availableItemIDs(for: nil)
        XCTAssertFalse(none.contains(MenuBarDisplayMetric.piDesktopTps.rawValue))
        XCTAssertFalse(none.contains(MenuBarDisplayMetric.dshTps.rawValue))

        let available = MenuBarDisplayPreferences.availableItemIDs(
            for: nil,
            toolSpeedSources: ["pi-desktop", "dsh"]
        )
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.piDesktopTps.rawValue))
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.dshTps.rawValue))
        XCTAssertFalse(available.contains(MenuBarDisplayMetric.claudeTps.rawValue))

        let kept = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [MenuBarDisplayMetric.claudeTps.rawValue],
            toolSpeedSources: []
        )
        XCTAssertTrue(kept.contains(MenuBarDisplayMetric.claudeTps.rawValue))

        XCTAssertEqual(
            MenuBarDisplayPreferences.summarySelection(for: [MenuBarDisplayMetric.dshTps.rawValue]),
            [.speed]
        )
        XCTAssertEqual(MenuBarDisplayMetric.piDesktopTps.speedSource, "pi-desktop")
        XCTAssertEqual(MenuBarDisplayMetric.dshTps.settingsCategory, "speed")
        XCTAssertNil(MenuBarDisplayMetric.dshTps.providerKey)
        XCTAssertEqual(ToolSpeedFormat.text(28.3), "28 t/s")
        XCTAssertEqual(ToolSpeedFormat.text(4.26), "4.3 t/s")
    }

    /// The Command Code GOAT plan reports a server-derived monthly credit pool;
    /// its menu-bar slot must be offered only while that window is present.
    func testCommandCodeMonthlyMetricAppearsOnlyWithMonthlyWindow() throws {
        let monthlyLimits = try decodeResponse(overrides: [
            "commandCode": [
                "configured": true,
                "plan_label": "GOAT",
                "primary_window": ["used_percent": 15, "reset_at": "2026-07-22T05:00:00Z"],
                "secondary_window": ["used_percent": 25, "reset_at": "2026-07-29T00:00:00Z"],
                "tertiary_window": [
                    "used_percent": 35,
                    "reset_at": "2026-08-22T00:00:00Z",
                    "used_credits": 24.5,
                    "limit_credits": 70,
                    "remaining_credits": 45.5,
                    "unit": "credits",
                ],
            ],
        ])
        let withMonthly = MenuBarDisplayPreferences.availableItemIDs(for: monthlyLimits)
        XCTAssertTrue(withMonthly.contains(MenuBarDisplayMetric.commandCodeMonthly.rawValue))
        XCTAssertTrue(withMonthly.contains(MenuBarDisplayMetric.commandCode5h.rawValue))
        XCTAssertEqual(monthlyLimits.utilizationPercent(for: .commandCodeMonthly), 35)

        let rollingOnly = try decodeResponse(overrides: [
            "commandCode": [
                "configured": true,
                "primary_window": ["used_percent": 15, "reset_at": "2026-07-22T05:00:00Z"],
                "secondary_window": ["used_percent": 25, "reset_at": "2026-07-29T00:00:00Z"],
            ],
        ])
        let withoutMonthly = MenuBarDisplayPreferences.availableItemIDs(for: rollingOnly)
        XCTAssertFalse(withoutMonthly.contains(MenuBarDisplayMetric.commandCodeMonthly.rawValue))
        XCTAssertNil(rollingOnly.utilizationPercent(for: .commandCodeMonthly))
    }

    func testDefaultMetricsNeedOnlyTodaySummary() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.summarySelection(for: MenuBarDisplayPreferences.defaultIDs),
            [.today]
        )
    }

    func testSummarySelectionCoalescesMetricsByEndpoint() {
        let selection = MenuBarDisplayPreferences.summarySelection(for: [
            MenuBarDisplayMetric.todayTokens.rawValue,
            MenuBarDisplayMetric.todayCost.rawValue,
            MenuBarDisplayMetric.last7dTokens.rawValue,
            MenuBarDisplayMetric.totalCost.rawValue,
        ])

        XCTAssertEqual(selection, [.today, .rolling, .total])
    }

    func testLimitOnlyMetricsNeedNoUsageSummary() {
        XCTAssertTrue(
            MenuBarDisplayPreferences.summarySelection(for: [
                MenuBarDisplayMetric.codex5h.rawValue,
                MenuBarDisplayMetric.codex7d.rawValue,
            ]).isEmpty
        )
    }

    func testNoneSlotsNeedNoUsageSummary() {
        XCTAssertTrue(
            MenuBarDisplayPreferences.summarySelection(for: [
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayPreferences.noneID,
            ]).isEmpty
        )
    }

    func testStatusItemMutationPlanSkipsUnchangedWrites() {
        let plan = MenuBarStatusItemMutationPlan.evaluate(
            currentTitleIsEmpty: true,
            currentAttributedTitleIsEmpty: true,
            currentImagePositionIsImageOnly: true,
            currentLength: 92.0,
            targetLength: 92.004
        )
        XCTAssertEqual(
            plan,
            MenuBarStatusItemMutationPlan(
                shouldClearTitle: false,
                shouldClearAttributedTitle: false,
                shouldSetImageOnly: false,
                shouldSetLength: false
            )
        )
    }

    func testStatusItemMutationPlanFlagsChangedFieldsAndSkipsLengthWhenFrozen() {
        let resized = MenuBarStatusItemMutationPlan.evaluate(
            currentTitleIsEmpty: false,
            currentAttributedTitleIsEmpty: false,
            currentImagePositionIsImageOnly: false,
            currentLength: 22.0,
            targetLength: 92.0
        )
        XCTAssertEqual(
            resized,
            MenuBarStatusItemMutationPlan(
                shouldClearTitle: true,
                shouldClearAttributedTitle: true,
                shouldSetImageOnly: true,
                shouldSetLength: true
            )
        )

        let frozen = MenuBarStatusItemMutationPlan.evaluate(
            currentTitleIsEmpty: true,
            currentAttributedTitleIsEmpty: true,
            currentImagePositionIsImageOnly: true,
            currentLength: 22.0,
            targetLength: nil
        )
        XCTAssertFalse(frozen.shouldSetLength)
    }


    private func decodeResponse(overrides: [String: Any] = [:]) throws -> UsageLimitsResponse {
        var payload: [String: Any] = [
            "fetched_at": "2026-07-01T00:00:00Z",
            "claude": ["configured": false],
            "codex": ["configured": false],
            "cursor": ["configured": false],
            "gemini": ["configured": false],
            "kiro": ["configured": false],
            "antigravity": ["configured": false],
        ]
        for (key, value) in overrides {
            payload[key] = value
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(UsageLimitsResponse.self, from: data)
    }
}
