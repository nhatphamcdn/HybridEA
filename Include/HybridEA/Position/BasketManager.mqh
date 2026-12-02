#ifndef HYBRID_EA_BASKET_MANAGER_MQH
#define HYBRID_EA_BASKET_MANAGER_MQH

#include <Trade/Trade.mqh>
#include "../Core/EAEnums.mqh"
#include "PositionManager.mqh"

//==================================================
// BASKET DATA
//==================================================

struct SBasketData
{
   ENUM_POSITION_TYPE direction;

   int      count;
   double   total_lots;
   double   weighted_open_price;
   double   breakeven_price;
   datetime oldest_open_time;

   double floating_profit;
   double swap_total;
   double total_commission;
   double net_profit;

   int    hedge_count;
   double hedge_lots;
   double hedge_net_profit;
   double combined_net_profit;

   void Reset(const ENUM_POSITION_TYPE dir)
   {
      direction = dir;

      count = 0;
      total_lots = 0.0;
      weighted_open_price = 0.0;
      breakeven_price = 0.0;
      oldest_open_time = 0;

      floating_profit = 0.0;
      swap_total = 0.0;
      total_commission = 0.0;
      net_profit = 0.0;

      hedge_count = 0;
      hedge_lots = 0.0;
      hedge_net_profit = 0.0;
      combined_net_profit = 0.0;
   }

   double EffectiveProfit(void) const
   {
      return (hedge_count > 0 ? combined_net_profit : net_profit);
   }
};

//==================================================
// SMART PRUNING PLAN
//==================================================

struct SPrunePlan
{
   bool               valid;
   ulong              loser_ticket;
   ENUM_POSITION_TYPE loser_direction;
   double             loser_total_volume;
   double             loser_close_volume;
   bool               is_partial_close;
   double             loser_close_pnl;

   ulong              winner_tickets[];
   double             winners_net_pnl;
   double             pool_used;
   double             estimated_cash_net;

   void Reset(void)
   {
      valid              = false;
      loser_ticket       = 0;
      loser_direction    = POSITION_TYPE_BUY;
      loser_total_volume = 0.0;
      loser_close_volume = 0.0;
      is_partial_close   = false;
      loser_close_pnl    = 0.0;

      ArrayResize(winner_tickets, 0);
      winners_net_pnl    = 0.0;
      pool_used          = 0.0;
      estimated_cash_net = 0.0;
   }

   void CopyFrom(const SPrunePlan &src)
   {
      valid              = src.valid;
      loser_ticket       = src.loser_ticket;
      loser_direction    = src.loser_direction;
      loser_total_volume = src.loser_total_volume;
      loser_close_volume = src.loser_close_volume;
      is_partial_close   = src.is_partial_close;
      loser_close_pnl    = src.loser_close_pnl;

      int sz = ArraySize(src.winner_tickets);
      ArrayResize(winner_tickets, sz);
      for(int i = 0; i < sz; i++)
         winner_tickets[i] = src.winner_tickets[i];

      winners_net_pnl    = src.winners_net_pnl;
      pool_used          = src.pool_used;
      estimated_cash_net = src.estimated_cash_net;
   }
};

//==================================================
// BASKET MANAGER (PROFIT OPTIMIZATION & SMART PRUNING)
//==================================================

class CBasketManager
{
private:
   CPositionManager *m_positions;
   CTrade            m_trade;

   string m_symbol;
   ulong  m_magic;
   double m_base_lot;
   bool   m_initialized;

   // Basket TP & Progressive Trailing
   double m_basket_tp_money;
   double m_basket_sl_money;
   bool   m_scale_tp_by_lots;
   double m_lot_tp_scale;
   double m_trailing_start_money;
   double m_trailing_giveback_money;

   // Sub-basket Winner Harvesting (when basket has deep outliers)
   bool   m_enable_winner_harvest;
   double m_harvest_start_money;
   double m_harvest_giveback_money;

   // Smart Pruning & Realized-Profit Surplus Shield
   double m_pruning_min_profit;
   double m_pruning_buffer;
   double m_min_winner_profit;
   bool   m_enable_cross_basket_pruning;
   bool   m_enable_profit_pool;
   double m_profit_pool_ratio;
   double m_profit_pool_reserve;
   int    m_pool_prune_min_dist_points;
   int    m_deep_clear_dist_points;

   double m_initial_balance;
   double m_protected_balance;
   double m_total_pool_credited;
   double m_total_pool_spent;

   // Optional Time Exits
   int m_breakeven_hours;
   int m_max_hold_hours;

   bool m_enable_basket_tp;
   bool m_enable_basket_sl;
   bool m_enable_trailing;
   bool m_enable_pruning;
   bool   m_enable_recovery_be;
   double m_recovery_be_profit;

   // Peak trackers
   double m_buy_peak_profit;
   double m_sell_peak_profit;
   double m_buy_harvest_peak;
   double m_sell_harvest_peak;
   int    m_buy_last_count;
   int    m_sell_last_count;

   //==================================================
   // VOLUME, SCALING & REALIZED-PROFIT SURPLUS HELPERS
   //==================================================

   int GetVolumeDigits(const double step) const
   {
      for(int d = 0; d <= 8; d++)
      {
         if(MathAbs(step - NormalizeDouble(step, d)) < 1e-8)
            return d;
      }
      return 8;
   }

   double NormalizeLot(const double raw_lot) const
   {
      double min_vol = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double max_vol = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      double step    = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);

      if(min_vol <= 0.0 || max_vol <= 0.0 || step <= 0.0)
         return 0.0;

      if(raw_lot < min_vol - 1e-8)
         return 0.0;

      double v = MathMin(raw_lot, max_vol);
      v = MathFloor(v / step + 1e-8) * step;
      v = NormalizeDouble(v, GetVolumeDigits(step));

