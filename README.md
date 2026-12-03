# ArthOrb — NSE & NFO Intraday Trading Copilot

> An autonomous, production-grade intraday trading copilot and execution terminal for the
> Indian markets (NSE cash MIS + NFO index options), built with Flutter + a native Kotlin layer,
> and integrated with **Angel One SmartAPI** (REST + SmartStream WebSocket, TOTP 2FA).

**⚠️ Risk disclaimer:** Intraday trading is hazardous. SEBI's own studies show the large majority of
individual F&O traders lose money. This app includes capital-protection gates, but it is software —
it cannot guarantee profits. Use **paper trading** until you have a statistically meaningful,
verified record. Live API order placement additionally requires a registered static IP (see
[COPILOT_CONTEXT.md §9](COPILOT_CONTEXT.md)). No financial advice.

---

## What it does

| Area | Capabilities |
|---|---|
| **Equity ORB radar (NSE MIS)** | 15-minute opening-range breakout scanner, VWAP / EMA-9 / RSI, projected RVOL, gap & OR-width regime filters, index alignment, CPR/PDH-PDL levels, slippage & cost gates |
| **NFO options engine** | NIFTY (65 lot) & BANKNIFTY (30 lot) ATM ladder, Black-Scholes Greeks, IV/theta clock, OI-wall/PCR visualisations (synthetic until a real chain feed is wired), hedged vertical-spread builder with structure validation |
| **Selectivity gates** | 18 evidence-backed gates (close/volume confirmation, RVOL, OR/ATR, gap veto, VWAP σ, CPR regime, time windows, VIX, event/F&O-ban, liquidity, cost, option premium/delta/IV/expiry-day theta) + A+ setup score shown per candidate |
| **Execution hardening** | Limit-only entries, verify-before-trust reconciliation, broker-side SL-M after confirmed fills (re-synced on every trail), freeze-quantity slicing, margin precheck, auth circuit breaker, 9 req/s-aware design |
| **Risk & discipline** | One-trade mutex, per-trade risk sizing, daily loss/profit caps, anti-tilt cooldown, lunch dead-zone, profit retention, max trades/day, forward-test gate (live auto-trading locked until ≥100 qualifying paper trades) |
| **Timing** | Default 15:05 IST proactive square-off with an unbypassable 15:15 IST hard cutoff (CAS-aware: broker cuts equity at 15:10, F&O at 15:20), last new entry 14:00, optional 14:30 force exit |
| **Analytics ledger** | Expectancy, profit factor, R-multiples, max drawdown, streaks, MFE/MAE capture, cost ratio, Sharpe/Sortino, Kelly-capped sizing, tax/statutory CSV export |
| **Ops / UX** | Material 3 dark terminal, live position charts, soundboard + TTS voice copilot with bounded alarms, Android foreground service, home-screen widget, Privacy Shield (₹••••), encrypted-ish local persistence |

---

## Quick start

```powershell
cd D:\Tools\Trading\indian\day-trader-skill-mobile

flutter pub get
flutter analyze            # expect: No issues found!
flutter test               # expect: 200/200 pass
flutter run                # debug on device/emulator
flutter build apk --release
```

Release artifact: `build\app\outputs\flutter-apk\app-release.apk` (~52.8 MB).
Toolchain used: Flutter **3.47.5** / Dart **3.13.4**, Android SDK 36.

**First-run setup:** Settings → enter Angel One API key / client code / MPIN or password / TOTP secret
(stored locally, never hardcoded) → Test Connection → choose execution mode (Alerts-only / Paper
autopilot / Live armed). Tune selectivity & risk under **Settings → PROFIT ENHANCEMENT GATES**.

**Recommended go-live path:** paper autopilot → ≥100 trades with expectancy ≥ +0.15R and profit
factor ≥ 1.3 → static-IP relay or signals-only routing → small live smoke test → scale.

---

## Architecture

