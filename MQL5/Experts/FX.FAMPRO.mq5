//+------------------------------------------------------------------+
//|                                                    FX.FAMPRO.mq5 |
//|              Gold wave-structure Expert Advisor for MetaTrader 5 |
//|                                                            FAM35 |
//+------------------------------------------------------------------+
#property copyright   "FAM35"
#property version     "1.00"
#property description "FX.FAMPRO - wave-structure gold EA."
#property description "Swing/Scalp modes, 1:3 RR with staged partial targets,"
#property description "trailing stop, structure-flip exit, session & direction"
#property description "control, risk-based money management, on-chart dashboard."

#include <Trade\Trade.mqh>

#define PREFIX "FXFAMPRO_"

//+------------------------------------------------------------------+
//| Enumerations                                                     |
//+------------------------------------------------------------------+
enum ENUM_TRADE_MODE
  {
   MODE_SCALP=0,   // Scalp
   MODE_SWING=1    // Swing
  };

enum ENUM_DIRECTION_MODE
  {
   DIR_BOTH=0,      // Buy & Sell
   DIR_BUY_ONLY=1,  // Buy only
   DIR_SELL_ONLY=2  // Sell only
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "=== General ==="
input long   InpMagic            = 350035;      // Magic number
input bool   InpGoldOnly         = true;        // Only run on gold symbols (XAU/GOLD)
input int    InpAnalysisBars     = 400;         // Bars used for wave analysis

input group "=== Mode & direction (also switchable on panel) ==="
input ENUM_TRADE_MODE     InpMode      = MODE_SWING; // Trading mode
input ENUM_DIRECTION_MODE InpDirection = DIR_BOTH;   // Allowed direction

input group "=== Session control (server time) ==="
input bool   InpUseTimeFilter    = false;       // Enable trading-hours window
input int    InpStartHour        = 9;           // Session start hour
input int    InpStartMinute      = 0;           // Session start minute
input int    InpEndHour          = 23;          // Session end hour
input int    InpEndMinute        = 0;           // Session end minute

input group "=== Money management ==="
input double InpRiskPercent      = 1.0;         // Risk % of balance per trade
input double InpMaxDailyLossPct  = 4.0;         // Stop for the day after loss % (0=off)
input int    InpMaxPositions     = 1;           // Max simultaneous EA positions
input double InpMaxSpreadPoints  = 60;          // Max spread in points (0=off)

input group "=== Wave strategy ==="
input double InpFibMin           = 0.30;        // Min retracement of impulse leg
input double InpFibMax           = 0.86;        // Max retracement of impulse leg
input int    InpMaxSignalAgeBars = 8;           // Max bars since retracement pivot
input double InpMaxChaseAtr      = 1.5;         // Max entry distance from pivot (ATR mult)
input bool   InpUseEmaFilter     = true;        // Require EMA fast/slow alignment
input int    InpEmaFast          = 9;           // Fast EMA period
input int    InpEmaSlow          = 26;          // Slow EMA period
input int    InpAtrPeriod        = 14;          // ATR period

input group "=== Scalp mode settings ==="
input int    InpScalpPivotStrength = 3;         // Swing pivot strength (bars each side)
input double InpScalpSlAtrMult     = 0.5;       // SL buffer beyond pivot (ATR mult)
input double InpScalpTrailAtrMult  = 0.8;       // Trailing distance (ATR mult)

input group "=== Swing mode settings ==="
input int    InpSwingPivotStrength = 6;         // Swing pivot strength (bars each side)
input double InpSwingSlAtrMult     = 1.0;       // SL buffer beyond pivot (ATR mult)
input double InpSwingTrailAtrMult  = 1.5;       // Trailing distance (ATR mult)

input group "=== Targets & exits (1:3) ==="
input double InpFinalTargetR     = 3.0;         // Final take-profit (R multiple)
input double InpTp1ClosePct      = 34;          // % of volume closed at +1R
input double InpTp2ClosePct      = 33;          // % of volume closed at +2R
input bool   InpUseTrailing      = true;        // Enable trailing stop
input double InpTrailActivateR   = 1.0;         // Trailing activates at (R multiple)
input double InpBeLockPoints     = 20;          // Points locked beyond entry at break-even
input bool   InpCloseOnTrendFlip = true;        // Close positions when structure flips

input group "=== Dashboard panel ==="
input bool   InpShowPanel        = true;        // Show dashboard
input int    InpPanelX           = 12;          // Panel X offset
input int    InpPanelY           = 28;          // Panel Y offset

//+------------------------------------------------------------------+
//| Types & globals                                                  |
//+------------------------------------------------------------------+
struct SwingPoint
  {
   int      bar;      // series index at scan time
   datetime time;
   double   price;
   bool     isHigh;
  };

CTrade   trade;

int      g_hAtr=INVALID_HANDLE;
int      g_hEmaFast=INVALID_HANDLE;
int      g_hEmaSlow=INVALID_HANDLE;

datetime g_lastBarTime=0;

// runtime state (panel buttons can override the inputs)
ENUM_TRADE_MODE     g_mode=MODE_SWING;
ENUM_DIRECTION_MODE g_dir=DIR_BOTH;
bool     g_enabled=true;

// analysis state (refreshed every new bar)
int      g_trend=0;              // 1 up / -1 down / 0 range
int      g_wave=0;               // completed swings inside current impulse structure
double   g_lastSwingHigh=0;
double   g_lastSwingLow=0;
bool     g_setupValid=false;
bool     g_setupIsBuy=false;
datetime g_setupPivotTime=0;
double   g_setupPivotPrice=0;
double   g_retraceRatio=0;

datetime g_lastBuyPivot=0;
datetime g_lastSellPivot=0;

// statistics
int      g_totalClosed=0;
int      g_wins=0;
int      g_losses=0;
double   g_netProfit=0;
double   g_todayProfit=0;
bool     g_dailyStopped=false;
bool     g_statsDirty=true;

//+------------------------------------------------------------------+
//| Small helpers                                                    |
//+------------------------------------------------------------------+
string GVS(const string key)
  {
   return PREFIX+IntegerToString(InpMagic)+"_"+_Symbol+"_"+key;
  }

string GVPos(const string key,const long id)
  {
   return PREFIX+IntegerToString(InpMagic)+"_"+key+IntegerToString(id);
  }

int PivotStrength()
  {
   return (g_mode==MODE_SCALP) ? InpScalpPivotStrength : InpSwingPivotStrength;
  }

double SlAtrMult()
  {
   return (g_mode==MODE_SCALP) ? InpScalpSlAtrMult : InpSwingSlAtrMult;
  }

double TrailAtrMult()
  {
   return (g_mode==MODE_SCALP) ? InpScalpTrailAtrMult : InpSwingTrailAtrMult;
  }

string ModeName()
  {
   return (g_mode==MODE_SCALP) ? "SCALP" : "SWING";
  }

string DirName()
  {
   if(g_dir==DIR_BUY_ONLY)  return "BUY";
   if(g_dir==DIR_SELL_ONLY) return "SELL";
   return "BOTH";
  }

string TrendName()
  {
   if(g_trend==1)  return "UP";
   if(g_trend==-1) return "DOWN";
   return "RANGE";
  }

string TfName()
  {
   string s=EnumToString(_Period);           // "PERIOD_M15"
   return StringSubstr(s,7);
  }

bool IsGoldSymbol()
  {
   string s=_Symbol;
   StringToUpper(s);
   return (StringFind(s,"XAU")>=0 || StringFind(s,"GOLD")>=0 || StringFind(s,"GLD")>=0);
  }

double GetATR()
  {
   double b[1];
   if(CopyBuffer(g_hAtr,0,1,1,b)!=1)
      return 0.0;
   return b[0];
  }

double GetEma(const int handle)
  {
   double b[1];
   if(CopyBuffer(handle,0,1,1,b)!=1)
      return 0.0;
   return b[0];
  }

double NormalizeVolume(double v)
  {
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double vmin=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double vmax=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   if(step<=0.0)
      step=0.01;
   v=MathFloor(v/step+1e-9)*step;
   if(v>vmax)
      v=vmax;
   if(v<vmin)
      return 0.0;
   return v;
  }

datetime DayStart()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(),dt);
   dt.hour=0;
   dt.min=0;
   dt.sec=0;
   return StructToTime(dt);
  }

