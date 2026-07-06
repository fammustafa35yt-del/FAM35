//+------------------------------------------------------------------+
//|                                                   WaveEngine.mqh |
//|  FX.FAMPRO - Elliott Wave analysis engine                        |
//|                                                                  |
//|  1. Builds confirmed swing points (ZigZag-style pivots filtered  |
//|     by an ATR-based minimum move).                               |
//|  2. Labels the most recent swings and validates them against the |
//|     classic Elliott rules + Fibonacci ratios:                    |
//|       - Wave 2 never retraces more than 100% of wave 1           |
//|         (accepted zone 23.6% .. 90%).                            |
//|       - Wave 3 is never the shortest impulse wave.               |
//|       - Wave 4 does not overlap wave 1 price territory.          |
//|       - Corrections: B retraces 30-90% of A, C ~ 0.7-2.2 x A.    |
//|  3. Emits the current phase with a quality score, a Fibonacci    |
//|     target and an invalidation price.                            |
//|                                                                  |
//|  Bearish patterns are analysed in "mirrored" price space         |
//|  (price * -1) so bullish and bearish share one code path.        |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_WAVEENGINE_MQH
#define FXFAMPRO_WAVEENGINE_MQH

#include "Common.mqh"

struct SSwing
  {
   datetime          time;
   double            price;
   int               bar;      // series index at detection time
   bool              isHigh;
  };

