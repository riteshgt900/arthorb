# AGENTS.md — instructions for AI copilots working on ArthOrb

**Read `COPILOT_CONTEXT.md` first — it is the canonical current-state handoff.**
Then `PROFIT_ENHANCEMENT_ROADMAP.md` (research/design) and the superseded-fact banners in
`MOBILE_CONTEXT.md` / `ANGEL_ONE_API_RESEARCH.md`. If docs disagree, `COPILOT_CONTEXT.md` wins.

## Project
Flutter 3.47.5 / Dart 3.13.4 Android app (`com.arthorb.nse.trader`) in this directory:
NSE cash MIS intraday + NFO index options trading copilot on Angel One SmartAPI.
Material 3 dark. Native Kotlin layer for MethodChannel soundboard / foreground service / widget.

## Non-negotiable invariants — never violate
1. **No hardcoded credentials.** `apiKey/clientCode/passwordOrMpin/totpSecret` only via `TradingConfig`/`StorageService`.
2. **Concurrency mutex**: never create a trade without `canTakeNewTrade` + `_entryInFlight` + `maxConcurrentTrades`.
3. **Circuits stay enforced**: daily loss/profit caps, anti-tilt cooldown, lunch dead-zone, profit retention, max trades/day.
4. **15:15 IST hard square-off** is unbypassable (the 15:05 sweep is additional). IST via `toUtc().add(Duration(hours:5,minutes:30))`.
5. **Audio safety**: tone duration bounded (1,000–3,500 ms), `stopTone()` on every path, clickable STOP ALARM; never loop.
6. **Tick/lot rules**: 0.05 tick rounding via `ScripMasterService.roundToTick`; option qty multiples of **65** (NIFTY) / **30** (BANKNIFTY).
7. **Scope isolation**: work only inside `day-trader-skill-mobile/`; never touch `deltapilot/` or legacy Pine scripts.
8. **Exits bypass entry gates** — a gate/margin/precheck must never block a stop, target, panic or square-off.
9. **Live-order safety**: limit-only by default; broker SL-M only after confirmed fill; cancel protection only after confirmed flat exit; verify-before-retry.
10. **Simulation must stay synchronous** in `updateLiveTick` — no `await` before SL/target booking for sim trades; guard live-only broker calls with `!trade.isSimulation`.

## Gotchas that already caused bugs
- `GateInput.roundTripCost` is **per-share** (total charges ÷ quantity).
- MARKET orders are broker-converted to MPP LIMIT; live order APIs need a **registered static IPv4** (since 1-Apr-2026) — phone-on-mobile-data live orders will be rejected. Paper works.
- SmartAPI: orders 9/s cumulative, books/positions 1/s, quotes 10/s (≤50 symbols/request), candles 2/s. JWT expires at midnight IST.
- Market structure Dec-2026: NIFTY lot 65 / Tuesday weekly expiry; BANKNIFTY 30 / monthly last-Tuesday; options STT 0.15%, txn 0.03553%; broker CAS square-off equity 15:10 / F&O 15:20.
- OI/PCR visuals are **synthetic and labelled** until a real chain feed is wired — don't present them as live.

## Verify before claiming completion
```powershell
flutter analyze            # must be: No issues found!
flutter test               # must be: 200/200 pass
flutter build apk --release
```
Check the final diff; do not commit unless asked. Update `COPILOT_CONTEXT.md` (and the roadmap if relevant) when you change architecture, invariants, config, or known limitations — other copilots rely on it. Keep `flutter analyze` at zero and never disable lints to get green.