//+------------------------------------------------------------------+
//| Runtime state persistence (panel buttons)                        |
//+------------------------------------------------------------------+
void LoadRuntime()
  {
   g_mode = GlobalVariableCheck(GVS("MODE")) ? (ENUM_TRADE_MODE)(int)GlobalVariableGet(GVS("MODE")) : InpMode;
   g_dir  = GlobalVariableCheck(GVS("DIR"))  ? (ENUM_DIRECTION_MODE)(int)GlobalVariableGet(GVS("DIR")) : InpDirection;
   g_enabled = GlobalVariableCheck(GVS("PWR")) ? (GlobalVariableGet(GVS("PWR"))>0.5) : true;
  }

void SaveRuntime()
  {
   GlobalVariableSet(GVS("MODE"),(double)g_mode);
   GlobalVariableSet(GVS("DIR"),(double)g_dir);
   GlobalVariableSet(GVS("PWR"),g_enabled?1.0:0.0);
  }

//+------------------------------------------------------------------+
//| Session / permission checks                                      |
//+------------------------------------------------------------------+
bool TimeOK()
  {
   if(!InpUseTimeFilter)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(),dt);
   int now=dt.hour*60+dt.min;
   int s=InpStartHour*60+InpStartMinute;
   int e=InpEndHour*60+InpEndMinute;
   if(s==e)
      return true;
   if(s<e)
      return (now>=s && now<e);
   return (now>=s || now<e);      // window crossing midnight
  }

