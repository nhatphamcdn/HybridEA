#property copyright "HybridEA"
#property version   "1.30"
#property description "Hybrid Trend and Sideway Trading EA"

#include <Trade/Trade.mqh>

#include <HybridEA/Core/EAEnums.mqh>
#include <HybridEA/Core/EAConfig.mqh>
#include <HybridEA/Core/EAState.mqh>
#include <HybridEA/Core/Logger.mqh>
#include <HybridEA/Core/TradeContext.mqh>

#include <HybridEA/Market/MarketAnalyzer.mqh>

#include <HybridEA/Strategies/TrendStrategy.mqh>
#include <HybridEA/Strategies/SidewayStrategy.mqh>
#include <HybridEA/Strategies/StrategyEngine.mqh>
#include <HybridEA/Strategies/StrategySignal.mqh>

#include <HybridEA/Position/PositionManager.mqh>
#include <HybridEA/Position/PositionLimits.mqh>
#include <HybridEA/Position/BasketManager.mqh>
#include <HybridEA/Risk/RiskManager.mqh>
#include <HybridEA/Recovery/RecoveryManager.mqh>

//==================================================
// INPUT PARAMETERS
//==================================================

input group "=== GENERAL ==="
input string InpSymbol          = "";
input ulong  InpMagicNumber     = 26120101;
input int    InpDeviationPoints = 20;

input group "=== TIMEFRAMES ==="
input ENUM_TIMEFRAMES InpContextTF = PERIOD_H1;
input ENUM_TIMEFRAMES InpEntryTF   = PERIOD_M15;

input group "=== MONEY MANAGEMENT & LIMITS ==="
input double InpInitialLot            = 0.01;
input bool   InpUseDynamicLot         = true;
input double InpRiskPerTradePct       = 2.5;
input double InpMaxLotSize            = 2.00;
input bool   InpUsePositionCaps       = true;
input int    InpCapTrendPositions     = 0;
input int    InpCapSidewayPositions   = 0;
input int    InpCapRecoveryPositions  = 0;
input int    InpCapHedgePositions     = 0;
input int    InpCapTotalPositions     = 1;
input bool   InpUseRiskLocks          = false;
input double InpDailyLossCapPct       = 0.0;
input double InpMaxEquityDDPct        = 0.0;

input group "=== INITIAL SL / TP ==="
input bool   InpUseInitialStopLoss    = true;
input int    InpSwingLookback         = 8;
input int    InpMaxStopLossPoints     = 3000;
input int    InpSLBufferPoints        = 150;
input double InpRiskRewardRatio       = 1.8;

input group "=== STRATEGIES & ENTRY FLOW ==="
input bool   InpEnableTrend           = true;
input bool   InpEnableSideway         = true;
input bool   InpTradeInTransition     = false;
input bool   InpAllowBothDirections   = false;
input bool   InpUseH1TrendFilter      = true;
input bool   InpUseSessionFilter      = true;
input int    InpSessionStartHour      = 8;
input int    InpSessionEndHour        = 20;
input int    InpBaseEntrySpacingPts   = 250;
input bool   InpEnableDCA             = false;
input bool   InpUseHedgeShield        = false;

input group "=== BASKET, PROFIT RUNNER & BREAKEVEN EXIT ==="
input bool   InpEnableBasketTP           = false;
input double InpBasketTargetUSD          = 5.00;
input bool   InpScaleTPByLots            = true;
input double InpLotTPScaleFactor         = 0.50;
input bool   InpEnableBasketTrailing     = false;
input double InpRunnerStartUSD           = 3.00;
input double InpRunnerGivebackUSD        = 0.90;
input bool   InpEnableRecoveryBE         = false;
input double InpRecoveryBEProfitUSD      = 0.35;
input bool   InpEnableWinnerHarvest      = false;
input double InpHarvestTriggerUSD        = 1.80;
input double InpHarvestGivebackUSD       = 0.50;
input bool   InpUseBasketStopLoss        = false;
input double InpBasketMaxLossMoney       = 150.00;
input int    InpBasketBreakevenHours     = 0;
input int    InpBasketMaxHoldHours       = 0;

input group "=== CYCLE-PROFIT SMART PRUNING & BAD-POS CLEAR ==="
input bool   InpEnableSmartPruning       = false;
input bool   InpEnableCrossBasketPruning = false;
input bool   InpEnableProfitPools        = false;
input double InpFastPoolRatio            = 0.30;
input int    InpFastPrunePts             = 500;
input double InpSniperPoolRatio          = 0.30;
input int    InpBadPosClearPts           = 1800;
input double InpPoolWarChestUSD          = 20.00;
input double InpPruningMinProfit         = 0.05;
input double InpPruningBuffer            = 0.05;

input group "=== SMART DCA RECOVERY (0 = UNLIMITED) ==="
input int    InpDCAMaxLayers       = 0;
input int    InpSmartDCAStepPts    = 850;
input double InpSmartDCAMultiplier = 1.60;
input double InpSmartDCAMaxLot     = 0.04;

