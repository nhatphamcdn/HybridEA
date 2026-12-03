#property strict
#property version   "3.10"
#property description "PropFirmSwingScalpEA v3.1 - Institutional Prop-Firm Sniper: H4/H1 Trend + ADX Chop Filter + M15 Engulf/PinBar + Structural TP >= 2.0R + Consec-Loss Risk Scaling + Monthly DD Shield"

#include <Trade/Trade.mqh>

//==================================================
// ENUMS
//==================================================

enum ENUM_BIAS
{
   BIAS_NONE = 0,
   BIAS_BULL = 1,
   BIAS_BEAR = 2
};

//==================================================
// INPUTS
//==================================================

input group "=== GENERAL & ANTI-FOMO DISCIPLINE ==="
input ulong  InpMagicNumber          = 26120303;
input int    InpDeviationPoints      = 30;
input int    InpMaxOpenTrades        = 1;           // Chi 1 lenh sach se / lan
input int    InpMaxTradesPerDay      = 0;           // 0 = Khong gioi han so lenh/ngay, quan ly hoan toan theo P&L ngay!
input int    InpCooldownBars         = 4;           // Nghi toi thieu 4 nen EntryTF sau khi dong lenh

input group "=== PROP-FIRM PASS RULES ($10,000 | DAILY P&L LOCK) ==="
input double InpRiskPerTradePct      = 1.00;        // 1.0% rui ro / lenh ($100/lenh -> can bang giua toc do pass Quy & song sot 2-3 nam)
input bool   InpUseFixedInitialRisk  = true;        // Tinh lot theo von goc ban dau (chuan thi Quy, khong phong to lot)
input bool   InpUseAntiBlowupScaling = true;        // Tu dong giam 50% risk khi DD >= 3% & con 30% khi DD >= 5% (CHONG CHAY QUY!)
input int    InpConsecLossReduceAt   = 0;           // Tuy chon giam lot sau N lenh thua lien tiep (0 = tat)
input double InpConsecLossRiskMult   = 0.50;        // He so giam rui ro khi bat InpConsecLossReduceAt
input double InpMaxLotSize           = 10.00;       // Tran lot toi da
input double InpDailyLossLimitPct    = 3.00;        // Ngung mo lenh moi khi lo ngay >= 3.0% (cat khan cap o 4.2% < 5% Quy)
input double InpMonthlyLossLimitPct  = 4.50;        // Ngung mo lenh moi khi lo thang >= 4.5% (an toan tuyet doi duoi 10% Quy)
input double InpMaxTotalDDPct        = 8.50;        // Khoa tong Static DD o 8.5% (duoi luat 10% cua Quy)
input double InpDailyProfitTargetPct = 2.00;        // Dat +2.0% ngay -> khoa lai & nghi het ngay!
input double InpMaxSpreadATRFrac     = 0.25;        // Chan vao lenh khi Spread > 25% ATR

input group "=== H4 / H1 INSTITUTIONAL TREND & D1 RANGE ==="
input int    InpH1EMAFast            = 20;
input int    InpH1EMASlow            = 50;
input int    InpH1EMAMacro           = 200;
input bool   InpRequireH1EMA200      = true;        // H1 phai dung phia EMA200 (tranh danh nguoc song lon)
input bool   InpRequireH1DI          = true;        // Bat buoc DI+ > DI- (BUY) / DI- > DI+ (SELL)
input bool   InpRequireH4Alignment   = true;        // Dong thuan xu huong H4 + H1 (goc nhin swing rong, chuan quy!)
input double InpH1MinADX             = 20.0;        // H1 ADX >= 20 xac nhan co dong tien xu huong
input double InpH4MinADX             = 0.0;         // Tuy chon loc H4 ADX (0 = tat de khong bi tre song)

input group "=== ENTRY TF PULLBACK & STRUCTURAL SL / TP (>= 2.0R) ==="
input ENUM_TIMEFRAMES InpEntryTF     = PERIOD_M15;  // Khung toi uu entry (M15 hoac M5)
input int    InpSRSwingLookback      = 8;           // So nen xac dinh day/dinh S/R dat SL
input double InpSLBufferATR          = 0.25;        // Dem SL sau ho tro/khang cu = 0.25 x ATR
input double InpMinSL_ATR            = 0.70;        // SL toi thieu = 0.7 x ATR (tranh quet rau)
input double InpMaxSL_ATR            = 3.20;        // SL toi da = 3.2 x ATR
input double InpMinStructuralRR      = 2.00;        // BAT BUOC: TP cau truc phai >= 2.0R moi vao lenh!
input double InpMaxStructuralRR      = 2.80;        // Tran TP cau truc hop ly (de dat thanh khoan)
input bool   InpAllowClearSkyTarget  = true;        // Khi gia pha dinh/day moi: dung D1/H1 Fib Measured Move >= 2.0R
input double InpTP1FractionOfTP2     = 0.65;        // TP1 = 65% quang duong TP2 (~1.4-1.6R) de khong bop lenh som
input double InpTP1ClosePct          = 50.0;        // Chot 50% lot tai TP1, giu 50% chay TP2
input bool   InpMoveSLToBEAtTP1      = true;        // Doi SL ve Entry+ khi cham TP1
input double InpBEBufferATR          = 0.10;        // Dem BE = +0.10 x ATR sau khi dat TP1
input bool   InpUsePullbackBreak     = false;       // Chi vao nen dao chieu chuan (Engulfing / PinBar) -> loc nhieu toi da!

