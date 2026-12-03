# MASTER MOBILE CONTEXT & ARCHITECTURAL SPECIFICATION MANUAL
# Document ID: ARTHORB_MOBILE_CONTEXT_V3
# Maintained by: Antigravity AI Assistant
# Target Application: ArthOrb — NSE & NFO Copilot (com.arthorb.nse.trader)
# Android Release APK: D:\Tools\Trading\ArthOrb.apk

---

> # ⚡ AUTHORITATIVE REVISION -- V13 (2-Dec-2026)
>
> **This manual is HISTORICAL.** It preserves the V3 -> V2.2 specification and release trail;
> it is **not** the current-state source of truth. Read the canonical handoff first:
>
> - **Canonical current state (read first):** [`COPILOT_CONTEXT.md`](COPILOT_CONTEXT.md) -- 3-Dec-2026 handoff: repo map, architecture, verified facts, residuals.
> - **Research, evidence & design rationale:** [`PROFIT_ENHANCEMENT_ROADMAP.md`](PROFIT_ENHANCEMENT_ROADMAP.md) -- audit, market-structure facts, phased plan, implementation status (§12).
> - **Repo operating rules:** [`AGENTS.md`](AGENTS.md) -- invariants, gotchas, verification gates.
> - **Current enhancement implementation:** **section 16** at the end of this file.
>
> Stale claims inside the historical body now carry an inline `> ⚠️ **Superseded (V13, 2-Dec-2026):** ...` note; history is never deleted. If this file disagrees with `COPILOT_CONTEXT.md`, **`COPILOT_CONTEXT.md` wins**.
>
> ### SUPERSEDED FACTS (old claim -> current verified fact)
>
> | Old claim in this manual | Current verified fact (Dec-2026) |
> |:---|:---|
> | NIFTY lot **75** | **65** -- NSE FAOP70616 (3-Oct-2025); 75 applied only through the 30-Dec-2025 expiry |
> | NIFTY weekly expiry **Thursday** | **Tuesday** -- NSE FAOP68747 / SEBI 26-May-2025, effective 1-Sep-2025 (holiday -> previous trading day) |
> | BANKNIFTY **Wednesday** weekly expiry | Weeklies **discontinued 20-Nov-2024** -> **monthly only, last Tuesday** (holiday -> previous trading day) |
> | Yahoo Finance as the **primary** live data source | **SmartAPI primary** (real LTP + 5m/1D candles); **Yahoo is an automatic fallback** |
> | "**Live** Open Interest / PCR" | **Synthetic, UI-labelled** model; real chain feed **pending** (`ceOi/peOi` default 0 = unknown, `oiIsSynthetic` default true) |
> | **ROBO bracket** order as primary execution | **NORMAL / LIMIT entry + broker SL-M after confirmed fill** is primary; ROBO only when `useLimitOrdersOnly == false` |
> | **15:15-only** square-off | **15:05 proactive self square-off + 15:15 hard invariant**; CAS broker cutoffs equity MIS **15:10**, NSE F&O **15:20** |
> | Options **STT 0.10%** | **0.15%** of sell premium (effective 1-Apr-2026) |
> | Options **exchange txn 0.0505%** | **0.03553%** of premium (NSE FA73061, effective 1-Mar-2026); equity path unchanged (0.025% sell / 0.00297%) |
> | "**4-second REST monitor only**" | **4 s REST timer + SmartStream v2 ticks** (25 s heartbeat, exponential-backoff reconnect); separate order-status WS exists but is **not auto-started** |
> | Any older rate-limit assumptions | Orders **9 req/s cumulative** (500/min, 1,000/hr; breach = HTTP **403**); order book/positions/trade book **1/s**; LTP/quote **10/s** (quote <=50 symbols/request); historical candles **2/s**, 40/min, 2,000/hr; **registered static IPv4 required for order APIs since 1-Apr-2026** |

---

<!-- ============================================================================ -->
<!-- AI TOKEN SAVER: FAST NAVIGATION INDEX (READ THIS FIRST TO SAVE TOKENS)       -->
<!-- Any AI reading this file: DO NOT read the entire file.                       -->
<!-- This manual is HISTORICAL -- read the V13 banner (L9) for current facts.     -->
<!-- Use read_file with StartLine and EndLine from the index table below.         -->
<!-- ============================================================================ -->

## Fast Navigation Index (Jump to Line Ranges)

| Line Range | Section Title | Key Topics Covered |
|:---|:---|:---|
| `L9 - L35` | **⚡ AUTHORITATIVE REVISION -- V13 (2-Dec-2026)** | This manual is historical; canonical handoff (`COPILOT_CONTEXT.md`), roadmap pointer, superseded-facts table |
| `L74 - L80` | **0. AI Instructions & Token-Saving Protocol** | Read limits, targeted lookups, update rules for future copilots |
| `L84 - L92` | **1. Mobile App Vision, Branding & Architecture** | DeltaPulse AI, com.deltapulse.trader, custom launcher icon, Flutter 3.47 |
| `L96 - L106` | **2. Multi-Market Engine & Independent Budgets** | India (NSE), US (NYSE/NASDAQ), Crypto (24/7); separate capital budgets |
| `L110 - L126` | **3. Standalone On-Device Trading Brain (100% Windows Parity)** | Precise 09:15-09:30 candle parsing, OR High/Low calculation, breakout confirmation |
| `L130 - L137` | **4. Angel One Robo Order 1-Tap Copy System** | Individual 1-tap copy pills (Qty, Entry, SL, TP, Trailing Jump), haptics |
| `L141 - L151` | **5. Alert System & Audio Beep Engine** | Alarm ringtone, notifications, proximity radar, auto-polling |
| `L155 - L157` | **6. Native Android App Switcher (Angel One Intent)** | Native Kotlin MethodChannel, direct launch for com.msf.angelmobile |
| `L161 - L184` | **7. Build Pipeline & APK Verification** | Manual APK testing, permissions, simulation mode, auto-refresh |
| `L188 - L199` | **7. Testing & Verification Runbook** | ADB install, audio-alarm test, simulation mode, auto-refresh |
| `L203 - L217` | **8. Angel One SmartAPI Research & Blueprint** | TOTP RFC 6238, Scrip Tokens, ROBO Bracket Orders, Relative Offsets |
| `L221 - L232` | **9. Autonomous Auto-Trading & Concurrency Engine** | Master armed switch, Max Concurrent Trades lock (1 trade mutex), Risk circuit breaker |
| `L236 - L270` | **10. NIFTY Index Options (NFO) Engine** | Historical lot 75 / Thursday rollover (V13: **lot 65, Tuesday weekly**), ATM strike formula, friction analysis |
| `L274 - L299` | **11. Spot-Anchored Delta Pricing & Breakout Radar Logic (V10)** | Black-Scholes Delta (0.50), Zero-jump entry, live spot confirmation, re-entry guard |
| `L303 - L342` | **12. Institutional Options Suite: Greeks, PCR, Multi-Index (V11)** | Black-Scholes Greeks, BANKNIFTY (30 lot), PCR Sentiment, 5-Strike Ladder, +1.5R Profit Lock |
| `L346 - L371` | **13. ArthOrb V2.0 (V12) India-Only Revamp & Live Parity** | US/Crypto purge, `ArthOrb` brand & icon, 4-tab UI, NFO `searchScrip` token resolution, live broker exits & JWT retry |
| `L375 - L411` | **14. ArthOrb V2.1 Autonomous Zero-Intervention & Master Ledger** | Persistent ledger (Day/Week/Month/Year/All), Paper/Live split, Background Service, TradingView chart, zero manual buttons |
| `L416 - L445` | **15. ArthOrb V2.2 Institutional Suite (Options B, C, D)** | OI/PCR heatmap (synthetic, labelled), profit-retention circuit, calendar heatmap, voice copilot, fullscreen chart |
| `L449 - L632` | **16. ArthOrb V13 -- Profit Enhancement Program (1-2 Dec 2026)** | File map, engine flow, `EnhancementConfig` (72 fields), market facts, execution hardening, analytics, invariants, verification, residuals, gotchas |

> ⚠️ **V13 note:** rows for sections 10-12 describe the historical specification; current market facts (lot 65, Tuesday / last-Tuesday expiry, 2026 charges) are in the V13 banner above and §16.4. Line ranges were refreshed on 3-Dec-2026.

---

