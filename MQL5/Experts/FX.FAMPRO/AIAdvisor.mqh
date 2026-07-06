//+------------------------------------------------------------------+
//|                                                    AIAdvisor.mqh |
//|  FX.FAMPRO - AI trade advisor (Claude API over raw HTTPS)        |
//|                                                                  |
//|  Every candidate trade is sent to the model together with a      |
//|  market snapshot. The model answers with a JSON verdict:         |
//|     {"decision":"approve|reject","confidence":0-100,"reason":..} |
//|                                                                  |
//|  REQUIRED MT5 SETUP:                                             |
//|  Tools -> Options -> Expert Advisors -> "Allow WebRequest for    |
//|  listed URL" and add:  https://api.anthropic.com                 |
//|                                                                  |
//|  API reference: POST https://api.anthropic.com/v1/messages       |
//|  headers: x-api-key, anthropic-version: 2023-06-01               |
//+------------------------------------------------------------------+
#ifndef FXFAMPRO_AIADVISOR_MQH
#define FXFAMPRO_AIADVISOR_MQH

#include "Common.mqh"

struct SAIVerdict
  {
   bool              consulted;    // a request was actually made
   bool              ok;           // request + parse succeeded
   bool              approve;
   int               confidence;
   string            reason;
  };

class CAIAdvisor
  {
private:
   bool              m_enabled;
   string            m_endpoint;
   string            m_apiKey;
   string            m_model;
   int               m_timeoutMs;
   int               m_minConfidence;
   ENUM_FP_AI_MODE   m_mode;
   SAIVerdict        m_last;
   bool              m_testerWarned;

   //+---------------------------------------------------------------+
   //| Escape a string for embedding inside JSON                     |
   //+---------------------------------------------------------------+
   string            EscapeJson(const string src) const
     {
      string out = "";
      int len = StringLen(src);
      for(int i = 0; i < len; i++)
        {
         ushort ch = StringGetCharacter(src, i);
         if(ch == '"')       out += "\\\"";
         else if(ch == '\\') out += "\\\\";
         else if(ch == '\n') out += "\\n";
         else if(ch == '\r') out += " ";
         else if(ch == '\t') out += " ";
         else                out += ShortToString(ch);
        }
      return out;
     }

   //+---------------------------------------------------------------+
   //| Unescape the JSON string content returned by the API          |
   //+---------------------------------------------------------------+
   string            UnescapeJson(const string src) const
     {
      string out = "";
      int len = StringLen(src);
      for(int i = 0; i < len; i++)
        {
         ushort ch = StringGetCharacter(src, i);
         if(ch == '\\' && i + 1 < len)
           {
            ushort nx = StringGetCharacter(src, i + 1);
            if(nx == '"')       { out += "\"";  i++; continue; }
            if(nx == '\\')      { out += "\\";  i++; continue; }
            if(nx == 'n' || nx == 'r' || nx == 't') { out += " "; i++; continue; }
            if(nx == '/')       { out += "/";   i++; continue; }
           }
         out += ShortToString(ch);
        }
      return out;
     }

   //+---------------------------------------------------------------+
   //| Extract the value of "text":"..." handling escaped quotes     |
   //+---------------------------------------------------------------+
   bool              ExtractTextField(const string body, string &text) const
     {
      int p = StringFind(body, "\"text\":\"");
      if(p < 0)
         return false;
      int start = p + 8;
      int len = StringLen(body);
      string raw = "";
      for(int i = start; i < len; i++)
        {
         ushort ch = StringGetCharacter(body, i);
         if(ch == '\\' && i + 1 < len)
           {
            raw += ShortToString(ch);
            raw += ShortToString(StringGetCharacter(body, i + 1));
            i++;
            continue;
           }
         if(ch == '"')
            break;
         raw += ShortToString(ch);
        }
      text = UnescapeJson(raw);
      return (StringLen(text) > 0);
     }

   //+---------------------------------------------------------------+
   //| Read the first integer that appears after `key` in `src`      |
   //+---------------------------------------------------------------+
   int               ExtractIntAfter(const string src, const string key, int fallback) const
     {
      int p = StringFind(src, key);
      if(p < 0)
         return fallback;
      int len = StringLen(src);
      int i = p + StringLen(key);
      // skip to the first digit
      while(i < len)
        {
         ushort ch = StringGetCharacter(src, i);
         if(ch >= '0' && ch <= '9')
            break;
         if(ch == '}' || ch == ',')
            return fallback;
         i++;
        }
      long v = 0;
      bool got = false;
      while(i < len)
        {
         ushort ch = StringGetCharacter(src, i);
         if(ch < '0' || ch > '9')
            break;
         v = v * 10 + (ch - '0');
         got = true;
         i++;
        }
      return (got ? (int)v : fallback);
     }

   //+---------------------------------------------------------------+
   //| Extract a quoted string value after `key`                     |
   //+---------------------------------------------------------------+
   string            ExtractStringAfter(const string src, const string key) const
     {
      int p = StringFind(src, key);
      if(p < 0)
         return "";
      int q1 = StringFind(src, "\"", p + StringLen(key));
      // move past the colon to the opening quote of the value
      int colon = StringFind(src, ":", p);
      if(colon < 0)
         return "";
      q1 = StringFind(src, "\"", colon);
      if(q1 < 0)
         return "";
      int q2 = StringFind(src, "\"", q1 + 1);
      if(q2 < 0)
         return "";
      return StringSubstr(src, q1 + 1, q2 - q1 - 1);
     }

   //+---------------------------------------------------------------+
   //| POST the JSON body, return the raw response body              |
   //+---------------------------------------------------------------+
   bool              Request(const string body, string &response)
     {
      response = "";
      char post[];
      char result[];
      string respHeaders;

      int n = StringToCharArray(body, post, 0, -1, CP_UTF8);
      if(n <= 0)
         return false;
      ArrayResize(post, n - 1);   // strip terminating zero

      string headers = "Content-Type: application/json\r\n"
                       "x-api-key: " + m_apiKey + "\r\n"
                       "anthropic-version: 2023-06-01\r\n";

      ResetLastError();
      int status = WebRequest("POST", m_endpoint, headers, m_timeoutMs, post, result, respHeaders);
      if(status == -1)
        {
         int err = GetLastError();
         Print("FX.FAMPRO AI: WebRequest failed, error ", err,
               ". Add '", m_endpoint, "' host to Tools->Options->Expert Advisors->Allow WebRequest.");
         return false;
        }
      response = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
      if(status != 200)
        {
         Print("FX.FAMPRO AI: HTTP ", status, " -> ", StringSubstr(response, 0, 300));
         return false;
        }
      return true;
     }

   //+---------------------------------------------------------------+
   //| Fill m_last from the API response body                        |
   //+---------------------------------------------------------------+
   bool              ParseVerdict(const string body)
     {
      string text;
      if(!ExtractTextField(body, text))
         return false;

      int decPos = StringFind(text, "decision");
      if(decPos < 0)
         return false;
      string afterDec = StringSubstr(text, decPos, 40);
      bool approve = (StringFind(afterDec, "approve") >= 0);
      bool reject  = (StringFind(afterDec, "reject") >= 0);
      if(!approve && !reject)
         return false;

      m_last.approve    = approve;
      m_last.confidence = ExtractIntAfter(text, "confidence", 0);
      m_last.reason     = ExtractStringAfter(text, "\"reason\"");
      if(StringLen(m_last.reason) > 90)
         m_last.reason = StringSubstr(m_last.reason, 0, 90);
      return true;
     }

public:
                     CAIAdvisor(void)
     {
      m_enabled = false;
      m_testerWarned = false;
      ZeroMemory(m_last);
      m_last.reason = "";
     }

   void              Init(bool enabled, const string endpoint, const string apiKey,
                          const string model, int timeoutMs, int minConfidence,
                          ENUM_FP_AI_MODE mode)
     {
      m_endpoint      = endpoint;
      m_apiKey        = apiKey;
      m_model         = model;
      m_timeoutMs     = MathMax(3000, timeoutMs);
      m_minConfidence = minConfidence;
      m_mode          = mode;
      m_enabled       = (enabled && StringLen(apiKey) > 5 && StringLen(endpoint) > 10);
      if(enabled && !m_enabled)
         Print("FX.FAMPRO AI: disabled (missing API key or endpoint)");
     }

   bool              Enabled(void) const { return m_enabled; }
   string            Model(void)   const { return m_model; }

   string            LastText(void) const
     {
      if(!m_enabled)                 return "OFF";
      if(!m_last.consulted)          return "waiting for signal";
      if(!m_last.ok)                 return "unreachable";
      return StringFormat("%s %d%% %s",
                          m_last.approve ? "APPROVE" : "REJECT",
                          m_last.confidence, m_last.reason);
     }

   //+---------------------------------------------------------------+
   //| Ask the model about a candidate trade.                        |
   //| Returns true when the bot is allowed to take the trade.       |
   //+---------------------------------------------------------------+
   bool              Approve(const SSignal &sig, const string marketInfo)
     {
      if(!m_enabled)
         return true;   // AI disabled -> pure technical trading

      // WebRequest is not available inside the strategy tester
      if((bool)MQLInfoInteger(MQL_TESTER) || (bool)MQLInfoInteger(MQL_OPTIMIZATION))
        {
         if(!m_testerWarned)
           {
            Print("FX.FAMPRO AI: strategy tester detected, AI filter is bypassed");
            m_testerWarned = true;
           }
         return true;
        }

      string sys =
         "You are the senior risk officer of FX.FAMPRO, an automated gold (XAU) trading robot "
         "that trades Elliott Wave setups with fixed 1:3 risk-reward and staged partial profits. "
         "Evaluate the proposed trade using the supplied market snapshot only. "
         "Be strict: reject trades with weak structure, counter-trend risk or exhausted momentum. "
         "Respond with ONLY minified JSON, no markdown, exactly this shape: "
         "{\"decision\":\"approve\",\"confidence\":75,\"reason\":\"short sentence\"} "
         "where decision is approve or reject and confidence is an integer 0-100.";

      string body = "{\"model\":\"" + EscapeJson(m_model) + "\","
                    "\"max_tokens\":300,"
                    "\"system\":\"" + EscapeJson(sys) + "\","
                    "\"messages\":[{\"role\":\"user\",\"content\":\"" + EscapeJson(marketInfo) + "\"}]}";

      ZeroMemory(m_last);
      m_last.reason = "";
      m_last.consulted = true;

      string response;
      bool ok = Request(body, response);
      if(ok)
         ok = ParseVerdict(response);
      m_last.ok = ok;

      if(!ok)
        {
         // fail-open in advisory mode, fail-closed in required mode
         bool allow = (m_mode == FP_AI_ADVISORY);
         Print("FX.FAMPRO AI: no valid verdict -> ",
               allow ? "proceeding on technicals (advisory mode)" : "trade skipped (required mode)");
         return allow;
        }

      bool allow = (m_last.approve && m_last.confidence >= m_minConfidence);
      Print("FX.FAMPRO AI: ", m_last.approve ? "APPROVE" : "REJECT",
            " conf=", m_last.confidence, " reason=", m_last.reason,
            " -> ", allow ? "trade allowed" : "trade blocked");
      return allow;
     }
  };

#endif // FXFAMPRO_AIADVISOR_MQH
