#ifndef HYBRID_EA_ATR_MQH
#define HYBRID_EA_ATR_MQH

class CATRIndicator
{
private:
   int m_handle;

public:
   CATRIndicator(void) : m_handle(INVALID_HANDLE) {}

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe,
             const int period)
   {
      Release();

      m_handle = iATR(symbol, timeframe, period);
      return (m_handle != INVALID_HANDLE);
   }

   bool Read(const int shift, double &value)
   {
      if(m_handle == INVALID_HANDLE)
         return false;

      if(BarsCalculated(m_handle) <= shift)
         return false;

      double buffer[];
      ArraySetAsSeries(buffer, true);

      if(CopyBuffer(m_handle, 0, shift, 1, buffer) != 1)
         return false;

      value = buffer[0];
      return (value != EMPTY_VALUE);
   }

   void Release(void)
   {
      if(m_handle != INVALID_HANDLE)
      {
         IndicatorRelease(m_handle);
         m_handle = INVALID_HANDLE;
      }
   }
};

#endif