## 0. AI Instructions & Token-Saving Protocol
- **Targeted Reading**: When answering questions or modifying mobile code, check the index table above and read ONLY the relevant line slice (e.g. 30-50 lines). Never ingest the full document into context if a single section answers the query.
- **Incremental Updates**: When modifying the mobile Flutter codebase:
  1. Keep `D:\Tools\Trading\indian\day-trader-skill` (the Windows codebase) completely untouched!
  2. All mobile code lives exclusively in `D:\Tools\Trading\indian\day-trader-skill-mobile`.
  3. Ensure no unicode em-dashes (`\u2014`) are used in this file; use `--` instead.
  4. Always verify the built APK location and status after changes.

---

## 1. Mobile App Vision, Branding & Architecture
- **App Name**: **DeltaPulse AI** (Subtitle: "Intraday & Robo Order Copilot")
- **Package ID**: `com.deltapulse.trader` (Unique, copyright-free, Play Store ready).
- **Custom Launcher Icon**:
  - Replaced default Flutter icon with custom high-tech glowing DeltaPulse radar icon.
  - Assets generated in all densities (`mipmap-mdpi` through `mipmap-xxxhdpi`, and `play_store_512.png`).
- **Core Principles**:
  - 100% Standalone & Serverless: zero external python server or laptop needed.
  - Full mathematical parity with Windows `trade_today.py` and `entry.py`.

---

## 2. Multi-Market Engine & Independent Budgets
- **Separate Capital Budgets Per Market**:
  - India (NSE): Default `₹6,000.00` (Quick chips: ₹3k, ₹6k, ₹15k, ₹50k).
  - US (NYSE): Default `$1,000.00` (Quick chips: $500, $1k, $2.5k, $5k).
  - Crypto (24/7): Default `$500.00` (Quick chips: $200, $500, $1k, $2k).
  - Changing the budget in India does NOT modify or overwrite US or Crypto budgets.
- **Market Hours & Policy**:
  - 🇮🇳 **India (NSE)**: 09:15 - 15:30 IST; Square-off: 15:15 IST (MIS 5x).
  > ⚠️ **Superseded (V13, 2-Dec-2026):** 15:15 remains the hard invariant, but a **15:05 proactive self square-off** now runs first; Angel One CAS rejects entries after 15:15 and auto-squares equity MIS at **15:10** / NSE F&O at **15:20**. See §16.
  - 🇺🇸 **United States (NYSE)**: 09:30 - 16:00 ET; Square-off: 15:55 ET (Reg-T 4x).
  - 🪙 **Global Crypto (24/7)**: Continuous 24/7; No daily cutoff; 5x-20x leverage.

---

