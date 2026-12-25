//+------------------------------------------------------------------+
//| ScalpinExecutor.mq5  v1.2                                        |
//| Copies positions from a Scalpin account (Supabase) onto THIS     |
//| MT5 account, so they appear in MT5's own Trade / History tabs.   |
//|                                                                  |
//| Flow: DB position appears -> EA opens it. DB position gone ->    |
//|       EA closes it. Nothing is ever opened that the DB does not  |
//|       list.                                                      |
//|                                                                  |
//| Safety: demo-only guard, hedging-only, lot cap, max open,        |
//| max signal age, daily loss halt, simulation copy opt-in, and no  |
//| closing on network errors.                                       |
//|                                                                  |
//| Setup: Tools > Options > Expert Advisors > Allow Algo Trading    |
//| and Allow WebRequest for your SB_URL. Master password login.    |
//+------------------------------------------------------------------+
#property version   "1.20"
#property description "Scalpin DB -> MT5 demo copier"

#include <Trade\Trade.mqh>

input group "Connection"
input string SB_URL      = "https://YOURPROJECT.supabase.co"; // Supabase project URL
input string SB_KEY      = "YOUR_ANON_KEY";                   // public anon/publishable key ONLY
input string AccountNo   = "";                                // Scalpin account number
input string ServerName  = "";                                // Scalpin account server
input string AccessCode  = "";                                // SBA-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-X access code
input int    RefreshSec  = 2;                                 // Poll interval (seconds)

input group "Execution"
input long   Magic            = 5051001;    // Magic number for copied trades
input string SymbolSuffix     = "";         // Added to DB symbols (e.g. "m" -> BTCUSDm)
input double LotScale         = 1.0;        // Multiply DB lots by this
input double MaxLot           = 1.0;        // Hard cap per position (lots)
input int    MaxOpen          = 10;         // Max copied positions open at once
input int    MaxSignalAgeSec  = 60;         // Ignore DB positions older than this when first seen (0 = off)
input int    SlippagePoints   = 30;         // Max deviation
input int    EmergencySLPoints= 0;          // Protective stop in points (0 = none)

input group "Safety"
input bool   DemoOnly         = true;       // Refuse to run on a real account
input bool   CopySimulationToDemo = false;  // Opt in to copying Scalpin demo/simulation positions on an MT5 demo account
input double MaxDailyLossPct  = 5.0;        // Halt opening when equity falls this % from day start (0 = off)
input bool   CloseAllOnHalt   = true;       // Close copied positions when halted

input group "Testing"
input bool   TestMode         = false;      // Fake DB data: opens 0.10 lot for 60s, flat for 60s (no network)

CTrade trade;
string g_token = "", g_msg = "Starting...", g_name = "", g_last = "-";
int    g_row = 0, g_dbCount = 0;
bool   g_halt = false, g_run = false, g_sim = false;
int    g_day = -1;
double g_dayBal = 0;

//+------------------------------------------------------------------+
//| HTTP + JSON helpers                                              |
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
double Num(string s, string key)  { return StringToDouble(Raw(s, key)); }
bool   Bool(string s, string key) { return Raw(s, key) == "true"; }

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

datetime IsoToServer(string t)
  {
   int T = StringFind(t, "T");
   if(T < 10) return 0;
   string d = StringSubstr(t, 0, 10);
   StringReplace(d, "-", ".");
   string tm = StringSubstr(t, T + 1, 8);
   datetime utc = StringToTime(d + " " + tm);
   if(utc <= 0) return 0;
   string rest = StringSubstr(t, T + 9);
   int sg = 0;
   int k = StringFind(rest, "+");
   if(k >= 0) sg = 1;
   else { k = StringFind(rest, "-"); if(k >= 0) sg = -1; }
   if(sg != 0 && StringLen(rest) >= k + 6)
     {
      int hh = (int)StringToInteger(StringSubstr(rest, k + 1, 2));
      int mm = (int)StringToInteger(StringSubstr(rest, k + 4, 2));
      utc -= (datetime)(sg * (hh * 3600 + mm * 60));
     }
   return utc + (TimeTradeServer() - TimeGMT());
  }

