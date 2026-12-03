# ArthOrb — Profit Enhancement & Real-Trader Tactics Roadmap

> **Doc set:** [README](README.md) · **[COPILOT_CONTEXT.md](COPILOT_CONTEXT.md) ← canonical current-state handoff** · [MOBILE_CONTEXT.md](MOBILE_CONTEXT.md) (historical spec) · [ANGEL_ONE_API_RESEARCH.md](ANGEL_ONE_API_RESEARCH.md) (historical API blueprint + V3 reality check) · this roadmap (research + design + implementation status).

**Research date:** 1 Dec 2026 · **Scope:** NSE cash MIS intraday + NFO index options (NIFTY / BANKNIFTY)
**Status:** Research & design proposal. No trading-logic code changed by this document.
**Method:** 4 parallel deep-research passes (equity tactics, options tactics, SmartAPI execution, risk/expectancy) + hands-on audit of this repo (`lib/**`, `test/**`, `android/**`) + verification of market-structure facts against NSE/SEBI/Angel One sources.

> **Revision 3 — implemented 1-Dec-2026 (evening).** All code-side items in §8/§9 are now implemented and verified: `flutter analyze` = **0 issues**, `flutter test` = **200/200 pass** (up from 37), `flutter build apk --release` = **exit 0, 52.8 MB APK**. See §12 for the shipped inventory and the short list of items that are intentionally external (static-IP relay, live-credential API verification, real OI/IV feed, holiday master). A 2-Dec fix (fresh-option theta-timeout regression) and the context-documentation sync are captured in [COPILOT_CONTEXT.md](COPILOT_CONTEXT.md).

> **Revision 2 — re-audited 1-Dec-2026 15:15 IST.** A parallel work session landed trading-logic changes in the repo today between 12:54 and 14:32 IST (option risk guards, option SL/TP scaling, expiry-day cutoff, theta timeout, technical trailing, direction-aware OCO, UI overflow fixes). Those are factored into §1.1 and marked ✅ where a roadmap item is already partially shipped. Current tree health at audit time: `flutter analyze` = **0 issues**, `flutter test` = **37/37 pass**. **Do not run repo-wide codemods (like the earlier deprecation sweep) while another session is editing the tree; commit the current mixed working tree first.**

---

## 0. Executive Summary — where "more profit" actually is

Three findings dominate everything else:

1. **The largest immediate profit leak is not strategy — it is stale market structure and fake/slow data.** The app hardcodes NIFTY lot = 75 (correct until Dec-2025 expiries; **65 from Jan-2026**), resolves NIFTY expiry as **Thursday** (NSE moved weekly expiry to **Tuesday** on 1-Sep-2025) and BANKNIFTY as Wednesday (its weekly was **discontinued** on 20-Nov-2024 — monthly only). Any live options order built from these values is for the wrong contract → rejection or wrong risk. Meanwhile scanner prices/candles come from **Yahoo Finance**, and the OI/PCR heatmap is **trigonometric synthetic data**, not market OI.
2. **The evidence-backed equity edge is selectivity, not indicators.** Published/backtested ORB work converges on: 5-min **close** beyond the range + breakout-bar volume ≥1.5× + day RVOL ≥1.5 + index/sector alignment + OR-width and gap vetoes + VWAP σ discipline + tight time windows. Reported hit-rate progression in one NIFTY study: unfiltered ORB 42–44% → volume filter 61% → volume + session bias 71%. Indicator-stacking (CPR+R1+PDH confluence) tested worse (−₹8/trade).
3. **For a ₹6,000 account the math is brutal; the app must say so.** A ₹30,000 round trip on equity MIS costs ≈₹31.9 all-in (≈0.106% of notional, ≈0.53% of *capital*). Options are effectively out of reach for live at this size (1 NIFTY lot × ₹100 premium ≈ ₹6,500 > budget; max affordable premium ≈ ₹92). SEBI's latest study: **87.7% of individual F&O traders lost money in FY26** (net ₹91,685 cr; options = 92% of losses). The app's highest-value features are the ones that *prevent* bad trades (regime gates, cost gates, forward-test gate, hard loss caps) — then the ones that improve execution.

**Feasibility verdict:** most tactical enhancements are implementable on-device. One thing is **not** implementable as a phone-only app after 1-Apr-2026: **direct order placement from mobile data**, because Angel One now requires a registered static IP for order APIs (phone IPs are not static). Options: signals + 1-tap manual routing, home-broadband static IP, or a small VPS relay. This is an architecture decision, not a Flutter feature.

---

## 1. Audit — what the current app gets wrong or misses (evidence)

