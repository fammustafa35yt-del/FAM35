//+------------------------------------------------------------------+
//|                                                  TrendEngine.mqh |
//|  FX.FAMPRO - fast trend detection & adaptation                   |
//|  EMA structure + ADX strength + higher timeframe confirmation.   |
//|  All decision values are taken from CLOSED bars (shift 1) so the |
//|  bot reacts fast but does not flip-flop inside a forming candle. |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_TRENDENGINE_MQH
#define FXFAMPRO_TRENDENGINE_MQH

#include "Common.mqh"

class CTrendEngine
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   ENUM_TIMEFRAMES   m_htf;
   bool              m_useHtf;
   double            m_adxStrong;

   int               m_hEmaFast;
   int               m_hEmaSlow;
   int               m_hEmaFastHtf;
   int               m_hEmaSlowHtf;
   int               m_hAdx;
   int               m_hAtr;
   int               m_hRsi;

   // cached closed-bar values
   double            m_emaFast1, m_emaFast2;
   double            m_emaSlow1, m_emaSlow2;
   double            m_emaFastH1, m_emaSlowH1;
   double            m_adx, m_atr;
   double            m_rsi, m_rsiPrev;
   double            m_close1, m_closeH1;
   bool              m_ready;

   //--- copy one value from an indicator buffer (series index)
   bool              GetVal(int handle, int buffer, int shift, double &value)
     {
      double tmp[];
      if(CopyBuffer(handle, buffer, shift, 1, tmp) != 1)
         return false;
      value = tmp[0];
      return true;
     }

