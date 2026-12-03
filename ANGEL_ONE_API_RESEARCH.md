# ANGEL ONE SMARTAPI MASTER RESEARCH & INTEGRATION SPECIFICATION
# Document ID: ANGEL_ONE_SMARTAPI_RESEARCH_V2
# Target Platform: ArthOrb Mobile (com.arthorb.nse.trader) & Desktop Automation
# Maintained by: Antigravity AI Assistant

<!-- ============================================================================ -->
<!-- AI TOKEN SAVER: FAST NAVIGATION INDEX (READ THIS FIRST TO SAVE TOKENS)       -->
<!-- Any AI reading this file: DO NOT read the entire file.                       -->
<!-- Use read_file with StartLine and EndLine from the index table below.         -->
<!-- ============================================================================ -->

## Fast Navigation Index (Jump to Line Ranges)

| Line Range | Section Title | Key Topics Covered |
|:---|:---|:---|
| `L36 - L121` | **⚡ V3 VERIFIED REALITY CHECK (3-Dec-2026)** | Corrected platform facts (orders, static IP, rate limits, WS, session, CAS square-off, lot/expiry/charges), verified client surface, live-verification list, auth circuit |
| `L122 - L129` | **0. AI Instructions & Token-Saving Protocol** | Read limits, targeted lookups, update rules for future copilots |
| `L130 - L141` | **1. SmartAPI Architecture & Base URLs** | Hostnames, environments, protocol requirements, API versioning |
| `L142 - L204` | **2. Authentication, TOTP & Session Lifecycle** | MPIN, TOTP RFC 6238, loginByPassword, JWT Token, Refresh Token |
| `L205 - L228` | **3. Instrument Token Lookup (Scrip Master)** | OpenAPIScripMaster.json, symbol to token mapping, local caching |
| `L229 - L296` | **4. Order Placement Engine (ROBO / Bracket Order - historical)** | Endpoint, ROBO/BO variety, point-difference rule (squareoff/stoploss/trail); superseded - fallback-only |
| `L297 - L321` | **5. Order Book, Lifecycle & Active Monitoring** | getOrderBook, details/{uniqueorderid}, parent-child leg states, OCO |
| `L322 - L343` | **6. Position Book & Real-Time P&L** | getPosition, net quantity, realized/unrealized P&L, emergency flatten |
| `L344 - L360` | **7. Network Headers, Rate Limits & Throttling** | Mandatory IP headers; old 10 req/s wording superseded by the V3 limits |
| `L361 - L374` | **8. Error Codes, RMS Rejections & Recovery** | Session expiration, margin shortfalls, circuit bands, retry backoff |
| `L375 - L418` | **9. Automated Trading Concurrency & Safety Guard Architecture** | Master switch, Max Active Trades lock (1 trade mutex), Daily loss circuit |
| `L419 - L476` | **10. NIFTY Index Options (NFO) Engine & Brokerage Math** | Historical lot 75 / Thursday / old charges, each with a V3 correction banner |
| `L477 - L499` | **11. Spot-Anchored Continuous Option Valuation & Breakout Protection** | Delta (0.50) model, zero-jump entry, breakout confirmation, re-entry lock |
| `L500 - L539` | **12. Institutional Options Suite: Greeks, PCR, Multi-Index (V11 - historical)** | Black-Scholes Greeks, BANKNIFTY, PCR, 5-strike ladder, +1.5R profit lock |
| `L540 - L556` | **13. ArthOrb V2.0 SmartAPI Live-Parity Audit & Production Hardening** | NFO `searchScrip` resolution, auto JWT retry, `getLtpData` polling, `placeMarketExitOrder` |
| `L557 - L570` | **14. ArthOrb V2.1 Background Execution & Synchronous Persistence** | Synchronous commit, foreground service, master ledger |
| `L571 - L592` | **15. ArthOrb implementation delta (Dec 2026) - V3 addendum** | Current app vs blueprint: limit-only path, broker SL-M sync, confirmed-exit ordering, reconciliation, auth circuit, real-data layer, residual external items |

---

## ⚡ V3 VERIFIED REALITY CHECK (3-Dec-2026)

> **This document is historical.** It is the original V2 SmartAPI research / integration blueprint (26-Nov-2026), preserved for design rationale and history. The December-2026 platform reality below was re-verified against NSE/SEBI/Angel One notices, the SmartAPI documentation and this repo's code on **3-Dec-2026**. Where this file and the code disagree, the code wins.
>
> **Canonical current state:** [`COPILOT_CONTEXT.md`](COPILOT_CONTEXT.md) (single source of truth for the app). **Research, evidence & roadmap:** [`PROFIT_ENHANCEMENT_ROADMAP.md`](PROFIT_ENHANCEMENT_ROADMAP.md) (§2 = verified market structure, §12 = shipped inventory). **Historical app spec:** [`MOBILE_CONTEXT.md`](MOBILE_CONTEXT.md).
>
> Every stale claim in the historical body below is flagged with `> ⚠️ **Superseded (V3, 3-Dec-2026):** ...`. The old text is intentionally preserved.

### V3.1 Corrected platform facts