input group "=== HEDGE SHIELD (OFF BY DEFAULT) ==="
input double InpHedgeTriggerUSD  = 25.0;
input double InpHedgeReleaseUSD  = 0.0;
input double InpHedgeLotRatio    = 0.50;

input group "=== DEBUG ==="
input bool InpDebugLogs = false;

//==================================================
// GLOBAL OBJECTS
//==================================================

S_EAConfig g_config;

CEAState      g_state;
CLogger       g_logger;
CTradeContext g_context;

CMarketAnalyzer g_market_analyzer;
CStrategyEngine g_strategy_engine;

CPositionManager g_position_manager;
CPositionLimits  g_position_limits;
CBasketManager   g_basket_manager;
CRiskManager     g_risk_manager;
CRecoveryManager g_recovery_manager;

CTrade g_trade;

SMarketSnapshot g_market_snapshot;
bool            g_market_snapshot_valid = false;

datetime g_last_entry_bar_time       = 0;
datetime g_last_executed_signal_time = 0;

int g_h1_ema20_handle = INVALID_HANDLE;
int g_h1_ema50_handle = INVALID_HANDLE;
int g_h1_atr_handle   = INVALID_HANDLE;

bool IsDirectionAlignedWithH1Trend(
   const string symbol,
   const ENUM_TRADE_DIRECTION direction
)
{
   if(!InpUseH1TrendFilter)
      return true;

   if(g_h1_ema20_handle == INVALID_HANDLE ||
      g_h1_ema50_handle == INVALID_HANDLE ||
      g_h1_atr_handle == INVALID_HANDLE)
      return true;

   double e20[1], e50[1], atr[1];
   if(CopyBuffer(g_h1_ema20_handle, 0, 1, 1, e20) != 1 ||
      CopyBuffer(g_h1_ema50_handle, 0, 1, 1, e50) != 1 ||
      CopyBuffer(g_h1_atr_handle,   0, 1, 1, atr) != 1)
      return true;

   double h1_close = iClose(symbol, PERIOD_H1, 1);
   if(h1_close <= 0.0 || e20[0] <= 0.0 || e50[0] <= 0.0 || atr[0] <= 0.0)
      return true;

   // Strong H1 uptrend: allow BUY freely, block counter-trend SELL.
   bool strong_h1_bull =
      (h1_close > e20[0] && e20[0] > e50[0] &&
       (h1_close - e50[0]) > atr[0] * 0.35);

   // Strong H1 downtrend: allow SELL freely, block counter-trend BUY.
   bool strong_h1_bear =
      (h1_close < e20[0] && e20[0] < e50[0] &&
       (e50[0] - h1_close) > atr[0] * 0.35);

   if(direction == DIRECTION_SELL && strong_h1_bull)
      return false;

   if(direction == DIRECTION_BUY && strong_h1_bear)
      return false;

   return true;
}

//==================================================
// CONFIGURATION
//==================================================

void LoadConfiguration()
{
   g_config.SetDefaults();

   g_config.symbol       = InpSymbol;
   g_config.magic_number = InpMagicNumber;

   g_config.context_timeframe = InpContextTF;
   g_config.entry_timeframe   = InpEntryTF;

   g_config.initial_lot = InpInitialLot;

   g_config.enable_position_limits = InpUsePositionCaps;
   g_config.max_trend_positions    = InpCapTrendPositions;
   g_config.max_sideway_positions  = InpCapSidewayPositions;
   g_config.max_dca_positions      = InpDCAMaxLayers;
   g_config.max_recovery_positions = InpCapRecoveryPositions;
   g_config.max_hedge_positions    = InpCapHedgePositions;
   g_config.max_total_positions    = InpCapTotalPositions;

   g_config.enable_risk_limits          = InpUseRiskLocks;
   g_config.daily_loss_limit_percent    = InpDailyLossCapPct;
   g_config.max_equity_drawdown_percent = InpMaxEquityDDPct;

   g_config.enable_trend         = InpEnableTrend;
   g_config.enable_sideway       = InpEnableSideway;
   g_config.enable_dca           = InpEnableDCA;
   g_config.enable_hedge         = InpUseHedgeShield;
   g_config.enable_smart_pruning = InpEnableSmartPruning;

   g_config.debug_mode = InpDebugLogs;
}

//==================================================
// PRICE / VOLUME NORMALIZATION
//==================================================

double NormalizeTradePrice(
   const string symbol,
   const double price,
   const bool round_up
)
{
   double tick_size = SymbolInfoDouble(
      symbol,
      SYMBOL_TRADE_TICK_SIZE
   );

   int digits = (int)SymbolInfoInteger(
      symbol,
      SYMBOL_DIGITS
   );

   if(tick_size <= 0.0)
      return NormalizeDouble(price, digits);

   double steps = price / tick_size;

   if(round_up)
      steps = MathCeil(steps - 1e-8);
   else
      steps = MathFloor(steps + 1e-8);

   return NormalizeDouble(steps * tick_size, digits);
}

