#ifndef HYBRID_EA_TRADE_CONTEXT_MQH
#define HYBRID_EA_TRADE_CONTEXT_MQH

#include <HybridEA/Core/EAConfig.mqh>

class CTradeContext
{
private:
   string m_symbol;

   ulong m_magic_number;

   ENUM_TIMEFRAMES m_context_tf;
   ENUM_TIMEFRAMES m_entry_tf;

   double m_point;
   double m_tick_size;

   int m_digits;

   bool m_initialized;

public:
   CTradeContext()
   {
      m_symbol = "";
      m_magic_number = 0;

      m_context_tf = PERIOD_M15;
      m_entry_tf = PERIOD_M1;

      m_point = 0;
      m_tick_size = 0;

      m_digits = 0;
      m_initialized = false;
   }

   bool Initialize(
      const S_EAConfig &config,
      string &error_message
   )
   {
      error_message = "";
      m_initialized = false;

      m_symbol = config.symbol;

      if(m_symbol == "")
         m_symbol = _Symbol;

      if(!SymbolSelect(m_symbol, true))
      {
         error_message = "Cannot select symbol: " + m_symbol;
         return false;
      }

      m_magic_number = config.magic_number;

      m_context_tf = config.context_timeframe;
      m_entry_tf = config.entry_timeframe;

      m_point = SymbolInfoDouble(
         m_symbol,
         SYMBOL_POINT
      );

      m_tick_size = SymbolInfoDouble(
         m_symbol,
         SYMBOL_TRADE_TICK_SIZE
      );

      m_digits = (int)SymbolInfoInteger(
         m_symbol,
         SYMBOL_DIGITS
      );

      if(m_point <= 0 || m_tick_size <= 0)
      {
         error_message = "Invalid symbol price properties.";
         return false;
      }

      m_initialized = true;

      return true;
   }

   bool IsInitialized() const
   {
      return m_initialized;
   }

   string Symbol() const
   {
      return m_symbol;
   }

   ulong MagicNumber() const
   {
      return m_magic_number;
   }

   ENUM_TIMEFRAMES ContextTimeframe() const
   {
      return m_context_tf;
   }

   ENUM_TIMEFRAMES EntryTimeframe() const
   {
      return m_entry_tf;
   }

   double Point() const
   {
      return m_point;
   }

   double TickSize() const
   {
      return m_tick_size;
   }

   int Digits() const
   {
      return m_digits;
   }
};

#endif