| Topic | Verified reality (3-Dec-2026) | Source |
|:---|:---|:---|
| Order variety | `NORMAL` / `LIMIT` / `INTRADAY` is the primary path. `ROBO`/`BO` bracket orders are rejected by the broker for many scrips ("BO is not allowed for this stock"); the app uses them only when `EnhancementConfig.useLimitOrdersOnly == false` (legacy fallback). | SmartAPI Orders docs + live broker rejections |
| MARKET orders | The broker auto-converts API `MARKET` orders to `LIMIT` at its Market Price Protection (MPP) band. There is no API field to control MPP; illiquid / ₹0-price cases reject. Price with `LIMIT` + offset and never rely on MARKET fills. | SmartAPI forum, MPP topic 5519 |
| Static IP (orders) | From **1-Apr-2026** `place` / `modify` / `cancel` / GTT are accepted only from a pre-registered **static IPv4** (registered primary + optional secondary; max 1 change per calendar week). Data APIs are unaffected. A phone on mobile data cannot place orders for a self-coded algo; it needs a static-IP relay/VPS or signals-only mode. | Angel One static-IP notice |
| Order rate limits | Place + modify + cancel = **9 req/s cumulative**, **500/min**, **1,000/hr**. A breach returns HTTP **403** ("Access denied"), **not 429**. | SmartAPI RateLimit |
| Data rate limits | Order book / positions / trade book = **1 req/s** each; LTP & quote = **10 req/s** (quote ≤ **50 symbols per request**); historical candles = **2 req/s, 40/min, 2,000/hr**; RMS = **2/s**; basket margin = **10/s, ≤50 legs**. Breach = 403. | SmartAPI RateLimit |
| Historical candles | Max calendar days per call: 1m **30**, 3m **60**, 5m/10m **100**, 15m/30m **200**, 1h **400**, 1D **2,000**. No 1-second interval. Today's / current candles are unreliable, so build live candles from ticks. | SmartAPI Historical |
| Market WS (SmartStream v2) | `wss://smartapisocket.angelone.in/smart-stream`; **3 concurrent connections**; **1,000 token-mode subscriptions per connection**; modes **1 LTP / 2 QUOTE / 3 SNAPQUOTE**; heartbeat `ping` ~30 s (official SDK pings every 10 s). | SmartAPI WebSocket2 |
| Order-status WS | Separate feed `wss://tns.angelone.in/smart-order-update`; 3 connections; ping ~10 s; **429** on breach. | SmartAPI WebSocketOrderStatus |
| Session | JWT + feed token are valid until **00:00 IST**; the broker force-logs-out at midnight; `generateTokens` does **not** extend validity past midnight. The TOTP clock must be NTP-synced and a daily re-login is mandatory. | SmartAPI auth docs / forum |
| Order semantics | **No client order id** - only `ordertag` (≤20 chars), which must be echoed on modify. `placeOrder` returns an order id only; the broker states the status "is not known at the moment of placing". HTTP success ≠ fill; rejection text arrives later → mandatory reconciliation (order-status WS + postback + 1/s order book/details polling; verify-before-retry). | SmartAPI Orders |
| Postback | HTTPS on port **443** only; the URL is bound to the API key; only API-placed orders are posted; delivery guarantees are undocumented, so treat it as secondary truth only. | SmartAPI Postback |
| Broker square-off (CAS) | From **3-Aug-2026**: broker auto square-off equity MIS **15:10**, NSE F&O **15:20**; order entry **15:15-15:20 is rejected**; 80% MTM auto square-off; broker charge ~₹20+GST/order. The app should self-exit at **15:00-15:05**. | Angel One CAS notice + risk policy |
| Freeze quantity (dated config) | Per-order freeze: NIFTY **1,755** (27 lots × 65), BANKNIFTY **600** (20 × 30) at the **1-Dec-2026** revision. The API never auto-splits; the exchange rejects the excess order (reason code 18). Treat as a dated config - verify against the current NSE circular and the daily scrip master `lotsize`. | NSE / Zerodha bulletin (a conflicting secondary source says 1,800/900 - never hardcode) |
| Index options structure | NIFTY lot **65** from Jan-2026 (was 75); NSE weekly expiry **Tuesday** from 1-Sep-2025 (was Thursday); BANKNIFTY weekly discontinued **20-Nov-2024** → monthly last Tuesday. Options STT **0.15%** of sell premium from 1-Apr-2026 (was 0.10%); NSE options transaction charge **0.03553%** from 1-Mar-2026 (was 0.0505%). | NSE FAOP70616 (lots), NSE FAOP68747 (Tuesday), SEBI 1-Oct-2024 (BANKNIFTY weekly), NSE FA73061 (charges) |