bool TradingAllowed()
  {
   if(!g_enabled)
      return false;
   if(g_dailyStopped)
      return false;
   if(!TimeOK())
      return false;
   long spread=SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(InpMaxSpreadPoints>0 && (double)spread>InpMaxSpreadPoints)
      return false;
   return true;
  }

int CountOurPositions()
  {
   int cnt=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic)
         continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)
         continue;
      cnt++;
     }
   return cnt;
  }

double FloatingPL(int &count)
  {
   count=0;
   double pl=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic)
         continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)
         continue;
      pl+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      count++;
     }
   return pl;
  }

//+------------------------------------------------------------------+
//| Wave analysis: swing detection                                   |
//+------------------------------------------------------------------+
int CollectSwings(SwingPoint &out[])
  {
   int n=PivotStrength();
   int lookback=InpAnalysisBars;
   int bars=Bars(_Symbol,_Period);
   if(bars<lookback+n+5)
      lookback=bars-n-5;
   if(lookback<50)
      return 0;

   double hi[],lo[];
   datetime tm[];
   ArraySetAsSeries(hi,true);
   ArraySetAsSeries(lo,true);
   ArraySetAsSeries(tm,true);
   if(CopyHigh(_Symbol,_Period,0,lookback,hi)<lookback)
      return 0;
   if(CopyLow(_Symbol,_Period,0,lookback,lo)<lookback)
      return 0;
   if(CopyTime(_Symbol,_Period,0,lookback,tm)<lookback)
      return 0;

   SwingPoint raw[];
   int rc=0;

   // scan from oldest usable bar to newest confirmed pivot bar
   for(int b=lookback-n-1;b>=n+1;b--)
     {
      bool isH=true,isL=true;
      for(int j=1;j<=n && (isH || isL);j++)
        {
         if(!(hi[b]>hi[b-j]) || !(hi[b]>=hi[b+j]))
            isH=false;
         if(!(lo[b]<lo[b-j]) || !(lo[b]<=lo[b+j]))
            isL=false;
        }
      if(isH==isL)                 // neither, or ambiguous outside bar
         continue;

      SwingPoint p;
      p.bar=b;
      p.time=tm[b];
      p.price=isH?hi[b]:lo[b];
      p.isHigh=isH;

      // enforce alternation, keeping the more extreme of same-type pivots
      if(rc>0 && raw[rc-1].isHigh==p.isHigh)
        {
         bool better = p.isHigh ? (p.price>raw[rc-1].price) : (p.price<raw[rc-1].price);
         if(better)
            raw[rc-1]=p;
         continue;
        }
      ArrayResize(raw,rc+1);
      raw[rc]=p;
      rc++;
     }

   int keep=MathMin(rc,12);
   ArrayResize(out,keep);
   for(int i=0;i<keep;i++)
      out[i]=raw[rc-keep+i];       // oldest -> newest
   return keep;
  }

//+------------------------------------------------------------------+
//| Wave analysis: trend, wave count, entry setup                    |
//+------------------------------------------------------------------+
void DetectSetup(SwingPoint &sw[],const int c)
  {
   g_setupValid=false;
   if(g_trend==0 || c<4)
      return;

   SwingPoint last=sw[c-1];

   // the retracement pivot must be fresh
   if(last.bar>PivotStrength()+InpMaxSignalAgeBars)
      return;
   // enter only after a wave-2 or wave-4 style pullback
   if(g_wave!=2 && g_wave!=4)
      return;

   if(g_trend==1)
     {
      if(last.isHigh)
         return;                   // need a completed retracement LOW
      if(!sw[c-2].isHigh)
         return;
      double top=sw[c-2].price;    // impulse top
      double base=sw[c-3].price;   // impulse origin (low)
      if(top<=base)
         return;
      double retr=(top-last.price)/(top-base);
      if(retr<InpFibMin || retr>InpFibMax)
         return;
      g_setupValid=true;
      g_setupIsBuy=true;
      g_setupPivotTime=last.time;
      g_setupPivotPrice=last.price;
      g_retraceRatio=retr;
     }
   else // downtrend
     {
      if(!last.isHigh)
         return;                   // need a completed retracement HIGH
      if(sw[c-2].isHigh)
         return;
      double bottom=sw[c-2].price; // impulse bottom
      double base=sw[c-3].price;   // impulse origin (high)
      if(bottom>=base)
         return;
      double retr=(last.price-bottom)/(base-bottom);
      if(retr<InpFibMin || retr>InpFibMax)
         return;
      g_setupValid=true;
      g_setupIsBuy=false;
      g_setupPivotTime=last.time;
      g_setupPivotPrice=last.price;
      g_retraceRatio=retr;
     }
  }

