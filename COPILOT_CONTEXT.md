# ArthOrb — Copilot Handoff & Canonical Context

> **Read this file first.** It is the single source of truth for the *current* state of
> `day-trader-skill-mobile` (ArthOrb), written 3-Dec-2026 after a major profit-enhancement
> program. The older `MOBILE_CONTEXT.md` and `ANGEL_ONE_API_RESEARCH.md` are **historical
> specifications** with ⚠️ superseded-fact banners; `PROFIT_ENHANCEMENT_ROADMAP.md` holds the
> research, design rationale, evidence and phased plan. When they disagree with this file,
> **this file wins**.
>
> Doc index: [README](README.md) · [AGENTS.md](AGENTS.md) (rules for AI copilots) · [this handoff](COPILOT_CONTEXT.md) ·
> [mobile spec history](MOBILE_CONTEXT.md) · [SmartAPI research history](ANGEL_ONE_API_RESEARCH.md) ·
> [profit roadmap & research](PROFIT_ENHANCEMENT_ROADMAP.md)

---

## 0. TL;DR — where the project stands

| Item | Value |
|---|---|
| App | ArthOrb — NSE cash intraday (MIS) + NFO index options copilot, Flutter/Material 3 dark |
| Stack | Flutter **3.47.5**, Dart **3.13.4**, Android SDK 36, package `com.arthorb.nse.trader` |
| Repo | `D:\Tools\Trading\indian\day-trader-skill-mobile` (git root), HEAD `d85a071` + a large **uncommitted** working tree |
| Working tree | **28 modified + 16 new files** (incl. this doc set) — review then commit; see §12 changelog |
| Verification | `flutter analyze` → **0 issues** · `flutter test` → **200/200** (10 suites) · `flutter build apk --release` → **exit 0, 52.8 MB** |
| Live orders | Hardenable but **blocked externally**: Angel One requires a registered **static IPv4** for order APIs since 1-Apr-2026 (see §9). Paper autopilot is unaffected. |
| Data | SmartAPI primary (real LTP + candles); Yahoo Finance automatic fallback. OI/PCR remain **synthetic and labelled** (real feed pending). |
| Trades | One position at a time (mutex), 15:15 IST hard square-off (15:05 proactive), daily loss/profit/trade caps, anti-tilt, lunch dead-zone, profit lock |

**Never touch:** `deltapilot/` (legacy Pine scripts, other project), hardcoded credentials, or the invariants in §4.

---

## 1. Repo map

```
day-trader-skill-mobile/
├── lib/
│   ├── main.dart                      # App entry (ArthOrbApp, Material 3 dark)
│   ├── models/
│   │   ├── active_trade.dart          # Trade state + P&L + MFE/MAE (mfeR/maeR)
│   │   ├── market.dart                # StockCandidate + ORB/VWAP/EMA9 + NEW regime fields
│   │   ├── option_candidate.dart      # NFO strike/Greeks/moneyness contracts
│   │   ├── trading_config.dart        # All engine settings + `enhancements`
│   │   ├── enhancement_config.dart    # NEW: 72 Phase-0..4 gate/execution/analytics settings
│   │   └── candle_bar.dart            # NEW: shared OHLCV bar type
│   ├── services/
│   │   ├── trade_slot_manager.dart    # BRAIN: mutex, gates, live order path, monitor, exits, state
│   │   ├── trading_engine.dart        # Scanner: SmartAPI real-data overlay + regime + eligibility
│   │   ├── angel_api_service.dart     # SmartAPI REST client (+14 new methods, auth circuit)
│   │   ├── smartapi_market_data.dart  # NEW: LTP batch + historical candles, rate-limited, cached
│   │   ├── smart_stream_service.dart  # SmartStream WS: LTP ticks, reconnect, order feed
│   │   ├── market_regime_service.dart # NEW: pure math — ATR/gap/OR/RVOL/VWAPσ/CPR/time windows
│   │   ├── trade_eligibility.dart     # NEW: 18-gate selectivity engine
│   │   ├── analytics_service.dart     # NEW: expectancy/PF/R/DD/MFE-MAE + forward-test gate
│   │   ├── order_reconciliation_service.dart # NEW: terminal-status polling, freeze slicing
│   │   ├── option_chain_service.dart  # NFO facts (lot 65, Tuesday expiry) + greeks/spread/OI helpers
│   │   ├── brokerage_calculator.dart  # 2026 charge model (NSE/NFO)
│   │   ├── scrip_master_service.dart  # Instrument tokens from Angel scrip master, 0.05 tick rounding
│   │   ├── alert_service.dart         # Soundboard (bounded tones), TTS voice copilot, notifications
│   │   ├── storage_service.dart       # Persistence (SharedPreferences + platform channel)
│   │   └── totp_service.dart          # RFC-6238 TOTP
│   ├── screens/
│   │   ├── dashboard_screen.dart      # 4-tab hub: Radar / Positions / Master Ledger / Privacy mode
│   │   └── settings_screen.dart       # Engine config, credentials, "PROFIT ENHANCEMENT GATES" card
│   ├── widgets/                       # Live cards, charts, OI heatmap, options radar, analytics sheet,
│   │   └── enhancement_settings_panel.dart  # NEW: 72/72 field editor (4 sections)
│   └── theme/app_theme.dart
├── test/                              # 10 suites / 200 tests (see §10)
├── android/                           # MainActivity.kt (MethodChannel + ToneGenerator), FGS, widget
├── assets/images/arthorb_logo.png
├── MOBILE_CONTEXT.md                  # historical spec manual (V13 banner added)
├── ANGEL_ONE_API_RESEARCH.md          # historical SmartAPI blueprint (V3 reality check added)
├── PROFIT_ENHANCEMENT_ROADMAP.md      # research + design + implementation status (§12)
├── COPILOT_CONTEXT.md                 # ← this file (canonical handoff)
├── AGENTS.md                          # rules/instructions auto-loaded by AI copilots
└── README.md                          # project overview / quick start
```

