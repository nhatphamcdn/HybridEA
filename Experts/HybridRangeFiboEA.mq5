#property strict
#property version   "1.00"
#property description "HybridRangeFiboEA - H4/D1 Range + 3-Regime (UP/DOWN/SW) + Fibonacci Step + Clear Bad Legs & Ride Best Runner"

#include <Trade/Trade.mqh>

//==================================================
// ENUMS
//==================================================

enum ENUM_MARKET_REGIME
{
   REGIME_UP = 0,
   REGIME_DOWN = 1,
   REGIME_SIDEWAY = 2
};

//==================================================
// INPUTS
//==================================================

input group "=== GENERAL ==="
input ulong  InpMagicNumber         = 26120202;
input int    InpDeviationPoints     = 30;

input group "=== RANGE & TREND REGIME (H4 / D1) ==="
input ENUM_TIMEFRAMES InpRangeTF    = PERIOD_H4;   // Khung xac dinh bien (H4 hoac D1)
input int    InpRangeLookbackBars   = 6;           // So nen tinh bien (6 nen H4 = 24h)
input ENUM_TIMEFRAMES InpTrendTF    = PERIOD_H1;   // Khung xac dinh xu huong UP/DOWN/SW
input int    InpTrendEMAFast        = 20;
input int    InpTrendEMASlow        = 50;
input int    InpADXPeriod           = 14;
input double InpADXTrendThreshold   = 22.0;        // ADX >= 22 -> UP/DOWN, < 22 -> SIDEWAY
input double InpSWZonePct           = 0.35;        // SW: Buy <= 35% bien, Sell >= 65% bien
input double InpTrendMaxRangePct    = 0.55;        // Trend: chi mua khi hoi <= 55% bien / ban >= 45% bien (tranh du dinh)

input group "=== FIBONACCI STEP LADDER (AUTO-COMPOUNDING + ATR) ==="
input double InpBaseLot             = 0.04;        // Lot khoi diem (neu tat AutoScaleLot)
input bool   InpAutoScaleLot        = true;        // Tu dong tang lot theo Balance (lai kep)
input double InpLotPer10k           = 0.015;       // 0.015 lot moi $10k (von $20k->0.03, $30k->0.05)
input int    InpFiboStepPoints      = 1100;        // Buoc gia Fibo tang 1 (1100 = 11 gia)
input double InpStepGrowthFactor    = 1.40;        // Gian buoc dan moi tang (11 -> 15 -> 21 -> 30 gia)
input int    InpMaxFiboLayers       = 4;           // So tang Fibo toi da (1,2,3,5 -> an toan tuyet doi)
input double InpMaxSingleLot        = 0.25;        // Tran lot toi da 1 lenh
input double InpMaxBasketLots       = 0.55;        // Tran tong lot toi da 1 chieu (chiu bao -$550+)
input bool   InpUseReversalCandle   = true;        // Cho nen M1 dao chieu moi mo tang Fibo tiep theo

input group "=== CLEAR BAD LEGS, ADAPTIVE DEFENSE TRIM & RUNNER ==="
input double InpClearMinProfitUSD   = 8.0;         // Lai toi thieu de xoa cac lenh xau o tren
input double InpTrimPoolRatio       = 0.35;        // Binh thuong: dung 35% lai da chot de tia lenh ket
input double InpDefenseDDPct        = 10.0;        // Khi Equity DD >= 10% -> bat che do Phong thu (don 85% lai de tia)
input double InpDefenseTrimRatio    = 0.85;        // Ty le trich lai tia lenh ket khi dang o che do Phong thu
input double InpFreezeAddsDDPct     = 10.0;        // Khi Equity DD >= 10% -> ngung nhoi them Fibo nguoc song
input int    InpBadLegTrimPts       = 2200;        // Tia lenh dang bi ket xa >= 22 gia
input double InpRunnerBETriggerPts  = 500;         // Runner chay +5 gia -> khoa hoa von
input double InpRunnerTrailPct      = 0.30;        // Trailing Runner (giu 70% lai dinh)
input double InpRunnerMinTrailUSD   = 45.0;        // Bat dau trailing Runner khi dat +$45
input double InpSWTargetMidPct      = 0.55;        // SW: chot loi khi gia ve giua/bien doi dien (0.50-0.85)

