#property copyright "HybridEA"
#property version   "1.00"
#property description "Hybrid Trend, DCA, Hedge and Smart Pruning EA"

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

//==================================================
// INPUT PARAMETERS
//==================================================

input group "=== GENERAL ==="

input string InpSymbol = "";
input ulong InpMagicNumber = 26120101;

input group "=== TIMEFRAMES ==="

input ENUM_TIMEFRAMES InpContextTF = PERIOD_M15;
input ENUM_TIMEFRAMES InpEntryTF = PERIOD_M1;

input group "=== MONEY MANAGEMENT ==="

input double InpInitialLot = 0.01;

input int InpMaxTrendPositions = 4;
input int InpMaxRecoveryPositions = 2;
input int InpMaxHedgePositions = 2;
input int InpMaxTotalPositions = 6;

input double InpDailyLossLimit = 3.0;
input double InpMaxEquityDD = 10.0;

input group "=== STRATEGIES ==="

input bool InpEnableTrend = true;
input bool InpEnableSideway = true;
input bool InpEnableDCA = true;
input bool InpEnableHedge = true;
input bool InpEnableSmartPruning = true;

input group "=== DEBUG ==="

input bool InpDebugMode = true;

//==================================================
// GLOBAL OBJECTS
//==================================================

S_EAConfig g_config;

CEAState g_state;
CLogger g_logger;
CTradeContext g_context;

CMarketAnalyzer g_market_analyzer;
CStrategyEngine g_strategy_engine;

SMarketSnapshot g_market_snapshot;
bool g_market_snapshot_valid = false;

datetime g_last_entry_bar_time = 0;

//==================================================
// CONFIGURATION
//==================================================

void LoadConfiguration()
{
   g_config.SetDefaults();

   g_config.symbol = InpSymbol;
   g_config.magic_number = InpMagicNumber;

   g_config.context_timeframe = InpContextTF;
   g_config.entry_timeframe = InpEntryTF;

   g_config.initial_lot = InpInitialLot;

   g_config.max_trend_positions = InpMaxTrendPositions;
   g_config.max_recovery_positions = InpMaxRecoveryPositions;
   g_config.max_hedge_positions = InpMaxHedgePositions;
   g_config.max_total_positions = InpMaxTotalPositions;

   g_config.daily_loss_limit_percent = InpDailyLossLimit;
   g_config.max_equity_drawdown_percent = InpMaxEquityDD;

   g_config.enable_trend = InpEnableTrend;
   g_config.enable_sideway = InpEnableSideway;
   g_config.enable_dca = InpEnableDCA;
   g_config.enable_hedge = InpEnableHedge;
   g_config.enable_smart_pruning = InpEnableSmartPruning;

   g_config.debug_mode = InpDebugMode;
}

//==================================================
// INITIALIZATION
//==================================================