---

## 2. Authoritative market-structure facts (Dec-2026)

| Fact | Current value | Effective | Source |
|---|---|---|---|
| NIFTY lot | **65** (75 only through 30-Dec-2025 expiry) | Jan-2026 contracts | NSE FAOP70616 (3-Oct-2025) |
| BANKNIFTY lot | 30 | — | same |
| NSE index weekly expiry | **Tuesday** (holiday → previous trading day) | 1-Sep-2025 | NSE FAOP68747 / SEBI 26-May-2025 |
| BANKNIFTY weekly | **Discontinued** — monthly only, **last Tuesday** | 20-Nov-2024 | SEBI 1-Oct-2024 |
| Strike steps | NIFTY 50, BANKNIFTY 100 | — | NSE |
| Freeze qty/order | NIFTY **1,755**, BANKNIFTY **600** (dated; verify vs current NSE circular + scrip master `lotsize`) | 1-Dec-2026 revision | NSE / Zerodha bulletin |
| Options STT | **0.15%** of sell premium (exercise 0.15% intrinsic) | 1-Apr-2026 | Finance Act / broker rate cards |
| NSE options txn charge | **0.03553%** of premium | 1-Mar-2026 | NSE FA73061 |
| Equity intraday STT / txn | 0.025% sell / 0.00297% | — | NSE/Zerodha |
| Broker auto square-off | Equity MIS **15:10**, NSE F&O **15:20**; 15:15–15:20 entries rejected (CAS) | 3-Aug-2026 | Angel One CAS notice / risk policy |
| Order API static IP | Registered **static IPv4** required (place/modify/cancel/GTT) | 1-Apr-2026 | Angel One notice |
| Order throttle | **9 req/s** cumulative, 500/min, 1,000/hr; breach = HTTP **403** | — | SmartAPI RateLimit |
| Books/quotes/candles | books & positions **1/s**; LTP/quote **10/s** (quote ≤50 symbols); candles **2/s**, 40/min, 2,000/hr | — | SmartAPI docs |
| Historical candles | 1m ≤30 cal-days/call, 5m ≤100, 15m ≤200, 1D ≤2000; no 1-second data | — | SmartAPI Historical |
| Market WS | SmartStream v2: 3 connections, 1,000 token-mode subs/conn, modes LTP/QUOTE/SNAPQUOTE, ~30 s ping | — | SmartAPI WebSocket2 |
| Order WS | separate feed `wss://tns.angelone.in/smart-order-update`, 3 conns, ~10 s ping | — | SmartAPI docs |
| MARKET orders | auto-converted to broker MPP LIMIT; no API control | 1-Apr-2026 | SmartAPI forum |
| Order idempotency | **no client order id**; `ordertag` ≤20 chars; HTTP success ≠ fill | — | SmartAPI Orders |
| Session | JWT valid until **00:00 IST**; daily TOTP re-login | — | SmartAPI docs |

