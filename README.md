# HybridEA (MetaTrader 5)

**HybridEA** is a modular automated trading system (Expert Advisor) built for **MetaTrader 5 (MQL5)** and tailored for **XAUUSD (Gold)**. It combines multi-factor **Market Intelligence**, regime-adaptive **Trend & Sideway** execution, **Basket & Position Management**, **DCA**, **Hedge**, and **Smart Pruning** into a clean, extensible architecture.

---

## 1. Directory Architecture

The project resides directly inside the MetaTrader 5 `MQL5/` directory:

```text
MQL5/
├── Experts/
│   └── HybridEA.mq5                  # Entry point & EA lifecycle management
│
├── Include/
│   └── HybridEA/
│       ├── Core/                     # Configuration, state machine, context & logging
│       │   ├── EAConfig.mqh
│       │   ├── EAEnums.mqh
│       │   ├── EAState.mqh
│       │   ├── Logger.mqh
│       │   └── TradeContext.mqh
│       │
│       ├── Market/                   # Market regime & structural intelligence (M15)
│       │   ├── MarketAnalyzer.mqh
│       │   ├── MarketRegime.mqh
│       │   ├── TrendDetector.mqh
│       │   ├── VolatilityAnalyzer.mqh
│       │   └── MarketStructure.mqh
│       │
│       ├── Indicators/               # Centralized indicator handle wrappers
│       │   ├── IndicatorManager.mqh
│       │   ├── MovingAverage.mqh
│       │   ├── ADXIndicator.mqh
│       │   └── ATRIndicator.mqh
│       │
│       ├── Strategies/               # Signal generation modules (Trend, Sideway, Price Action)
│       │   ├── IStrategy.mqh
│       │   ├── TrendStrategy.mqh
│       │   ├── SidewayStrategy.mqh
│       │   └── PriceAction.mqh
│       │
│       ├── Recovery/                 # Recovery engine, DCA, Hedge & Smart Pruning
│       │   ├── RecoveryManager.mqh
│       │   ├── DCAEngine.mqh
│       │   ├── HedgeManager.mqh
│       │   ├── SmartPruning.mqh
│       │   ├── PruningScorer.mqh
│       │   └── BasketOptimizer.mqh
│       │
│       ├── Position/                 # Position tracking, basket PnL, TP & Trailing
│       │   ├── PositionManager.mqh
│       │   ├── BasketManager.mqh
│       │   ├── TakeProfitManager.mqh
│       │   └── TrailingManager.mqh
│       │
│       ├── Risk/                     # Risk limits, equity protection & margin monitoring
│       │   ├── RiskManager.mqh
│       │   ├── EquityProtection.mqh
│       │   ├── ExposureManager.mqh
│       │   └── MarginMonitor.mqh
│       │
│       ├── Execution/                # Order validation, execution & trade transactions
│       │   ├── OrderExecutor.mqh
│       │   ├── OrderValidator.mqh
│       │   └── TradeTransaction.mqh
│       │
│       └── Utils/                    # Shared utility helpers
│           ├── MathUtils.mqh
│           ├── PriceUtils.mqh
│           ├── TimeUtils.mqh
│           └── ArrayUtils.mqh
│
├── Presets/                          # Ready-to-use parameter presets
│   ├── Conservative.set
│   ├── Balanced.set
│   └── Aggressive.set
│
└── Files/
    └── HybridEA/
        └── Logs/                     # Runtime & backtest log output directory
```

---

## 2. Development Roadmap

- [x] **Phase 1 – Core Architecture:** EA lifecycle management, centralized configuration & validation (`S_EAConfig`), operating state machine (`CEAState`), shared `CTradeContext`, and structured `CLogger`.
- [x] **Phase 2 – Market Analyzer:** Centralized indicator handle management on `M15` (`SMA16`, `EMA50`, `EMA200`, `ADX14`, `DI+/DI-`, `ATR14`), strictly evaluating closed candles (`shift = 1`).
- [x] **Phase 3 – Market Intelligence:**
  - `CTrendDetector`: Multi-factor trend scoring (`0–100`) and confidence filtering.
  - `CMarketStructure`: Confirmed pivot swing detection (`HH`, `HL`, `LH`, `LL`) plus close-confirmed `BOS` and `CHoCH`.
  - `CVolatilityAnalyzer`: Relative volatility classification (`LOW`, `NORMAL`, `HIGH`, `EXTREME`) comparing current `ATR(14)` against its 20-bar closed average.
- [ ] **Upcoming Phases:** Order Execution & Position Tracking, Risk Management, Trend & Sideway Strategies, DCA / Hedge & Smart Pruning.

---

## 3. Installation & Compilation

1. Copy `Experts/`, `Include/`, `Presets/`, and `Files/` into your MetaTrader 5 `MQL5/` data folder (or clone this repository directly into `MQL5/`).
2. Open `Experts/HybridEA.mq5` in **MetaEditor** and press **F7 (Compile)** — verify `0 errors, 0 warnings`.
3. Open **MetaTrader 5**, attach `HybridEA` to an **XAUUSD** chart (or run it in **Strategy Tester**), and inspect the **Experts** tab for initialization and market intelligence logs.