      return (v >= min_vol - 1e-8 ? v : 0.0);
   }

   double GetScaledTarget(const double total_lots, const double base_target) const
   {
      if(!m_scale_tp_by_lots || m_base_lot <= 0.0 || total_lots <= m_base_lot)
         return base_target;

      double units = total_lots / m_base_lot;
      return base_target * (1.0 + (units - 1.0) * m_lot_tp_scale);
   }

   double GetPositionOffsidePoints(const SPositionData &pos) const
   {
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      if(point <= 0.0)
         return 0.0;

      double diff =
         (pos.type == POSITION_TYPE_BUY
          ? (pos.open_price - pos.current_price)
          : (pos.current_price - pos.open_price));

      return MathMax(0.0, diff / point);
   }

   void GetFloatingLossBreakdown(double &total_loss, double &deep_loss) const
   {
      total_loss = 0.0;
      deep_loss  = 0.0;

      if(m_positions == NULL)
         return;

      const int total = m_positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(pos.net_profit < 0.0)
         {
            double mag = MathAbs(pos.net_profit);
            total_loss += mag;

            if(GetPositionOffsidePoints(pos) >= (double)m_deep_clear_dist_points)
               deep_loss += mag;
         }
      }
   }

   double GetCycleProfit(void) const
   {
      double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
      return MathMax(0.0, cur_bal - m_initial_balance);
   }

   double GetAvailableProfitSurplus(void) const
   {
      if(!m_enable_profit_pool)
         return 0.0;

      double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
      double floor   = MathMax(m_protected_balance, m_initial_balance);
      return MathMax(0.0, cur_bal - floor);
   }

   double GetZombieCleanseBudget(void) const
   {
      if(!m_enable_profit_pool)
         return 0.0;

      // Strictly calculate profit from the CURRENT cycle's Root Balance ("lô mới"):
      // NEVER spend a single cent of previously locked Root Balance!
      double cycle_profit = GetCycleProfit();
      double base_surplus = GetAvailableProfitSurplus();

      if(cycle_profit >= 80.0)
         return MathMax(base_surplus, cycle_profit * 0.55);

      return base_surplus;
   }

   void SyncCycleRootOnFlat(void)
   {
      if(m_positions == NULL || m_positions.PositionsCount() > 0)
         return;

      double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
      // Keep a live War-Chest buffer (e.g. $60 at $1k, scaling at 6% of Balance)
      // ready to snipe fresh -$16 breakouts immediately, while strictly ratcheting
      // RootBalance & Floor UPWARD so Balance can never sawtooth backward!
      double war_chest = MathMax(m_profit_pool_reserve * 4.0, cur_bal * 0.06);
      double lockable_root = cur_bal - war_chest;

      if(lockable_root > m_initial_balance + 0.01)
      {
         PrintFormat(
            "[BasketManager] Cycle flat -> RootBalance ratcheted: %.2f -> %.2f (WarChest=%.2f)",
            m_initial_balance,
            lockable_root,
            cur_bal - lockable_root
         );
         m_initial_balance = lockable_root;
      }

      if(m_protected_balance < m_initial_balance)
         m_protected_balance = m_initial_balance;
   }

   void RatchetCleanBookFloor(void)
   {
      if(!m_enable_profit_pool)
         return;

      double total_loss = 0.0;
      double deep_loss  = 0.0;
      GetFloatingLossBreakdown(total_loss, deep_loss);

      if(total_loss <= 0.05)
      {
         double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
         double max_war_chest = MathMax(m_profit_pool_reserve * 4.0, cur_bal * 0.12);
         if(cur_bal - m_protected_balance > max_war_chest)
            m_protected_balance = MathMax(m_protected_balance, cur_bal - max_war_chest);
      }

      if(m_protected_balance < m_initial_balance)
         m_protected_balance = m_initial_balance;
   }

   void CreditProfitPool(const double realized_net_profit)
   {
      if(realized_net_profit <= 0.0)
         return;

      if(!m_enable_profit_pool)
      {
         m_protected_balance = AccountInfoDouble(ACCOUNT_BALANCE);
         return;
      }

      // Always permanently lock (1 - m_profit_pool_ratio) (48%) of every winning
      // close into m_protected_balance above m_initial_balance; the other 52%
      // builds this cycle's Surplus to optimize & clear bad positions.
      const double lock_ratio  = MathMax(0.10, 1.0 - m_profit_pool_ratio);
      const double locked_gain = realized_net_profit * lock_ratio;

      m_protected_balance   += locked_gain;
      m_total_pool_credited += (realized_net_profit - locked_gain);

      double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
      if(m_protected_balance > cur_bal)
         m_protected_balance = cur_bal;

      RatchetCleanBookFloor();
   }

   //==================================================
   // PEAK STATE HELPERS
   //==================================================

   void ResetDirectionState(const ENUM_POSITION_TYPE direction)
   {
      if(direction == POSITION_TYPE_BUY)
      {
         m_buy_peak_profit  = 0.0;
         m_buy_harvest_peak = 0.0;
         m_buy_last_count   = 0;
      }
      else
      {
         m_sell_peak_profit  = 0.0;
         m_sell_harvest_peak = 0.0;
         m_sell_last_count   = 0;
      }
   }

   void SyncDirectionTracking(const SBasketData &basket)
   {
      if(basket.count <= 0)
      {
         ResetDirectionState(basket.direction);
         return;
      }

      const double effective_profit = basket.EffectiveProfit();
      const double start_threshold  =
         GetScaledTarget(basket.total_lots, m_trailing_start_money);

      if(basket.direction == POSITION_TYPE_BUY)
      {
         if(m_buy_last_count > 0 && basket.count < m_buy_last_count)
         {
            m_buy_peak_profit  = (effective_profit >= start_threshold ? effective_profit : 0.0);
            m_buy_harvest_peak = 0.0;
         }

         m_buy_last_count = basket.count;
      }
      else
      {
         if(m_sell_last_count > 0 && basket.count < m_sell_last_count)
         {
            m_sell_peak_profit  = (effective_profit >= start_threshold ? effective_profit : 0.0);
            m_sell_harvest_peak = 0.0;
         }

         m_sell_last_count = basket.count;
      }
   }

   //==================================================
   // BUILD BASKET SNAPSHOT
   //==================================================

   bool BuildBasket(const ENUM_POSITION_TYPE direction,
                    SBasketData &basket)
   {
      basket.Reset(direction);

      if(m_positions == NULL)
         return false;

      const int total = m_positions.PositionsCount();
      const ENUM_POSITION_TYPE hedge_dir =
         (direction == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      const string hedge_tag = CPositionManager::GetBasketTag(direction);

      double weighted_sum = 0.0;

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(pos.type == direction && CPositionManager::IsCoreRole(pos.role))
         {
            basket.count++;
            basket.total_lots += pos.volume;
            weighted_sum += pos.open_price * pos.volume;

            if(pos.open_time > 0 &&
               (basket.oldest_open_time == 0 || pos.open_time < basket.oldest_open_time))
            {
               basket.oldest_open_time = pos.open_time;
            }

            basket.floating_profit  += (pos.profit + pos.swap);
            basket.swap_total       += pos.swap;
            basket.total_commission += pos.commission;
            basket.net_profit       += pos.net_profit;
            continue;
         }

         if(pos.type == hedge_dir &&
            CPositionManager::IsHedgeRole(pos.role) &&
            StringFind(pos.comment, hedge_tag) >= 0)
         {
            basket.hedge_count++;
            basket.hedge_lots       += pos.volume;
            basket.hedge_net_profit += pos.net_profit;
         }
      }

      basket.combined_net_profit = basket.net_profit + basket.hedge_net_profit;

      if(basket.total_lots > 0.0)
      {
         basket.weighted_open_price = weighted_sum / basket.total_lots;
         basket.breakeven_price = ComputeBreakevenPrice(
            direction,
            basket.weighted_open_price,
            basket.total_lots,
            basket.swap_total + basket.total_commission
         );
      }

      return true;
   }

   double ComputeBreakevenPrice(
      const ENUM_POSITION_TYPE direction,
      const double weighted_open_price,
      const double total_lots,
      const double non_price_pnl
   ) const
   {
      if(total_lots <= 0.0 || weighted_open_price <= 0.0)
         return weighted_open_price;

      double tick_size  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double tick_value = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE_PROFIT);

      if(tick_value <= 0.0)
         tick_value = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);

      int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);

      if(tick_size <= 0.0 || tick_value <= 0.0)
         return NormalizeDouble(weighted_open_price, digits);

      double value_per_price_unit = total_lots * (tick_value / tick_size);

      if(value_per_price_unit <= 0.0)
         return NormalizeDouble(weighted_open_price, digits);

      double offset = non_price_pnl / value_per_price_unit;
      double be_price =
         (direction == POSITION_TYPE_BUY
          ? weighted_open_price - offset
          : weighted_open_price + offset);

      return NormalizeDouble(be_price, digits);
   }

   //==================================================
   // MULTI-LEG / HEDGED SL & TP UNIFICATION
   //==================================================

   bool SyncBasketOrders(const SBasketData &basket)
   {
      if(basket.count < 2 && basket.hedge_count == 0)
         return false;

      bool modified_any = false;
      const int total = m_positions.PositionsCount();
      const ENUM_POSITION_TYPE hedge_dir =
         (basket.direction == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      const string hedge_tag = CPositionManager::GetBasketTag(basket.direction);

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         bool is_core_member =
            (pos.type == basket.direction && CPositionManager::IsCoreRole(pos.role));

         bool is_matching_hedge =
            (pos.type == hedge_dir &&
             CPositionManager::IsHedgeRole(pos.role) &&
             StringFind(pos.comment, hedge_tag) >= 0);

         if(!is_core_member && !is_matching_hedge)
            continue;

         if(pos.stop_loss <= 0.0 && pos.take_profit <= 0.0)
            continue;

         if(m_trade.PositionModify(pos.ticket, 0.0, 0.0))
            modified_any = true;
      }

      if(modified_any)
         m_positions.Refresh();

      return modified_any;
   }

   //==================================================
   // CLOSE EXECUTION
   //==================================================

   bool CloseBasket(const ENUM_POSITION_TYPE direction)
   {
      ulong tickets[];
      ArrayResize(tickets, 0);

      const int total = m_positions.PositionsCount();
      const ENUM_POSITION_TYPE hedge_dir =
         (direction == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      const string hedge_tag = CPositionManager::GetBasketTag(direction);

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         bool is_core_member =
            (pos.type == direction && CPositionManager::IsCoreRole(pos.role));

         bool is_matching_hedge =
            (pos.type == hedge_dir &&
             CPositionManager::IsHedgeRole(pos.role) &&
             StringFind(pos.comment, hedge_tag) >= 0);

         if(!is_core_member && !is_matching_hedge)
            continue;

         int sz = ArraySize(tickets);
         ArrayResize(tickets, sz + 1);
         tickets[sz] = pos.ticket;
      }

      if(ArraySize(tickets) == 0)
      {
         ResetDirectionState(direction);
         return true;
      }

      bool all_closed = true;

      for(int i = 0; i < ArraySize(tickets); i++)
      {
         if(!m_trade.PositionClose(tickets[i]))
         {
            all_closed = false;
            PrintFormat(
               "[BasketManager] Basket close failed | Ticket=%I64u | Retcode=%u (%s)",
               tickets[i],
               m_trade.ResultRetcode(),
               m_trade.ResultRetcodeDescription()
            );
         }
      }

      m_positions.InvalidateCommissionCache();
      m_positions.Refresh();

      if(all_closed)
         ResetDirectionState(direction);
      else
      {
         if(direction == POSITION_TYPE_BUY)
            m_buy_peak_profit = 0.0;
         else
            m_sell_peak_profit = 0.0;
      }

      return all_closed;
   }

   //==================================================
   // OPTIONAL SAFETY EXITS (OFF BY DEFAULT IN NO-SL MODE)
   //==================================================

   bool ManageBasketSL(const SBasketData &basket)
   {
      if(!m_enable_basket_sl || m_basket_sl_money <= 0.0 || basket.count <= 0)
         return false;

      const double effective_profit = basket.EffectiveProfit();

      if(effective_profit <= -m_basket_sl_money)
      {
         PrintFormat(
            "[BasketManager] Basket Hard SL triggered | Dir=%s | EffectiveNet=%.2f <= -%.2f",
            EnumToString(basket.direction),
            effective_profit,
            m_basket_sl_money
         );

         CloseBasket(basket.direction);
         return true;
      }

      return false;
   }

   bool ManageBasketTimeExit(const SBasketData &basket)
   {
      if(basket.count <= 0 || basket.oldest_open_time <= 0)
         return false;

      datetime now = TimeCurrent();
      if(now <= basket.oldest_open_time)
         return false;

      long age_seconds = (long)(now - basket.oldest_open_time);
      const double effective_profit = basket.EffectiveProfit();

      if(m_max_hold_hours > 0 && age_seconds >= (long)m_max_hold_hours * 3600)
      {
         PrintFormat(
            "[BasketManager] Max hold time (%dh) reached | Dir=%s | EffectiveNet=%.2f -> Closing basket",
            m_max_hold_hours,
            EnumToString(basket.direction),
            effective_profit
         );

         if(CloseBasket(basket.direction) && effective_profit > 0.0)
            CreditProfitPool(effective_profit);

         return true;
      }

      if(m_breakeven_hours > 0 && age_seconds >= (long)m_breakeven_hours * 3600)
      {
         double min_be = MathMax(0.05, m_pruning_min_profit);

         if(effective_profit >= min_be)
         {
            PrintFormat(
               "[BasketManager] Stale basket breakeven exit (%dh+) | Dir=%s | EffectiveNet=%.2f",
               m_breakeven_hours,
               EnumToString(basket.direction),
               effective_profit
            );

            if(CloseBasket(basket.direction))
               CreditProfitPool(effective_profit);

            return true;
         }
      }

      return false;
   }

   //==================================================
   // UNIFIED LOT-SCALED BASKET TP & PROGRESSIVE TRAILING
   //==================================================

   bool ManageBasketProfitExit(const SBasketData &basket)
   {
      if(basket.count <= 0)
         return false;

      const double effective_profit = basket.EffectiveProfit();

      // Smart Recovery Breakeven Exit for multi-leg DCA baskets (count >= 2):
      // Instead of forcing a 0.03-0.06 lot recovery basket to wait for +$4 to +$7 TP
      // and risk dropping back underwater, exit cleanly as soon as it recovers!
      if(m_enable_recovery_be && basket.count >= 2)
      {
         const double be_target = MathMax(0.10, m_recovery_be_profit);

         // Deep recovery (3+ legs): immediate clean exit at breakeven+ (after swaps/commissions).
         if(basket.count >= 3 && effective_profit >= be_target)
         {
            if(CloseBasket(basket.direction))
            {
               CreditProfitPool(effective_profit);
               PrintFormat(
                  "[BasketManager] Recovery BREAKEVEN+ exit | Dir=%s | Legs=%d | Lots=%.2f | Net=+%.2f | Surplus=%.2f",
                  EnumToString(basket.direction),
                  basket.count,
                  basket.total_lots,
                  effective_profit,
                  GetAvailableProfitSurplus()
               );
            }
            return true;
         }

         // 2-leg DCA recovery: arm tight breakeven trailing at +2x be_target (e.g. +$0.50);
         // if momentum surges -> ride higher; if it stalls -> lock >= +$0.25 and escape clean!
         const double rec_start = MathMax(0.45, be_target * 2.0);
         double rec_peak =
            (basket.direction == POSITION_TYPE_BUY ? m_buy_peak_profit : m_sell_peak_profit);

         if(effective_profit >= rec_start)
         {
            if(effective_profit > rec_peak)
               rec_peak = effective_profit;

            if(basket.direction == POSITION_TYPE_BUY)
               m_buy_peak_profit = rec_peak;
            else
               m_sell_peak_profit = rec_peak;
         }

         if(rec_peak >= rec_start)
         {
            double rec_giveback = MathMin(0.25, rec_peak * 0.35);
            if(effective_profit <= rec_peak - rec_giveback && effective_profit >= be_target)
            {
               if(CloseBasket(basket.direction))
               {
                  CreditProfitPool(effective_profit);
                  PrintFormat(
                     "[BasketManager] Recovery BE-Trail exit | Dir=%s | Legs=%d | Lots=%.2f | Peak=+%.2f | Locked=+%.2f | Surplus=%.2f",
                     EnumToString(basket.direction),
                     basket.count,
                     basket.total_lots,
                     rec_peak,
                     effective_profit,
                     GetAvailableProfitSurplus()
                  );
               }
               return true;
            }
         }
      }

      const double scaled_tp =
         GetScaledTarget(basket.total_lots, m_basket_tp_money);
      const double scaled_start =
         GetScaledTarget(basket.total_lots, m_trailing_start_money);
      const double scaled_giveback =
         GetScaledTarget(basket.total_lots, m_trailing_giveback_money);

      // Fixed TP mode when trailing is disabled.
      if(m_enable_basket_tp && !m_enable_trailing)
      {
         if(effective_profit >= scaled_tp)
         {
            if(CloseBasket(basket.direction))
            {
               CreditProfitPool(effective_profit);
               PrintFormat(
                  "[BasketManager] Basket TP closed | Dir=%s | Lots=%.2f | Net=+%.2f | Pool=%.2f",
                  EnumToString(basket.direction),
                  basket.total_lots,
                  effective_profit,
                  GetAvailableProfitSurplus()
               );
            }
            return true;
         }
         return false;
      }

      if(!m_enable_trailing)
         return false;

      double peak =
         (basket.direction == POSITION_TYPE_BUY ? m_buy_peak_profit : m_sell_peak_profit);

      if(effective_profit >= scaled_start)
      {
         if(effective_profit > peak)
            peak = effective_profit;

         if(basket.direction == POSITION_TYPE_BUY)
            m_buy_peak_profit = peak;
         else
            m_sell_peak_profit = peak;
      }

      if(peak < scaled_start)
         return false;

      // Two-Stage Profit Runner Trailing:
      // Stage 1 (base profit zone): tight lock while filtering 1-tick spread noise.
      // Stage 2 (runner zone >= 1.6x TP): give momentum room to ride big Gold candles
      // while locking >= 74% of peak profit!
      double allow_giveback = MathMin(scaled_giveback, peak * 0.35);

      if(m_enable_basket_tp && peak >= scaled_tp * 1.60)
         allow_giveback = MathMax(scaled_giveback, MathMin(peak * 0.26, scaled_tp * 1.15));
      else if(m_enable_basket_tp && peak >= scaled_tp)
         allow_giveback = MathMin(scaled_giveback * 1.25, peak * 0.28);

      if(effective_profit <= peak - allow_giveback)
      {
         // Never panic-close into negative or near-zero tick noise; if spread
         // spiked below 35% of scaled_start, disarm peak and wait for real profit.
         if(effective_profit < scaled_start * 0.35)
         {
            if(basket.direction == POSITION_TYPE_BUY)
               m_buy_peak_profit = 0.0;
            else
               m_sell_peak_profit = 0.0;
            return false;
         }

         if(CloseBasket(basket.direction))
         {
            if(effective_profit > 0.0)
               CreditProfitPool(effective_profit);

            PrintFormat(
               "[BasketManager] Profit runner closed | Dir=%s | Lots=%.2f | Peak=+%.2f | Locked=+%.2f | Surplus=%.2f | Floor=%.2f",
               EnumToString(basket.direction),
               basket.total_lots,
               peak,
               effective_profit,
               GetAvailableProfitSurplus(),
               m_protected_balance
            );
         }
         return true;
      }

      return false;
   }

   //==================================================
   // SUB-BASKET WINNER HARVESTING (FUEL PROFIT POOL)
   //==================================================

   bool ManageWinnerHarvest(const SBasketData &basket)
   {
      if(!m_enable_winner_harvest)
         return false;

      // Never harvest core legs out from under an active hedge, and only harvest
      // when overall basket is held negative by deep outlier leg(s).
      if(basket.count < 2 || basket.hedge_count > 0 || basket.EffectiveProfit() >= 0.0)
      {
         if(basket.direction == POSITION_TYPE_BUY)
            m_buy_harvest_peak = 0.0;
         else
            m_sell_harvest_peak = 0.0;

         return false;
      }

      ulong  win_tickets[];
      ArrayResize(win_tickets, 0);

      double winners_net  = 0.0;
      double winners_lots = 0.0;

      const int total = m_positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(pos.type != basket.direction || !CPositionManager::IsCoreRole(pos.role))
            continue;

         if(pos.net_profit >= m_min_winner_profit)
         {
            int sz = ArraySize(win_tickets);
            ArrayResize(win_tickets, sz + 1);
            win_tickets[sz] = pos.ticket;
            winners_net    += pos.net_profit;
            winners_lots   += pos.volume;
         }
      }

      if(ArraySize(win_tickets) == 0)
      {
         if(basket.direction == POSITION_TYPE_BUY)
            m_buy_harvest_peak = 0.0;
         else
            m_sell_harvest_peak = 0.0;

         return false;
      }

      const double start_req = GetScaledTarget(winners_lots, m_harvest_start_money);
      double peak =
         (basket.direction == POSITION_TYPE_BUY ? m_buy_harvest_peak : m_sell_harvest_peak);

      if(winners_net >= start_req)
      {
         if(winners_net > peak)
            peak = winners_net;

         if(basket.direction == POSITION_TYPE_BUY)
            m_buy_harvest_peak = peak;
         else
            m_sell_harvest_peak = peak;
      }

      if(peak < start_req)
         return false;

      double giveback =
         MathMin(GetScaledTarget(winners_lots, m_harvest_giveback_money), peak * 0.28);

      if(winners_net <= peak - giveback)
      {
         if(winners_net < start_req * 0.45)
         {
            if(basket.direction == POSITION_TYPE_BUY)
               m_buy_harvest_peak = 0.0;
            else
               m_sell_harvest_peak = 0.0;
            return false;
         }

         bool any_closed = false;

         for(int i = 0; i < ArraySize(win_tickets); i++)
         {
            if(m_trade.PositionClose(win_tickets[i]))
               any_closed = true;
         }

         if(any_closed)
         {
            m_positions.InvalidateCommissionCache();
            m_positions.Refresh();

            if(winners_net > 0.0)
               CreditProfitPool(winners_net);

            if(basket.direction == POSITION_TYPE_BUY)
               m_buy_harvest_peak = 0.0;
            else
               m_sell_harvest_peak = 0.0;

            PrintFormat(
               "[BasketManager] Sub-basket winner harvest | Dir=%s | Legs=%d | HarvestNet=+%.2f (Peak=+%.2f) | Pool=%.2f",
               EnumToString(basket.direction),
               ArraySize(win_tickets),
               winners_net,
               peak,
               GetAvailableProfitSurplus()
            );
         }

         return any_closed;
      }

      return false;
   }

   //==================================================
   // MULTI-WINNER + CROSS-BASKET + PROFIT-POOL PRUNING
   //==================================================

   void CollectSortedWinners(
      const ENUM_POSITION_TYPE preferred_core_dir,
      const ulong exclude_ticket,
      SPositionData &same_winners[],
      SPositionData &cross_winners[]
   ) const
   {
      ArrayResize(same_winners, 0);
      ArrayResize(cross_winners, 0);

      const ENUM_POSITION_TYPE matching_hedge_dir =
         (preferred_core_dir == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      const string hedge_tag = CPositionManager::GetBasketTag(preferred_core_dir);

      const int total = m_positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(pos.ticket == exclude_ticket || pos.net_profit < m_min_winner_profit)
            continue;

         bool is_same_core =
            (pos.type == preferred_core_dir && CPositionManager::IsCoreRole(pos.role));

         bool is_matching_hedge =
            (pos.type == matching_hedge_dir &&
             CPositionManager::IsHedgeRole(pos.role) &&
             StringFind(pos.comment, hedge_tag) >= 0);

         if(is_same_core || is_matching_hedge)
         {
            int sz = ArraySize(same_winners);
            ArrayResize(same_winners, sz + 1);
            same_winners[sz] = pos;
         }
         else if(m_enable_cross_basket_pruning && CPositionManager::IsCoreRole(pos.role))
         {
            int sz = ArraySize(cross_winners);
            ArrayResize(cross_winners, sz + 1);
            cross_winners[sz] = pos;
         }
      }

      // Sort descending by net_profit so minimal number of winner tickets is used.
      SortPositionsDescByProfit(same_winners);
      SortPositionsDescByProfit(cross_winners);
   }

   void SortPositionsDescByProfit(SPositionData &arr[]) const
   {
      int n = ArraySize(arr);
      for(int i = 0; i < n - 1; i++)
      {
         for(int j = i + 1; j < n; j++)
         {
            if(arr[j].net_profit > arr[i].net_profit)
            {
               SPositionData tmp = arr[i];
               arr[i] = arr[j];
               arr[j] = tmp;
            }
         }
      }
   }

   ulong FindWorstDeepLoserTicket(void) const
   {
      if(m_positions == NULL)
         return 0;

      ulong  worst_ticket  = 0;
      double worst_offside = 0.0;
      double worst_loss    = 0.0;

      const int      total = m_positions.PositionsCount();
      const datetime now   = TimeCurrent();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(!CPositionManager::IsCoreRole(pos.role) || pos.net_profit >= 0.0)
            continue;

         const long age_sec =
            (pos.open_time > 0 && now > pos.open_time
             ? (long)(now - pos.open_time)
             : 0);

         if(age_sec < 120)
            continue;

         const double offside_pts = GetPositionOffsidePoints(pos);
         if(offside_pts < (double)m_deep_clear_dist_points)
            continue;

         const double loss_mag = MathAbs(pos.net_profit);

         if(worst_ticket == 0 ||
            offside_pts > worst_offside + 1e-6 ||
            (MathAbs(offside_pts - worst_offside) <= 1e-6 && loss_mag > worst_loss))
         {
            worst_ticket  = pos.ticket;
            worst_offside = offside_pts;
            worst_loss    = loss_mag;
         }
      }

      return worst_ticket;
   }

   bool IsOutermostLoserOfDirection(const SPositionData &candidate_loser) const
   {
      if(m_positions == NULL)
         return true;

      const double cand_offside = GetPositionOffsidePoints(candidate_loser);
      const double cand_loss    = MathAbs(candidate_loser.net_profit);
      const int    total        = m_positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData other;
         if(!m_positions.GetPosition(i, other))
            continue;

         if(other.ticket == candidate_loser.ticket ||
            other.type != candidate_loser.type ||
            !CPositionManager::IsCoreRole(other.role) ||
            other.net_profit >= 0.0)
            continue;

         const double other_offside = GetPositionOffsidePoints(other);
         const double other_loss    = MathAbs(other.net_profit);

         if(other_offside > cand_offside + 1e-6)
            return false;

         if(MathAbs(other_offside - cand_offside) <= 1e-6 &&
            other_loss > cand_loss + 1e-6)
            return false;
      }

      return true;
   }

   bool BuildCandidatePlanForLoser(
      const SPositionData &loser,
      const int same_basket_count,
      const ulong worst_deep_ticket,
      SPrunePlan &plan
   ) const
   {
      plan.Reset();

      if(loser.net_profit >= 0.0 || loser.volume <= 0.0)
         return false;

      const double offside_pts  = GetPositionOffsidePoints(loser);
      const double min_required = m_pruning_min_profit + m_pruning_buffer;

      // For small/medium dips (< 1400 pts), only prune the outermost tail leg so we
      // never destroy a good inner DCA leg. For heavy bad positions (>= 1400 pts),
      // allow ANY affordable heavy loser to be sniped so an unaffordable #1 whale
      // never blocks newer -$14 heavy losers from being nipped in the bud!
      if(offside_pts < (double)m_deep_clear_dist_points &&
         !IsOutermostLoserOfDirection(loser))
         return false;

      // Avoid churning brand-new entries in tiny spread noise.
      if(same_basket_count < 2 && offside_pts < m_pool_prune_min_dist_points)
         return false;

      if(offside_pts < m_pool_prune_min_dist_points * 0.40 && same_basket_count < 3)
         return false;

      SPositionData same_winners[];
      SPositionData cross_winners[];
      CollectSortedWinners(loser.type, loser.ticket, same_winners, cross_winners);

      double max_winners_pnl = 0.0;
      for(int i = 0; i < ArraySize(same_winners); i++)
         max_winners_pnl += same_winners[i].net_profit;
      for(int i = 0; i < ArraySize(cross_winners); i++)
         max_winners_pnl += cross_winners[i].net_profit;

      const long loser_age_sec =
         (loser.open_time > 0 && TimeCurrent() > loser.open_time
          ? (long)(TimeCurrent() - loser.open_time)
          : 0);

      const bool is_worst_deep_target =
         (worst_deep_ticket != 0 && loser.ticket == worst_deep_ticket);

      const double surplus       = GetAvailableProfitSurplus();
      const double zombie_budget = GetZombieCleanseBudget();

      const bool is_heavy_deep =
         (offside_pts >= (double)m_deep_clear_dist_points && loser_age_sec >= 120);

      const bool is_stale_zombie =
         (offside_pts >= MathMax(3000.0, (double)m_deep_clear_dist_points * 2.0) &&
          loser_age_sec >= 86400);

      const bool can_use_surplus =
         (m_enable_profit_pool &&
          surplus > 0.0 &&
          loser_age_sec >= 600 &&
          offside_pts >= (double)m_pool_prune_min_dist_points &&
          (max_winners_pnl > 0.0 || loser_age_sec >= 1200));

      // Realized-Profit Surplus & Cycle Zombie Cleanse budget:
      // Normal pullbacks (< m_deep_clear_dist_points) NEVER waste Surplus — they
      // either recover via Smart DCA + Recovery BE-Trail or prune for $0 pool cost
      // using open winners! 100% of Surplus is reserved to snipe real breakouts
      // (>= m_deep_clear_dist_points, e.g. 2200 pts) before they ever reach -$80+!
      double allowed_pool = 0.0;

      if(m_enable_profit_pool && is_heavy_deep)
      {
         if(is_worst_deep_target)
            allowed_pool = (is_stale_zombie ? zombie_budget : surplus);
         else if(is_stale_zombie)
            allowed_pool = zombie_budget;
         else
            allowed_pool = surplus * 0.50;
      }

      const double max_budget = max_winners_pnl + allowed_pool;

      double close_vol = 0.0;
      double close_pnl = 0.0;
      bool   partial   = false;

      // 1. Try full-ticket elimination first.
      if(max_budget + loser.net_profit >= min_required)
      {
         close_vol = loser.volume;
         close_pnl = loser.net_profit;
         partial   = false;
      }
      else
      {
         // 2. Try partial-lot shaving if loser.volume >= 2 * min_vol.
         double min_vol = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
         double step    = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);

         if(min_vol > 0.0 && step > 0.0 && loser.volume >= min_vol + step - 1e-8)
         {
            double max_shave = loser.volume - min_vol;
            double affordable_ratio =
               (max_budget - min_required) / MathAbs(loser.net_profit);

            if(affordable_ratio > 0.0)
            {
               double candidate_vol =
                  NormalizeLot(MathMin(max_shave, loser.volume * affordable_ratio));

               if(candidate_vol >= min_vol - 1e-8 &&
                  loser.volume - candidate_vol >= min_vol - 1e-8)
               {
                  close_vol = candidate_vol;
                  close_pnl = loser.net_profit * (close_vol / loser.volume);
                  partial   = true;
               }
            }
         }
      }

      if(close_vol <= 0.0)
         return false;

      const double needed_total = MathAbs(close_pnl) + min_required;
      double acc_winners = 0.0;

      for(int i = 0; i < ArraySize(same_winners) && acc_winners < needed_total; i++)
      {
         int sz = ArraySize(plan.winner_tickets);
         ArrayResize(plan.winner_tickets, sz + 1);
         plan.winner_tickets[sz] = same_winners[i].ticket;
         acc_winners += same_winners[i].net_profit;
      }

      for(int i = 0; i < ArraySize(cross_winners) && acc_winners < needed_total; i++)
      {
         int sz = ArraySize(plan.winner_tickets);
         ArrayResize(plan.winner_tickets, sz + 1);
         plan.winner_tickets[sz] = cross_winners[i].ticket;
         acc_winners += cross_winners[i].net_profit;
      }

      double cash_net  = acc_winners + close_pnl;
      double pool_need = 0.0;

      if(cash_net < min_required)
      {
         if(allowed_pool <= 0.0)
            return false;

         double deficit_to_target = min_required - cash_net;
         if(deficit_to_target > allowed_pool + 1e-8)
            return false;

         pool_need = MathMax(0.0, -cash_net);
      }

      plan.valid              = true;
      plan.loser_ticket       = loser.ticket;
      plan.loser_direction    = loser.type;
      plan.loser_total_volume = loser.volume;
      plan.loser_close_volume = close_vol;
      plan.is_partial_close   = partial;
      plan.loser_close_pnl    = close_pnl;
      plan.winners_net_pnl    = acc_winners;
      plan.pool_used          = pool_need;
      plan.estimated_cash_net = cash_net;

      return true;
   }

   bool ManageSmartPruning(const SBasketData &buy_basket,
                           const SBasketData &sell_basket)
   {
      if(!m_enable_pruning)
         return false;

      SPrunePlan best_plan;
      best_plan.Reset();

      const ulong worst_deep_ticket = FindWorstDeepLoserTicket();
      const int   total             = m_positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!m_positions.GetPosition(i, pos))
            continue;

         if(!CPositionManager::IsCoreRole(pos.role) || pos.net_profit >= 0.0)
            continue;

         int same_count =
            (pos.type == POSITION_TYPE_BUY ? buy_basket.count : sell_basket.count);

         SPrunePlan candidate;
         if(!BuildCandidatePlanForLoser(pos, same_count, worst_deep_ticket, candidate))
            continue;

         const bool cand_is_worst =
            (worst_deep_ticket != 0 && candidate.loser_ticket == worst_deep_ticket);
         const bool best_is_worst =
            (worst_deep_ticket != 0 && best_plan.valid && best_plan.loser_ticket == worst_deep_ticket);

         bool is_better = false;
         if(!best_plan.valid)
         {
            is_better = true;
         }
         else if(cand_is_worst != best_is_worst)
         {
            is_better = cand_is_worst;
         }
         else
         {
            is_better =
               (MathAbs(candidate.loser_close_pnl) > MathAbs(best_plan.loser_close_pnl) + 1e-6) ||
               (MathAbs(MathAbs(candidate.loser_close_pnl) - MathAbs(best_plan.loser_close_pnl)) <= 1e-6 &&
                candidate.estimated_cash_net > best_plan.estimated_cash_net);
         }

         if(is_better)
            best_plan.CopyFrom(candidate);
      }

      if(!best_plan.valid)
         return false;

      const bool is_deep_target =
         (worst_deep_ticket != 0 && best_plan.loser_ticket == worst_deep_ticket);

      bool winners_ok = true;
      for(int i = 0; i < ArraySize(best_plan.winner_tickets); i++)
      {
         if(!m_trade.PositionClose(best_plan.winner_tickets[i]))
         {
            winners_ok = false;
            PrintFormat(
               "[BasketManager] Prune winner close failed | Ticket=%I64u | Retcode=%u",
               best_plan.winner_tickets[i],
               m_trade.ResultRetcode()
            );
         }
      }

      bool loser_ok = false;
      if(winners_ok)
      {
         if(best_plan.is_partial_close)
         {
            loser_ok = m_trade.PositionClosePartial(
               best_plan.loser_ticket,
               best_plan.loser_close_volume
            );
         }
         else
         {
            loser_ok = m_trade.PositionClose(best_plan.loser_ticket);
         }
      }

      m_positions.InvalidateCommissionCache();
      m_positions.Refresh();

      if(loser_ok)
      {
         if(best_plan.estimated_cash_net > 0.0)
         {
            CreditProfitPool(best_plan.estimated_cash_net);
         }
         else if(best_plan.pool_used > 0.0)
         {
            // Surplus is consumed automatically: the realized loss lowers
            // AccountBalance while m_protected_balance stays untouched.
            m_total_pool_spent += best_plan.pool_used;

            double cur_bal = AccountInfoDouble(ACCOUNT_BALANCE);
            if(m_protected_balance > cur_bal)
               m_protected_balance = cur_bal;
         }

         m_buy_peak_profit   = 0.0;
         m_sell_peak_profit  = 0.0;
         m_buy_harvest_peak  = 0.0;
         m_sell_harvest_peak = 0.0;

         PrintFormat(
            "[BasketManager] %s (%s) | Loser=#%I64u (%.2f/%.2f lot, %.2f) | Winners=%d (+%.2f) | PoolUsed=%.2f | Surplus=%.2f | Floor=%.2f",
            is_deep_target ? "DEEP BAD-POS CLEAR" : "SMART PRUNE",
            best_plan.is_partial_close ? "PARTIAL" : "FULL",
            best_plan.loser_ticket,
            best_plan.loser_close_volume,
            best_plan.loser_total_volume,
            best_plan.loser_close_pnl,
            ArraySize(best_plan.winner_tickets),
            best_plan.winners_net_pnl,
            best_plan.pool_used,
            GetAvailableProfitSurplus(),
            m_protected_balance
         );
      }

      return loser_ok;
   }

