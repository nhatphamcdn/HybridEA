#ifndef HYBRID_EA_POSITION_LIMITS_MQH
#define HYBRID_EA_POSITION_LIMITS_MQH

#include "../Core/EAConfig.mqh"
#include "../Core/EAEnums.mqh"
#include "PositionManager.mqh"

//==================================================
// POSITION LIMITS (0 = UNLIMITED)
//==================================================
class CPositionLimits
{
private:
   bool m_enabled;

   int m_max_total_positions;
   int m_max_trend_positions;
   int m_max_sideway_positions;
   int m_max_dca_positions;
   int m_max_recovery_positions;
   int m_max_hedge_positions;

   bool m_initialized;

public:
   CPositionLimits(void)
   {
      m_enabled                = false;
      m_max_total_positions    = 0;
      m_max_trend_positions    = 0;
      m_max_sideway_positions  = 0;
      m_max_dca_positions      = 0;
      m_max_recovery_positions = 0;
      m_max_hedge_positions    = 0;

      m_initialized = false;
   }

   bool Init(const S_EAConfig &config)
   {
      if(config.max_total_positions < 0 ||
         config.max_trend_positions < 0 ||
         config.max_sideway_positions < 0 ||
         config.max_dca_positions < 0 ||
         config.max_recovery_positions < 0 ||
         config.max_hedge_positions < 0)
      {
         Print("[PositionLimits] Invalid negative position limits.");
         return false;
      }

      m_enabled                = config.enable_position_limits;
      m_max_total_positions    = config.max_total_positions;
      m_max_trend_positions    = config.max_trend_positions;
      m_max_sideway_positions  = config.max_sideway_positions;
      m_max_dca_positions      = config.max_dca_positions;
      m_max_recovery_positions = config.max_recovery_positions;
      m_max_hedge_positions    = config.max_hedge_positions;

      m_initialized = true;

      PrintFormat(
         "[PositionLimits] Initialized | Enabled=%s | Total=%d | Trend=%d | Sideway=%d | DCA=%d | Recovery=%d | Hedge=%d (0=Unlimited)",
         m_enabled ? "YES" : "NO",
         m_max_total_positions,
         m_max_trend_positions,
         m_max_sideway_positions,
         m_max_dca_positions,
         m_max_recovery_positions,
         m_max_hedge_positions
      );

      return true;
   }

   bool CanOpen(
      const CPositionManager &manager,
      const ENUM_POSITION_ROLE role,
      const ENUM_TRADE_DIRECTION direction,
      string &reason
   ) const
   {
      reason = "";

      if(!m_initialized)
      {
         reason = "PositionLimits is not initialized.";
         return false;
      }

      if(role == POSITION_ROLE_UNKNOWN)
      {
         reason = "Cannot open position with UNKNOWN role.";
         return false;
      }

      if(direction != DIRECTION_BUY &&
         direction != DIRECTION_SELL)
      {
         reason = "Invalid trade direction.";
         return false;
      }

      if(!m_enabled)
      {
         reason = "Position limits disabled (unlimited).";
         return true;
      }

      // 1. Check total position limit (0 = unlimited).
      if(m_max_total_positions > 0 &&
         manager.TotalPositions() >= m_max_total_positions)
      {
         reason = "Maximum total positions reached.";
         return false;
      }

      // 2. Check role-specific limits (0 = unlimited).
      int count = manager.CountByRole(role);

      switch(role)
      {
         case POSITION_ROLE_TREND:
            if(m_max_trend_positions > 0 && count >= m_max_trend_positions)
            {
               reason = "Maximum TREND positions reached.";
               return false;
            }
            break;

         case POSITION_ROLE_SIDEWAY:
            if(m_max_sideway_positions > 0 && count >= m_max_sideway_positions)
            {
               reason = "Maximum SIDEWAY positions reached.";
               return false;
            }
            break;

         case POSITION_ROLE_DCA:
            if(m_max_dca_positions > 0 && count >= m_max_dca_positions)
            {
               reason = "Maximum DCA positions reached.";
               return false;
            }
            break;

         case POSITION_ROLE_RECOVERY:
            if(m_max_recovery_positions > 0 && count >= m_max_recovery_positions)
            {
               reason = "Maximum RECOVERY positions reached.";
               return false;
            }
            break;

         case POSITION_ROLE_HEDGE:
            if(m_max_hedge_positions > 0 && count >= m_max_hedge_positions)
            {
               reason = "Maximum HEDGE positions reached.";
               return false;
            }
            break;

         default:
            reason = "Unsupported position role.";
            return false;
      }

      reason = "Position limit check passed.";
      return true;
   }

   void Release(void)
   {
      m_enabled                = false;
      m_max_total_positions    = 0;
      m_max_trend_positions    = 0;
      m_max_sideway_positions  = 0;
      m_max_dca_positions      = 0;
      m_max_recovery_positions = 0;
      m_max_hedge_positions    = 0;

      m_initialized = false;

      Print("[PositionLimits] Released.");
   }
};

#endif