input group "=== LIQUIDITY SESSIONS (INSTITUTIONAL KILLZONES) ==="
input bool   InpUseSessionFilter     = true;
input int    InpAsianStartHour       = 0;           // Bien phien A (00:00 - 07:00)
input int    InpAsianEndHour         = 7;
input int    InpSessionStartHour     = 8;           // Mo cua phien Au (08:00)
input int    InpSessionEndHour       = 18;          // Ket thuc phien giao thoa Au-My (18:00)
input bool   InpSkipLunchHour        = true;        // Bo qua gio nghi trua London (12:00) truoc phien My (hay quet SL!)
input int    InpLunchHour            = 12;          // Gio nghi trua London (Server Time)

//==================================================
// STRUCTS & GLOBALS
//==================================================

struct STradeTrack
{
   ulong  ticket;
   double entry_price;
   double initial_sl;
   double tp1_price;
   double tp2_price;
   bool   tp1_done;
};

CTrade g_trade;

int g_h4_ema_fast  = INVALID_HANDLE;
int g_h4_ema_slow  = INVALID_HANDLE;
int g_h4_adx       = INVALID_HANDLE;
int g_h1_ema_fast  = INVALID_HANDLE;
int g_h1_ema_slow  = INVALID_HANDLE;
int g_h1_ema_macro = INVALID_HANDLE;
int g_h1_adx       = INVALID_HANDLE;
int g_entry_ema20  = INVALID_HANDLE;
int g_entry_ema50  = INVALID_HANDLE;
int g_entry_atr    = INVALID_HANDLE;

datetime g_day_time           = 0;
double   g_day_start_equity   = 0.0;
int      g_month_key          = 0;
double   g_month_start_equity = 0.0;
bool     g_month_halted       = false;
double   g_peak_equity        = 0.0;
int      g_trades_today       = 0;
int      g_consec_losses      = 0;
bool     g_day_halted         = false;
bool     g_total_dd_halted    = false;

datetime g_last_m5_bar       = 0;
datetime g_last_close_time   = 0;

STradeTrack g_tracks[];

//==================================================
// TRACKER HELPERS
//==================================================

int FindTrack(const ulong ticket)
{
   for(int i = 0; i < ArraySize(g_tracks); i++)
      if(g_tracks[i].ticket == ticket)
         return i;
   return -1;
}

void AddTrack(const ulong ticket, const double entry, const double sl, const double tp1, const double tp2)
{
   int idx = FindTrack(ticket);
   if(idx < 0)
   {
      idx = ArraySize(g_tracks);
      ArrayResize(g_tracks, idx + 1);
   }
   g_tracks[idx].ticket      = ticket;
   g_tracks[idx].entry_price = entry;
   g_tracks[idx].initial_sl  = sl;
   g_tracks[idx].tp1_price   = tp1;
   g_tracks[idx].tp2_price   = tp2;
   g_tracks[idx].tp1_done    = false;
}

void CleanupClosedTracks()
{
   for(int i = ArraySize(g_tracks) - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(g_tracks[i].ticket))
      {
         int last = ArraySize(g_tracks) - 1;
         if(i < last)
            g_tracks[i] = g_tracks[last];
         ArrayResize(g_tracks, last);
      }
   }
}

//==================================================
// RISK & PROP-FIRM GUARDS
//==================================================

double NormalizeLot(const double raw_lot)
{
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double vstep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(vstep <= 0.0) vstep = 0.01;

   double clamped = MathMax(vmin, MathMin(MathMin(vmax, InpMaxLotSize), raw_lot));
   double steps   = MathFloor(clamped / vstep);
   double norm    = steps * vstep;
   if(norm < vmin) norm = vmin;
   return NormalizeDouble(norm, 2);
}

double CalculateRiskLot(const double sl_distance)
{
   double bal        = (InpUseFixedInitialRisk && g_peak_equity > 0.0
                        ? g_peak_equity
                        : AccountInfoDouble(ACCOUNT_BALANCE));
   double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   if(bal <= 0.0 || sl_distance <= 0.0 || tick_size <= 0.0 || tick_value <= 0.0)
      return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   double eff_risk_pct = InpRiskPerTradePct;

   // 1. Institutional Anti-Blowup Scaling below Initial Balance:
   //    -3.0% below initial -> 50% risk | -5.0% below initial -> 30% risk
   //    Prevents ever hitting -8% / -10% Prop-Firm failure during multi-year cold streaks!
   if(InpUseAntiBlowupScaling && g_peak_equity > 0.0)
   {
      double cur_eq       = AccountInfoDouble(ACCOUNT_EQUITY);
      double static_dd_pc = ((g_peak_equity - cur_eq) / g_peak_equity) * 100.0;
      if(static_dd_pc >= 5.0)
         eff_risk_pct *= 0.30;
      else if(static_dd_pc >= 3.0)
         eff_risk_pct *= 0.50;
   }

   // 2. Optional Consecutive-Loss Risk Scaling
   if(InpConsecLossReduceAt > 0 && g_consec_losses >= InpConsecLossReduceAt)
   {
      double mult = (g_consec_losses >= InpConsecLossReduceAt + 1 ? MathMin(0.35, InpConsecLossRiskMult) : InpConsecLossRiskMult);
      eff_risk_pct *= mult;
   }

   double risk_money   = bal * (eff_risk_pct / 100.0);
   double loss_per_lot = (sl_distance / tick_size) * tick_value;
   if(loss_per_lot <= 0.0)
      return SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);

   return NormalizeLot(risk_money / loss_per_lot);
}