Risk context (why the app is selective): SEBI found **87.7% of individual F&O traders lost money in FY26** (₹91,685 cr net; options 92% of losses). The app's highest-value features are the gates that *prevent* bad trades; see `PROFIT_ENHANCEMENT_ROADMAP.md` for evidence and sources.

---

## 3. Engine architecture & data flow

```
TradingEngine.fetchCandidate(symbol, marketConfig, {simulateTrigger, rewardRisk, tradingConfig})
        │  SmartAPI 5m bars + 1D bars (cached) → ORB levels, VWAP, EMA9, volume, LTP
        │  MarketRegimeService.build(...) → gap%, ATR14, OR/ATR, breakout vol ratio,
        │                                    projected RVOL, VWAP σ, CPR, PDH/PDL, VIX, index alignment
        │  TradeEligibility.evaluate(GateInput, EnhancementConfig) → eligibilityScore + blockedGateReasons
        ▼
Dashboard radar / background signal poller (TradeSlotManager._pollBackgroundEntrySignals)
        ▼
TradeSlotManager.attemptAutoExecute / attemptOptionExecute
  guards: armed? · daily profit cap · anti-tilt · lunch dead-zone · trade cap · entry window
          · 14:00 last-entry · forward risk guard · forward-test gate (LIVE only)
          · 18-gate eligibility (only when real regime data exists, atr14d > 0)  · slippage/RVOL legacy filters
          · [_entryInFlight latch]  · option: 09:32 spike buffer, expiry 13:30 cutoff, premium, delta
  live path: limit-only entry → verify terminal COMPLETE → place broker SL-M → protective sync on every trail
        ▼
Active monitor (4 s async timer) + SmartStream tick callbacks
  auto-BE · profit lock · technical trail · partial scale-out · MFE/MAE
  target/SL/OCO → live exit requires confirmed flat → then cancel protective SL-M → book P&L
  15:05 proactive self square-off · 15:15 HARD invariant · theta 45m timeout · stale-feed alert
        ▼
Ledger (allTradeLedger/tradeHistory) → AnalyticsService.compute() → PERFORMANCE EDGE card
                                     → forward-test gate (≥100 paper trades, expectancy ≥0.15R, PF ≥1.3)
```

### Non-negotiable invariants (preserve in every change)

1. **No hardcoded credentials** — `apiKey/clientCode/passwordOrMpin/totpSecret` only via `TradingConfig` + `StorageService`.
2. **Concurrency mutex** — `canTakeNewTrade` + `_entryInFlight` + `maxConcurrentTrades` (default 1). Never create a trade without them.
3. **Circuits** — daily profit cap, anti-tilt cooldown, lunch dead-zone, profit retention, max trades/day, daily loss cap must stay enforced.
4. **15:15 IST hard square-off** — never allow intraday positions past `config.squareOffCutoff` (default 15:15; the 15:05 proactive sweep is *additional*, not a replacement). IST = `DateTime.now().toUtc().add(Duration(hours: 5, minutes: 30))`.
5. **Audio safety** — tones bounded (Kotlin clamps 1,000–3,500 ms; `stopTone()` on every path; UI has STOP ALARM). Never loop alarms.
6. **Tick/lot rules** — 0.05 tick rounding via `ScripMasterService.roundToTick`; option qty integer multiples of 65 (NIFTY) / 30 (BANKNIFTY).
7. **Workspace isolation** — only `day-trader-skill-mobile`; never modify `deltapilot/` or legacy Pine scripts.
8. **Exits bypass entry gates** — never let a gate/margin check/precheck block a stop, target, panic or square-off exit.
9. **Live-order safety** — limit-only by default; protective SL-M only after a **confirmed fill**; cancel protection only after a **confirmed flat exit**; verify-before-retry (no duplicate placement on ambiguous failures).
10. **Simulation path must stay synchronous in `updateLiveTick`** — never add an `await` before SL/target booking for sim trades (un-awaited regression tests depend on it). Guard every live-only broker call with `!trade.isSimulation`.

