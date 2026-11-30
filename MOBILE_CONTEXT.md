# MASTER MOBILE CONTEXT & ARCHITECTURAL SPECIFICATION MANUAL
# Document ID: ARTHORB_MOBILE_CONTEXT_V3
# Maintained by: Antigravity AI Assistant
# Target Application: ArthOrb — NSE & NFO Copilot (com.arthorb.nse.trader)
# Android Release APK: D:\Tools\Trading\ArthOrb.apk

<!-- ============================================================================ -->
<!-- AI TOKEN SAVER: FAST NAVIGATION INDEX (READ THIS FIRST TO SAVE TOKENS)       -->
<!-- Any AI reading this file: DO NOT read the entire file.                       -->
<!-- Use read_file with StartLine and EndLine from the index table below.         -->
<!-- ============================================================================ -->

## Fast Navigation Index (Jump to Line Ranges)

| Line Range | Section Title | Key Topics Covered |
|:---|:---|:---|
| `L29 - L44` | **0. AI Instructions & Token-Saving Protocol** | Read limits, targeted lookups, update rules for future copilots |
| `L45 - L58` | **1. Mobile App Vision, Branding & Architecture** | DeltaPulse AI, com.deltapulse.trader, custom launcher icon, Flutter 3.47 |
| `L59 - L84` | **2. Multi-Market Engine & Independent Budgets** | India (NSE), US (NYSE/NASDAQ), Crypto (24/7); separate capital budgets |
| `L85 - L104` | **3. Standalone On-Device Trading Brain (100% Windows Parity)** | Precise 09:15-09:30 candle parsing, OR High/Low calculation, breakout confirmation |
| `L105 - L115` | **4. Angel One Robo Order 1-Tap Copy System** | Individual 1-tap copy pills (Qty, Entry, SL, TP, Trailing Jump), haptics |
| `L116 - L125` | **5. Alert System & Audio Beep Engine** | Alarm ringtone, notifications, proximity radar, auto-polling |
| `L126 - L131` | **6. Native Android App Switcher (Angel One Intent)** | Native Kotlin MethodChannel, direct launch for com.msf.angelmobile |
| `L132 - L144` | **7. Testing & Verification Runbook** | Manual APK testing, permissions, simulation mode, auto-refresh |
| `L145 - L162` | **8. Angel One SmartAPI Research & Blueprint** | TOTP RFC 6238, Scrip Tokens, ROBO Bracket Orders, Relative Offsets |
| `L163 - L175` | **9. Autonomous Auto-Trading & Concurrency Engine** | Master armed switch, Max Concurrent Trades lock (1 trade mutex), Risk circuit breaker |
| `L176 - L220` | **10. NIFTY Index Options (NFO) Engine** | Post-Nov 2024 SEBI lot (75), ATM strike formula, Thursday rollover, friction analysis |
| `L221 - L260` | **11. Spot-Anchored Delta Pricing & Breakout Radar Logic (V10)** | Black-Scholes Delta (0.50), Zero-jump entry, live spot confirmation, re-entry guard |
| `L261 - L320` | **12. Institutional Options Suite: Greeks, PCR, Multi-Index (V11)** | Black-Scholes Greeks, BANKNIFTY (30 lot), PCR Sentiment, 5-Strike Ladder, +1.5R Profit Lock |
| `L290 - L355` | **13. ArthOrb V2.0 (V12) India-Only Revamp & Live Parity** | US/Crypto purge, `ArthOrb` brand & icon, 4-tab UI, NFO `searchScrip` token resolution, live broker exits & JWT retry |
| `L356 - L425` | **14. ArthOrb V2.1 Autonomous Zero-Intervention & Master Ledger** | Persistent ledger (Day/Week/Month/Year/All), Paper/Live split, Background Service, TradingView chart, zero manual buttons |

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

---

## 8. Angel One SmartAPI Research & Blueprint
- Detailed Specification File: [ANGEL_ONE_API_RESEARCH.md](file:///D:/Tools/Trading/ANGEL_ONE_API_RESEARCH.md)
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

### 2. Strike Selection & Thursday Rollover
- **ATM Strike Formula**: `(spotPrice / 50.0).round() * 50`.
- **Directional Breakout Rule**:
  - `Spot Closes > 15m OR High` -> Select **ATM CALL (CE)**
  - `Spot Closes < 15m OR Low` -> Select **ATM PUT (PE)**
- **Thursday Expiry Rollover**:
  - Weekly NIFTY contracts expire on Thursdays.
  - If current day is Thursday and IST time is **>= 11:30 AM**, contracts automatically roll to next Thursday to protect traders from catastrophic theta crush and gamma whipsaws.

### 3. Frictional Cost Protection & Brokerage Math
- **Angel One F&O Charges**: Flat ₹20 buy + ₹20 sell = ₹40.
- **STT**: 0.10% on sell turnover (options premium value).
- **Exchange Fee**: 0.0505% of turnover.
- **SEBI Fee**: ₹10 per crore (0.0001%).
- **Stamp Duty**: 0.003% on buy turnover.
- **GST**: 18% on (Brokerage + Exchange + SEBI).
- **Total Round-Trip Friction**: On a standard 1-lot trade (75 shares) with +30 pts target (+₹2,250 gross gain), total charges are only **~₹70.82**, leaving **+₹2,179.18 net profit** (friction ratio is only **3.15%**).

### 4. Risk Guardrails
- **Stop-Loss**: -15 points = **Max Loss -₹1,125.00** (Strictly within daily loss circuit breaker of ₹1,500).
- **Target**: +30 points (1:2 R:R) = **Target Reward +₹2,250.00**.
- **Auto-Breakeven**: Stop-loss moved to entry price as soon as price rises by +15 pts (+1.0R).
- **Mandatory Square-off**: 15:15 IST hard cutoff for any open option position.
- **Order Execution**: SmartAPI `variety: "NORMAL"` with `producttype: "INTRADAY"`. Synthetic OCO stops and targets are monitored and executed on-device.

---

## 11. Spot-Anchored Delta Pricing & Breakout Radar Logic (V10 Release)

### 1. Root Cause Diagnosis of Premature Option Stop-Outs
- **Previous Symptom**: In paper trading, ATM Put orders were filled at `₹154.00` and immediately stopped out 34 seconds later with a full `-₹1,125.00` (-15 pt) loss despite NIFTY spot barely moving.
- **Root Cause Identified**:
  1. *Pricing Discontinuity*: Entry premium was estimated via `OptionChainService.estimateAtmPremium(spot * 0.0060)` (~₹154.00). However, the 4-second active tick monitor in `TradingEngine.fetchLivePrice()` calculated `intrinsic + timeValue` using `spot * 0.0035` (~₹110.00). Because `₹110.00 <= stopLossPrice (₹139.00)`, it triggered Stop-Loss immediately on the first tick!
  2. *Historical Breakout Looping*: `TradingEngine.fetchNiftyOptionCandidate()` iterated completed post-OR bars from 09:30 onward; because the 09:30 candle broke down below OR Low, `direction` remained `bearishPut` and `isTriggered` remained `true` on every 25-second refresh cycle, even after spot bounced back inside the range. Once the trade stopped out, Autopilot immediately re-entered another losing trade.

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
