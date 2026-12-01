#ifndef HYBRID_EA_STRATEGY_ENGINE_MQH
#define HYBRID_EA_STRATEGY_ENGINE_MQH

#include "StrategySignal.mqh"
#include "TrendStrategy.mqh"
#include "SidewayStrategy.mqh"
#include "../Market/MarketAnalyzer.mqh"

class CStrategyEngine
{
private:
   CTrendStrategy   m_trend_strategy;
   CSIdewayStrategy m_sideway_strategy;

   string m_symbol;

   bool m_enable_trend;
   bool m_enable_sideway;
   bool m_initialized;

   datetime m_last_signal_time;

public:
   CStrategyEngine(void)
   {
      m_symbol           = "";

      m_enable_trend     = true;
      m_enable_sideway   = true;
      m_initialized      = false;

      m_last_signal_time = 0;
   }

   bool Init(
      const string symbol,
      const ENUM_TIMEFRAMES entry_timeframe = PERIOD_M1,
      const bool enable_trend = true,
      const bool enable_sideway = true
   )
   {
      if(symbol == "")
      {
         Print("[StrategyEngine] Invalid symbol.");
         return false;
      }

      m_symbol         = symbol;
      m_enable_trend   = enable_trend;
      m_enable_sideway = enable_sideway;

      m_last_signal_time = 0;

      if(m_enable_trend)
      {
         if(!m_trend_strategy.Init(
            symbol,
            entry_timeframe
         ))
         {
            Print("[StrategyEngine] Trend strategy initialization failed.");
            return false;
         }
      }

      if(m_enable_sideway)
      {
         if(!m_sideway_strategy.Init(
            symbol,
            entry_timeframe
         ))
         {
            Print("[StrategyEngine] Sideway strategy initialization failed.");
            return false;
         }
      }

      m_initialized = true;

      PrintFormat(
         "[StrategyEngine] Initialized: %s | Trend=%s | Sideway=%s",
         m_symbol,
         m_enable_trend ? "ON" : "OFF",
         m_enable_sideway ? "ON" : "OFF"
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

      // Select strategy according to market condition.
      bool has_signal = false;

      switch(market.condition)
      {
         case MARKET_CONDITION_TREND:
         {
            if(!m_enable_trend)
               return false;

            has_signal = m_trend_strategy.Analyze(
               market,
               signal
            );

            break;
         }

         case MARKET_CONDITION_SIDEWAY:
         {
            if(!m_enable_sideway)
               return false;

            has_signal = m_sideway_strategy.Analyze(
               market,
               signal
            );

            break;
         }

         case MARKET_CONDITION_TRANSITION:
         case MARKET_CONDITION_UNKNOWN:
         default:
         {
            return false;
         }
      }

      if(!has_signal || !signal.IsValid())
      {
         signal.Reset();
         return false;
      }

      // Prevent repeated signals on the same closed M1 candle.
      if(signal.signal_time <= 0)
      {
         signal.Reset();
         return false;
      }

      if(signal.signal_time == m_last_signal_time)
      {
         signal.Reset();
         return false;
      }

      m_last_signal_time = signal.signal_time;

      LogSignal(signal);

      return true;
   }

   void Reset(void)
   {
      m_last_signal_time = 0;
   }

   bool IsInitialized(void) const
   {
      return m_initialized;
   }

private:
   void LogSignal(const SStrategySignal &signal)
   {
      PrintFormat(
         "[StrategyEngine] SIGNAL | Symbol=%s | Strategy=%s | "
         "Direction=%s | Time=%s | Price=%.2f | "
         "Confidence=%.1f | Reason=%s",
         m_symbol,
         EnumToString(signal.strategy_type),
         EnumToString(signal.direction),
         TimeToString(signal.signal_time),
         signal.reference_price,
         signal.confidence,
         signal.reason
      );
   }
};

#endif