input group "=== SESSION & DAILY TARGET ==="
input bool   InpUseSessionFilter    = true;
input int    InpSessionStartHour    = 8;
input int    InpSessionEndHour      = 21;
input bool   InpEnableDailyTarget   = true;
input double InpDailyTargetUSD      = 4000.0;      // Muc tieu lai ngay -> chot het & nghi het ngay

//==================================================
// STRUCTS & GLOBALS
//==================================================

struct SLegInfo
{
   ulong  ticket;
   double open_price;
   double volume;
   double net_profit; // profit + swap + commission
   datetime open_time;
};

CTrade g_trade;

int g_ema_fast_handle = INVALID_HANDLE;
int g_ema_slow_handle = INVALID_HANDLE;
int g_adx_handle      = INVALID_HANDLE;
int g_atr_handle      = INVALID_HANDLE;

datetime g_daily_day_time      = 0;
double   g_daily_start_balance = 0.0;
bool     g_daily_halted        = false;
double   g_trim_pool           = 0.0;

datetime g_last_buy_bar  = 0;
datetime g_last_sell_bar = 0;

// Track runner peak profit by ticket
ulong  g_buy_runner_ticket  = 0;
double g_buy_runner_peak    = 0.0;
ulong  g_sell_runner_ticket = 0;
double g_sell_runner_peak   = 0.0;

//==================================================
// HELPERS
//==================================================

double GetCurrentFloatingDDPct()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   if(bal <= 0.0 || eq >= bal)
      return 0.0;
   return ((bal - eq) / bal) * 100.0;
}

double GetAdaptiveStepDistance(const int current_count, const double point)
{
   // Progressive step: 1100 * 1.4^(count-1) -> 1100, 1540, 2156, 3018 pts
   double growth = MathPow(MathMax(1.0, InpStepGrowthFactor), MathMax(0, current_count - 1));
   double base_dist = InpFiboStepPoints * growth * point;

   // Floor by 1.0x H1 ATR so violent crash candles automatically widen the Fibo spacing!
   if(g_atr_handle != INVALID_HANDLE)
   {
      double atr[1];
      if(CopyBuffer(g_atr_handle, 0, 1, 1, atr) == 1 && atr[0] > 0.0)
         base_dist = MathMax(base_dist, atr[0]);
   }
   return base_dist;
}

double NormalizeLot(const double raw_lot)
{
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double vstep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(vstep <= 0.0) vstep = 0.01;

   double clamped = MathMax(vmin, MathMin(MathMin(vmax, InpMaxSingleLot), raw_lot));
   double steps   = MathRound(clamped / vstep);
   double norm    = steps * vstep;
   if(norm < vmin) norm = vmin;
   return NormalizeDouble(norm, 2);
}

double GetEffectiveBaseLot()
{
   if(!InpAutoScaleLot || InpLotPer10k <= 0.0)
      return NormalizeLot(InpBaseLot);

   double bal = MathMax(1000.0, AccountInfoDouble(ACCOUNT_BALANCE));
   return NormalizeLot((bal / 10000.0) * InpLotPer10k);
}

double GetEffectiveMaxBasketLots()
{
   double base_l = GetEffectiveBaseLot();
   // Cap basket total lots cleanly to ~20x base_l (enough for 1+2+3+5+8 = 19x Fibo) and InpMaxBasketLots
   return MathMin(InpMaxBasketLots, NormalizeDouble(base_l * 20.0, 2));
}

int FiboMultiplier(const int layer_index)
{
   // layer_index: 0 -> 1, 1 -> 2, 2 -> 3, 3 -> 5, 4 -> 8, 5 -> 13, 6 -> 21
   if(layer_index <= 0) return 1;
   if(layer_index == 1) return 2;
   int a = 1, b = 2;
   for(int i = 2; i <= layer_index; i++)
   {
      int c = a + b;
      a = b;
      b = c;
   }
   return b;
}

bool IsWithinSession()
{
   if(!InpUseSessionFilter)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(InpSessionStartHour <= InpSessionEndHour)
      return (dt.hour >= InpSessionStartHour && dt.hour < InpSessionEndHour);
   return (dt.hour >= InpSessionStartHour || dt.hour < InpSessionEndHour);
}