int OnInit()
{
   g_logger.Initialize(InpDebugMode);

   g_logger.Info("================================");
   g_logger.Info("HybridEA initializing...");
   g_logger.Info("================================");

   g_state.SetState(EA_STATE_INITIALIZING);

   // Load configuration
   LoadConfiguration();

   // Validate configuration
   string error_message = "";

   if(!g_config.Validate(error_message))
   {
      g_logger.Error(
         "Configuration error: " + error_message
      );

      g_state.SetState(EA_STATE_ERROR);

      return INIT_PARAMETERS_INCORRECT;
   }

   // Initialize shared trade context
   if(!g_context.Initialize(g_config, error_message))
   {
      g_logger.Error(
         "Context initialization failed: " + error_message
      );

      g_state.SetState(EA_STATE_ERROR);

      return INIT_FAILED;
   }

   string analysis_symbol = g_context.Symbol();

   // Initialize Market Analyzer
   if(!g_market_analyzer.Init(
      analysis_symbol,
      g_config.context_timeframe,
      25.0,
      20.0
   ))
   {
      g_logger.Error("MarketAnalyzer initialization failed.");

      g_state.SetState(EA_STATE_ERROR);

      return INIT_FAILED;
   }

   // Initialize Strategy Engine
   if(!g_strategy_engine.Init(
      analysis_symbol,
      g_config.entry_timeframe,
      g_config.enable_trend,
      g_config.enable_sideway
   ))
   {
      g_logger.Error("StrategyEngine initialization failed.");

      g_market_analyzer.Release();

      g_state.SetState(EA_STATE_ERROR);

      return INIT_FAILED;
   }

   // Reset cached market data
   g_market_snapshot_valid = false;
   g_last_entry_bar_time = 0;

   g_state.SetState(EA_STATE_READY);

   g_logger.Info(
      "Symbol: " + g_context.Symbol()
   );

   g_logger.Info(
      "Context TF: " +
      EnumToString(g_context.ContextTimeframe())
   );

   g_logger.Info(
      "Entry TF: " +
      EnumToString(g_context.EntryTimeframe())
   );

   g_logger.Info(
      "Magic Number: " +
      IntegerToString((long)g_context.MagicNumber())
   );

   g_logger.Info(
      "Initial Lot: " +
      DoubleToString(g_config.initial_lot, 2)
   );

   g_logger.Info("MarketAnalyzer initialized.");
   g_logger.Info("StrategyEngine initialized.");
   g_logger.Info("HybridEA initialized successfully.");

   return INIT_SUCCEEDED;
}

//==================================================
// DEINITIALIZATION
//==================================================

void OnDeinit(const int reason)
{
   g_strategy_engine.Reset();
   g_market_analyzer.Release();

   g_market_snapshot_valid = false;
   g_last_entry_bar_time = 0;

   g_logger.Info(
      "HybridEA deinitialized. Reason: " +
      IntegerToString(reason)
   );

   g_state.SetState(EA_STATE_INITIALIZING);
}

//==================================================
// CHECK NEW ENTRY BAR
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
   {
      g_logger.Debug(
         "Waiting for valid market snapshot."
      );

      return;
   }

   SStrategySignal signal;
   signal.Reset();

   if(!g_strategy_engine.Analyze(
      g_market_snapshot,
      signal
   ))
   {
      g_logger.Debug(
         "No strategy signal on current entry bar."
      );

      return;
   }

   string direction = EnumToString(signal.direction);
   string strategy = EnumToString(signal.strategy_type);

   g_logger.Info("========== STRATEGY SIGNAL ==========");

   g_logger.Info(
      "Strategy: " + strategy
   );

   g_logger.Info(
      "Direction: " + direction
   );

   g_logger.Info(
      "Reference Price: " +
      DoubleToString(
         signal.reference_price,
         _Digits
      )
   );

   g_logger.Info(
      "Confidence: " +
      DoubleToString(signal.confidence, 1)
   );

   g_logger.Info(
      "Reason: " + signal.reason
   );

   g_logger.Info(
      "Signal Time: " +
      TimeToString(
         signal.signal_time,
         TIME_DATE | TIME_MINUTES
      )
   );

   g_logger.Info("======================================");

   // Phase 4:
   // Only detect and log signals.
   // No trade execution yet.
}

//==================================================
// MAIN TICK
//==================================================

void OnTick()
{
   if(!g_context.IsInitialized())
      return;

   if(g_state.IsLocked())
      return;

   // 1. Update M15 market snapshot when a new M15 bar appears.
   if(g_market_analyzer.Update(g_market_snapshot))
   {
      g_market_snapshot_valid = true;

      g_logger.Debug(
         "Market snapshot updated. Condition: " +
         EnumToString(g_market_snapshot.condition)
      );
   }

   // 2. Process strategy only once per new M1 bar.
   if(!IsNewEntryBar())
      return;

   // 3. Analyze strategy using the latest cached M15 snapshot.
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
   g_logger.Debug(
      "Trade transaction received. Type: " +
      IntegerToString((int)trans.type)
   );

   // Position tracking will be implemented later.
}
