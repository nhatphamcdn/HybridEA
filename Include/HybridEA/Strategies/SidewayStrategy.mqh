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

      if(market.condition != MARKET_CONDITION_SIDEWAY &&
         market.condition != MARKET_CONDITION_TRANSITION)
         return false;

      if(market.atr <= 0)
         return false;

      double zone_distance = market.atr * m_atr_zone_multiplier;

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

      MqlRates previous = rates[0];
      MqlRates current  = rates[1];

      if(current.open <= 0 || current.close <= 0)
         return false;

      bool near_support    = false;
      bool near_resistance = false;

      // 1. Structural M15 Support / Resistance zone check.
      if(market.structure_valid &&
         market.structure.latest_high.valid &&
         market.structure.latest_low.valid)
      {
         double support    = market.structure.latest_low.price;
         double resistance = market.structure.latest_high.price;

         if(support > 0 && resistance > support)
         {
            if(current.low <= support + zone_distance && current.close > support)
               near_support = true;

            if(current.high >= resistance - zone_distance && current.close < resistance)
               near_resistance = true;
         }
      }

      // 2. Dynamic M15 SMA16 mean-reversion band check so ranging markets
      // trade steadily even when oscillating inside wide outer pivots.
      if(market.sma16 > 0.0)
      {
         double band = market.atr * 0.25;

         if(current.low <= market.sma16 - band && current.close > current.open)
            near_support = true;

         if(current.high >= market.sma16 + band && current.close < current.open)
            near_resistance = true;
      }

      // 3. Macro Trend Stack & Breakout Protection: never fade a full M15 MA stack
      // or an impulsive breakout extended beyond EMA50 + EMA200!
      bool strong_bull_stack =
         (market.ema50 > 0.0 && market.ema200 > 0.0 &&
          market.ema50 > market.ema200 &&
          market.close_price > market.ema50 &&
          (market.sma16 > market.ema50 ||
           market.close_price > market.ema50 + market.atr * 0.35));

      bool strong_bear_stack =
         (market.ema50 > 0.0 && market.ema200 > 0.0 &&
          market.ema50 < market.ema200 &&
          market.close_price < market.ema50 &&
          (market.sma16 < market.ema50 ||
           market.close_price < market.ema50 - market.atr * 0.35));

      if(strong_bull_stack)
         near_resistance = false;

      if(strong_bear_stack)
         near_support = false;

      bool bullish_rejection =
         IsBullishPinBar(current) ||
         IsBullishEngulfing(previous, current);

      bool bearish_rejection =
         IsBearishPinBar(current) ||
         IsBearishEngulfing(previous, current);

      if(near_support && bullish_rejection)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_SIDEWAY;
         signal.direction       = DIRECTION_BUY;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = 75.0;
         signal.reason          = "Sideway lower band / support + bullish reversal";

         return true;
      }

      if(near_resistance && bearish_rejection)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_SIDEWAY;
         signal.direction       = DIRECTION_SELL;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = 75.0;
         signal.reason          = "Sideway upper band / resistance + bearish reversal";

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
      double body  = MathAbs(candle.close - candle.open);
      double range = candle.high - candle.low;

      if(range <= 0 || body <= 0)
         return false;

      double lower_wick = MathMin(candle.open, candle.close) - candle.low;
      double upper_wick = candle.high - MathMax(candle.open, candle.close);

      return (lower_wick >= body * 1.8 &&
              upper_wick <= body * 1.2 &&
              candle.close > candle.low + range * 0.60);
   }

   bool IsBearishPinBar(const MqlRates &candle)
   {
      double body  = MathAbs(candle.close - candle.open);
      double range = candle.high - candle.low;

      if(range <= 0 || body <= 0)
         return false;

      double upper_wick = candle.high - MathMax(candle.open, candle.close);
      double lower_wick = MathMin(candle.open, candle.close) - candle.low;

      return (upper_wick >= body * 1.8 &&
              lower_wick <= body * 1.2 &&
              candle.close < candle.low + range * 0.40);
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

      return (current.open <= previous.close &&
              current.close >= previous.open);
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

      return (current.open >= previous.close &&
              current.close <= previous.open);
   }
};

#endif