int CountOpenMagicPositions()
{
   int cnt = 0;
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      cnt++;
   }
   return cnt;
}

void CloseAllMagicPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      g_trade.PositionClose(ticket);
   }
}

bool IsWithinSession()
{
   if(!InpUseSessionFilter)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(InpSkipLunchHour && dt.hour == InpLunchHour)
      return false;
   if(InpSessionStartHour <= InpSessionEndHour)
      return (dt.hour >= InpSessionStartHour && dt.hour < InpSessionEndHour);
   return (dt.hour >= InpSessionStartHour || dt.hour < InpSessionEndHour);
}

bool UpdatePropRiskGuards()
{
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);

   if(g_peak_equity <= 0.0)
      g_peak_equity = bal;

   // Monthly Reset & Monthly Loss Circuit Breaker (NEVER bleed -9% in a choppy month!)
   MqlDateTime now_dt;
   TimeToStruct(TimeCurrent(), now_dt);
   int cur_month_key = now_dt.year * 100 + now_dt.mon;
   if(cur_month_key != g_month_key)
   {
      g_month_key          = cur_month_key;
      g_month_start_equity = MathMax(bal, eq);
      g_month_halted       = false;
      g_consec_losses      = 0;
   }

   datetime today = iTime(_Symbol, PERIOD_D1, 0);
   if(today > 0 && today != g_day_time)
   {
      g_day_time         = today;
      g_day_start_equity = MathMax(bal, eq);
      g_trades_today     = 0;
      g_day_halted       = false;
   }

   // 1. Static Prop-Firm Max Total Loss Guard (FTMO standard: measured from Initial Balance)
   if(InpMaxTotalDDPct > 0.0 && g_peak_equity > 0.0 && !g_total_dd_halted)
   {
      double static_dd_pct = ((g_peak_equity - eq) / g_peak_equity) * 100.0;
      if(static_dd_pct >= InpMaxTotalDDPct)
      {
         PrintFormat("[PropFirmSniper] MAX STATIC DD HIT (%.2f%% below initial) -> Closing all & halting.", static_dd_pct);
         CloseAllMagicPositions();
         g_total_dd_halted = true;
         return false;
      }
   }

   if(g_total_dd_halted)
      return false;

   // 2. Monthly Loss Guard (Soft pause for new trades at -InpMonthlyLossLimitPct; NEVER force-close an open trade with a valid SL!)
   if(InpMonthlyLossLimitPct > 0.0 && g_month_start_equity > 0.0 && !g_month_halted)
   {
      double base_ref  = (InpUseFixedInitialRisk && g_peak_equity > 0.0 ? g_peak_equity : g_month_start_equity);
      double month_pct = ((bal - g_month_start_equity) / base_ref) * 100.0;
      if(month_pct <= -InpMonthlyLossLimitPct)
      {
         PrintFormat("[PropFirmSniper] MONTHLY LOSS CAP HIT (%.2f%%) -> Pausing new trades until next month.", month_pct);
         g_month_halted = true;
         return false;
      }
   }

   if(g_month_halted)
      return false;

   // 3. Daily Loss & Daily Profit Target Guard
   if(g_day_start_equity > 0.0 && !g_day_halted)
   {
      double base_ref    = (InpUseFixedInitialRisk && g_peak_equity > 0.0 ? g_peak_equity : g_day_start_equity);
      double daily_eq    = ((eq  - g_day_start_equity) / base_ref) * 100.0;
      double daily_bal   = ((bal - g_day_start_equity) / base_ref) * 100.0;

      // Hard emergency kill-switch at -4.2% floating equity (strictly protects FTMO 5% daily rule!)
      if(daily_eq <= -4.20)
      {
         PrintFormat("[PropFirmSniper] EMERGENCY DAILY EQUITY SHIELD (%.2f%%) -> Closing all & halting today.", daily_eq);
         CloseAllMagicPositions();
         g_day_halted = true;
         return false;
      }

      // Soft daily pause on closed balance loss -> stop opening new trades today
      if(InpDailyLossLimitPct > 0.0 && daily_bal <= -InpDailyLossLimitPct)
      {
         PrintFormat("[PropFirmSniper] DAILY LOSS LIMIT HIT (%.2f%%) -> No more new trades today.", daily_bal);
         g_day_halted = true;
         return false;
      }

      if(InpDailyProfitTargetPct > 0.0 && daily_bal >= InpDailyProfitTargetPct)
      {
         PrintFormat("[PropFirmSniper] DAILY PROFIT TARGET HIT (+%.2f%%) -> Locking profit & halting today.", daily_bal);
         g_day_halted = true;
         return false;
      }
   }

   return (!g_day_halted);
}

//==================================================
// TOP-DOWN INSTITUTIONAL ANALYSIS:
// D1 RANGE + ASIAN LIQUIDITY + H4/H1 STRUCTURE
//==================================================