bool HasM1ReversalConfirmation(const ENUM_POSITION_TYPE dir)
{
   if(!InpUseReversalCandle)
      return true;

   MqlRates r[2];
   if(CopyRates(_Symbol, PERIOD_M1, 1, 2, r) != 2)
      return true;

   // r[1] is the most recently closed M1 bar (shift 1)
   double o = r[1].open;
   double c = r[1].close;
   double h = r[1].high;
   double l = r[1].low;
   double range = h - l;
   if(range <= 0.0)
      return false;

   double body = MathAbs(c - o);
   if(dir == POSITION_TYPE_BUY)
   {
      bool bull_body = (c > o && body >= range * 0.30);
      bool bull_pin  = ((MathMin(o, c) - l) >= body * 1.3 && c >= l + range * 0.50);
      return (bull_body || bull_pin);
   }
   else
   {
      bool bear_body = (c < o && body >= range * 0.30);
      bool bear_pin  = ((h - MathMax(o, c)) >= body * 1.3 && c <= h - range * 0.50);
      return (bear_body || bear_pin);
   }
}

//==================================================
// RANGE (H4 / D1) & REGIME (UP / DOWN / SW)
//==================================================

bool GetMarketRange(double &range_high, double &range_low)
{
   int bars = MathMax(1, InpRangeLookbackBars);
   MqlRates rates[];
   ArraySetAsSeries(rates, true);

   // Include current forming bar (0) + previous bars
   int copied = CopyRates(_Symbol, InpRangeTF, 0, bars, rates);
   if(copied < 1)
      return false;

   range_high = rates[0].high;
   range_low  = rates[0].low;
   for(int i = 1; i < copied; i++)
   {
      if(rates[i].high > range_high) range_high = rates[i].high;
      if(rates[i].low  < range_low)  range_low  = rates[i].low;
   }

   return (range_high > range_low);
}

ENUM_MARKET_REGIME DetectRegime()
{
   double ef[2], es[2], adx[1];
   if(CopyBuffer(g_ema_fast_handle, 0, 1, 2, ef) != 2 ||
      CopyBuffer(g_ema_slow_handle, 0, 1, 2, es) != 2 ||
      CopyBuffer(g_adx_handle,      0, 1, 1, adx) != 1)
      return REGIME_SIDEWAY;

   double close_p = iClose(_Symbol, InpTrendTF, 1);
   if(close_p <= 0.0)
      return REGIME_SIDEWAY;

   // Sideway when ADX is below trend threshold
   if(adx[0] < InpADXTrendThreshold)
      return REGIME_SIDEWAY;

   // UP when fast EMA > slow EMA and price above slow EMA
   if(ef[1] > es[1] && close_p > es[1])
      return REGIME_UP;

   // DOWN when fast EMA < slow EMA and price below slow EMA
   if(ef[1] < es[1] && close_p < es[1])
      return REGIME_DOWN;

   return REGIME_SIDEWAY;
}

//==================================================
// COLLECT OPEN LEGS FOR A DIRECTION
//==================================================

int CollectLegs(const ENUM_POSITION_TYPE dir, SLegInfo &legs[], double &total_lots, double &total_net)
{
   ArrayResize(legs, 0);
   total_lots = 0.0;
   total_net  = 0.0;

   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != dir)
         continue;

      SLegInfo info;
      info.ticket     = ticket;
      info.open_price = PositionGetDouble(POSITION_PRICE_OPEN);
      info.volume     = PositionGetDouble(POSITION_VOLUME);
      info.net_profit = PositionGetDouble(POSITION_PROFIT) +
                        PositionGetDouble(POSITION_SWAP);
      info.open_time  = (datetime)PositionGetInteger(POSITION_TIME);

      int sz = ArraySize(legs);
      ArrayResize(legs, sz + 1);
      legs[sz] = info;

      total_lots += info.volume;
      total_net  += info.net_profit;
   }

   return ArraySize(legs);
}

void CloseAllMagicPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      g_trade.PositionClose(ticket);
   }
   g_buy_runner_ticket  = 0;
   g_buy_runner_peak    = 0.0;
   g_sell_runner_ticket = 0;
   g_sell_runner_peak   = 0.0;
}

//==================================================
// CLEAR BAD POSITIONS AT TOP/BOTTOM & KEEP BEST RUNNER
//==================================================

void ManageClearBadAndRideRunner(const ENUM_POSITION_TYPE dir,
                                 const ENUM_MARKET_REGIME regime,
                                 const double range_high,
                                 const double range_low)
{
   SLegInfo legs[];
   double total_lots = 0.0, total_net = 0.0;
   int count = CollectLegs(dir, legs, total_lots, total_net);

   if(count == 0)
   {
      if(dir == POSITION_TYPE_BUY)  { g_buy_runner_ticket  = 0; g_buy_runner_peak  = 0.0; }
      else                          { g_sell_runner_ticket = 0; g_sell_runner_peak = 0.0; }
      return;
   }

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   // Priority 0: Counter-H1 EMA50 Immediate Bounce-Clear!
   // If H1 closed below EMA50 (for BUY) or above EMA50 (for SELL), do NOT hold a Runner:
   // clear the whole basket as soon as it bounces to breakeven+ (>= +$1), and also peel off
   // any individual counter-H1 leg that bounces back to >= +$1 so we reduce exposure immediately!
   double h1_es[1];
   double h1_close = iClose(_Symbol, InpTrendTF, 1);
   bool counter_h1 = false;
   if(CopyBuffer(g_ema_slow_handle, 0, 1, 1, h1_es) == 1 && h1_es[0] > 0.0 && h1_close > 0.0)
   {
      if(dir == POSITION_TYPE_BUY  && h1_close < h1_es[0]) counter_h1 = true;
      if(dir == POSITION_TYPE_SELL && h1_close > h1_es[0]) counter_h1 = true;
   }

   if(counter_h1)
   {
      if(total_net >= 1.0)
      {
         for(int i = 0; i < count; i++)
            g_trade.PositionClose(legs[i].ticket);
         if(dir == POSITION_TYPE_BUY)  { g_buy_runner_ticket  = 0; g_buy_runner_peak  = 0.0; }
         else                          { g_sell_runner_ticket = 0; g_sell_runner_peak = 0.0; }
         return;
      }

      // Even if total basket is still underwater, immediately close any counter-H1 leg
      // that bounced back to breakeven+ (>= +$1) instead of letting it turn red again!
      bool peeled = false;
      for(int i = 0; i < count; i++)
      {
         if(legs[i].net_profit >= 1.0)
         {
            g_trade.PositionClose(legs[i].ticket);
            peeled = true;
         }
      }
      if(peeled)
         return;
   }

   // Find BEST-EDGE leg (lowest open_price for BUY, highest open_price for SELL)
   int best_idx = 0;
   for(int i = 1; i < count; i++)
   {
      if(dir == POSITION_TYPE_BUY)
      {
         if(legs[i].open_price < legs[best_idx].open_price)
            best_idx = i;
      }
      else
      {
         if(legs[i].open_price > legs[best_idx].open_price)
            best_idx = i;
      }
   }

   // 1. MULTI-LEG BASKET (>= 2 legs):
   //    Clear bad upper/lower positions when they recover to breakeven+ OR when
   //    the combined basket is in profit and the best-edge runner is strongly positive!
   if(count >= 2)
   {
      double bad_legs_net = 0.0;
      for(int i = 0; i < count; i++)
      {
         if(i == best_idx) continue;
         bad_legs_net += legs[i].net_profit;
      }

      // Condition A: Bad upper legs themselves are >= InpClearMinProfitUSD -> close bad legs, KEEP BEST RUNNER!
      // Condition B: Combined basket >= InpClearMinProfitUSD AND Best Runner >= 1.5x bad legs loss ->
      //              close bad legs cleanly while keeping the Best-Edge Runner alive to ride to H4/D1 boundary!
      bool self_clear = (bad_legs_net >= InpClearMinProfitUSD);
      bool runner_funded_clear =
         (total_net >= InpClearMinProfitUSD &&
          legs[best_idx].net_profit >= MathMax(InpClearMinProfitUSD, MathAbs(bad_legs_net) * 1.5));

      if(self_clear || runner_funded_clear)
      {
         for(int i = 0; i < count; i++)
         {
            if(i == best_idx) continue;
            g_trade.PositionClose(legs[i].ticket);
         }

         // Promote best_idx to active solo Runner
         if(dir == POSITION_TYPE_BUY)
         {
            g_buy_runner_ticket = legs[best_idx].ticket;
            g_buy_runner_peak   = MathMax(0.0, legs[best_idx].net_profit);
         }
         else
         {
            g_sell_runner_ticket = legs[best_idx].ticket;
            g_sell_runner_peak   = MathMax(0.0, legs[best_idx].net_profit);
         }
         return;
      }
      return;
   }

   // 2. SOLO RUNNER (count == 1): Ride toward H4/D1 range boundary with trailing profit!
   SLegInfo runner = legs[0];
   double range_span = range_high - range_low;

   // A. Sideway regime: take profit cleanly when price reaches target inside range
   if(regime == REGIME_SIDEWAY && range_span > 0.0 && runner.net_profit >= InpClearMinProfitUSD)
   {
      double pos_pct = ((dir == POSITION_TYPE_BUY ? bid : ask) - range_low) / range_span;
      if(dir == POSITION_TYPE_BUY && pos_pct >= InpSWTargetMidPct)
      {
         g_trade.PositionClose(runner.ticket);
         return;
      }
      if(dir == POSITION_TYPE_SELL && pos_pct <= (1.0 - InpSWTargetMidPct))
      {
         g_trade.PositionClose(runner.ticket);
         return;
      }
   }

   // B. Trend regime: take profit at opposite H4/D1 range boundary OR trail profit smoothly
   if(dir == POSITION_TYPE_BUY)
   {
      if(g_buy_runner_ticket != runner.ticket)
      {
         g_buy_runner_ticket = runner.ticket;
         g_buy_runner_peak   = 0.0;
      }

      if(runner.net_profit > g_buy_runner_peak)
         g_buy_runner_peak = runner.net_profit;

      // Hit upper H4/D1 range boundary in profit -> take profit!
      if(bid >= range_high - 50 * point && runner.net_profit >= InpMinRunnerTakeProfit(runner.volume))
      {
         g_trade.PositionClose(runner.ticket);
         return;
      }

      // Trailing profit lock once runner exceeds min trail USD or BE trigger points
      double move_pts = (bid - runner.open_price) / point;
      if(g_buy_runner_peak >= InpRunnerMinTrailUSD || move_pts >= InpRunnerBETriggerPts)
      {
         double giveback = MathMax(InpClearMinProfitUSD, g_buy_runner_peak * InpRunnerTrailPct);
         if(runner.net_profit <= g_buy_runner_peak - giveback && runner.net_profit >= InpClearMinProfitUSD)
         {
            g_trade.PositionClose(runner.ticket);
            return;
         }
      }
   }
   else
   {
      if(g_sell_runner_ticket != runner.ticket)
      {
         g_sell_runner_ticket = runner.ticket;
         g_sell_runner_peak   = 0.0;
      }

      if(runner.net_profit > g_sell_runner_peak)
         g_sell_runner_peak = runner.net_profit;

      // Hit lower H4/D1 range boundary in profit -> take profit!
      if(ask <= range_low + 50 * point && runner.net_profit >= InpMinRunnerTakeProfit(runner.volume))
      {
         g_trade.PositionClose(runner.ticket);
         return;
      }

      double move_pts = (runner.open_price - ask) / point;
      if(g_sell_runner_peak >= InpRunnerMinTrailUSD || move_pts >= InpRunnerBETriggerPts)
      {
         double giveback = MathMax(InpClearMinProfitUSD, g_sell_runner_peak * InpRunnerTrailPct);
         if(runner.net_profit <= g_sell_runner_peak - giveback && runner.net_profit >= InpClearMinProfitUSD)
         {
            g_trade.PositionClose(runner.ticket);
            return;
         }
      }
   }
}

