# DayTrader AI -- Mobile (Android APK)

Super-advanced standalone mobile day-trading assistant built with **Flutter 3.47** and **Dart 3.13**.

## 📱 Features

- **Multi-Market Support**:
  - 🇮🇳 **India (NSE & BSE)**: Nifty 50 stocks with 15-minute Opening Range Breakout (ORB) and **Angel One** copy-paste ticket format.
  - 🇺🇸 **United States (NYSE & NASDAQ)**: Mega-cap tech and equities with 9:30 AM ET opening breakouts.
  - 🪙 **Global Crypto (24/7)**: Continuous 24/7 rolling breakouts for BTC, ETH, SOL, XRP.
- **Standalone On-Device Analysis**:
  - Direct HTTPS connection to public market feeds. Zero backend servers or laptops required.
- **Fintech Dark Mode UI**:
  - Obsidian surface, Neon Emerald Green profits, and Cyber Blue metrics.
  - Live Opening Range support & resistance gauge.
- **1-Tap Angel One Mobile Order Execution**:
  - Formats order payload directly into clipboard in 1 tap.
  - Open Angel One app and paste or match fields in 5 seconds.
- **Simulate Mode**:
  - Test breakout alerts, sounds, and order tickets even when markets are closed over the weekend.

## 🚀 Installation on Android Phone

Once built, the APK file is located at:
`build/app/outputs/flutter-apk/app-release.apk`

### Option 1: Direct Transfer
1. Copy `app-release.apk` to your phone via USB cable, Google Drive, or WhatsApp.
2. Tap the APK file on your phone and tap **Install**.
   *(Enable "Install unknown apps" in Android settings if prompted).*

### Option 2: ADB Install (if connected via USB)
```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```
