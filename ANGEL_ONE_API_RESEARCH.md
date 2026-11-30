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
| `L32 - L48` | **0. AI Instructions & Token-Saving Protocol** | Read limits, targeted lookups, update rules for future copilots |
| `L49 - L85` | **1. SmartAPI Architecture & Base URLs** | Hostnames, environments, protocol requirements, API versioning |
| `L86 - L145` | **2. Authentication, TOTP & Session Lifecycle** | MPIN, TOTP RFC 6238, loginByPassword, JWT Token, Refresh Token |
| `L146 - L195` | **3. Instrument Token Lookup (Scrip Master)** | OpenAPIScripMaster.json, symbol to token mapping, local caching |
| `L196 - L275` | **4. Order Placement Engine (ROBO / Bracket Order)** | Endpoint, ROBO/BO variety, point-difference rule (squareoff/stoploss/trail) |
| `L276 - L335` | **5. Order Book, Lifecycle & Active Monitoring** | getOrderBook, details/{uniqueorderid}, parent-child leg states, OCO |
| `L336 - L385` | **6. Position Book & Real-Time P&L** | getPosition, net quantity, realized/unrealized P&L, emergency flatten |
| `L386 - L430` | **7. Network Headers, Rate Limits & Throttling** | 10 req/s order limit, 1 req/s orderbook limit, mandatory IP headers |
| `L431 - L480` | **8. Error Codes, RMS Rejections & Recovery** | Session expiration, margin shortfalls, circuit bands, retry backoff |
| `L481 - L540` | **9. Automated Trading Concurrency & Safety Guard Architecture** | Master switch, Max Active Trades lock (1 trade mutex), Daily loss circuit |
| `L541 - L620` | **10. NIFTY Index Options (NFO) Engine & Brokerage Math** | Post-Nov 2024 SEBI lot (75), strike math, Thursday rollover, friction analysis |
| `L428 - L475` | **13. ArthOrb V2.0 SmartAPI Live-Parity Audit & Production Hardening** | NFO `searchScrip` resolution, auto JWT retry, `getLtpData` polling, `placeMarketExitOrder` |

---

## 0. AI Instructions & Token-Saving Protocol
- **Targeted Reading**: When answering questions or generating code for Angel One API integration, check the index table above and read ONLY the relevant line slice (e.g. 30-50 lines). Never ingest the full document into context if a single section answers the query.
- **Critical SmartAPI Nuance**: In Angel One's `ROBO` (Bracket Order) API, `stoploss` and `squareoff` are **relative point differences**, NOT absolute price levels! Passing absolute prices will trigger RMS rejection.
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

---

## 5. Order Book, Lifecycle & Active Monitoring

### Checking Order Status
SmartAPI provides two methods:
1. **Individual Order Status** (Recommended, 10 req/s):
   - `GET /rest/secure/angelbroking/order/v1/details/{uniqueorderid}`
2. **Complete Order Book** (1 req/s throttling):
   - `GET /rest/secure/angelbroking/order/v1/getOrderBook`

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

### Polling Best Practice
To prevent `403 Forbidden` ("Exceeded access rate"):
- Do NOT poll `getOrderBook` in a tight loop.
- Poll `/details/{uniqueorderid}` every 3–5 seconds during active orders.
- During idle standby, poll only once every 25–30 seconds.

---

## 8. Error Codes, RMS Rejections & Recovery

| Error Code | Meaning | Root Cause | Automatic Action / Recovery |
|:---|:---|:---|:---|
| `AB1000` | Invalid Token | JWT expired or revoked | Re-authenticate via `generateTokens` or login |
| `AB1004` | Invalid Credentials | Wrong Client Code or MPIN | Alert user in settings to verify credentials |
| `AB2000` | RMS Rule Violation | Insufficient margin or stock in ban | Log reason, cancel auto-trigger, alert user |
| `AB2001` | Order Outside Circuit Limit | Price beyond daily upper/lower band | Validate with live market bounds |
| `403 Forbidden` | Rate Limit Exceeded | Queried API too fast | Apply exponential backoff (wait 2s, retry) |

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

### 4. Exact Options Brokerage & Friction Breakdown
- **Segment**: `NFO` (NSE Futures & Options).
- **Brokerage**: Flat ₹20 per executed order (Buy ₹20 + Sell ₹20 = ₹40 flat round trip).
- **STT (Securities Transaction Tax)**: 0.10% on sell turnover (premium value).
- **Exchange Charges**: 0.0505% on total turnover.
- **SEBI Turnover Fee**: ₹10 per crore (0.0001%).
- **Stamp Duty**: 0.003% on buy turnover.
- **GST**: 18% on (Brokerage + Exchange + SEBI).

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