//+------------------------------------------------------------------+
//| Position identity: a stable key per DB position, stored in the   |
//| MT5 position comment as "SCV:XXXXXXXX"                           |
//+------------------------------------------------------------------+
string KeyOf(string pos)
  {
   string s = Raw(pos, "sym") + "|" + Raw(pos, "side") + "|" + DoubleToString(Num(pos, "open"), 8) + "|" + Raw(pos, "t");
   uint h = 5381;
   int L = StringLen(s);
   for(int i = 0; i < L; i++)
      h = ((h << 5) + h) + (uint)StringGetCharacter(s, i);
   return StringFormat("%08X", h);
  }

// copied positions currently open on this account
int OurPositions(string &keys[], ulong &tickets[])
  {
   ArrayResize(keys, 0);
   ArrayResize(tickets, 0);
   for(int i = 0; i < PositionsTotal(); i++)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != Magic) continue;
      string c = PositionGetString(POSITION_COMMENT);
      if(StringFind(c, "SCV:") != 0 || StringLen(c) < 12) continue;
      int k = ArraySize(keys);
      ArrayResize(keys, k + 1);
      ArrayResize(tickets, k + 1);
      keys[k]    = StringSubstr(c, 4, 8);
      tickets[k] = tk;
     }
   return ArraySize(keys);
  }

bool InList(string key, string &list[])
  {
   for(int i = 0; i < ArraySize(list); i++)
      if(list[i] == key) return true;
   return false;
  }

//+------------------------------------------------------------------+
//| Trading helpers                                                  |
//+------------------------------------------------------------------+
string MapSymbol(string s)
  {
   string c1 = s + SymbolSuffix;
   if(StringLen(c1) > 0 && SymbolSelect(c1, true)) return c1;
   if(StringLen(s) > 0 && SymbolSelect(s, true)) return s;
   return "";
  }

double NormLots(string sym, double lots)
  {
   double mn = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP);
   if(st <= 0) st = 0.01;
   if(mn > MaxLot) return 0;                       // broker minimum exceeds our cap
   lots = MathMin(lots, MathMin(MaxLot, mx));
   lots = MathFloor(lots / st + 1e-9) * st;
   if(lots < mn) lots = mn;
   return NormalizeDouble(lots, 3);
  }

