#ifndef HYBRID_EA_MARKET_ANALYZER_MQH
#define HYBRID_EA_MARKET_ANALYZER_MQH

#include "../Indicators/IndicatorManager.mqh"
#include "TrendDetector.mqh"
#include "MarketStructure.mqh"
#include "VolatilityAnalyzer.mqh"

enum ENUM_MARKET_CONDITION
{
   MARKET_CONDITION_UNKNOWN = 0,
   MARKET_CONDITION_TREND,
   MARKET_CONDITION_SIDEWAY,
   MARKET_CONDITION_TRANSITION
};

enum ENUM_MARKET_DIRECTION
{
   MARKET_DIRECTION_NONE = 0,
   MARKET_DIRECTION_BULLISH,
   MARKET_DIRECTION_BEARISH
};

struct SMarketSnapshot
{
   datetime bar_time;

   ENUM_MARKET_CONDITION condition;
   ENUM_MARKET_DIRECTION direction;

   double close_price;

   double sma16;
   double ema50;
   double ema200;

   double adx;
   double di_plus;
   double di_minus;
   double atr;

   STrendAnalysis trend;
   SMarketStructure structure;
   SVolatilityAnalysis volatility;

   bool structure_valid;
   bool volatility_valid;
};

class CMarketAnalyzer
{
private:
   CIndicatorManager   m_indicators;
   CTrendDetector      m_trend_detector;
   CMarketStructure    m_market_structure;
   CVolatilityAnalyzer m_volatility_analyzer;

   string          m_symbol;
   ENUM_TIMEFRAMES m_timeframe;

   datetime m_last_bar_time;

   double m_adx_trend_threshold;
   double m_adx_sideway_threshold;

   bool m_initialized;

public:
   CMarketAnalyzer(void)
   {
      m_symbol                = "";
      m_timeframe             = PERIOD_M15;
      m_last_bar_time         = 0;

      m_adx_trend_threshold   = 25.0;
      m_adx_sideway_threshold = 20.0;

      m_initialized           = false;
   }

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe = PERIOD_M15,
             const double adx_trend = 25.0,
             const double adx_sideway = 20.0)
   {
      Release();

      if(adx_sideway >= adx_trend)
      {
         Print("[MarketAnalyzer] Invalid ADX thresholds.");
         return false;
      }

      m_symbol                = symbol;
      m_timeframe             = timeframe;
      m_adx_trend_threshold   = adx_trend;
      m_adx_sideway_threshold = adx_sideway;

      if(!m_indicators.Init(symbol, timeframe))
         return false;

      if(!m_market_structure.Init(
         symbol, timeframe, 120, 2, 2))
      {
         Release();
         return false;
      }

      if(!m_volatility_analyzer.Init(
         symbol, timeframe, 20))
      {
         Release();
         return false;
      }

      m_trend_detector.Configure(55.0, 15.0);

      m_last_bar_time = 0;
      m_initialized   = true;

      PrintFormat(
         "[MarketAnalyzer] Phase 3 initialized: %s / %s",
         symbol,
         EnumToString(timeframe)
      );

      return true;
   }

   bool Update(SMarketSnapshot &snapshot)
   {
      if(!m_initialized)
         return false;

      datetime current_bar_time = iTime(
         m_symbol,
         m_timeframe,
         0
      );

      if(current_bar_time <= 0)
         return false;

      if(current_bar_time == m_last_bar_time)
         return false;

      SIndicatorSnapshot current;
      SIndicatorSnapshot previous;

      // Current = last closed candle.
      if(!m_indicators.Read(1, current))
         return false;

      // Previous = candle before the last closed candle.
      if(!m_indicators.Read(2, previous))
         return false;

      snapshot.bar_time = iTime(
         m_symbol,
         m_timeframe,
         1
      );

      snapshot.close_price = current.close_price;

      snapshot.sma16  = current.sma16;
      snapshot.ema50  = current.ema50;
      snapshot.ema200 = current.ema200;

      snapshot.adx      = current.adx;
      snapshot.di_plus  = current.di_plus;
      snapshot.di_minus = current.di_minus;
      snapshot.atr      = current.atr;

      // 1. Analyze market structure first.
      snapshot.structure_valid =
         m_market_structure.Analyze(snapshot.structure);

      // 2. Pass structure direction into trend detector.
      ENUM_STRUCTURE_DIRECTION structure_direction =
         STRUCTURE_NONE;

      if(snapshot.structure_valid)
         structure_direction = snapshot.structure.direction;

      // 3. Analyze short-term trend and main trend confirmation.
      m_trend_detector.Analyze(
         current,
         previous,
         structure_direction,
         snapshot.trend
      );

      // Volatility analysis.
      snapshot.volatility_valid =
         m_volatility_analyzer.Analyze(snapshot.volatility);

      Classify(snapshot);

      // Commit bar only after essential indicator data is available.
      m_last_bar_time = current_bar_time;

      LogSnapshot(snapshot);

      return true;
   }

   void Release(void)
   {
      m_indicators.Release();
      m_volatility_analyzer.Release();

      m_market_structure.ResetHistory();

      m_last_bar_time = 0;
      m_initialized   = false;
   }

   bool IsInitialized(void) const
   {
      return m_initialized;
   }