void RunAnalysis()
  {
   g_trend=0;
   g_wave=0;
   g_setupValid=false;

   SwingPoint sw[];
   int c=CollectSwings(sw);
   if(c<4)
      return;

   // most recent two highs and two lows
   double h1=0,h2=0,l1=0,l2=0;
   int hc=0,lc=0;
   for(int i=c-1;i>=0 && (hc<2 || lc<2);i--)
     {
      if(sw[i].isHigh)
        {
         if(hc==0) h2=sw[i].price;
         else if(hc==1) h1=sw[i].price;
         hc++;
        }
      else
        {
         if(lc==0) l2=sw[i].price;
         else if(lc==1) l1=sw[i].price;
         lc++;
        }
     }
   if(hc<2 || lc<2)
      return;

   g_lastSwingHigh=h2;
   g_lastSwingLow=l2;

   if(h2>h1 && l2>l1)
      g_trend=1;
   else if(h2<h1 && l2<l1)
      g_trend=-1;
   else
      g_trend=0;
   if(g_trend==0)
      return;

   // walk back to find the origin of the current monotone structure
   int k=c-1;
   double newerHigh=0,newerLow=0;
   bool haveH=false,haveL=false;
   for(int i=c-1;i>=0;i--)
     {
      if(sw[i].isHigh)
        {
         if(haveH)
           {
            bool ok=(g_trend==1) ? (sw[i].price<newerHigh) : (sw[i].price>newerHigh);
            if(!ok)
               break;
           }
         newerHigh=sw[i].price;
         haveH=true;
        }
      else
        {
         if(haveL)
           {
            bool ok=(g_trend==1) ? (sw[i].price<newerLow) : (sw[i].price>newerLow);
            if(!ok)
               break;
           }
         newerLow=sw[i].price;
         haveL=true;
        }
      k=i;
     }

   // the impulse origin must be a low in an uptrend / a high in a downtrend
   if(g_trend==1 && sw[k].isHigh)
      k++;
   if(g_trend==-1 && !sw[k].isHigh)
      k++;
   if(k>c-1)
      k=c-1;

   g_wave=(c-1)-k;
   if(g_wave>9)
      g_wave=9;

   DetectSetup(sw,c);
  }

//+------------------------------------------------------------------+
//| Entry confirmation (momentum resumption on the closed bar)       |
//+------------------------------------------------------------------+
bool ConfirmBuy()
  {
   double c1=iClose(_Symbol,_Period,1);
   double o1=iOpen(_Symbol,_Period,1);
   double h2=iHigh(_Symbol,_Period,2);
   if(c1<=o1)
      return false;                // need a bullish closed candle
   if(c1<=h2)
      return false;                // need a break of the prior bar high
   double emaF=GetEma(g_hEmaFast);
   if(emaF<=0 || c1<=emaF)
      return false;
   if(InpUseEmaFilter)
     {
      double emaS=GetEma(g_hEmaSlow);
      if(emaS<=0 || emaF<=emaS)
         return false;
     }
   return true;
  }