Sources: [NSE FAOP70616 (lot sizes)](https://nsearchives.nseindia.com/content/circulars/FAOP70616.pdf) · [NSE FAOP68747 (Tuesday expiry)](https://nsearchives.nseindia.com/content/circulars/FAOP68747.pdf) · [SEBI index-derivatives framework, 1-Oct-2024](https://www.sebi.gov.in/legal/circulars/oct-2024/measures-to-strengthen-equity-index-derivatives-framework-for-increased-investor-protection-and-market-stability_87208.html) · [NSE FA73061 (transaction charges)](https://nsearchives.nseindia.com/content/circulars/FA73061.pdf) · [Angel One static-IP notice](https://www.angelone.in/news/market-updates/what-s-changing-in-angel-one-s-smartapi-access-from-april-1-2026) · [Angel One risk policy](https://www.angelone.in/riskpolicy) · [SmartAPI docs](https://smartapi.angelone.in/docs/) (Orders, RateLimit, Historical, WebSocket2, WebSocketOrderStatus, Postback, MarginCalculator) · [Zerodha freeze-quantity bulletin](https://www.zerodha.com/marketintel/bulletin/464015/quantity-freeze-limits-for-indices-from-december-01-2026).

### V3.2 Implemented client surface (verified by reading `lib/` on 3-Dec-2026)

| Helper / asset | File:line | Verified behaviour |
|:---|:---|:---|
| `authedGetJson` / `authedPostJson` | `angel_api_service.dart:694` / `:720` | Authenticated JSON envelope helpers (query encoding on GET); return `null` on any HTTP / auth / decode failure, never throw. |
| `getCandles` | `angel_api_service.dart:742` | `POST /rest/secure/angelbroking/historical/v1/getCandleData` with `exchange`, `symboltoken`, `interval`, lowercase `fromdate` / `todate` as `yyyy-MM-dd HH:mm`; maps rows to `{time, open, high, low, close, volume}`. |
| `getQuoteBatch` | `angel_api_service.dart:805` | `POST /rest/secure/angelbroking/market/v1/quote` in **FULL** mode, chunked to **≤50 tokens per request**; returns `symbolToken -> fetched row`. Input instruments are `{exchange, symbolToken}`. |
| `placeEquityEntryOrder` / `placeOptionEntryOrder` | `angel_api_service.dart:848` / `:870` | `NORMAL` + `LIMIT` + `INTRADAY`, tick-rounded price, `ordertag`; validates token / qty / action / price before sending. |
| `placeProtectiveStopOrder` | `angel_api_service.dart:896` | `STOPLOSS` variety + `SL-M` order type + `price` `0.00` + `triggerprice`, `INTRADAY`; exchange inferred from the symbol (CE/PE/FUT → NFO). |
| `modifyOrder` | `angel_api_service.dart:963` | Modify price / trigger / quantity; echoes the supplied original `ordertag`; sends price `0.00` for `SL-M`/`MARKET`. |
| `getTradeBook` | `angel_api_service.dart:1024` | Fill-level trade book (source of truth after HTTP success). |
| `getMarginRequired` | `angel_api_service.dart:1042` | Basket body `{"positions": [...]}` → `data.totalMarginRequired` (fallbacks `totalmarginrequired` / `marginRequired`); leg shape is caller-built (`exchange, qty, price, productType, token, tradeType`). |
| `sessionHealthy` | `angel_api_service.dart:1069` | RMS probe + exactly one re-login / retry; circuit-aware (no login attempted while the auth circuit is open). |
| `sliceByFreeze` | `angel_api_service.dart:1090` | Whole-lot slices each ≤ freeze qty; empty result on non-lot multiples or invalid inputs (caller must not place then). |
| `limitPriceWithOffset` | `angel_api_service.dart:1115` | Offset is **percent points** (`0.05` = 0.05%); buy raises the price, sell lowers it; result is 0.05-tick rounded. |
| `buildOrderTag` | `angel_api_service.dart:1132` | `AO-<SYMBOL>-<base36 time>`, uppercase alphanumeric + hyphen, ≤20 chars. |
| `OrderReconciliationService` | `order_reconciliation_service.dart:23` / `:41` / `:74` / `:99` | `isTerminalStatus` (COMPLETE/REJECTED/CANCELLED/`AB*`), `awaitTerminalStatus` (poll → terminal map, null on timeout), `sliceQuantity`, `placeWithSlice` (sequential child orders, stop on first failure, report placed qty). |
| `SmartApiMarketDataService` | `smartapi_market_data.dart:31` | `fetchLtpBatch` (`:104`) and windowed `fetchCandles` (`:166`) with a **2/s limiter**, 60 s intraday / 5 min daily TTL caches, conservative window splitting, transport fallback to a direct authenticated POST (`:328`) and defensive fetched/candle row extraction (`:558` / `:570`). |
| `SmartStreamService` | `smart_stream_service.dart:26` | Market WS with automatic reconnect + exponential backoff 1/2/4/8/16 s (30 s cap), max 5 attempts per outage, `lastTickAt` / `isTickStale`, subscription replay after reconnect; separate order feed client (`connectOrderFeed` / `onOrderUpdate` / `disconnectOrderFeed`) - implemented but **not auto-started at login**. |
| Auth circuit breaker | `angel_api_service.dart:129` (`ensureSession`), `:170`, `:185`, `:195` | See V3.4. |
| Execution wiring | `trade_slot_manager.dart:190` (margin precheck), `:261` (fill confirm), `:335` (protective SL-M), `:370` (stop sync), `:1584` (freeze slicing), `:1792` (confirmed exit) | See §12 for what the app does versus this blueprint. |

### V3.3 Still unverified - requires live credentials (do not present as facts)

These are implemented defensively but have **not** been validated against a real funded Angel One account. Verify each in a paper/live smoke session behind the registered static IP before trusting it:

1. **Quote payload**: exact top-level keys of `data.fetched[]` (the code reads `symbolToken`/`symboltoken`, `ltp`, `open`/`high`/`low`/`close`, `tradeVolume`, `opnInterest`, `upperCircuit`/`lowerCircuit`), and whether bid/ask live under `depth.buy[0].price` / `depth.sell[0].price`.
2. **Quote analytics**: whether the quote/FULL payload exposes real **OI** and **IV** at all (OI/IV remain synthetic and labelled in the UI until proven).
3. **Historical rows**: timestamp format (ISO string vs epoch seconds/millis; timezone) and whether **today's** candles are returned - current-day candles are known to be unreliable.
4. **Market-data endpoints**: exact `fromdate` / `todate` casing accepted by the broker (the client sends lowercase).
5. **Basket margin**: leg key casing (`productType` vs `producttype`, `tradeType` vs `tradetype`) and the response margin key (the client accepts `totalMarginRequired`, `totalmarginrequired` and `marginRequired`).
6. **SL-M acceptance**: per segment (NSE cash equity and NFO options) and with `producttype: INTRADAY`; whether `variety: STOPLOSS` (as the client sends) or `NORMAL` is required; trigger-price semantics.
7. **`modifyOrder` `ordertag` echo**: whether SmartAPI truly requires the original tag to be echoed back (the client echoes it when it has one).
8. **Order details / status key**: `status` vs `orderstatus` vs `orderStatus`; rejection text field (`text` vs `message`); whether `uniqueorderid` is always present in a `placeOrder` response.
9. **Postback / order-WS availability**: whether the account/API key has postback and the order-status WS enabled, and the order-WS handshake (the client's order-feed ping is 30 s while the documented heartbeat is ~10 s - verify before enabling the feed).
10. **Static-IP whitelisting workflow**: how the dashboard registers primary/secondary IPv4, propagation delay, what a blocked order request looks like (403 body), and how the weekly change limit behaves.

### V3.4 Session lifecycle, auth circuit and static-IP implications

**Session lifecycle**
- Login: `POST /rest/auth/angelbroking/user/v1/loginByPassword` with `clientcode`, `password`/MPIN and `totp` (RFC 6238, 30 s step). The response carries `jwtToken`, `refreshToken`, `feedToken` and `name` (`angel_api_service.dart:209`).
- Validity ends at **00:00 IST** every day (broker force-logout). `POST /jwt/v1/generateTokens` re-issues inside the current day but does **not** carry the session past midnight. Plan one TOTP login before the 09:15 IST open; the device clock must be NTP-accurate or TOTP is rejected.
- The app caches a single in-memory session. `_authedGet` / `_authedPost` (`angel_api_service.dart:269` / `:306`) detect HTTP `401` and the codes `AB1000` / `AB1010` / `AG8001` / `AG8002` (or "invalid/expired token" messages), clear the cache, re-login once and retry the request once. `clearSession()` drops the cached session but not the circuit state.

**Auth circuit breaker (`ensureSession`, `angel_api_service.dart:129`)**
- Consecutive failed logins back off **15 → 30 → 60 → 120 → 300 → 900 s** (`authBackoffSeconds`, `:170`).
- While the circuit is open, `ensureSession` returns a failure **without any network or TOTP call**, so scanner/data polls cannot hammer the login endpoint and lock the account.
- The circuit is bound to a cheap FNV-1a fingerprint of `apiKey|clientCode|password/MPIN|totpSecret` (`:195`): rotating any credential resets the streak/backoff immediately.
- A successful login resets the circuit; transient data-API failures never touch it (`sessionHealthy` also respects it). The state is **process-local**, not persisted - an app restart clears it. Do not add caller-side retry loops: route logins through `ensureSession` so the circuit stays the single gate. Caveat: the expired-token retry inside `_authedGet` / `_authedPost` still calls `login()` directly rather than `ensureSession`, so the breaker covers poll-driven and `sessionHealthy` logins but not that one path.

**Static-IP implications for orders**
- Since **1-Apr-2026** the broker only accepts order APIs from the registered static IPv4, so a phone on mobile data cannot legally place orders for a self-coded algo. Options: (a) **signals-only** - the app monitors/notifies and the user routes manually in Angel One's app; (b) **static IP on home broadband** registered with Angel (max 1 change per calendar week); (c) **small VPS / static-IP relay** that owns the order path (the phone talks to the relay).
- `detectPublicIp()` (`angel_api_service.dart:78`) only fills `X-ClientPublicIP` for the headers; those headers are informational and cannot whitelist an IP. There is **no in-app static-IP gate** yet - an order call from an unregistered egress fails fast with a broker 403 and surfaces through the failed-order path; paper autopilot is unaffected.
- Data APIs (quotes, candles, market WS, order book, positions) are not subject to the static-IP rule.

---

## 0. AI Instructions & Token-Saving Protocol
- **Targeted Reading**: When answering questions or generating code for Angel One API integration, check the index table above and read ONLY the relevant line slice (e.g. 30-50 lines). Never ingest the full document into context if a single section answers the query.
- **Critical SmartAPI Nuance**: In Angel One's `ROBO` (Bracket Order) API, `stoploss` and `squareoff` are **relative point differences**, NOT absolute price levels! Passing absolute prices will trigger RMS rejection.
> ⚠️ **Superseded (V3, 3-Dec-2026):** ROBO/BO is **not** the production primary order type - the broker rejects bracket orders for many scrips ("BO is not allowed for this stock"). The app's primary path is `variety: NORMAL` + `ordertype: LIMIT` + `producttype: INTRADAY`; bracket orders remain only as a legacy fallback when `EnhancementConfig.useLimitOrdersOnly == false`. The relative-points rule above still applies inside any ROBO payload.
- **Safety Policy**: Production live order execution must remain behind an explicit Master Armed switch and confirmation guard.

---

## 1. SmartAPI Architecture & Base URLs
Angel One SmartAPI operates over HTTPS JSON REST endpoints with WebSocket streaming for tick data.

### Production Endpoints
- **Base URL**: `https://apiconnect.angelbroking.com`
- **Alternative / Direct Host**: `https://apiconnect.angelone.in`
- **Scrip Master Feed**: `https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json`
- **Protocol**: HTTP/1.1 or HTTP/2, TLS 1.2+ mandatory.
- **Encoding**: UTF-8, JSON payloads (`Content-Type: application/json`).

---

## 2. Authentication, TOTP & Session Lifecycle
Angel One uses multi-factor authentication consisting of:
1. **API Key** (`X-PrivateKey`) generated on the SmartAPI developer dashboard.
2. **Client Code** (e.g., `A123456`).
3. **Password / Trading MPIN** (4-digit MPIN or alphanumeric password).
4. **TOTP (Time-based One-Time Password)**: 6-digit dynamic code generated using standard RFC 6238 from a Base32 Secret Key.

### TOTP Generation (RFC 6238 Standard)
In Flutter / Dart, TOTP is computed on-device without external dependencies:
```dart
// Counter based on 30-second time step
int timeStep = 30;
int counter = DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ timeStep;
// HMAC-SHA1(base32_decode(totpSecret), counterBytes) -> 6-digit string
```

### Login Endpoint (`loginByPassword`)
- **Method**: `POST`
- **Path**: `/rest/auth/angelbroking/user/v1/loginByPassword`
- **Mandatory Headers**:
  ```http
  Content-Type: application/json
  Accept: application/json
  X-UserType: USER
  X-SourceID: WEB
  X-ClientLocalIP: 192.168.1.1
  X-ClientPublicIP: 106.193.147.98
  X-MACAddress: fe80::
  X-PrivateKey: YOUR_SMARTAPI_API_KEY
  ```
> ⚠️ **Superseded (V3, 3-Dec-2026):** those IP/MAC headers are informational only. Since **1-Apr-2026** the broker accepts `placeOrder` / `modifyOrder` / `cancelOrder` / GTT only from an IP pre-registered as a **static IPv4** (primary + optional secondary, max 1 change per calendar week); market-data APIs are unaffected. A phone on mobile data cannot legally place orders for a self-coded algo - the order path must run behind a static-IP relay/VPS or the app stays signals-only. The client detects its egress IP (`detectPublicIp`) for the headers but cannot verify whitelisting (no in-app static-IP gate yet).
- **Request Body**:
  ```json
  {
    "clientcode": "R123456",
    "password": "YOUR_MPIN_OR_PASSWORD",
    "totp": "123456"
  }
  ```
- **Successful Response**:
  ```json
  {
    "status": true,
    "message": "SUCCESS",
    "errorcode": "",
    "data": {
      "jwtToken": "Bearer eyJhbGciOi...",
      "refreshToken": "eyJhbGciOi...",
      "feedToken": "0123456789"
    }
  }
  ```

### Session Maintenance & Token Refresh
- `jwtToken` is valid for **24 hours** (or until exchange session reset at midnight).
- To refresh without re-entering MPIN/TOTP:
  - **Method**: `POST`
  - **Path**: `/rest/auth/angelbroking/jwt/v1/generateTokens`
  - **Body**: `{"refreshToken": "eyJhbGciOi..."}`
> ⚠️ **Superseded (V3, 3-Dec-2026):** `jwtToken` and `feedToken` are valid only until **00:00 IST**; the broker force-logs-out every session at midnight and `generateTokens` does **not** extend validity past it (it only re-issues inside the same trading day). Plan a daily TOTP re-login before the 09:15 IST open; the device clock must be NTP-synced or TOTP fails. The app adds an auth circuit breaker around `ensureSession` (see the V3 section at the top).

---

## 3. Instrument Token Lookup (Scrip Master)
Angel One order placement requires an exchange instrument identifier called `symboltoken`.
- Symbols on NSE carry the `-EQ` suffix (e.g., `RELIANCE-EQ`, `BAJFINANCE-EQ`, `BSE-EQ`, `LT-EQ`).
- The official daily master list is available at:
  `https://margincalculator.angelbroking.com/OpenAPI_File/files/OpenAPIScripMaster.json`

### Pre-Mapped Tokens for Top Stocks (Instant Fast-Path):
| NSE Symbol | Angel Trading Symbol | Symbol Token | Tick Size | Lot Size |
|:---|:---|:---|:---|:---|
| `RELIANCE.NS` | `RELIANCE-EQ` | **`2885`** | `0.05` | `1` |
| `BAJFINANCE.NS` | `BAJFINANCE-EQ` | **`317`** | `0.05` | `1` |
| `BSE.NS` | `BSE-EQ` | **`19585`** | `0.05` | `1` |
| `LT.NS` | `LT-EQ` | **`11483`** | `0.05` | `1` |
| `MARUTI.NS` | `MARUTI-EQ` | **`10999`** | `0.05` | `1` |
| `HDFCBANK.NS` | `HDFCBANK-EQ` | **`1333`** | `0.05` | `1` |
| `ICICIBANK.NS` | `ICICIBANK-EQ` | **`4963`** | `0.05` | `1` |
| `INFY.NS` | `INFY-EQ` | **`1594`** | `0.05` | `1` |
| `TCS.NS` | `TCS-EQ` | **`11536`** | `0.05` | `1` |
| `SBIN.NS` | `SBIN-EQ` | **`3045`** | `0.05` | `1` |
| `TATAMOTORS.NS` | `TATAMOTORS-EQ` | **`3456`** | `0.05` | `1` |
| `TITAN.NS` | `TITAN-EQ` | **`3506`** | `0.05` | `1` |

---

## 4. Order Placement Engine (ROBO / Bracket Order)
The **ROBO Order** (Bracket Order / Product Type `BO`) is the primary institutional order type for intraday trading because it bundles **Entry + Stop-Loss + Target (2R) + Trailing Jump** into an atomic, broker-enforced bracket.
> ⚠️ **Superseded (V3, 3-Dec-2026):** bracket orders are rejected by the broker for many scrips ("BO is not allowed for this stock") and are **fallback-only** in the app (used when `EnhancementConfig.useLimitOrdersOnly == false`). Read this section as historical bracket-order reference: the production entry is `NORMAL` / `LIMIT` / `INTRADAY` priced with an offset, and a broker-side `STOPLOSS` / `SL-M` order is placed only after a confirmed fill.

### Order Placement Endpoint
- **Method**: `POST`
- **Path**: `/rest/secure/angelbroking/order/v1/placeOrder`
- **Headers**:
  ```http
  Authorization: Bearer <jwtToken>
  X-PrivateKey: <apiKey>
  Content-Type: application/json
  Accept: application/json
  X-UserType: USER
  X-SourceID: WEB
  X-ClientLocalIP: 192.168.1.1
  X-ClientPublicIP: 106.193.147.98
  X-MACAddress: fe80::
  ```

### Crucial Math: Relative Point Differences
For a stock with:
- `Entry Price` = ₹1,347.10
- `Stop-Loss Price` = ₹1,343.70 (OR Midpoint)
- `Target Price` = ₹1,353.90 (2R Asymmetric)
- `Trailing Jump` = ₹0.85

The API parameters MUST be computed as:
- **`stoploss`** = `Entry - StopLoss` = `1347.10 - 1343.70` = **`3.40`** points
- **`squareoff`** = `Target - Entry` = `1353.90 - 1347.10` = **`6.80`** points
- **`trailingStopLoss`** = **`0.85`** points

### Complete JSON Payload for RELIANCE
```json
{
  "variety": "ROBO",
  "tradingsymbol": "RELIANCE-EQ",
  "symboltoken": "2885",
  "transactiontype": "BUY",
  "exchange": "NSE",
  "ordertype": "LIMIT",
  "producttype": "BO",
  "duration": "DAY",
  "price": "1347.10",
  "squareoff": "6.80",
  "stoploss": "3.40",
  "trailingStopLoss": "0.85",
  "quantity": "20"
}
```

### Response Format
```json
{
  "status": true,
  "message": "SUCCESS",
  "errorcode": "",
  "data": {
    "script": "RELIANCE-EQ",
    "orderid": "241116000123456",
    "uniqueorderid": "d8e3b2a1-..."
  }
}
```
> ⚠️ **Superseded (V3, 3-Dec-2026):** `placeOrder` returns only the broker order id (`orderid` / `uniqueorderid`); SmartAPI states the order status "is not known at the moment of placing". HTTP 2xx + `status: true` is **not** a fill - fills and rejections arrive later via the order-status WebSocket, the HTTPS postback and order details / trade book polling. There is also **no client order id**: use `ordertag` (≤20 chars), which must be echoed on modify. Reconcile (verify-before-retry) before treating an order as executed or retrying it.

---

## 5. Order Book, Lifecycle & Active Monitoring

### Checking Order Status
SmartAPI provides two methods:
1. **Individual Order Status** (Recommended, 10 req/s):
   - `GET /rest/secure/angelbroking/order/v1/details/{uniqueorderid}`
2. **Complete Order Book** (1 req/s throttling):
   - `GET /rest/secure/angelbroking/order/v1/getOrderBook`
> ⚠️ **Superseded (V3, 3-Dec-2026):** order book / positions / trade book are **1 request per second** each (the old "10 req/s details" claim is not safe); place + modify + cancel share **9 req/s cumulative** (500/min, 1,000/hr) and a breach returns HTTP **403**, not a retryable 429. The order-status **WebSocket + HTTPS postback** are the fast path; REST order-details polling is the slow secondary path. Treat the `details/{id}` per-order rate as part of the 1/s order-data budget until live-verified.

### Bracket Order Lifecycle (Parent-Child Structure)
When a ROBO order is placed:
1. **Leg 1 (Parent Entry)**: Status is initially `open` or `validation pending`.
2. **Fill Event**: Once the stock price triggers ₹1,347.10, the parent order becomes `complete`.
3. **Leg 2 & 3 Spawn (Children)**: Angel One's RMS automatically creates two linked child orders:
   - **Child A (Stop-Loss Leg)**: Status `trigger pending` with Trigger Price `1343.70`.
   - **Child B (Target Leg)**: Status `open` with Limit Price `1353.90`.
4. **Execution / Exit (OCO - One Cancels Other)**:
   - If Target is hit (`1353.90`) -> Target leg becomes `complete`, Stop-Loss leg is instantly `cancelled`.
   - If Stop-Loss is hit (`1343.70`) -> Stop-Loss leg triggers and fills `complete`, Target leg is instantly `cancelled`.
   - If market reaches 15:15 IST -> Angel One RMS auto-squares off remaining open position at market price.
> ⚠️ **Superseded (V3, 3-Dec-2026):** there is no 15:15 broker RMS square-off. From **3-Aug-2026 (CAS)** the broker auto-squares equity MIS at **15:10** and NSE F&O at **15:20**, rejects order entry **15:15-15:20**, and force-closes positions at an **80% MTM** loss; its square-off adds ~₹20+GST/order and an unknown exit price. The app should self-exit at **15:00-15:05**; the in-app 15:15 cutoff survives only as the hard invariant/backstop.

---

## 6. Position Book & Real-Time P&L
To verify live holding quantities and P&L:
- **Method**: `GET`
- **Path**: `/rest/secure/angelbroking/order/v1/getPosition`

### Key Fields in Position Record:
- `tradingsymbol`: `RELIANCE-EQ`
- `producttype`: `BO` or `INTRADAY`
- `netqty`: Positive for Long, 0 when closed.
- `buyavgprice`: Average filled buy price.
- `pnl`: Real-time mark-to-market P&L.
- `realised`: Realized profit/loss on squared-off quantity.
- `unrealised`: Floating open profit/loss.

### Emergency Exit / Manual Cancel
If the user wants to close immediately from the app:
- **Method**: `POST`
- **Path**: `/rest/secure/angelbroking/order/v1/cancelOrder`
- **Body**: `{"variety": "ROBO", "orderid": "241116000123456"}`

---

## 7. Network Headers, Rate Limits & Throttling
Angel One enforces strict rate-limiting per client key:
- **Order Placement / Modification / Details**: **10 requests per second**.
- **Order Book (`/getOrderBook`)**: **1 request per second** (Strictly throttled).
- **Position Book (`/getPosition`)**: **1 request per second**.
- **Quote / Market Data**: **10 requests per second**.
> ⚠️ **Superseded (V3, 3-Dec-2026):** corrected limits: order **placement + modify + cancel = 9 req/s cumulative**, 500/min, 1,000/hr; **order book / positions / trade book = 1 req/s** each; LTP & quote = 10 req/s (quote ≤50 symbols/request); historical candles = 2 req/s, 40/min, 2,000/hr; RMS = 2/s; basket margin = 10/s (≤50 legs). A breach returns HTTP **403 "Access denied"**, not 429. MARKET orders are broker-converted to MPP LIMIT - there is no separate MARKET permission to rely on.

### Polling Best Practice
To prevent `403 Forbidden` ("Exceeded access rate"):
- Do NOT poll `getOrderBook` in a tight loop.
- Poll `/details/{uniqueorderid}` every 3–5 seconds during active orders.
- During idle standby, poll only once every 25–30 seconds.
> ⚠️ **Superseded (V3, 3-Dec-2026):** polling alone cannot see a rejection/fill fast enough. The primary order-status truth is the **order-status WebSocket** (`wss://tns.angelone.in/smart-order-update`) plus the **HTTPS postback** (port 443, URL bound to the API key, API-placed orders only, undocumented delivery guarantees); poll order details / trade book only as the secondary path, inside the **1/s order-data budget** (the app's reconciliation polls a single order every ~2 s). Because SmartAPI has **no client order id**, identify your order by `ordertag` (≤20 chars) and poll to a terminal state before retrying (verify-before-retry). Never tight-loop a 403: back off and check the static-IP requirement first for order endpoints.

---

## 8. Error Codes, RMS Rejections & Recovery

| Error Code | Meaning | Root Cause | Automatic Action / Recovery |
|:---|:---|:---|:---|
| `AB1000` | Invalid Token | JWT expired or revoked | Re-authenticate via `generateTokens` or login |
| `AB1004` | Invalid Credentials | Wrong Client Code or MPIN | Alert user in settings to verify credentials |
| `AB2000` | RMS Rule Violation | Insufficient margin or stock in ban | Log reason, cancel auto-trigger, alert user |
| `AB2001` | Order Outside Circuit Limit | Price beyond daily upper/lower band | Validate with live market bounds |
| `403 Forbidden` | Rate Limit Exceeded | Queried API too fast | Apply exponential backoff (wait 2s, retry) |

> ⚠️ **Superseded (V3, 3-Dec-2026):** HTTP **403 "Access denied"** is the rate-limit / access-denial response (not 429), and it is also what an unregistered / static-IP-blocked **order** request returns. Do not blindly retry a 403: back off and check the static-IP requirement first for place/modify/cancel/GTT. `AB1000`/`AB1010`/`AG8001`/`AG8002` still mean re-login required (now gated by the auth circuit breaker).

---

## 9. Automated Trading Concurrency & Safety Guard Architecture

The auto-execution engine must enforce institutional risk controls:

```mermaid
flowchart TD
    Signal[Breakout Confirmed: 5m Candle Closes > OR High] --> Guard1{Master Auto-Trade Armed?}
    Guard1 -->|NO| AlertOnly[Send Sound Alarm + Notification\nNo Order Placed]
    Guard1 -->|YES| Guard2{Active Trades < Max Limit?}
    
    Guard2 -->|NO: Slot Busy| BlockSlot[Block: Previous trade still in progress\nWait for SL or TP fill]
    Guard2 -->|YES: Slot Free| Guard3{Daily Loss Limit Safe?}
    
    Guard3 -->|NO: Loss Breached| BlockCircuit[Hard Lock: Daily Loss Breached\nTrading Halted Today]
    Guard3 -->|YES| Guard4{Time Window Valid?\n09:30 - 15:00 IST}
    
    Guard4 -->|NO| BlockTime[Block: Outside trading window]
    Guard4 -->|YES| Guard5{Symbol Already Traded Today?}
    
    Guard5 -->|YES| BlockDup[Block: No duplicate trades on same stock]
    Guard5 -->|NO| Execute[Place Angel One ROBO Order\nLock 1 Active Trade Slot]
    
    Execute --> Monitor[Active Trade Monitor\nPolls Order Status & Legs]
    Monitor --> ExitEvent{SL or TP Hit or 15:15 Cutoff}
    ExitEvent --> ReleaseSlot[Release Trade Slot\nLog Result to History]
```

### Safety Guard Implementation Rules:
1. **Configurable Max Concurrent Active Trades** (User setting, default: `1`):
   - When set to `1`, the engine acquires a trade slot lock upon order placement.
   - While that trade is open (`open`, `trigger pending`, or active position), **no other stock's breakout will auto-execute**.
   - Only when the active trade is closed (SL hit, TP hit, or squared-off) is the slot released for the next candidate.
2. **Master Auto-Execution Switch**:
   - Defaults to `OFF` (Disarmed).
   - Requires explicit toggle by user with biometric or confirmation dialog.
3. **Daily Max Loss Circuit Breaker**:
   - User configures `Max Daily Loss` (e.g., ₹1,500).
   - If cumulative realized loss reaches this limit, auto-execution is permanently disabled for the day.
4. **Time Window Filter**:
   - Orders are ONLY placed between `09:30 IST` and `15:00 IST`.
   - Never enter in the first 15 minutes (range forming) or the last 30 minutes.

---

## 10. NIFTY Index Options (NFO) Engine & Brokerage Math

### 1. SEBI Regulatory Mandate (Post-Nov 20, 2024 Revision)
- **Lot Size**: NIFTY 50 index options contract lot size is **75 shares** (raised from 25).
- **Indivisibility**: Options contracts cannot be traded in odd quantities; every order must be an integer multiple of 75.
- **Single-Lot Rule**: For retail safety and strict risk preservation, DeltaPulse AI enforces **1 lot (75 shares)** fixed sizing.
> ⚠️ **Superseded (V3, 3-Dec-2026):** NIFTY lot size is **65** from the Jan-2026 contracts (NSE FAOP70616; 75 applied only through the 30-Dec-2025 expiry). The app resolves lot size dynamically from the scrip master with a 65/30 fallback (`OptionIndex.lotSize`) - never hardcode 75.

### 2. Automated ATM Strike Selector
- Formula: `atmStrike = ((spotPrice / 50.0).round()) * 50`.
- Every strike in NIFTY 50 is on a 50-point grid (e.g. 24,150, 24,200, 24,250).
- **Directional Breakout Rules**:
  - `Spot Closes > 15m OR High`: Confirmed Bullish Breakout -> Select **ATM CALL (CE)**.
  - `Spot Closes < 15m OR Low`: Confirmed Bearish Breakdown -> Select **ATM PUT (PE)**.

### 3. Expiry Rollover Engine (Thursday Theta Shield)
- Index options expire weekly on Thursday.
- To protect capital from catastrophic expiry-day theta decay and unpredictable zero-DTE gamma spikes:
  - If today is Thursday and current IST time is **>= 11:30 AM**, the system automatically rolls over to the **next week's Thursday expiry**.
  - Otherwise, the nearest current Thursday is selected.
- **Trading Symbol Convention**: `NIFTY<DD><MMM><YY><STRIKE><CE/PE>` (e.g. `NIFTY28NOV2424200CE`).
> ⚠️ **Superseded (V3, 3-Dec-2026):** NSE index weekly expiry moved to **Tuesday** on 1-Sep-2025 (NSE FAOP68747; holiday → previous trading day), and **BANKNIFTY weekly expiry was discontinued on 20-Nov-2024** - BANKNIFTY is monthly-only, expiring the **last Tuesday** of the month. The app resolves NIFTY as the nearest Tuesday and BANKNIFTY as the last Tuesday, rolling after 11:30 IST on expiry day (`option_chain_service.dart`).

### 4. Exact Options Brokerage & Friction Breakdown
- **Segment**: `NFO` (NSE Futures & Options).
- **Brokerage**: Flat ₹20 per executed order (Buy ₹20 + Sell ₹20 = ₹40 flat round trip).
- **STT (Securities Transaction Tax)**: 0.10% on sell turnover (premium value).
- **Exchange Charges**: 0.0505% on total turnover.
- **SEBI Turnover Fee**: ₹10 per crore (0.0001%).
- **Stamp Duty**: 0.003% on buy turnover.
- **GST**: 18% on (Brokerage + Exchange + SEBI).
> ⚠️ **Superseded (V3, 3-Dec-2026):** options **STT is 0.15%** of sell premium from **1-Apr-2026** (was 0.10%) and the **NSE options transaction charge is 0.03553%** of premium from **1-Mar-2026** (was 0.0505%). The app's charge model (`brokerage_calculator.dart`) uses STT 0.0015, NSE txn 0.0003553, ₹40 round-trip brokerage, ₹10/cr SEBI, 0.003% stamp and 18% GST; the 75-qty case study below must be recomputed at lot 65 and the current rates before quoting it.

#### Round-Trip Trade Case Study (1 Lot = 75 Qty):
- Entry: Bought @ ₹120.00 (Buy Turnover: ₹9,000)
- Target Exit (+30 pts / 2R): Sold @ ₹150.00 (Sell Turnover: ₹11,250)
- Gross Profit: `(150 - 120) * 75 = ₹2,250.00`
- Total Charges:
  - Brokerage: ₹40.00
  - STT: ₹11.25
  - Exchange: ₹10.23
  - SEBI: ₹0.02
  - Stamp Duty: ₹0.27
  - GST: ₹9.05
  - **Total Frictional Charges**: **₹70.82**
- **Net Take-Home Profit**: **₹2,179.18**
- **Brokerage Friction Ratio**: **3.15%** (Over 96.8% of gross profit is retained in cash!).

### 5. Institutional Safety Guardrails:
- **Stop-Loss**: -15 points = **Max Loss -₹1,125.00** (Strictly within daily loss circuit breaker of ₹1,500).
- **Target**: +30 points (1:2 R:R) = **Target Reward +₹2,250.00**.
- **Auto-Breakeven**: As soon as option premium rises by +15 points (+1.0R gain), stop-loss is automatically adjusted to entry price, making the trade 100% risk-free.
- **Mandatory Square-off**: 15:15 IST hard cutoff for any open option position.
> ⚠️ **Superseded (V3, 3-Dec-2026):** under CAS (3-Aug-2026) the broker auto-squares equity MIS at **15:10** and NSE F&O at **15:20**, rejects order entry **15:15-15:20** and charges ~₹20+GST/order; an 80% MTM breach also force-closes. Target an app-driven exit at **15:00-15:05** and keep 15:15 only as the hard backstop.
- **SmartAPI Variety**: RMS enforces `variety: "NORMAL"` with `producttype: "INTRADAY"` on F&O options; bracket OCO stops are maintained on-device.

---

## 11. Spot-Anchored Continuous Option Valuation & Breakout Protection

### Black-Scholes Delta (0.50) Model for Active Option Positions
To eliminate pricing discrepancies between order execution and real-time tick monitoring:
1. When an option trade is executed, the current underlying NIFTY 50 spot price is recorded as `entrySpot`.
2. Real-time active tick monitoring evaluates mark-to-market prices directly anchored to spot:
   - Call Option: `OptionPrice = EntryPrice + 0.50 * (CurrentSpot - EntrySpot)`
   - Put Option: `OptionPrice = EntryPrice - 0.50 * (CurrentSpot - EntrySpot)`
3. At the exact second of entry, `CurrentSpot == EntrySpot`, so `OptionPrice == EntryPrice` (zero discontinuity).
4. As the index moves, the option premium mirrors realistic at-the-money delta sensitivity ($\Delta = 0.50$):
   - +30 spot trend -> +15 option points -> Triggers +1R Auto-Breakeven.
   - +60 spot trend -> +30 option points -> Triggers +2R Target (+₹2,250 net gain).
   - -30 spot reversal -> -15 option points -> Triggers Stop-Loss (-₹1,125 max risk).

### Breakout Confirmation & In-Range Re-entry Lock
- A breakout is confirmed if and only if:
  1. Current live spot is strictly outside the 15-minute range (`liveSpot > orHigh` for CE, `liveSpot < orLow` for PE).
  2. At least one completed 5-minute bar after 09:30 closed outside the range.
- If live spot returns within the opening range (`orLow <= liveSpot <= orHigh`), the breakout is classified as mean-reverting / in-range; status returns to `waiting` and no trades are permitted.
- Opening Range lock: Before 09:30 IST, status is strictly locked to `forming`.

---

## 12. Institutional Options Suite: Greeks, PCR, Multi-Index (V11 Release)

### 1. Real-Time Black-Scholes Greeks Engine (`OptionGreeks`)
- Evaluates live Greeks for any contract:
  - **Delta ($\Delta$)**: Sensitivity of option premium to spot ($0.05$ to $0.95$).
  - **Theta ($\Theta$)**: Daily time decay in rupees per share (e.g. `-₹12.5/d`), helping avoid excessive holding costs.
  - **Gamma ($\Gamma$)**: Acceleration rate of delta per 100 pt spot move.
  - **Vega ($\nu$)**: Rupee premium sensitivity per 1% move in Implied Volatility.
  - **IV (%)**: Implied Volatility percentage (~13.5% default India VIX).

### 2. Multi-Index Options Engine: NIFTY 50 & BANK NIFTY
- Seamless 1-tap switching between India's top two liquid index derivatives:
  - **NIFTY 50**: 75 shares/lot, strike interval 50 pts, Thursday expiry, default SL 15 pts / Target 30 pts.
  - **BANK NIFTY**: 30 shares/lot (post-SEBI revision), strike interval 100 pts, Wednesday expiry, default SL 35 pts / Target 70 pts (max loss ₹1,050 per lot, strictly within ₹1,500 daily circuit limit).
> ⚠️ **Superseded (V3, 3-Dec-2026):** NIFTY is **65 shares/lot** (not 75) since the Jan-2026 contracts and expires **Tuesday** weekly (not Thursday); BANKNIFTY has had **no weekly expiry since 20-Nov-2024** - it is monthly, on the **last Tuesday** (not Wednesday).

### 3. Smart Strike Moneyness (ATM, ITM, OTM) & 5-Strike Ladder
- **Moneyness Selector**:
  - `ATM (Delta 0.50)`: Balanced standard breakout entry.
  - `ITM (Delta ~0.65)`: 1 strike in-the-money for stronger directional momentum and lower theta decay.
  - `OTM (Delta ~0.35)`: 1 strike out-of-the-money for budget scalp entries with lower margin requirement.
- **5-Strike Option Chain Ladder**:
  - Collapsible drawer showing: `Call Premium | Call Delta | Strike Price (ATM ★) | Put Delta | Put Premium`.

### 4. Put-Call Ratio (PCR) & Market Sentiment Engine
- Derives live Put-Call Ratio from index momentum and volume dynamics:
  - `PCR >= 1.15`: 🟢 Bullish Put Writing Support.
  - `PCR <= 0.85`: 🔴 Bearish Call Writing Resistance.
  - `PCR 0.86 - 1.14`: 🟡 Neutral Rangebound Sentiment.
- Includes 0-DTE expiry day badge on Thursdays/Wednesdays.
> ⚠️ **Superseded (V3, 3-Dec-2026):** the 0-DTE badge applies to **Tuesday** NIFTY expiries (and the last Tuesday for the monthly BANKNIFTY contract), not Thursday/Wednesday.

### 5. Dynamic Profit-Lock Trailing Stop (+1.5R Lock)
- In `TradeSlotManager.updateLiveTick()`:
  - At `+1.0R`: SL auto-locks to entry (risk-free breakeven).
  - At `+1.5R`: Trailing SL locks in at `+0.5R` (+₹562 guaranteed profit per lot!).
  - Prevents profitable trades from reversing into breakeven or losing trades on sharp pullbacks.

---

## 13. ArthOrb V2.0 SmartAPI Live-Parity Audit & Production Hardening

### 1. Live NFO Contract Resolution (`ScripMasterService`)
- `getNfoOptionResolution` resolves exact SmartAPI NFO `symboltoken` and `lotSize` via SmartAPI `searchScrip` (`_searchScripSmartApiFull`) and 15-second cached `OpenAPIScripMaster.json`, returning `NfoScripResolution(token, lotSize, isVerified)`.
- `TradeSlotManager.attemptOptionExecute` strictly enforces `isVerified == true` before dispatching a live NFO order (`exchangeType = 2`), preventing synthetic hash tokens from reaching SmartAPI.

### 2. Automated Session Recovery & Tick Compliance (`AngelApiService`)
- `ensureSession`, `_authedPost`, and `_authedGet` detect HTTP `401` and Angel One error codes (`AB1000`, `AB1010`, `AG8001`, `AG8002`) or expired-token messages and automatically re-authenticate via TOTP.
- `placeRoboOrder` and `placeOptionOrder` round and validate prices against `ScripMasterService.roundToTick` (0.05 INR NSE/NFO tick grid).

### 3. Live Margin, Broker LTP Polling & Real Exit Dispatch (`TradeSlotManager`)
- Live entries validate broker buying power via `AngelApiService.getAvailableCash` and query real-time LTP (`AngelApiService.getLtpData`).
- `SmartStreamService.subscribeTokens` accepts `exchangeType` (`1` for NSE equities, `2` for NFO options) and exposes `disconnect()`.
- `_startActiveMonitor` polls `AngelApiService.getLtpData` for open Live trades, and `_executeLiveBrokerExit` checks order book / fill state before calling `AngelApiService.placeMarketExitOrder` or `cancelOrder(variety: ...)`, ensuring SL, Target, and `emergencySquareOff` actually flatten filled broker positions on NFO and NSE. Local partial scale-out is bypassed on live equity ROBO bracket orders.

---

## 14. ArthOrb V2.1 Background Execution & Synchronous Persistence

### 1. Synchronous Disk Commit
- Replaced asynchronous in-memory `apply()` with synchronous `commit()` in native Android SharedPreferences, preventing config loss when the app is swiped away from Recents or cold-started.

### 2. High-Frequency Live Data Sync & Background Service
- `TradingForegroundService` runs with `foregroundServiceType="dataSync"` and sticky ongoing notification, holding `PowerManager.PARTIAL_WAKE_LOCK`.
- Prompts user for `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` so Android Doze mode does not pause the 2-second live price sync or order exit monitor when the phone display is turned off.

### 3. Master Ledger Data Model (`allTradeLedger`)
- All closed trades (both Paper and Live) are permanently preserved in `arthorb_all_trade_ledger`. Date rollovers only reset daily trade counters, ensuring historical P&L, taxes, and win-loss records across Day, Week, Month, and Year are never wiped.

---

## 15. ArthOrb implementation delta (Dec 2026)

> **Numbering note:** this is the V3 addendum referenced as "§12" by the 3-Dec-2026 handoff. The historical `## 12. Institutional Options Suite` above is legacy V11 content. Canonical current state stays [`COPILOT_CONTEXT.md`](COPILOT_CONTEXT.md); a copilot resuming integration should read `COPILOT_CONTEXT.md` §6 + this section, then V3.3 before touching the live order path.

| This blueprint says (historical) | App now does (verified in code, 3-Dec-2026) | Where |
|:---|:---|:---|
| ROBO/BO bracket is the primary order type | **Limit-only primary path**: NORMAL + LIMIT + INTRADAY equity and option entries, priced with `limitPriceWithOffset` (default offset 0.05 percent points) and tagged with `buildOrderTag` (`AO-<SYM>-<base36>`, ≤20 chars). ROBO / legacy option order only when `EnhancementConfig.useLimitOrdersOnly == false`; a failed limit entry is returned and **never** retried into the legacy path (double-position guard). | `trade_slot_manager.dart:1164`, `:1581`; `angel_api_service.dart:1145` |
| Broker bracket legs (child SL/target) protect the trade | **Protective SL-M after confirmed fill**: the entry must reach terminal COMPLETE (`_entryFillConfirmed`, 8 s poll) before a `STOPLOSS` / `SL-M` stop is placed; multi-slice entries skip it (only the first child id is known). Every local stop move (auto-BE, profit lock, technical trail, manual BE) re-syncs the broker trigger via `modifyOrder`; if the modify fails the stale stop is cancelled and the app OCO takes over. | `trade_slot_manager.dart:261`, `:335`, `:370`, `:2003` |
| Exit on app monitor; cancel anything first | **Cancel-after-confirm exit**: place the market exit → require a terminal COMPLETE → only then cancel the resting protective SL-M. Unconfirmed exits keep the trade active with the broker stop in force, rethrottled (12 s) and alerted; P&L is never booked on an unconfirmed exit. | `trade_slot_manager.dart:1792`, `:1907` |
| Poll order status every 3-5 s (10 req/s assumed) | **Reconciliation / verify-before-trust**: HTTP `status: true` is treated as unknown; `awaitTerminalStatus` polls order details and fails on REJECTED / CANCELLED / `AB*`; freeze quantities are sliced into whole-lot child orders; basket margin is pre-checked against RMS cash (fail-open on unknown, hard-block only on a numeric shortfall; exits bypass). | `order_reconciliation_service.dart:41`, `:99`; `trade_slot_manager.dart:190`, `:234`, `:1584` |
| Re-login whenever the token dies | **Auth circuit breaker** (15→30→60→120→300→900 s backoff, credential-fingerprint reset, no network/TOTP while open) plus a session-health probe with one re-login retry - see V3.4. | `angel_api_service.dart:129`, `:1069` |
| Yahoo quotes for the scanner, synthetic candles | **Real-data market layer**: SmartAPI batched LTP (≤50/request) + windowed historical candles (2/s limiter, 60 s intraday / 5 min daily caches, window splitting, transport fallback) drive ORB / VWAP / ATR / RVOL; Yahoo stays the automatic fallback when broker data is unavailable (no credentials, outside hours, partial bars). SmartStream v2 reconnect/backoff + tick staleness feed the live monitor; the order feed client exists but is not auto-started. | `smartapi_market_data.dart:31`; `trading_engine.dart:182`, `:275`; `smart_stream_service.dart:26` |
| 15:15 broker RMS auto square-off | **CAS-aware self square-off**: the app exits at 15:05 (`selfSquareOffTime`) ahead of the broker's equity MIS 15:10 / NSE F&O 15:20 cutoffs; 15:15 remains the unbypassable in-app invariant/backstop, and broker entry 15:15-15:20 is rejected. | `trade_slot_manager.dart:2648`, `:2696`; `enhancement_config.dart:165` |

**Residual external items (cannot be closed from app code)**

1. **Static-IP relay / VPS** - after 1-Apr-2026 the order path cannot legally run from mobile data. Choose signals-only, home static IPv4, or a VPS/static-IP relay (`COPILOT_CONTEXT.md` §9).
2. **Real OI / IV / PCR feed** - helpers and provenance flags exist, but the UI stays synthetic and labelled until a real chain or a verified quote field is wired (`COPILOT_CONTEXT.md` §11 item 2).
3. **Live-credential verification / CI on live creds** - quote field names, SL-M acceptance, margin leg keys, order-status key, postback / order-WS availability and static-IP behaviour all need one funded-account smoke run behind the registered static IP (V3.3). These must stay **out of CI** until then; all live-credential checks are isolated in the service layer and fail soft.
4. **NSE holiday master** - expiry resolution accepts a holiday set; callers currently pass weekends only (data-maintenance task).
5. **Partial-fill entries** - a partially-filled limit entry is cancelled and not recorded; validate in a paper/live smoke test before trusting.
6. **Order-status WS is not auto-started** - reconciliation currently polls order details / trade book; wire `connectOrderFeed` at login only after its heartbeat (~10 s documented vs the client's 30 s) and payload are live-verified.