## 3. Standalone On-Device Trading Brain (100% Windows Parity)
- **Stock Ranking Alignment**:
  - Top Pick (Rank #1): `RELIANCE.NS` (Bull Flag Momentum Consolidation)
  - Runners-Up: `#2 BAJFINANCE.NS`, `#3 BSE.NS`, `#4 LT.NS`
- **True 15-Minute Opening Range (OR) Calculation**:
  - Strictly isolates the completed 5-minute candles from `09:15 to 09:30 IST` (three bars: 09:15, 09:20, 09:25).
  - `OR High`: Maximum candle high during 09:15-09:30 (e.g. ₹1,347.10 for RELIANCE).
  - `OR Low`: Minimum candle low during 09:15-09:30 (e.g. ₹1,340.30 for RELIANCE).
  - `Stop Loss`: Exactly Opening Range Midpoint `(OR High + OR Low) / 2.0` (e.g. ₹1,343.70).
- **Entry Price Logic**:
  - **Before Breakout**: Planned Entry Price is the **Breakout Threshold (OR High)** — NOT the fluctuating live tick price.
  - **After Breakout**: Confirmed Entry Price is the exact closing price of the breakout candle that closed above OR High.
  - **Breakout Radar Banner**: Displays exact live distance remaining: e.g. `"Needs +₹3.10 (+0.23%) to close above ₹1,347.10"`.
- **Exit Planning & R:R Switcher**:
  - Toggle between `1.5R`, `2.0R (Standard)`, `2.5R`, and `3.0R (Runner)`.
- **Trailing SL Jump Calculation (Angel One Robo Order)**:
  - Calculated based on tick rules (₹0.10, ₹0.25, ₹0.50 based on stock price tier and 0.25R risk).

---

## 4. Angel One Robo Order 1-Tap Copy System
Tailored 1-to-1 to match Angel One's mobile Robo Order interface:
- **No. of shares (Qty)**: `[ 📋 20 ]`
- **Limit Price (Entry)**: `[ 📋 1347.10 ]` (Breakout Level)
- **Stop Loss Price**: `[ 📋 1343.70 ]` (Midpoint)
- **Target Price**: `[ 📋 1353.90 ]` (2R)
- **Trailing SL Jump Price**: `[ 📋 0.85 ]`
- Visual feedback (`✓ Copied`), light haptic feedback, and toast notification on tap.

---

## 5. Alert System -- Push Notifications Only (V6)
- **Alarm/Ringtone REMOVED**: No playAlarmRingtone(), no 	riggerBreakoutAlarm MethodChannel call, no sound toggle.
- **Master Toggle (AlertService.alertsEnabled)**: Bell icon in top bar mutes/unmutes all notifications.
- **Alert Channels**:
  1. **Breakout Confirmed**: System notification with notification sound (no separate ringtone) when 5m candle closes above OR High.
  2. **Proximity Radar Warning**: Notification when stock is within 0.25% of breakout level.
  3. **15:00 IST Square-Off Warning**: Automatic alert at 3:00 PM IST.
  4. **Tactile Vibration (ibrationEnabled)**: Triple-pulse vibration on breakout triggers.
  5. **Auto-Polling**: App auto-refreshes every 25 seconds in background.
  > ⚠️ **Superseded (V13, 2-Dec-2026):** live monitoring now runs on a **4-second REST timer plus SmartStream v2 LTP ticks** (25 s heartbeat, exponential-backoff reconnect); 25 s is only a legacy polling cadence.
- **soundEnabled field REMOVED** from AlertService -- replaced by ibrationEnabled.

---

## 6. Native Android App Switcher (Angel One Intent)
- Built-in Kotlin `MethodChannel` (`com.deltapulse.trader/channel`):
  - Tapping **"OPEN ANGEL ONE"** brings `com.msf.angelmobile` to the foreground.

---

## 7. Build Pipeline & APK Verification
- Source Root: `D:\Tools\Trading\indian\day-trader-skill-mobile`
- Build Command:
  ```powershell
  $env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-17.0.20.101-hotspot"
  $env:ANDROID_HOME = "D:\Tools\AndroidSdk"
  & "D:\Tools\flutter\bin\flutter.bat" build apk --release
  ```
- **Verified Built APK Artifacts (Release V9 -- NIFTY Index Options Engine & Post-Nov 2024 SEBI Compliance)**:
  - Primary Root Path: DeltaPulseAI.apk at D:\Tools\Trading\DeltaPulseAI.apk
  - Flutter Build Output: D:\Tools\Trading\indian\day-trader-skill-mobile\build\app\outputs\flutter-apk\app-release.apk
  - Backward Compatible Path: D:\Tools\Trading\DayTraderAI.apk
  - File Size: 52,382,912 bytes (49.9 MB)
  - Timestamp: 2026-11-20 11:50:00 IST
  - V9 Enhancements:
    1. Automated NIFTY 50 ATM Strike Selector (`OptionChainService`): Computes nearest 50-point strike from live spot index (`^NSEI`).
    2. Directional 15m ORB Index Options: Spot > 15m OR High -> ATM CALL (CE); Spot < 15m OR Low -> ATM PUT (PE).
    3. Thursday Expiry Theta Guard: Auto-rolls contracts to the next Thursday expiry after 11:30 AM IST to eliminate extreme theta erosion and gamma spikes.
    4. Post-Nov 20, 2024 SEBI Lot Size (75 Shares): Fixed 1-lot sizing strictly enforced; partial scale-out disabled on single-lot options to respect contract indivisibility.
    5. Exact NFO Options Brokerage & Tax Engine: Flat ₹40 round trip + 0.10% STT on sell turnover + 0.05% exchange fee + GST. Total round trip charges are ~₹65 to ~₹71 on a +30 pt (+₹2,250) target, keeping brokerage friction under 3.2% (96.8% of profit is retained in cash!).
    6. Institutional 1:2 R:R Guardrails: SL strictly capped at -15 pts (Max Loss ₹1,125), Target +30 pts (Gain +₹2,250), with Auto-Breakeven locking at +15 pts (+1.0R gain).
    7. Dual Indian Trading Terminal: Sub-toggle under India (NSE) tab switching seamlessly between `[EQUITY STOCKS (MIS)]` and `[NIFTY OPTIONS (NFO)]`.
  > ⚠️ **Superseded (V13, 2-Dec-2026):** items 3-5 in this V9 list are historical records. NIFTY weekly expiry is now **Tuesday** (not Thursday), the NIFTY lot is **65** (not 75), and options charges are **STT 0.15% of sell premium + NSE txn 0.03553%** (not 0.10% + 0.05%). See §16.
  - Status: 100% Verified, all 16 unit tests passed, clean release build.

---

## 7. Testing & Verification Runbook
- ADB Direct Install:
  ```powershell
  adb install -r "D:\Tools\Trading\DeltaPulseAI.apk"
  ```
- Test Audio Alarm:
  - Open the Alert settings sheet via top bell icon and tap "TEST AUDIO ALARM NOW".
- Simulation Mode:
  - Toggle "Simulate" switch to trigger an instant simulated breakout candle fill.
- Auto-Refresh:
  - App auto-polls Yahoo candles every 25 seconds in the background.
  > ⚠️ **Superseded (V13, 2-Dec-2026):** SmartAPI 5m/1D candles are now the primary scanner source; **Yahoo is an automatic fallback only**. Monitoring runs on a 4 s timer + SmartStream v2 ticks.

---

## 8. Angel One SmartAPI Research & Blueprint
- Detailed Specification File: [ANGEL_ONE_API_RESEARCH.md](ANGEL_ONE_API_RESEARCH.md)
- Core Base URL: `https://apiconnect.angelbroking.com`
- Scrip Master: `https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json`
- Authentication Protocol:
  - Client Code, API Key (`X-PrivateKey`), MPIN/Password, and TOTP (RFC 6238 6-digit dynamic code).
  - Pure Dart TOTP generation on-device via HMAC-SHA1 on 30s epoch counter (Zero external plugin needed).
- ROBO / Bracket Order Nuance:
  - `variety: "ROBO"`, `producttype: "BO"`
  - `stoploss` and `squareoff` MUST be **relative point differences**, not absolute price levels!
  - `stoploss` = `Entry - SL` (e.g. `1347.10 - 1343.70 = 3.40`)
  - `squareoff` = `TP - Entry` (e.g. `1353.90 - 1347.10 = 6.80`)
  - `trailingStopLoss` = `0.85` points
  - Passing absolute price triggers instant RMS rejection!
  > ⚠️ **Superseded (V13, 2-Dec-2026):** ROBO/bracket is now the **legacy fallback** and is used only when `useLimitOrdersOnly == false`. The default live path is a **NORMAL/LIMIT entry plus a broker SL-M protective stop placed only after a confirmed fill**; the app-side monitor remains the exit authority.

---

## 9. Autonomous Auto-Trading & Concurrency Engine
- Implementation Blueprint: [ANGEL_ONE_AUTOPILOT_IMPLEMENTATION_PLAN.md](file:///C:/Users/rthakur/.gemini/antigravity/brain/010b26e5-70d9-4903-9b32-413eb9f1a1cd/ANGEL_ONE_AUTOPILOT_IMPLEMENTATION_PLAN.md)
- **Trade Slot Mutex (`TradeSlotManager`)**:
  - User-configurable `maxConcurrentTrades` (default `1`).
  - While 1 trade is active (`ORDER_PENDING`, `ENTRY_ACTIVE`, or `BRACKET_ACTIVE`), the slot is locked.
  - Zero other stocks can auto-trigger until that active trade is closed (SL hit, TP hit, or 15:15 cutoff).
- **Master Switches & Controls in Settings**:
  - `Master Auto-Trade Switch`: Armed / Disarmed (defaults to Disarmed).
  - `Execution Mode`: Paper Trading (Simulation) vs Live Angel One SmartAPI.
  - `Daily Loss Circuit Breaker`: e.g. -₹1,500 hard halt for the day.
  - `Trading Window`: Strictly 09:30 - 15:00 IST.
  - `Active Trade Card`: Shows live P&L, bracket legs status, and 1-tap emergency square-off.

---

## 10. NIFTY Index Options (NFO) Engine & Strategy

### 1. SEBI Nov 20, 2024 Compliance & Fixed Sizing
- **Lot Size**: Strictly **75 shares** per lot (revised by SEBI from 25 shares).
- **Fixed Sizing**: 1 Lot = 75 shares.
- **Indivisibility**: Partial scale-out is disabled for 1-lot options contracts because retail brokers and exchanges reject odd-lot orders in F&O.
> ⚠️ **Superseded (V13, 2-Dec-2026):** the NIFTY lot is **65** (NSE FAOP70616, 3-Oct-2025; 75 applied only through the 30-Dec-2025 expiry) and BANKNIFTY is **30**. See §16.4 for the authoritative market-structure table.

### 2. Strike Selection & Thursday Rollover
- **ATM Strike Formula**: `(spotPrice / 50.0).round() * 50`.
- **Directional Breakout Rule**:
  - `Spot Closes > 15m OR High` -> Select **ATM CALL (CE)**
  - `Spot Closes < 15m OR Low` -> Select **ATM PUT (PE)**
- **Thursday Expiry Rollover**:
  - Weekly NIFTY contracts expire on Thursdays.
  - If current day is Thursday and IST time is **>= 11:30 AM**, contracts automatically roll to next Thursday to protect traders from catastrophic theta crush and gamma whipsaws.
  > ⚠️ **Superseded (V13, 2-Dec-2026):** from 1-Sep-2025 NIFTY weeklies expire on **Tuesday** (NSE FAOP68747 / SEBI 26-May-2025; holiday -> previous trading day), and the resolver rolls to the next Tuesday after 11:30 IST on expiry day. **BANKNIFTY/FINNIFTY/MIDCPNIFTY weeklies were discontinued on 20-Nov-2024** -- BANKNIFTY is **monthly only, last Tuesday**.

### 3. Frictional Cost Protection & Brokerage Math
- **Angel One F&O Charges**: Flat ₹20 buy + ₹20 sell = ₹40.
- **STT**: 0.10% on sell turnover (options premium value).
- **Exchange Fee**: 0.0505% of turnover.
- **SEBI Fee**: ₹10 per crore (0.0001%).
- **Stamp Duty**: 0.003% on buy turnover.
- **GST**: 18% on (Brokerage + Exchange + SEBI).
- **Total Round-Trip Friction**: On a standard 1-lot trade (75 shares) with +30 pts target (+₹2,250 gross gain), total charges are only **~₹70.82**, leaving **+₹2,179.18 net profit** (friction ratio is only **3.15%**).
> ⚠️ **Superseded (V13, 2-Dec-2026):** current NFO charges are **STT 0.15% of sell premium** (effective 1-Apr-2026) and **NSE transaction charge 0.03553% of premium** (NSE FA73061, effective 1-Mar-2026). The rupee figures above were computed for a **75-share** lot at older rates -- do not reuse them. `BrokerageCalculator.calculateOptionCharges()` is authoritative.

### 4. Risk Guardrails
- **Stop-Loss**: -15 points = **Max Loss -₹1,125.00** (Strictly within daily loss circuit breaker of ₹1,500).
- **Target**: +30 points (1:2 R:R) = **Target Reward +₹2,250.00**.
- **Auto-Breakeven**: Stop-loss moved to entry price as soon as price rises by +15 pts (+1.0R).
- **Mandatory Square-off**: 15:15 IST hard cutoff for any open option position.
- **Order Execution**: SmartAPI `variety: "NORMAL"` with `producttype: "INTRADAY"`. Synthetic OCO stops and targets are monitored and executed on-device.
> ⚠️ **Superseded (V13, 2-Dec-2026):** square-off is **15:05 proactive self square-off + unchanged 15:15 hard invariant** (CAS broker cutoffs: equity MIS 15:10, NSE F&O 15:20). Live entries are **LIMIT-only by default**; a broker-side **SL-M protective stop** is placed only after a **confirmed fill**, re-synced with every local SL move, and cancelled only after a confirmed flat exit. The app monitor remains the exit authority.

---

## 11. Spot-Anchored Delta Pricing & Breakout Radar Logic (V10 Release)

### 1. Root Cause Diagnosis of Premature Option Stop-Outs
- **Previous Symptom**: In paper trading, ATM Put orders were filled at `₹154.00` and immediately stopped out 34 seconds later with a full `-₹1,125.00` (-15 pt) loss despite NIFTY spot barely moving.
- **Root Cause Identified**:
  1. *Pricing Discontinuity*: Entry premium was estimated via `OptionChainService.estimateAtmPremium(spot * 0.0060)` (~₹154.00). However, the 4-second active tick monitor in `TradingEngine.fetchLivePrice()` calculated `intrinsic + timeValue` using `spot * 0.0035` (~₹110.00). Because `₹110.00 <= stopLossPrice (₹139.00)`, it triggered Stop-Loss immediately on the first tick!
  2. *Historical Breakout Looping*: `TradingEngine.fetchNiftyOptionCandidate()` iterated completed post-OR bars from 09:30 onward; because the 09:30 candle broke down below OR Low, `direction` remained `bearishPut` and `isTriggered` remained `true` on every 25-second refresh cycle, even after spot bounced back inside the range. Once the trade stopped out, Autopilot immediately re-entered another losing trade.
  > ⚠️ **Superseded (V13, 2-Dec-2026):** live updates no longer come from a REST-only monitor. A **4-second async timer plus SmartStream v2 LTP ticks** (exponential-backoff reconnect, 25 s heartbeat) drive `updateLiveTick`, with a stale-feed alert when no tick arrives. The 4 s/25 s figures above are historical root-cause context, not the current feed architecture.

### 2. Architectural Solution (V10)
- **Spot-Anchored Black-Scholes Delta (0.50) Model (`OptionChainService.calculateOptionLivePrice`)**:
  - `ActiveTrade` stores `entrySpot`: the exact NIFTY 50 spot price at the moment of order execution.
  - Option price starts at `entryPrice` with **zero initial jump**.
  - Real-time tick updates continuously adjust option price:
    - **Call (CE)**: `optionPrice = entryPrice + 0.50 * (currentSpot - entrySpot)`
    - **Put (PE)**: `optionPrice = entryPrice - 0.50 * (currentSpot - entrySpot)`
  - Moving +30 pts in spot = +15 pt option move -> Triggers +1.0R Auto-Breakeven.
  - Moving +60 pts in spot = +30 pt option move -> Triggers +2.0R Target (+₹2,250.00).
  - Moving -30 pts against trade = -15 pt option move -> Triggers Stop-Loss (-₹1,125.00).
- **Live Spot Confirmation & Pullback Protection**:
  - `TradingEngine.fetchNiftyOptionCandidate()` enforces that a breakout is ONLY valid if:
    1. Current `liveSpot` is strictly outside the 15m range (`liveSpot > orHigh` for CE, `liveSpot < orLow` for PE).
    2. AND at least one completed 5-minute post-OR candle closed outside the range in that direction.
  - If spot pulls back inside the range (`orLow <= liveSpot <= orHigh`), `direction = BreakoutDirection.none` and `status = 'waiting'`, preventing false re-entries.
- **09:15 - 09:30 IST Range Lock**:
  - Before 09:30 IST, status is strictly `'forming'`, preventing premature breakout executions before the 15-minute range is established.

---

## 12. Institutional Options Suite: Greeks, PCR, Multi-Index (V11 Release)

### 1. Real-Time Black-Scholes Greeks Engine (`OptionGreeks`)
- Evaluates live Greeks for any contract:
  - **Delta ($\Delta$)**: Sensitivity of option premium to spot ($0.05$ to $0.95$).
  - **Theta ($\Theta$)**: Daily time decay in rupees per share (e.g. `-₹12.5/d`), helping avoid excessive holding costs.
  - **Gamma ($\Gamma$)**: Acceleration rate of delta per 100 pt spot move.
  - **Vega ($\nu$)**: Rupee premium sensitivity per 1% move in Implied Volatility.
  - **IV (%)**: Implied Volatility percentage (~13.5% default India VIX).
- Displayed live on the execution ticket card in a 4-metric badge ribbon.

### 2. Multi-Index Options Engine: NIFTY 50 & BANK NIFTY
- Seamless 1-tap switching between India's top two liquid index derivatives:
  - **NIFTY 50**: 75 shares/lot, strike interval 50 pts, Thursday expiry, default SL 15 pts / Target 30 pts.
  - **BANK NIFTY**: 30 shares/lot (post-SEBI revision), strike interval 100 pts, Wednesday expiry, default SL 35 pts / Target 70 pts (max loss ₹1,050 per lot, strictly within ₹1,500 daily circuit limit).
- Live active monitor dynamically routes to `%5ENSEI` or `%5ENSEBANK` based on active option trading symbol.
> ⚠️ **Superseded (V13, 2-Dec-2026):** NIFTY lot is **65** and its weekly expiry is **Tuesday**; BANKNIFTY (lot 30) is **monthly only, last Tuesday** (weeklies discontinued 20-Nov-2024). Strike intervals 50/100 pts and the default SL/TP point sets are unchanged.

### 3. Smart Strike Moneyness (ATM, ITM, OTM) & 5-Strike Ladder
- **Moneyness Selector**:
  - `ATM (Delta 0.50)`: Balanced standard breakout entry.
  - `ITM (Delta ~0.65)`: 1 strike in-the-money for stronger directional momentum and lower theta decay.
  - `OTM (Delta ~0.35)`: 1 strike out-of-the-money for budget scalp entries with lower margin requirement.
- **5-Strike Option Chain Ladder**:
  - Collapsible drawer showing: `Call Premium | Call Delta | Strike Price (ATM ★) | Put Delta | Put Premium`.
  - Highlights current ATM strike with a neon purple border.

### 4. Put-Call Ratio (PCR) & Market Sentiment Engine
- Derives live Put-Call Ratio from index momentum and volume dynamics:
  - `PCR >= 1.15`: 🟢 Bullish Put Writing Support.
  - `PCR <= 0.85`: 🔴 Bearish Call Writing Resistance.
  - `PCR 0.86 - 1.14`: 🟡 Neutral Rangebound Sentiment.
- Includes 0-DTE expiry day badge on Thursdays/Wednesdays.
> ⚠️ **Superseded (V13, 2-Dec-2026):** OI/PCR remain **synthetic/modelled and UI-labelled** -- there is no real exchange chain feed yet (`ceOi`/`peOi` default `0` = unknown; `oiIsSynthetic` default `true`; `oiWallStrike()` returns null instead of fabricating a wall). The 0-DTE badge now follows the real calendar: **Tuesday** (NIFTY) / **last Tuesday** (BANKNIFTY).

### 5. Dynamic Profit-Lock Trailing Stop (+1.5R Lock)
- In `TradeSlotManager.updateLiveTick()`:
  - At `+1.0R` (+15 pts Nifty / +35 pts BankNifty): SL auto-locks to entry (risk-free breakeven).
  - At `+1.5R` (+22.5 pts Nifty / +52.5 pts BankNifty): Trailing SL locks in at `+0.5R` (+7.5 pts / +₹562 guaranteed profit per lot!).
  - Prevents profitable trades from reversing into breakeven or losing trades on sharp pullbacks.

---

## 13. ArthOrb V2.0 (V12) India-Only Revamp & Live Parity (Lines L290-L355)

### 1. Rebrand, Unique Package Identity & Single APK
- **Brand**: `ArthOrb` (subtitle: `NSE & NFO Copilot`), package `com.arthorb.nse.trader`, version `2.0.0+2`.
- **Single Release Output**: `D:\Tools\Trading\ArthOrb.apk` (only one APK produced; legacy `DeltaPulseAI.apk` / `DayTraderAI.apk` superseded).
- **Visual Assets**: Custom logo generated and deployed across `assets/images/arthorb_logo.png` (256x256), `android/app/src/main/play_store_512.png` (512x512), and `mipmap-mdpi` through `mipmap-xxxhdpi` (`ic_launcher.png`, `ic_launcher_round.png`). Splash background aligned to `#080C14` Obsidian theme.
- **Native Channel & Notifications**: MethodChannel updated to `'com.arthorb.trader/channel'` (`StorageService`, `AlertService`, `TradeSlotManager`, `MainActivity.kt`), Android notification channel updated to `'arthorb_trading_alerts'`, with Android 13+ runtime `POST_NOTIFICATIONS` request in `MainActivity.kt` and `AlertService.requestPermission()`, while preserving legacy `deltapulse_prefs` and migrating `deltapulse_trading_config`.

### 2. US (NYSE) & Crypto (24/7) Complete Purge
- Removed `MarketCategory`, `MarketRegion`, `MarketConfig.usa`, and `MarketConfig.crypto` from `lib/models/market.dart`.
- Removed US/Crypto branching from `lib/services/trading_engine.dart` and UI tabs; the entire application operates exclusively on India NSE MIS Equities and NFO Index Options in IST (`MarketPhaseHud`).

### 3. Clean 4-Tab Material 3 Obsidian Navigation
- `DashboardScreen` now uses `IndexedStack` + `NavigationBar` with 4 dedicated sections (`Radar`, `Positions`, `Journal`, `Engine`) and an uncrowded `ArthOrb` AppBar header (zero icon overlap).
- Modularized UI components:
  - `OptionsRadarView` (`lib/widgets/options_radar_view.dart`): NIFTY / BANKNIFTY toggle, ITM / ATM / OTM selector, Hero Spot + PCR + 0-DTE badge, CE / PE cards, 5-strike chain ladder, Greeks bar, and 1-tap Paper/Live Buy button (plus 1-tap Buy for Equities).
  - `JournalLedgerView` & `AnalyticsSheet` (`lib/widgets/analytics_sheet.dart`): Net P&L ledger with `Clear Day` reset confirmation.
  - `EngineSettingsView` & `SettingsScreen` (`lib/screens/settings_screen.dart`): Unified 3-way execution mode (`Alerts Only`, `Paper Autopilot`, `Live Angel One` driven by `TradingConfig.isLiveArmed` / `isPaperAutopilotActive` / `executionModeLabel`), SmartAPI credential inputs with visibility toggles and live TOTP preview, risk guardrails with max daily trades stepper, persistent notification preferences (`AlertService.savePreferences()`), and NSE/NFO strategy spec.

### 4. Paper vs Live SmartAPI Parity & Safety Fixes
- **Verified NFO Option Token Resolution**: `ScripMasterService.getNfoOptionResolution` queries SmartAPI `searchScrip` (`_searchScripSmartApiFull`) and the 15s-cached `OpenAPIScripMaster.json`, returning `NfoScripResolution` (`token`, `lotSize`, `isVerified`). `TradeSlotManager.attemptOptionExecute` blocks Live NFO orders unless `isVerified == true`, eliminating the old `hashCode` token bug.
- **0.05 Tick Precision**: `ScripMasterService.roundToTick(double)` rounds entry, stop-loss, and target prices in `MarketConfig.copyWithRewardRisk`, `TradingEngine`, and `AngelApiService` (`placeRoboOrder`, `placeOptionOrder`).
- **Auto JWT Session Refresh & Live Monitoring**: `AngelApiService` refreshes expired JWT tokens automatically on `401` / `AB1000` / `AB1010` / `AG8001` / `AG8002` via `_authedPost` / `_authedGet` and `ensureSession`. `TradeSlotManager._startActiveMonitor` polls `AngelApiService.getLtpData` for open Live trades, and `SmartStreamService.subscribeTokens` accepts `exchangeType` (`1` = NSE, `2` = NFO).
- **Real Live Exit & Margin Checks**: `TradeSlotManager._executeLiveBrokerExit` checks broker order status and calls `AngelApiService.placeMarketExitOrder` (or `cancelOrder` with explicit `variety`) on SL/Target/`emergencySquareOff`; local partial scale-out is disabled on live equity ROBO orders; live entry validates available cash via `AngelApiService.getAvailableCash`; `TradingEngine.calculateSizing` caps MIS share count by `maxRiskCap`; and `TradeSlotManager` auto-resets daily trades across IST calendar dates (`arthorb_session_date`).
- **Bug Fix in BANKNIFTY Lot UI**: `ActiveTradeCard` uses lot divisor `30` for BANKNIFTY vs `75` for NIFTY.
> ⚠️ **Superseded (V13, 2-Dec-2026):** the NIFTY divisor is now **65**; lot sizes live in `OptionIndex.lotSize` / `OptionChainService.lotSizeFor()` (NIFTY 65, BANKNIFTY 30) and freeze limits in `freezeQtyFor()` (1,755 / 600).

---

## 14. ArthOrb V2.1 Autonomous Zero-Intervention & Master Ledger Architecture

### 1. Fix for Settings & State Cold-Start Persistence
- **Root Cause Identified**: `main.dart` previously called `TradeSlotManager.initialize()` inside `addPostFrameCallback` after `DashboardScreen` and `IndexedStack` had already mounted `EngineSettingsView` with uninitialized empty defaults. Furthermore, native `SharedPreferences` in `MainActivity.kt` used asynchronous in-memory `.apply()`.
- **Solution Implemented**:
  - `main()` explicitly calls `await TradeSlotManager.initialize()` BEFORE `runApp(const ArthOrbApp())`.
  - `MainActivity.kt` uses synchronous `.commit()` on `savePref` and `removePref`, ensuring config and state survive immediate process kill.
  - `_EngineSettingsViewState` registers listener with `TradeSlotManager` to auto-synchronize controllers if state updates.

### 2. Super-Enhanced Master Trading Ledger (Day, Week, Month, Year, All-Time)
- **Permanent All-Time Ledger (`allTradeLedger`)**: All closed trades are permanently recorded in `arthorb_all_trade_ledger` and are NEVER deleted across trading sessions or date rollovers.
- **Time Horizon Filtering**: Quick chips for `Today` (Day), `This Week`, `This Month`, `This Year`, and `All Time`.
- **Paper vs Live Separation**:
  - Dedicated cards for **Paper Trading Ledger** (Net P&L, Gross P&L, Taxes, Win Rate, Count) and **Live Angel One Ledger** (Net P&L, Gross P&L, Taxes, Win Rate, Count).
  - Mode filtering: `All Trades`, `Paper Only`, `Live Only`.
- **Detailed Trade Cards**: Displays Day of week, Date, Time (IST), Contract symbol with `[PAPER]`/`[LIVE]` and `[NFO]`/`[MIS]` tags, Entry to Exit price journey, and itemized statutory taxes & brokerage.

### 3. Native Background Execution & Battery Optimization (Doze Mode Bypass)
- **Foreground Service**: `TradingForegroundService` with notification channel `arthorb_foreground_service` and `foregroundServiceType="dataSync"`.
- **CPU WakeLock**: Holds `PowerManager.PARTIAL_WAKE_LOCK` (`ArthOrb:TradingWakeLock`) so position monitoring, stop-loss checks, and 15:15 square-offs continue running uninterrupted when the screen is turned off or locked.
- **Battery Optimization Exemption**: Invokes `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` for `com.arthorb.nse.trader` to prevent Android OS from freezing the process.

### 4. Zero Manual Intervention Architecture
- Removed all manual "BUY 1 LOT" and "1-Tap Buy" order placement buttons from both `DashboardScreen` and `OptionsRadarView`.
- Replaced with an Executive Autonomous Radar Status Banner displaying real-time scan state, breakout ceiling thresholds, and automated order execution on free slots.
- Streamlined Position tab by replacing the debug "Sim" toggle with live execution mode indicators.

### 5. Configurable Radar Universe & Custom Risk Inputs
- **Radar Instrument Visibility**: Added toggles for `enableEquitiesRadar`, `enableNiftyOptions`, and `enableBankNiftyOptions` in Engine Settings. Radar automatically hides inactive segments/indexes for a completely uncluttered interface.
- **Custom Concurrency & Daily Trade Limits**: Replaced fixed steppers with custom numeric text fields (`_maxConcurrentTradesController`, `_maxTradesPerDayController`) with quick preset chips (`1`, `2`, `3`, `5`, `10`).

### 6. TradingView-Style Live Position Chart (`TradingViewPositionChart`)
- Embedded directly into `ActiveTradeCard`:
  - Dark TradingView canvas with subtle grid lines.
  - Real-time candle / price trajectory with glowing neon gradient area.
  - Horizontal level lines with right-aligned badges: Target (Emerald), Entry (Cyan), Stop-Loss (Coral Red).
  - Pulsing live price marker and floating real-time P&L pill (`▲ +₹...` / `▼ -₹...`).


---

## 15. ArthOrb V2.2 Institutional Suite (Options B, C, and D)

### 1. Live Open Interest (OI) & PCR Heatmap (`OpenInterestHeatmapWidget`)
- **Visual Strike Ladder**: 11 strikes centered on ATM for NIFTY 50 and BANK NIFTY.
- **Institutional Sentiment & PCR**: Put-to-Call Ratio calculated dynamically with visual badges (`BULLISH`, `BEARISH`, `NEUTRAL`).
- **Support & Resistance Walls**: Highlights maximum Call OI (Institutional Resistance Wall) and maximum Put OI (Institutional Support Floor).
- **Embedded Integration**: Live in `OptionsRadarView` right below the Spot Price hero card with index toggle chips.
> ⚠️ **Superseded (V13, 2-Dec-2026):** "Live" OI is **not live exchange data yet** -- the heatmap and PCR are synthetic/modelled, labelled as such in the UI, and `oiWallStrike()` returns null rather than fabricate a wall. A real OI/IV/PCR chain feed is a known residual (see §16.9).

### 2. Profit-Retention Circuit & AI Daily Debrief (`CalendarHeatmapWidget`)
- **Profit-Retention Circuit Breaker**:
  - Automatically tracks `peakDailyRealizedPnl`.
  - When daily profit crosses `profitRetentionThreshold` (e.g. ₹1,500), secures `profitRetentionPct` (e.g. 60%) in safe reserve.
  - If a subsequent trade draws down the net profit below the locked reserve, the circuit trips: halts all further entries for the day, issues a high-priority notification, and announces via Voice Copilot to preserve capital.
- **Monthly Interactive Calendar Heatmap**:
  - Visual monthly grid (Mon–Fri) colored by trading outcome (Green for profit, Coral Red for loss).
  - Displays daily net take-home and allows 1-tap filtering of the trade ledger.
  - Generates automated quantitative AI Performance Grade (`A+` to `C`) and executive debrief summarizing discipline, risk adherence, and market regime.

### 3. Native Voice Copilot & Fullscreen Candlestick Terminal
- **Native Android TextToSpeech (`android.speech.tts.TextToSpeech`)**:
  - 100% native Android integration with zero external dependencies.
  - Voice announcements on order execution, Auto-Breakeven lock (+1R), Profit Lock (+1.5R), Target hit, and Stop-loss exit.
  - Distinct tactile haptic vibration patterns for targets, stops, and breakeven triggers.
- **Fullscreen Interactive Candlestick Chart (`FullscreenCandlestickChart`)**:
  - 5-minute green/red candlesticks with upper/lower wicks and volume bars.
  - Technical indicator overlays: EMA 9 (Cyan), EMA 21 (Orange), and VWAP (Violet).
  - Horizontal Target (+2R), Entry, and Stop-Loss (-1R) lines with right-aligned price badges.
  - Horizontal drag gesture to scrub across historical bars with real-time OHLCV crosshair.
  - 1-tap access from both `TradingViewPositionChart` and `ActiveTradeCard`.

---

## 16. ArthOrb V13 -- Profit Enhancement Program (1-2 Dec 2026)

> **Status (lead-verified 3-Dec-2026):** implemented, analyzed and tested on a large
> **uncommitted** working tree over HEAD `d85a071` (**28 modified + 16 new files**).
> `flutter analyze` = **0 issues**, `flutter test` = **200/200 across 10 suites**,
> `flutter build apk --release` = **exit 0** (`app-release.apk` 52.8 MB).
> This section records what shipped and why it matters. The canonical current state is
> `COPILOT_CONTEXT.md`; research/evidence and design rationale are in
> `PROFIT_ENHANCEMENT_ROADMAP.md` (implementation status in its §12).

### 16.1 New / changed file map

| File | Status | Purpose |
|:---|:---|:---|
| `lib/models/enhancement_config.dart` | **NEW** | `EnhancementConfig` -- **72 fields** in 4 UI groups (selectivity, risk & discipline, execution, options pro). Persisted inside `TradingConfig.enhancements`; conservative defaults. |
| `lib/models/candle_bar.dart` | **NEW** | Shared timezone-naive **IST wall-clock** OHLCV bar type used by SmartAPI fetches and all regime math. |
| `lib/services/smartapi_market_data.dart` | **NEW** | Batched LTP/FULL quotes (`<=50` tokens/request) + windowed historical candles; **2 calls/s** throttle, per-window TTL cache (60 s intraday / 5 min daily), envelope fallback, 403/429 cooldown. |
| `lib/services/market_regime_service.dart` | **NEW** | Pure math: ATR(14), gap %, gap buckets, OR width / %ATR, breakout-volume ratio, time-matched projected RVOL, session VWAP + sigma/z-score, CPR narrow/wide, entry-window clock, `MarketRegime.build(...)`. |
| `lib/services/trade_eligibility.dart` | **NEW** | **18 hard gates**: `GateInput -> GateResult{passed, score 0-10, blockers, warnings}`; blockers carry the gate name for UI grouping; advisory weaknesses lower the score. **`GateInput.roundTripCost` is per-share.** |
| `lib/services/analytics_service.dart` | **NEW** | Pure ledger analytics: expectancy R, profit factor, win rate, avg win/loss R, payoff, max drawdown (₹/R), recovery factor, cost ratio, loss streaks, R-multiples, MFE/MAE + capture %, Sharpe/Sortino, forward-test gate, capped fractional Kelly. |
| `lib/services/order_reconciliation_service.dart` | **NEW** | Terminal-status polling (`COMPLETE`/`REJECTED`/`CANCELLED`/`AB*`), freeze-safe `sliceQuantity`, sequential `placeWithSlice`. |
| `lib/widgets/enhancement_settings_panel.dart` | **NEW** | Settings -> **PROFIT ENHANCEMENT GATES**: **72/72 fields wired** (72 `copyWith` bindings) in 4 sections -- SELECTIVITY GATES / RISK & DISCIPLINE / EXECUTION / OPTIONS PRO. Edits update a local copy; the screen's existing Save flow calls `TradeSlotManager.updateConfig`, which serialises `TradingConfig.enhancements`. |
| `lib/services/trading_engine.dart` | **REWRITTEN** | SmartAPI real-data overlay: ORB/EMA/VWAP/volume/OR levels from broker 5m bars, `ONE_DAY` bars for ATR/CPR/prev-day levels, Yahoo only as fallback; real broker LTP for displayed price/drift; caches + in-flight candle dedupe. |
| `lib/services/trade_slot_manager.dart` | **CHANGED** (brain, 2,778 lines) | Eligibility/forward-risk/forward-test gates on entries, hardened live order path, reconciliation, protective SL-M, margin precheck, freeze slicing, 15:05 proactive sweep, 45 m theta timeout, MFE/MAE. |
| `lib/services/option_chain_service.dart` | **CHANGED** | Lot **65**/30; NIFTY **Tuesday** weekly + BANKNIFTY **last-Tuesday monthly** with holiday roll-back; `isExpiryDay`/`daysToExpiry`/`lotSizeFor`/`freezeQtyFor`; spread validator; `thetaPerHour`; `ivGateBlocked`; `oiWallStrike`; OI provenance flags. |
| `lib/services/angel_api_service.dart` | **CHANGED** (additive) | Existing methods unchanged; **+14 helpers** (see §16.5) and an **auth circuit breaker** in `ensureSession`. |
| `lib/services/smart_stream_service.dart` | **CHANGED** | Reconnect with exponential backoff, 25 s heartbeat, `lastTickAt`/`isTickStale`, QUOTE-mode subscribe, isolated order feed. Public API preserved. |
| `lib/services/brokerage_calculator.dart` | **CHANGED** | Options STT **0.15%** of sell premium, NSE options txn **0.03553%** (equity path unchanged: 0.025% sell STT / 0.00297% cash txn). |
| `lib/models/market.dart`, `lib/models/active_trade.dart`, `lib/models/trading_config.dart` | **CHANGED** | `StockCandidate` regime fields (`atr14d` ... `blockedGateReasons`); `ActiveTrade.mfeR`/`maeR`; `TradingConfig.enhancements` persistence. |
| `lib/screens/dashboard_screen.dart`, `lib/screens/settings_screen.dart` | **CHANGED** | Radar focus card eligibility badge + blocked-gate chips; PERFORMANCE EDGE ledger card wiring; PROFIT ENHANCEMENT GATES settings card. |
| `lib/widgets/analytics_sheet.dart`, `options_radar_view.dart`, `active_trade_card.dart`, `market_phase_hud.dart` + others | **CHANGED** | Eligibility chips, ledger analytics card, options radar/Settings integration, theme/motion polish. |
| `test/analytics_test.dart`, `execution_layer_test.dart`, `market_data_test.dart`, `market_regime_test.dart`, `trade_eligibility_test.dart` | **NEW** | +5 suites (test inventory in §16.8). |

### 16.2 Engine architecture & data flow (V13)

```
trading_engine.dart -- scanner / enrichment (only when enhancements.useSmartapiMarketData)
  Yahoo bars + quote (fallback) ──┐
  SmartAPI 5m bars + 1D bars + LTP + index quote + India VIX + FULL-quote L1 depth ──► primary
        │  -> ORB high/low (09:15/09:20/09:25 bars), VWAP, EMA9, volume, gap, prev-day levels
        │  -> MarketRegimeService.build(...) -> MarketRegime{atr14d, gapPct + bucket,
        │       orAtrRatio, breakoutVolumeRatio, rvolProjected, vwapSigma, cprWidthPct,
        │       indexAligned, breadthPositive, indiaVix, ...}
        │  -> TradeEligibility.evaluate(GateInput, EnhancementConfig)
        │       -> eligibilityScore 0-10 + blockedGateReasons -> StockCandidate
        ▼
Dashboard radar (badge + gate chips)   /   TradeSlotManager background signal poller
        ▼
TradeSlotManager.attemptAutoExecute (equity)  ·  attemptOptionExecute (NFO)
  guards: armed? · daily profit cap · anti-tilt · lunch dead-zone · daily trade cap
          · 14:00 last background entry · forward risk guard
          · forward-test gate (LIVE auto only) · [_entryInFlight latch]
          · equity: 18-gate eligibility only when real regime data exists (atr14d > 0;
            unknown volume/RVOL values neutralised) + slippage/drift + legacy RVOL
          · options: 09:32 opening-spike buffer, expiry-day 13:30 cutoff, min premium, delta band
        ▼
live order path (useLimitOrdersOnly = true by default)
  tick-rounded LIMIT entry -> verify terminal broker status (verify-before-trust)
  -> only after CONFIRMED fill: place broker SL-M protective stop
  -> every local SL move (auto-BE / +1.5R lock / technical trail / manual BE) re-syncs the
     broker SL-M with modifyOrder; on sync failure the stale stop is cancelled + alert
  -> confirmed flat exit FIRST, then cancel the protective stop; P&L only booked on a
     confirmed exit (rejected/cancelled entries are not recorded)
        ▼
active monitor: 4-second async timer + SmartStream v2 tick callbacks -> updateLiveTick
  auto-BE · +1.5R profit lock · technical trail · partial scale-out (sim multi-lot equity)
  · MFE/MAE capture per tick · target/SL/OCO exits (exits bypass every entry gate)
  15:05 proactive self square-off -> 15:15 HARD invariant · 45 m theta-bleed timeout
  · stale-feed watchdog alert (never auto-flattens)
        ▼
allTradeLedger / tradeHistory -> AnalyticsService.compute() -> PERFORMANCE EDGE card
  -> forward-test gate (>=100 paper trades, expectancy >= +0.15R, PF >= 1.3, DD proxy)
```

### 16.3 Configuration model

- `TradingConfig.enhancements` (persisted inside `arthorb_trading_config`) holds **`EnhancementConfig` (72 fields)**, all conservative by default.
- UI: **Settings -> PROFIT ENHANCEMENT GATES**, 4 expandable sections; every field editable.

| Section | Representative defaults (V13) |
|:---|:---|
| **SELECTIVITY GATES** | SmartAPI data ON; 5m close-confirm ON; breakout volume >= **1.5x**; projected RVOL >= **1.5x**; index alignment ON; OR width **0.15-0.60x ATR**; gap veto **1.0%** (no long below **-1.5%**); VWAP sigma <= **2.0**; CPR **0.25% / 0.50%**; entry windows **09:30-11:00,13:45-14:45**; last entry **14:00**; VIX <= **20**; event/F&O-ban CSVs; liquidity ₹10L / 0.05% spread / ₹60 floor; cost gate <= **0.40R**, stop >= 0.40%, target >= 3x cost |
| **RISK & DISCIPLINE** | forward risk guard ON; `riskPerTradePct` **0.5%**; `selfSquareOffTime` **15:05**; `advisoryProfitCap` OFF; MFE/MAE tracking ON; expectancy gate ON (expectancy >= **0.15R**, PF >= **1.3**, DD <= **10%**, >= **100** paper trades); `enableKellyCap` OFF (fraction 0.25) |
| **EXECUTION** | `useLimitOrdersOnly` ON; limit offset **0.05%**; protective stop ON; reconciliation ON; freeze slicing ON (**1,755 / 600**); basket-margin precheck ON; session watchdog ON (alerts only); `tickStalenessMs` **5,000**; SmartStream reconnect ON |
| **OPTIONS PRO** | IV gate ON (IVP <= 70 for long premium); expiry-day theta clock ON (cutoff **13:30**; `optionLongExitTime` 14:30); min premium **₹50**; delta band **0.35-0.65**; spread structure ON (debit <= **45%** of width; min width **50 / 100** pts); OI-wall targets ON (wired, not yet consumed) |

### 16.4 Authoritative market-structure facts encoded (Dec-2026)

| Fact | Value | Notes / effective date |
|:---|:---|:---|
| NIFTY lot | **65** | NSE FAOP70616 (3-Oct-2025); 75 only through the 30-Dec-2025 expiry |
| BANKNIFTY lot | **30** | -- |
| NSE index weekly expiry | **Tuesday** | from 1-Sep-2025 (NSE FAOP68747 / SEBI 26-May-2025); holiday -> previous trading day |
| BANKNIFTY / FINNIFTY / MIDCPNIFTY weeklies | **discontinued 20-Nov-2024** | BANKNIFTY is **monthly only, last Tuesday** (holiday -> previous trading day) |
| Freeze qty per order | NIFTY **1,755**, BANKNIFTY **600** | dated config; verify against the current NSE circular + scrip-master lot fields before release |
| Options STT | **0.15%** of sell premium | effective 1-Apr-2026 |
| NSE options transaction charge | **0.03553%** of premium | NSE FA73061, effective 1-Mar-2026 |
| Equity intraday STT / cash txn | **0.025%** sell / **0.00297%** | equity path unchanged |
| Broker CAS auto square-off | equity MIS **15:10**, NSE F&O **15:20** | from 3-Aug-2026; 15:15-15:20 entries rejected; app self-squares at **15:05**, hard **15:15** |
| Order API IP | **registered static IPv4** required (place/modify/cancel/GTT) | since 1-Apr-2026; live orders from mobile data are broker-rejected (paper unaffected) |
| Order throttle | **9 req/s** cumulative, 500/min, 1,000/hr | breach = HTTP **403** |
| Books / quotes / candles | order book, positions, trade book **1/s**; LTP/quote **10/s** with quote <=**50** symbols/request; candles **2/s**, 40/min, 2,000/hr | 50/request + 2/s encoded in `smartapi_market_data.dart` |
| Historical candle windows | 1m <=30 calendar days/call (app uses a conservative 25), 5m <=100, 15m <=200, 1D <=2,000; no 1-second data | `splitCandleWindows` |
| Market WS | SmartStream v2: **3 connections**, 1,000 token-mode subscriptions/connection, ~30 s ping | app uses LTP + QUOTE modes, 25 s heartbeat |
| Order WS | separate feed (30 s app heartbeat) | service exists (`connectOrderFeed`) but is **not auto-started** (residual) |
| MARKET orders | broker converts them to MPP LIMIT (no API control) | app sends explicit LIMIT entries + SL-M protective stops |
| Order idempotency | **no client order id**; only `ordertag` <=20 chars; HTTP success != fill | `buildOrderTag` + verify-before-trust reconciliation |
| Session | JWT valid until **midnight IST** | daily TOTP re-login via `ensureSession` |

### 16.5 Execution hardening (incl. 2-Dec adversarial review fixes)

**New `AngelApiService` methods (additive; existing methods untouched):**
`authedGetJson`, `authedPostJson`, `getCandles`, `getQuoteBatch` (FULL quotes, <=50/request), `placeEquityEntryOrder` (NORMAL/LIMIT), `placeOptionEntryOrder`, `placeProtectiveStopOrder` (STOPLOSS/SL-M, trigger price, price 0.00), `modifyOrder`, `getTradeBook`, `getMarginRequired` (basket), `sessionHealthy`, `sliceByFreeze`, `limitPriceWithOffset` (offset is percent points: 0.05 = 0.05%, tick-rounded), `buildOrderTag` (<=20 chars, `AO-<SYM>-<base36>`).

**Hardening behaviour:**
- **Limit-only default**: NORMAL/LIMIT entry with tick-rounded offset; the legacy `ROBO`/`placeOptionOrder` path is used **only** when `useLimitOrdersOnly == false`. No legacy fallback after an ambiguous limit failure (would double-place).
- **Verify-before-trust**: a successful HTTP ack is not a fill -- terminal-status polling via `OrderReconciliationService.awaitTerminalStatus`; rejected/cancelled entries are cancelled and **not recorded**. Partial-fill entries are cancelled and not recorded (known residual).
- **Protective broker SL-M** placed only after `_entryFillConfirmed == true`; re-synced via `modifyOrder` on every local SL move; on sync failure the stale stop is cancelled + alert, app monitor becomes exit authority; cancelled **only after a confirmed flat exit**; failures keep the trade monitored and retried (12 s throttle) -- P&L never booked on an unconfirmed exit.
- **Margin precheck**: basket-margin call before entry; **fail-open** on unknown/transient numbers, hard-block only when a known numeric requirement exceeds RMS cash; exits skip it.
- **Freeze slicing**: quantities above the per-contract freeze are split into whole-lot child orders (`placeWithSlice`); partial slice failure never falls back to one big order. Effectively latent while sizing is 1 lot.
- **Auth circuit breaker** in `ensureSession`: failures back off **15 -> 30 -> 60 -> 120 -> 300 -> 900 s**, bound to a credential fingerprint (any credential change resets it), no network/TOTP while open; success resets the streak.
- **SmartStream resilience**: market socket reconnect with exponential backoff (1, 2, 4, 8, 16, cap 30 s; max 5 attempts), 25 s heartbeat, QUOTE-mode upgrades, `lastTickAt`/`isTickStale`; isolated order-update socket exists but is not auto-started.
- **Mutual-exclusion latches**: `_entryInFlight` held synchronously across the slow live placement path; `_squareOffInFlight` prevents overlapping 15:05/15:15 sweeps.
- **Adversarial fixes folded in**: B1 stale broker SL-M after trailing; B2 double-place on ambiguous limit failure; B3 cancel-protection-before-confirmed-exit; M1 unfilled entry recorded; M2 non-atomic entry mutex; M3 cost-gate units (per-share) + silently skipped gates; M4 unbounded TOTP retry (auth circuit); M5 settings loss (local-copy editor + Save flow); M6 overlapping square-off sweeps.

### 16.6 Analytics & PERFORMANCE EDGE

`AnalyticsService.compute(List<ActiveTrade>) -> TradeStats` (pure, deterministic, JSON-serialisable):
`totalTrades/wins/losses/breakEvens`, `netPnl/grossPnl/charges`, `winRate` (fraction) + `winRatePct`, `avgWinR`, `avgLossR`, `payoffRatio`, `expectancyR`, `profitFactor`, `maxDrawdownInr`/`maxDrawdownR`, `recoveryFactor`, `costRatio`, `longestLossStreak`/`currentLossStreak`, `avgMfeR`/`avgMaeR`/`mfeCapturePct`, `rMultiples`, `sharpe`/`sortino` (annualised, 0 until 10+ trading days), `empty`/`isEmpty`/`toJson`.

- **MFE/MAE**: per-tick tracking in `updateLiveTick` (analytics only, never exits); `maeR` stored as a positive magnitude, `mfeCapturePct` capped at 1.5R.
- **Forward-test gate**: live auto-trading stays locked until the ledger shows >= `minPaperTradesForLive` (default 100) paper trades with expectancy >= +0.15R, PF >= 1.3 and a drawdown proxy. It **blocks LIVE auto only** (paper always runs); cached 60 s; fails open on analytics errors.
- **Kelly sizing**: `cappedKellyFraction` (fractional Kelly, capped by `riskPerTradePct`), wired but not yet applied by the engine (`enableKellyCap` OFF).
- Ledger UI shows a **PERFORMANCE EDGE** card built from this snapshot; `summaryRow` provides a flat CSV-friendly export row.

### 16.7 Invariants preserved (do not regress)

1. **No hardcoded credentials** -- `apiKey/clientCode/passwordOrMpin/totpSecret` only through `TradingConfig` + `StorageService`.
2. **Concurrency mutex** -- never create a trade without `canTakeNewTrade` + `_entryInFlight` + `maxConcurrentTrades` (default 1).
3. **Circuits stay enforced** -- daily loss/profit caps, anti-tilt cooldown, lunch dead-zone, profit retention, max trades/day.
4. **15:15 IST hard square-off is unbypassable**; the 15:05 sweep is additional. IST = `toUtc().add(Duration(hours: 5, minutes: 30))`.
5. **Audio safety** -- tones bounded (Kotlin clamps 1,000-3,500 ms), `stopTone()` on every path, clickable STOP ALARM, never loop.
6. **Tick/lot rules** -- 0.05 tick rounding via `ScripMasterService.roundToTick`; option qty multiples of **65** (NIFTY) / **30** (BANKNIFTY).
7. **Workspace isolation** -- only `day-trader-skill-mobile`; never touch `deltapilot/` or legacy Pine scripts.
8. **Exits bypass entry gates** -- a gate, margin check or precheck must never block a stop, target, panic or square-off.
9. **Live-order safety** -- limit-only by default; protective SL-M only after a confirmed fill; cancel protection only after a confirmed flat exit; verify-before-retry.
10. **Simulation stays synchronous** in `updateLiveTick` -- no `await` before SL/target booking for sim trades; live-only broker calls guarded by `!trade.isSimulation`.

### 16.8 Verification evidence (3-Dec-2026)

| Gate | Result |
|:---|:---|
| `flutter analyze` | **0 issues** |
| `flutter test` | **200/200** tests passing across **10 suites** |
| `flutter build apk --release` | **exit 0**; `build\app\outputs\flutter-apk\app-release.apk` = **55,335,182 bytes (52.8 MB)** |
| Repository | HEAD `d85a071` + uncommitted working tree: **28 modified + 16 new** files (the enhancement program) |

Test inventory (suite -> tests): `advanced_discipline_test` 8 · `analytics_test` 22 · `brokerage_calculator_test` 5 · `execution_layer_test` 37 · `market_data_test` 15 · `market_regime_test` 41 · `option_chain_test` 26 · `smartapi_concurrency_test` 13 · `trade_eligibility_test` 32 · `widget_test` 1.
The 2-Dec theta-bleed regression test lives in `advanced_discipline_test` ("Freshly placed NFO option trade does NOT trigger 45m Theta-Bleed Timeout immediately").

### 16.9 Known residuals / not shipped

1. **Static-IP order relay** -- architecture decision, not app code. Since 1-Apr-2026 order APIs require a registered static IPv4, so live orders from a phone on mobile data will be broker-rejected; paper autopilot is unaffected. Options: signals-only, home static IP, or a small VPS relay.
2. **Real OI/IV/PCR feed** -- helpers + provenance flags exist; heatmap/PCR remain synthetic and labelled. Needs an NSE chain or verified SmartAPI quote field spike.
3. **NSE holiday master not threaded into expiry resolution** -- `getNearestExpiryDate` accepts a holiday `Set<String>`, but current callers pass weekends only, so holiday roll-back is not exercised yet.
4. **Live-credential verification needed** -- SmartAPI quote-depth field names, margin-batch payload keys, SL-M acceptance, order-status keys, external static-IP workflow. Isolated in the service layer and fail-soft.
5. **Partial-fill entry is cancelled and not recorded** -- validate in a paper/live smoke test before trusting it.
6. **Pending-exit dedupe is in-memory** -- lost on app restart, so an exit could theoretically duplicate after a restart; the broker protective stop remains in force.
7. **Order-status feed not auto-started** -- `connectOrderFeed` exists but is not wired at login; reconciliation currently polls status.
8. **Expiry resolver rolls at 11:30** while the configurable new-entry cutoff is **13:30** (both conservative; unify if desired).
9. **Wired-but-unused knobs** -- `advisoryProfitCap`, `enableKellyCap`, `forceExitTime`, `optionLongExitTime`, `enableOiWallTargets`; `enableSessionWatchdog` is alerts-only (does not gate).
10. **Production release signing** -- release APK is still debug-key signed.

### 16.10 Two gotchas that already caused bugs

1. **`GateInput.roundTripCost` is per-share** (total round-trip charges / intended quantity), so it is dimensionally comparable with `stopDistance`/`targetDistance`. Do not feed total-₹ costs into it.
2. **Simulation must stay synchronous in `updateLiveTick`** -- never add an `await` before the SL/target booking for sim trades or un-awaited tests break. Every live-only broker call (protective SL-M, reconciliation, margin) must be guarded by `!trade.isSimulation`.

### 16.11 Where to look next

- `COPILOT_CONTEXT.md` -- canonical current state, repo map, live-trading reality, verification gates.
- `PROFIT_ENHANCEMENT_ROADMAP.md` -- audit, market facts, tactics, phased plan, implementation status (§12).
- `ANGEL_ONE_API_RESEARCH.md` -- historical SmartAPI blueprint with its own superseded-facts banner and the live-credential payload-verification list.
- `AGENTS.md` -- invariants, gotchas and the pre-handoff verification commands.