bool ConfirmSell()
  {
   double c1=iClose(_Symbol,_Period,1);
   double o1=iOpen(_Symbol,_Period,1);
   double l2=iLow(_Symbol,_Period,2);
   if(c1>=o1)
      return false;                // need a bearish closed candle
   if(c1>=l2)
      return false;                // need a break of the prior bar low
   double emaF=GetEma(g_hEmaFast);
   if(emaF<=0 || c1>=emaF)
      return false;
   if(InpUseEmaFilter)
     {
      double emaS=GetEma(g_hEmaSlow);
      if(emaS<=0 || emaF>=emaS)
         return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Money management                                                 |
//+------------------------------------------------------------------+
double CalcLot(const double riskDist)
  {
   if(riskDist<=0)
      return 0.0;
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney=balance*InpRiskPercent/100.0;
   double ts=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double tv=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   if(ts<=0 || tv<=0)
      return 0.0;
   double lossPerLot=riskDist/ts*tv;
   if(lossPerLot<=0)
      return 0.0;
   double lots=NormalizeVolume(riskMoney/lossPerLot);
   if(lots<=0)
     {
      double vmin=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      Print("FX.FAMPRO: risk-based lot below broker minimum, using minimum volume ",vmin);
      lots=vmin;
     }
   return lots;
  }

//+------------------------------------------------------------------+
//| Order placement                                                  |
//+------------------------------------------------------------------+
void OpenTrade(const bool isBuy,double sl,const double risk)
  {
   double lots=CalcLot(risk);
   if(lots<=0)
      return;

   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double price=isBuy?ask:bid;
   double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*_Point;

   if(MathAbs(price-sl)<stops+_Point)
     {
      Print("FX.FAMPRO: SL closer than broker stops level, signal skipped");
      return;
     }

   double tp=isBuy ? price+risk*InpFinalTargetR : price-risk*InpFinalTargetR;
   sl=NormalizeDouble(sl,_Digits);
   tp=NormalizeDouble(tp,_Digits);

   string cmt=StringFormat("FX.FAMPRO %s %s",ModeName(),isBuy?"buy":"sell");
   bool ok = isBuy ? trade.Buy(lots,_Symbol,0.0,sl,tp,cmt)
                   : trade.Sell(lots,_Symbol,0.0,sl,tp,cmt);
   if(!ok)
     {
      Print("FX.FAMPRO: order failed: ",trade.ResultRetcodeDescription());
      return;
     }

   // persist per-position management state (survives restarts)
   ulong deal=trade.ResultDeal();
   long posId=0;
   if(deal>0 && HistoryDealSelect(deal))
      posId=(long)HistoryDealGetInteger(deal,DEAL_POSITION_ID);
   if(posId>0)
     {
      double realRisk=risk;
      if(PositionSelectByTicket((ulong)posId))
         realRisk=MathAbs(PositionGetDouble(POSITION_PRICE_OPEN)-sl);
      GlobalVariableSet(GVPos("R_",posId),realRisk);
      GlobalVariableSet(GVPos("V0_",posId),lots);
      GlobalVariableSet(GVPos("STG_",posId),0.0);
     }

   if(isBuy)
      g_lastBuyPivot=g_setupPivotTime;
   else
      g_lastSellPivot=g_setupPivotTime;
   g_statsDirty=true;

   PrintFormat("FX.FAMPRO: %s %s %.2f lots, retrace %.1f%%, risk %.2f, TP %.2f (1:%.1f)",
               ModeName(),isBuy?"BUY":"SELL",lots,g_retraceRatio*100.0,risk,tp,InpFinalTargetR);
  }

void TryEnter()
  {
   if(!g_setupValid)
      return;
   double atr=GetATR();
   if(atr<=0)
      return;

   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);

   if(g_setupIsBuy)
     {
      if(g_dir==DIR_SELL_ONLY)
         return;
      if(g_setupPivotTime==g_lastBuyPivot)
         return;                   // one entry per pivot
      if(!ConfirmBuy())
         return;
      if(ask-g_setupPivotPrice>atr*InpMaxChaseAtr)
         return;                   // too extended above the pivot
      double sl=g_setupPivotPrice-atr*SlAtrMult();
      double risk=ask-sl;
      if(risk<=0)
         return;
      OpenTrade(true,sl,risk);
     }
   else
     {
      if(g_dir==DIR_BUY_ONLY)
         return;
      if(g_setupPivotTime==g_lastSellPivot)
         return;
      if(!ConfirmSell())
         return;
      if(g_setupPivotPrice-bid>atr*InpMaxChaseAtr)
         return;
      double sl=g_setupPivotPrice+atr*SlAtrMult();
      double risk=sl-bid;
      if(risk<=0)
         return;
      OpenTrade(false,sl,risk);
     }
  }

//+------------------------------------------------------------------+
//| Position management: partials, break-even, trailing, flip exit   |
//+------------------------------------------------------------------+
double BreakevenPrice(const bool isBuy,const double entry)
  {
   double lock=InpBeLockPoints*_Point;
   return isBuy ? entry+lock : entry-lock;
  }

void MoveStop(const ulong ticket,const bool isBuy,double newSl,const double tp)
  {
   if(!PositionSelectByTicket(ticket))
      return;
   double sl=PositionGetDouble(POSITION_SL);
   newSl=NormalizeDouble(newSl,_Digits);

   if(isBuy)
     {
      if(sl>0 && newSl<=sl+_Point*0.5)
         return;
     }
   else
     {
      if(sl>0 && newSl>=sl-_Point*0.5)
         return;
     }

   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*_Point;
   if(isBuy && newSl>bid-stops-_Point)
      return;
   if(!isBuy && newSl<ask+stops+_Point)
      return;

   trade.PositionModify(ticket,newSl,tp);
  }

void ManagePositions()
  {
   double atr=GetATR();
   double vmin=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);

   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC)!=InpMagic)
         continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol)
         continue;

      long id=(long)PositionGetInteger(POSITION_IDENTIFIER);
      bool isBuy=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double vol=PositionGetDouble(POSITION_VOLUME);
      double tp=PositionGetDouble(POSITION_TP);

      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double cur=isBuy?bid:ask;
      double profitDist=isBuy ? cur-entry : entry-cur;

      double risk = GlobalVariableCheck(GVPos("R_",id)) ? GlobalVariableGet(GVPos("R_",id)) : 0.0;
      if(risk<=0)
         risk=(atr>0 ? atr*SlAtrMult() : 0.0);
      if(risk<=0)
         continue;
      double v0 = GlobalVariableCheck(GVPos("V0_",id)) ? GlobalVariableGet(GVPos("V0_",id)) : vol;
      int stage = GlobalVariableCheck(GVPos("STG_",id)) ? (int)GlobalVariableGet(GVPos("STG_",id)) : 0;

      // close immediately when market structure flips against the trade
      if(InpCloseOnTrendFlip)
        {
         double c1=iClose(_Symbol,_Period,1);
         bool flip=false;
         if(isBuy && (g_trend==-1 || (g_lastSwingLow>0 && c1<g_lastSwingLow)))
            flip=true;
         if(!isBuy && (g_trend==1 || (g_lastSwingHigh>0 && c1>g_lastSwingHigh)))
            flip=true;
         if(flip)
           {
            if(trade.PositionClose(ticket))
              {
               PrintFormat("FX.FAMPRO: position %I64d closed on structure flip",id);
               g_statsDirty=true;
               continue;
              }
           }
        }

      // staged 1:3 targets — bank profit at +1R and +2R, rest runs to +3R
      if(stage==0 && profitDist>=risk)
        {
         bool advanced=true;
         double cv=NormalizeVolume(v0*InpTp1ClosePct/100.0);
         if(cv>=vmin && vol-cv>=vmin)
            advanced=trade.PositionClosePartial(ticket,cv);
         if(advanced)
           {
            GlobalVariableSet(GVPos("STG_",id),1.0);
            stage=1;
            MoveStop(ticket,isBuy,BreakevenPrice(isBuy,entry),tp);
            g_statsDirty=true;
            PrintFormat("FX.FAMPRO: position %I64d hit +1R (partial + break-even)",id);
           }
        }
      else if(stage==1 && profitDist>=risk*2.0)
        {
         bool advanced=true;
         double cv=NormalizeVolume(v0*InpTp2ClosePct/100.0);
         if(!PositionSelectByTicket(ticket))
            continue;
         vol=PositionGetDouble(POSITION_VOLUME);
         if(cv>=vmin && vol-cv>=vmin)
            advanced=trade.PositionClosePartial(ticket,cv);
         if(advanced)
           {
            GlobalVariableSet(GVPos("STG_",id),2.0);
            stage=2;
            g_statsDirty=true;
            PrintFormat("FX.FAMPRO: position %I64d hit +2R (partial)",id);
           }
        }

      // trailing stop — manages the remainder toward +3R
      if(InpUseTrailing && atr>0 && profitDist>=risk*InpTrailActivateR)
        {
         double dist=atr*TrailAtrMult();
         double newSl=isBuy ? cur-dist : cur+dist;
         double be=BreakevenPrice(isBuy,entry);
         if(isBuy)
            newSl=MathMax(newSl,be);
         else
            newSl=MathMin(newSl,be);
         MoveStop(ticket,isBuy,newSl,tp);
        }
     }
  }