---

## 4. Configuration model

`TradingConfig` (persisted as `arthorb_trading_config` JSON) keeps the original engine settings
(credentials, auto-arm flags, maxDailyLoss, maxTradesPerDay, risk:reward, trailing, breakeven,
partial scale-out, slippage, minRvol, radar toggles, voice/haptic, profit retention/cap, anti-tilt,
lunch dead-zone, staggered exits, technical trailing, whale alerts, option spreads) **plus**:

```dart
final EnhancementConfig enhancements;   // lib/models/enhancement_config.dart (72 fields)
```

`EnhancementConfig` groups (all conservative by default; persisted via `TradingConfig.toJson`):

| Group | Examples (defaults) |
|---|---|
| **Selectivity** | SmartAPI data on · close-confirm on · volume ≥1.5× · projected RVOL ≥1.5 · index alignment on · OR/ATR band 0.15–0.60 · gap veto 1.0% (no long below −1.5%) · VWAP σ ≤2.0 · CPR 0.25/0.50 · time windows `09:30-11:00,13:45-14:45`, last entry `14:00`, force exit `14:30` · VIX ≤20 · event/F&O-ban CSVs · liquidity (₹10L, 0.05% spread, ₹60) · cost gate (≤0.40 of per-share risk, stop ≥0.40%, target ≥3× cost) |
| **Risk & discipline** | forward risk guard on · riskPerTradePct 0.5% · selfSquareOffTime `15:05` · advisoryProfitCap off · MFE/MAE on · expectancy gate on (≥0.15R, PF ≥1.3, DD ≤10%, ≥100 paper trades) · Kelly cap off (fraction 0.25) |
| **Execution** | limit-only on · limit offset 0.05% · protective stop on · reconciliation on · freeze slicing on (1,755 / 600) · margin precheck on · session watchdog on · tick staleness 5,000 ms · stream reconnect on |
| **Options pro** | IV gate on (IVP ≤70 long) · theta clock on (expiry cutoff `13:30`, long exit `14:30`) · min premium ₹50 · delta 0.35–0.65 · spread structure on (debit ≤45% of width, min width 50/100 pts) · OI walls on |

UI: **Settings → PROFIT ENHANCEMENT GATES** (4 expandable sections, every field editable; commits on change, persists on Save). Radar hero card shows the eligibility score (`A+ 9/10`) and blocking reasons.

---

## 5. New modules — quick API reference

**`EnhancementConfig`** — `copyWith`, `toJson`/`fromJson`, getters `entryWindowList`, `eventBlackoutDates`, `fnoBanSymbols`.

**`MarketRegimeService`** — pure math, no I/O: `computeAtr`, `gapPct`, `gapBucket`, `orWidthPct`, `orAtrRatio`, `vwapOf`, `sessionSigma`, `vwapSigma`, `breakoutVolumeRatio`, `projectedRvol`, `computeCpr`, `isWithinEntryWindows`, `isTimeAtOrAfter`, `istNow`, `build(...) → MarketRegime`.

**`SmartApiMarketDataService`** — `fetchLtpBatch({config, instruments ≤50})`, `fetchCandles({config, exchange, symbolToken, interval, from, to})` (2/s limiter, window splitting, TTL cache, transport fallback), `chunkTokens`, `splitCandleWindows`, `parseCandles`, `clearCache`, `resetTransportCache`, `isRateLimited`, `lastSuccessAt`. `CandleBar.time` is timezone-naive **IST wall clock**.

**`TradeEligibility`** — `evaluate(GateInput, EnhancementConfig) → GateResult{passed, score 0–10, blockers, warnings}`. 18 gates: close-confirm, breakout volume, RVOL, index alignment, OR-width/ATR, gap veto, VWAP σ, CPR regime, time windows + last entry, VIX, event blackout, F&O ban, liquidity, cost (per-share), option premium, option delta, option IV, expiry-day theta; blockers carry `"<Gate name>:"` prefixes. **`GateInput.roundTripCost` is per-share** (total charges ÷ quantity).