bool GetD1AndAsianLevels(double &pdh, double &pdl, double &pdm, double &asian_h, double &asian_l)
{
   MqlRates d1[2];
   if(CopyRates(_Symbol, PERIOD_D1, 0, 2, d1) != 2)
      return false;

   // index 0 = previous completed day, index 1 = today
   pdh = d1[0].high;
   pdl = d1[0].low;
   pdm = (pdh + pdl) * 0.5;

   asian_h = 0.0;
   asian_l = 0.0;
   datetime today_start = d1[1].time;

   MqlRates h1[];
   ArraySetAsSeries(h1, true);
   int copied = CopyRates(_Symbol, PERIOD_H1, 0, 24, h1);
   for(int i = 0; i < copied; i++)
   {
      if(h1[i].time < today_start) break;
      MqlDateTime dt;
      TimeToStruct(h1[i].time, dt);
      if(dt.hour >= InpAsianStartHour && dt.hour < InpAsianEndHour)
      {
         if(asian_h == 0.0 || h1[i].high > asian_h) asian_h = h1[i].high;
         if(asian_l == 0.0 || h1[i].low  < asian_l) asian_l = h1[i].low;
      }
   }

   return (pdh > pdl);
}

bool GetH4DealingRange(double &range_high, double &range_low)
{
   MqlRates h4[];
   ArraySetAsSeries(h4, true);
   int copied = CopyRates(_Symbol, PERIOD_H4, 0, 12, h4); // 48-hour swing dealing range
   if(copied < 6)
      return false;

   range_high = h4[0].high;
   range_low  = h4[0].low;
   for(int i = 1; i < copied; i++)
   {
      if(h4[i].high > range_high) range_high = h4[i].high;
      if(h4[i].low  < range_low)  range_low  = h4[i].low;
   }
   return (range_high > range_low);
}

ENUM_BIAS GetInstitutionalBias()
{
   double h1_ef[2], h1_es[2], h1_em[1], h1_adx[1], h1_dip[1], h1_dim[1];
   if(CopyBuffer(g_h1_ema_fast,  0, 1, 2, h1_ef)  != 2 ||
      CopyBuffer(g_h1_ema_slow,  0, 1, 2, h1_es)  != 2 ||
      CopyBuffer(g_h1_ema_macro, 0, 1, 1, h1_em)  != 1 ||
      CopyBuffer(g_h1_adx,       0, 1, 1, h1_adx) != 1 ||
      CopyBuffer(g_h1_adx,       1, 1, 1, h1_dip) != 1 ||
      CopyBuffer(g_h1_adx,       2, 1, 1, h1_dim) != 1)
      return BIAS_NONE;

   double h1_close = iClose(_Symbol, PERIOD_H1, 1);
   if(h1_close <= 0.0 || h1_adx[0] < InpH1MinADX)
      return BIAS_NONE;

   bool h1_bull = (h1_close > h1_es[1] && h1_ef[1] > h1_es[1] && h1_ef[1] >= h1_ef[0]);
   bool h1_bear = (h1_close < h1_es[1] && h1_ef[1] < h1_es[1] && h1_ef[1] <= h1_ef[0]);

   if(InpRequireH1EMA200)
   {
      if(h1_bull && !(h1_close > h1_em[0] && h1_es[1] > h1_em[0])) h1_bull = false;
      if(h1_bear && !(h1_close < h1_em[0] && h1_es[1] < h1_em[0])) h1_bear = false;
   }

   if(InpRequireH1DI)
   {
      if(h1_bull && !(h1_dip[0] > h1_dim[0])) h1_bull = false;
      if(h1_bear && !(h1_dim[0] > h1_dip[0])) h1_bear = false;
   }

   if(!h1_bull && !h1_bear)
      return BIAS_NONE;

   if(InpRequireH4Alignment)
   {
      double h4_ef[1], h4_es[1];
      if(CopyBuffer(g_h4_ema_fast, 0, 1, 1, h4_ef) != 1 ||
         CopyBuffer(g_h4_ema_slow, 0, 1, 1, h4_es) != 1)
         return BIAS_NONE;

      double h4_close = iClose(_Symbol, PERIOD_H4, 1);
      if(h1_bull && !(h4_ef[0] > h4_es[0] && h4_close > h4_es[0]))
         return BIAS_NONE;
      if(h1_bear && !(h4_ef[0] < h4_es[0] && h4_close < h4_es[0]))
         return BIAS_NONE;

      if(InpH4MinADX > 0.0)
      {
         double h4_adx[1];
         if(CopyBuffer(g_h4_adx, 0, 1, 1, h4_adx) != 1 || h4_adx[0] < InpH4MinADX)
            return BIAS_NONE;
      }
   }

   return (h1_bull ? BIAS_BULL : BIAS_BEAR);
}