ENUM_ORDER_TYPE_FILLING FillingFor(string sym)
  {
   int fm = (int)SymbolInfoInteger(sym, SYMBOL_FILLING_MODE);
   if((fm & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   if((fm & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
  }

void CloseOurs(bool onlyMissing, string &dbKeys[])
  {
   string keys[];
   ulong  tks[];
   OurPositions(keys, tks);
   for(int i = ArraySize(keys) - 1; i >= 0; i--)
     {
      if(onlyMissing && InList(keys[i], dbKeys)) continue;
      if(trade.PositionClose(tks[i]))
         g_last = "Closed #" + IntegerToString((long)tks[i]) + " (" + keys[i] + ")";
      else
         g_last = "Close failed " + IntegerToString(trade.ResultRetcode()) + " " + trade.ResultRetcodeDescription();
      Print("ScalpinExecutor: ", g_last);
     }
  }

void OpenOne(string pos, string key)
  {
   string dbSym = Raw(pos, "sym");
   string side  = Raw(pos, "side");
   StringToUpper(side);
   string sym = MapSymbol(dbSym);
   if(sym == "") { g_last = "Symbol not found: " + dbSym + SymbolSuffix; return; }
   if(side != "BUY" && side != "SELL") { g_last = "Bad side: " + side; return; }

   if(MaxSignalAgeSec > 0)
     {
      datetime t = IsoToServer(Raw(pos, "t"));
      if(t > 0 && (TimeTradeServer() - t) > MaxSignalAgeSec) return;   // stale, skip silently
     }

   double lots = NormLots(sym, Num(pos, "lots") * LotScale);
   if(lots <= 0) { g_last = "Lot invalid for " + sym; return; }

   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   int    dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double sl = 0;
   if(EmergencySLPoints > 0)
     {
      if(side == "BUY") sl = NormalizeDouble(SymbolInfoDouble(sym, SYMBOL_ASK) - EmergencySLPoints * pt, dg);
      else              sl = NormalizeDouble(SymbolInfoDouble(sym, SYMBOL_BID) + EmergencySLPoints * pt, dg);
     }

   trade.SetTypeFilling(FillingFor(sym));
   string cmt = "SCV:" + key;
   bool ok = (side == "BUY") ? trade.Buy(lots, sym, 0.0, sl, 0.0, cmt)
                             : trade.Sell(lots, sym, 0.0, sl, 0.0, cmt);
   if(ok) g_last = StringFormat("Opened %s %s %.2f", side, sym, lots);
   else   g_last = "Open failed " + IntegerToString(trade.ResultRetcode()) + " " + trade.ResultRetcodeDescription();
   Print("ScalpinExecutor: ", g_last);
  }

void CheckHalt()
  {
   int day = (int)(TimeCurrent() / 86400);
   if(day != g_day)
     {
      g_day = day;
      g_dayBal = AccountInfoDouble(ACCOUNT_BALANCE);
      g_halt = false;
     }
   if(MaxDailyLossPct <= 0 || g_halt) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq < g_dayBal * (1.0 - MaxDailyLossPct / 100.0))
     {
      g_halt = true;
      g_last = "HALT: daily loss limit hit";
      Print("ScalpinExecutor: ", g_last);
      if(CloseAllOnHalt) { string none[]; CloseOurs(false, none); }
     }
  }

//+------------------------------------------------------------------+
//| Reconcile DB positions with copied MT5 positions                 |
//+------------------------------------------------------------------+
void Sync(string posArr)
  {
   string dbPos[];
   int n = SplitObjs(posArr, dbPos);
   g_dbCount = n;
   string dbKeys[];
   ArrayResize(dbKeys, n);
   for(int i = 0; i < n; i++) dbKeys[i] = KeyOf(dbPos[i]);

   // 1) close copied positions that are no longer in the DB
   CloseOurs(true, dbKeys);

   // 2) open DB positions we have not copied yet
   bool allowOpen = g_run && (!g_sim || CopySimulationToDemo) && !g_halt &&
                    MQLInfoInteger(MQL_TRADE_ALLOWED) && TerminalInfoInteger(TERMINAL_TRADE_ALLOWED);
   if(!allowOpen) return;

   string keys[];
   ulong  tks[];
   int have = OurPositions(keys, tks);
   for(int i = 0; i < n; i++)
     {
      if(have >= MaxOpen) break;
      if(InList(dbKeys[i], keys)) continue;
      int before = have;
      OpenOne(dbPos[i], dbKeys[i]);
      have = OurPositions(keys, tks);
      if(have < before) have = before;
     }
  }

//+------------------------------------------------------------------+
//| Test data                                                        |
//+------------------------------------------------------------------+
string IsoUtc(int secondsAgo)
  {
   string s = TimeToString(TimeGMT() - secondsAgo, TIME_DATE | TIME_SECONDS);
   StringReplace(s, ".", "-");
   StringReplace(s, " ", "T");
   return s + ".000+00:00";
  }

string TestJson()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(bid <= 0) bid = 1.0;
   long now = (long)TimeGMT();
   long cyc = now / 120;
   long start = cyc * 120;
   bool on = (now - start) < 60;
   static long   lastCyc = -1;
   static double px = 0;
   if(cyc != lastCyc) { lastCyc = cyc; px = bid; }
   string pos = "";
   if(on)
      pos = StringFormat("{\"sym\": \"%s\", \"side\": \"BUY\", \"lots\": 0.10, \"open\": %.8f, \"mark\": %.8f, \"profit\": 0, \"t\": \"%s\"}",
                         _Symbol, px, bid, IsoUtc((int)(now - start)));
   return "{\"ok\": true, \"status\": \"active\", \"run\": true, \"demo_mode\": false, \"simulation_mode\": false, "
          "\"positions\": [" + pos + "], \"trades\": []}";
  }

//+------------------------------------------------------------------+
//| Panel                                                            |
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
   Lbl("SCX_r" + IntegerToString(g_row), 16, 16 + g_row * 17, txt, c, size);
   g_row++;
  }
void Background(int rows)
  {
   string n = "SCX_bg";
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
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 520);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 20 + rows * 17);
  }
void ClearRows()
  {
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; i--)
     {
      string nm = ObjectName(0, i, 0, -1);
      if(StringFind(nm, "SCX_r") == 0) ObjectDelete(0, nm);
     }
   g_row = 0;
  }

