//+------------------------------------------------------------------+
//|                                                 SignalEngine.mqh |
//|  FX.FAMPRO - entry decision engine                               |
//|  Combines: Elliott wave phase + trend alignment (chart TF and    |
//|  higher TF) + ADX strength + RSI momentum into one confluence    |
//|  score. Nothing is traded unless the score passes the threshold  |
//|  -> entries are studied, never random.                           |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_SIGNALENGINE_MQH
#define FXFAMPRO_SIGNALENGINE_MQH

#include "Common.mqh"
#include "WaveEngine.mqh"
#include "TrendEngine.mqh"

class CSignalEngine
  {
private:
   CWaveEngine      *m_wave;
   CTrendEngine     *m_trend;
   string            m_symbol;
   double            m_minScore;
   double            m_rr;

public:
   void              Init(CWaveEngine *wave, CTrendEngine *trend,
                          const string symbol, double minScore, double rr)
     {
      m_wave     = wave;
      m_trend    = trend;
      m_symbol   = symbol;
      m_minScore = minScore;
      m_rr       = rr;
     }

   void              SetMinScore(double s) { m_minScore = s; }

   //+---------------------------------------------------------------+
   //| Evaluate the market. Returns true when a valid trade setup    |
   //| exists. SL depends on the mode:                               |
   //|   scalp : ATR-based stop                                      |
   //|   swing : beyond the wave invalidation level                  |
   //| TP is always risk * m_rr (the 1:3 rule).                      |
   //+---------------------------------------------------------------+
   bool              Evaluate(ENUM_FP_TRADE_MODE mode, ENUM_FP_DIRECTION allowedDir,
                              double scalpAtrMult, double swingBufferAtrMult,
                              SSignal &out)
     {
      out.valid = false;
      out.reason = "";
      if(m_wave == NULL || m_trend == NULL || !m_trend.Ready())
         return false;

      double atr = m_trend.Atr();
      if(atr <= 0)
         return false;

      SWaveResult wr = m_wave.Analyze(atr);
      if(wr.phase == WAVE_PHASE_NONE || wr.phase == WAVE_PHASE_IMPULSE_DONE)
         return false;   // impulse-done is an exhaustion warning, not an entry

      int dir      = wr.direction;
      int trendDir = m_trend.Direction();
      int htfDir   = m_trend.HtfDirection();

      // --- direction permission (user control: buy / sell / both)
      if(allowedDir == FP_DIR_BUY_ONLY && dir < 0)   return false;
      if(allowedDir == FP_DIR_SELL_ONLY && dir > 0)  return false;

      // --- trend alignment rules
      if(wr.phase == WAVE_PHASE_ABC_END)
        {
         // a correction pulls the local trend against us: rely on the HTF
         if(htfDir != dir)
            return false;
        }
      else
        {
         if(trendDir != dir && !(trendDir == 0 && htfDir == dir))
            return false;
        }

      // --- RSI momentum filter: enter with the turn, avoid exhaustion
      double rsi     = m_trend.Rsi();
      double rsiPrev = m_trend.RsiPrev();
      if(dir > 0)
        {
         if(rsi >= 72.0)          return false;   // overbought
         if(rsi < rsiPrev - 0.5)  return false;   // momentum still falling
        }
      else
        {
         if(rsi <= 28.0)          return false;   // oversold
         if(rsi > rsiPrev + 0.5)  return false;   // momentum still rising
        }

      // --- confluence score
      double score = wr.quality;
      if(trendDir == dir)               score += 15.0;
      if(htfDir == dir)                 score += 10.0;
      double adx = m_trend.Adx();
      if(adx >= 25.0)                   score += 10.0;
      else if(adx >= 20.0)              score += 5.0;
      if(dir > 0 && rsi > rsiPrev)      score += 5.0;
      if(dir < 0 && rsi < rsiPrev)      score += 5.0;
      score = MathMin(score, 100.0);
      if(score < m_minScore)
         return false;

      // --- prices
      double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      double entry = (dir > 0 ? SymbolInfoDouble(m_symbol, SYMBOL_ASK)
                              : SymbolInfoDouble(m_symbol, SYMBOL_BID));
      if(entry <= 0 || point <= 0)
         return false;

      double sl;
      if(mode == FP_MODE_SCALP)
        {
         sl = entry - dir * atr * scalpAtrMult;
        }
      else
        {
         // swing: hide the stop behind the pattern invalidation level
         sl = wr.invalidation - dir * atr * swingBufferAtrMult;
         double dist = MathAbs(entry - sl);
         // sanity: cap an unreasonably wide swing stop at 3 x ATR-based stop
         double maxDist = atr * scalpAtrMult * 3.0;
         if(dist > maxDist)
            sl = entry - dir * maxDist;
        }

      // --- respect the broker minimum stop distance
      long stopsLevel = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist = (stopsLevel + 2) * point;
      if(MathAbs(entry - sl) < minDist)
         sl = entry - dir * minDist;

      int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      double risk = MathAbs(entry - sl);
      double tp   = entry + dir * risk * m_rr;

      out.valid     = true;
      out.direction = dir;
      out.score     = score;
      out.entry     = NormalizeDouble(entry, digits);
      out.sl        = NormalizeDouble(sl, digits);
      out.tp        = NormalizeDouble(tp, digits);
      out.phase     = wr.phase;
      out.reason    = StringFormat("%s | score %.0f | trend %s | HTF %s | ADX %.1f | RSI %.1f",
                                   wr.text, score,
                                   (trendDir > 0 ? "UP" : trendDir < 0 ? "DOWN" : "FLAT"),
                                   (htfDir > 0 ? "UP" : htfDir < 0 ? "DOWN" : "FLAT"),
                                   adx, rsi);
      return true;
     }
  };

#endif // FXFAMPRO_SIGNALENGINE_MQH
