#ifndef HYBRID_EA_RECOVERY_MANAGER_MQH
#define HYBRID_EA_RECOVERY_MANAGER_MQH

#include <Trade/Trade.mqh>
#include "../Core/EAEnums.mqh"
#include "../Market/MarketAnalyzer.mqh"
#include "../Position/PositionManager.mqh"
#include "../Position/PositionLimits.mqh"
#include "../Risk/RiskManager.mqh"

//==================================================
// BASKET RECOVERY SNAPSHOT
//==================================================

struct SBasketRecoveryState
{
   int    core_count;
   int    dca_count;
   double core_lots;
   double core_net;
   double extreme_anchor;

   int    hedge_count;
   double hedge_lots;
   double hedge_net;

   void Reset(void)
   {
      core_count     = 0;
      dca_count      = 0;
      core_lots      = 0.0;
      core_net       = 0.0;
      extreme_anchor = 0.0;

      hedge_count    = 0;
      hedge_lots     = 0.0;
      hedge_net      = 0.0;
   }
};

//==================================================
// RECOVERY MANAGER (DCA & HEDGE)
//==================================================

class CRecoveryManager
{
private:
   CTrade m_trade;

   string          m_symbol;
   ulong           m_magic;
   ENUM_TIMEFRAMES m_timeframe;
   double          m_base_lot;
   bool            m_initialized;

   // DCA parameters
   bool   m_enable_dca;
   int    m_max_dca_positions;
   int    m_dca_step_points;
   double m_dca_lot_multiplier;
   double m_max_dca_lot;

   // Hedge parameters
   bool   m_enable_hedge;
   double m_hedge_trigger_loss;
   double m_hedge_release_loss;
   double m_hedge_ratio;
   int    m_max_hedge_positions;
   bool   m_hedging_mode_warned;

   datetime m_last_buy_dca_bar;
   datetime m_last_sell_dca_bar;
   datetime m_last_buy_hedge_bar;
   datetime m_last_sell_hedge_bar;

   double   m_buy_dca_watermark;
   double   m_sell_dca_watermark;
   datetime m_last_buy_relax_m15;
   datetime m_last_sell_relax_m15;

   //==================================================
   // HELPERS
   //==================================================

   int CountAllHedges(const CPositionManager &positions) const
   {
      return positions.CountByRole(POSITION_ROLE_HEDGE);
   }

   double NormalizeVolume(const double requested) const
   {
      double min_volume = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double max_volume = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      double step       = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);

      if(min_volume <= 0.0 || max_volume <= 0.0 || step <= 0.0)
         return 0.0;

      if(requested < min_volume)
         return 0.0;

      double volume = MathMin(requested, max_volume);
      volume = MathFloor(volume / step + 1e-8) * step;

      int digits = 8;
      for(int d = 0; d <= 8; d++)
      {
         if(MathAbs(step - NormalizeDouble(step, d)) < 1e-8)
         {
            digits = d;
            break;
         }
      }

      volume = NormalizeDouble(volume, digits);

      if(volume < min_volume || volume > max_volume)
         return 0.0;

