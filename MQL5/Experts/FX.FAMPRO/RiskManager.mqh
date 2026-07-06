//+------------------------------------------------------------------+
//|                                                  RiskManager.mqh |
//|  FX.FAMPRO - money management                                    |
//|  - position size from risk % of equity (or fixed lot)            |
//|  - daily loss circuit-breaker                                    |
//|  - max simultaneous positions / max spread guards                |
//|  - lifetime statistics for the dashboard                         |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_RISKMANAGER_MQH
#define FXFAMPRO_RISKMANAGER_MQH

#include "Common.mqh"

class CRiskManager
  {
private:
   string            m_symbol;
   ulong             m_magic;
   double            m_riskPct;
   double            m_fixedLot;
   double            m_maxDailyLossPct;
   int               m_maxOpen;
   int               m_maxSpreadPts;

   SBotStats         m_stats;        // cached, refreshed via RefreshStats()

   //--- normalize a raw volume to broker constraints
   double            NormalizeVolume(double lots) const
     {
      double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      double vmax  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      double vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      if(vstep <= 0)
         vstep = 0.01;
      lots = MathFloor(lots / vstep + 1e-9) * vstep;
      if(lots < vmin) lots = vmin;
      if(lots > vmax) lots = vmax;
      return NormalizeDouble(lots, 8);
     }

public:
   void              Init(const string symbol, ulong magic,
                          double riskPct, double fixedLot,
                          double maxDailyLossPct, int maxOpen, int maxSpreadPts)
     {
      m_symbol          = symbol;
      m_magic           = magic;
      m_riskPct         = riskPct;
      m_fixedLot        = fixedLot;
      m_maxDailyLossPct = maxDailyLossPct;
      m_maxOpen         = maxOpen;
      m_maxSpreadPts    = maxSpreadPts;
      ZeroMemory(m_stats);
     }

   //+---------------------------------------------------------------+
   //| Number of open positions belonging to this bot                |
   //+---------------------------------------------------------------+
   int               OpenPositions(void) const
     {
      int count = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         if(PositionGetSymbol(i) != m_symbol)
            continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
            continue;
         count++;
        }
      return count;
     }

   //+---------------------------------------------------------------+
   double            FloatingPL(void) const
     {
      double pl = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         if(PositionGetSymbol(i) != m_symbol)
            continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
            continue;
         pl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
        }
      return pl;
     }

   //+---------------------------------------------------------------+
   //| Realized P/L of this bot since the start of the server day    |
   //+---------------------------------------------------------------+
   double            TodayClosedProfit(void) const
     {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      dt.hour = 0;
      dt.min = 0;
      dt.sec = 0;
      datetime dayStart = StructToTime(dt);

      if(!HistorySelect(dayStart, TimeCurrent() + 60))
         return 0;
      double pl = 0;
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
        {
         ulong ticket = HistoryDealGetTicket(i);
         if(ticket == 0)
            continue;
         if((ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_magic)
            continue;
         if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_symbol)
            continue;
         long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
         if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT)
            continue;
         pl += HistoryDealGetDouble(ticket, DEAL_PROFIT)
             + HistoryDealGetDouble(ticket, DEAL_SWAP)
             + HistoryDealGetDouble(ticket, DEAL_COMMISSION);
        }
      return pl;
     }

   //+---------------------------------------------------------------+
   //| All pre-trade guards. blockReason explains a refusal.         |
   //+---------------------------------------------------------------+
   bool              CanOpen(string &blockReason)
     {
      blockReason = "";

      int spread = (int)SymbolInfoInteger(m_symbol, SYMBOL_SPREAD);
      if(m_maxSpreadPts > 0 && spread > m_maxSpreadPts)
        {
         blockReason = StringFormat("spread %d > %d", spread, m_maxSpreadPts);
         return false;
        }

      if(OpenPositions() >= m_maxOpen)
        {
         blockReason = "max positions reached";
         return false;
        }

      if(m_maxDailyLossPct > 0)
        {
         double todayClosed = TodayClosedProfit();
         double dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE) - todayClosed;
         if(dayStartBal > 0)
           {
            double limit = dayStartBal * m_maxDailyLossPct / 100.0;
            if(todayClosed + FloatingPL() <= -limit)
              {
               blockReason = "daily loss limit hit";
               return false;
              }
           }
        }
      return true;
     }

   //+---------------------------------------------------------------+
   //| Lots for a given entry/SL so that loss at SL = risk % equity  |
   //+---------------------------------------------------------------+
   double            CalcLots(int direction, double entry, double sl)
     {
      if(m_fixedLot > 0)
         return NormalizeVolume(m_fixedLot);

      double dist = MathAbs(entry - sl);
      if(dist <= 0)
         return 0;

      double tickSize = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double tickVal  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      if(tickSize <= 0 || tickVal <= 0)
         return SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);

      double riskMoney  = AccountInfoDouble(ACCOUNT_EQUITY) * m_riskPct / 100.0;
      double lossPerLot = dist / tickSize * tickVal;
      if(lossPerLot <= 0)
         return SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);

      double lots = NormalizeVolume(riskMoney / lossPerLot);

      // margin guard: shrink until the position actually fits
      ENUM_ORDER_TYPE type = (direction > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
      double vstep = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      double vmin  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      if(vstep <= 0)
         vstep = 0.01;
      double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
      for(int guard = 0; guard < 200 && lots >= vmin; guard++)
        {
         double margin = 0;
         if(!OrderCalcMargin(type, m_symbol, lots, entry, margin))
            break;
         if(margin <= freeMargin * 0.90)
            break;
         lots = NormalizeVolume(lots - vstep);
        }
      return lots;
     }

   //+---------------------------------------------------------------+
   //| Lifetime stats grouped by position (partials count once)      |
   //+---------------------------------------------------------------+
   void              RefreshStats(void)
     {
      SBotStats s;
      ZeroMemory(s);
      s.openCount = OpenPositions();
      s.floating  = FloatingPL();

      if(HistorySelect(0, TimeCurrent() + 60))
        {
         long   ids[];
         double pl[];
         bool   hasOut[];
         int n = 0;
         int total = HistoryDealsTotal();
         for(int i = 0; i < total; i++)
           {
            ulong ticket = HistoryDealGetTicket(i);
            if(ticket == 0)
               continue;
            if((ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_magic)
               continue;
            if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_symbol)
               continue;
            long pid   = HistoryDealGetInteger(ticket, DEAL_POSITION_ID);
            long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
            double p = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                     + HistoryDealGetDouble(ticket, DEAL_SWAP)
                     + HistoryDealGetDouble(ticket, DEAL_COMMISSION);
            int idx = -1;
            for(int j = 0; j < n; j++)
               if(ids[j] == pid) { idx = j; break; }
            if(idx < 0)
              {
               n++;
               ArrayResize(ids, n);
               ArrayResize(pl, n);
               ArrayResize(hasOut, n);
               idx = n - 1;
               ids[idx] = pid;
               pl[idx] = 0;
               hasOut[idx] = false;
              }
            pl[idx] += p;
            if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
               hasOut[idx] = true;
           }
         for(int j = 0; j < n; j++)
           {
            if(!hasOut[j])
               continue;   // still-open position, not a finished trade yet
            s.total++;
            s.net += pl[j];
            if(pl[j] > 0)
              {
               s.wins++;
               s.grossProfit += pl[j];
              }
            else if(pl[j] < 0)
              {
               s.losses++;
               s.grossLoss += pl[j];
              }
           }
        }
      m_stats = s;
     }

   void              GetStats(SBotStats &out) const { out = m_stats; }
  };

#endif // FXFAMPRO_RISKMANAGER_MQH
