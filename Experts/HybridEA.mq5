#property copyright "HybridEA"
#property version   "1.00"
#property description "Hybrid Trend, DCA, Hedge and Smart Pruning EA"

#include <HybridEA/Core/EAEnums.mqh>
#include <HybridEA/Core/EAConfig.mqh>
#include <HybridEA/Core/EAState.mqh>
#include <HybridEA/Core/Logger.mqh>
#include <HybridEA/Core/TradeContext.mqh>
#include <HybridEA/Market/MarketAnalyzer.mqh>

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
SMarketSnapshot g_market_snapshot;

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

   string analysis_symbol = (InpSymbol == "") ? _Symbol : InpSymbol;

   if(!g_market_analyzer.Init(
      analysis_symbol,
      PERIOD_M15,
      25.0,
      20.0
   ))
   {
      Print("[HybridEA] MarketAnalyzer initialization failed.");
      g_state.SetState(EA_STATE_ERROR);
      return INIT_FAILED;
   }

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

   g_logger.Info("HybridEA initialized successfully.");

   return INIT_SUCCEEDED;
}

//==================================================
// DEINITIALIZATION
//==================================================

void OnDeinit(const int reason)
{
   g_market_analyzer.Release();

   g_logger.Info(
      "HybridEA deinitialized. Reason: " +
      IntegerToString(reason)
   );

   g_state.SetState(EA_STATE_INITIALIZING);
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

   if(g_market_analyzer.Update(g_market_snapshot))
   {
      // Phase 3: Market Intelligence.
      // Chỉ phân tích, chưa giao dịch.
   }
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
