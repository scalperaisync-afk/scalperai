//+------------------------------------------------------------------+
//| ScalpinMirror.mq5  v2.1                                          |
//| Read-only display of data returned by Scalpin's client_state RPC.|
//| Includes live, demo, and simulation account data.                |
//| NEVER places, modifies or closes trades.                         |
//|                                                                  |
//| Setup: Tools > Options > Expert Advisors > tick "Allow           |
//| WebRequest for listed URL" and add your SB_URL.                  |
//+------------------------------------------------------------------+
#property version   "2.10"
#property description "Scalpin read-only mirror (display only)"

input group "Connection"
input string SB_URL      = "https://YOURPROJECT.supabase.co"; // Supabase project URL
input string SB_KEY      = "YOUR_ANON_KEY";                   // public anon/publishable key ONLY
input string AccountNo   = "";                                // Scalpin account number
input string ServerName  = "";                                // Scalpin account server
input string AccessCode  = "";                                // SBA-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-X access code
input int    RefreshSec  = 2;                                 // Refresh interval (seconds)

input group "Display"
input bool   ShowPanel   = true;                              // Show info panel
input string Title       = "SCALPIN AI  MIRROR";              // Panel title

string g_token = "";
string g_msg   = "Connecting...";
string g_name  = "";
int    g_row   = 0;

//+------------------------------------------------------------------+
//| HTTP                                                             |
//+------------------------------------------------------------------+
bool Rpc(string fn, string body, string &out)
  {
   char data[], res[];
   string rh;
   int n = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(data, n - 1);
   string headers = "Content-Type: application/json\r\napikey: " + SB_KEY + "\r\n";
   if(StringFind(SB_KEY, "eyJ") == 0)
      headers += "Authorization: Bearer " + SB_KEY + "\r\n";
   string url = SB_URL;
   while(StringLen(url) > 0 && StringGetCharacter(url, StringLen(url) - 1) == '/')
      url = StringSubstr(url, 0, StringLen(url) - 1);
   url += "/rest/v1/rpc/" + fn;
   ResetLastError();
   int code = WebRequest("POST", url, headers, 8000, data, res, rh);
   if(code == -1)
     {
      int e = GetLastError();
      g_msg = (e == 4014) ? "Add your Supabase URL under Tools > Options > Expert Advisors > Allow WebRequest"
                          : "Network error " + IntegerToString(e);
      return false;
     }
   out = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   if(code != 200) { g_msg = "Server error " + IntegerToString(code); return false; }
   return true;
  }

//+------------------------------------------------------------------+
//| Tiny JSON helpers                                                |
//+------------------------------------------------------------------+
string Raw(string s, string key)
  {
   int p = StringFind(s, "\"" + key + "\":");
   if(p < 0) return "";
   p += StringLen(key) + 3;
   int L = StringLen(s);
   while(p < L && StringGetCharacter(s, p) == ' ') p++;
   if(p >= L) return "";
   if(StringGetCharacter(s, p) == '"')
     {
      p++;
      int q1 = p;
      while(q1 < L)
        {
         ushort c = StringGetCharacter(s, q1);
         if(c == '\\') { q1 += 2; continue; }
         if(c == '"') break;
         q1++;
        }
      return StringSubstr(s, p, q1 - p);
     }
   int q2 = p;
   while(q2 < L)
     {
      ushort c = StringGetCharacter(s, q2);
      if(c == ',' || c == '}' || c == ']') break;
      q2++;
     }
   string v = StringSubstr(s, p, q2 - p);
   StringTrimLeft(v);
   StringTrimRight(v);
   return v;
  }
bool   Bool(string s, string key) { return Raw(s, key) == "true"; }

