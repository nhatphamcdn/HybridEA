#ifndef HYBRID_EA_VOLATILITY_ANALYZER_MQH
#define HYBRID_EA_VOLATILITY_ANALYZER_MQH

enum ENUM_VOLATILITY_LEVEL
{
   VOLATILITY_UNKNOWN = 0,
   VOLATILITY_LOW,
   VOLATILITY_NORMAL,
   VOLATILITY_HIGH,
   VOLATILITY_EXTREME
};

struct SVolatilityAnalysis
{
   ENUM_VOLATILITY_LEVEL level;

   double current_atr;
   double average_atr;
   double atr_ratio;
};

class CVolatilityAnalyzer
{
private:
   int m_handle;
   int m_period;

   double m_low_threshold;
   double m_high_threshold;
   double m_extreme_threshold;

public:
   CVolatilityAnalyzer(void)
   {
      m_handle            = INVALID_HANDLE;
      m_period            = 20;

      m_low_threshold     = 0.70;
      m_high_threshold    = 1.30;
      m_extreme_threshold = 2.00;
   }

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe,
             const int period = 20)
   {
      Release();

      if(period < 5)
      {
         Print("[VolatilityAnalyzer] Invalid ATR period.");
         return false;
      }

      m_period = period;

      // Use ATR(14), same period as Phase 2.
      m_handle = iATR(symbol, timeframe, 14);

      if(m_handle == INVALID_HANDLE)
      {
         PrintFormat(
            "[VolatilityAnalyzer] iATR creation failed. Error=%d",
            GetLastError()
         );
         return false;
      }

      return true;
   }

   bool Analyze(SVolatilityAnalysis &result)
   {
      Reset(result);

      if(m_handle == INVALID_HANDLE)
         return false;

      if(BarsCalculated(m_handle) < m_period + 1)
         return false;

      double values[];
      ArraySetAsSeries(values, true);

      // Read closed candles only: shifts 1..period.
      int copied = CopyBuffer(
         m_handle,
         0,
         1,
         m_period,
         values
      );

      if(copied != m_period)
         return false;

      double total = 0.0;

      for(int i = 0; i < m_period; i++)
      {
         if(values[i] == EMPTY_VALUE || values[i] <= 0.0)
            return false;

         total += values[i];
      }

      result.current_atr = values[0];
      result.average_atr = total / m_period;

      if(result.average_atr <= 0.0)
         return false;

      result.atr_ratio =
         result.current_atr / result.average_atr;

      if(result.atr_ratio < m_low_threshold)
         result.level = VOLATILITY_LOW;
      else if(result.atr_ratio < m_high_threshold)
         result.level = VOLATILITY_NORMAL;
      else if(result.atr_ratio < m_extreme_threshold)
         result.level = VOLATILITY_HIGH;
      else
         result.level = VOLATILITY_EXTREME;

      return true;
   }

   void Release(void)
   {
      if(m_handle != INVALID_HANDLE)
      {
         IndicatorRelease(m_handle);
         m_handle = INVALID_HANDLE;
      }
   }

private:
   void Reset(SVolatilityAnalysis &result)
   {
      ZeroMemory(result);
      result.level = VOLATILITY_UNKNOWN;
   }
};

#endif
