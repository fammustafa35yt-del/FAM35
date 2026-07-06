//+------------------------------------------------------------------+
//|                                                    FX.FAMPRO.mq5 |
//|  FX.FAMPRO - Gold Elliott-Wave AI trading robot for MT5          |
//|                                                                  |
//|  - Works on every gold symbol variant (XAUUSD, GOLD, XAUEUR...)  |
//|    and on every timeframe (analysis runs on the chart TF with    |
//|    automatic higher-timeframe confirmation).                     |
//|  - Elliott Wave engine: wave-2 / wave-4 / ABC-end setups with    |
//|    Fibonacci validation. No random entries: a confluence score   |
//|    (wave + trend + HTF + ADX + RSI) must pass a threshold.       |
//|  - Fixed 1:3 risk-reward. Partial profits at +1R and +2R, final  |
//|    third runs to +3R. Breakeven + ATR trailing stop.             |
//|  - Closes positions when the market direction flips.             |
//|  - Money management: risk % per trade, daily loss circuit        |
//|    breaker, spread & position-count guards.                      |
//|  - Optional AI advisor (Claude API) that approves/rejects each   |
//|    candidate trade.                                              |
//|  - On-chart dashboard with live control buttons:                 |
//|    power, scalp/swing mode, buy/sell/both direction.             |
//+------------------------------------------------------------------+
#property copyright   "FX.FAMPRO"
#property link        "https://github.com/fammustafa35yt-del/FAM35"
#property version     "1.00"
#property description "FX.FAMPRO - Gold Elliott-Wave AI trading robot"
#property description "Wave 2/4/ABC entries, 1:3 RR with staged partials,"
#property description "trailing stop, AI trade filter and control dashboard."

#include "Common.mqh"
#include "TrendEngine.mqh"
#include "WaveEngine.mqh"
#include "SignalEngine.mqh"
#include "RiskManager.mqh"
#include "TradeManager.mqh"
#include "AIAdvisor.mqh"
#include "Dashboard.mqh"

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "=== General ==="
input ulong               InpMagic            = 353535;         // Magic number
input bool                InpEnabled          = true;           // Bot enabled at start
input ENUM_FP_TRADE_MODE  InpTradeMode        = FP_MODE_SWING;  // Trading mode (scalp/swing)
input ENUM_FP_DIRECTION   InpDirection        = FP_DIR_BOTH;    // Allowed direction
input bool                InpAllowNonGold     = false;          // Allow attaching to non-gold symbols

input group "=== Money management ==="
input double              InpRiskPercent      = 1.0;            // Risk per trade (% of equity)
input double              InpFixedLot         = 0.0;            // Fixed lot (0 = use risk %)
input double              InpMaxDailyLossPct  = 4.0;            // Max daily loss % (0 = off)
input int                 InpMaxOpenTrades    = 1;              // Max simultaneous positions
input int                 InpMaxSpreadPoints  = 450;            // Max spread in points (0 = off)

input group "=== Strategy ==="
input double              InpMinSignalScore   = 62.0;           // Minimum confluence score (0-100)
input double              InpRiskReward       = 3.0;            // Risk:Reward (3.0 = 1:3)
input bool                InpUseHtfConfirm    = true;           // Use higher timeframe confirmation
input int                 InpEmaFastPeriod    = 20;             // Fast EMA period
input int                 InpEmaSlowPeriod    = 50;             // Slow EMA period
input int                 InpAdxPeriod        = 14;             // ADX period
input double              InpAdxStrong        = 22.0;           // ADX strong-trend threshold
input int                 InpAtrPeriod        = 14;             // ATR period
input int                 InpRsiPeriod        = 14;             // RSI period

input group "=== Wave engine ==="
input int                 InpScalpPivotDepth  = 5;              // Scalp: pivot depth (bars)
input int                 InpSwingPivotDepth  = 9;              // Swing: pivot depth (bars)
input double              InpScalpMinSwingAtr = 0.8;            // Scalp: min swing size (x ATR)
input double              InpSwingMinSwingAtr = 1.5;            // Swing: min swing size (x ATR)
input int                 InpWaveScanBars     = 400;            // Bars scanned for swings

input group "=== Trade management (1:3 plan) ==="
input bool                InpUsePartials      = true;           // Partial close at +1R and +2R
input double              InpBeBufferPoints   = 30;             // Breakeven buffer (points)
input double              InpScalpSlAtrMult   = 1.2;            // Scalp: SL distance (x ATR)
input double              InpSwingSlBufAtr    = 0.4;            // Swing: SL buffer past invalidation (x ATR)
input double              InpTrailAtrMult     = 1.8;            // Trailing stop distance (x ATR)
input bool                InpCloseOnTrendFlip = true;           // Close trade when trend flips
input int                 InpSlippagePoints   = 30;             // Max slippage (points)