double InpMinRunnerTakeProfit(const double lot)
{
   return MathMax(InpClearMinProfitUSD, lot * 200.0);
}

//==================================================
// ENTRY & FIBONACCI STEP LADDER
//==================================================

void ManageEntriesAndFiboSteps(const ENUM_MARKET_REGIME regime,
                               const double range_high,
                               const double range_low)
{
   if(!IsWithinSession() || g_daily_halted)
      return;

   double point      = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double bid        = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask        = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double range_span = range_high - range_low;
   if(point <= 0.0 || range_span <= 0.0)
      return;

   double price_pct       = (bid - range_low) / range_span;
   datetime m1_bar        = iTime(_Symbol, PERIOD_M1, 0);
   double base_lot        = GetEffectiveBaseLot();
   double max_basket_lots = GetEffectiveMaxBasketLots();
   double dd_pct          = GetCurrentFloatingDDPct();
   bool   freeze_adds     = (InpFreezeAddsDDPct > 0.0 && dd_pct >= InpFreezeAddsDDPct);

   // Strict H1 EMA50 macro guard for Fibo adds (prevents catching falling knives when ADX pauses!)
   double h1_es[1];
   double h1_close = iClose(_Symbol, InpTrendTF, 1);
   bool   h1_ema_ok = (CopyBuffer(g_ema_slow_handle, 0, 1, 1, h1_es) == 1 && h1_es[0] > 0.0 && h1_close > 0.0);
   bool   allow_buy_add  = (regime != REGIME_DOWN && (!h1_ema_ok || h1_close >= h1_es[0]));
   bool   allow_sell_add = (regime != REGIME_UP   && (!h1_ema_ok || h1_close <= h1_es[0]));

   // --- BUY SIDE ---
   SLegInfo buy_legs[];
   double buy_lots = 0.0, buy_net = 0.0;
   int buy_count = CollectLegs(POSITION_TYPE_BUY, buy_legs, buy_lots, buy_net);

   bool allow_new_buy =
      (regime == REGIME_UP && price_pct <= InpTrendMaxRangePct) ||
      (regime == REGIME_SIDEWAY && price_pct <= InpSWZonePct);

   if(buy_count == 0)
   {
      if(allow_new_buy && m1_bar != g_last_buy_bar && HasM1ReversalConfirmation(POSITION_TYPE_BUY))
      {
         if(g_trade.Buy(base_lot, _Symbol, 0.0, 0.0, 0.0, "FIBO_BUY_L1"))
            g_last_buy_bar = m1_bar;
      }
   }
   else if(!freeze_adds && allow_buy_add && buy_count < InpMaxFiboLayers && buy_lots < max_basket_lots && m1_bar != g_last_buy_bar)
   {
      double lowest_buy = buy_legs[0].open_price;
      for(int i = 1; i < buy_count; i++)
         if(buy_legs[i].open_price < lowest_buy) lowest_buy = buy_legs[i].open_price;

      double step_dist = GetAdaptiveStepDistance(buy_count, point);
      if(ask <= lowest_buy - step_dist && HasM1ReversalConfirmation(POSITION_TYPE_BUY))
      {
         double next_lot = NormalizeLot(base_lot * FiboMultiplier(buy_count));
         if(buy_lots + next_lot > max_basket_lots)
            next_lot = NormalizeLot(max_basket_lots - buy_lots);

         if(next_lot >= SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
         {
            string tag = StringFormat("FIBO_BUY_L%d", buy_count + 1);
            if(g_trade.Buy(next_lot, _Symbol, 0.0, 0.0, 0.0, tag))
               g_last_buy_bar = m1_bar;
         }
      }
   }

   // --- SELL SIDE ---
   SLegInfo sell_legs[];
   double sell_lots = 0.0, sell_net = 0.0;
   int sell_count = CollectLegs(POSITION_TYPE_SELL, sell_legs, sell_lots, sell_net);

   bool allow_new_sell =
      (regime == REGIME_DOWN && price_pct >= (1.0 - InpTrendMaxRangePct)) ||
      (regime == REGIME_SIDEWAY && price_pct >= (1.0 - InpSWZonePct));

   if(sell_count == 0)
   {
      if(allow_new_sell && m1_bar != g_last_sell_bar && HasM1ReversalConfirmation(POSITION_TYPE_SELL))
      {
         if(g_trade.Sell(base_lot, _Symbol, 0.0, 0.0, 0.0, "FIBO_SELL_L1"))
            g_last_sell_bar = m1_bar;
      }
   }
   else if(!freeze_adds && allow_sell_add && sell_count < InpMaxFiboLayers && sell_lots < max_basket_lots && m1_bar != g_last_sell_bar)
   {
      double highest_sell = sell_legs[0].open_price;
      for(int i = 1; i < sell_count; i++)
         if(sell_legs[i].open_price > highest_sell) highest_sell = sell_legs[i].open_price;

      double step_dist = GetAdaptiveStepDistance(sell_count, point);
      if(bid >= highest_sell + step_dist && HasM1ReversalConfirmation(POSITION_TYPE_SELL))
      {
         double next_lot = NormalizeLot(base_lot * FiboMultiplier(sell_count));
         if(sell_lots + next_lot > max_basket_lots)
            next_lot = NormalizeLot(max_basket_lots - sell_lots);

         if(next_lot >= SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
         {
            string tag = StringFormat("FIBO_SELL_L%d", sell_count + 1);
            if(g_trade.Sell(next_lot, _Symbol, 0.0, 0.0, 0.0, tag))
               g_last_sell_bar = m1_bar;
         }
      }
   }
}

//==================================================
// LIFECYCLE
//==================================================

int OnInit()
{
   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   g_ema_fast_handle = iMA(_Symbol, InpTrendTF, InpTrendEMAFast, 0, MODE_EMA, PRICE_CLOSE);
   g_ema_slow_handle = iMA(_Symbol, InpTrendTF, InpTrendEMASlow, 0, MODE_EMA, PRICE_CLOSE);
   g_adx_handle      = iADX(_Symbol, InpTrendTF, InpADXPeriod);
   g_atr_handle      = iATR(_Symbol, InpTrendTF, 14);

   if(g_ema_fast_handle == INVALID_HANDLE ||
      g_ema_slow_handle == INVALID_HANDLE ||
      g_adx_handle == INVALID_HANDLE ||
      g_atr_handle == INVALID_HANDLE)
   {
      Print("[HybridRangeFiboEA] Failed to initialize trend indicators.");
      return INIT_FAILED;
   }

   g_daily_day_time      = 0;
   g_daily_start_balance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_daily_halted        = false;
   g_trim_pool           = 0.0;

   Print("[HybridRangeFiboEA] Initialized cleanly (v1.3: H4/D1 Range + ATR Progressive Fibo + Adaptive Defense Trim).");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_ema_fast_handle != INVALID_HANDLE) IndicatorRelease(g_ema_fast_handle);
   if(g_ema_slow_handle != INVALID_HANDLE) IndicatorRelease(g_ema_slow_handle);
   if(g_adx_handle      != INVALID_HANDLE) IndicatorRelease(g_adx_handle);
   if(g_atr_handle      != INVALID_HANDLE) IndicatorRelease(g_atr_handle);
}

void ManageCrossSideProfitTrim()
{
   if(InpTrimPoolRatio <= 0.0 || g_trim_pool <= 1.0)
      return;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double bid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vstep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(point <= 0.0 || vmin <= 0.0) return;
   if(vstep <= 0.0) vstep = 0.01;

   // Find the single WORST stuck losing position:
   // - Counter-H1 EMA50 positions qualify early (>= 600 pts) so we clear wrong-side legs fast!
   // - With-H1 positions only trim when deeply stuck (>= InpBadLegTrimPts).
   double h1_es[1];
   double h1_close = iClose(_Symbol, InpTrendTF, 1);
   bool   h1_ok    = (CopyBuffer(g_ema_slow_handle, 0, 1, 1, h1_es) == 1 && h1_es[0] > 0.0 && h1_close > 0.0);

   ulong  worst_ticket = 0;
   double worst_net    = 0.0;
   double worst_vol    = 0.0;

   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;

      double net = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(net >= 0.0) continue;

      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double open_p = PositionGetDouble(POSITION_PRICE_OPEN);
      double adv_pts = (ptype == POSITION_TYPE_BUY ? (open_p - bid) / point : (ask - open_p) / point);

      bool is_counter_h1 =
         (h1_ok &&
          ((ptype == POSITION_TYPE_BUY  && h1_close < h1_es[0]) ||
           (ptype == POSITION_TYPE_SELL && h1_close > h1_es[0])));

      int min_trim_pts = (is_counter_h1 ? 600 : InpBadLegTrimPts);
      if(adv_pts < min_trim_pts) continue;

      if(worst_ticket == 0 || net < worst_net)
      {
         worst_ticket = ticket;
         worst_net    = net;
         worst_vol    = PositionGetDouble(POSITION_VOLUME);
      }
   }

   if(worst_ticket == 0 || worst_vol <= 0.0)
      return;

   double loss_abs = MathAbs(worst_net);
   if(loss_abs <= 0.0) return;

   // If pool covers the entire bad leg -> close it completely!
   if(g_trim_pool >= loss_abs + 1.0)
   {
      if(g_trade.PositionClose(worst_ticket))
         g_trim_pool = MathMax(0.0, g_trim_pool - loss_abs);
      return;
   }

   // Otherwise partial-close the exact lot slice affordable by g_trim_pool!
   double loss_per_step = loss_abs * (vstep / worst_vol);
   if(loss_per_step <= 0.0) return;

   int steps_can_pay = (int)MathFloor((g_trim_pool - 1.0) / loss_per_step);
   double trim_vol   = NormalizeDouble(steps_can_pay * vstep, 2);

   if(trim_vol >= vmin && trim_vol < worst_vol - vstep * 0.5)
   {
      double spent = loss_abs * (trim_vol / worst_vol);
      if(g_trade.PositionClosePartial(worst_ticket, trim_vol))
         g_trim_pool = MathMax(0.0, g_trim_pool - spent);
   }
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;

   if(!HistoryDealSelect(trans.deal))
      return;

   if(HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol)
      return;

   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagicNumber)
      return;

   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT)
      return;

   double deal_net = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) +
                     HistoryDealGetDouble(trans.deal, DEAL_SWAP) +
                     HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);

   if(deal_net > 0.0)
   {
      double dd_pct = GetCurrentFloatingDDPct();
      double ratio  = (InpDefenseDDPct > 0.0 && dd_pct >= InpDefenseDDPct
                       ? InpDefenseTrimRatio
                       : InpTrimPoolRatio);
      if(ratio > 0.0)
         g_trim_pool += deal_net * ratio;
   }
}

