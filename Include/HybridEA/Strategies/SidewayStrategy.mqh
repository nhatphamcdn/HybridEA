#ifndef HYBRID_EA_SIDEWAY_STRATEGY_MQH
#define HYBRID_EA_SIDEWAY_STRATEGY_MQH

#include "StrategySignal.mqh"
#include "../Market/MarketAnalyzer.mqh"

class CSIdewayStrategy
{
private:
   string          m_symbol;
   ENUM_TIMEFRAMES m_entry_timeframe;
   double          m_atr_zone_multiplier;
   bool            m_initialized;

public:
   CSIdewayStrategy(void)
   {
      m_symbol              = "";
      m_entry_timeframe     = PERIOD_M1;
      m_atr_zone_multiplier = 0.25;
      m_initialized         = false;
   }

   bool Init(
      const string symbol,
      const ENUM_TIMEFRAMES entry_timeframe = PERIOD_M1,
      const double atr_zone_multiplier = 0.25
   )
   {
      if(symbol == "" || atr_zone_multiplier <= 0)
      {
         Print("[SidewayStrategy] Invalid parameters.");
         return false;
      }

      m_symbol              = symbol;
      m_entry_timeframe     = entry_timeframe;
      m_atr_zone_multiplier = atr_zone_multiplier;
      m_initialized         = true;

      PrintFormat(
         "[SidewayStrategy] Initialized: %s / %s / ATR Zone=%.2f",
         m_symbol,
         EnumToString(m_entry_timeframe),
         m_atr_zone_multiplier
      );

      return true;
   }

   bool Analyze(
      const SMarketSnapshot &market,
      SStrategySignal &signal
   )
   {
      signal.Reset();

      if(!m_initialized)
         return false;

      // Only trade in a classified sideway market.
      if(market.condition != MARKET_CONDITION_SIDEWAY)
         return false;

      // Structure and volatility data are required.
      if(!market.structure_valid || !market.volatility_valid)
         return false;

      if(market.atr <= 0)
         return false;

      if(!market.structure.latest_high.valid ||
         !market.structure.latest_low.valid)
         return false;

      double support = market.structure.latest_low.price;
      double resistance = market.structure.latest_high.price;

      if(support <= 0 || resistance <= support)
         return false;

      double zone_distance = market.atr * m_atr_zone_multiplier;

      // Read two last closed M1 candles.
      MqlRates rates[2];

      int copied = CopyRates(
         m_symbol,
         m_entry_timeframe,
         1,
         2,
         rates
      );

      if(copied != 2)
         return false;

      // Physical order:
      // rates[0] = shift 2
      // rates[1] = shift 1

      MqlRates previous = rates[0];
      MqlRates current  = rates[1];

      if(current.open <= 0 || current.close <= 0)
         return false;

      bool near_support =
         current.low <= support + zone_distance &&
         current.close > support;

      bool near_resistance =
         current.high >= resistance - zone_distance &&
         current.close < resistance;

      bool bullish_rejection =
         IsBullishPinBar(current) ||
         IsBullishEngulfing(previous, current);

      bool bearish_rejection =
         IsBearishPinBar(current) ||
         IsBearishEngulfing(previous, current);

      // BUY at support with bullish confirmation.
      if(near_support && bullish_rejection)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_SIDEWAY;
         signal.direction       = DIRECTION_BUY;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = 75.0;
         signal.reason          = "Sideway support + bullish price action";

         return true;
      }

      // SELL at resistance with bearish confirmation.
      if(near_resistance && bearish_rejection)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_SIDEWAY;
         signal.direction       = DIRECTION_SELL;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = 75.0;
         signal.reason          = "Sideway resistance + bearish price action";

         return true;
      }

      return false;
   }

   bool IsInitialized(void) const
   {
      return m_initialized;
   }

private:
   bool IsBullishPinBar(const MqlRates &candle)
   {
      double body = MathAbs(candle.close - candle.open);
      double range = candle.high - candle.low;

      if(range <= 0 || body <= 0)
         return false;

      double lower_wick =
         MathMin(candle.open, candle.close) - candle.low;

      double upper_wick =
         candle.high - MathMax(candle.open, candle.close);

      return (
         lower_wick >= body * 2.0 &&
         upper_wick <= body &&
         candle.close > candle.low + range * 0.65
      );
   }

   bool IsBearishPinBar(const MqlRates &candle)
   {
      double body = MathAbs(candle.close - candle.open);
      double range = candle.high - candle.low;

      if(range <= 0 || body <= 0)
         return false;

      double upper_wick =
         candle.high - MathMax(candle.open, candle.close);

      double lower_wick =
         MathMin(candle.open, candle.close) - candle.low;

      return (
         upper_wick >= body * 2.0 &&
         lower_wick <= body &&
         candle.close < candle.low + range * 0.35
      );
   }

   bool IsBullishEngulfing(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      if(previous.close >= previous.open)
         return false;

      if(current.close <= current.open)
         return false;

      return (
         current.open <= previous.close &&
         current.close >= previous.open
      );
   }

   bool IsBearishEngulfing(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      if(previous.close <= previous.open)
         return false;

      if(current.close >= current.open)
         return false;

      return (
         current.open >= previous.close &&
         current.close <= previous.open
      );
   }
};

#endif