//+------------------------------------------------------------------+
//| Statistics (per-position, aggregated from deal history)          |
//+------------------------------------------------------------------+
void RefreshStats()
  {
   g_totalClosed=0;
   g_wins=0;
   g_losses=0;
   g_netProfit=0;
   g_todayProfit=0;

   datetime ds=DayStart();
   if(!HistorySelect(0,TimeCurrent()+86400))
      return;

   long ids[];
   double pl[];
   int n=0;

   int total=HistoryDealsTotal();
   for(int i=0;i<total;i++)
     {
      ulong d=HistoryDealGetTicket(i);
      if(d==0)
         continue;
      if(HistoryDealGetInteger(d,DEAL_MAGIC)!=InpMagic)
         continue;
      if(HistoryDealGetString(d,DEAL_SYMBOL)!=_Symbol)
         continue;

      double p=HistoryDealGetDouble(d,DEAL_PROFIT)
              +HistoryDealGetDouble(d,DEAL_SWAP)
              +HistoryDealGetDouble(d,DEAL_COMMISSION);
      g_netProfit+=p;
      if((datetime)HistoryDealGetInteger(d,DEAL_TIME)>=ds)
         g_todayProfit+=p;

      long pid=(long)HistoryDealGetInteger(d,DEAL_POSITION_ID);
      int idx=-1;
      for(int k=0;k<n;k++)
         if(ids[k]==pid)
           {
            idx=k;
            break;
           }
      if(idx<0)
        {
         ArrayResize(ids,n+1);
         ArrayResize(pl,n+1);
         ids[n]=pid;
         pl[n]=p;
         n++;
        }
      else
         pl[idx]+=p;
     }

   // count only fully closed positions as trades
   for(int k=0;k<n;k++)
     {
      bool open=false;
      for(int i=PositionsTotal()-1;i>=0;i--)
        {
         ulong t=PositionGetTicket(i);
         if(t>0 && PositionGetInteger(POSITION_IDENTIFIER)==ids[k])
           {
            open=true;
            break;
           }
        }
      if(open)
         continue;
      g_totalClosed++;
      if(pl[k]>0)
         g_wins++;
      else if(pl[k]<0)
         g_losses++;
     }

   double bal=AccountInfoDouble(ACCOUNT_BALANCE);
   g_dailyStopped=(InpMaxDailyLossPct>0 && bal>0 && g_todayProfit<=-bal*InpMaxDailyLossPct/100.0);
  }