void OnTick()
{
   // 1. Daily Profit Target Guard
   datetime today = iTime(_Symbol, PERIOD_D1, 0);
   if(today > 0 && today != g_daily_day_time)
   {
      g_daily_day_time      = today;
      g_daily_start_balance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_daily_halted        = false;
   }

   if(InpEnableDailyTarget && InpDailyTargetUSD > 0.0 && g_daily_start_balance > 0.0 && !g_daily_halted)
   {
      double daily_pnl = AccountInfoDouble(ACCOUNT_EQUITY) - g_daily_start_balance;
      if(daily_pnl >= InpDailyTargetUSD)
      {
         PrintFormat("[HybridRangeFiboEA] Daily Target HIT (+%.2f) -> Closing all & halting until tomorrow.", daily_pnl);
         CloseAllMagicPositions();
         g_daily_halted = true;
         return;
      }
   }

   if(g_daily_halted)
      return;

   // 2. Compute H4/D1 Range and 3-State Regime (UP / DOWN / SIDEWAY)
   double range_high = 0.0, range_low = 0.0;
   if(!GetMarketRange(range_high, range_low))
      return;

   ENUM_MARKET_REGIME regime = DetectRegime();

   // 3. Manage Clear Bad Legs & Ride Best Runner for both directions
   ManageClearBadAndRideRunner(POSITION_TYPE_BUY,  regime, range_high, range_low);
   ManageClearBadAndRideRunner(POSITION_TYPE_SELL, regime, range_high, range_low);

   // 3b. Cross-side Profit-Pool Trimming: melt stuck bad legs using realized profits!
   ManageCrossSideProfitTrim();

   // 4. Manage New Entries & Fibonacci Step Ladder
   ManageEntriesAndFiboSteps(regime, range_high, range_low);
}