void DrawPanel(bool online)
  {
   string keys[];
   ulong  tks[];
   int mine = OurPositions(keys, tks);
   ClearRows();
   color dot = !online ? clrOrangeRed : (g_halt ? clrOrangeRed : (g_sim ? C'255,190,60' : C'80,220,140'));
   Row("SCALPIN EXECUTOR   " + ShortToString(0x25CF) + " " + (online ? g_name : "offline") +
       (TestMode ? "   [TEST MODE]" : ""), dot, 10);
   Row(StringFormat("Account %I64d   %s   Equity %.2f", AccountInfoInteger(ACCOUNT_LOGIN),
       AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO ? "DEMO" : "REAL",
       AccountInfoDouble(ACCOUNT_EQUITY)), clrWhite);
   Row(StringFormat("Scalpin positions: %d     Copied on MT5: %d / max %d", g_dbCount, mine, MaxOpen), clrSilver);
   Row("Engine: " + (g_run ? "RUNNING" : "STOPPED") +
       (g_sim ? (CopySimulationToDemo ? "   simulation copy enabled" : "   Scalpin in simulation: NOT copying") : "") +
       (g_halt ? "   HALTED (daily loss)" : ""), g_halt ? clrOrangeRed : clrSilver);
   bool allowed = (bool)MQLInfoInteger(MQL_TRADE_ALLOWED) && (bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED);
   if(!allowed) Row("Algo Trading is OFF: turn it on in the toolbar", clrOrangeRed);
   Row("Last: " + g_last, C'150,156,168');
   if(!online) Row(g_msg, clrOrangeRed);
   Background(g_row);
   ChartRedraw();
  }

//+------------------------------------------------------------------+
//| Retrieve live or test state                                      |
//+------------------------------------------------------------------+
bool FetchState(string &out)
  {
   if(TestMode)
     {
      out = TestJson();
      g_name = "TEST DATA";
      return true;
     }

   if(g_token == "")
     {
      string b = "{\"p_no\":\"" + AccountNo + "\",\"p_server\":\"" + ServerName + "\",\"p_code\":\"" + AccessCode + "\"}";
      if(!Rpc("client_login", b, out)) return false;
      if(!Bool(out, "ok"))
        {
         g_msg = Raw(out, "error");
         if(g_msg == "") g_msg = "Login failed";
         return false;
        }
      g_token = Raw(out, "token");
      g_name  = Raw(out, "name");
     }

   if(!Rpc("client_state", "{\"p_token\":\"" + g_token + "\"}", out)) return false;
   if(!Bool(out, "ok"))
     {
      g_token = "";
      g_msg = "Session expired, reconnecting...";
      return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Main update                                                      |
//+------------------------------------------------------------------+
void Update()
  {
   CheckHalt();
   string out;
   if(!FetchState(out)) { DrawPanel(false); return; }
   if(StringFind(out, "\"positions\":") < 0) { g_msg = "No positions field in response"; DrawPanel(false); return; }

   string posArr = TakeArray(out, "positions");
   g_run = Bool(out, "run");
   g_sim = Bool(out, "demo_mode") || Bool(out, "simulation_mode");

   Sync(posArr);
   DrawPanel(true);
  }

//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   if((DemoOnly || CopySimulationToDemo) &&
      AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
     {
      Print("ScalpinExecutor: DemoOnly or simulation copying requires an MT5 demo account. Stopping.");
      Alert("ScalpinExecutor: refusing to run on a non-demo account.");
      return INIT_FAILED;
     }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      Print("ScalpinExecutor: needs a HEDGING account (positions are copied one-to-one).");
      Alert("ScalpinExecutor: needs a hedging account.");
      return INIT_FAILED;
     }
   if(!TestMode && (AccountNo == "" || ServerName == "" || AccessCode == ""))
     {
      g_msg = "Enter account no, server and access code (or enable TestMode)";
      DrawPanel(false);
      EventSetTimer(MathMax(1, RefreshSec));
      return INIT_SUCCEEDED;
     }
   trade.SetExpertMagicNumber(Magic);
   trade.SetDeviationInPoints(SlippagePoints);
   g_day = (int)(TimeCurrent() / 86400);
   g_dayBal = AccountInfoDouble(ACCOUNT_BALANCE);
   Update();
   EventSetTimer(MathMax(1, RefreshSec));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, "SCX_");
   ChartRedraw();
  }

void OnTimer()
  {
   if(!TestMode && (AccountNo == "" || ServerName == "" || AccessCode == "")) return;
   trade.SetExpertMagicNumber(Magic);
   Update();
  }

void OnTick() {}
