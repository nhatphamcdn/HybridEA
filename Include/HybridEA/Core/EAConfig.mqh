#ifndef HYBRID_EA_CONFIG_MQH
#define HYBRID_EA_CONFIG_MQH

struct S_EAConfig
{
   string symbol;
   ulong  magic_number;

   ENUM_TIMEFRAMES context_timeframe;
   ENUM_TIMEFRAMES entry_timeframe;

   double initial_lot;

   bool enable_position_limits;
   int  max_trend_positions;
   int  max_sideway_positions;
   int  max_dca_positions;
   int  max_recovery_positions;
   int  max_hedge_positions;
   int  max_total_positions;

   bool   enable_risk_limits;
   double daily_loss_limit_percent;
   double max_equity_drawdown_percent;

   bool enable_trend;
   bool enable_sideway;
   bool enable_dca;
   bool enable_hedge;
   bool enable_smart_pruning;

   bool debug_mode;

   void SetDefaults()
   {
      symbol       = "";
      magic_number = 26120101;

      context_timeframe = PERIOD_M15;
      entry_timeframe   = PERIOD_M1;

      initial_lot = 0.01;

      enable_position_limits = false;
      max_trend_positions    = 0;
      max_sideway_positions  = 0;
      max_dca_positions      = 0;
      max_recovery_positions = 0;
      max_hedge_positions    = 0;
      max_total_positions    = 0;

      enable_risk_limits          = false;
      daily_loss_limit_percent    = 0.0;
      max_equity_drawdown_percent = 0.0;

      enable_trend         = true;
      enable_sideway       = true;
      enable_dca           = true;
      enable_hedge         = false;
      enable_smart_pruning = true;

      debug_mode = false;
   }

   bool Validate(string &error_message)
   {
      error_message = "";

      if(initial_lot <= 0.0)
      {
         error_message = "Initial lot must be greater than zero.";
         return false;
      }

      if(max_total_positions < 0 ||
         max_trend_positions < 0 ||
         max_sideway_positions < 0 ||
         max_dca_positions < 0 ||
         max_recovery_positions < 0 ||
         max_hedge_positions < 0)
      {
         error_message = "Position limits cannot be negative (use 0 for unlimited).";
         return false;
      }

      if(daily_loss_limit_percent < 0.0 ||
         daily_loss_limit_percent > 100.0)
      {
         error_message = "Invalid daily loss limit (0..100).";
         return false;
      }

      if(max_equity_drawdown_percent < 0.0 ||
         max_equity_drawdown_percent > 100.0)
      {
         error_message = "Invalid equity drawdown limit (0..100).";
         return false;
      }

      return true;
   }
};

#endif