// cut an array out of json (so header keys can't collide) and return it
string TakeArray(string &json, string key)
  {
   int p = StringFind(json, "\"" + key + "\":");
   if(p < 0) return "";
   int b = StringFind(json, "[", p);
   if(b < 0) return "";
   int depth = 0, e = -1, L = StringLen(json);
   for(int i = b; i < L; i++)
     {
      ushort c = StringGetCharacter(json, i);
      if(c == '[') depth++;
      else if(c == ']') { depth--; if(depth == 0) { e = i; break; } }
     }
   if(e < 0) return "";
   string arr = StringSubstr(json, b, e - b + 1);
   json = StringSubstr(json, 0, p) + StringSubstr(json, e + 1);
   return arr;
  }

string TakeObject(string &json, string key)
  {
   int p = StringFind(json, "\"" + key + "\":");
   if(p < 0) return "";
   int b = StringFind(json, "{", p);
   if(b < 0) return "";
   int depth = 0, e = -1, L = StringLen(json);
   for(int i = b; i < L; i++)
     {
      ushort c = StringGetCharacter(json, i);
      if(c == '{') depth++;
      else if(c == '}') { depth--; if(depth == 0) { e = i; break; } }
     }
   if(e < 0) return "";
   string obj = StringSubstr(json, b, e - b + 1);
   json = StringSubstr(json, 0, p) + StringSubstr(json, e + 1);
   return obj;
  }

int SplitObjs(string arr, string &o[])
  {
   ArrayResize(o, 0);
   int depth = 0, start = -1, L = StringLen(arr);
   for(int i = 0; i < L; i++)
     {
      ushort c = StringGetCharacter(arr, i);
      if(c == '{') { if(depth == 0) start = i; depth++; }
      else if(c == '}')
        {
         depth--;
         if(depth == 0 && start >= 0)
           {
            int k = ArraySize(o);
            ArrayResize(o, k + 1);
            o[k] = StringSubstr(arr, start, i - start + 1);
            start = -1;
           }
        }
     }
   return ArraySize(o);
  }

//+------------------------------------------------------------------+
//| Panel drawing                                                    |
//+------------------------------------------------------------------+
void Lbl(string name, int x, int y, string txt, color c, int size = 9)
  {
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
     }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, c);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetString(0, name, OBJPROP_TEXT, txt);
  }

void Row(string txt, color c, int size = 9)
  {
   Lbl("SCV_r" + IntegerToString(g_row), 16, 16 + g_row * 17, txt, c, size);
   g_row++;
  }

void Background(int rows)
  {
   string n = "SCV_bg";
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'12,14,18');
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_COLOR, C'40,44,52');
      ObjectSetInteger(0, n, OBJPROP_BACK, false);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 6);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 6);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 760);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 20 + rows * 17);
  }

void ClearRows()
  {
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string nm = ObjectName(0, i, 0, -1);
      if(StringFind(nm, "SCV_r") == 0) ObjectDelete(0, nm);
     }
   g_row = 0;
  }

