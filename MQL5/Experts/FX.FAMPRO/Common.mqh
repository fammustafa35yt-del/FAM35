//+------------------------------------------------------------------+
//|                                                       Common.mqh |
//|  FX.FAMPRO - shared enums, structs and helpers                   |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_COMMON_MQH
#define FXFAMPRO_COMMON_MQH

//--- trading mode (user controllable from inputs + dashboard button)
enum ENUM_FP_TRADE_MODE
  {
   FP_MODE_SCALP = 0,   // Scalping
   FP_MODE_SWING = 1    // Swing
  };

//--- direction mode (user controllable from inputs + dashboard button)
enum ENUM_FP_DIRECTION
  {
   FP_DIR_BOTH      = 0,   // Buy & Sell
   FP_DIR_BUY_ONLY  = 1,   // Buy only
   FP_DIR_SELL_ONLY = 2    // Sell only
  };

//--- how the AI verdict is used
enum ENUM_FP_AI_MODE
  {
   FP_AI_ADVISORY = 0,   // Advisory (trade even if AI unreachable)
   FP_AI_REQUIRED = 1    // Required (skip trade if AI unreachable/rejects)
  };

//--- Elliott wave phase detected by the wave engine
enum ENUM_WAVE_PHASE
  {
   WAVE_PHASE_NONE = 0,       // no tradable pattern
   WAVE_PHASE_W2_END,         // wave 2 ended -> enter for wave 3
   WAVE_PHASE_W4_END,         // wave 4 ended -> enter for wave 5
   WAVE_PHASE_ABC_END,        // A-B-C correction ended -> trend resumes
   WAVE_PHASE_IMPULSE_DONE    // 5-wave impulse complete -> reversal risk
  };

//--- dashboard button actions
enum ENUM_FP_ACTION
  {
   FP_ACT_NONE = 0,
   FP_ACT_POWER,
   FP_ACT_MODE,
   FP_ACT_DIRECTION
  };

//--- result of the wave analysis
struct SWaveResult
  {
   ENUM_WAVE_PHASE   phase;
   int               direction;      // +1 expected up, -1 expected down
   double            quality;        // 0..100 pattern quality
   double            target;         // fibonacci projection price
   double            invalidation;   // price where the pattern dies
   string            text;           // human readable description
  };

//--- a trade signal produced by the signal engine
struct SSignal
  {
   bool              valid;
   int               direction;      // +1 buy, -1 sell
   double            score;          // 0..100 confluence score
   double            entry;
   double            sl;
   double            tp;
   ENUM_WAVE_PHASE   phase;
   string            reason;
  };

//--- lifetime statistics of the bot (per magic+symbol)
struct SBotStats
  {
   int               total;
   int               wins;
   int               losses;
   double            grossProfit;
   double            grossLoss;
   double            net;
   double            floating;
   int               openCount;
  };

//--- everything the dashboard displays
struct SDashData
  {
   bool              enabled;
   bool              inHours;
   string            blockReason;    // "" if trading allowed
   ENUM_FP_TRADE_MODE mode;
   ENUM_FP_DIRECTION direction;
   int               trend;          // +1/-1/0 chart timeframe
   int               htfTrend;       // +1/-1/0 higher timeframe
   double            adx;
   string            waveText;
   double            waveScore;
   bool              aiEnabled;
   string            aiModel;
   string            aiLast;         // last AI verdict text
   SBotStats         stats;
   int               spreadPoints;
   double            equity;
   string            sessionText;
   string            lastEvent;
  };

//+------------------------------------------------------------------+
//| Pretty timeframe name: PERIOD_M15 -> "M15"                       |
//+------------------------------------------------------------------+
string FpTimeframeName(ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   int p = StringFind(s, "PERIOD_");
   if(p == 0)
      return StringSubstr(s, 7);
   return s;
  }

//+------------------------------------------------------------------+
//| Higher timeframe used for trend confirmation                     |
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES FpHigherTimeframe(ENUM_TIMEFRAMES tf)
  {
   if(tf == PERIOD_CURRENT)
      tf = (ENUM_TIMEFRAMES)_Period;
   switch(tf)
     {
      case PERIOD_M1:  return PERIOD_M15;
      case PERIOD_M2:
      case PERIOD_M3:
      case PERIOD_M4:
      case PERIOD_M5:  return PERIOD_H1;
      case PERIOD_M6:
      case PERIOD_M10:
      case PERIOD_M12:
      case PERIOD_M15: return PERIOD_H4;
      case PERIOD_M20:
      case PERIOD_M30:
      case PERIOD_H1:  return PERIOD_D1;
      case PERIOD_H2:
      case PERIOD_H3:
      case PERIOD_H4:  return PERIOD_D1;
      case PERIOD_H6:
      case PERIOD_H8:
      case PERIOD_H12: return PERIOD_W1;
      case PERIOD_D1:  return PERIOD_W1;
      case PERIOD_W1:  return PERIOD_MN1;
      default:         return PERIOD_MN1;
     }
  }

//+------------------------------------------------------------------+
//| Case-insensitive substring check                                 |
//+------------------------------------------------------------------+
bool FpContainsUpper(const string haystack, const string needleUpper)
  {
   string h = haystack;
   StringToUpper(h);
   return (StringFind(h, needleUpper) >= 0);
  }

//+------------------------------------------------------------------+
//| Does the symbol look like a gold instrument?                     |
//| Matches XAUUSD, XAUUSD.m, GOLD, GOLDmicro, XAUEUR, GLDUSD ...    |
//+------------------------------------------------------------------+
bool FpIsGoldSymbol(const string symbol)
  {
   if(FpContainsUpper(symbol, "XAU"))  return true;
   if(FpContainsUpper(symbol, "GOLD")) return true;
   if(FpContainsUpper(symbol, "GLD"))  return true;
   return false;
  }

//+------------------------------------------------------------------+
//| Wave phase -> short display text                                 |
//+------------------------------------------------------------------+
string FpPhaseName(ENUM_WAVE_PHASE phase)
  {
   switch(phase)
     {
      case WAVE_PHASE_W2_END:       return "Wave-2 end";
      case WAVE_PHASE_W4_END:       return "Wave-4 end";
      case WAVE_PHASE_ABC_END:      return "ABC end";
      case WAVE_PHASE_IMPULSE_DONE: return "Impulse done";
      default:                      return "-";
     }
  }

#endif // FXFAMPRO_COMMON_MQH