      return volume;
   }

   bool HasMargin(const ENUM_ORDER_TYPE order_type,
                  const double volume,
                  const double price) const
   {
      double margin = 0.0;

      if(!OrderCalcMargin(order_type, m_symbol, volume, price, margin))
         return false;

      return (margin <= AccountInfoDouble(ACCOUNT_MARGIN_FREE));
   }

   void GetBasketRecoveryState(
      const CPositionManager &positions,
      const ENUM_POSITION_TYPE core_direction,
      SBasketRecoveryState &state
   ) const
   {
      state.Reset();

      const ENUM_POSITION_TYPE hedge_dir =
         (core_direction == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      const string hedge_tag = CPositionManager::GetBasketTag(core_direction);

      const int total = positions.PositionsCount();

      for(int i = 0; i < total; i++)
      {
         SPositionData pos;
         if(!positions.GetPosition(i, pos))
            continue;

         if(pos.type == core_direction && CPositionManager::IsCoreRole(pos.role))
         {
            state.core_count++;
            state.core_lots += pos.volume;
            state.core_net  += pos.net_profit;

            if(pos.role == POSITION_ROLE_DCA)
               state.dca_count++;

            // Extreme price anchor prevents DCA stacking if an intermediate leg
            // was pruned or closed: lowest open price for BUY, highest for SELL.
            if(state.extreme_anchor == 0.0)
            {
               state.extreme_anchor = pos.open_price;
            }
            else if(core_direction == POSITION_TYPE_BUY)
            {
               state.extreme_anchor = MathMin(state.extreme_anchor, pos.open_price);
            }
            else
            {
               state.extreme_anchor = MathMax(state.extreme_anchor, pos.open_price);
            }

            continue;
         }

         if(pos.type == hedge_dir &&
            CPositionManager::IsHedgeRole(pos.role) &&
            StringFind(pos.comment, hedge_tag) >= 0)
         {
            state.hedge_count++;
            state.hedge_lots += pos.volume;
            state.hedge_net  += pos.net_profit;
         }
      }
   }

   //==================================================
   // ORDER EXECUTION
   //==================================================

   bool OpenOrder(CPositionManager &positions,
                  CPositionLimits &limits,
                  CRiskManager &risk,
                  const ENUM_POSITION_ROLE role,
                  const ENUM_TRADE_DIRECTION direction,
                  const double requested_lot,
                  const string comment)
   {
      string risk_reason = "";

      if(!risk.CanOpenNewPosition(risk_reason))
      {
         PrintFormat(
            "[RecoveryManager] Risk blocked %s order: %s",
            EnumToString(role),
            risk_reason
         );
         return false;
      }

      string limit_reason = "";

      if(!limits.CanOpen(positions, role, direction, limit_reason))
      {
         PrintFormat(
            "[RecoveryManager] PositionLimits blocked %s order: %s",
            EnumToString(role),
            limit_reason
         );
         return false;
      }

      MqlTick tick;
      if(!SymbolInfoTick(m_symbol, tick))
         return false;

      double volume = NormalizeVolume(requested_lot);
      if(volume <= 0.0)
      {
         PrintFormat(
            "[RecoveryManager] Invalid volume %.4f for %s",
            requested_lot,
            EnumToString(role)
         );
         return false;
      }

      ENUM_ORDER_TYPE order_type =
         (direction == DIRECTION_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);

      double price =
         (direction == DIRECTION_BUY ? tick.ask : tick.bid);

      if(price <= 0.0 || !HasMargin(order_type, volume, price))
      {
         Print("[RecoveryManager] Insufficient free margin or invalid market price.");
         return false;
      }

      bool sent = false;

      if(direction == DIRECTION_BUY)
         sent = m_trade.Buy(volume, m_symbol, 0.0, 0.0, 0.0, comment);
      else if(direction == DIRECTION_SELL)
         sent = m_trade.Sell(volume, m_symbol, 0.0, 0.0, 0.0, comment);

      uint retcode = m_trade.ResultRetcode();

      bool accepted =
         sent &&
         (retcode == TRADE_RETCODE_DONE ||
          retcode == TRADE_RETCODE_PLACED ||
          retcode == TRADE_RETCODE_DONE_PARTIAL);

      if(!accepted)
      {
         PrintFormat(
            "[RecoveryManager] Order failed | Role=%s | Retcode=%u (%s)",
            EnumToString(role),
            retcode,
            m_trade.ResultRetcodeDescription()
         );
         return false;
      }

      PrintFormat(
         "[RecoveryManager] Order opened | Role=%s | Dir=%s | Lot=%.2f | Price=%.*f | Comment=%s",
         EnumToString(role),
         EnumToString(direction),
         volume,
         (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS),
         m_trade.ResultPrice(),
         comment
      );

      positions.InvalidateCommissionCache();
      positions.Refresh();
      return true;
   }

   bool CloseBasketHedges(CPositionManager &positions,
                          const ENUM_POSITION_TYPE core_direction)
   {
      ENUM_POSITION_TYPE hedge_direction =
         (core_direction == POSITION_TYPE_BUY
          ? POSITION_TYPE_SELL
          : POSITION_TYPE_BUY);

      string expected_tag = CPositionManager::GetBasketTag(core_direction);

      ulong tickets[];
      ArrayResize(tickets, 0);

      for(int i = 0; i < positions.PositionsCount(); i++)
      {
         SPositionData pos;
         if(!positions.GetPosition(i, pos))
            continue;

         if(!CPositionManager::IsHedgeRole(pos.role) ||
            pos.type != hedge_direction)
            continue;

         if(StringFind(pos.comment, expected_tag) < 0)
            continue;

         int sz = ArraySize(tickets);
         ArrayResize(tickets, sz + 1);
         tickets[sz] = pos.ticket;
      }

      if(ArraySize(tickets) == 0)
         return false;

      bool all_closed = true;

      for(int i = 0; i < ArraySize(tickets); i++)
      {
         if(!m_trade.PositionClose(tickets[i]))
         {
            all_closed = false;
            PrintFormat(
               "[RecoveryManager] Hedge close failed | Ticket=%I64u | Retcode=%u (%s)",
               tickets[i],
               m_trade.ResultRetcode(),
               m_trade.ResultRetcodeDescription()
            );
         }
         else
         {
            PrintFormat(
               "[RecoveryManager] Hedge released | Ticket=%I64u | Basket=%s",
               tickets[i],
               expected_tag
            );
         }
      }

      positions.InvalidateCommissionCache();
      positions.Refresh();
      return all_closed;
   }

   //==================================================
   // HEDGE CLEANUP, ZERO-DELTA GUARD & ENTRY
   //==================================================

   void ReleaseOrCleanHedges(CPositionManager &positions,
                             const ENUM_POSITION_TYPE basket_direction)
   {
      SBasketRecoveryState state;
      GetBasketRecoveryState(positions, basket_direction, state);

      if(state.hedge_count <= 0)
         return;

      // 1. Clean up orphaned hedges only when core basket is flat and hedge is non-losing,
      // or let BasketManager SmartPruning unwind it in profit.
      if(state.core_count == 0)
      {
         if(state.hedge_net >= 0.0)
            CloseBasketHedges(positions, basket_direction);
         return;
      }

      // 2. Release active hedge ONLY when combined (core + hedge) net P/L is >= -m_hedge_release_loss
      // AND hedge_net >= 0.0 (or combined_net >= 0.0) so we NEVER realize a loss churn!
      const double combined_net = state.core_net + state.hedge_net;

      if(combined_net >= MathMax(0.0, -m_hedge_release_loss))
      {
         PrintFormat(
            "[RecoveryManager] Combined basket recovered in profit | Basket=%s | Combined=+%.2f",
            EnumToString(basket_direction),
            combined_net
         );
         CloseBasketHedges(positions, basket_direction);
      }
   }

   void OpenHedgeIfNeeded(CPositionManager &positions,
                          CPositionLimits &limits,
                          CRiskManager &risk,
                          const ENUM_POSITION_TYPE basket_direction)
   {
      if(!m_enable_hedge)
         return;

      SBasketRecoveryState state;
      GetBasketRecoveryState(positions, basket_direction, state);

      if(state.core_count < 3 || state.hedge_count > 0)
         return;

      if(m_enable_dca && m_max_dca_positions > 0 && state.dca_count < m_max_dca_positions)
         return;

      if(state.core_net > -m_hedge_trigger_loss)
         return;

      ENUM_ACCOUNT_MARGIN_MODE margin_mode =
         (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);

      if(margin_mode != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      {
         if(!m_hedging_mode_warned)
         {
            Print("[RecoveryManager] Hedge skipped: Account margin mode is not RETAIL_HEDGING.");
            m_hedging_mode_warned = true;
         }
         return;
      }

      datetime current_bar = iTime(m_symbol, m_timeframe, 0);
      if(current_bar <= 0)
         return;

      if(basket_direction == POSITION_TYPE_BUY &&
         current_bar == m_last_buy_hedge_bar)
         return;

      if(basket_direction == POSITION_TYPE_SELL &&
         current_bar == m_last_sell_hedge_bar)
         return;

      if(m_max_hedge_positions > 0 &&
         CountAllHedges(positions) >= m_max_hedge_positions)
         return;

      double min_vol   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double hedge_lot = NormalizeVolume(state.core_lots * m_hedge_ratio);

      // Require core_lots >= 3 * min_vol and hedge_lot <= 60% of core_lots.
      if(hedge_lot <= 0.0 ||
         state.core_lots < min_vol * 3.0 - 1e-8 ||
         hedge_lot >= state.core_lots * 0.65)
         return;

      ENUM_TRADE_DIRECTION hedge_trade_dir =
         (basket_direction == POSITION_TYPE_BUY ? DIRECTION_SELL : DIRECTION_BUY);

      string comment = CPositionManager::BuildRoleComment(
         POSITION_ROLE_HEDGE,
         CPositionManager::GetBasketTag(basket_direction)
      );

      if(OpenOrder(positions, limits, risk,
                   POSITION_ROLE_HEDGE, hedge_trade_dir,
                   hedge_lot, comment))
      {
         if(basket_direction == POSITION_TYPE_BUY)
            m_last_buy_hedge_bar = current_bar;
         else
            m_last_sell_hedge_bar = current_bar;
      }
   }

   //==================================================
   // SMART PRICE-ACTION CONFIRMED DCA
   //==================================================

   bool HasReversalCandleConfirmation(const ENUM_POSITION_TYPE basket_direction) const
   {
      MqlRates rates[1];
      if(CopyRates(m_symbol, m_timeframe, 1, 1, rates) != 1)
         return false;

      if(basket_direction == POSITION_TYPE_BUY)
         return (rates[0].close > rates[0].open);

      return (rates[0].close < rates[0].open);
   }

   void ManageDCA(CPositionManager &positions,
                  CPositionLimits &limits,
                  CRiskManager &risk,
                  const ENUM_POSITION_TYPE basket_direction,
                  const SMarketSnapshot &market,
                  const bool market_valid)
   {
      SBasketRecoveryState state;
      GetBasketRecoveryState(positions, basket_direction, state);

      if(state.core_count <= 0 || state.core_lots <= 0.0)
      {
         if(basket_direction == POSITION_TYPE_BUY)
            m_buy_dca_watermark = 0.0;
         else
            m_sell_dca_watermark = 0.0;
         return;
      }

      if(!m_enable_dca || state.hedge_count > 0 || state.core_net >= 0.0)
         return;

      // Do not pile unlimited counter-trend DCA legs into a confirmed opposite
      // M15 MA stack; let opposite with-trend profits + Profit Pool prune this leg!
      if(market_valid &&
         market.sma16 > 0.0 && market.ema50 > 0.0 && market.ema200 > 0.0)
      {
         bool macro_bull =
            (market.close_price > market.ema50 &&
             market.sma16 > market.ema50 &&
             market.ema50 > market.ema200);

         bool macro_bear =
            (market.close_price < market.ema50 &&
             market.sma16 < market.ema50 &&
             market.ema50 < market.ema200);

         if(basket_direction == POSITION_TYPE_SELL && macro_bull)
            return;

         if(basket_direction == POSITION_TYPE_BUY && macro_bear)
            return;
      }

      if(m_max_dca_positions > 0 && state.dca_count >= m_max_dca_positions)
         return;

      datetime current_bar = iTime(m_symbol, m_timeframe, 0);
      if(current_bar <= 0)
         return;

      if(basket_direction == POSITION_TYPE_BUY &&
         current_bar == m_last_buy_dca_bar)
         return;

      if(basket_direction == POSITION_TYPE_SELL &&
         current_bar == m_last_sell_dca_bar)
         return;

      // Require last closed candle to confirm reversal direction (never catch falling knife!).
      if(!HasReversalCandleConfirmation(basket_direction))
         return;

      MqlTick tick;
      if(!SymbolInfoTick(m_symbol, tick))
         return;

      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      if(point <= 0.0)
         return;

      // Relax watermark once per new M15 bar if only 1 stranded leg remains,
      // preventing 1-minute churn after WinnerHarvest / SmartPruning!
      datetime m15_bar = iTime(m_symbol, PERIOD_M15, 0);

      double ref_anchor = state.extreme_anchor;
      if(basket_direction == POSITION_TYPE_BUY)
      {
         if(state.core_count == 1 && m15_bar > 0 && m15_bar != m_last_buy_relax_m15)
         {
            m_buy_dca_watermark  = state.extreme_anchor;
            m_last_buy_relax_m15 = m15_bar;
         }
         if(m_buy_dca_watermark > 0.0)
            ref_anchor = MathMin(state.extreme_anchor, m_buy_dca_watermark);
      }
      else
      {
         if(state.core_count == 1 && m15_bar > 0 && m15_bar != m_last_sell_relax_m15)
         {
            m_sell_dca_watermark  = state.extreme_anchor;
            m_last_sell_relax_m15 = m15_bar;
         }
         if(m_sell_dca_watermark > 0.0)
            ref_anchor = MathMax(state.extreme_anchor, m_sell_dca_watermark);
      }

      // Progressive + ATR-adaptive DCA step: tight on leg #1 for fast recovery,
      // wider on deeper layers or high-ATR spikes so margin never bunches up!
      double dynamic_step_pts =
         (double)m_dca_step_points * (1.0 + 0.30 * MathMax(0, state.core_count - 1));

      if(market_valid && market.atr > 0.0)
      {
         double atr_pts = market.atr / point;
         dynamic_step_pts = MathMax(dynamic_step_pts, atr_pts * 0.32);
      }

      double distance = dynamic_step_pts * point;
      bool trigger = false;
      ENUM_TRADE_DIRECTION direction = DIRECTION_NONE;

      if(basket_direction == POSITION_TYPE_BUY)
      {
         trigger = (tick.ask <= ref_anchor - distance);
         direction = DIRECTION_BUY;
      }
      else
      {
         trigger = (tick.bid >= ref_anchor + distance);
         direction = DIRECTION_SELL;
      }

      if(!trigger)
         return;

      double requested_lot =
         MathMin(m_max_dca_lot,
                 m_base_lot * MathPow(m_dca_lot_multiplier, state.dca_count));

      if(requested_lot <= 0.0)
         return;

      string dir_tag =
         (basket_direction == POSITION_TYPE_BUY ? "BUY" : "SELL");
      string comment =
         CPositionManager::BuildRoleComment(POSITION_ROLE_DCA, dir_tag);

      if(OpenOrder(positions, limits, risk,
                   POSITION_ROLE_DCA, direction,
                   requested_lot, comment))
      {
         if(basket_direction == POSITION_TYPE_BUY)
         {
            m_last_buy_dca_bar  = current_bar;
            m_buy_dca_watermark = tick.ask;
         }
         else
         {
            m_last_sell_dca_bar  = current_bar;
            m_sell_dca_watermark = tick.bid;
         }
      }
   }

public:
   CRecoveryManager(void)
   {
      m_symbol = "";
      m_magic = 0;
      m_timeframe = PERIOD_M1;
      m_base_lot = 0.01;
      m_initialized = false;

      m_enable_dca = true;
      m_max_dca_positions = 0;
      m_dca_step_points = 400;
      m_dca_lot_multiplier = 1.0;
      m_max_dca_lot = 0.10;

      m_enable_hedge = false;
      m_hedge_trigger_loss = 25.0;
      m_hedge_release_loss = 0.0;
      m_hedge_ratio = 0.50;
      m_max_hedge_positions = 0;
      m_hedging_mode_warned = false;

      m_last_buy_dca_bar    = 0;
      m_last_sell_dca_bar   = 0;
      m_last_buy_hedge_bar  = 0;
      m_last_sell_hedge_bar = 0;

      m_buy_dca_watermark   = 0.0;
      m_sell_dca_watermark  = 0.0;
      m_last_buy_relax_m15  = 0;
      m_last_sell_relax_m15 = 0;
   }

   bool Init(const string symbol,
             const ulong magic,
             const ENUM_TIMEFRAMES timeframe,
             const double base_lot,
             const bool enable_dca,
             const int max_dca_positions,
             const int dca_step_points,
             const double dca_lot_multiplier,
             const double max_dca_lot,
             const bool enable_hedge,
             const double hedge_trigger_loss,
             const double hedge_release_loss,
             const double hedge_ratio,
             const int max_hedge_positions,
             const int deviation_points)
   {
      if(symbol == "" ||
         base_lot <= 0.0 ||
         max_dca_positions < 0 ||
         dca_step_points <= 0 ||
         dca_lot_multiplier <= 0.0 ||
         max_dca_lot <= 0.0 ||
         hedge_trigger_loss <= 0.0 ||
         hedge_release_loss < 0.0 ||
         hedge_release_loss >= hedge_trigger_loss ||
         hedge_ratio <= 0.0 ||
         hedge_ratio > 1.0 ||
         max_hedge_positions < 0)
      {
         Print("[RecoveryManager] Invalid initialization parameters.");
         return false;
      }

      m_symbol = symbol;
      m_magic = magic;
      m_timeframe = timeframe;
      m_base_lot = base_lot;

      m_enable_dca = enable_dca;
      m_max_dca_positions = max_dca_positions;
      m_dca_step_points = dca_step_points;
      m_dca_lot_multiplier = dca_lot_multiplier;
      m_max_dca_lot = MathMax(base_lot, max_dca_lot);

      m_enable_hedge = enable_hedge;
      m_hedge_trigger_loss = hedge_trigger_loss;
      m_hedge_release_loss = hedge_release_loss;
      m_hedge_ratio = hedge_ratio;
      m_max_hedge_positions = max_hedge_positions;
      m_hedging_mode_warned = false;

      m_last_buy_dca_bar    = 0;
      m_last_sell_dca_bar   = 0;
      m_last_buy_hedge_bar  = 0;
      m_last_sell_hedge_bar = 0;

      m_buy_dca_watermark   = 0.0;
      m_sell_dca_watermark  = 0.0;
      m_last_buy_relax_m15  = 0;
      m_last_sell_relax_m15 = 0;

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetDeviationInPoints(deviation_points);
      m_trade.SetTypeFillingBySymbol(m_symbol);

      m_initialized = true;

      PrintFormat(
         "[RecoveryManager] Initialized | Symbol=%s | BaseLot=%.2f | DCA=%s (Max=%d, Step=%d, Mult=%.2f, MaxLot=%.2f) | Hedge=%s (Trig=-%.2f, Rel=-%.2f, Ratio=%.2f)",
         m_symbol,
         m_base_lot,
         m_enable_dca ? "ON" : "OFF",
         m_max_dca_positions,
         m_dca_step_points,
         m_dca_lot_multiplier,
         m_max_dca_lot,
         m_enable_hedge ? "ON" : "OFF",
         m_hedge_trigger_loss,
         m_hedge_release_loss,
         m_hedge_ratio
      );

      return true;
   }

   void Update(CPositionManager &positions,
               CPositionLimits &limits,
               CRiskManager &risk,
               const SMarketSnapshot &market,
               const bool market_valid)
   {
      if(!m_initialized)
         return;

      // 1. Release recovered or non-losing orphaned hedges first.
      ReleaseOrCleanHedges(positions, POSITION_TYPE_BUY);
      ReleaseOrCleanHedges(positions, POSITION_TYPE_SELL);

      // 2. Deploy macro-aligned DCA steps on unhedged underwater baskets.
      ManageDCA(positions, limits, risk, POSITION_TYPE_BUY, market, market_valid);
      ManageDCA(positions, limits, risk, POSITION_TYPE_SELL, market, market_valid);

      // 3. Engage partial Hedge shield only when explicitly enabled.
      OpenHedgeIfNeeded(positions, limits, risk, POSITION_TYPE_BUY);
      OpenHedgeIfNeeded(positions, limits, risk, POSITION_TYPE_SELL);
   }

   void Release(void)
   {
      m_initialized = false;
      m_symbol = "";
      m_hedging_mode_warned = false;

      Print("[RecoveryManager] Released.");
   }
};

#endif
