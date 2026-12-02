#ifndef HYBRID_EA_POSITION_MANAGER_MQH
#define HYBRID_EA_POSITION_MANAGER_MQH

#include "../Core/EAEnums.mqh"

//==================================================
// POSITION DATA
//==================================================

struct SPositionData
{
   ulong ticket;
   ulong identifier;

   string symbol;
   string comment;

   ENUM_POSITION_TYPE type;
   ENUM_POSITION_ROLE role;

   double volume;
   double open_price;
   double current_price;
   double stop_loss;
   double take_profit;

   double profit;
   double swap;
   double commission;
   double net_profit;

   datetime open_time;

   void Reset(void)
   {
      ticket = 0;
      identifier = 0;

      symbol = "";
      comment = "";

      type = POSITION_TYPE_BUY;
      role = POSITION_ROLE_UNKNOWN;

      volume = 0.0;
      open_price = 0.0;
      current_price = 0.0;
      stop_loss = 0.0;
      take_profit = 0.0;

      profit = 0.0;
      swap = 0.0;
      commission = 0.0;
      net_profit = 0.0;

      open_time = 0;
   }
};

struct SCommissionCacheItem
{
   ulong  position_id;
   double volume;
   double open_commission;
};

//==================================================
// POSITION MANAGER
//==================================================

class CPositionManager
{
private:
   string m_symbol;
   long   m_magic_number;

   SPositionData        m_positions[];
   SCommissionCacheItem m_comm_cache[];
   bool                 m_cache_dirty;

   int m_total_positions;
   int m_buy_positions;
   int m_sell_positions;

   double m_total_lots;
   double m_buy_lots;
   double m_sell_lots;

   double m_total_profit;
   double m_total_commission;

   bool m_initialized;

   //==================================================
   // RESET STATISTICS
   //==================================================

   void ResetStatistics(void)
   {
      m_total_positions = 0;
      m_buy_positions = 0;
      m_sell_positions = 0;

      m_total_lots = 0.0;
      m_buy_lots = 0.0;
      m_sell_lots = 0.0;

      m_total_profit = 0.0;
      m_total_commission = 0.0;

      ArrayResize(m_positions, 0);
   }

   //==================================================
   // COMMISSION CACHE & PRO-RATA OPEN COMMISSION
   //==================================================

   bool FindCachedCommission(
      const ulong position_id,
      const double current_volume,
      double &commission_out
   ) const
   {
      if(m_cache_dirty)
         return false;

      int size = ArraySize(m_comm_cache);

      for(int i = 0; i < size; i++)
      {
         if(m_comm_cache[i].position_id == position_id &&
            MathAbs(m_comm_cache[i].volume - current_volume) < 1e-8)
         {
            commission_out = m_comm_cache[i].open_commission;
            return true;
         }
      }

      return false;
   }

   double ComputeOpenPositionCommission(
      const ulong position_id,
      const double current_volume
   ) const
   {
      if(position_id == 0 || current_volume <= 0.0)
         return 0.0;

      if(!HistorySelectByPosition(position_id))
         return 0.0;

      double entry_volume = 0.0;
      double entry_commission = 0.0;

      int total_deals = HistoryDealsTotal();

      for(int i = 0; i < total_deals; i++)
      {
         ulong deal_ticket = HistoryDealGetTicket(i);

         if(deal_ticket == 0)
            continue;

         ENUM_DEAL_ENTRY deal_entry =
            (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal_ticket, DEAL_ENTRY);

         // Only count entry deals; exit commissions from partial closes
         // are already realized in ACCOUNT_BALANCE.
         if(deal_entry == DEAL_ENTRY_IN || deal_entry == DEAL_ENTRY_INOUT)
         {
            double vol = HistoryDealGetDouble(deal_ticket, DEAL_VOLUME);
            double comm = HistoryDealGetDouble(deal_ticket, DEAL_COMMISSION);

            entry_volume += vol;
            entry_commission += comm;
         }
      }

      if(entry_volume <= 0.0)
         return 0.0;

      double open_ratio = MathMin(1.0, current_volume / entry_volume);
      return entry_commission * open_ratio;
   }

   void RebuildCommissionCache(void)
   {
      int count = ArraySize(m_positions);
      ArrayResize(m_comm_cache, count);

      for(int i = 0; i < count; i++)
      {
         m_comm_cache[i].position_id     = m_positions[i].identifier;
         m_comm_cache[i].volume          = m_positions[i].volume;
         m_comm_cache[i].open_commission = m_positions[i].commission;
      }

      m_cache_dirty = false;
   }

public:
   //==================================================
   // UNIFIED ROLE & COMMENT PROTOCOL
   //==================================================