// Find a REAL structural liquidity target (PDH/PDL, Asian H/L, H1/H4 major swing S/R)
// that satisfies >= InpMinStructuralRR (2.0R) and <= InpMaxStructuralRR.
// If price is breaking into fresh territory ("Clear Sky" - e.g. Gold ATH trend) with NO
// obstructing major S/R ahead, project a D1 Range / H1 Swing Fib Measured Move >= 2.0R!
bool FindStructuralTarget(const ENUM_BIAS bias,
                          const double entry,
                          const double sl_dist,
                          const double pdh,
                          const double pdl,
                          const double asian_h,
                          const double asian_l,
                          const double atr_buf,
                          double &best_tp2)
{
   best_tp2 = 0.0;
   double min_dist = sl_dist * InpMinStructuralRR;
   double max_dist = sl_dist * InpMaxStructuralRR;

   double candidates[];
   ArrayResize(candidates, 0);

   // 1. D1 PDH / PDL & Asian High / Low
   if(bias == BIAS_BULL)
   {
      if(pdh > entry)     { int n = ArraySize(candidates); ArrayResize(candidates, n+1); candidates[n] = pdh - atr_buf; }
      if(asian_h > entry) { int n = ArraySize(candidates); ArrayResize(candidates, n+1); candidates[n] = asian_h - atr_buf; }
   }
   else
   {
      if(pdl > 0 && pdl < entry)         { int n = ArraySize(candidates); ArrayResize(candidates, n+1); candidates[n] = pdl + atr_buf; }
      if(asian_l > 0 && asian_l < entry) { int n = ArraySize(candidates); ArrayResize(candidates, n+1); candidates[n] = asian_l + atr_buf; }
   }

   // 2. H1 & H4 Swing Highs / Lows
   ENUM_TIMEFRAMES tfs[2] = { PERIOD_H1, PERIOD_H4 };
   for(int t = 0; t < 2; t++)
   {
      MqlRates r[];
      ArraySetAsSeries(r, true);
      int copied = CopyRates(_Symbol, tfs[t], 1, 48, r);
      for(int i = 2; i < copied - 2; i++)
      {
         if(bias == BIAS_BULL)
         {
            bool sh = (r[i].high >= r[i-1].high && r[i].high >= r[i-2].high &&
                       r[i].high >= r[i+1].high && r[i].high >= r[i+2].high);
            if(sh && r[i].high > entry)
            {
               int n = ArraySize(candidates); ArrayResize(candidates, n+1);
               candidates[n] = r[i].high - atr_buf;
            }
         }
         else
         {
            bool sl = (r[i].low <= r[i-1].low && r[i].low <= r[i-2].low &&
                       r[i].low <= r[i+1].low && r[i].low <= r[i+2].low);
            if(sl && r[i].low < entry)
            {
               int n = ArraySize(candidates); ArrayResize(candidates, n+1);
               candidates[n] = r[i].low + atr_buf;
            }
         }
      }
   }

   // 3. Select nearest real structural S/R target in [2.0R, MaxRR]
   double best_dist = 0.0;
   bool   has_obstructing_sr = false;
   for(int i = 0; i < ArraySize(candidates); i++)
   {
      double d = (bias == BIAS_BULL ? candidates[i] - entry : entry - candidates[i]);
      if(d > sl_dist * 0.50 && d < min_dist)
         has_obstructing_sr = true; // There is a major S/R wall BEFORE 2.0R!
      if(d >= min_dist && d <= max_dist)
      {
         if(best_dist == 0.0 || d < best_dist)
         {
            best_dist = d;
            best_tp2  = candidates[i];
         }
      }
   }

   if(best_tp2 > 0.0 && best_dist >= min_dist)
      return true;

   // 4. Clear-Sky Trend Breakout: if NO obstructing S/R wall sits before 2.0R,
   // project D1 Range Expansion (PDH + 0.5*D1Range / 1.0*D1Range) or 2.2R-2.5R Fib Measured Move
   if(InpAllowClearSkyTarget && !has_obstructing_sr)
   {
      double d1_range = pdh - pdl;
      if(d1_range > 0.0)
      {
         double proj1 = (bias == BIAS_BULL ? pdh + d1_range * 0.50 : pdl - d1_range * 0.50);
         double proj2 = (bias == BIAS_BULL ? pdh + d1_range * 1.00 : pdl - d1_range * 1.00);
         double d1 = (bias == BIAS_BULL ? proj1 - entry : entry - proj1);
         double d2 = (bias == BIAS_BULL ? proj2 - entry : entry - proj2);

         if(d1 >= min_dist && d1 <= max_dist)
         {
            best_tp2 = proj1;
            return true;
         }
         if(d2 >= min_dist && d2 <= max_dist)
         {
            best_tp2 = proj2;
            return true;
         }
      }

      // Fallback clean structural measured move in clear-sky trend (2.2R)
      double clear_rr = MathMin(InpMaxStructuralRR, MathMax(InpMinStructuralRR, 2.20));
      best_tp2 = (bias == BIAS_BULL ? entry + sl_dist * clear_rr : entry - sl_dist * clear_rr);
      return true;
   }

   return false;
}

//==================================================
// INSTITUTIONAL VALUE-PULLBACK ENTRY + >=2.0R STRUCTURAL TP
//==================================================

