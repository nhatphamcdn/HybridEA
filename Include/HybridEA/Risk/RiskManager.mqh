#ifndef HYBRID_EA_RISK_MANAGER_MQH
#define HYBRID_EA_RISK_MANAGER_MQH

#include "../Core/EAConfig.mqh"

//==================================================
// RISK MANAGER
//==================================================
class CRiskManager
{
private:
   bool   m_enabled;
   double m_daily_loss_limit_percent;
   double m_max_equity_drawdown_percent;

   double m_day_start_equity;
   double m_peak_equity;

   double m_current_daily_loss_percent;
   double m_current_drawdown_percent;

   int m_current_day_key;

   bool m_initialized;
   bool m_daily_loss_locked;
   bool m_drawdown_locked;

   string m_lock_reason;

   int GetDateKey(const datetime value) const
   {
      MqlDateTime date;

      if(!TimeToStruct(value, date))
         return 0;

      return date.year * 10000 + date.mon * 100 + date.day;
   }

   void LogRiskLock(void)
   {
      double balance     = AccountInfoDouble(ACCOUNT_BALANCE);
      double equity      = AccountInfoDouble(ACCOUNT_EQUITY);
      double floating_pl = equity - balance;

      Print("==================================================");
      Print("[RiskManager] NEW RISK LOCK");
      PrintFormat("[RiskManager] Reason: %s", m_lock_reason);
      PrintFormat(
         "[RiskManager] Balance=%.2f | Equity=%.2f | Floating P/L=%.2f",
         balance, equity, floating_pl
      );
      PrintFormat(
         "[RiskManager] Day Start Equity=%.2f | Daily Loss=%.2f%% | Daily Limit=%.2f%%",
         m_day_start_equity,
         m_current_daily_loss_percent,
         m_daily_loss_limit_percent
      );
      PrintFormat(
         "[RiskManager] Peak Equity=%.2f | Equity DD=%.2f%% | Max DD=%.2f%%",
         m_peak_equity,
         m_current_drawdown_percent,
         m_max_equity_drawdown_percent
      );
      Print("==================================================");
   }

   void ResetDailyBaseline(const double current_equity)
   {
      m_day_start_equity           = current_equity;
      m_current_daily_loss_percent = 0.0;
      m_daily_loss_locked          = false;
      m_lock_reason                = "";
   }

   void UpdateDailyBaseline(const double current_equity)
   {
      int day_key = GetDateKey(TimeCurrent());

      if(day_key == 0)
         return;

      if(m_current_day_key == 0 || day_key != m_current_day_key)
      {
         m_current_day_key = day_key;
         ResetDailyBaseline(current_equity);
      }
   }

   void UpdateDailyLoss(const double current_equity)
   {
      if(m_day_start_equity <= 0.0)
      {
         m_current_daily_loss_percent = 0.0;
         return;
      }

      double loss = m_day_start_equity - current_equity;

      m_current_daily_loss_percent =
         MathMax(0.0, loss / m_day_start_equity * 100.0);

      if(m_enabled &&
         m_daily_loss_limit_percent > 0.0 &&
         m_current_daily_loss_percent >= m_daily_loss_limit_percent)
      {
         m_daily_loss_locked = true;
      }
   }

   void UpdateEquityDrawdown(const double current_equity)
   {
      if(current_equity > m_peak_equity)
         m_peak_equity = current_equity;

      if(m_peak_equity <= 0.0)
      {
         m_current_drawdown_percent = 0.0;
         return;
      }

      double drawdown = m_peak_equity - current_equity;

      m_current_drawdown_percent =
         MathMax(0.0, drawdown / m_peak_equity * 100.0);

      if(m_enabled &&
         m_max_equity_drawdown_percent > 0.0 &&
         m_current_drawdown_percent >= m_max_equity_drawdown_percent)
      {
         m_drawdown_locked = true;
      }
   }

   void UpdateLockReason(void)
   {
      m_lock_reason = "";

      if(!m_enabled)
         return;

      if(m_daily_loss_locked)
         m_lock_reason = "Daily loss limit reached.";

      if(m_drawdown_locked)
      {
         if(m_lock_reason != "")
            m_lock_reason += " ";

         m_lock_reason += "Maximum equity drawdown reached.";
      }
   }

public:
   CRiskManager(void)
   {
      m_enabled                     = false;
      m_daily_loss_limit_percent    = 0.0;
      m_max_equity_drawdown_percent = 0.0;

      m_day_start_equity           = 0.0;
      m_peak_equity                = 0.0;
      m_current_daily_loss_percent = 0.0;
      m_current_drawdown_percent   = 0.0;

      m_current_day_key   = 0;
      m_initialized       = false;
      m_daily_loss_locked = false;
      m_drawdown_locked   = false;
      m_lock_reason       = "";
   }