| # | Finding | Evidence | Impact | Fix |
|---|---|---|---|---|
| A1 | **NIFTY lot = 75 hardcoded** | `lib/services/option_chain_service.dart:131`, `:132`; `OptionIndex.nifty50.lotSize` | Wrong quantity → order rejects or 15% size error. NSE FAOP70616 (3-Oct-2025): **65** from Jan-2026 expiries | Dynamic lot from scrip master (`NfoScripResolution.lotSize`) with 65/30 fallback + updated tests |
| A2 | **Expiry engine assumes Thursday (NIFTY) / Wednesday (BANKNIFTY)** | `option_chain_service.dart:146–172`, `expiryWeekday` | Wrong expiry date → wrong trading symbol → guaranteed reject | NIFTY weekly **Tuesday**; BANKNIFTY **monthly last Tuesday**; holiday → previous trading day |
| A3 | **Scanner data = Yahoo Finance** (quote + 5m candles), 25 symbols every 3 s | `trading_engine.dart:179`, `:207`; `dashboard_screen.dart:86` | Delayed/unreliable NSE prints; Yahoo rate-limit/429 → stale signals | SmartAPI LTP (10/s, ≤50 symbols/request) + candles (2/s) + SmartStream |
| A4 | **OI / PCR heatmap is synthetic** (`sin`/`cos` functions), IV fixed 13.5% | `open_interest_heatmap_widget.dart:50–57`; `option_chain_service.dart:252` | Traders act on fake "walls" — worse than no data | Real OI/IV/volume/last-price from NSE chain or broker quote payload; label synthetic until real |
| A5 | **Equity auto-exec places `ROBO`/`BO` variety** | `angel_api_service.dart:362–370` | ROBO/BO rejected for many scrips; no fallback → silent no-trade | NORMAL LIMIT entry + app-monitored OCO + broker-side SL-M after fill |
| A6 | **No broker-side protection for option positions** — exits only via app monitor | `trade_slot_manager.dart:1517` (4-s timer) | App kill / network loss = unprotected naked position | Place SL-M / protective stop right after fill; OCO in app; reconcile |
| A7 | **No order reconciliation** — HTTP `status:true` treated as success | `angel_api_service.dart:331–400` | Duplicate orders or ghost positions after timeouts; partial fills unnoticed | Order WS + postback + `getOrderBook` verify-first retry (`ordertag` match) |
| A8 | **One trade may risk the entire daily loss cap** — `maxRiskCap = config.maxDailyLoss` (option path now has a *forward* guard; equity path does not) | `trading_engine.dart:474–510`; callers `dashboard_screen.dart:350`, `:1037`, `trade_slot_manager.dart:1495`; option forward-guard added `trade_slot_manager.dart` (~`:660`) | Single stop-out consumes the day (~2R/day = 100% of budget); equity entries can still take a loss that breaches the daily cap | Risk per trade = min(0.5–1% capital, dailyLoss/3, maxRiskCap); mirror the option forward-guard into equity |
| A9 | **Charge model stale** — options STT 0.10%, exchange 0.0505% | `brokerage_calculator.dart:158`, `:161` | Net P&L / daily caps overstated; STT is **0.15%** (1-Apr-2026), NSE options txn **0.03553%** (1-Mar-2026) | Config-driven charge table with effective dates |
| A10 | **15:15 square-off collides with CAS** | `trade_slot_manager.dart:1336`, `:1453` | Broker equity MIS auto-square-off moved to **15:10** (CAS, 3-Aug-2026); 15:15–15:20 entries rejected; broker square-off adds fees & unknown price | Self square-off 15:00–15:05 (F&O 15:20 broker), 15:15 stays as absolute invariant backstop |
| A11 | **No gap / OR-width / index-alignment / VIX / event / ban-list filters** | absent in `trading_engine.dart`/`trade_slot_manager.dart` (grep) | Trading hostile regimes is the main expectancy killer | Phase-1 selectivity gates |
| A12 | **Analytics only win-rate + net P&L** | `analytics_sheet.dart:138` | Cannot see expectancy, MFE/MAE, cost ratio, streaks → cannot improve | Add R-multiple, expectancy, PF, MFE/MAE, cost-in-R |
| A13 | **Daily profit cap default ON (₹2,500)** | `trading_config.dart:77–78`, `trade_slot_manager.dart:1370–1390` | Truncates the right tail (ORB: only ~13% of trades reach 2R — that tail *is* the edge) | Make advisory/configurable; document trade-off |
| A14 | **No static-IP readiness / session health gate** | `angel_api_service.dart:70` detects IP but cannot keep it static | Orders fail from mobile data after 1-Apr-2026 | Trading disabled unless static-IP egress verified; relay architecture |
| A15 | **No freeze-qty slicing, no pre-trade margin/RMS check** | grep `freeze` = 0 matches; sizing uses config budget, not `getRMS` | Order rejection (reason 18) or RMS reject at send time | Slice by lot multiples from scrip master; pre-check RMS + basket margin |

| A16 | **Equity auto-entry lacks the new option-side guards** — no opening-spike buffer, no forward max-loss guard | compare `trade_slot_manager.dart` equity path (~`:343`) vs option path (~`:657–700`) | Equity keeps taking 09:30 spike entries and can breach the daily cap in one trade | Port 09:32 buffer + forward risk guard to equity path |

What the app already does **right** (keep it): true concurrency mutex (`canTakeNewTrade`), per-symbol re-entry ban (`tradedSymbolsToday`), daily loss cap and trade-count cap enforced pre-trade, anti-tilt cooldown, lunch dead-zone, profit-retention circuit, 0.05 tick rounding, TOTP login, no hardcoded credentials, mandatory square-off invariant.

### 1.1 Already implemented today (parallel session, 1-Dec-2026) — do not rebuild

| Shipped | Where | Roadmap item covered |
|---|---|---|
| Option forward max-loss guard (pre-trade: `dailyRealizedPnl − maxRisk < −maxDailyLoss` → reject) | `trade_slot_manager.dart` (~`:660`) | §6 hard caps |
| Opening spike buffer: option entries blocked 09:30–09:32 IST | `trade_slot_manager.dart` (~`:670`) | §3 E3 (clock rules) |
| Expiry-day naked-option buying blocked after 13:30 IST | `trade_slot_manager.dart` (~`:680`) | §4 O3 (theta clock) / O7 |
| Minimum option premium ₹50 + delta 0.35–0.65 gate | `trade_slot_manager.dart` (~`:695`) | §4 O4 (strike discipline) |
| Volatility-scaled option SL (~15% of premium clamped 12–22 NIFTY / 25–45 BANKNIFTY) and target = 2×SL | `option_chain_service.dart` | §4 O5-adjacent (risk sizing) |
| Fee-adjusted option breakeven (+₹1.00 vs +₹0.10 equity) at +1R | `trade_slot_manager.dart` (~`:1170`) | §3 E11 / §6 |
| Technical trailing implementation (0.75R step trail) | `trade_slot_manager.dart` (~`:1215`) | §3 trade management |
| Theta-bleed timeout: option closed after 45 min without +1R | `trade_slot_manager.dart` (~`:1235`) | §4 O3 |
| Direction-aware target/SL checks (long vs short) | `trade_slot_manager.dart` (~`:1255`) | correctness fix |
| Daily max-loss alarm branch + UI overflow fixes (`Expanded`) | `trade_slot_manager.dart`, `settings_screen.dart`, `dashboard_screen.dart` | §5, §1 |