void CleanupGlobals()
  {
   string pfx=PREFIX+IntegerToString(InpMagic)+"_";
   int total=GlobalVariablesTotal();
   for(int i=total-1;i>=0;i--)
     {
      string name=GlobalVariableName(i);
      if(StringFind(name,pfx)!=0)
         continue;
      string rest=StringSubstr(name,StringLen(pfx));
      long id=0;
      if(StringFind(rest,"R_")==0)
         id=StringToInteger(StringSubstr(rest,2));
      else if(StringFind(rest,"V0_")==0)
         id=StringToInteger(StringSubstr(rest,3));
      else if(StringFind(rest,"STG_")==0)
         id=StringToInteger(StringSubstr(rest,4));
      else
         continue;                 // runtime keys (MODE/DIR/PWR) are kept
      if(id<=0)
         continue;
      bool open=false;
      for(int p=PositionsTotal()-1;p>=0;p--)
        {
         ulong t=PositionGetTicket(p);
         if(t>0 && PositionGetInteger(POSITION_IDENTIFIER)==id)
           {
            open=true;
            break;
           }
        }
      if(!open)
         GlobalVariableDel(name);
     }
  }

//+------------------------------------------------------------------+
//| Dashboard panel                                                  |
//+------------------------------------------------------------------+
void EnsureLabel(const string name,const int x,const int y,const int fs)
  {
   string full=PREFIX+name;
   if(ObjectFind(0,full)>=0)
      return;
   ObjectCreate(0,full,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,full,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,full,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,full,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,full,OBJPROP_FONTSIZE,fs);
   ObjectSetString(0,full,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,full,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,full,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,full,OBJPROP_ZORDER,5);
  }

void SetLabel(const string name,const string text,const color clr)
  {
   string full=PREFIX+name;
   ObjectSetString(0,full,OBJPROP_TEXT,text);
   ObjectSetInteger(0,full,OBJPROP_COLOR,clr);
  }

void EnsureButton(const string name,const int x,const int y,const int w,const int h)
  {
   string full=PREFIX+name;
   if(ObjectFind(0,full)>=0)
      return;
   ObjectCreate(0,full,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,full,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,full,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,full,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,full,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,full,OBJPROP_YSIZE,h);
   ObjectSetString(0,full,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,full,OBJPROP_FONTSIZE,9);
   ObjectSetInteger(0,full,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,full,OBJPROP_BGCOLOR,C'45,52,66');
   ObjectSetInteger(0,full,OBJPROP_BORDER_COLOR,C'80,90,110');
   ObjectSetInteger(0,full,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,full,OBJPROP_HIDDEN,true);
   ObjectSetInteger(0,full,OBJPROP_STATE,false);
   ObjectSetInteger(0,full,OBJPROP_ZORDER,10);
  }

void CreatePanel()
  {
   if(!InpShowPanel)
      return;

   int x=InpPanelX,y=InpPanelY;

   string bg=PREFIX+"BG";
   if(ObjectFind(0,bg)<0)
     {
      ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0);
      ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,x);
      ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,y);
      ObjectSetInteger(0,bg,OBJPROP_XSIZE,292);
      ObjectSetInteger(0,bg,OBJPROP_YSIZE,196);
      ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,C'16,20,28');
      ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
      ObjectSetInteger(0,bg,OBJPROP_COLOR,C'70,80,100');
      ObjectSetInteger(0,bg,OBJPROP_BACK,false);
      ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,bg,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,bg,OBJPROP_ZORDER,0);
     }

   EnsureLabel("L_TITLE",x+10,y+7,11);
   for(int i=0;i<7;i++)
      EnsureLabel("L_ROW"+IntegerToString(i),x+10,y+31+i*17,9);

   EnsureButton("B_MODE",x+10,y+160,88,26);
   EnsureButton("B_DIR",x+102,y+160,88,26);
   EnsureButton("B_PWR",x+194,y+160,88,26);
  }

