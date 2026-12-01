#ifndef HYBRID_EA_TREND_STRATEGY_MQH
#define HYBRID_EA_TREND_STRATEGY_MQH

#include "StrategySignal.mqh"
#include "../Market/MarketAnalyzer.mqh"

class CTrendStrategy
{
private:
   string          m_symbol;
   ENUM_TIMEFRAMES m_entry_timeframe;
   bool            m_initialized;

public:
   CTrendStrategy(void)
   {
      m_symbol          = "";
      m_entry_timeframe = PERIOD_M1;
      m_initialized     = false;
   }

   bool Init(
      const string symbol,
      const ENUM_TIMEFRAMES entry_timeframe = PERIOD_M1
   )
   {
      if(symbol == "")
      {
         Print("[TrendStrategy] Invalid symbol.");
         return false;
      }

      m_symbol          = symbol;
      m_entry_timeframe = entry_timeframe;
      m_initialized     = true;

      PrintFormat(
         "[TrendStrategy] Initialized: %s / %s",
         m_symbol,
         EnumToString(m_entry_timeframe)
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

      if(market.condition != MARKET_CONDITION_TREND &&
         market.condition != MARKET_CONDITION_TRANSITION)
         return false;

      ENUM_MARKET_DIRECTION dir = market.direction;

      // In TRANSITION, follow short-term M15 trend direction only when it does
      // not fight an established macro EMA50/EMA200 stack.
      if(dir == MARKET_DIRECTION_NONE)
      {
         if(market.trend.direction == TREND_BULLISH)
            dir = MARKET_DIRECTION_BULLISH;
         else if(market.trend.direction == TREND_BEARISH)
            dir = MARKET_DIRECTION_BEARISH;
         else
            return false;

         if(market.ema50 > 0.0 && market.ema200 > 0.0)
         {
            if(dir == MARKET_DIRECTION_BEARISH &&
               market.ema50 > market.ema200 &&
               market.close_price > market.ema50)
               return false;

            if(dir == MARKET_DIRECTION_BULLISH &&
               market.ema50 < market.ema200 &&
               market.close_price < market.ema50)
               return false;
         }
      }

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

      // Physical order: rates[0] = shift 2, rates[1] = shift 1.
      MqlRates previous = rates[0];
      MqlRates current  = rates[1];

      if(previous.open <= 0 || current.open <= 0)
         return false;

      bool bullish_trigger =
         IsBullishEngulfing(previous, current) ||
         IsBullishPinBar(current) ||
         IsBullishPullbackBreak(previous, current);

      bool bearish_trigger =
         IsBearishEngulfing(previous, current) ||
         IsBearishPinBar(current) ||
         IsBearishPullbackBreak(previous, current);

      if(dir == MARKET_DIRECTION_BULLISH && bullish_trigger)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_TREND;
         signal.direction       = DIRECTION_BUY;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = CalculateConfidence(previous, current);
         signal.reason          = "Bullish trend + M1 price action continuation";

         return true;
      }

      if(dir == MARKET_DIRECTION_BEARISH && bearish_trigger)
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_TREND;
         signal.direction       = DIRECTION_SELL;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = CalculateConfidence(previous, current);
         signal.reason          = "Bearish trend + M1 price action continuation";

         return true;
      }

      return false;
   }

   bool IsInitialized(void) const
   {
      return m_initialized;
   }

private:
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

   bool IsBullishPullbackBreak(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      // Red pullback candle followed by strong green candle breaking previous high.
      if(previous.close >= previous.open)
         return false;

      if(current.close <= current.open)
         return false;

      return (current.close > previous.high);
   }

   bool IsBearishPullbackBreak(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      // Green pullback candle followed by strong red candle breaking previous low.
      if(previous.close <= previous.open)
         return false;

      if(current.close >= current.open)
         return false;

      return (current.close < previous.low);
   }

   double CalculateConfidence(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      double previous_body = MathAbs(previous.close - previous.open);
      double current_body  = MathAbs(current.close - current.open);

      if(previous_body <= 0)
         return 65.0;

      double ratio      = current_body / previous_body;
      double confidence = 65.0 + MathMin(ratio, 2.0) * 10.0;

      return MathMin(confidence, 85.0);
   }
};

#endif