private:
   void Classify(SMarketSnapshot &snapshot)
   {
      snapshot.condition = MARKET_CONDITION_TRANSITION;
      snapshot.direction = MARKET_DIRECTION_NONE;

      // Weak ADX: sideway.
      if(snapshot.adx < m_adx_sideway_threshold)
      {
         snapshot.condition = MARKET_CONDITION_SIDEWAY;
         return;
      }

      // Strong trend requires full confirmation.
      if(snapshot.adx >= m_adx_trend_threshold)
      {
         if(snapshot.trend.confirmation == TREND_CONFIRMED_BULLISH)
         {
            snapshot.condition = MARKET_CONDITION_TREND;
            snapshot.direction = MARKET_DIRECTION_BULLISH;
         }
         else if(snapshot.trend.confirmation == TREND_CONFIRMED_BEARISH)
         {
            snapshot.condition = MARKET_CONDITION_TREND;
            snapshot.direction = MARKET_DIRECTION_BEARISH;
         }
      }
   }

   void LogSnapshot(const SMarketSnapshot &snapshot)
   {
      string structure_direction = "UNKNOWN";

      if(snapshot.structure_valid)
      {
         if(snapshot.structure.direction == STRUCTURE_BULLISH)
            structure_direction = "BULLISH";
         else if(snapshot.structure.direction == STRUCTURE_BEARISH)
            structure_direction = "BEARISH";
         else
            structure_direction = "NEUTRAL";
      }

      string volatility_level = "UNKNOWN";

      if(snapshot.volatility_valid)
         volatility_level = EnumToString(snapshot.volatility.level);

      string short_term_direction =
         EnumToString(snapshot.trend.direction);

      string trend_confirmation =
         EnumToString(snapshot.trend.confirmation);

      PrintFormat(
         "[MarketAnalyzer] %s | Condition=%s | Direction=%s | "
         "ShortTerm=%s | TrendConfirmation=%s | "
         "Close=%.2f | SMA16=%.2f | EMA50=%.2f | EMA200=%.2f | "
         "ADX=%.2f | DI+=%.2f | DI-=%.2f | ATR=%.2f | "
         "TrendBull=%.1f | TrendBear=%.1f | Confidence=%.1f | "
         "Structure=%s | HH=%s | HL=%s | LH=%s | LL=%s | "
         "BOS_UP=%s | BOS_DOWN=%s | CHOCH_UP=%s | CHOCH_DOWN=%s | "
         "Volatility=%s | ATR_Ratio=%.2f",
         TimeToString(snapshot.bar_time),
         EnumToString(snapshot.condition),
         EnumToString(snapshot.direction),
         short_term_direction,
         trend_confirmation,
         snapshot.close_price,
         snapshot.sma16,
         snapshot.ema50,
         snapshot.ema200,
         snapshot.adx,
         snapshot.di_plus,
         snapshot.di_minus,
         snapshot.atr,
         snapshot.trend.bullish_score,
         snapshot.trend.bearish_score,
         snapshot.trend.confidence,
         structure_direction,
         snapshot.structure.higher_high ? "Y" : "N",
         snapshot.structure.higher_low ? "Y" : "N",
         snapshot.structure.lower_high ? "Y" : "N",
         snapshot.structure.lower_low ? "Y" : "N",
         snapshot.structure.bullish_bos ? "Y" : "N",
         snapshot.structure.bearish_bos ? "Y" : "N",
         snapshot.structure.bullish_choch ? "Y" : "N",
         snapshot.structure.bearish_choch ? "Y" : "N",
         volatility_level,
         snapshot.volatility.atr_ratio
      );
   }
};

#endif
