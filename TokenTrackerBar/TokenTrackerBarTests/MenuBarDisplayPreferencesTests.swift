import XCTest

final class MenuBarDisplayPreferencesTests: XCTestCase {

    func testNoneCanOccupyAnySlot() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayMetric.codex5h.rawValue,
            ]),
            [
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayMetric.codex5h.rawValue,
                MenuBarDisplayMetric.todayTokens.rawValue,
            ]
        )
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayPreferences.noneID,
            ]),
            [
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayMetric.todayTokens.rawValue,
            ]
        )
    }

    func testSingleNoneSlotIsPaddedWithRealDefaultsUpToThreeSlots() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([MenuBarDisplayPreferences.noneID]),
            [
                MenuBarDisplayPreferences.noneID,
                MenuBarDisplayMetric.todayTokens.rawValue,
                MenuBarDisplayMetric.todayCost.rawValue,
            ]
        )
    }

    /// The third slot defaults to the auto TPS slot, so an existing Tokens +
    /// Cost selection grows one slot on the next read instead of losing either.
    func testDefaultMenuBarShowsTokensCostAndAutoSpeed() {
        XCTAssertEqual(MenuBarDisplayPreferences.maxVisibleItems, 3)
        XCTAssertEqual(MenuBarDisplayPreferences.defaultIDs, [
            MenuBarDisplayMetric.todayTokens.rawValue,
            MenuBarDisplayMetric.todayCost.rawValue,
            MenuBarDisplayMetric.activeTps.rawValue,
        ])
        XCTAssertEqual(
            MenuBarDisplayPreferences.normalize([
                MenuBarDisplayMetric.todayTokens.rawValue,
                MenuBarDisplayMetric.todayCost.rawValue,
            ]),
            MenuBarDisplayPreferences.defaultIDs
        )
        XCTAssertEqual(
            MenuBarDisplayPreferences.defaultIDs
                .compactMap(MenuBarDisplayMetric.init(rawValue:))
                .map(\.menuLabel),
            ["Tokens", "Cost", "TPS"]
        )
    }

    /// The auto TPS slot follows whichever tool ran most recently today and
    /// falls back to the busiest tool when the server omits `last_activity`.
    func testToolSpeedPicksMostRecentlyActiveTool() throws {
        let json = """
        {"sources":[
          {"source":"claude","output_tokens":4000,"duration_ms":40000,"requests":3,
           "tokens_per_second":100,"last_activity":"2026-12-27T01:00:00.000Z"},
          {"source":"pi-desktop","output_tokens":1000,"duration_ms":20000,"requests":2,
           "tokens_per_second":50,"last_activity":"2026-12-27T04:30:00.000Z"},
          {"source":"codex","output_tokens":5000,"duration_ms":10000,"requests":1,
           "tokens_per_second":500}
        ]}
        """
        let response = try JSONDecoder().decode(ToolSpeedsResponse.self, from: Data(json.utf8))
        let claude = response.sources[0]
        let piDesktop = response.sources[1]
        let codex = response.sources[2]
        XCTAssertNotNil(claude.lastActivityMs)
        XCTAssertNil(codex.lastActivityMs)
        XCTAssertGreaterThan(piDesktop.lastActivityMs ?? 0, claude.lastActivityMs ?? 0)
        XCTAssertEqual(ToolSpeed.mostRecent(in: response.sources)?.source, "pi-desktop")

        // Without timestamps the busiest tool (highest output tokens) wins.
        let undated = [claude, codex].map { speed in
            ToolSpeed(
                source: speed.source,
                outputTokens: speed.outputTokens,
                durationMs: speed.durationMs,
                requests: speed.requests,
                tokensPerSecond: speed.tokensPerSecond,
                lastActivity: nil
            )
        }
        XCTAssertEqual(ToolSpeed.mostRecent(in: undated)?.source, "codex")

        // A zero rate is "no timed sample today", never a 0 t/s winner.
        let zeroRate = ToolSpeed(
            source: "dsh",
            outputTokens: 0,
            durationMs: 0,
            requests: 0,
            tokensPerSecond: 0,
            lastActivity: "2026-12-27T05:00:00.000Z"
        )
        XCTAssertEqual(ToolSpeed.mostRecent(in: [claude, zeroRate])?.source, "claude")
        XCTAssertNil(ToolSpeed.mostRecent(in: [zeroRate]))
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
        XCTAssertFalse(none.contains(MenuBarDisplayMetric.activeTps.rawValue))

        let available = MenuBarDisplayPreferences.availableItemIDs(
            for: nil,
            toolSpeedSources: ["pi-desktop", "dsh"]
        )
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.piDesktopTps.rawValue))
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.dshTps.rawValue))
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.activeTps.rawValue))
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

        // The auto slot needs any measured sample, not a specific provider.
        XCTAssertFalse(none.contains(MenuBarDisplayMetric.activeTps.rawValue))
        XCTAssertTrue(available.contains(MenuBarDisplayMetric.activeTps.rawValue))
        XCTAssertNil(MenuBarDisplayMetric.activeTps.speedSource)
        XCTAssertTrue(MenuBarDisplayMetric.activeTps.isSpeedSlot)
        XCTAssertEqual(MenuBarDisplayMetric.activeTps.menuLabel, "TPS")
        XCTAssertEqual(MenuBarDisplayMetric.activeTps.settingsTitle, "Active Tool TPS")
        XCTAssertEqual(MenuBarDisplayMetric.activeTps.settingsCategory, "speed")
        XCTAssertEqual(
            MenuBarDisplayPreferences.summarySelection(for: [MenuBarDisplayMetric.activeTps.rawValue]),
            [.speed]
        )
        let keptAuto = MenuBarDisplayPreferences.availableItemIDs(
            keepingSelected: [MenuBarDisplayMetric.activeTps.rawValue],
            toolSpeedSources: []
        )
        XCTAssertTrue(keptAuto.contains(MenuBarDisplayMetric.activeTps.rawValue))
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

    func testDefaultMetricsNeedTodaySummaryAndToolSpeed() {
        XCTAssertEqual(
            MenuBarDisplayPreferences.summarySelection(for: MenuBarDisplayPreferences.defaultIDs),
            [.today, .speed]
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