input group "=== Trading hours (server time) ==="
input bool                InpUseTimeFilter    = false;          // Enable time window
input int                 InpStartHour        = 1;              // Session start hour
input int                 InpStartMinute      = 0;              // Session start minute
input int                 InpEndHour          = 23;             // Session end hour
input int                 InpEndMinute        = 0;              // Session end minute
input bool                InpTradeMonday      = true;           // Trade Monday
input bool                InpTradeTuesday     = true;           // Trade Tuesday
input bool                InpTradeWednesday   = true;           // Trade Wednesday
input bool                InpTradeThursday    = true;           // Trade Thursday
input bool                InpTradeFriday      = true;           // Trade Friday
input bool                InpCloseOutsideHours= false;          // Close positions outside window

input group "=== AI advisor (Claude API) ==="
input bool                InpUseAI            = false;          // Enable AI trade filter
input string              InpAIEndpoint       = "https://api.anthropic.com/v1/messages"; // API endpoint
input string              InpAIKey            = "";             // API key
input string              InpAIModel          = "claude-opus-4-8"; // Model id
input int                 InpAIMinConfidence  = 60;             // Min AI confidence to trade (0-100)
input ENUM_FP_AI_MODE     InpAIMode           = FP_AI_ADVISORY; // Behavior when AI unreachable
input int                 InpAITimeoutMs      = 15000;          // Request timeout (ms)

input group "=== Dashboard ==="
input bool                InpShowDashboard    = true;           // Show dashboard
input int                 InpDashX            = 10;             // Panel X
input int                 InpDashY            = 20;             // Panel Y
input int                 InpDashFontSize     = 9;              // Panel font size

//+------------------------------------------------------------------+
//| Globals                                                          |
//+------------------------------------------------------------------+
CTrendEngine   g_trend;
CWaveEngine    g_wave;
CSignalEngine  g_signal;
CRiskManager   g_risk;
CTradeManager  g_trades;
CAIAdvisor     g_ai;
CDashboard     g_dash;

// runtime copies of the user-controllable switches
bool               g_enabled;
ENUM_FP_TRADE_MODE g_mode;
ENUM_FP_DIRECTION  g_direction;

datetime           g_lastBarTime = 0;
int                g_timerTicks  = 0;
string             g_blockReason = "";

//+------------------------------------------------------------------+
//| Apply wave-engine parameters for the active mode                 |
//+------------------------------------------------------------------+
void ApplyModeParams(void)
  {
   if(g_mode == FP_MODE_SCALP)
      g_wave.SetDepth(InpScalpPivotDepth, InpScalpMinSwingAtr);
   else
      g_wave.SetDepth(InpSwingPivotDepth, InpSwingMinSwingAtr);
  }

//+------------------------------------------------------------------+
//| Is the current server time inside the allowed session?           |
//+------------------------------------------------------------------+
bool TradingTimeOk(void)
  {
   if(!InpUseTimeFilter)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);

   bool dayOk;
   switch(dt.day_of_week)
     {
      case 1:  dayOk = InpTradeMonday;    break;
      case 2:  dayOk = InpTradeTuesday;   break;
      case 3:  dayOk = InpTradeWednesday; break;
      case 4:  dayOk = InpTradeThursday;  break;
      case 5:  dayOk = InpTradeFriday;    break;
      default: dayOk = false;             break;   // weekend
     }
   if(!dayOk)
      return false;

   int now   = dt.hour * 60 + dt.min;
   int start = InpStartHour * 60 + InpStartMinute;
   int end   = InpEndHour * 60 + InpEndMinute;
   if(start == end)
      return true;
   if(start < end)
      return (now >= start && now < end);
   return (now >= start || now < end);   // window crosses midnight
  }

