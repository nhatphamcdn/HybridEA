#ifndef HYBRID_EA_MA_MQH
#define HYBRID_EA_MA_MQH

class CMovingAverage
{
private:
   int m_handle;

public:
   CMovingAverage(void) : m_handle(INVALID_HANDLE) {}

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe,
             const int period,
             const ENUM_MA_METHOD method,
             const ENUM_APPLIED_PRICE applied_price)
   {
      Release();

      m_handle = iMA(
         symbol,
         timeframe,
         period,
         0,
         method,
         applied_price
      );

      return (m_handle != INVALID_HANDLE);
   }

   bool Read(const int shift, double &value)
   {
      if(m_handle == INVALID_HANDLE)
         return false;

      double buffer[];
      ArraySetAsSeries(buffer, true);

      if(BarsCalculated(m_handle) <= shift)
         return false;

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

   bool IsReady(void) const
   {
      return (m_handle != INVALID_HANDLE);
   }
};

#endif