int GetVolumeDigits(const double volume_step)
{
   for(int digits = 0; digits <= 8; digits++)
   {
      if(MathAbs(
         volume_step - NormalizeDouble(volume_step, digits)
      ) < 1e-8)
      {
         return digits;
      }
   }

   return 8;
}

double NormalizeTradeVolume(
   const string symbol,
   const double requested_volume
)
{
   double min_volume = SymbolInfoDouble(
      symbol,
      SYMBOL_VOLUME_MIN
   );

   double max_volume = SymbolInfoDouble(
      symbol,
      SYMBOL_VOLUME_MAX
   );

   double volume_step = SymbolInfoDouble(
      symbol,
      SYMBOL_VOLUME_STEP
   );

   if(min_volume <= 0.0 ||
      max_volume <= 0.0 ||
      volume_step <= 0.0)
   {
      return 0.0;
   }

   // Do not silently increase requested risk.
   if(requested_volume < min_volume)
      return 0.0;

   double volume = MathMin(
      requested_volume,
      max_volume
   );

   volume = MathFloor(
      volume / volume_step + 1e-8
   ) * volume_step;

   int volume_digits = GetVolumeDigits(volume_step);

   volume = NormalizeDouble(
      volume,
      volume_digits
   );

   if(volume < min_volume || volume > max_volume)
      return 0.0;

   return volume;
}

//==================================================
// POSITION ROLE & BASKET DIRECTIONAL GUARDS
//==================================================

ENUM_POSITION_ROLE GetSignalRole(
   const ENUM_STRATEGY_TYPE strategy
)
{
   if(strategy == STRATEGY_TREND)
      return POSITION_ROLE_TREND;

   if(strategy == STRATEGY_SIDEWAY)
      return POSITION_ROLE_SIDEWAY;

   return POSITION_ROLE_UNKNOWN;
}

bool HasMinimumEntrySpacing(
   const string symbol,
   const ENUM_POSITION_TYPE same_pos_type,
   const double entry_price
)
{
   if(InpBaseEntrySpacingPts <= 0)
      return true;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   if(point <= 0.0)
      return true;

   int same_core_count = g_position_manager.CountCoreByDirection(same_pos_type);

   // Progressive spacing: 200 pts on leg #2, 300 pts on leg #3, 400 pts on leg #4...
   double effective_pts =
      (double)InpBaseEntrySpacingPts * (1.0 + 0.50 * MathMax(0, same_core_count - 1));
   double min_dist = effective_pts * point;

   int total = g_position_manager.PositionsCount();

   for(int i = 0; i < total; i++)
   {
      SPositionData pos;
      if(!g_position_manager.GetPosition(i, pos))
         continue;

      if(pos.type != same_pos_type || !CPositionManager::IsCoreRole(pos.role))
         continue;

      if(MathAbs(entry_price - pos.open_price) < min_dist)
         return false;
   }

   return true;
}

bool CanAddSignalToDirectionBasket(
   const string symbol,
   const ENUM_POSITION_TYPE same_pos_type,
   const double entry_price
)
{
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   if(point <= 0.0)
      return true;

   ENUM_POSITION_TYPE opp_pos_type =
      (same_pos_type == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);

   int    same_count           = 0;
   int    opp_count            = 0;
   double same_net             = 0.0;
   double opp_net              = 0.0;
   double nearest_same_dist_pt = 1e9;

   int total = g_position_manager.PositionsCount();
   for(int i = 0; i < total; i++)
   {
      SPositionData pos;
      if(!g_position_manager.GetPosition(i, pos))
         continue;

      if(!CPositionManager::IsCoreRole(pos.role))
         continue;

      if(pos.type == same_pos_type)
      {
         same_count++;
         same_net += pos.net_profit;

         double abs_dist_pt = MathAbs(entry_price - pos.open_price) / point;
         if(abs_dist_pt < nearest_same_dist_pt)
            nearest_same_dist_pt = abs_dist_pt;
      }
      else if(pos.type == opp_pos_type)
      {
         opp_count++;
         opp_net += pos.net_profit;
      }
   }

   if(same_count == 0)
      return true;

   if(same_net < -0.50)
   {
      // Anti-Deadlock: if BOTH BUY and SELL baskets are simultaneously underwater
      // (trapped between old far-away legs), allow fresh profit-harvesting entries
      // ONLY when price is >= 1400 pts away from every existing leg AND within
      // balance-safe exposure so a single crash can never pile 5+ losing legs!
      int max_safe_core_legs =
         MathMax(2, (int)MathFloor(AccountInfoDouble(ACCOUNT_BALANCE) / 600.0));
      bool both_sides_underwater = (opp_count > 0 && opp_net < -0.50);
      double escape_dist_pts     = MathMax(1400.0, (double)InpBadPosClearPts);

      if(both_sides_underwater &&
         same_count < max_safe_core_legs + 1 &&
         nearest_same_dist_pt >= escape_dist_pts)
         return true;

      return false;
   }

   return true;
}

