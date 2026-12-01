#ifndef HYBRID_EA_CONFIG_MQH
#define HYBRID_EA_CONFIG_MQH

struct S_EAConfig
{
   string symbol;
   ulong magic_number;

   ENUM_TIMEFRAMES context_timeframe;
   ENUM_TIMEFRAMES entry_timeframe;

   double initial_lot;

   int max_trend_positions;
   int max_recovery_positions;
   int max_hedge_positions;
   int max_total_positions;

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
      symbol = "";
      magic_number = 26120101;

      context_timeframe = PERIOD_M15;
      entry_timeframe = PERIOD_M1;

      initial_lot = 0.01;

      max_trend_positions = 4;
      max_recovery_positions = 2;
      max_hedge_positions = 2;
      max_total_positions = 6;

      daily_loss_limit_percent = 3.0;
      max_equity_drawdown_percent = 10.0;

      enable_trend = true;
      enable_sideway = true;
      enable_dca = true;
      enable_hedge = true;
      enable_smart_pruning = true;

      debug_mode = true;
   }

   bool Validate(string &error_message)
   {
      error_message = "";

      if(initial_lot <= 0)
      {
         error_message = "Initial lot must be greater than zero.";
         return false;
      }

      if(max_total_positions < 1)
      {
         error_message = "Max total positions must be at least 1.";
         return false;
      }

      if(max_trend_positions < 0 ||
         max_recovery_positions < 0 ||
         max_hedge_positions < 0)
      {
         error_message = "Position limits cannot be negative.";
         return false;
      }

      if(daily_loss_limit_percent <= 0 ||
         daily_loss_limit_percent > 100)
      {
         error_message = "Invalid daily loss limit.";
         return false;
      }

      if(max_equity_drawdown_percent <= 0 ||
         max_equity_drawdown_percent > 100)
      {
         error_message = "Invalid equity drawdown limit.";
         return false;
      }

      if(max_trend_positions > max_total_positions ||
         max_recovery_positions > max_total_positions ||
         max_hedge_positions > max_total_positions)
      {
         error_message = "A category limit exceeds total positions.";
         return false;
      }

      return true;
   }
};

#endif
