#ifndef HYBRID_EA_INDICATOR_MANAGER_MQH
#define HYBRID_EA_INDICATOR_MANAGER_MQH

#include "MovingAverage.mqh"
#include "ADXIndicator.mqh"
#include "ATRIndicator.mqh"

struct SIndicatorSnapshot
{
   double close_price;

   double sma16;
   double ema50;
   double ema200;

   double adx;
   double di_plus;
   double di_minus;

   double atr;
};

class CIndicatorManager
{
private:
   CMovingAverage m_sma16;
   CMovingAverage m_ema50;
   CMovingAverage m_ema200;

   CADXIndicator m_adx;
   CATRIndicator  m_atr;

   string          m_symbol;
   ENUM_TIMEFRAMES m_timeframe;
   bool            m_initialized;

public:
   CIndicatorManager(void)
   {
      m_symbol      = "";
      m_timeframe   = PERIOD_M15;
      m_initialized = false;
   }

   bool Init(const string symbol,
             const ENUM_TIMEFRAMES timeframe)
   {
      Release();

      m_symbol    = symbol;
      m_timeframe = timeframe;

      if(!m_sma16.Init(
         symbol, timeframe, 16, MODE_SMA, PRICE_CLOSE))
         return FailInit("SMA16");

      if(!m_ema50.Init(
         symbol, timeframe, 50, MODE_EMA, PRICE_CLOSE))
         return FailInit("EMA50");

      if(!m_ema200.Init(
         symbol, timeframe, 200, MODE_EMA, PRICE_CLOSE))
         return FailInit("EMA200");

      if(!m_adx.Init(symbol, timeframe, 14))
         return FailInit("ADX14");

      if(!m_atr.Init(symbol, timeframe, 14))
         return FailInit("ATR14");

      m_initialized = true;
      Print("[IndicatorManager] Initialized successfully.");

      return true;
   }

   bool Read(const int shift, SIndicatorSnapshot &snapshot)
   {
      if(!m_initialized)
         return false;

      snapshot.close_price = iClose(
         m_symbol,
         m_timeframe,
         shift
      );

      if(snapshot.close_price <= 0)
         return false;

      if(!m_sma16.Read(shift, snapshot.sma16))
         return false;

      if(!m_ema50.Read(shift, snapshot.ema50))
         return false;

      if(!m_ema200.Read(shift, snapshot.ema200))
         return false;

      if(!m_adx.Read(
         shift,
         snapshot.adx,
         snapshot.di_plus,
         snapshot.di_minus))
         return false;

      if(!m_atr.Read(shift, snapshot.atr))
         return false;

      return true;
   }

   void Release(void)
   {
      m_sma16.Release();
      m_ema50.Release();
      m_ema200.Release();

      m_adx.Release();
      m_atr.Release();

      m_initialized = false;
   }

   bool IsInitialized(void) const
   {
      return m_initialized;
   }

private:
   bool FailInit(const string indicator_name)
   {
      PrintFormat(
         "[IndicatorManager] Failed to initialize %s. Error: %d",
         indicator_name,
         GetLastError()
      );

      Release();
      return false;
   }
};

#endif