bool CanOpenDirectionWithExistingBaskets(
   const ENUM_POSITION_ROLE role,
   const ENUM_TRADE_DIRECTION direction,
   string &reason
)
{
   reason = "";

   if(direction != DIRECTION_BUY && direction != DIRECTION_SELL)
   {
      reason = "Invalid trade direction.";
      return false;
   }

   ENUM_POSITION_TYPE same_pos_type =
      (direction == DIRECTION_BUY ? POSITION_TYPE_BUY : POSITION_TYPE_SELL);
   ENUM_POSITION_TYPE opp_pos_type =
      (direction == DIRECTION_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);

   int opp_total =
      (opp_pos_type == POSITION_TYPE_BUY
       ? g_position_manager.BuyPositions()
       : g_position_manager.SellPositions());

   // 1. On Netting accounts, never open an opposite order that would
   // unintentionally close or reverse existing positions.
   ENUM_ACCOUNT_MARGIN_MODE margin_mode =
      (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);

   if(margin_mode != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && opp_total > 0)
   {
      reason = "Opposite position exists on non-hedging (netting) account.";
      return false;
   }

   // 2. If same-direction basket is under active Hedge, skip adding core legs.
   if(g_position_manager.HasHedgeForBasket(same_pos_type))
   {
      reason = "Same-direction basket is currently locked under active HEDGE.";
      return false;
   }

   // 3. When InpAllowBothDirections is true (default), BUY and SELL baskets
   // trade independently at the same time without blocking each other.
   if(!InpAllowBothDirections)
   {
      if(g_position_manager.HasHedgeForBasket(opp_pos_type))
      {
         reason = "Opposite basket is currently locked under active HEDGE.";
         return false;
      }

      int opp_core_count = g_position_manager.CountCoreByDirection(opp_pos_type);

      if(opp_core_count > 0)
      {
         reason = StringFormat(
            "Opposite %s core basket is active (%d position(s)) while opening %s.",
            (opp_pos_type == POSITION_TYPE_BUY ? "BUY" : "SELL"),
            opp_core_count,
            EnumToString(role)
         );
         return false;
      }
   }

   return true;
}

//==================================================
// STRATEGY-AWARE INITIAL STOP LOSS / TAKE PROFIT
//==================================================

