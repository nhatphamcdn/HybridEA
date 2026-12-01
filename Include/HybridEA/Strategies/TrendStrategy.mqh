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

      // Only operate when M15 has a confirmed trend.
      if(market.condition != MARKET_CONDITION_TREND)
         return false;

      if(market.direction == MARKET_DIRECTION_NONE)
         return false;

      // Read the last two closed M1 candles (static array is non-series by default).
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
      // rates[0] = older closed candle (shift 2)
      // rates[1] = latest closed candle (shift 1)

      MqlRates previous = rates[0];
      MqlRates current  = rates[1];

      if(previous.open <= 0 || current.open <= 0)
         return false;

      bool bullish_engulfing = IsBullishEngulfing(
         previous,
         current
      );

      bool bearish_engulfing = IsBearishEngulfing(
         previous,
         current
      );

      // BUY: confirmed bullish M15 + bullish M1 engulfing.
      if(
         market.direction == MARKET_DIRECTION_BULLISH &&
         market.trend.confirmation == TREND_CONFIRMED_BULLISH &&
         bullish_engulfing
      )
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_TREND;
         signal.direction       = DIRECTION_BUY;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = CalculateConfidence(
            previous,
            current
         );
         signal.reason = "Bullish M15 trend + M1 bullish engulfing";

         return true;
      }

      // SELL: confirmed bearish M15 + bearish M1 engulfing.
      if(
         market.direction == MARKET_DIRECTION_BEARISH &&
         market.trend.confirmation == TREND_CONFIRMED_BEARISH &&
         bearish_engulfing
      )
      {
         signal.valid           = true;
         signal.strategy_type   = STRATEGY_TREND;
         signal.direction       = DIRECTION_SELL;
         signal.signal_time     = current.time;
         signal.reference_price = current.close;
         signal.confidence      = CalculateConfidence(
            previous,
            current
         );
         signal.reason = "Bearish M15 trend + M1 bearish engulfing";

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
      // Previous candle must be bearish.
      if(previous.close >= previous.open)
         return false;

      // Current candle must be bullish.
      if(current.close <= current.open)
         return false;

      // Current body must engulf previous body.
      if(current.open > previous.close)
         return false;

      if(current.close < previous.open)
         return false;

      return true;
   }

   bool IsBearishEngulfing(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      // Previous candle must be bullish.
      if(previous.close <= previous.open)
         return false;

      // Current candle must be bearish.
      if(current.close >= current.open)
         return false;

      // Current body must engulf previous body.
      if(current.open < previous.close)
         return false;

      if(current.close > previous.open)
         return false;

      return true;
   }

   double CalculateConfidence(
      const MqlRates &previous,
      const MqlRates &current
   )
   {
      double previous_body = MathAbs(
         previous.close - previous.open
      );

      double current_body = MathAbs(
         current.close - current.open
      );

      if(previous_body <= 0)
         return 60.0;

      double ratio = current_body / previous_body;

      // Heuristic score, not a win probability.
      double confidence = 65.0 + MathMin(ratio, 2.0) * 10.0;

      return MathMin(confidence, 85.0);
   }
};

#endif