void UpdatePanel()
  {
   if(!InpShowPanel)
      return;

   color cTitle=C'255,200,60';
   color cText=C'190,198,210';
   color cGreen=C'60,200,120';
   color cRed=C'235,90,90';
   color cYellow=C'230,190,80';

   SetLabel("L_TITLE","FX.FAMPRO v1.0  "+_Symbol+" "+TfName(),cTitle);

   string status;
   color scol;
   if(!g_enabled)
     {
      status="DISABLED (panel)";
      scol=cRed;
     }
   else if(g_dailyStopped)
     {
      status="STOPPED (daily loss limit)";
      scol=cRed;
     }
   else if(InpUseTimeFilter && !TimeOK())
     {
      status="PAUSED (outside session)";
      scol=cYellow;
     }
   else
     {
      status="ACTIVE";
      scol=cGreen;
     }
   SetLabel("L_ROW0","Status : "+status,scol);

   SetLabel("L_ROW1",StringFormat("Mode   : %-5s    Dir : %s",ModeName(),DirName()),cText);

   color tcol=(g_trend==1)?cGreen:((g_trend==-1)?cRed:cText);
   string setup=g_setupValid?(g_setupIsBuy?"  [BUY setup]":"  [SELL setup]"):"";
   SetLabel("L_ROW2",StringFormat("Trend  : %-5s    Wave: %d%s",TrendName(),g_wave,setup),tcol);

   long spread=SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   SetLabel("L_ROW3",StringFormat("Spread : %d pts    ATR : %s",
            (int)spread,DoubleToString(GetATR(),2)),cText);

   int openCnt=0;
   double fpl=FloatingPL(openCnt);
   SetLabel("L_ROW4",StringFormat("Open   : %d pos    P/L : %+.2f",openCnt,fpl),
            fpl>=0?cGreen:cRed);

   double wr=(g_wins+g_losses>0)?(100.0*g_wins/(g_wins+g_losses)):0.0;
   SetLabel("L_ROW5",StringFormat("Closed : %d   W:%d  L:%d  (%.1f%%)",
            g_totalClosed,g_wins,g_losses,wr),cText);

   SetLabel("L_ROW6",StringFormat("Net    : %+.2f   Today: %+.2f",
            g_netProfit,g_todayProfit),g_netProfit>=0?cGreen:cRed);

   ObjectSetString(0,PREFIX+"B_MODE",OBJPROP_TEXT,"MODE: "+ModeName());
   ObjectSetString(0,PREFIX+"B_DIR",OBJPROP_TEXT,"DIR: "+DirName());
   ObjectSetString(0,PREFIX+"B_PWR",OBJPROP_TEXT,g_enabled?"RUNNING":"STOPPED");
   ObjectSetInteger(0,PREFIX+"B_PWR",OBJPROP_BGCOLOR,g_enabled?C'20,90,50':C'110,35,35');

   ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Standard event handlers                                          |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpGoldOnly && !IsGoldSymbol())
     {
      Alert("FX.FAMPRO: attach the EA to a gold chart (XAUUSD / GOLD / XAUUSD.m ...). ",
            "Set InpGoldOnly=false to run on other symbols.");
      return INIT_FAILED;
     }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(50);
   trade.SetTypeFillingBySymbol(_Symbol);

   g_hAtr=iATR(_Symbol,_Period,InpAtrPeriod);
   g_hEmaFast=iMA(_Symbol,_Period,InpEmaFast,0,MODE_EMA,PRICE_CLOSE);
   g_hEmaSlow=iMA(_Symbol,_Period,InpEmaSlow,0,MODE_EMA,PRICE_CLOSE);
   if(g_hAtr==INVALID_HANDLE || g_hEmaFast==INVALID_HANDLE || g_hEmaSlow==INVALID_HANDLE)
     {
      Print("FX.FAMPRO: failed to create indicator handles");
      return INIT_FAILED;
     }

   LoadRuntime();
   CreatePanel();
   RefreshStats();
   UpdatePanel();
   EventSetTimer(1);

   PrintFormat("FX.FAMPRO initialized on %s %s | mode=%s dir=%s risk=%.2f%%",
               _Symbol,TfName(),ModeName(),DirName(),InpRiskPercent);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0,PREFIX);
   ChartRedraw();
  }

void OnTick()
  {
   if(Bars(_Symbol,_Period)<100)
      return;

   datetime bt=iTime(_Symbol,_Period,0);
   if(bt>0 && bt!=g_lastBarTime)
     {
      g_lastBarTime=bt;
      RunAnalysis();
      if(TradingAllowed() && CountOurPositions()<InpMaxPositions)
         TryEnter();
     }

   // manage open trades on every tick, even while entries are paused
   ManagePositions();
  }

void OnTimer()
  {
   static int t=0;
   t++;
   if(g_statsDirty || t%3==0)
     {
      RefreshStats();
      g_statsDirty=false;
     }
   if(t%30==0)
      CleanupGlobals();
   UpdatePanel();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type==TRADE_TRANSACTION_DEAL_ADD)
      g_statsDirty=true;
  }

void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
  {
   if(id!=CHARTEVENT_OBJECT_CLICK)
      return;

   if(sparam==PREFIX+"B_MODE")
     {
      g_mode=(g_mode==MODE_SCALP)?MODE_SWING:MODE_SCALP;
      SaveRuntime();
     }
   else if(sparam==PREFIX+"B_DIR")
     {
      if(g_dir==DIR_BOTH)
         g_dir=DIR_BUY_ONLY;
      else if(g_dir==DIR_BUY_ONLY)
         g_dir=DIR_SELL_ONLY;
      else
         g_dir=DIR_BOTH;
      SaveRuntime();
     }
   else if(sparam==PREFIX+"B_PWR")
     {
      g_enabled=!g_enabled;
      SaveRuntime();
     }
   else
      return;

   ObjectSetInteger(0,sparam,OBJPROP_STATE,false);
   UpdatePanel();
  }
//+------------------------------------------------------------------+
