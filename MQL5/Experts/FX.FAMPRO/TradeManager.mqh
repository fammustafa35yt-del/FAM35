//+------------------------------------------------------------------+
//|                                                 TradeManager.mqh |
//|  FX.FAMPRO - execution & position management                     |
//|                                                                  |
//|  The 1:3 plan for every trade (R = initial risk distance):       |
//|    TP1 at +1R : close 1/3 of the volume, move SL to breakeven    |
//|    TP2 at +2R : close another 1/3, activate the ATR trailing SL  |
//|    TP3 at +3R : server-side TP closes the remainder              |
//|  Extra protections:                                              |
//|    - trailing stop follows price once TP1 is banked              |
//|    - the whole position is closed if the trend flips against it  |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_TRADEMANAGER_MQH
#define FXFAMPRO_TRADEMANAGER_MQH

#include <Trade\Trade.mqh>
#include "Common.mqh"

//--- runtime state of one managed position
struct SPosState
  {
   ulong             ticket;
   double            initialVolume;
   double            rPoints;     // initial risk distance in points
   bool              tp1Done;
   bool              tp2Done;
  };

class CTradeManager
  {
private:
   CTrade            m_trade;
   string            m_symbol;
   ulong             m_magic;
   double            m_rr;
   double            m_bePoints;      // breakeven buffer in points
   double            m_trailAtrMult;
   bool              m_doPartials;
   string            m_lastEvent;

   SPosState         m_state[];

   double            Point_(void) const { return SymbolInfoDouble(m_symbol, SYMBOL_POINT); }
   int               Digits_(void) const { return (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS); }

   //+---------------------------------------------------------------+
   int               FindState(ulong ticket) const
     {
      for(int i = 0; i < ArraySize(m_state); i++)
         if(m_state[i].ticket == ticket)
            return i;
      return -1;
     }

   //+---------------------------------------------------------------+
   //| Parse "FP|<points>" from the position comment                 |
   //+---------------------------------------------------------------+
   double            RPointsFromComment(const string comment) const
     {
      if(StringFind(comment, "FP|") != 0)
         return 0;
      string v = StringSubstr(comment, 3);
      double p = StringToDouble(v);
      return (p > 0 ? p : 0);
     }

   //+---------------------------------------------------------------+
   //| Register (or rebuild after restart) the state of a position   |
   //+---------------------------------------------------------------+
   int               EnsureState(ulong ticket, int dir, double open, double sl,
                                 double tp, double volume, const string comment)
     {
      int idx = FindState(ticket);
      if(idx >= 0)
         return idx;

      SPosState st;
      st.ticket = ticket;
      st.initialVolume = volume;

      st.rPoints = RPointsFromComment(comment);
      double point = Point_();
      if(st.rPoints <= 0 && tp > 0 && m_rr > 0 && point > 0)
         st.rPoints = MathAbs(tp - open) / m_rr / point;   // TP was set at rr*R
      if(st.rPoints <= 0 && sl > 0 && point > 0)
         st.rPoints = MathAbs(open - sl) / point;

      // after a restart: SL at/beyond breakeven means TP1 stage already done
      st.tp1Done = (sl > 0 && dir * (sl - open) >= 0);
      st.tp2Done = false;

      int n = ArraySize(m_state);
      ArrayResize(m_state, n + 1);
      m_state[n] = st;
      return n;
     }

   //+---------------------------------------------------------------+
   void              DropState(ulong ticket)
     {
      int idx = FindState(ticket);
      if(idx < 0)
         return;
      int n = ArraySize(m_state);
      for(int i = idx; i < n - 1; i++)
         m_state[i] = m_state[i + 1];
      ArrayResize(m_state, n - 1);
     }

   //+---------------------------------------------------------------+
   //| One third of the initial volume, normalized. 0 = not possible |
   //+---------------------------------------------------------------+
   double            ThirdVolume(double initialVolume) const
     {
      double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      if(vstep <= 0)
         vstep = 0.01;
      double third = MathFloor((initialVolume / 3.0) / vstep + 1e-9) * vstep;
      if(third < vmin)
         return 0;
      return NormalizeDouble(third, 8);
     }

   //+---------------------------------------------------------------+
   //| Partial close honoring the minimum remaining volume           |
   //+---------------------------------------------------------------+
   bool              PartialClose(ulong ticket, double currentVolume, double wantVolume)
     {
      double vmin = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      if(wantVolume <= 0)
         return false;
      if(currentVolume - wantVolume < vmin - 1e-9)
        {
         // cannot keep a valid remainder -> keep managing with BE/trailing only
         if(currentVolume - vmin > vmin - 1e-9)
            wantVolume = NormalizeDouble(currentVolume - vmin, 8);
         else
            return false;
        }
      return m_trade.PositionClosePartial(ticket, wantVolume);
     }

   //+---------------------------------------------------------------+
   //| Move SL, only ever tightening, respecting the stops level     |
   //+---------------------------------------------------------------+
   bool              TightenSL(ulong ticket, int dir, double currentSL, double tp,
                               double newSL, double marketPrice)
     {
      double point = Point_();
      long stopsLevel = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist = (stopsLevel + 2) * point;

      // SL must stay a legal distance from the market
      if(dir > 0 && marketPrice - newSL < minDist)
         newSL = marketPrice - minDist;
      if(dir < 0 && newSL - marketPrice < minDist)
         newSL = marketPrice + minDist;

      newSL = NormalizeDouble(newSL, Digits_());
      // only move in the profitable direction, with a minimum step
      if(currentSL > 0 && dir * (newSL - currentSL) < 2 * point)
         return false;

      return m_trade.PositionModify(ticket, newSL, tp);
     }

public:
   void              Init(const string symbol, ulong magic, double rr,
                          int slippagePoints, double beBufferPoints,
                          double trailAtrMult, bool doPartials)
     {
      m_symbol      = symbol;
      m_magic       = magic;
      m_rr          = rr;
      m_bePoints    = beBufferPoints;
      m_trailAtrMult = trailAtrMult;
      m_doPartials  = doPartials;
      m_lastEvent   = "-";
      m_trade.SetExpertMagicNumber(magic);
      m_trade.SetDeviationInPoints(slippagePoints);
      m_trade.SetTypeFillingBySymbol(symbol);
      ArrayResize(m_state, 0);
     }

   string            LastEvent(void) const { return m_lastEvent; }

   //+---------------------------------------------------------------+
   //| Open a market position from a signal                          |
   //+---------------------------------------------------------------+
   bool              Open(const SSignal &sig, double lots)
     {
      if(!sig.valid || lots <= 0)
         return false;

      double point = Point_();
      int rPts = (int)MathRound(MathAbs(sig.entry - sig.sl) / point);
      string comment = "FP|" + IntegerToString(rPts);

      bool ok;
      if(sig.direction > 0)
         ok = m_trade.Buy(lots, m_symbol, 0.0, sig.sl, sig.tp, comment);
      else
         ok = m_trade.Sell(lots, m_symbol, 0.0, sig.sl, sig.tp, comment);

      uint code = m_trade.ResultRetcode();
      if(!ok || (code != TRADE_RETCODE_DONE && code != TRADE_RETCODE_PLACED &&
                 code != TRADE_RETCODE_DONE_PARTIAL))
        {
         m_lastEvent = StringFormat("open failed (%u) %s", code, m_trade.ResultRetcodeDescription());
         Print("FX.FAMPRO: ", m_lastEvent);
         return false;
        }

      m_lastEvent = StringFormat("%s %.2f lots @ %s (score %.0f)",
                                 sig.direction > 0 ? "BUY" : "SELL", lots,
                                 DoubleToString(m_trade.ResultPrice(), Digits_()),
                                 sig.score);
      Print("FX.FAMPRO: opened ", m_lastEvent, " | ", sig.reason);
      SyncStates();
      return true;
     }

   //+---------------------------------------------------------------+
   //| Rebuild state entries for positions found on the account      |
   //+---------------------------------------------------------------+
   void              SyncStates(void)
     {
      // drop states of vanished positions
      for(int i = ArraySize(m_state) - 1; i >= 0; i--)
        {
         if(!PositionSelectByTicket(m_state[i].ticket))
            DropState(m_state[i].ticket);
        }
      // add states for unknown positions
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         if(PositionGetSymbol(i) != m_symbol)
            continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
            continue;
         ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
         int dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1);
         EnsureState(ticket, dir,
                     PositionGetDouble(POSITION_PRICE_OPEN),
                     PositionGetDouble(POSITION_SL),
                     PositionGetDouble(POSITION_TP),
                     PositionGetDouble(POSITION_VOLUME),
                     PositionGetString(POSITION_COMMENT));
        }
     }

   //+---------------------------------------------------------------+
   //| Close every bot position                                      |
   //+---------------------------------------------------------------+
   void              CloseAllBot(const string reason)
     {
      bool closedAny = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         if(PositionGetSymbol(i) != m_symbol)
            continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
            continue;
         ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
         if(m_trade.PositionClose(ticket))
           {
            DropState(ticket);
            closedAny = true;
           }
        }
      if(closedAny)
        {
         m_lastEvent = "closed all: " + reason;
         Print("FX.FAMPRO: ", m_lastEvent);
        }
     }

   //+---------------------------------------------------------------+
   //| Per-tick management of all bot positions                      |
   //+---------------------------------------------------------------+
   void              Manage(double atr, int trendDir, bool strongTrend, bool closeOnFlip)
     {
      SyncStates();
      double point = Point_();
      if(point <= 0)
         return;

      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         if(PositionGetSymbol(i) != m_symbol)
            continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
            continue;

         ulong  ticket = (ulong)PositionGetInteger(POSITION_TICKET);
         int    dir    = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1);
         double open   = PositionGetDouble(POSITION_PRICE_OPEN);
         double sl     = PositionGetDouble(POSITION_SL);
         double tp     = PositionGetDouble(POSITION_TP);
         double vol    = PositionGetDouble(POSITION_VOLUME);
         string cmt    = PositionGetString(POSITION_COMMENT);
         double market = (dir > 0 ? SymbolInfoDouble(m_symbol, SYMBOL_BID)
                                  : SymbolInfoDouble(m_symbol, SYMBOL_ASK));
         if(market <= 0)
            continue;

         int idx = EnsureState(ticket, dir, open, sl, tp, vol, cmt);

         // --- close if the market direction flipped against the trade
         if(closeOnFlip && trendDir != 0 && trendDir == -dir && strongTrend)
           {
            if(m_trade.PositionClose(ticket))
              {
               m_lastEvent = StringFormat("#%I64u closed: trend flipped", ticket);
               Print("FX.FAMPRO: ", m_lastEvent);
               DropState(ticket);
              }
            continue;
           }

         double R = m_state[idx].rPoints * point;
         if(R <= 0)
            continue;
         double gain = dir * (market - open);   // current profit distance

         // --- stage 1: +1R -> bank 1/3, stop to breakeven
         if(!m_state[idx].tp1Done && gain >= R)
           {
            if(m_doPartials)
              {
               double third = ThirdVolume(m_state[idx].initialVolume);
               if(third > 0)
                  PartialClose(ticket, vol, third);
              }
            double be = open + dir * m_bePoints * point;
            TightenSL(ticket, dir, sl, tp, be, market);
            m_state[idx].tp1Done = true;
            m_lastEvent = StringFormat("#%I64u TP1: partial + breakeven", ticket);
            Print("FX.FAMPRO: ", m_lastEvent);
            continue;   // position data changed, handle next tick
           }

         // --- stage 2: +2R -> bank second 1/3, trailing takes over
         if(m_state[idx].tp1Done && !m_state[idx].tp2Done && gain >= 2.0 * R)
           {
            if(m_doPartials)
              {
               double third = ThirdVolume(m_state[idx].initialVolume);
               if(third > 0)
                  PartialClose(ticket, vol, third);
              }
            m_state[idx].tp2Done = true;
            m_lastEvent = StringFormat("#%I64u TP2: partial banked", ticket);
            Print("FX.FAMPRO: ", m_lastEvent);
            continue;
           }

         // --- trailing stop: active from stage 1 onward
         if(m_state[idx].tp1Done && atr > 0)
           {
            double mult = (m_state[idx].tp2Done ? m_trailAtrMult * 0.75 : m_trailAtrMult);
            double trail = market - dir * atr * mult;
            double be = open + dir * m_bePoints * point;
            // never trail back below breakeven
            if(dir * (trail - be) > 0)
               TightenSL(ticket, dir, sl, tp, trail, market);
           }
        }
     }
  };

#endif // FXFAMPRO_TRADEMANAGER_MQH