bool CheckSniperM5Entry(const ENUM_BIAS bias,
                        const double pdh,
                        const double pdl,
                        const double pdm,
                        const double asian_h,
                        const double asian_l,
                        const double h4_high,
                        const double h4_low,
                        double &out_sl,
                        double &out_tp1,
                        double &out_tp2)
{
   out_sl = 0.0; out_tp1 = 0.0; out_tp2 = 0.0;

   double e_ema20[1], e_ema50[1], e_atr[1];
   if(CopyBuffer(g_entry_ema20, 0, 1, 1, e_ema20) != 1 ||
      CopyBuffer(g_entry_ema50, 0, 1, 1, e_ema50) != 1 ||
      CopyBuffer(g_entry_atr,   0, 1, 1, e_atr)   != 1)
      return false;

   double atr = e_atr[0];
   if(atr <= 0.0) return false;

   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spread = ask - bid;
   int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   if(InpMaxSpreadATRFrac > 0.0 && spread > atr * InpMaxSpreadATRFrac)
      return false;

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int lookback = MathMax(8, InpSRSwingLookback);
   if(CopyRates(_Symbol, InpEntryTF, 1, lookback + 3, r) < lookback + 1)
      return false;

   // r[0] = last closed bar (shift 1), r[1] = prior closed bar (shift 2)
   double c1 = r[0].close, o1 = r[0].open, h1 = r[0].high, l1 = r[0].low;
   double c2 = r[1].close, o2 = r[1].open, h2 = r[1].high, l2 = r[1].low;
   double rng1 = h1 - l1;
   if(rng1 <= 0.0) return false;
   double body1 = MathAbs(c1 - o1);

   if(bias == BIAS_BULL)
   {
      // Value-Pullback Zone: pulled back into EntryTF EMA20 while holding above EntryTF EMA50
      // (NEVER chase extended spikes, NEVER catch falling knives below EMA50!)
      bool in_pullback_zone =
         (l1 <= e_ema20[0] + atr * 0.20) &&
         (c1 >= e_ema50[0] - atr * 0.50);

      if(!in_pullback_zone)
         return false;

      // Institutional Price Action: Engulfing OR Clean Pin Bar (1.8x wick) OR Pullback Breakout
      bool bull_engulf = (c2 < o2 && c1 > o1 && o1 <= c2 && c1 >= o2);
      double lower_wick = MathMin(o1, c1) - l1;
      double upper_wick = h1 - MathMax(o1, c1);
      bool bull_pin    = (body1 > 0.0 && lower_wick >= body1 * 1.8 && upper_wick <= body1 * 1.2 && c1 > l1 + rng1 * 0.60);
      bool bull_break  = (InpUsePullbackBreak && c2 < o2 && c1 > o1 && c1 > h2 && body1 >= rng1 * 0.50);

      if(!bull_engulf && !bull_pin && !bull_break)
         return false;

      // Structural Swing Low SL
      double swing_low = r[0].low;
      for(int i = 1; i < lookback; i++)
         if(r[i].low < swing_low) swing_low = r[i].low;

      double entry   = ask;
      double sl      = NormalizeDouble(swing_low - atr * InpSLBufferATR, digits);
      double sl_dist = entry - sl;

      if(sl_dist < atr * InpMinSL_ATR || sl_dist > atr * InpMaxSL_ATR)
         return false;

      // MANDATORY: Real Structural TP2 >= 2.0R!
      double tp2 = 0.0;
      if(!FindStructuralTarget(BIAS_BULL, entry, sl_dist, pdh, pdl, asian_h, asian_l, atr * 0.15, tp2))
         return false;

      tp2 = NormalizeDouble(tp2, digits);
      double tp1 = NormalizeDouble(entry + (tp2 - entry) * InpTP1FractionOfTP2, digits);

      double min_stop = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
      if(entry - sl <= min_stop || tp2 - entry <= min_stop)
         return false;

      out_sl  = sl;
      out_tp1 = tp1;
      out_tp2 = tp2;
      return true;
   }
   else if(bias == BIAS_BEAR)
   {
      bool in_pullback_zone =
         (h1 >= e_ema20[0] - atr * 0.20) &&
         (c1 <= e_ema50[0] + atr * 0.50);

      if(!in_pullback_zone)
         return false;

      bool bear_engulf = (c2 > o2 && c1 < o1 && o1 >= c2 && c1 <= o2);
      double upper_wick = h1 - MathMax(o1, c1);
      double lower_wick = MathMin(o1, c1) - l1;
      bool bear_pin    = (body1 > 0.0 && upper_wick >= body1 * 1.8 && lower_wick <= body1 * 1.2 && c1 < l1 + rng1 * 0.40);
      bool bear_break  = (InpUsePullbackBreak && c2 > o2 && c1 < o1 && c1 < l2 && body1 >= rng1 * 0.50);

      if(!bear_engulf && !bear_pin && !bear_break)
         return false;

      double swing_high = r[0].high;
      for(int i = 1; i < lookback; i++)
         if(r[i].high > swing_high) swing_high = r[i].high;

      double entry   = bid;
      double sl      = NormalizeDouble(swing_high + atr * InpSLBufferATR, digits);
      double sl_dist = sl - entry;

      if(sl_dist < atr * InpMinSL_ATR || sl_dist > atr * InpMaxSL_ATR)
         return false;

      // MANDATORY: Real Structural TP2 >= 2.0R!
      double tp2 = 0.0;
      if(!FindStructuralTarget(BIAS_BEAR, entry, sl_dist, pdh, pdl, asian_h, asian_l, atr * 0.15, tp2))
         return false;

      tp2 = NormalizeDouble(tp2, digits);
      double tp1 = NormalizeDouble(entry - (entry - tp2) * InpTP1FractionOfTP2, digits);

      double min_stop = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
      if(sl - entry <= min_stop || entry - tp2 <= min_stop)
         return false;

      out_sl  = sl;
      out_tp1 = tp1;
      out_tp2 = tp2;
      return true;
   }

   return false;
}