**`AnalyticsService`** — `rMultiple`, `compute(List<ActiveTrade>) → TradeStats` (expectancyR, profitFactor, winRate fraction + `winRatePct`, avgWinR/avgLossR, payoff, maxDrawdown ₹/R, recovery, costRatio, streaks, avgMfeR/avgMaeR/mfeCapturePct fraction, rMultiples, sharpe/sortino, `empty`, `isEmpty`, `toJson`), `passesForwardTestGate`, `cappedKellyFraction`, `closedOnly`, `summaryRow`.

**`OrderReconciliationService`** — `isTerminalStatus`, `awaitTerminalStatus({uniqueOrderId, timeout, pollInterval, fetchOrderDetails})`, `sliceQuantity`, `placeWithSlice({quantity, lotSize, freezeQty, placeOne})`.

**`SmartStreamService`** — `connect/subscribeTokens/subscribeQuoteMode/disconnect`, `isConnected`, `lastTickAt`, `isTickStale(ms)`, `backoffSeconds(attempt)`, `connectOrderFeed/onOrderUpdate/disconnectOrderFeed` (not auto-started), tick → `TradeSlotManager.updateLiveTick`.

---

## 6. Execution layer (`angel_api_service.dart`)

Existing methods unchanged; **added** (all defensive — return null/empty/failed result instead of throwing):
`authedGetJson`, `authedPostJson`, `getCandles`, `getQuoteBatch`, `placeEquityEntryOrder`, `placeOptionEntryOrder`, `placeProtectiveStopOrder` (STOPLOSS/SL-M), `modifyOrder`, `getTradeBook`, `getMarginRequired` (basket), `sessionHealthy`, `sliceByFreeze`, `limitPriceWithOffset` (**offsetPct is percent points**: 0.05 = 0.05%), `buildOrderTag` (≤20 chars, `AO-<SYM>-<base36>`).

Behavior rules baked into the app:
- **Limit-only by default**; legacy `ROBO`/`placeOptionOrder` used only when `useLimitOrdersOnly == false`.
- **Protective stop** placed only after `_entryFillConfirmed == true`; re-synced with `modifyOrder` on auto-BE / profit-lock / technical trail / manual BE; on sync failure the stale stop is cancelled + alert (app OCO takes over); cancelled **only after a confirmed flat exit**; failures keep the trade active and retried (12 s throttle) — P&L is never booked on an unconfirmed exit.
- **Auth circuit breaker** in `ensureSession`: failures 15→30→60→120→300→900 s backoff, credential-fingerprint reset, no network/TOTP while open, `authFailureStreak`/`resetAuthCircuit()` for tests.
- **Margin precheck** fail-open on unknown/transient (`getMarginRequired` null) and hard-block only when a numeric required margin exceeds RMS cash; exits skip it.
- **Freeze slicing** is lot-multiple safe; current 1-lot option sizing means it is effectively latent.
- Field names/payload shapes still needing live-credential verification are listed in `ANGEL_ONE_API_RESEARCH.md` §V3.

---

## 7. Data layer & caches (`trading_engine.dart`)

- `fetchLivePrice(symbol, {TradingConfig? config})` — broker LTP first (token via `ScripMasterService`), then Yahoo fallback; option symbols stay spot-anchored-delta-priced.
- `fetchCandidate(symbol, marketConfig, {simulateTrigger, rewardRisk, TradingConfig? tradingConfig})` — enrichment only when `tradingConfig != null && enhancements.useSmartapiMarketData`; requires fully-formed OR (≥3 completed 09:15/09:20/09:25 bars) and prior daily bars, else returns the byte-identical legacy Yahoo candidate with neutral fields. Dashboard passes `tradingConfig: TradeSlotManager.config`.
- Caches: intraday 5m bars 20 s · daily bars 5 min · NIFTY index quote 30 s · India VIX 60 s · L1 spread 20 s · LTP 8 s · in-flight `Future` dedupe per symbol/interval.
- Spread (%) for the liquidity gate comes from FULL quote `depth.buy[0].price`/`depth.sell[0].price` (0 when unavailable).
- Outside 09:15–15:30 IST / without credentials / in paper mode with no credentials → no broker calls, Yahoo path.

---

## 8. Options logic (`option_chain_service.dart`)