bool CalculateInitialStops(
   const string symbol,
   const ENUM_STRATEGY_TYPE strategy_type,
   const ENUM_TRADE_DIRECTION direction,
   const double entry_price,
   const SMarketSnapshot &market,
   double &stop_loss,
   double &take_profit,
   string &reason
)
{
   stop_loss = 0.0;
   take_profit = 0.0;
   reason = "";

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int digits   = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);

   if(point <= 0.0)
   {
      reason = "Invalid symbol point.";
      return false;
   }

   double anchor_low  = 0.0;
   double anchor_high = 0.0;

   if(strategy_type == STRATEGY_SIDEWAY)
   {
      // Sideway SL anchors beyond M15 Support/Resistance structure AND
      // any piercing M1 rejection wick on the last 2 closed entry bars.
      if(!market.structure_valid ||
         !market.structure.latest_low.valid ||
         !market.structure.latest_high.valid)
      {
         reason = "Sideway structure Support/Resistance is not valid.";
         return false;
      }

      double support    = market.structure.latest_low.price;
      double resistance = market.structure.latest_high.price;

      if(support <= 0.0 || resistance <= support)
      {
         reason = "Invalid Sideway Support/Resistance levels.";
         return false;
      }

      anchor_low  = support;
      anchor_high = resistance;

      MqlRates m1_rates[2];
      if(CopyRates(symbol, g_config.entry_timeframe, 1, 2, m1_rates) == 2)
      {
         double m1_low  = MathMin(m1_rates[0].low, m1_rates[1].low);
         double m1_high = MathMax(m1_rates[0].high, m1_rates[1].high);

         anchor_low  = MathMin(anchor_low, m1_low);
         anchor_high = MathMax(anchor_high, m1_high);
      }
   }
   else
   {
      // Trend SL anchors beyond recent entry-timeframe swing high/low.
      int lookback = MathMax(3, InpSwingLookback);

      MqlRates rates[];
      ArraySetAsSeries(rates, true);

      int copied = CopyRates(
         symbol,
         g_config.entry_timeframe,
         1,
         lookback,
         rates
      );

      if(copied < lookback)
      {
         reason = "Not enough candles to calculate Trend swing SL.";
         return false;
      }

      anchor_low  = rates[0].low;
      anchor_high = rates[0].high;

      for(int i = 1; i < copied; i++)
      {
         anchor_low  = MathMin(anchor_low, rates[i].low);
         anchor_high = MathMax(anchor_high, rates[i].high);
      }
   }

   double buffer = InpSLBufferPoints * point;

   if(direction == DIRECTION_BUY)
   {
      stop_loss = NormalizeTradePrice(
         symbol,
         anchor_low - buffer,
         false
      );

      double risk_distance = entry_price - stop_loss;
      double risk_points   = risk_distance / point;

      if(risk_distance <= 0.0)
      {
         PrintFormat(
            "[SL DEBUG] BUY invalid distance | Strategy=%s | Entry=%.*f | AnchorLow=%.*f | SL=%.*f",
            EnumToString(strategy_type),
            digits, entry_price,
            digits, anchor_low,
            digits, stop_loss
         );
         reason = "Invalid BUY stop-loss distance.";
         return false;
      }

      if(risk_distance > InpMaxStopLossPoints * point)
      {
         PrintFormat(
            "[SL DEBUG] BUY SL exceeds max | Strategy=%s | Entry=%.*f | SL=%.*f | RiskPts=%.1f | MaxPts=%d",
            EnumToString(strategy_type),
            digits, entry_price,
            digits, stop_loss,
            risk_points,
            InpMaxStopLossPoints
         );
         reason = "BUY stop-loss exceeds maximum points.";
         return false;
      }

      take_profit = NormalizeTradePrice(
         symbol,
         entry_price + risk_distance * InpRiskRewardRatio,
         true
      );
   }
   else if(direction == DIRECTION_SELL)
   {
      stop_loss = NormalizeTradePrice(
         symbol,
         anchor_high + buffer,
         true
      );

      double risk_distance = stop_loss - entry_price;
      double risk_points   = risk_distance / point;

      if(risk_distance <= 0.0)
      {
         PrintFormat(
            "[SL DEBUG] SELL invalid distance | Strategy=%s | Entry=%.*f | AnchorHigh=%.*f | SL=%.*f",
            EnumToString(strategy_type),
            digits, entry_price,
            digits, anchor_high,
            digits, stop_loss
         );
         reason = "Invalid SELL stop-loss distance.";
         return false;
      }

      if(risk_distance > InpMaxStopLossPoints * point)
      {
         PrintFormat(
            "[SL DEBUG] SELL SL exceeds max | Strategy=%s | Entry=%.*f | SL=%.*f | RiskPts=%.1f | MaxPts=%d",
            EnumToString(strategy_type),
            digits, entry_price,
            digits, stop_loss,
            risk_points,
            InpMaxStopLossPoints
         );
         reason = "SELL stop-loss exceeds maximum points.";
         return false;
      }

      take_profit = NormalizeTradePrice(
         symbol,
         entry_price - risk_distance * InpRiskRewardRatio,
         false
      );
   }
   else
   {
      reason = "Unknown trade direction.";
      return false;
   }

   // Respect broker minimum stop distance.
   int stops_level = (int)SymbolInfoInteger(
      symbol,
      SYMBOL_TRADE_STOPS_LEVEL
   );

   double minimum_distance = stops_level * point;

   if(direction == DIRECTION_BUY)
   {
      if(entry_price - stop_loss < minimum_distance ||
         take_profit - entry_price < minimum_distance)
      {
         PrintFormat(
            "[SL DEBUG] BUY violates stops_level | Entry=%.*f | SL=%.*f | TP=%.*f | MinPts=%d",
            digits, entry_price,
            digits, stop_loss,
            digits, take_profit,
            stops_level
         );
         reason = "BUY SL/TP violates broker stops level.";
         return false;
      }
   }
   else
   {
      if(stop_loss - entry_price < minimum_distance ||
         entry_price - take_profit < minimum_distance)
      {
         PrintFormat(
            "[SL DEBUG] SELL violates stops_level | Entry=%.*f | SL=%.*f | TP=%.*f | MinPts=%d",
            digits, entry_price,
            digits, stop_loss,
            digits, take_profit,
            stops_level
         );
         reason = "SELL SL/TP violates broker stops level.";
         return false;
      }
   }

   return true;
}

//==================================================
// TRADE EXECUTION
//==================================================