class CWaveEngine
  {
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_tf;
   int               m_depth;        // pivot confirmation bars each side
   int               m_maxBars;      // scan window
   double            m_minMoveMult;  // minimum swing size in ATR multiples
   SSwing            m_swings[];     // chronological, last element = newest
   SWaveResult       m_last;

   //--- mirrored-space accessors: k = 0 newest confirmed swing
   double            P(int k, int dir) const
     {
      return dir * m_swings[ArraySize(m_swings) - 1 - k].price;
     }
   //--- is swing k a "top" in mirrored space?
   bool              IsTop(int k, int dir) const
     {
      bool h = m_swings[ArraySize(m_swings) - 1 - k].isHigh;
      return (dir > 0 ? h : !h);
     }
   int               Count(void) const { return ArraySize(m_swings); }

   //+---------------------------------------------------------------+
   //| Append a pivot keeping alternation + minimum move filter      |
   //+---------------------------------------------------------------+
   void              AddSwing(const SSwing &sw, double minMove)
     {
      int n = ArraySize(m_swings);
      if(n == 0)
        {
         ArrayResize(m_swings, 1);
         m_swings[0] = sw;
         return;
        }
      SSwing last = m_swings[n - 1];
      if(last.isHigh == sw.isHigh)
        {
         // same type: keep the more extreme pivot
         bool better = (sw.isHigh ? sw.price > last.price : sw.price < last.price);
         if(better)
            m_swings[n - 1] = sw;
         return;
        }
      // opposite type: require a meaningful move, else ignore the noise
      if(MathAbs(sw.price - last.price) < minMove)
         return;
      ArrayResize(m_swings, n + 1);
      m_swings[n] = sw;
     }

public:
                     CWaveEngine(void)
     {
      m_last.phase = WAVE_PHASE_NONE;
     }

   void              Configure(const string symbol, ENUM_TIMEFRAMES tf,
                               int depth, int maxBars, double minMoveAtrMult)
     {
      m_symbol      = symbol;
      m_tf          = (tf == PERIOD_CURRENT ? (ENUM_TIMEFRAMES)_Period : tf);
      m_depth       = MathMax(2, depth);
      m_maxBars     = MathMax(100, maxBars);
      m_minMoveMult = minMoveAtrMult;
     }

   void              SetDepth(int depth, double minMoveAtrMult)
     {
      m_depth       = MathMax(2, depth);
      m_minMoveMult = minMoveAtrMult;
     }

   int               SwingCount(void) const { return ArraySize(m_swings); }
   SWaveResult       LastResult(void) const { return m_last; }

   //+---------------------------------------------------------------+
   //| Rebuild the swing map from recent bars                        |
   //+---------------------------------------------------------------+
   bool              Calculate(double atr)
     {
      ArrayResize(m_swings, 0);
      if(atr <= 0)
         return false;

      int avail = Bars(m_symbol, m_tf);
      if(avail < m_depth * 4 + 10)
         return false;
      int want = MathMin(m_maxBars + m_depth + 2, avail - 2);

      double hi[], lo[];
      datetime tm[];
      ArraySetAsSeries(hi, true);
      ArraySetAsSeries(lo, true);
      ArraySetAsSeries(tm, true);
      if(CopyHigh(m_symbol, m_tf, 0, want, hi) != want)  return false;
      if(CopyLow(m_symbol, m_tf, 0, want, lo)  != want)  return false;
      if(CopyTime(m_symbol, m_tf, 0, want, tm) != want)  return false;

      double minMove = atr * m_minMoveMult;

      // chronological scan: oldest (largest series index) -> newest.
      // a pivot at index i needs m_depth bars on BOTH sides, so the
      // newest possible pivot sits at index m_depth (already confirmed).
      for(int i = want - m_depth - 1; i >= m_depth; i--)
        {
         bool isPivotHigh = true;
         bool isPivotLow  = true;
         for(int k = 1; k <= m_depth && (isPivotHigh || isPivotLow); k++)
           {
            if(hi[i] < hi[i - k] || hi[i] < hi[i + k])
               isPivotHigh = false;
            if(lo[i] > lo[i - k] || lo[i] > lo[i + k])
               isPivotLow = false;
           }
         if(isPivotHigh && isPivotLow)
            continue;   // degenerate flat bar, skip

         if(isPivotHigh)
           {
            SSwing sw;
            sw.time = tm[i];
            sw.price = hi[i];
            sw.bar = i;
            sw.isHigh = true;
            AddSwing(sw, minMove);
           }
         else if(isPivotLow)
           {
            SSwing sw;
            sw.time = tm[i];
            sw.price = lo[i];
            sw.bar = i;
            sw.isHigh = false;
            AddSwing(sw, minMove);
           }
        }

      // keep only the most recent 14 swings
      int n = ArraySize(m_swings);
      if(n > 14)
        {
         for(int i = 0; i < 14; i++)
            m_swings[i] = m_swings[n - 14 + i];
         ArrayResize(m_swings, 14);
        }
      return (ArraySize(m_swings) >= 3);
     }

   //+---------------------------------------------------------------+
   //| Wave 2 completed -> wave 3 entry                              |
   //| Pattern (old->new): bottom L1, top H1, bottom L2              |
   //+---------------------------------------------------------------+
   bool              TryWave2(int dir, double atr, double close1, SWaveResult &out)
     {
      if(Count() < 3)
         return false;
      if(!(!IsTop(2, dir) && IsTop(1, dir) && !IsTop(0, dir)))
         return false;

      double L1 = P(2, dir), H1 = P(1, dir), L2 = P(0, dir);
      double c  = dir * close1;
      double w1 = H1 - L1;
      if(w1 <= 0)
         return false;
      if(L2 <= L1)                       // rule: wave 2 never below wave 1 start
         return false;
      double r = (H1 - L2) / w1;         // wave 2 retracement of wave 1
      if(r < 0.236 || r > 0.90)
         return false;
      if(w1 < atr * 1.5)                 // impulse must be meaningful
         return false;
      if(c <= L2)                        // price must be turning with the trend
         return false;
      if(c > H1 + 0.382 * w1)            // too late, wave 3 already ran
         return false;

      double q = 55.0;
      if(r >= 0.382 && r <= 0.786) q += 15.0;   // golden pullback zone
      if(w1 >= atr * 3.0)          q += 10.0;   // strong wave 1
      if(c < H1)                   q += 5.0;    // early entry, best R:R

      out.phase        = WAVE_PHASE_W2_END;
      out.direction    = dir;
      out.quality      = MathMin(q, 90.0);
      out.target       = dir * (L2 + 1.618 * w1);   // classic wave 3 projection
      out.invalidation = dir * L1;
      out.text         = (dir > 0 ? "W2 pullback done (bull)" : "W2 rally done (bear)");
      return true;
     }

   //+---------------------------------------------------------------+
   //| Wave 4 completed -> wave 5 entry                              |
   //| Pattern: bottom L0, top H0, bottom L1, top H1, bottom L2      |
   //+---------------------------------------------------------------+
   bool              TryWave4(int dir, double atr, double close1, SWaveResult &out)
     {
      if(Count() < 5)
         return false;
      if(!(!IsTop(4, dir) && IsTop(3, dir) && !IsTop(2, dir) && IsTop(1, dir) && !IsTop(0, dir)))
         return false;

      double L0 = P(4, dir), H0 = P(3, dir), L1 = P(2, dir), H1 = P(1, dir), L2 = P(0, dir);
      double c  = dir * close1;
      double w1 = H0 - L0;
      double w3 = H1 - L1;
      if(w1 <= 0 || w3 <= 0)
         return false;
      if(L1 <= L0)                 // wave 2 held above wave 1 start
         return false;
      if(H1 <= H0)                 // wave 3 made a new extreme
         return false;
      if(w3 < 0.9 * w1)            // wave 3 must not be clearly the shortest
         return false;
      if(L2 <= H0)                 // rule: wave 4 must NOT overlap wave 1
         return false;
      double r4 = (H1 - L2) / w3;  // wave 4 retracement of wave 3
      if(r4 < 0.20 || r4 > 0.62)
         return false;
      if(c <= L2)
         return false;
      if(c > H1 + 0.1 * w3)        // wave 5 already broke out too far
         return false;
      if(w3 < atr * 2.0)
         return false;

      double q = 50.0;
      if(w3 >= 1.618 * w1)         q += 12.0;   // extended wave 3
      if(r4 >= 0.30 && r4 <= 0.50) q += 13.0;   // typical shallow wave 4

      out.phase        = WAVE_PHASE_W4_END;
      out.direction    = dir;
      out.quality      = MathMin(q, 85.0);
      out.target       = dir * (L2 + MathMin(w1, 0.618 * w3));  // w5 ~ w1 / 0.618*w3
      out.invalidation = dir * H0;   // overlap of wave 1 kills the count
      out.text         = (dir > 0 ? "W4 dip done (bull)" : "W4 bounce done (bear)");
      return true;
     }

   //+---------------------------------------------------------------+
   //| A-B-C correction completed -> trend resumption entry          |
   //| Pattern: top Pk, bottom A, top B, bottom C                    |
   //+---------------------------------------------------------------+
   bool              TryAbcEnd(int dir, double atr, double close1, SWaveResult &out)
     {
      if(Count() < 4)
         return false;
      if(!(IsTop(3, dir) && !IsTop(2, dir) && IsTop(1, dir) && !IsTop(0, dir)))
         return false;

      double Pk = P(3, dir), A = P(2, dir), B = P(1, dir), C = P(0, dir);
      double c  = dir * close1;
      double a  = Pk - A;
      if(a <= 0)
         return false;
      if(B >= Pk)                     // B is a lower high
         return false;
      if(C >= A)                      // C extends below A
         return false;
      double bRetr = (B - A) / a;     // B retracement of A
      if(bRetr < 0.30 || bRetr > 0.90)
         return false;
      double cLen = B - C;
      double ratio = cLen / a;        // C vs A relation
      if(ratio < 0.70 || ratio > 2.20)
         return false;
      if(a < atr * 1.5)
         return false;
      if(c <= C + 0.236 * cLen)       // needs a confirmed turn off the C low
         return false;
      if(c >= B)                      // too late, correction already reclaimed
         return false;

      double q = 50.0;
      if(ratio >= 0.90 && ratio <= 1.30)      q += 12.0;  // zigzag equality C=A
      else if(ratio >= 1.50 && ratio <= 1.80) q += 8.0;   // C = 1.618 A
      if(bRetr >= 0.50 && bRetr <= 0.786)     q += 8.0;

      out.phase        = WAVE_PHASE_ABC_END;
      out.direction    = dir;
      out.quality      = MathMin(q, 85.0);
      out.target       = dir * (C + a);       // measured move of wave A
      out.invalidation = dir * C;
      out.text         = (dir > 0 ? "ABC correction done (bull)" : "ABC rally done (bear)");
      return true;
     }

   //+---------------------------------------------------------------+
   //| 5-wave impulse complete: warns that the move is exhausted.    |
   //| Not traded directly; used as an exit / caution flag.          |
   //+---------------------------------------------------------------+
   bool              TryImpulseDone(int dir, double close1, SWaveResult &out)
     {
      if(Count() < 6)
         return false;
      if(!(!IsTop(5, dir) && IsTop(4, dir) && !IsTop(3, dir) && IsTop(2, dir) && !IsTop(1, dir) && IsTop(0, dir)))
         return false;

      double L0 = P(5, dir), H0 = P(4, dir), L1 = P(3, dir), H1 = P(2, dir), L2 = P(1, dir), H2 = P(0, dir);
      double c  = dir * close1;
      double w1 = H0 - L0, w3 = H1 - L1, w5 = H2 - L2;
      if(w1 <= 0 || w3 <= 0 || w5 <= 0)
         return false;
      if(H1 <= H0 || H2 <= H1)          // waves 3 and 5 made new extremes
         return false;
      if(L1 <= L0)
         return false;
      if(w3 < w1 && w3 < w5)            // rule: wave 3 never the shortest
         return false;
      if(c >= L2)                       // reversal confirmed only below wave-4 low
         return false;

      out.phase        = WAVE_PHASE_IMPULSE_DONE;
      out.direction    = -dir;                       // correction expected
      out.quality      = 55.0;
      out.target       = dir * (H2 - 0.382 * (H2 - L0));
      out.invalidation = dir * H2;
      out.text         = (dir > 0 ? "5 waves up complete" : "5 waves down complete");
      return true;
     }

   //+---------------------------------------------------------------+
   //| Run the full analysis, keep the best-quality valid pattern    |
   //+---------------------------------------------------------------+
   SWaveResult       Analyze(double atr)
     {
      SWaveResult best;
      best.phase = WAVE_PHASE_NONE;
      best.direction = 0;
      best.quality = 0;
      best.target = 0;
      best.invalidation = 0;
      best.text = "-";

      double close1 = iClose(m_symbol, m_tf, 1);
      if(close1 <= 0 || ArraySize(m_swings) < 3)
        {
         m_last = best;
         return best;
        }

      SWaveResult r;
      for(int d = 0; d < 2; d++)
        {
         int dir = (d == 0 ? 1 : -1);
         if(TryWave2(dir, atr, close1, r) && r.quality > best.quality)
            best = r;
         if(TryWave4(dir, atr, close1, r) && r.quality > best.quality)
            best = r;
         if(TryAbcEnd(dir, atr, close1, r) && r.quality > best.quality)
            best = r;
         if(TryImpulseDone(dir, close1, r) && r.quality > best.quality)
            best = r;
        }
      m_last = best;
      return best;
     }
  };

#endif // FXFAMPRO_WAVEENGINE_MQH
