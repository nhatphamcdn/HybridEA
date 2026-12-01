#ifndef HYBRID_EA_STATE_MQH
#define HYBRID_EA_STATE_MQH

#include <HybridEA/Core/EAEnums.mqh>

class CEAState
{
private:
   ENUM_EA_STATE m_state;
   ENUM_MARKET_REGIME m_regime;

   datetime m_state_changed_at;

public:
   CEAState()
   {
      m_state = EA_STATE_INITIALIZING;
      m_regime = REGIME_UNKNOWN;
      m_state_changed_at = 0;
   }

   void SetState(const ENUM_EA_STATE new_state)
   {
      if(m_state == new_state)
         return;

      m_state = new_state;
      m_state_changed_at = TimeCurrent();
   }

   ENUM_EA_STATE GetState() const
   {
      return m_state;
   }

   void SetMarketRegime(const ENUM_MARKET_REGIME regime)
   {
      m_regime = regime;
   }

   ENUM_MARKET_REGIME GetMarketRegime() const
   {
      return m_regime;
   }

   datetime GetStateChangedAt() const
   {
      return m_state_changed_at;
   }

   bool IsReady() const
   {
      return m_state == EA_STATE_READY ||
             m_state == EA_STATE_TRADING ||
             m_state == EA_STATE_RECOVERY;
   }

   bool IsLocked() const
   {
      return m_state == EA_STATE_LOCKED ||
             m_state == EA_STATE_ERROR;
   }

   bool CanOpenNewPosition() const
   {
      return m_state == EA_STATE_READY ||
             m_state == EA_STATE_TRADING;
   }
};

#endif