//+------------------------------------------------------------------+
//| Market snapshot sent to the AI advisor                           |
//+------------------------------------------------------------------+
string BuildMarketSummary(const SSignal &sig)
  {
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   SWaveResult wr = g_wave.LastResult();
   SBotStats st;
   g_risk.GetStats(st);

   string s = "Proposed " + (sig.direction > 0 ? "BUY" : "SELL") + " on " + _Symbol +
              " " + FpTimeframeName((ENUM_TIMEFRAMES)_Period) +
              " (mode " + (g_mode == FP_MODE_SCALP ? "scalp" : "swing") + "). ";
   s += "Entry " + DoubleToString(sig.entry, digits) +
        ", SL " + DoubleToString(sig.sl, digits) +
        ", TP " + DoubleToString(sig.tp, digits) +
        " (RR 1:" + DoubleToString(InpRiskReward, 1) + "). ";
   s += "Elliott setup: " + wr.text +
        ", pattern quality " + DoubleToString(wr.quality, 0) +
        ", confluence score " + DoubleToString(sig.score, 0) +
        ", fib target " + DoubleToString(wr.target, digits) +
        ", invalidation " + DoubleToString(wr.invalidation, digits) + ". ";
   s += "Trend: chart TF " + (g_trend.Direction() > 0 ? "up" : g_trend.Direction() < 0 ? "down" : "range") +
        ", HTF(" + FpTimeframeName(g_trend.Htf()) + ") " +
        (g_trend.HtfDirection() > 0 ? "up" : g_trend.HtfDirection() < 0 ? "down" : "range") +
        ", ADX " + DoubleToString(g_trend.Adx(), 1) +
        ", RSI " + DoubleToString(g_trend.Rsi(), 1) +
        ", ATR " + DoubleToString(g_trend.Atr(), digits) +
        ", spread " + IntegerToString((int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD)) + " pts. ";

   s += "Last 8 closed candles (old->new O/H/L/C): ";
   for(int k = 8; k >= 1; k--)
     {
      s += DoubleToString(iOpen(_Symbol, _Period, k), digits) + "/" +
           DoubleToString(iHigh(_Symbol, _Period, k), digits) + "/" +
           DoubleToString(iLow(_Symbol, _Period, k), digits) + "/" +
           DoubleToString(iClose(_Symbol, _Period, k), digits);
      s += (k > 1 ? "; " : ". ");
     }

   s += "Bot record: " + IntegerToString(st.total) + " trades, " +
        IntegerToString(st.wins) + " wins, " + IntegerToString(st.losses) + " losses, net " +
        DoubleToString(st.net, 2) + ". Open positions: " + IntegerToString(st.openCount) + ".";
   return s;
  }