//==================================================
// 2-STAGE TP MANAGEMENT (PARTIAL CLOSE AT TP1 + MOVE SL TO ENTRY+)
//==================================================

void ManageOpenPositionsTP1AndBE()
{
   CleanupClosedTracks();

   double m5_atr[1];
   double atr    = (CopyBuffer(g_entry_atr, 0, 1, 1, m5_atr) == 1 && m5_atr[0] > 0.0 ? m5_atr[0] : 0.0);
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask    = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   int    digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point  = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double vmin   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vstep  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(vstep <= 0.0) vstep = 0.01;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;

      int idx = FindTrack(ticket);
      if(idx < 0 || g_tracks[idx].tp1_done)
         continue;

      ENUM_POSITION_TYPE ptype = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double open_p = g_tracks[idx].entry_price;
      double tp1_p  = g_tracks[idx].tp1_price;
      double tp2_p  = PositionGetDouble(POSITION_TP);
      double cur_sl = PositionGetDouble(POSITION_SL);
      double vol    = PositionGetDouble(POSITION_VOLUME);

      bool hit_tp1 = (ptype == POSITION_TYPE_BUY  && bid >= tp1_p) ||
                     (ptype == POSITION_TYPE_SELL && ask <= tp1_p);

      if(!hit_tp1)
         continue;

      // 1. Partial close InpTP1ClosePct% at TP1
      if(InpTP1ClosePct > 0.0)
      {
         double raw_close = vol * (InpTP1ClosePct / 100.0);
         double close_vol = NormalizeDouble(MathFloor(raw_close / vstep) * vstep, 2);

         if(close_vol >= vmin && (vol - close_vol) >= vmin - 1e-8)
         {
            if(g_trade.PositionClosePartial(ticket, close_vol))
            {
               PrintFormat(
                  "[PropFirmSniper] TP1 HIT -> Partial closed %.2f/%.2f",
                  close_vol, vol
               );
            }
         }
      }

      // 2. Move SL of remaining runner to Entry + BE buffer if enabled
      if(InpMoveSLToBEAtTP1)
      {
         double be_buf = (atr > 0.0 ? atr * InpBEBufferATR : 10 * point);
         double new_sl = (ptype == POSITION_TYPE_BUY
                          ? NormalizeDouble(open_p + be_buf, digits)
                          : NormalizeDouble(open_p - be_buf, digits));

         bool sl_improves = (ptype == POSITION_TYPE_BUY  && (cur_sl <= 0.0 || new_sl > cur_sl + point)) ||
                            (ptype == POSITION_TYPE_SELL && (cur_sl <= 0.0 || new_sl < cur_sl - point));

         if(sl_improves && PositionSelectByTicket(ticket))
            g_trade.PositionModify(ticket, new_sl, tp2_p);
      }

      g_tracks[idx].tp1_done = true;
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

   g_h4_ema_fast  = iMA(_Symbol, PERIOD_H4, InpH1EMAFast,  0, MODE_EMA, PRICE_CLOSE);
   g_h4_ema_slow  = iMA(_Symbol, PERIOD_H4, InpH1EMASlow,  0, MODE_EMA, PRICE_CLOSE);
   g_h4_adx       = iADX(_Symbol, PERIOD_H4, 14);
   g_h1_ema_fast  = iMA(_Symbol, PERIOD_H1, InpH1EMAFast,  0, MODE_EMA, PRICE_CLOSE);
   g_h1_ema_slow  = iMA(_Symbol, PERIOD_H1, InpH1EMASlow,  0, MODE_EMA, PRICE_CLOSE);
   g_h1_ema_macro = iMA(_Symbol, PERIOD_H1, InpH1EMAMacro, 0, MODE_EMA, PRICE_CLOSE);
   g_h1_adx       = iADX(_Symbol, PERIOD_H1, 14);
   g_entry_ema20  = iMA(_Symbol, InpEntryTF, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_entry_ema50  = iMA(_Symbol, InpEntryTF, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_entry_atr    = iATR(_Symbol, InpEntryTF, 14);

   if(g_h4_ema_fast  == INVALID_HANDLE || g_h4_ema_slow == INVALID_HANDLE ||
      g_h4_adx       == INVALID_HANDLE || g_h1_ema_fast == INVALID_HANDLE ||
      g_h1_ema_slow  == INVALID_HANDLE || g_h1_ema_macro == INVALID_HANDLE ||
      g_h1_adx       == INVALID_HANDLE || g_entry_ema20 == INVALID_HANDLE ||
      g_entry_ema50  == INVALID_HANDLE || g_entry_atr   == INVALID_HANDLE)
   {
      Print("[PropFirmSniper] Failed to initialize indicators.");
      return INIT_FAILED;
   }

   g_peak_equity        = AccountInfoDouble(ACCOUNT_EQUITY);
   g_day_start_equity   = g_peak_equity;
   g_month_start_equity = g_peak_equity;
   g_day_time           = 0;
   g_month_key          = 0;
   g_trades_today       = 0;
   g_consec_losses      = 0;
   g_day_halted         = false;
   g_month_halted       = false;
   g_total_dd_halted    = false;
   g_last_m5_bar        = 0;
   g_last_close_time    = 0;
   ArrayResize(g_tracks, 0);

   PrintFormat("[PropFirmSniper] v3.1 Ready on %s | Risk=%.2f%% (FixedInit=%s) | MonthlyCap=%.1f%% | MinRR=%.2fR",
               _Symbol, InpRiskPerTradePct, (InpUseFixedInitialRisk ? "ON" : "OFF"),
               InpMonthlyLossLimitPct, InpMinStructuralRR);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_h4_ema_fast  != INVALID_HANDLE) IndicatorRelease(g_h4_ema_fast);
   if(g_h4_ema_slow  != INVALID_HANDLE) IndicatorRelease(g_h4_ema_slow);
   if(g_h4_adx       != INVALID_HANDLE) IndicatorRelease(g_h4_adx);
   if(g_h1_ema_fast  != INVALID_HANDLE) IndicatorRelease(g_h1_ema_fast);
   if(g_h1_ema_slow  != INVALID_HANDLE) IndicatorRelease(g_h1_ema_slow);
   if(g_h1_ema_macro != INVALID_HANDLE) IndicatorRelease(g_h1_ema_macro);
   if(g_h1_adx       != INVALID_HANDLE) IndicatorRelease(g_h1_adx);
   if(g_entry_ema20  != INVALID_HANDLE) IndicatorRelease(g_entry_ema20);
   if(g_entry_ema50  != INVALID_HANDLE) IndicatorRelease(g_entry_ema50);
   if(g_entry_atr    != INVALID_HANDLE) IndicatorRelease(g_entry_atr);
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
   if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
   {
      g_last_close_time = TimeCurrent();
      double net_pnl = HistoryDealGetDouble(trans.deal, DEAL_PROFIT)
                     + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION)
                     + HistoryDealGetDouble(trans.deal, DEAL_SWAP);
      if(net_pnl > 0.0)
         g_consec_losses = 0;
      else if(net_pnl < 0.0)
         g_consec_losses++;
   }
}