   static bool IsCoreRole(const ENUM_POSITION_ROLE role)
   {
      return (role == POSITION_ROLE_TREND ||
              role == POSITION_ROLE_SIDEWAY ||
              role == POSITION_ROLE_DCA ||
              role == POSITION_ROLE_RECOVERY);
   }

   static bool IsHedgeRole(const ENUM_POSITION_ROLE role)
   {
      return (role == POSITION_ROLE_HEDGE);
   }

   static string GetBasketTag(const ENUM_POSITION_TYPE core_direction)
   {
      return (core_direction == POSITION_TYPE_BUY ? "BUYBASKET" : "SELLBASKET");
   }

   static string BuildRoleComment(
      const ENUM_POSITION_ROLE role,
      const string extra_tag = ""
   )
   {
      string base = "HybridEA";

      switch(role)
      {
         case POSITION_ROLE_TREND:    base = "HybridEA|TREND";    break;
         case POSITION_ROLE_SIDEWAY:  base = "HybridEA|SIDEWAY";  break;
         case POSITION_ROLE_DCA:      base = "HybridEA|DCA";      break;
         case POSITION_ROLE_HEDGE:    base = "HybridEA|HEDGE";    break;
         case POSITION_ROLE_RECOVERY: base = "HybridEA|RECOVERY"; break;
         default:                     base = "HybridEA";          break;
      }

      if(extra_tag != "")
         return base + "|" + extra_tag;

      return base;
   }

   static ENUM_POSITION_ROLE DetectRole(const string comment)
   {
      if(StringFind(comment, "HEDGE") >= 0)
         return POSITION_ROLE_HEDGE;

      if(StringFind(comment, "DCA") >= 0)
         return POSITION_ROLE_DCA;

      if(StringFind(comment, "RECOVERY") >= 0)
         return POSITION_ROLE_RECOVERY;

      if(StringFind(comment, "TREND") >= 0)
         return POSITION_ROLE_TREND;

      if(StringFind(comment, "SIDEWAY") >= 0)
         return POSITION_ROLE_SIDEWAY;

      // MT5 overwrites/clears POSITION_COMMENT (e.g. "from #854") after
      // PositionClosePartial(). Since Refresh() already filters by m_symbol
      // and m_magic_number, any remaining position belongs to our EA and
      // must remain a managed Core position (never an invisible ghost!).
      return POSITION_ROLE_DCA;
   }

   CPositionManager(void)
   {
      m_symbol = "";
      m_magic_number = 0;
      m_cache_dirty = true;
      m_initialized = false;

      ArrayResize(m_comm_cache, 0);
      ResetStatistics();
   }

   //==================================================
   // INITIALIZE
   //==================================================

   bool Init(const string symbol, const long magic_number)
   {
      if(symbol == "" || magic_number <= 0)
      {
         Print("[PositionManager] Invalid initialization parameters.");
         return false;
      }

      m_symbol = symbol;
      m_magic_number = magic_number;
      m_cache_dirty = true;

      ArrayResize(m_comm_cache, 0);
      ResetStatistics();

      m_initialized = true;

      PrintFormat(
         "[PositionManager] Initialized | Symbol=%s | Magic=%I64d",
         m_symbol,
         m_magic_number
      );

      return true;
   }

   void InvalidateCommissionCache(void)
   {
      m_cache_dirty = true;
   }

   //==================================================
   // REFRESH POSITIONS
   //==================================================