public:
   CBasketManager(void)
   {
      m_positions   = NULL;
      m_symbol      = "";
      m_magic       = 0;
      m_base_lot    = 0.01;
      m_initialized = false;

      m_basket_tp_money         = 2.20;
      m_basket_sl_money         = 20.0;
      m_scale_tp_by_lots        = true;
      m_lot_tp_scale            = 0.50;
      m_trailing_start_money    = 1.60;
      m_trailing_giveback_money = 0.55;

      m_enable_winner_harvest  = true;
      m_harvest_start_money    = 1.80;
      m_harvest_giveback_money = 0.50;

      m_pruning_min_profit          = 0.05;
      m_pruning_buffer              = 0.05;
      m_min_winner_profit           = 0.25;
      m_enable_cross_basket_pruning = true;
      m_enable_profit_pool          = true;
      m_profit_pool_ratio           = 0.52;
      m_profit_pool_reserve         = 15.00;
      m_pool_prune_min_dist_points  = 500;
      m_deep_clear_dist_points      = 1400;

      m_initial_balance     = 0.0;
      m_protected_balance   = 0.0;
      m_total_pool_credited = 0.0;
      m_total_pool_spent    = 0.0;

      m_breakeven_hours = 0;
      m_max_hold_hours  = 0;

      m_enable_basket_tp   = true;
      m_enable_basket_sl   = false;
      m_enable_trailing    = true;
      m_enable_pruning     = true;
      m_enable_recovery_be = true;
      m_recovery_be_profit = 0.25;

      m_buy_peak_profit   = 0.0;
      m_sell_peak_profit  = 0.0;
      m_buy_harvest_peak  = 0.0;
      m_sell_harvest_peak = 0.0;
      m_buy_last_count    = 0;
      m_sell_last_count   = 0;
   }

   bool Init(CPositionManager &positions,
             const string symbol,
             const ulong magic,
             const double basket_tp_money = 2.20,
             const double trailing_start_money = 1.60,
             const double trailing_giveback_money = 0.55,
             const double pruning_min_profit = 0.05,
             const double pruning_buffer = 0.05,
             const bool enable_basket_tp = true,
             const bool enable_trailing = true,
             const bool enable_pruning = true,
             const ulong deviation_points = 20,
             const bool enable_basket_sl = false,
             const double basket_sl_money = 20.0,
             const int breakeven_hours = 0,
             const int max_hold_hours = 0,
             const double base_lot = 0.01,
             const bool scale_tp_by_lots = true,
             const double lot_tp_scale = 0.50,
             const bool enable_winner_harvest = true,
             const double harvest_start_money = 1.80,
             const double harvest_giveback_money = 0.50,
             const bool enable_cross_basket_pruning = true,
             const bool enable_profit_pool = true,
             const double profit_pool_ratio = 0.28,
             const double profit_pool_reserve = 15.00,
             const int pool_prune_min_dist_points = 500,
             const double deep_pool_ratio = 0.24,
             const int deep_clear_dist_points = 1400,
             const bool enable_recovery_be = true,
             const double recovery_be_profit = 0.25)
   {
      if(symbol == "" ||
         base_lot <= 0.0 ||
         basket_tp_money <= 0.0 ||
         trailing_start_money <= 0.0 ||
         trailing_giveback_money <= 0.0 ||
         pruning_min_profit < 0.0 ||
         pruning_buffer < 0.0 ||
         (enable_basket_sl && basket_sl_money <= 0.0) ||
         breakeven_hours < 0 ||
         max_hold_hours < 0 ||
         lot_tp_scale < 0.0 ||
         harvest_start_money <= 0.0 ||
         harvest_giveback_money <= 0.0 ||
         profit_pool_ratio < 0.0 ||
         deep_pool_ratio < 0.0 ||
         profit_pool_ratio + deep_pool_ratio > 0.95 ||
         profit_pool_reserve < 0.0 ||
         pool_prune_min_dist_points < 0 ||
         deep_clear_dist_points < pool_prune_min_dist_points ||
         recovery_be_profit < 0.0)
      {
         Print("[BasketManager] Invalid initialization parameters.");
         return false;
      }

      m_positions = GetPointer(positions);
      m_symbol    = symbol;
      m_magic     = magic;
      m_base_lot  = base_lot;

      m_basket_tp_money         = basket_tp_money;
      m_basket_sl_money         = basket_sl_money;
      m_scale_tp_by_lots        = scale_tp_by_lots;
      m_lot_tp_scale            = lot_tp_scale;
      m_trailing_start_money    = trailing_start_money;
      m_trailing_giveback_money = trailing_giveback_money;

      m_enable_winner_harvest  = enable_winner_harvest;
      m_harvest_start_money    = harvest_start_money;
      m_harvest_giveback_money = harvest_giveback_money;

      m_pruning_min_profit          = pruning_min_profit;
      m_pruning_buffer              = pruning_buffer;
      m_min_winner_profit           = MathMax(0.20, pruning_min_profit + pruning_buffer);
      m_enable_cross_basket_pruning = enable_cross_basket_pruning;
      m_enable_profit_pool          = enable_profit_pool;
      // Spend share = Fast + Sniper ratios (e.g. 0.28 + 0.24 = 52% of every win
      // stays live to clear losers; the other 48% is locked into the floor).
      m_profit_pool_ratio           = MathMin(0.90, profit_pool_ratio + deep_pool_ratio);
      m_profit_pool_reserve         = profit_pool_reserve;
      m_pool_prune_min_dist_points  = pool_prune_min_dist_points;
      m_deep_clear_dist_points      = deep_clear_dist_points;

      m_initial_balance     = AccountInfoDouble(ACCOUNT_BALANCE);
      m_protected_balance   = m_initial_balance;
      m_total_pool_credited = 0.0;
      m_total_pool_spent    = 0.0;

      m_breakeven_hours = breakeven_hours;
      m_max_hold_hours  = max_hold_hours;

      m_enable_basket_tp   = enable_basket_tp;
      m_enable_basket_sl   = enable_basket_sl;
      m_enable_trailing    = enable_trailing;
      m_enable_pruning     = enable_pruning;
      m_enable_recovery_be = enable_recovery_be;
      m_recovery_be_profit = recovery_be_profit;

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetDeviationInPoints(deviation_points);
      m_trade.SetTypeFillingBySymbol(m_symbol);

      m_buy_peak_profit   = 0.0;
      m_sell_peak_profit  = 0.0;
      m_buy_harvest_peak  = 0.0;
      m_sell_harvest_peak = 0.0;
      m_buy_last_count    = 0;
      m_sell_last_count   = 0;
      m_initialized       = true;

      PrintFormat(
         "[BasketManager] Initialized | ProfitSurplusShare=%.0f%% | PrunePts>=%d | HeavyLoserPts>=%d | LockedToFloor=%.0f%% | Floor=%.2f",
         m_profit_pool_ratio * 100.0,
         m_pool_prune_min_dist_points,
         m_deep_clear_dist_points,
         (1.0 - m_profit_pool_ratio) * 100.0,
         m_protected_balance
      );

      return true;
   }

   double ProfitPoolBalance(void) const
   {
      return GetAvailableProfitSurplus();
   }

   bool GetBuyBasket(SBasketData &basket)
   {
      if(!m_initialized)
         return false;

      return BuildBasket(POSITION_TYPE_BUY, basket);
   }

   bool GetSellBasket(SBasketData &basket)
   {
      if(!m_initialized)
         return false;

      return BuildBasket(POSITION_TYPE_SELL, basket);
   }

   bool ManageCycleProfitFlush(void)
   {
      if(!m_enable_pruning || m_positions == NULL || m_positions.PositionsCount() == 0)
         return false;

      double total_loss = 0.0;
      double deep_loss  = 0.0;
      GetFloatingLossBreakdown(total_loss, deep_loss);

      // Only trigger full-cycle flush when at least one heavy losing position exists
      // AND total account Equity is already solidly above m_initial_balance (Cycle Root)
      // so closing EVERY open position banks a guaranteed net profit and starts a fresh cycle!
      if(deep_loss <= 0.0)
         return false;

      const double target_net_gain = MathMax(5.0, m_basket_tp_money * 2.5);
      const double cur_equity      = AccountInfoDouble(ACCOUNT_EQUITY);

      if(cur_equity < m_initial_balance + target_net_gain)
         return false;

      bool ok_buy  = CloseBasket(POSITION_TYPE_BUY);
      bool ok_sell = CloseBasket(POSITION_TYPE_SELL);

      if(ok_buy || ok_sell)
      {
         double new_bal = AccountInfoDouble(ACCOUNT_BALANCE);
         PrintFormat(
            "[BasketManager] FULL CYCLE PROFIT FLUSH | OldRoot=%.2f -> NewBalance=%.2f (+%.2f net) | ClearedDeepLoss=-%.2f",
            m_initial_balance,
            new_bal,
            new_bal - m_initial_balance,
            deep_loss
         );
         SyncCycleRootOnFlat();
         return true;
      }

      return false;
   }

   void Update(void)
   {
      if(!m_initialized || m_positions == NULL)
         return;

      SBasketData buy_basket;
      SBasketData sell_basket;

      BuildBasket(POSITION_TYPE_BUY, buy_basket);
      BuildBasket(POSITION_TYPE_SELL, sell_basket);

      SyncDirectionTracking(buy_basket);
      SyncDirectionTracking(sell_basket);

      if(buy_basket.count == 0 && sell_basket.count == 0)
      {
         SyncCycleRootOnFlat();
         return;
      }

      // 0. Full-Cycle Profit Flush: if carrying heavy loser(s) yet Equity > CycleRoot + Target,
      // close all positions in net profit, wipe the slate clean, and lock the new Root Balance!
      if(ManageCycleProfitFlush())
         return;

      if(SyncBasketOrders(buy_basket))
         BuildBasket(POSITION_TYPE_BUY, buy_basket);

      if(SyncBasketOrders(sell_basket))
         BuildBasket(POSITION_TYPE_SELL, sell_basket);

      // 1. Optional safety exits (disabled by default in No-SL mode).
      bool buy_closed  = ManageBasketSL(buy_basket);
      bool sell_closed = ManageBasketSL(sell_basket);

      if(!buy_closed && ManageBasketTimeExit(buy_basket))
         buy_closed = true;

      if(!sell_closed && ManageBasketTimeExit(sell_basket))
         sell_closed = true;

      // 2. Full Basket Profit Exit (Lot-Scaled TP + Progressive Profit-Lock Trailing).
      if(!buy_closed && ManageBasketProfitExit(buy_basket))
         buy_closed = true;

      if(!sell_closed && ManageBasketProfitExit(sell_basket))
         sell_closed = true;

      if(buy_closed)
         BuildBasket(POSITION_TYPE_BUY, buy_basket);

      if(sell_closed)
         BuildBasket(POSITION_TYPE_SELL, sell_basket);

      if(buy_basket.count == 0 && sell_basket.count == 0)
      {
         SyncCycleRootOnFlat();
         return;
      }

      // 3. Smart Pruning & Cycle-Profit Bad-Position Clearing.
      if(ManageSmartPruning(buy_basket, sell_basket))
      {
         BuildBasket(POSITION_TYPE_BUY, buy_basket);
         BuildBasket(POSITION_TYPE_SELL, sell_basket);
         SyncDirectionTracking(buy_basket);
         SyncDirectionTracking(sell_basket);
         if(buy_basket.count == 0 && sell_basket.count == 0)
            SyncCycleRootOnFlat();
         return;
      }

      // 4. Sub-Basket Winner Harvesting: trail & bank lower DCA/signal winners
      // into Cycle Profit Surplus when an outlier leg holds basket negative.
      if(!buy_closed && ManageWinnerHarvest(buy_basket))
      {
         BuildBasket(POSITION_TYPE_BUY, buy_basket);
         SyncDirectionTracking(buy_basket);
      }

      if(!sell_closed && ManageWinnerHarvest(sell_basket))
      {
         BuildBasket(POSITION_TYPE_SELL, sell_basket);
         SyncDirectionTracking(sell_basket);
      }
   }

   void Release(void)
   {
      PrintFormat(
         "[BasketManager] Released | RootBalance=%.2f | Pool Credited=+%.2f | Pool Spent=%.2f | Surplus=%.2f | Floor=%.2f",
         m_initial_balance,
         m_total_pool_credited,
         m_total_pool_spent,
         GetAvailableProfitSurplus(),
         m_protected_balance
      );

      m_positions   = NULL;
      m_initialized = false;

      m_buy_peak_profit   = 0.0;
      m_sell_peak_profit  = 0.0;
      m_buy_harvest_peak  = 0.0;
      m_sell_harvest_peak = 0.0;
      m_buy_last_count    = 0;
      m_sell_last_count   = 0;
   }
};

#endif
