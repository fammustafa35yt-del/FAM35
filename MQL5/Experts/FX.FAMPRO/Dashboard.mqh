//+------------------------------------------------------------------+
//|                                                    Dashboard.mqh |
//|  FX.FAMPRO - on-chart control panel                              |
//|  Shows bot status, trend, wave phase, AI verdicts and lifetime   |
//|  statistics. Three buttons give live personal control:           |
//|    [POWER]     start / pause new entries                         |
//|    [MODE]      scalp <-> swing                                   |
//|    [DIRECTION] both -> buy only -> sell only                     |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_DASHBOARD_MQH
#define FXFAMPRO_DASHBOARD_MQH

#include "Common.mqh"

class CDashboard
  {
private:
   long              m_chart;
   string            m_prefix;
   int               m_x, m_y;
   int               m_width;
   int               m_rowH;
   int               m_fontSize;
   bool              m_created;

   color             m_bg, m_border, m_title, m_label, m_value;
   color             m_good, m_bad, m_warn;

   string            Name(const string id) const { return m_prefix + id; }

   //+---------------------------------------------------------------+
   void              CreateRect(const string id, int x, int y, int w, int h,
                                color bg, color border)
     {
      string name = Name(id);
      ObjectCreate(m_chart, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(m_chart, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(m_chart, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(m_chart, name, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(m_chart, name, OBJPROP_XSIZE, w);
      ObjectSetInteger(m_chart, name, OBJPROP_YSIZE, h);
      ObjectSetInteger(m_chart, name, OBJPROP_BGCOLOR, bg);
      ObjectSetInteger(m_chart, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(m_chart, name, OBJPROP_COLOR, border);
      ObjectSetInteger(m_chart, name, OBJPROP_BACK, false);
      ObjectSetInteger(m_chart, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(m_chart, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(m_chart, name, OBJPROP_ZORDER, 0);
     }

   //+---------------------------------------------------------------+
   void              CreateLabel(const string id, int x, int y, const string text,
                                 color clr, int fontSize, bool bold = false)
     {
      string name = Name(id);
      ObjectCreate(m_chart, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(m_chart, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(m_chart, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(m_chart, name, OBJPROP_YDISTANCE, y);
      ObjectSetString(m_chart, name, OBJPROP_TEXT, text);
      ObjectSetString(m_chart, name, OBJPROP_FONT, bold ? "Arial Black" : "Arial");
      ObjectSetInteger(m_chart, name, OBJPROP_FONTSIZE, fontSize);
      ObjectSetInteger(m_chart, name, OBJPROP_COLOR, clr);
      ObjectSetInteger(m_chart, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(m_chart, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(m_chart, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(m_chart, name, OBJPROP_ZORDER, 1);
     }

   //+---------------------------------------------------------------+
   void              CreateButton(const string id, int x, int y, int w, int h,
                                  const string text, color bg)
     {
      string name = Name(id);
      ObjectCreate(m_chart, name, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(m_chart, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(m_chart, name, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(m_chart, name, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(m_chart, name, OBJPROP_XSIZE, w);
      ObjectSetInteger(m_chart, name, OBJPROP_YSIZE, h);
      ObjectSetString(m_chart, name, OBJPROP_TEXT, text);
      ObjectSetString(m_chart, name, OBJPROP_FONT, "Arial");
      ObjectSetInteger(m_chart, name, OBJPROP_FONTSIZE, m_fontSize);
      ObjectSetInteger(m_chart, name, OBJPROP_BGCOLOR, bg);
      ObjectSetInteger(m_chart, name, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(m_chart, name, OBJPROP_BORDER_COLOR, clrDimGray);
      ObjectSetInteger(m_chart, name, OBJPROP_STATE, false);
      ObjectSetInteger(m_chart, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(m_chart, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(m_chart, name, OBJPROP_ZORDER, 2);
     }

   //+---------------------------------------------------------------+
   void              SetText(const string id, const string text, color clr)
     {
      string name = Name(id);
      ObjectSetString(m_chart, name, OBJPROP_TEXT, text);
      ObjectSetInteger(m_chart, name, OBJPROP_COLOR, clr);
     }

   void              SetButton(const string id, const string text, color bg)
     {
      string name = Name(id);
      ObjectSetString(m_chart, name, OBJPROP_TEXT, text);
      ObjectSetInteger(m_chart, name, OBJPROP_BGCOLOR, bg);
      ObjectSetInteger(m_chart, name, OBJPROP_STATE, false);
     }

   //--- create one "Label: value" row, returns y of next row
   int               Row(const string id, int y, const string labelText)
     {
      CreateLabel("L_" + id, m_x + 10, y, labelText, m_label, m_fontSize);
      CreateLabel("V_" + id, m_x + 105, y, "-", m_value, m_fontSize);
      return y + m_rowH;
     }

public:
                     CDashboard(void) : m_created(false) {}

   //+---------------------------------------------------------------+
   void              Create(long chart, int x, int y, int fontSize)
     {
      m_chart    = chart;
      m_prefix   = "FXFP_";
      m_x        = x;
      m_y        = y;
      m_width    = 300;
      m_rowH     = 17;
      m_fontSize = fontSize;

      m_bg     = (color)C'16,20,30';
      m_border = (color)C'70,80,100';
      m_title  = clrGold;
      m_label  = (color)C'150,160,180';
      m_value  = clrWhiteSmoke;
      m_good   = clrLimeGreen;
      m_bad    = clrTomato;
      m_warn   = clrOrange;

      int rows = 13;
      int height = 30 + rows * m_rowH + 46;
      CreateRect("BG", m_x, m_y, m_width, height, m_bg, m_border);
      CreateLabel("TITLE", m_x + 10, m_y + 6, "FX.FAMPRO", m_title, m_fontSize + 3, true);
      CreateLabel("TITLE2", m_x + 128, m_y + 9, "Gold Elliott-Wave AI Bot", m_label, m_fontSize - 1);

      int yy = m_y + 30;
      yy = Row("STATUS", yy, "Status");
      yy = Row("MODE",   yy, "Mode");
      yy = Row("DIR",    yy, "Direction");
      yy = Row("TREND",  yy, "Trend");
      yy = Row("WAVE",   yy, "Wave");
      yy = Row("AI",     yy, "AI");
      yy = Row("AILAST", yy, "AI verdict");
      yy = Row("OPEN",   yy, "Open");
      yy = Row("TRADES", yy, "Trades");
      yy = Row("WINLOSS",yy, "Win / Loss");
      yy = Row("NET",    yy, "Net P/L");
      yy = Row("MKT",    yy, "Spread/Eq");
      yy = Row("EVENT",  yy, "Last event");

      int bw = (m_width - 40) / 3;
      int by = yy + 6;
      CreateButton("BTN_POWER", m_x + 10, by, bw, 26, "STOP", clrFireBrick);
      CreateButton("BTN_MODE", m_x + 20 + bw, by, bw, 26, "SWING", clrDarkSlateBlue);
      CreateButton("BTN_DIR", m_x + 30 + 2 * bw, by, bw, 26, "BOTH", clrTeal);

      m_created = true;
      ChartRedraw(m_chart);
     }

   //+---------------------------------------------------------------+
   void              Destroy(void)
     {
      if(!m_created)
         return;
      ObjectsDeleteAll(m_chart, m_prefix);
      ChartRedraw(m_chart);
      m_created = false;
     }

   //+---------------------------------------------------------------+
   void              Update(const SDashData &d)
     {
      if(!m_created)
         return;

      // status
      string st;
      color  stc;
      if(!d.enabled)                     { st = "PAUSED (no new trades)"; stc = m_warn; }
      else if(!d.inHours)                { st = "OUT OF TRADING HOURS";   stc = m_warn; }
      else if(StringLen(d.blockReason) > 0) { st = "BLOCKED: " + d.blockReason; stc = m_bad; }
      else                               { st = "RUNNING";                stc = m_good; }
      SetText("V_STATUS", st, stc);

      SetText("V_MODE", d.mode == FP_MODE_SCALP ? "SCALP" : "SWING", m_value);

      string dirTxt = (d.direction == FP_DIR_BUY_ONLY ? "BUY ONLY" :
                       d.direction == FP_DIR_SELL_ONLY ? "SELL ONLY" : "BUY & SELL");
      color dirClr = (d.direction == FP_DIR_BUY_ONLY ? m_good :
                      d.direction == FP_DIR_SELL_ONLY ? m_bad : m_value);
      SetText("V_DIR", dirTxt, dirClr);

      string trendTxt = StringFormat("%s | HTF %s | ADX %.0f",
                        d.trend > 0 ? "UP" : d.trend < 0 ? "DOWN" : "RANGE",
                        d.htfTrend > 0 ? "UP" : d.htfTrend < 0 ? "DOWN" : "RANGE",
                        d.adx);
      color trendClr = (d.trend > 0 ? m_good : d.trend < 0 ? m_bad : m_value);
      SetText("V_TREND", trendTxt, trendClr);

      string waveTxt = d.waveText;
      if(d.waveScore > 0)
         waveTxt += StringFormat(" (q %.0f)", d.waveScore);
      SetText("V_WAVE", waveTxt, m_value);

      SetText("V_AI", d.aiEnabled ? "ON  " + d.aiModel : "OFF", d.aiEnabled ? m_good : m_label);
      SetText("V_AILAST", d.aiLast, m_value);

      SetText("V_OPEN", StringFormat("%d position(s) | float %.2f",
              d.stats.openCount, d.stats.floating),
              d.stats.floating >= 0 ? m_good : m_bad);

      double wr = (d.stats.wins + d.stats.losses > 0)
                  ? 100.0 * d.stats.wins / (d.stats.wins + d.stats.losses) : 0.0;
      SetText("V_TRADES", StringFormat("%d total | win rate %.1f%%", d.stats.total, wr), m_value);
      SetText("V_WINLOSS", StringFormat("%d win (+%.2f) / %d loss (%.2f)",
              d.stats.wins, d.stats.grossProfit, d.stats.losses, d.stats.grossLoss), m_value);
      SetText("V_NET", StringFormat("%.2f %s", d.stats.net, AccountInfoString(ACCOUNT_CURRENCY)),
              d.stats.net >= 0 ? m_good : m_bad);

      SetText("V_MKT", StringFormat("%d pts | %.2f | %s", d.spreadPoints, d.equity, d.sessionText), m_value);
      SetText("V_EVENT", d.lastEvent, m_label);

      // buttons reflect the NEXT action / current state
      SetButton("BTN_POWER", d.enabled ? "STOP" : "START", d.enabled ? clrFireBrick : clrSeaGreen);
      SetButton("BTN_MODE", d.mode == FP_MODE_SCALP ? "SCALP" : "SWING", clrDarkSlateBlue);
      SetButton("BTN_DIR", (d.direction == FP_DIR_BUY_ONLY ? "BUY" :
                            d.direction == FP_DIR_SELL_ONLY ? "SELL" : "BOTH"), clrTeal);

      ChartRedraw(m_chart);
     }

   //+---------------------------------------------------------------+
   //| Map a chart click to a dashboard action                       |
   //+---------------------------------------------------------------+
   ENUM_FP_ACTION    OnChartEvent(const int id, const string sparam)
     {
      if(!m_created || id != CHARTEVENT_OBJECT_CLICK)
         return FP_ACT_NONE;
      if(sparam == Name("BTN_POWER"))
        {
         ObjectSetInteger(m_chart, sparam, OBJPROP_STATE, false);
         return FP_ACT_POWER;
        }
      if(sparam == Name("BTN_MODE"))
        {
         ObjectSetInteger(m_chart, sparam, OBJPROP_STATE, false);
         return FP_ACT_MODE;
        }
      if(sparam == Name("BTN_DIR"))
        {
         ObjectSetInteger(m_chart, sparam, OBJPROP_STATE, false);
         return FP_ACT_DIRECTION;
        }
      return FP_ACT_NONE;
     }
  };

#endif // FXFAMPRO_DASHBOARD_MQH