- `OptionIndex.lotSize` = **65 / 30**; `OptionChainService.niftyLotSize = 65`; `lotSizeFor`, `freezeQtyFor` (1,755 / 600).
- Expiry: `getNearestExpiryDate([refTime, index, holidays])` → NIFTY nearest **Tuesday** (rolls a week after 11:30 IST on expiry day), BANKNIFTY **last Tuesday of month** (rolls to next month after its 11:30); weekends/holidays roll **back** to previous trading day; helpers `lastWeekdayOfMonth`, `adjustToPreviousTradingDay`, `isExpiryDay`, `daysToExpiry`.
- Strike steps 50 / 100; ATM strike rounding; symbol format `NIFTY<DD><MMM><YY><STRIKE>CE/PE`.
- Struct helpers: `validateVerticalSpread(...)` (debit spread only: orientation, width ≥ min, debit ≤ % of width; ₹ per lot outputs), `thetaPerHour`, `ivGateBlocked`, `oiWallStrike` (null until real OI).
- OI provenance: `OptionChainStrike.ceOi/peOi` default **0 = unknown**, `oiIsSynthetic` default **true**; the OI heatmap/PCR remain modelled/synthetic and are labelled as such — no fabricated walls.
- Charges: options STT 0.15%, NSE txn 0.03553%, brokerage ₹20/order, GST 18%, stamp 0.003% buy, SEBI ₹10/cr; equity unchanged.

---

## 9. Live-trading reality: static IP (read before promising auto-execution)

Since **1-Apr-2026** Angel One accepts place/modify/cancel/GTT only from a registered **static IPv4**.
A phone on 4G/Wi-Fi cannot place legal API orders for a self-coded algo. Options:
(a) **signals-only**: app monitors/notifies, user routes manually in Angel One's app — zero infra, works today;
(b) **home broadband static IP** registered with Angel (max 1 change/week);
(c) **small VPS relay** with a static IP that owns order placement (app talks to the relay).
The app currently calls the hardened order path and will surface broker rejection/failure correctly; paper autopilot is fully functional. Do not claim live execution works from mobile data.

---

## 10. Verification gates (run before any handoff)

```powershell
cd D:\Tools\Trading\indian\day-trader-skill-mobile
flutter analyze                 # must be: No issues found!
flutter test                    # must be: 200/200 pass
flutter build apk --release     # must be: exit 0, APK under build\app\outputs\flutter-apk\
```

Current suites (200 tests): `advanced_discipline_test` (8) · `analytics_test` (22) · `brokerage_calculator_test` (5) · `execution_layer_test` (37, includes auth circuit) · `market_data_test` (15) · `market_regime_test` (41) · `option_chain_test` (26) · `smartapi_concurrency_test` (13) · `trade_eligibility_test` (32) · `widget_test` (1).
APK artifact: `build\app\outputs\flutter-apk\app-release.apk` (52.8 MB, debug-key signed — production signing is still a TODO).

---

## 11. Known residuals / not shipped