   bool Init(const S_EAConfig &config)
   {
      if(config.daily_loss_limit_percent < 0.0 ||
         config.daily_loss_limit_percent > 100.0 ||
         config.max_equity_drawdown_percent < 0.0 ||
         config.max_equity_drawdown_percent > 100.0)
      {
         Print("[RiskManager] Invalid risk configuration.");
         return false;
      }

      double current_equity = AccountInfoDouble(ACCOUNT_EQUITY);

      if(current_equity <= 0.0)
      {
         Print("[RiskManager] Invalid account equity.");
         return false;
      }

      m_enabled                     = config.enable_risk_limits;
      m_daily_loss_limit_percent    = config.daily_loss_limit_percent;
      m_max_equity_drawdown_percent = config.max_equity_drawdown_percent;

      m_day_start_equity           = current_equity;
      m_peak_equity                = current_equity;
      m_current_day_key            = GetDateKey(TimeCurrent());
      m_current_daily_loss_percent = 0.0;
      m_current_drawdown_percent   = 0.0;

      m_daily_loss_locked = false;
      m_drawdown_locked   = false;
      m_lock_reason       = "";
      m_initialized       = true;

      PrintFormat(
         "[RiskManager] Initialized | LockEnabled=%s | DailyLimit=%.2f%% | MaxDD=%.2f%% | Equity=%.2f",
         m_enabled ? "YES" : "NO",
         m_daily_loss_limit_percent,
         m_max_equity_drawdown_percent,
         current_equity
      );

      return true;
   }

   bool Update(void)
   {
      if(!m_initialized)
         return false;

      double current_equity = AccountInfoDouble(ACCOUNT_EQUITY);

      if(current_equity <= 0.0)
         return false;

      bool was_daily_locked    = m_daily_loss_locked;
      bool was_drawdown_locked = m_drawdown_locked;

      UpdateDailyBaseline(current_equity);

      if(!m_daily_loss_locked)
         was_daily_locked = false;

      UpdateDailyLoss(current_equity);
      UpdateEquityDrawdown(current_equity);

      UpdateLockReason();

      if(m_enabled)
      {
         bool new_daily_lock    = (!was_daily_locked && m_daily_loss_locked);
         bool new_drawdown_lock = (!was_drawdown_locked && m_drawdown_locked);

         if(new_daily_lock || new_drawdown_lock)
            LogRiskLock();
      }

      return true;
   }

   bool CanOpenNewPosition(string &reason) const
   {
      reason = "";

      if(!m_initialized)
      {
         reason = "RiskManager is not initialized.";
         return false;
      }

      if(!m_enabled)
      {
         reason = "Risk limits disabled.";
         return true;
      }

      if(m_daily_loss_locked || m_drawdown_locked)
      {
         reason = m_lock_reason;
         return false;
      }

      reason = "Risk check passed.";
      return true;
   }

   bool IsLocked(void) const
   {
      return (m_enabled && (m_daily_loss_locked || m_drawdown_locked));
   }

   double DailyLossPercent(void) const
   {
      return m_current_daily_loss_percent;
   }

   double EquityDrawdownPercent(void) const
   {
      return m_current_drawdown_percent;
   }

   double DayStartEquity(void) const
   {
      return m_day_start_equity;
   }

   double PeakEquity(void) const
   {
      return m_peak_equity;
   }

   string LockReason(void) const
   {
      return m_lock_reason;
   }

   void Release(void)
   {
      m_enabled                     = false;
      m_daily_loss_limit_percent    = 0.0;
      m_max_equity_drawdown_percent = 0.0;
      m_day_start_equity            = 0.0;
      m_peak_equity                 = 0.0;
      m_current_daily_loss_percent  = 0.0;
      m_current_drawdown_percent    = 0.0;
      m_current_day_key             = 0;
      m_daily_loss_locked           = false;
      m_drawdown_locked             = false;
      m_lock_reason                 = "";
      m_initialized                 = false;

      Print("[RiskManager] Released.");
   }
};

#endif