//+------------------------------------------------------------------+
//| Push the current state onto the dashboard                        |
//+------------------------------------------------------------------+
void UpdateDashboard(void)
  {
   if(!InpShowDashboard)
      return;
   SDashData d;
   d.enabled     = g_enabled;
   d.inHours     = TradingTimeOk();
   d.blockReason = g_blockReason;
   d.mode        = g_mode;
   d.direction   = g_direction;
   d.trend       = g_trend.Direction();
   d.htfTrend    = g_trend.HtfDirection();
   d.adx         = g_trend.Adx();
   SWaveResult wr = g_wave.LastResult();
   d.waveText    = (wr.phase == WAVE_PHASE_NONE ? "no pattern" : wr.text);
   d.waveScore   = wr.quality;
   d.aiEnabled   = g_ai.Enabled();
   d.aiModel     = g_ai.Model();
   d.aiLast      = g_ai.LastText();
   g_risk.GetStats(d.stats);
   d.spreadPoints = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   d.equity      = AccountInfoDouble(ACCOUNT_EQUITY);
   d.sessionText = (InpUseTimeFilter
                    ? StringFormat("%02d:%02d-%02d:%02d", InpStartHour, InpStartMinute, InpEndHour, InpEndMinute)
                    : "24h");
   d.lastEvent   = g_trades.LastEvent();
   g_dash.Update(d);
  }

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit(void)
  {
   if(!FpIsGoldSymbol(_Symbol) && !InpAllowNonGold)
     {
      Alert("FX.FAMPRO is built for gold symbols (XAUUSD, GOLD, XAUEUR...). ",
            "Attach it to a gold chart, or set 'Allow attaching to non-gold symbols' = true.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_enabled   = InpEnabled;
   g_mode      = InpTradeMode;
   g_direction = InpDirection;

   if(!g_trend.Init(_Symbol, (ENUM_TIMEFRAMES)_Period,
                    InpEmaFastPeriod, InpEmaSlowPeriod,
                    InpAdxPeriod, InpAtrPeriod, InpRsiPeriod,
                    InpUseHtfConfirm, InpAdxStrong))
      return INIT_FAILED;

   g_wave.Configure(_Symbol, (ENUM_TIMEFRAMES)_Period,
                    InpSwingPivotDepth, InpWaveScanBars, InpSwingMinSwingAtr);
   ApplyModeParams();

   g_signal.Init(GetPointer(g_wave), GetPointer(g_trend), _Symbol,
                 InpMinSignalScore, InpRiskReward);

   g_risk.Init(_Symbol, InpMagic, InpRiskPercent, InpFixedLot,
               InpMaxDailyLossPct, InpMaxOpenTrades, InpMaxSpreadPoints);

   g_trades.Init(_Symbol, InpMagic, InpRiskReward, InpSlippagePoints,
                 InpBeBufferPoints, InpTrailAtrMult, InpUsePartials);
   g_trades.SyncStates();

   g_ai.Init(InpUseAI, InpAIEndpoint, InpAIKey, InpAIModel,
             InpAITimeoutMs, InpAIMinConfidence, InpAIMode);

   if(InpShowDashboard)
      g_dash.Create(0, InpDashX, InpDashY, InpDashFontSize);

   g_risk.RefreshStats();
   EventSetTimer(1);

   Print("FX.FAMPRO v1.00 started on ", _Symbol, " ",
         FpTimeframeName((ENUM_TIMEFRAMES)_Period),
         " | mode=", g_mode == FP_MODE_SCALP ? "SCALP" : "SWING",
         " | AI=", g_ai.Enabled() ? "ON" : "OFF");
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   g_dash.Destroy();
   g_trend.Deinit();
  }

//+------------------------------------------------------------------+
//| Main tick handler                                                |
//+------------------------------------------------------------------+
void OnTick(void)
  {
   if(!g_trend.Update())
      return;

   bool inHours = TradingTimeOk();

   // --- manage open trades on every tick (partials, BE, trailing, flip exit)
   g_trades.Manage(g_trend.Atr(), g_trend.Direction(), g_trend.IsStrong(),
                   InpCloseOnTrendFlip);

   if(InpCloseOutsideHours && !inHours && g_risk.OpenPositions() > 0)
      g_trades.CloseAllBot("outside trading window");

   // --- evaluate new entries once per closed bar
   datetime barTime = iTime(_Symbol, _Period, 0);
   if(barTime == g_lastBarTime)
      return;
   g_lastBarTime = barTime;

   // refresh the wave map on the new bar
   g_wave.Calculate(g_trend.Atr());

   g_blockReason = "";
   if(!g_enabled || !inHours)
     {
      UpdateDashboard();
      return;
     }
   if(!g_risk.CanOpen(g_blockReason))
     {
      UpdateDashboard();
      return;
     }

   SSignal sig;
   double scalpAtr = InpScalpSlAtrMult;
   if(!g_signal.Evaluate(g_mode, g_direction, scalpAtr, InpSwingSlBufAtr, sig))
     {
      UpdateDashboard();
      return;
     }

   // --- AI verdict on the candidate trade
   if(!g_ai.Approve(sig, BuildMarketSummary(sig)))
     {
      Print("FX.FAMPRO: signal vetoed by AI | ", sig.reason);
      UpdateDashboard();
      return;
     }

   double lots = g_risk.CalcLots(sig.direction, sig.entry, sig.sl);
   if(lots <= 0)
     {
      Print("FX.FAMPRO: lot calculation returned 0, trade skipped");
      UpdateDashboard();
      return;
     }

   g_trades.Open(sig, lots);
   g_risk.RefreshStats();
   UpdateDashboard();
  }

//+------------------------------------------------------------------+
//| Timer: dashboard refresh + periodic stats update                 |
//+------------------------------------------------------------------+
void OnTimer(void)
  {
   g_timerTicks++;
   if(g_timerTicks % 3 == 0)
      g_risk.RefreshStats();
   UpdateDashboard();
  }

//+------------------------------------------------------------------+
//| Dashboard buttons                                                |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   ENUM_FP_ACTION act = g_dash.OnChartEvent(id, sparam);
   switch(act)
     {
      case FP_ACT_POWER:
         g_enabled = !g_enabled;
         Print("FX.FAMPRO: ", g_enabled ? "STARTED - new entries allowed"
                                        : "PAUSED - open positions still managed");
         break;

      case FP_ACT_MODE:
         g_mode = (g_mode == FP_MODE_SCALP ? FP_MODE_SWING : FP_MODE_SCALP);
         ApplyModeParams();
         g_wave.Calculate(g_trend.Atr());
         Print("FX.FAMPRO: mode -> ", g_mode == FP_MODE_SCALP ? "SCALP" : "SWING");
         break;

      case FP_ACT_DIRECTION:
         g_direction = (g_direction == FP_DIR_BOTH ? FP_DIR_BUY_ONLY :
                        g_direction == FP_DIR_BUY_ONLY ? FP_DIR_SELL_ONLY : FP_DIR_BOTH);
         Print("FX.FAMPRO: direction -> ",
               g_direction == FP_DIR_BUY_ONLY ? "BUY ONLY" :
               g_direction == FP_DIR_SELL_ONLY ? "SELL ONLY" : "BUY & SELL");
         break;

      default:
         return;
     }
   UpdateDashboard();
  }
//+------------------------------------------------------------------+