1. **Static-IP relay** — architecture decision, not app code (§9).
2. **Real OI/IV/PCR feed** — helpers + provenance flags exist; heatmap/PCR synthetic and labelled. Needs NSE-chain or verified SmartAPI quote field spike.
3. **NSE holiday master** — expiry resolution accepts a holiday `Set<String>`; callers currently pass only weekends. Data-maintenance task.
4. **Live-credential verification** — quote depth/bid-ask, margin-batch key casing, SL-M acceptance, order-status key, postback/order-WS availability, static-IP workflow. Isolated in the service layer; fail-soft.
5. **Partial-fill entries** — a partially-filled limit entry is cancelled and **not recorded**; validate in paper/live smoke test before trusting.
6. **Pending-exit dedupe is in-memory** — an app restart mid-exit can theoretically duplicate an exit; broker protective stop remains in force.
7. **Order-status feed not auto-started** — `connectOrderFeed` exists but is not wired at login; reconciliation currently polls status.
8. **Expiry resolver rolls at 11:30** while the configurable new-entry cutoff is 13:30 (both conservative; unify if desired).
9. **Wired-but-unused knobs**: `advisoryProfitCap`, `enableKellyCap`, `forceExitTime`, `optionLongExitTime`, `enableOiWallTargets`, `enableSessionWatchdog` (alerts only, doesn't gate).
10. **No manual-execute UI** — the app is autonomous/armed-only; `forceManual` parameter has no UI consumer (by design, not a bug).
11. **Production release signing** — `build.gradle.kts` still signs release with the debug key.

---

## 12. Changelog (reverse chronological)

- **2-Dec-2026** — fix: fresh NFO option trade no longer triggers the 45-minute theta-bleed timeout on the first tick (naive IST wall-clock comparison instead of mixing UTC/naive timestamps). Regression test added (`advanced_discipline_test` → 200 tests). Lead fixed the one resulting analyzer lint.
- **1-Dec-2026 (evening)** — **Profit Enhancement Program, all phases**: 9 new source files + 4 integration files + 5 new test suites; 37 → 199 tests; 0 analyzer issues; release APK green. Includes independent adversarial review fixes: B1 stale broker SL-M after trailing, B2 double-place on ambiguous limit failure, B3 cancel-protection-before-confirmed-exit, M1 unfilled entry recorded, M2 non-atomic mutex, M3 cost-gate units + silent gates, M4 unbounded TOTP retry, M5 settings loss, M6 overlapping square-off sweeps.
- **1-Dec-2026 (morning, parallel session)** — option guards: pre-trade max-loss, 09:32 opening buffer, expiry 13:30 cutoff, premium/delta gate, vol-scaled option SL/TP, technical trailing, 45-min theta timeout, direction-aware OCO, daily-loss alarm, UI overflow fixes.
- **30-Nov-2026** — analyzer sweep 209 → 0 (Flutter 3.47 deprecations `withOpacity`→`withValues`, `activeColor`→`activeThumbColor`, 27 lint/dead-code fixes), 37 tests green.
- **26-Nov-2026** — `MOBILE_CONTEXT.md` V3 / `ANGEL_ONE_API_RESEARCH.md` V2 written (now historical).
- **Early history** — initial commit `d85a071` "feat: Initial commit for ArthOrb".

---

## 13. Conventions & gotchas for the next copilot

- **Per-share cost units**: `GateInput.roundTripCost` is per-share; scan cost estimates are divided by intended quantity. Don't reintroduce total-₹ comparisons.
- **Simulation vs live**: `updateLiveTick` must not `await` before SL/target booking for `isSimulation` trades; guard live-only calls (protective stop, reconciliation, margin) behind `!trade.isSimulation`.
- **Never book P&L or delete a trade from `activeTrades` until the exit is confirmed flat** (live). Failures stay monitored, broker protection stays in force.
- **Dashboards poll every 3 s across 25 symbols** — always cache/dedupe broker calls (existing TTLs + in-flight futures); respect 2/s candles, 10/s quotes (≤50/request), 1/s books.
- **IST everywhere**: `DateTime.now().toUtc().add(Duration(hours:5,minutes:30))`, strings `HH:mm` / `yyyy-MM-dd`.
- **No new dependencies without need**; project uses `http`, `intl`, `crypto` only.
- **Zero-deprecation policy**: `withValues(alpha:)`, `activeThumbColor`; `flutter analyze` must stay at 0.
- **Do not commit** unless asked; the current tree is intentionally uncommitted for review.

---

## 14. Source references (primary)

- NSE FAOP70616 (lot sizes): https://nsearchives.nseindia.com/content/circulars/FAOP70616.pdf
- NSE FAOP68747 (Tuesday expiry): https://nsearchives.nseindia.com/content/circulars/FAOP68747.pdf
- SEBI index-derivatives framework (Oct-2024): https://www.sebi.gov.in/legal/circulars/oct-2024/measures-to-strengthen-equity-index-derivatives-framework-for-increased-investor-protection-and-market-stability_87208.html
- SEBI F&O trader loss study: https://www.sebi.gov.in/sebi_data/attachdocs/aug-2026/1787233601328.pdf
- NSE FA73061 (transaction charges): https://nsearchives.nseindia.com/content/circulars/FA73061.pdf
- Angel One static-IP notice: https://www.angelone.in/news/market-updates/what-s-changing-in-angel-one-s-smartapi-access-from-april-1-2026
- Angel One risk policy / square-off: https://www.angelone.in/riskpolicy
- SmartAPI docs (RateLimit, Historical, WebSocket2, WebSocketOrderStatus, Orders, Postback, MarginCalculator): https://smartapi.angelone.in/docs/
- Zerodha charges: https://zerodha.com/charges

_Full evidence, backtests and design rationale: `PROFIT_ENHANCEMENT_ROADMAP.md` §0–§12._
