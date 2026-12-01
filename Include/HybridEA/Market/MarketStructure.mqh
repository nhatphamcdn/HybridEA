#ifndef HYBRID_EA_MARKET_STRUCTURE_MQH
#define HYBRID_EA_MARKET_STRUCTURE_MQH

enum ENUM_STRUCTURE_DIRECTION
{
   STRUCTURE_NONE = 0,
   STRUCTURE_BULLISH,
   STRUCTURE_BEARISH
};

struct SPivotPoint
{
   double   price;
   datetime time;
   int      shift;
   bool     valid;
};

struct SMarketStructure
{
   SPivotPoint latest_high;
   SPivotPoint previous_high;

   SPivotPoint latest_low;
   SPivotPoint previous_low;

   bool higher_high;
   bool higher_low;
   bool lower_high;
   bool lower_low;

   bool bullish_bos;
   bool bearish_bos;

   bool bullish_choch;
   bool bearish_choch;

   ENUM_STRUCTURE_DIRECTION direction;
};

class CMarketStructure
{
private:
   string          m_symbol;
   ENUM_TIMEFRAMES m_timeframe;

   int m_lookback;
   int m_left_bars;
   int m_right_bars;

   ENUM_STRUCTURE_DIRECTION m_previous_direction;

public:
   CMarketStructure(void)
   {
      m_symbol             = "";
      m_timeframe          = PERIOD_M15;
      m_lookback           = 120;
      m_left_bars          = 2;
      m_right_bars         = 2;
      m_previous_direction = STRUCTURE_NONE;
   }

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe,
             const int lookback = 120,
             const int left_bars = 2,
             const int right_bars = 2)
   {
      if(lookback < 20 ||
         left_bars < 1 ||
         right_bars < 1 ||
         lookback <= left_bars + right_bars + 5)
      {
         Print("[MarketStructure] Invalid parameters.");
         return false;
      }

      m_symbol             = symbol;
      m_timeframe          = timeframe;
      m_lookback           = lookback;
      m_left_bars          = left_bars;
      m_right_bars         = right_bars;
      m_previous_direction = STRUCTURE_NONE;

      return true;
   }

   bool Analyze(SMarketStructure &result)
   {
      Reset(result);

      double highs[];
      double lows[];
      datetime times[];

      ArraySetAsSeries(highs, true);
      ArraySetAsSeries(lows, true);
      ArraySetAsSeries(times, true);

      int high_count = CopyHigh(
         m_symbol, m_timeframe, 0, m_lookback, highs
      );

      int low_count = CopyLow(
         m_symbol, m_timeframe, 0, m_lookback, lows
      );

      int time_count = CopyTime(
         m_symbol, m_timeframe, 0, m_lookback, times
      );

      if(high_count < m_lookback ||
         low_count < m_lookback ||
         time_count < m_lookback)
         return false;

      // Scan from the most recent confirmed pivot backward.
      for(int shift = m_right_bars + 1;
          shift < m_lookback - m_left_bars;
          shift++)
      {
         if(!result.latest_high.valid &&
            IsSwingHigh(highs, shift))
         {
            SetPivot(
               result.latest_high,
               highs[shift],
               times[shift],
               shift
            );
         }
         else if(result.latest_high.valid &&
                 !result.previous_high.valid &&
                 IsSwingHigh(highs, shift))
         {
            SetPivot(
               result.previous_high,
               highs[shift],
               times[shift],
               shift
            );
         }

         if(!result.latest_low.valid &&
            IsSwingLow(lows, shift))
         {
            SetPivot(
               result.latest_low,
               lows[shift],
               times[shift],
               shift
            );
         }
         else if(result.latest_low.valid &&
                 !result.previous_low.valid &&
                 IsSwingLow(lows, shift))
         {
            SetPivot(
               result.previous_low,
               lows[shift],
               times[shift],
               shift
            );
         }

         if(result.latest_high.valid &&
            result.previous_high.valid &&
            result.latest_low.valid &&
            result.previous_low.valid)
            break;
      }

      if(!result.latest_high.valid ||
         !result.previous_high.valid ||
         !result.latest_low.valid ||
         !result.previous_low.valid)
         return false;

      result.higher_high =
         result.latest_high.price > result.previous_high.price;

      result.lower_high =
         result.latest_high.price < result.previous_high.price;

      result.higher_low =
         result.latest_low.price > result.previous_low.price;

      result.lower_low =
         result.latest_low.price < result.previous_low.price;

      if(result.higher_high && result.higher_low)
         result.direction = STRUCTURE_BULLISH;
      else if(result.lower_high && result.lower_low)
         result.direction = STRUCTURE_BEARISH;
      else
         result.direction = STRUCTURE_NONE;

      double last_close = iClose(m_symbol, m_timeframe, 1);
      double previous_close = iClose(m_symbol, m_timeframe, 2);

      if(last_close <= 0 || previous_close <= 0)
         return false;

      // Detect a NEW bullish break.
      // Previous candle must be at/below the pivot.
      // Latest closed candle must close above the pivot.
      bool bullish_break =
         previous_close <= result.latest_high.price &&
         last_close > result.latest_high.price;

      // Detect a NEW bearish break.
      bool bearish_break =
         previous_close >= result.latest_low.price &&
         last_close < result.latest_low.price;

      // Classify each break as either BOS or CHoCH.
      // CHoCH = break against the previously confirmed structure.
      if(bullish_break)
      {
         if(m_previous_direction == STRUCTURE_BEARISH)
            result.bullish_choch = true;
         else
            result.bullish_bos = true;
      }

      if(bearish_break)
      {
         if(m_previous_direction == STRUCTURE_BULLISH)
            result.bearish_choch = true;
         else
            result.bearish_bos = true;
      }

      // Update remembered direction only when a clear structure exists.
      if(result.direction != STRUCTURE_NONE)
         m_previous_direction = result.direction;

      return true;
   }

   void ResetHistory(void)
   {
      m_previous_direction = STRUCTURE_NONE;
   }

private:
   void Reset(SMarketStructure &result)
   {
      ZeroMemory(result);

      result.direction = STRUCTURE_NONE;
   }

   void SetPivot(SPivotPoint &pivot,
                 const double price,
                 const datetime time,
                 const int shift)
   {
      pivot.price = price;
      pivot.time  = time;
      pivot.shift = shift;
      pivot.valid = true;
   }

   bool IsSwingHigh(const double &values[], const int shift)
   {
      double candidate = values[shift];

      for(int i = 1; i <= m_left_bars; i++)
      {
         if(candidate <= values[shift + i])
            return false;
      }

      for(int i = 1; i <= m_right_bars; i++)
      {
         if(candidate <= values[shift - i])
            return false;
      }

      return true;
   }

   bool IsSwingLow(const double &values[], const int shift)
   {
      double candidate = values[shift];

      for(int i = 1; i <= m_left_bars; i++)
      {
         if(candidate >= values[shift + i])
            return false;
      }

      for(int i = 1; i <= m_right_bars; i++)
      {
         if(candidate >= values[shift - i])
            return false;
      }

      return true;
   }
};

#endif