   bool Refresh(void)
   {
      if(!m_initialized)
         return false;

      ResetStatistics();

      int terminal_positions = PositionsTotal();

      for(int i = 0; i < terminal_positions; i++)
      {
         ulong ticket = PositionGetTicket(i);

         if(ticket == 0)
            continue;

         string position_symbol =
            PositionGetString(POSITION_SYMBOL);

         long position_magic =
            PositionGetInteger(POSITION_MAGIC);

         if(position_symbol != m_symbol)
            continue;

         if(position_magic != m_magic_number)
            continue;

         SPositionData position;
         position.Reset();

         position.ticket = ticket;

         position.identifier =
            (ulong)PositionGetInteger(POSITION_IDENTIFIER);

         position.symbol = position_symbol;

         position.comment =
            PositionGetString(POSITION_COMMENT);

         position.type =
            (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

         position.role = DetectRole(position.comment);

         position.volume =
            PositionGetDouble(POSITION_VOLUME);

         position.open_price =
            PositionGetDouble(POSITION_PRICE_OPEN);

         position.current_price =
            PositionGetDouble(POSITION_PRICE_CURRENT);

         position.stop_loss =
            PositionGetDouble(POSITION_SL);

         position.take_profit =
            PositionGetDouble(POSITION_TP);

         position.profit =
            PositionGetDouble(POSITION_PROFIT);

         position.swap =
            PositionGetDouble(POSITION_SWAP);

         position.open_time =
            (datetime)PositionGetInteger(POSITION_TIME);

         double open_comm = 0.0;
         if(!FindCachedCommission(position.identifier, position.volume, open_comm))
         {
            open_comm = ComputeOpenPositionCommission(
               position.identifier,
               position.volume
            );
         }

         position.commission = open_comm;

         position.net_profit =
            position.profit +
            position.swap +
            position.commission;

         int new_size = ArraySize(m_positions) + 1;

         if(ArrayResize(m_positions, new_size) != new_size)
         {
            Print("[PositionManager] Failed to resize position array.");
            ResetStatistics();
            return false;
         }

         m_positions[new_size - 1] = position;

         m_total_positions++;
         m_total_lots += position.volume;

         m_total_profit += position.net_profit;
         m_total_commission += position.commission;

         if(position.type == POSITION_TYPE_BUY)
         {
            m_buy_positions++;
            m_buy_lots += position.volume;
         }
         else if(position.type == POSITION_TYPE_SELL)
         {
            m_sell_positions++;
            m_sell_lots += position.volume;
         }
      }

      RebuildCommissionCache();
      return true;
   }

   //==================================================
   // STATISTICS
   //==================================================

   int TotalPositions(void) const
   {
      return m_total_positions;
   }

   int BuyPositions(void) const
   {
      return m_buy_positions;
   }

   int SellPositions(void) const
   {
      return m_sell_positions;
   }

   double TotalLots(void) const
   {
      return m_total_lots;
   }

   double BuyLots(void) const
   {
      return m_buy_lots;
   }

   double SellLots(void) const
   {
      return m_sell_lots;
   }

   double TotalProfit(void) const
   {
      return m_total_profit;
   }

   double TotalCommission(void) const
   {
      return m_total_commission;
   }

   int PositionsCount(void) const
   {
      return ArraySize(m_positions);
   }

   //==================================================
   // ROLE & BASKET QUERIES
   //==================================================

   int CountByRole(const ENUM_POSITION_ROLE role) const
   {
      int count = 0;

      for(int i = 0; i < ArraySize(m_positions); i++)
      {
         if(m_positions[i].role == role)
            count++;
      }

      return count;
   }

   int CountByRoleAndType(
      const ENUM_POSITION_ROLE role,
      const ENUM_POSITION_TYPE type
   ) const
   {
      int count = 0;

      for(int i = 0; i < ArraySize(m_positions); i++)
      {
         if(m_positions[i].role == role && m_positions[i].type == type)
            count++;
      }

      return count;
   }

   int CountCoreByDirection(const ENUM_POSITION_TYPE direction) const
   {
      int count = 0;

      for(int i = 0; i < ArraySize(m_positions); i++)
      {
         if(m_positions[i].type == direction && IsCoreRole(m_positions[i].role))
            count++;
      }

      return count;
   }

   bool HasHedgeForBasket(const ENUM_POSITION_TYPE core_direction) const
   {
      ENUM_POSITION_TYPE hedge_dir =
         (core_direction == POSITION_TYPE_BUY ? POSITION_TYPE_SELL : POSITION_TYPE_BUY);
      string tag = GetBasketTag(core_direction);

      for(int i = 0; i < ArraySize(m_positions); i++)
      {
         if(m_positions[i].role == POSITION_ROLE_HEDGE &&
            m_positions[i].type == hedge_dir &&
            StringFind(m_positions[i].comment, tag) >= 0)
         {
            return true;
         }
      }

      return false;
   }

   //==================================================
   // POSITION ACCESS
   //==================================================

   bool GetPosition(
      const int index,
      SPositionData &position
   ) const
   {
      if(index < 0 || index >= ArraySize(m_positions))
         return false;

      position = m_positions[index];

      return true;
   }

   //==================================================
   // RELEASE
   //==================================================

   void Release(void)
   {
      ResetStatistics();
      ArrayResize(m_comm_cache, 0);
      m_cache_dirty = true;

      m_symbol = "";
      m_magic_number = 0;

      m_initialized = false;

      Print("[PositionManager] Released.");
   }
};

#endif