void DrawOffline()
  {
   ClearRows();
   Row(Title + "   " + ShortToString(0x25CF) + " offline", clrSilver, 10);
   Row(g_msg, clrOrangeRed);
   Background(g_row);
   ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Main update                                                      |
//+------------------------------------------------------------------+
void Update()
  {
   string out;
   if(g_token == "")
     {
      string b = "{\"p_no\":\"" + AccountNo + "\",\"p_server\":\"" + ServerName + "\",\"p_code\":\"" + AccessCode + "\"}";
      if(!Rpc("client_login", b, out)) { DrawOffline(); return; }
      if(!Bool(out, "ok"))
        {
         g_msg = Raw(out, "error");
         if(g_msg == "") g_msg = "Login failed";
         DrawOffline();
         return;
        }
      g_token = Raw(out, "token");
      g_name  = Raw(out, "name");
     }
   if(!Rpc("client_state", "{\"p_token\":\"" + g_token + "\"}", out)) { DrawOffline(); return; }
   if(!Bool(out, "ok")) { g_token = ""; g_msg = "Session expired, reconnecting..."; DrawOffline(); return; }

   string posArr = TakeArray(out, "positions");
   string trdArr = TakeArray(out, "trades");
   string settings = TakeObject(out, "settings");
   bool   run    = Bool(out, "run");
   bool   demo   = Bool(out, "demo_mode");
   bool   simulation = Bool(out, "simulation_mode");
   string status = Raw(out, "status");

   string pos[], trd[];
   int np = SplitObjs(posArr, pos);
   int nt = SplitObjs(trdArr, trd);

   if(!ShowPanel)
     {
      ClearRows();
      ObjectDelete(0, "SCV_bg");
      ChartRedraw();
      return;
     }

   ClearRows();
   string mode = simulation ? "SIMULATION" : (demo ? "DEMO" : "LIVE");
   color dot = (demo || simulation) ? C'255,190,60' : C'80,220,140';
   Row(Title + "   " + ShortToString(0x25CF) + " " + g_name + "   mode: " + mode +
       "   status: " + status + "   engine: " + (run ? "RUNNING" : "STOPPED"), dot, 10);
   Row("Balance " + Raw(out, "balance") + "   Equity " + Raw(out, "equity") +
       "   Deposit " + Raw(out, "deposit"), clrWhite);
   Row("Closed " + Raw(out, "closed") + "   Wins " + Raw(out, "wins"), clrSilver);
   Row("Settings lot " + Raw(settings, "lot") + "   ref " + Raw(settings, "ref") +
       "   max " + Raw(settings, "max") + "   ops " + Raw(settings, "ops"), clrSilver);
   Row("  tp " + Raw(settings, "tp") + "   cd " + Raw(settings, "cd") +
       "   grp " + Raw(settings, "grp") + "   ins " + TakeArray(settings, "ins"), clrSilver);
   if(Raw(out, "demo_updated_at") != "")
      Row("State updated " + Raw(out, "demo_updated_at"), clrSilver);

   Row("", clrSilver);
   Row("OPEN POSITIONS (" + IntegerToString(np) + ")", clrSilver);
   if(np == 0) Row("  none", clrGray);
   for(int i = 0; i < np; i++)
     {
      string record = "  " + Raw(pos[i], "sym") + "  " + Raw(pos[i], "side") +
                      "  lots " + Raw(pos[i], "lots") + "  open " + Raw(pos[i], "open") +
                      "  mark " + Raw(pos[i], "mark") + "  profit " + Raw(pos[i], "profit") +
                      "  opened " + Raw(pos[i], "t");
      if(Raw(pos[i], "ticket") != "") record += "  ticket " + Raw(pos[i], "ticket");
      if(Raw(pos[i], "life") != "") record += "  life " + Raw(pos[i], "life");
      Row(record, clrWhite);
     }

   Row("", clrSilver);
   Row("RECENT TRADES (" + IntegerToString(nt) + ")", clrSilver);
   if(nt == 0) Row("  none yet", clrGray);
   for(int i = 0; i < nt; i++)
     {
      string record = "  " + Raw(trd[i], "t") + "  " + Raw(trd[i], "sym") + "  " +
                      Raw(trd[i], "side") + "  lots " + Raw(trd[i], "lots") +
                      "  profit " + Raw(trd[i], "pl");
      if(Raw(trd[i], "ticket") != "") record += "  ticket " + Raw(trd[i], "ticket");
      Row(record, clrWhite);
     }

   Row("", clrSilver);
   Row("Read-only mirror of values returned by Scalpin's client_state RPC.",
       C'110,116,128', 8);

   Background(g_row);
   ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   ChartSetInteger(0, CHART_SHOW_OBJECT_DESCR, true);
   if(AccountNo == "" || ServerName == "" || AccessCode == "")
     {
      g_msg = "Enter account no, server and access code in Inputs";
      DrawOffline();
     }
   else
      Update();
   EventSetTimer(MathMax(1, RefreshSec));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, "SCV_");
   ChartRedraw();
  }

void OnTimer()
  {
   if(AccountNo == "" || ServerName == "" || AccessCode == "") return;
   Update();
  }

void OnTick() {}
