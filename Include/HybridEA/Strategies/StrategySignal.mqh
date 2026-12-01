#ifndef HYBRID_EA_STRATEGY_SIGNAL_MQH
#define HYBRID_EA_STRATEGY_SIGNAL_MQH

#include "../Core/EAEnums.mqh"

// Represents one strategy decision.
// This file only defines signals; it does not execute trades.

struct SStrategySignal
{
   bool valid;

   ENUM_STRATEGY_TYPE strategy_type;
   ENUM_TRADE_DIRECTION direction;

   datetime signal_time;

   double reference_price;
   double confidence;

   string reason;

   // Reset signal to its default state.
   void Reset(void)
   {
      valid           = false;
      strategy_type   = STRATEGY_NONE;
      direction       = DIRECTION_NONE;

      signal_time     = 0;

      reference_price = 0.0;
      confidence      = 0.0;

      reason          = "";
   }

   // Check whether this signal can be considered.
   bool IsValid(void) const
   {
      return (
         valid &&
         strategy_type != STRATEGY_NONE &&
         direction != DIRECTION_NONE &&
         reference_price > 0.0
      );
   }
};

#endif
