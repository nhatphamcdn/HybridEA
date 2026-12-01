#ifndef HYBRID_EA_TREND_DETECTOR_MQH
#define HYBRID_EA_TREND_DETECTOR_MQH

#include "../Indicators/IndicatorManager.mqh"
#include "MarketStructure.mqh"

enum ENUM_TREND_DIRECTION
{
   TREND_NONE = 0,
   TREND_BULLISH,
   TREND_BEARISH
};

enum ENUM_TREND_CONFIRMATION
{
   TREND_NOT_CONFIRMED = 0,
   TREND_CONFIRMED_BULLISH,
   TREND_CONFIRMED_BEARISH
};

struct STrendAnalysis
{
   // Short-term direction from indicator scoring.
   ENUM_TREND_DIRECTION direction;

   // Main trend confirmation from MA + price + structure.
   ENUM_TREND_CONFIRMATION confirmation;

   double bullish_score;
   double bearish_score;
   double confidence;

   bool strong_trend;
   bool sma16_rising;
   bool ema50_rising;
};

class CTrendDetector
{
private:
   double m_min_confidence;
   double m_min_score_difference;

public:
   CTrendDetector(void)
   {
      m_min_confidence       = 55.0;
      m_min_score_difference = 15.0;
   }

   void Configure(const double min_confidence = 55.0,
                  const double min_score_difference = 15.0)
   {
      m_min_confidence       = min_confidence;
      m_min_score_difference = min_score_difference;
   }

   void Analyze(const SIndicatorSnapshot &current,
                const SIndicatorSnapshot &previous,
                const ENUM_STRUCTURE_DIRECTION structure_direction,
                STrendAnalysis &result)
   {
      result.direction     = TREND_NONE;
      result.confirmation  = TREND_NOT_CONFIRMED;
      result.bullish_score = 0.0;
      result.bearish_score = 0.0;
      result.confidence    = 0.0;
      result.strong_trend  = false;

      result.sma16_rising = current.sma16 > previous.sma16;
      result.ema50_rising = current.ema50 > previous.ema50;

      // 1. MA alignment: maximum 30 points.
      if(current.sma16 > current.ema50 &&
         current.ema50 > current.ema200)
         result.bullish_score += 30.0;

      if(current.sma16 < current.ema50 &&
         current.ema50 < current.ema200)
         result.bearish_score += 30.0;

      // 2. DI direction: maximum 25 points.
      if(current.di_plus > current.di_minus)
         result.bullish_score += 25.0;
      else if(current.di_minus > current.di_plus)
         result.bearish_score += 25.0;

      // 3. ADX strength: maximum 25 points.
      double adx_score = MathMin(current.adx, 50.0) / 50.0 * 25.0;

      if(current.di_plus > current.di_minus)
         result.bullish_score += adx_score;
      else if(current.di_minus > current.di_plus)
         result.bearish_score += adx_score;

      // 4. SMA16 slope: maximum 10 points.
      if(result.sma16_rising)
         result.bullish_score += 10.0;
      else if(current.sma16 < previous.sma16)
         result.bearish_score += 10.0;

      // 5. EMA50 slope: maximum 10 points.
      if(result.ema50_rising)
         result.bullish_score += 10.0;
      else if(current.ema50 < previous.ema50)
         result.bearish_score += 10.0;

      double max_score = MathMax(
         result.bullish_score,
         result.bearish_score
      );

      double score_difference = MathAbs(
         result.bullish_score - result.bearish_score
      );

      result.confidence = max_score;

      // Determine short-term direction.
      if(max_score >= m_min_confidence &&
         score_difference >= m_min_score_difference)
      {
         if(result.bullish_score > result.bearish_score)
            result.direction = TREND_BULLISH;
         else
            result.direction = TREND_BEARISH;
      }

      // 6. Confirm the main trend using price, MA and structure.
      bool bullish_confirmed =
         current.close_price > current.ema200 &&
         current.sma16 > current.ema50 &&
         current.ema50 > current.ema200 &&
         current.di_plus > current.di_minus &&
         structure_direction == STRUCTURE_BULLISH;

      bool bearish_confirmed =
         current.close_price < current.ema200 &&
         current.sma16 < current.ema50 &&
         current.ema50 < current.ema200 &&
         current.di_minus > current.di_plus &&
         structure_direction == STRUCTURE_BEARISH;

      if(bullish_confirmed)
         result.confirmation = TREND_CONFIRMED_BULLISH;
      else if(bearish_confirmed)
         result.confirmation = TREND_CONFIRMED_BEARISH;

      result.strong_trend =
         result.confirmation != TREND_NOT_CONFIRMED &&
         current.adx >= 25.0 &&
         result.confidence >= 70.0;
   }
};

#endif
