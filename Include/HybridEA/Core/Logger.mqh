#ifndef HYBRID_EA_LOGGER_MQH
#define HYBRID_EA_LOGGER_MQH

#include <HybridEA/Core/EAEnums.mqh>

class CLogger
{
private:
   bool m_debug_enabled;
   string m_prefix;

   void Write(
      const ENUM_LOG_LEVEL level,
      const string message
   )
   {
      string level_text = "INFO";

      switch(level)
      {
         case LOG_LEVEL_DEBUG:
            level_text = "DEBUG";
            break;

         case LOG_LEVEL_WARNING:
            level_text = "WARNING";
            break;

         case LOG_LEVEL_ERROR:
            level_text = "ERROR";
            break;
      }

      PrintFormat(
         "[%s][%s][%s] %s",
         m_prefix,
         TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS),
         level_text,
         message
      );
   }

public:
   CLogger()
   {
      m_debug_enabled = true;
      m_prefix = "HybridEA";
   }

   void Initialize(
      const bool debug_enabled,
      const string prefix = "HybridEA"
   )
   {
      m_debug_enabled = debug_enabled;
      m_prefix = prefix;
   }

   void Debug(const string message)
   {
      if(m_debug_enabled)
         Write(LOG_LEVEL_DEBUG, message);
   }

   void Info(const string message)
   {
      Write(LOG_LEVEL_INFO, message);
   }

   void Warning(const string message)
   {
      Write(LOG_LEVEL_WARNING, message);
   }

   void Error(const string message)
   {
      Write(LOG_LEVEL_ERROR, message);
   }
};

#endif