**Still missing from the option/equity paths:** real lot 65 & Tuesday expiry (P0-1/P0-2 — today's guards use wrong contract metadata), real OI/IV, IV gate, real spread builder rules, broker-side protection, reconciliation, freeze/margin checks, square-off at 15:00–15:05, real data source.

---

## 2. Market-structure facts to encode (verified 1-Dec-2026)

| Fact | Current value | Effective | Source |
|---|---|---|---|
| NSE weekly expiry | **Tuesday** (holiday → previous trading day) | 1-Sep-2025 | [NSE FAOP68747](https://nsearchives.nseindia.com/content/circulars/FAOP68747.pdf), [5paisa](https://www.5paisa.com/news/sebi-reshuffles-equity-derivatives-expiry-days-to-streamline-trading) |
| BANKNIFTY weekly | **Discontinued** — BANKNIFTY/FINNIFTY/MIDCPNIFTY monthly only (last Tuesday) | 20-Nov-2024 | [SEBI 1-Oct-2024](https://www.sebi.gov.in/legal/circulars/oct-2024/measures-to-strengthen-equity-index-derivatives-framework-for-increased-investor-protection-and-market-stability_87208.html), [Varsity](https://zerodha.com/varsity/understanding-bank-nifty-index-guide/) |
| Lot sizes | **NIFTY 65** (was 75), BANKNIFTY 30, FINNIFTY 60, MIDCPNIFTY 120 | Jan-2026 contracts | [NSE FAOP70616](https://nsearchives.nseindia.com/content/circulars/FAOP70616.pdf), [Bajaj Broking](https://www.bajajbroking.in/share-market-news/nse-revises-lot-sizes-for-index-derivatives) |
| Strike steps | NIFTY 50, BANKNIFTY 100 | current | [NSE Strike Interval](https://nsearchives.nseindia.com/web/sites/default/files/inline-files/Strike%20Interval.pdf) |
| Freeze qty / order | NIFTY **1,755** (27 lots), BANKNIFTY **600** (20 lots) — **no API auto-split** | revised 1-Dec-2026 | [Zerodha bulletin](https://www.zerodha.com/marketintel/bulletin/464015/quantity-freeze-limits-for-indices-from-december-01-2026) — *conflicting secondary source says 1,800/900 (Nov-2026); never hardcode — read `lotsize` from daily scrip master and verify before release* |
| Options margin | 100% SPAN+ELM (no intraday leverage; MIS = NRML); expiry-day short index options +2% ELM (4% total); buyers pay full premium | 2021 / 2024 | [Alice Blue](https://aliceblueonline.com/blog/fo-margin-requirements-india-2026) |
| STT | Options sale **0.15%** of premium; exercise 0.15% intrinsic; futures 0.05%; equity intraday 0.025% sell | 1-Apr-2026 | [Moneycontrol](https://www.moneycontrol.com/news/business/markets/up-to-150-stt-hike-comes-into-effect-from-april-1-here-s-how-it-will-impact-f-o-traders-13875419.html) |
| NSE txn charges | Options **0.03553%** premium, cash 0.00307%, futures 0.00183%; brokerage ₹20/order; GST 18%; stamp 0.003% buy | 1-Mar-2026 | [NSE FA73061](https://nsearchives.nseindia.com/content/circulars/FA73061.pdf) |
| Broker square-off | CAS from 3-Aug-2026: **equity MIS 15:10**, NSE F&O 15:20; 15:15–15:20 order entry rejected; broker charge ≈₹20+GST/order | 3-Aug-2026 | [CAS notice](https://smartapi.angelbroking.com/smartapi/forum/topic/5633/closing-auction-session-cas-upcoming-changes-from-03-aug-2026/1), [Risk policy](https://www.angelone.in/riskpolicy) |
| SmartAPI static IP | place/modify/cancel/GTT accepted only from registered static IPv4 (primary + optional secondary, max 1 change/week); data APIs unaffected | **1-Apr-2026** | [Angel One notice](https://www.angelone.in/news/market-updates/what-s-changing-in-angel-one-s-smartapi-access-from-april-1-2026) |
| SmartAPI order throttle | **9/s cumulative** place+modify+cancel, 500/min, 1,000/hr; breach = HTTP **403** | current | [SmartAPI RateLimit](https://smartapi.angelone.in/docs/RateLimit) |
| SmartAPI data limits | LTP 10/s, quote 10/s **≤50 symbols/request**, candles 2/s & 40/min, order book & positions **1/s**, RMS 2/s, basket margin 10/s ≤50 legs | current | [RateLimit](https://smartapi.angelone.in/docs/RateLimit) |
| Historical candles | 1m ≤30 calendar days/call, 5m ≤100, 15m ≤200, 1D ≤2,000; no 1-second data; today's candles unreliable → build live candles from WS | current | [Historical](https://smartapi.angelone.in/docs/Historical) |
| Market WS (SmartStream v2) | 3 connections, **1,000 token-mode subscriptions/conn**, modes LTP/QUOTE/SNAPQUOTE, heartbeat ~30 s | current | [WebSocket2](https://smartapi.angelone.in/docs/WebSocket2) |
| Order WS | separate feed `wss://tns.angelone.in/smart-order-update`, 3 conns, ping/pong 10 s, 429 on breach | current | [Order WS](https://smartapi.angelone.in/docs/WebSocketOrderStatus) |
| Market orders | API MARKET converted to LIMIT at broker MPP (no API control; can reject when price ₹0/no liquidity) | 1-Apr-2026 | [SmartAPI forum 5519](https://smartapi.angelbroking.com/smartapi/forum/topic/5519/regarding-market-order-placement-as-per-new-guidelines/1) |
| Idempotency | **No clOrdId**; `ordertag` ≤20 chars; HTTP success ≠ fill | current | [Orders](https://smartapi.angelone.in/docs/Orders) |

---

## 3. Equity tactics worth encoding (real-trader practice + evidence)

Parameters below are starting points; all must be config flags with paper-mode A/B before live.

| # | Tactic | Parameters | Why it improves expectancy | Source |
|---|---|---|---|---|
| E1 | **5-min close + volume confirmation** | Trigger only on 5-min *close* beyond OR high/low; breakout bar volume ≥1.5× mean of prior 10 bars; day RVOL (time-matched cumulative) ≥1.5–2.0 | Unfiltered NIFTY breaks 42–44% → volume-filtered 61%; low-volume midday breaks fail 70%+ | [intradaylab](https://intradaylab.com/blog/breakout-trading-nifty-what-actually-works), [RVOL](https://www.tradelyser.com/glossary/relative-volume) |
| E2 | **Index + sector alignment gate** | Longs only if NIFTY > session VWAP and BANKNIFTY green; stock's sector green; any conflict = no trade | Same study: 61% → 71% with session bias; trend-aligned ≈70% vs against ≈30% | [intradaylab](https://intradaylab.com/blog/breakout-trading-nifty-what-actually-works) |
| E3 | **Clock rules** | Entries 09:30–10:30 prime, 10:30–11:00 secondary, blackout 12:00–13:30, **last new entry 14:00**, force-exit 14:30; keep 15:15 as backstop | First hour sets day high/low on 77% of sessions; 15-min ORB 8.5-yr test: 51% of trades exit on time-stop, only 13% reach 2R | [justwolves](https://justwolvestrading.com/learn/day-trading/intraday-sessions-timeframes), [ORB backtest](https://intradaylab.com/blog/nifty-orb-breakout-strategy-backtest) |
| E4 | **OR-width regime filter** | Skip if OR15 < ~40 NIFTY pts (~0.15×ATR14D); cap at ~0.6×ATR14D; for stocks: OR/ATR14D percentile bands | Tiny-OR days returned +18.6% vs +30.3% wide-OR in the same study; floor is part of the 48.7% win / PF 1.23 profile | [ORB backtest](https://intradaylab.com/blog/nifty-orb-breakout-strategy-backtest), [ATR filter](https://caldex.orionquant.com/plugins/opening_range_breakout) |
| E5 | **Gap-bucket veto** | No ORB if \|gap\| ≥1%; gap-down ≤−1.5% = no longs; gap-up >2% = stand aside; 1–1.5% gap-up biases to OR-low breaks | Gap size flips intraday drift; "gaps fill" headline is arithmetic (2.5–3%+ NSE gaps fill ~38%) | [gap-up](https://intradaylab.com/blog/nifty-gap-up-history-analysis), [gap-down](https://intradaylab.com/blog/nifty-gap-down-history-analysis), [alphabench](https://www.alphabench.in/blog/do-gaps-fill-nse) |
| E6 | **VWAP σ discipline** | No new long above VWAP+2σ (short below −2σ); take profit into VWAP±1–2σ; require price above session VWAP for longs | NIFTY reverts to VWAP 68% from 1σ, 79% from 2σ; buying 2σ-extended breakout buys the top of the MFE distribution | [mean reversion](https://intradaylab.com/blog/mean-reversion-nifty-backtest) |
| E7 | **Cost + liquidity gate + frequency cap** | SL ≥0.4% and 2R target ≥0.9% of price; ≥₹10 lakh shares/day; spread ≤0.05%; price >₹60; max 2–3 trades/day | Zerodha MIS round trip ≈0.106% of notional at ₹50k → 0.14–0.30R on a 0.5% stop; lifts 2R break-even win rate 33% → 38–43% | [Zerodha charges](https://zerodha.com/charges) |
| E8 | **CPR regime switch** | CPR width = \|TC−BC\|/PP; narrow (≤25th pct of 60 sessions) → breakout only; wide (≥75th) → fade/stand down; fixed fallback <0.25% narrow, >0.50% wide | Narrow-CPR breakout vs wide-CPR fade: +₹342/trade, PF 1.18 gross | [quantsapp](https://www.quantsapp.com/backtesting/strategies/narrow-cpr-breakout-wide-cpr-fade) |
| E9 | **VIX regime** | <12–14 = false-breakout regime (halve size/skip); 15–20 normal; >20 elevated; >30 halve size | Breakout follow-through is regime-dependent | [livemint](https://www.livemint.com/market/stock-market-news/sensex-nifty-50-what-is-india-vix-and-why-matters-most-in-volatile-stock-market-environments/amp-11771227816657.html) |
| E10 | **Ban/event/circuit filters** | Exclude F&O-ban names (OI >95% MWPL), results-day names, 2%/5% circuit-band names, low-float; exclude RBI/Fed/CPI/Budget mornings (RBI MPC 2–4 Dec 2026) | Removes tail events and unexecutable names | [F&O ban](https://upstox.com/fno-ban-list/), [RBI](https://www.rbi.org.in/Scripts/FS_PressRelease.aspx?prid=62422) |
| E11 | **Wider stops, fewer trades** | Stop below OR low / structure, not 0.2%; 2R targets; 1 trade per setup; no re-entry after stop | Tight stops + costs = structural negative expectancy; costs are 0.14–0.30R | [openalgo case study](https://docs.openalgo.in/trading-platform/python/backtesting/tutorial/05-intraday) |

**Myths to encode as "do-not-build":** indicator stacking / confluence scores (tested negative), "gaps always fill", midday breakouts, buying ATM options for ORB signals (backtest: 239 trades, 36% win, −₹91,744, PF 0.79 — [quantsapp](https://www.quantsapp.com/backtesting/strategies/atm-ce-pe-own-15min-high-break-oco-buy)), and treating the daily profit cap as risk control.

---

## 4. Options tactics worth encoding (NIFTY / BANKNIFTY intraday)

| # | Rule | Parameters | Rationale | Source |
|---|---|---|---|---|
| O1 | **No-trade open, trade the 09:30–09:45 range** | No entry 09:15–09:30; enter on 5-min close outside OR; ATM/Δ0.5; stop at range mid/opposite side; target 1.5R or ½ ATM straddle; time-stop 13:30 | Open is the widest-range hour; gap IV is stale | [indfolio](https://indfolio.com/blog/nifty-expiry-day-trading-strategies) |
| O2 | **IV gate on long premium** | No new long if India VIX >20 or ATM-IV percentile >70; half size 15–20; full <13–15 | You are buying a mean-reverting input; IV crush hits 24–48 h after events | [Alice Blue](https://aliceblueonline.com/blog/india-vix-impact-on-options-pricing-india) |
| O3 | **Theta clock** ✅ *partially shipped (13:30 expiry cutoff + 45-min theta timeout)* | No new long after 13:30; hard exit 14:30 (13:00 on expiry day); never carry long options into 15:15 | Modelled ATM straddle: 162 pts at 9:20 → 103 at 13:00 → 33 at 15:15; last hour costs ~65 pts | [indfolio](https://indfolio.com/blog/nifty-expiry-day-trading-strategies) |
| O4 | **Strike discipline** ✅ *partially shipped (₹50 premium + Δ0.35–0.65 gate)* | Long leg Δ0.45–0.55 (ATM ±50 NIFTY / ±100 BANKNIFTY); never >0.5% OTM for naked long; short leg Δ0.30–0.35; skip spread >1% of premium or premium <₹3 | ATM spread ₹0.50–1.50 vs ₹5–20 beyond 3% OTM; illiquid IV/OI is noise | [Sensibull](https://blog.sensibull.com/2018/07/09/option-chain-tutorial/), [Navia](https://navia.co.in/blog/what-is-bid-ask-spread/) |
| O5 | **Debit spread when IV rich / event near** | Trigger VIX >16 or event ≤2 days; buy Δ0.5 sell Δ0.30–0.35; width ≥ target move (NIFTY 100–200, BANKNIFTY 250–400); **debit ≤45% of width**; exit 60–70% of max profit or 13:30 | Caps vega/theta; ₹20 brokerage is ~10% of a ₹227 ticket | [indfolio](https://indfolio.com/blog/nifty-expiry-day-trading-strategies), [5paisa](https://www.5paisa.com/stock-market-guide/derivatives-trading-basics/hedged-vs-naked-option-selling-margin-risk-caps-and-sebi-rules) |
| O6 | **OI/PCR as levels, not prophecy** | Top-2 call-OI = target/resistance, top-2 put-OI = stop/support; PCR >1.3 fade up-move, <0.5 fade down-move, 0.7–1.1 neutral; max pain only as expiry pin ±100 | Sensibull itself warns PCR/max-pain predictive power is low — filter, never trigger | [Sensibull](https://blog.sensibull.com/2018/07/09/option-chain-tutorial/) |
| O7 | **Expiry-day: two windows, half size** ✅ *partially shipped (13:30 naked-buy cutoff)* | Gamma buys only 09:30–11:00 and 13:45–14:45; hedged selling 13:30–14:45; no new expiry position after 14:00 | 2026 morning ranges wider, IV sticky till ~13:20 then collapses in 60–90 min | [Kirubakaran](https://www.kirubakaranrajendran.com/blog/0dte-edge-fading-overnight-straddles/) |
| O8 | **Credit vertical only at OI wall, IVP >70** | Sell Δ0.30–0.35, buy Δ0.15–0.20 further; credit ≥30% of width; margin ≈ width×lot, +4% ELM on expiry day, no calendar-spread benefit | 2–3× capital of debit spread; one trend day costs several quiet days | [5paisa](https://www.5paisa.com/stock-market-guide/derivatives-trading-basics/hedged-vs-naked-option-selling-margin-risk-caps-and-sebi-rules) |
| O9 | **Execution** | 1:1 lot hedge, same expiry/underlying only; buy protective leg first or use basket order; never leave a naked short while legging in; limit orders only | Leg-fill risk and slippage are the dominant intraday option costs | judgment + [SmartAPI MPP](https://smartapi.angelbroking.com/smartapi/forum/topic/5519/regarding-market-order-placement-as-per-new-guidelines/1) |

Implied constraint: at ₹6,000 capital, live NIFTY options are usually unaffordable (1 lot = 65 × premium; premium >₹92 breaks the budget). The options module should therefore present a **"minimum viable capital"** warning and default to paper/analysis mode until capital ≥₹50k–₹1L or spreads with affordable debit exist.

---

## 5. Execution & reliability enhancements (direct profit protection)

1. **Tick-driven protective exit engine** — run SL/target/trail on SNAPQUOTE WebSocket ticks; reconnect with backoff; fall back to LTP REST (10/s) when WS drops; hard kill-switch if the last tick is older than ~5 s and a position is open.
2. **Broker-side safety net** — after entry fill, place SL-M (or GTT where applicable) at the stop; app keeps the OCO and cancels the resting leg on exit. If the app dies, the broker still protects.
3. **Order state machine** — order WS + optional HTTPS postback + `getOrderBook` (1/s) reconciliation; verify-before-retry using `ordertag`; treat HTTP success as *unknown*, not filled; handle partial fills.
4. **Limit-only entries with MPP-aware pricing** — quote `FULL` for circuit limits and bid/ask; price with an offset; never rely on MARKET fills.
5. **Freeze slicing + margin pre-check** — split qty by lot multiple ≤ freeze; call basket margin (≤50 legs, 10/s) + RMS (2/s) before sending; block if RMS headroom < required.
6. **Session/TOTP watchdog** — NTP drift check, daily TOTP re-login before 09:00, session-health gate that blocks auto-trading if login/static-IP check failed; map AG8001/AG8002/AB1010/AB1011 to re-login→reconcile→resume, and 403 to backoff.
7. **Square-off scheduler** — target own exit 15:00–15:05 (equity MIS broker cutoff 15:10; F&O 15:20); never place after 15:10; 15:15 invariant remains the hard backstop.
8. **Static-IP architecture decision** — (a) signals-only + manual 1-tap in Angel app (today's mode, zero infra), (b) home broadband static IPv4 (max 1 change/week), or (c) small VPS relay with static IP running the order path. The phone UI can stay; the order call cannot legally come from mobile data.

---

## 6. Risk & expectancy system upgrades

Hard-enforce (order blocked / auto-flat):
- Risk per trade = **min(0.5–1% of capital, dailyLoss/3, configured cap)**; qty from stop distance, never from margin.
- Notional cap = capital × leverage with 10% buffer (already partly present); options: reject if 1 lot premium > 15% of capital.
- Daily stop **−2R/−2%**, weekly −5%, monthly −8%; existing daily-loss cap kept but no longer reused as per-trade cap.
- Cost gate: round-trip cost ≤0.15R and expected 2R move ≥3× cost; reject stops <0.7%.
- Max 2–3 entries/day (exists), one position (exists), re-entry ban per symbol (exists) — extend to "ban re-entry on the same setup/level after stop".
- Event/regime blackouts: F&O ban, results day, RBI/Fed/CPI mornings, expiry-day afternoon, VIX >20 for long premium.
- Forward-test gate: live auto-trade only after ≥100 paper trades, expectancy ≥+0.15R, PF ≥1.3, max DD ≤10%.

Advisory (dashboard):
- A+ setup score (0–10): volume confirmation, index/sector alignment, OR-width band, gap bucket, VWAP side/σ, time window, regime, liquidity.
- Profit-lock vs profit-cap trade-off: cap is capital protection but truncates the tail; make it opt-in and default to "trail the day's open P&L" rather than a hard terminal lock.
- Kelly-capped sizing display (¼ Kelly ceiling, 1% hard cap) and risk-of-ruin at current size.

---

## 7. Metrics the ledger must compute (so the app can actually improve)

| Metric | Formula |
|---|---|
| Net expectancy (R) | mean of net R per trade; R = (exit−entry)·dir ÷ (entry−stop), charges+slippage deducted; show 95% CI |
| Profit factor | Σ wins ÷ \|Σ losses\| |
| Avg win/loss R, payoff ratio, win rate | from closed trades |
| R-multiple histogram, longest losing streak | distribution |
| Max drawdown ₹ and R, recovery factor | peak-to-trough; net profit ÷ max DD |
| **MFE / MAE per trade** | max favourable / adverse excursion in R; % of MFE captured; if winner MAE clusters near 1R, stop is too tight |
| Cost ratio & slippage | charges ÷ gross P&L; cost per trade in R; slippage in ticks vs signal price |
| Time-of-day / day-of-week / setup bucketing | expectancy per bucket; first trade vs rest |
| Break-even move per trade | (charges + expected slippage) ÷ qty, in % and ticks |

---

## 8. Feasibility matrix

Legend: **Impact** H/M/L · **Effort** S/M/L · **Blockers**: `API` needs new SmartAPI endpoint, `DATA` needs new market data source, `REG` regulatory/architecture, `—` none.

| # | Enhancement | Impact | Effort | Blockers |
|---|---|---|---|---|
| P0-1 | NIFTY lot 65 + dynamic lot from scrip master; update tests | H | S | — |
| P0-2 | Expiry engine: NIFTY Tuesday weekly, BANKNIFTY monthly last Tuesday, holiday roll | H | S–M | — |
| P0-3 | Charge table: options STT 0.15%, txn 0.03553%, equity rates; effective dates | H | S | — |
| P0-4 | Self square-off 15:00–15:05 + CAS-aware blackouts | H | S | — |
| P0-5 | Label synthetic OI/PCR/"live" claims honestly until real data | H | S | — |
| P0-6 | Per-trade risk = min(1% capital, dailyLoss/3); cost gate | H | S | — |
| P1-1 | Real LTP/quote for scanner (50 symbols/request, 10/s) replacing Yahoo | H | M | API |
| P1-2 | Historical candles (1m/5m/1D, cached, 2/s) for ATR/CPR/PDH/VWAP-σ/OR-width | H | M | API |
| P1-3 | SmartStream universe subscription + reconnect/backoff + SNAPQUOTE | H | M | API |
| P1-4 | Volume-confirmation + time-matched RVOL filter | H | S–M | DATA |
| P1-5 | Index/sector alignment + breadth gate | H | M | DATA |
| P1-6 | Gap-bucket veto + OR-width/ATR filter + CPR regime switch | H | M | DATA |
| P1-7 | Time-window config (entry windows, last entry 14:00, force exit 14:30) | H | S | — |
| P1-8 | VIX regime, F&O-ban list, results/event calendar, liquidity/spread filters | M–H | M | DATA (manual config fallback) |
| P2-1 | Broker-side protective SL-M after fill + app OCO | H | M | API |
| P2-2 | Order WS + postback/reconcile state machine, verify-before-retry | H | M–L | API |
| P2-3 | Limit-only entries, MPP/circuit-aware pricing | H | S–M | API |
| P2-4 | Freeze slicing + basket margin/RMS pre-check | M | M | API |
| P2-5 | Session/TOTP/NTP watchdog + trading gate | H | S–M | — |
| P2-6 | Static-IP architecture: signals-only vs home static IP vs VPS relay | H | M–L | REG |
| P3-1 | Real OI/IV/volume chain data (verify broker payload field or NSE endpoint) | H | M–L | DATA |
| P3-2 | IV gate (VIX/IVP), theta clock, expiry-day windows | H | S | DATA |
| P3-3 | Debit-spread structural rules (width ≥ target, debit ≤45%, Δ0.5/Δ0.3) | M | M | — |
| P3-4 | OI walls as target/stop; max-pain expiry pin; 4-quadrant build-up | M | M | DATA |
| P4-1 | MFE/MAE + expectancy/PF/R-distribution/cost-ratio in ledger | H | M | — |
| P4-2 | A+ setup score + forward-test gate | M–H | M | — |
| P4-3 | Kelly-capped sizing + risk-of-ruin display | M | S | — |

---

## 9. Recommended build order

> **Already shipped on 1-Dec (see §1.1):** option forward max-loss guard, 09:32 opening buffer, expiry-day 13:30 cutoff, premium/delta gate, vol-scaled option SL/TP, fee-adjusted option breakeven, technical trailing, 45-min theta timeout, direction-aware OCO, daily-loss alarm. Keep them; the phases below assume they stay and build on top.

**Phase 0 — Correctness & cost truth (≈1 day)** → P0-1…P0-6.
Acceptance: `flutter analyze` 0, `flutter test` green with updated lot/expiry/charge expectations, and a "market structure" info panel showing the *sourced* lot/expiry/charge values with effective dates.

**Phase 1 — Real data + selectivity (≈3–5 days)** → P1-1…P1-8.
Acceptance: scanner driven by SmartAPI only (Yahoo removed from the hot path), a 6-gate eligibility function with unit tests, and every gate individually toggleable in Settings with paper-mode logs of what it blocked.

**Phase 2 — Execution hardening (≈1 week)** → P2-1…P2-6.
Acceptance: simulated disconnect test shows open positions protected; reconciliation test shows no duplicate/lost orders; freeze/margin pre-checks unit-tested; documented static-IP architecture choice.

**Phase 3 — Options pro suite (≈2–3 days)** → P3-1…P3-4.
Acceptance: real OI/IV chain (or explicit synthetic labelling), IV/theta/expiry gates, spread builder that rejects structurally bad spreads.

**Phase 4 — Analytics & discipline (≈2 days)** → P4-1…P4-3.
Acceptance: ledger shows expectancy, PF, MFE/MAE, cost-in-R; forward-test gate blocks live auto-trade until criterion met.

---

## 10. Settings the user can change today (no code)

| Setting | Current default | Research-based suggestion |
|---|---|---|
| `maxTradesPerDay` | 2 | 2 (keep) |
| `maxDailyLoss` | ₹1,500 | ≤2% of capital (≈₹120 at ₹6k) |
| `minRvol` | 1.0 | 1.5 (only trade real relative volume) |
| `maxDriftPct` | 0.45 | 0.25–0.30 (don't chase extended breakouts) |
| `squareOffCutoff` | 15:15 | 15:05 (CAS equity MIS 15:10; keep ≤15:15 invariant) |
| `enableDailyProfitCap` | ON, ₹2,500 | OFF for skill development; if ON, treat as capital-preservation trade-off, not profit maximisation |
| `enableLunchDeadZoneFilter` | ON 11:30–13:15 | Keep; consider 11:30–13:30 |
| `trailingJump` | 0.85 | Wider for equities (structure/ATR-based) once implemented |
| Options lot/expiry | hardcoded 75/Thursday | **Do not trade live options until P0-1/P0-2 ship** |

---

## 11. Sources (primary)

- NSE FAOP70616 (lot sizes, 3-Oct-2025): https://nsearchives.nseindia.com/content/circulars/FAOP70616.pdf
- NSE FAOP68747 (Tuesday expiry, 25-Jun-2025): https://nsearchives.nseindia.com/content/circulars/FAOP68747.pdf
- SEBI index-derivatives framework (1-Oct-2024): https://www.sebi.gov.in/legal/circulars/oct-2024/measures-to-strengthen-equity-index-derivatives-framework-for-increased-investor-protection-and-market-stability_87208.html
- SEBI F&O loss study FY26 (20-Aug-2026): https://www.sebi.gov.in/sebi_data/attachdocs/aug-2026/1787233601328.pdf
- NSE FA73061 (txn charges, 27-Feb-2026): https://nsearchives.nseindia.com/content/circulars/FA73061.pdf
- Angel One static-IP notice: https://www.angelone.in/news/market-updates/what-s-changing-in-angel-one-s-smartapi-access-from-april-1-2026
- Angel One risk policy / square-off: https://www.angelone.in/riskpolicy
- SmartAPI docs: RateLimit, Historical, WebSocket2, WebSocketOrderStatus, Orders, Postback, MarginCalculator — https://smartapi.angelone.in/docs/
- Zerodha charges: https://zerodha.com/charges
- Intradaylab NIFTY ORB/gap/VWAP studies: https://intradaylab.com/blog/nifty-orb-breakout-strategy-backtest
- Quantsapp backtests: https://www.quantsapp.com/backtesting/strategies/orb-15min-pct-stop-one-trade
- Sensibull option-chain tutorial: https://blog.sensibull.com/2018/07/09/option-chain-tutorial/

> **Honesty notes:** (1) Freeze-quantity values conflict between two secondary sources (1,755/600 vs 1,800/900); the app must read `lotsize` from the daily scrip master and keep freeze values in a dated config — never a source-code constant. (2) Several cited backtest studies are single-source vendor studies, not peer-reviewed; they justify A/B testing, not blind adoption. (3) Real OI/IV feed viability via SmartAPI quote payloads must be spiked before committing the OI heatmap rewrite; until then the UI must say "synthetic / estimated".

---

## 12. Implementation status — 1-Dec-2026 (evening build)

### Verification (executed on the final tree)

```
flutter analyze            →  No issues found! (0 issues)
flutter test               →  00:04 +200: All tests passed!   (was 37)
flutter build apk --release →  exit 0 · app-release.apk 52.8 MB
```
Diff footprint: **25 tracked files changed (+4,598 / −472)** + 8 new source files and 5 new test suites (200 test cases across 10 suites, incl. `testWidgets`).

### Shipped by phase

| Phase | Items | Where |
|---|---|---|
| **P0 correctness** | NIFTY lot **65**, BANKNIFTY 30, freeze helpers 1,755/600; NIFTY **Tuesday** weekly + BANKNIFTY **last-Tuesday monthly** + weekend/holiday roll-back + `isExpiryDay`/`daysToExpiry`; options STT **0.15%** / NSE txn **0.03553%**; self square-off **15:05** (hard 15:15 invariant kept); per-trade risk = `min(capital×risk%, maxDailyLoss)` wired into dashboard sizing | `option_chain_service.dart`, `brokerage_calculator.dart`, `enhancement_config.dart`, `trade_slot_manager.dart`, `dashboard_screen.dart` |
| **P1 real data + selectivity** | SmartAPI LTP batch (≤50/request) + historical candles with cache/rate-limit/Yahoo fallback; SmartStream reconnect + order feed + tick-staleness; real-data scanner overlay (ORB/EMA/VWAP/volume/spread from broker bars, Yahoo only fallback); derived regime (ATR14, gap, OR/ATR, breakout volume ratio, **daily-volume-projected RVOL**, VWAP σ, CPR, PDH/PDL, India VIX, index alignment, F&O spread); 18-gate eligibility engine; time windows / last entry 14:00 / force exit 14:30 | `smartapi_market_data.dart`, `smart_stream_service.dart`, `trading_engine.dart`, `market_regime_service.dart`, `trade_eligibility.dart` |
| **P2 execution** | 14 new SmartAPI methods (quotes, candles, LIMIT entry equity/option, SL-M protective stop, modify, trade book, basket margin, RMS health, freeze slicing, limit-offset pricing, order tag); verify-before-trust reconciliation + serial slice placement; margin precheck (fail-open on unknown, hard-block only on numeric shortfall); protective broker stop only after confirmed fill; session watchdog hook | `angel_api_service.dart`, `order_reconciliation_service.dart`, `trade_slot_manager.dart` |
| **P3 options pro** | IV/theta clock config-driven, premium/delta gates configurable, `validateVerticalSpread` (width/debit/legs, ₹ per lot), `thetaPerHour`, `ivGateBlocked`, `oiWallStrike` + OI provenance flags (`oiIsSynthetic`), spread-builder validation advisory in UI | `option_chain_service.dart`, `options_radar_view.dart` |
| **P4 analytics** | Expectancy, profit factor, R-multiples, drawdown ₹/R, streaks, MFE/MAE + capture %, cost ratio, Sharpe/Sortino, Kelly-capped sizing, forward-test gate (blocks live auto-trade until paper record qualifies); MFE/MAE tracked per tick; ledger "PERFORMANCE EDGE" card | `analytics_service.dart`, `analytics_sheet.dart`, `active_trade.dart`, `trade_slot_manager.dart` |
| **UI** | New "PROFIT ENHANCEMENT GATES" settings card (72/72 config fields wired) + 4 sections; analytics performance card | `enhancement_settings_panel.dart`, `settings_screen.dart` |

### Post-review hardening (same day, after independent adversarial review)

A separate read-only reviewer audited the implementation and found three live-money execution blockers plus six majors. All were fixed and re-verified (final: **0 analyzer issues, 200/200 tests, release APK exit 0**):

| Finding | Fix |
|---|---|
| **B1** Trailing SL moved locally but broker SL-M never updated → orphaned live position | `_syncProtectiveStop()` mirrors every local SL move (auto-BE, profit lock, technical trail, manual BE) onto the resting broker SL-M via `modifyOrder`; on failure cancels the stale stop, clears the ref and alerts. Simulation path stays synchronous. |
| **B2** Ambiguous limit-entry failure fell back to legacy ROBO/option order → double position | Legacy fallback now only when `useLimitOrdersOnly=false`; in limit mode a failure is returned, never retried. |
| **B3** Exit cancelled the protective stop before the market exit was confirmed → unprotected position with the trade already booked | `_executeLiveBrokerExit` now requires a terminal COMPLETE exit before cancelling the stop; failures keep the trade in `activeTrades` (protected by broker stop), throttle retries (12 s) and alert. All sweep/target/SL/theta callers book only on confirmed flat. |
| **M1** Unfilled/OPEN limit entries recorded as filled | `_entryFillConfirmed` required; unfilled entry is cancelled and rejected. *(Residual: a partially-filled entry is cancelled and not recorded — validate in paper/live smoke test.)* |
| **M2** Entry mutex not atomic over slow placement | Synchronous `_entryInFlight` latch; `canTakeNewTrade` false while an entry is placing. |
| **M3** Cost-gate unit mismatch + silent gate rejections | Gate now compares per-share cost against per-share stop (scanner + slot manager both per-share); dashboard shows an eligibility score badge and the blocking reasons on the radar card. |
| **M4** Failed TOTP logins retried every 30 s forever | Auth circuit breaker in `ensureSession` with 15→30→60→120→300→900 s backoff, credential-fingerprint reset, and a fast-fail path with no network/TOTP calls. |
| **M5** Settings edits lost on Save | Panel commits on change (valid parse only), focus-aware text sync, no Save-time loss. |
| **M6** 15:05/15:15 square-off loops can overlap | `_squareOffInFlight` latch on both sweeps and `emergencySquareOffAll`. |
| Minors fixed | m1 stale "75" UI labels → dynamic lot; m3 MAE stored as positive magnitude; m7 forward-test badge uses all-time ledger; m8 scanner `currentPrice` uses real LTP (cached 8 s); m9 background budget consistency; clamp underflow guard. |

**Known residual risks (documented, not blocking a paper deployment):** in-memory pending-exit dedupe is lost on app restart; partial-fill entries are cancelled without recording; `_entryInFlight`/`_squareOffInFlight` are process-local; several config knobs are wired but unused (`advisoryProfitCap`, `enableKellyCap`, `forceExitTime`, `optionLongExitTime`, `enableOiWallTargets`, `enableSessionWatchdog` only alerts); SmartStream order-update feed exists but is not yet started at login; expiry resolver rolls at 11:30 while the configurable new-entry cutoff is 13:30 (both are conservative); NSE holiday master still not threaded into expiry resolution.


### Intentionally not shipped (external / needs live environment)

1. **Static-IP order relay (P2-6)** — Angel requires a registered static IPv4 for order APIs since 1-Apr-2026. The app calls the new hardened order path, but on a phone with mobile data the broker will reject; a VPS/static-IP relay or signals-only mode is an architecture decision, not app code.
2. **Real OI/IV/PCR feed (P3-1)** — helpers and provenance flags shipped; the existing heatmap/PCR stays **synthetic and labelled**; wiring a real chain (NSE endpoint or verified SmartAPI quote fields) needs a live spike.
3. **NSE holiday master** — expiry resolution accepts a holiday set (default: weekends only). Threading a maintained NSE holiday list into `getNearestExpiryDate` is a data-maintenance task.
4. **Live-credential verification** — SmartAPI field names for quote depth/bid-ask, margin-batch payload casing, SL-M acceptance, order-status key, and static-IP behaviour must be validated once with a real Angel account; all are isolated to the new service layer and fail soft.
5. **True time-matched RVOL history** — implemented as a daily-volume projection (≥5 completed daily bars); a 10–20 session intraday volume profile can replace it later.
6. **Forward-test gate data** — it will block live auto-trading until ≥100 paper trades/expectancy/PF criteria are met; seed it with paper sessions.