```
Flutter UI (Material 3 dark)
   dashboard (4 tabs) · settings · widgets (charts, OI heatmap, options radar, ledger)
        │
TradeSlotManager  ←── the brain: mutex, gates, live order path, 4s monitor, exits, state, persistence
        │                     ▲ SmartStream ticks
TradingEngine (scanner) ─────┘
   ├─ SmartApiMarketDataService  → real LTP (≤50/req) + historical candles (2/s), cached, Yahoo fallback
   ├─ MarketRegimeService        → ATR14, gap, OR/ATR, RVOL, VWAPσ, CPR, time windows
   ├─ TradeEligibility           → 18 gates → score + blocked reasons
   └─ AnalyticsService           → expectancy / PF / DD / MFE-MAE / forward-test gate
        │
AngelApiService (REST) + SmartStreamService (WS)  →  Angel One SmartAPI
        │
Native Android (Kotlin): MainActivity MethodChannel, ToneGenerator soundboard (bounded),
TradingForegroundService, ArthOrbWidgetProvider
```

- **Models:** `TradingConfig` (+ `EnhancementConfig`, 72 gate/execution/analytics settings), `StockCandidate`, `NiftyOptionCandidate`, `ActiveTrade` (P&L + MFE/MAE), `CandleBar`.
- **Invariants:** no hardcoded credentials · single-trade mutex · daily loss/profit caps · anti-tilt · lunch dead-zone · **15:15 IST hard square-off** · 0.05 tick rounding · 65/30 lot multiples · bounded audio · exits never blocked by entry gates.

---

## Documentation map

| Read this | For |
|---|---|
| **[COPILOT_CONTEXT.md](COPILOT_CONTEXT.md)** | **Canonical handoff** — current state, architecture, config, invariants, gotchas, residuals, changelog |
| [AGENTS.md](AGENTS.md) | Hard rules auto-loaded by AI copilots (invariants, verify commands, gotchas) |
| [PROFIT_ENHANCEMENT_ROADMAP.md](PROFIT_ENHANCEMENT_ROADMAP.md) | Research & evidence: real-trader tactics, Dec-2026 market facts, code audit, feasibility, phased plan, implementation status (§12) |
| [MOBILE_CONTEXT.md](MOBILE_CONTEXT.md) | Historical mobile spec manual (V3→V13) — superseded-fact banners at top |
| [ANGEL_ONE_API_RESEARCH.md](ANGEL_ONE_API_RESEARCH.md) | Historical SmartAPI blueprint (V2) + **V3 verified reality check** (rate limits, static IP, reconciliation, implemented client surface) |

---

## Platform constraints you must know

1. **Static IP for order APIs (since 1-Apr-2026):** live order placement from a phone on mobile data is
   rejected by the broker. Options: signals-only mode, home static IP, or a VPS relay. Paper mode works anywhere.
2. **API limits:** orders 9/s (500/min, 1,000/hr), books/positions 1/s, quotes 10/s (≤50 symbols/request),
   candles 2/s; MARKET orders are converted by the broker to MPP LIMIT; no client order ID (only `ordertag`).
3. **Market structure (Dec-2026):** NIFTY lot 65, weekly expiry Tuesday; BANKNIFTY monthly last Tuesday;
   options STT 0.15%, NSE options txn 0.03553%; broker CAS square-off equity 15:10 / F&O 15:20.
4. **Sessions:** SmartAPI JWT expires at midnight IST — daily TOTP re-login; the app has an auth circuit breaker.

---

## Project status

- ✅ Analyzer clean (0 issues), 200/200 tests, release APK builds.
- 🟡 Working tree **uncommitted** (28 modified + 16 new files) — review then commit.
- ⛔ Not shipped yet: static-IP relay, real OI/IV chain feed, NSE holiday master, live-credential payload
  verification, production release signing. See [COPILOT_CONTEXT.md §11](COPILOT_CONTEXT.md).

_Private project — proprietary. Not investment advice._
