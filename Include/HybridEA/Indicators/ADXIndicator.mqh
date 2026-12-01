#ifndef HYBRID_EA_ADX_MQH
#define HYBRID_EA_ADX_MQH

class CADXIndicator
{
private:
   int m_handle;

public:
   CADXIndicator(void) : m_handle(INVALID_HANDLE) {}

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe,
             const int period)
   {
      Release();

      m_handle = iADX(symbol, timeframe, period);
      return (m_handle != INVALID_HANDLE);
   }

   bool Read(const int shift,
             double &adx,
             double &di_plus,
             double &di_minus)
   {
      if(m_handle == INVALID_HANDLE)
         return false;

      if(BarsCalculated(m_handle) <= shift)
         return false;

      double adx_buffer[];
      double plus_buffer[];
      double minus_buffer[];

      ArraySetAsSeries(adx_buffer, true);
      ArraySetAsSeries(plus_buffer, true);
      ArraySetAsSeries(minus_buffer, true);

      if(CopyBuffer(m_handle, 0, shift, 1, adx_buffer) != 1)
         return false;

      if(CopyBuffer(m_handle, 1, shift, 1, plus_buffer) != 1)
         return false;

      if(CopyBuffer(m_handle, 2, shift, 1, minus_buffer) != 1)
         return false;

      adx       = adx_buffer[0];
      di_plus   = plus_buffer[0];
      di_minus  = minus_buffer[0];

      return (
         adx != EMPTY_VALUE &&
         di_plus != EMPTY_VALUE &&
         di_minus != EMPTY_VALUE
      );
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