public:
                     CTrendEngine(void) : m_ready(false) {}

   //+---------------------------------------------------------------+
   bool              Init(const string symbol, ENUM_TIMEFRAMES tf,
                          int emaFastPeriod, int emaSlowPeriod,
                          int adxPeriod, int atrPeriod, int rsiPeriod,
                          bool useHtf, double adxStrong)
     {
      m_symbol    = symbol;
      m_tf        = (tf == PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : tf);
      m_htf       = FpHigherTimeframe(m_tf);
      m_useHtf    = useHtf;
      m_adxStrong = adxStrong;

      m_hEmaFast    = iMA(m_symbol, m_tf,  emaFastPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_hEmaSlow    = iMA(m_symbol, m_tf,  emaSlowPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_hEmaFastHtf = iMA(m_symbol, m_htf, emaFastPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_hEmaSlowHtf = iMA(m_symbol, m_htf, emaSlowPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_hAdx        = iADX(m_symbol, m_tf, adxPeriod);
      m_hAtr        = iATR(m_symbol, m_tf, atrPeriod);
      m_hRsi        = iRSI(m_symbol, m_tf, rsiPeriod, PRICE_CLOSE);

      if(m_hEmaFast == INVALID_HANDLE || m_hEmaSlow == INVALID_HANDLE ||
         m_hEmaFastHtf == INVALID_HANDLE || m_hEmaSlowHtf == INVALID_HANDLE ||
         m_hAdx == INVALID_HANDLE || m_hAtr == INVALID_HANDLE || m_hRsi == INVALID_HANDLE)
        {
         Print("FX.FAMPRO TrendEngine: failed to create indicator handles");
         return false;
        }
      return true;
     }

   //+---------------------------------------------------------------+
   void              Deinit(void)
     {
      if(m_hEmaFast    != INVALID_HANDLE) IndicatorRelease(m_hEmaFast);
      if(m_hEmaSlow    != INVALID_HANDLE) IndicatorRelease(m_hEmaSlow);
      if(m_hEmaFastHtf != INVALID_HANDLE) IndicatorRelease(m_hEmaFastHtf);
      if(m_hEmaSlowHtf != INVALID_HANDLE) IndicatorRelease(m_hEmaSlowHtf);
      if(m_hAdx        != INVALID_HANDLE) IndicatorRelease(m_hAdx);
      if(m_hAtr        != INVALID_HANDLE) IndicatorRelease(m_hAtr);
      if(m_hRsi        != INVALID_HANDLE) IndicatorRelease(m_hRsi);
     }

   //+---------------------------------------------------------------+
   //| Refresh cached values. Call once per tick.                    |
   //+---------------------------------------------------------------+
   bool              Update(void)
     {
      m_ready = false;
      if(!GetVal(m_hEmaFast, 0, 1, m_emaFast1))   return false;
      if(!GetVal(m_hEmaFast, 0, 2, m_emaFast2))   return false;
      if(!GetVal(m_hEmaSlow, 0, 1, m_emaSlow1))   return false;
      if(!GetVal(m_hEmaSlow, 0, 2, m_emaSlow2))   return false;
      if(!GetVal(m_hEmaFastHtf, 0, 1, m_emaFastH1)) return false;
      if(!GetVal(m_hEmaSlowHtf, 0, 1, m_emaSlowH1)) return false;
      if(!GetVal(m_hAdx, 0, 1, m_adx))            return false;
      if(!GetVal(m_hAtr, 0, 1, m_atr))            return false;
      if(!GetVal(m_hRsi, 0, 1, m_rsi))            return false;
      if(!GetVal(m_hRsi, 0, 2, m_rsiPrev))        return false;
      m_close1  = iClose(m_symbol, m_tf, 1);
      m_closeH1 = iClose(m_symbol, m_htf, 1);
      if(m_close1 <= 0 || m_closeH1 <= 0)
         return false;
      m_ready = true;
      return true;
     }

   bool              Ready(void) const { return m_ready; }

   //+---------------------------------------------------------------+
   //| Chart timeframe direction: +1 bull, -1 bear, 0 range          |
   //+---------------------------------------------------------------+
   int               Direction(void) const
     {
      if(!m_ready)
         return 0;
      if(m_emaFast1 > m_emaSlow1 && m_close1 > m_emaSlow1)
         return 1;
      if(m_emaFast1 < m_emaSlow1 && m_close1 < m_emaSlow1)
         return -1;
      // fast adaptation: price pushed decisively through both EMAs
      if(m_close1 > m_emaFast1 && m_close1 > m_emaSlow1 && m_close1 - m_emaSlow1 > m_atr)
         return 1;
      if(m_close1 < m_emaFast1 && m_close1 < m_emaSlow1 && m_emaSlow1 - m_close1 > m_atr)
         return -1;
      return 0;
     }

   //+---------------------------------------------------------------+
   //| Higher timeframe direction                                    |
   //+---------------------------------------------------------------+
   int               HtfDirection(void) const
     {
      if(!m_ready)
         return 0;
      if(!m_useHtf)
         return Direction();
      if(m_emaFastH1 > m_emaSlowH1 && m_closeH1 > m_emaSlowH1)
         return 1;
      if(m_emaFastH1 < m_emaSlowH1 && m_closeH1 < m_emaSlowH1)
         return -1;
      return 0;
     }

   //+---------------------------------------------------------------+
   bool              IsStrong(void) const { return (m_ready && m_adx >= m_adxStrong); }

   //--- true when trend has just flipped (EMA cross on last closed bar)
   bool              JustFlipped(void) const
     {
      if(!m_ready)
         return false;
      bool crossUp   = (m_emaFast2 <= m_emaSlow2 && m_emaFast1 > m_emaSlow1);
      bool crossDown = (m_emaFast2 >= m_emaSlow2 && m_emaFast1 < m_emaSlow1);
      return (crossUp || crossDown);
     }

   //--- strong confirmed trend against the given position direction
   bool              FlippedAgainst(int posDirection) const
     {
      int d = Direction();
      return (d != 0 && d == -posDirection && IsStrong());
     }

   double            Atr(void)     const { return m_atr; }
   double            Adx(void)     const { return m_adx; }
   double            Rsi(void)     const { return m_rsi; }
   double            RsiPrev(void) const { return m_rsiPrev; }
   double            Close1(void)  const { return m_close1; }
   ENUM_TIMEFRAMES   Htf(void)     const { return m_htf; }
  };

#endif // FXFAMPRO_TRENDENGINE_MQH