void OnTick()
{
   // 1. Prop-Firm Risk Shield (checks hard DD/daily emergency kill-switch + soft new-entry pause)
   bool can_open_new = UpdatePropRiskGuards();

   // 2. Always manage TP1 Partial Close + Move SL to Breakeven for any open position
   ManageOpenPositionsTP1AndBE();

   if(!can_open_new)
      return;

   // 3. Evaluate sniper setup once per closed EntryTF candle
   datetime m5_bar = iTime(_Symbol, InpEntryTF, 0);
   if(m5_bar <= 0 || m5_bar == g_last_m5_bar)
      return;
   g_last_m5_bar = m5_bar;

   if(!IsWithinSession())
      return;

   if(InpMaxTradesPerDay > 0 && g_trades_today >= InpMaxTradesPerDay)
      return;

   if(CountOpenMagicPositions() >= InpMaxOpenTrades)
      return;

   if(InpCooldownBars > 0 && g_last_close_time > 0 &&
      (TimeCurrent() - g_last_close_time) < (long)InpCooldownBars * PeriodSeconds(InpEntryTF))
      return;

   // 4. Institutional Top-Down Pipeline: D1/Asian Liquidity + H4/H1 Bias + H4 Dealing Range + M5 Sniper >= 2.0R
   double pdh = 0.0, pdl = 0.0, pdm = 0.0, asian_h = 0.0, asian_l = 0.0;
   if(!GetD1AndAsianLevels(pdh, pdl, pdm, asian_h, asian_l))
      return;

   double h4_high = 0.0, h4_low = 0.0;
   if(!GetH4DealingRange(h4_high, h4_low))
      return;

   ENUM_BIAS bias = GetInstitutionalBias();
   if(bias == BIAS_NONE)
      return;

   double sl = 0.0, tp1 = 0.0, tp2 = 0.0;
   if(!CheckSniperM5Entry(bias, pdh, pdl, pdm, asian_h, asian_l, h4_high, h4_low, sl, tp1, tp2))
      return;

   double entry_price = (bias == BIAS_BULL
                         ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                         : SymbolInfoDouble(_Symbol, SYMBOL_BID));
   double sl_dist = MathAbs(entry_price - sl);
   double rr      = MathAbs(tp2 - entry_price) / sl_dist;
   double lot     = CalculateRiskLot(sl_dist);

   string comment = StringFormat("PROP_%s_%.1fR", (bias == BIAS_BULL ? "BUY" : "SELL"), rr);
   bool ok = (bias == BIAS_BULL
              ? g_trade.Buy(lot, _Symbol, 0.0, sl, tp2, comment)
              : g_trade.Sell(lot, _Symbol, 0.0, sl, tp2, comment));

   if(ok)
   {
      g_trades_today++;
      ulong deal_ticket = g_trade.ResultDeal();
      ulong pos_ticket  = 0;
      if(deal_ticket > 0 && HistoryDealSelect(deal_ticket))
         pos_ticket = (ulong)HistoryDealGetInteger(deal_ticket, DEAL_POSITION_ID);

      if(pos_ticket == 0)
      {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong t = PositionGetTicket(i);
            if(t > 0 && PositionSelectByTicket(t) &&
               PositionGetString(POSITION_SYMBOL) == _Symbol &&
               (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
            {
               pos_ticket = t;
               break;
            }
         }
      }

      if(pos_ticket > 0)
         AddTrack(pos_ticket, entry_price, sl, tp1, tp2);
   }
}