bool ExecuteSignal(
   const SStrategySignal &signal
)
{
   string symbol = g_context.Symbol();

   ENUM_POSITION_ROLE role = GetSignalRole(
      signal.strategy_type
   );

   if(role == POSITION_ROLE_UNKNOWN)
   {
      g_logger.Warning("Unsupported strategy role.");
      return false;
   }

   // 1. Risk protection (CRiskManager logs state-transition lock once).
   string risk_reason = "";

   if(!g_risk_manager.CanOpenNewPosition(risk_reason))
   {
      g_logger.Debug(
         "Trade blocked by risk manager: " + risk_reason
      );
      return false;
   }

   // 2. Centralized Total + Role position limits.
   string limit_reason = "";

   if(!g_position_limits.CanOpen(
      g_position_manager,
      role,
      signal.direction,
      limit_reason
   ))
   {
      g_logger.Debug(
         "Trade blocked by position limits: " + limit_reason
      );
      return false;
   }

   // 3. Basket & account directional conflict guard.
   string conflict_reason = "";

   if(!CanOpenDirectionWithExistingBaskets(
      role,
      signal.direction,
      conflict_reason
   ))
   {
      g_logger.Debug(
         "Trade blocked by basket conflict guard: " + conflict_reason
      );
      return false;
   }

   MqlTick tick;

   if(!SymbolInfoTick(symbol, tick))
   {
      g_logger.Error("Cannot get current market tick.");
      return false;
   }

   double entry_price = 0.0;

   if(signal.direction == DIRECTION_BUY)
      entry_price = tick.ask;
   else if(signal.direction == DIRECTION_SELL)
      entry_price = tick.bid;

   if(entry_price <= 0.0)
   {
      g_logger.Error("Invalid entry price.");
      return false;
   }

   ENUM_POSITION_TYPE same_pos_type =
      (signal.direction == DIRECTION_BUY ? POSITION_TYPE_BUY : POSITION_TYPE_SELL);

   if(InpUseSessionFilter)
   {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      bool in_session =
         (InpSessionStartHour <= InpSessionEndHour
          ? (dt.hour >= InpSessionStartHour && dt.hour <= InpSessionEndHour)
          : (dt.hour >= InpSessionStartHour || dt.hour <= InpSessionEndHour));

      if(!in_session)
      {
         g_logger.Debug("Trade skipped: outside configured trading session hours.");
         return false;
      }
   }

   if(!IsDirectionAlignedWithH1Trend(symbol, signal.direction))
   {
      g_logger.Debug("Trade skipped: counter-trend against strong H1 EMA20/EMA50 stack.");
      return false;
   }

   if(!CanAddSignalToDirectionBasket(symbol, same_pos_type, entry_price))
   {
      g_logger.Debug("Trade skipped: same-direction basket is underwater; delegating to progressive DCA.");
      return false;
   }

   if(!HasMinimumEntrySpacing(symbol, same_pos_type, entry_price))
   {
      g_logger.Debug("Trade skipped: within progressive entry spacing of existing leg.");
      return false;
   }

   double stop_loss   = 0.0;
   double take_profit = 0.0;

   if(InpUseInitialStopLoss)
   {
      string stop_reason = "";

      if(!CalculateInitialStops(
         symbol,
         signal.strategy_type,
         signal.direction,
         entry_price,
         g_market_snapshot,
         stop_loss,
         take_profit,
         stop_reason
      ))
      {
         g_logger.Warning(
            "Trade skipped: " + stop_reason
         );
         return false;
      }

      if(g_position_manager.CountCoreByDirection(same_pos_type) >= 1)
      {
         stop_loss   = 0.0;
         take_profit = 0.0;
      }
   }

   double raw_volume = g_config.initial_lot;

   if(InpUseDynamicLot && InpRiskPerTradePct > 0.0)
   {
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      if(balance > 0.0)
      {
         if(stop_loss > 0.0)
         {
            double sl_dist    = MathAbs(entry_price - stop_loss);
            double tick_size  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
            double tick_value = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
            if(sl_dist > 0.0 && tick_size > 0.0 && tick_value > 0.0)
            {
               double loss_per_lot = (sl_dist / tick_size) * tick_value;
               if(loss_per_lot > 0.0)
                  raw_volume = (balance * (InpRiskPerTradePct / 100.0)) / loss_per_lot;
            }
         }
         else
         {
            raw_volume = g_config.initial_lot * (balance / 1000.0);
         }
      }

      if(InpMaxLotSize > 0.0 && raw_volume > InpMaxLotSize)
         raw_volume = InpMaxLotSize;
   }

   double volume = NormalizeTradeVolume(
      symbol,
      raw_volume
   );

   if(volume <= 0.0)
   {
      g_logger.Error(
         "Invalid volume. Check initial lot and broker volume step."
      );
      return false;
   }

   // Check margin availability.
   double required_margin = 0.0;

   ENUM_ORDER_TYPE order_type =
      signal.direction == DIRECTION_BUY
      ? ORDER_TYPE_BUY
      : ORDER_TYPE_SELL;

   if(!OrderCalcMargin(
      order_type,
      symbol,
      volume,
      entry_price,
      required_margin
   ))
   {
      g_logger.Error("OrderCalcMargin failed.");
      return false;
   }

   double free_margin = AccountInfoDouble(
      ACCOUNT_MARGIN_FREE
   );

   if(required_margin > free_margin)
   {
      g_logger.Warning("Insufficient free margin.");
      return false;
   }

   g_trade.SetExpertMagicNumber(g_config.magic_number);
   g_trade.SetDeviationInPoints(InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(symbol);

   string comment = CPositionManager::BuildRoleComment(role);

   bool sent = false;

   if(signal.direction == DIRECTION_BUY)
   {
      sent = g_trade.Buy(
         volume,
         symbol,
         0.0,
         stop_loss,
         take_profit,
         comment
      );
   }
   else
   {
      sent = g_trade.Sell(
         volume,
         symbol,
         0.0,
         stop_loss,
         take_profit,
         comment
      );
   }

   uint retcode = g_trade.ResultRetcode();

   bool accepted =
      sent &&
      (
         retcode == TRADE_RETCODE_DONE ||
         retcode == TRADE_RETCODE_PLACED ||
         retcode == TRADE_RETCODE_DONE_PARTIAL
      );

   if(!accepted)
   {
      g_logger.Error(
         "Order failed. Retcode: " +
         IntegerToString((int)retcode) +
         " - " +
         g_trade.ResultRetcodeDescription()
      );

      return false;
   }

   g_last_executed_signal_time = signal.signal_time;

   g_state.SetState(EA_STATE_TRADING);

   g_logger.Info("========== ORDER EXECUTED ==========");
   g_logger.Info("Symbol: " + symbol);
   g_logger.Info("Strategy: " + EnumToString(signal.strategy_type));
   g_logger.Info("Role: " + EnumToString(role) + " (" + comment + ")");
   g_logger.Info("Direction: " + EnumToString(signal.direction));
   g_logger.Info("Volume: " + DoubleToString(volume, 2));
   g_logger.Info("Entry: " + DoubleToString(g_trade.ResultPrice(), _Digits));
   g_logger.Info("SL: " + DoubleToString(stop_loss, _Digits));
   g_logger.Info("TP: " + DoubleToString(take_profit, _Digits));
   g_logger.Info("Order: " + IntegerToString((long)g_trade.ResultOrder()));
   g_logger.Info("Deal: " + IntegerToString((long)g_trade.ResultDeal()));
   g_logger.Info("====================================");

   g_position_manager.InvalidateCommissionCache();
   g_position_manager.Refresh();

   return true;
}

//==================================================
// INITIALIZATION
//==================================================

int OnInit()
{
   g_logger.Initialize(InpDebugLogs);

   g_logger.Info("================================");
   g_logger.Info("HybridEA initializing...");
   g_logger.Info("================================");

   g_state.SetState(EA_STATE_INITIALIZING);

   LoadConfiguration();

   string error_message = "";

   if(!g_config.Validate(error_message))
   {
      g_logger.Error("Configuration error: " + error_message);
      g_state.SetState(EA_STATE_ERROR);
      return INIT_PARAMETERS_INCORRECT;
   }

   if(!g_context.Initialize(g_config, error_message))
   {
      g_logger.Error("Context initialization failed: " + error_message);
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   string symbol = g_context.Symbol();

   if(!g_market_analyzer.Init(
      symbol,
      g_config.context_timeframe,
      25.0,
      20.0
   ))
   {
      g_logger.Error("MarketAnalyzer initialization failed.");
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   if(!g_strategy_engine.Init(
      symbol,
      g_config.entry_timeframe,
      g_config.enable_trend,
      g_config.enable_sideway,
      InpTradeInTransition
   ))
   {
      g_logger.Error("StrategyEngine initialization failed.");
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Position tracking.
   if(!g_position_manager.Init(
      symbol,
      (long)g_config.magic_number
   ))
   {
      g_logger.Error("PositionManager initialization failed.");
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Position limits.
   if(!g_position_limits.Init(g_config))
   {
      g_logger.Error("PositionLimits initialization failed.");
      g_position_manager.Release();
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Basket manager (Profit Runner & Anti-Starvation Sniper Pruning).
   if(!g_basket_manager.Init(
      g_position_manager,
      symbol,
      g_config.magic_number,
      InpBasketTargetUSD,
      InpRunnerStartUSD,
      InpRunnerGivebackUSD,
      InpPruningMinProfit,
      InpPruningBuffer,
      InpEnableBasketTP,
      InpEnableBasketTrailing,
      InpEnableSmartPruning,
      (ulong)InpDeviationPoints,
      InpUseBasketStopLoss,
      InpBasketMaxLossMoney,
      InpBasketBreakevenHours,
      InpBasketMaxHoldHours,
      g_config.initial_lot,
      InpScaleTPByLots,
      InpLotTPScaleFactor,
      InpEnableWinnerHarvest,
      InpHarvestTriggerUSD,
      InpHarvestGivebackUSD,
      InpEnableCrossBasketPruning,
      InpEnableProfitPools,
      InpFastPoolRatio,
      InpPoolWarChestUSD,
      InpFastPrunePts,
      InpSniperPoolRatio,
      InpBadPosClearPts,
      InpEnableRecoveryBE,
      InpRecoveryBEProfitUSD
   ))
   {
      g_logger.Error("Failed to initialize BasketManager.");
      g_position_limits.Release();
      g_position_manager.Release();
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Risk manager.
   if(!g_risk_manager.Init(g_config))
   {
      g_logger.Error("RiskManager initialization failed.");
      g_basket_manager.Release();
      g_position_limits.Release();
      g_position_manager.Release();
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Recovery manager (Smart DCA & Hedge).
   if(!g_recovery_manager.Init(
      symbol,
      g_config.magic_number,
      g_config.entry_timeframe,
      g_config.initial_lot,
      g_config.enable_dca,
      g_config.max_dca_positions,
      InpSmartDCAStepPts,
      InpSmartDCAMultiplier,
      InpSmartDCAMaxLot,
      g_config.enable_hedge,
      InpHedgeTriggerUSD,
      InpHedgeReleaseUSD,
      InpHedgeLotRatio,
      g_config.max_hedge_positions,
      InpDeviationPoints
   ))
   {
      g_logger.Error("RecoveryManager initialization failed.");
      g_risk_manager.Release();
      g_basket_manager.Release();
      g_position_limits.Release();
      g_position_manager.Release();
      g_market_analyzer.Release();
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

   // Higher-timeframe (H1) macro trend filter handles.
   g_h1_ema20_handle = iMA(symbol, PERIOD_H1, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_h1_ema50_handle = iMA(symbol, PERIOD_H1, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_h1_atr_handle   = iATR(symbol, PERIOD_H1, 14);

   // Trade configuration.
   g_trade.SetExpertMagicNumber(g_config.magic_number);
   g_trade.SetDeviationInPoints(InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(symbol);

   g_position_manager.InvalidateCommissionCache();
   g_position_manager.Refresh();

   g_market_snapshot_valid     = false;
   g_last_entry_bar_time       = 0;
   g_last_executed_signal_time = 0;

   g_state.SetState(EA_STATE_READY);

   g_logger.Info("Symbol: " + symbol);
   g_logger.Info("Context TF: " + EnumToString(g_context.ContextTimeframe()));
   g_logger.Info("Entry TF: " + EnumToString(g_context.EntryTimeframe()));
   g_logger.Info("Magic: " + IntegerToString((long)g_context.MagicNumber()));
   g_logger.Info("Initial lot: " + DoubleToString(g_config.initial_lot, 2));

   g_logger.Info("PositionManager initialized.");
   g_logger.Info("PositionLimits initialized.");
   g_logger.Info("BasketManager initialized.");
   g_logger.Info("RiskManager initialized.");
   g_logger.Info("RecoveryManager initialized.");
   g_logger.Info("HybridEA initialized successfully.");

   return INIT_SUCCEEDED;
}

//==================================================
// DEINITIALIZATION
//==================================================

void OnDeinit(const int reason)
{
   if(g_h1_ema20_handle != INVALID_HANDLE) { IndicatorRelease(g_h1_ema20_handle); g_h1_ema20_handle = INVALID_HANDLE; }
   if(g_h1_ema50_handle != INVALID_HANDLE) { IndicatorRelease(g_h1_ema50_handle); g_h1_ema50_handle = INVALID_HANDLE; }
   if(g_h1_atr_handle   != INVALID_HANDLE) { IndicatorRelease(g_h1_atr_handle);   g_h1_atr_handle   = INVALID_HANDLE; }

   g_strategy_engine.Reset();
   g_market_analyzer.Release();

   g_recovery_manager.Release();
   g_basket_manager.Release();
   g_position_manager.Release();
   g_position_limits.Release();
   g_risk_manager.Release();

   g_market_snapshot_valid = false;
   g_last_entry_bar_time   = 0;

   g_logger.Info(
      "HybridEA deinitialized. Reason: " +
      IntegerToString(reason)
   );

   g_state.SetState(EA_STATE_INITIALIZING);
}

//==================================================
// NEW ENTRY BAR
//==================================================

bool IsNewEntryBar()
{
   datetime current_bar_time = iTime(
      g_context.Symbol(),
      g_context.EntryTimeframe(),
      0
   );

   if(current_bar_time <= 0)
      return false;

   if(current_bar_time == g_last_entry_bar_time)
      return false;

   g_last_entry_bar_time = current_bar_time;

   return true;
}

//==================================================
// PROCESS STRATEGY SIGNAL
//==================================================

void ProcessStrategySignal()
{
   if(!g_market_snapshot_valid)
      return;

   SStrategySignal signal;
   signal.Reset();

   if(!g_strategy_engine.Analyze(
      g_market_snapshot,
      signal
   ))
   {
      return;
   }

   if(!signal.IsValid())
      return;

   if(signal.signal_time == g_last_executed_signal_time)
      return;

   ExecuteSignal(signal);
}

//==================================================
// MAIN TICK PIPELINE
//==================================================

void OnTick()
{
   if(!g_context.IsInitialized())
      return;

   // 1. Update equity/daily risk locks and refresh open positions once per tick.
   g_risk_manager.Update();
   g_position_manager.Refresh();

   // 2. Update higher-timeframe (M15) market context on new context candle.
   if(g_market_analyzer.Update(g_market_snapshot))
      g_market_snapshot_valid = true;

   // 3. Manage exits first (Basket TP, Progressive Trailing, Smart Pruning, Winner Harvest).
   g_basket_manager.Update();

   // 4. Manage macro-aware DCA & Hedge recovery.
   g_recovery_manager.Update(
      g_position_manager,
      g_position_limits,
      g_risk_manager,
      g_market_snapshot,
      g_market_snapshot_valid
   );

   // 5. Evaluate new Trend/Sideway entry signals once per new entry candle.
   if(!IsNewEntryBar())
      return;

   ProcessStrategySignal();
}

//==================================================
// TRADE TRANSACTION
//==================================================

void OnTradeTransaction(
   const MqlTradeTransaction &trans,
   const MqlTradeRequest &request,
   const MqlTradeResult &result
)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD)
   {
      g_position_manager.InvalidateCommissionCache();
      g_position_manager.Refresh();

      g_logger.Debug(
         "Deal added. Deal ticket: " +
         IntegerToString((long)trans.deal)
      );
   }
}
