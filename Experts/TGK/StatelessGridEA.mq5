//+------------------------------------------------------------------+
//|                                              StatelessGridEA.mq5 |
//|                                  Developer Team - Grid Trading EA|
//|                         Architecture: Extremum-based Relative Grid|
//|                        Revision: 1.23 (English UI & Logs Edition) |
//|                                      Platform: MetaTrader 5 MQL5 |
//+------------------------------------------------------------------+
#property copyright "Developer Team"
#property link      "https://www.mql5.com"
#property version   "1.23"
#property strict

// เรียกใช้ Standard Trade Library ของ MT5
#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

//+------------------------------------------------------------------+
//| Enum กำหนดโหมดการเทรด (แสดงผลบน UI Dropdown เป็นภาษาอังกฤษ)       |
//+------------------------------------------------------------------+
enum ENUM_TRADE_MODE
{
   TRADE_MODE_BUY  = 0, // BUY Mode (Long Grid)
   TRADE_MODE_SELL = 1  // SELL Mode (Short Grid)
};

//+------------------------------------------------------------------+
//| Input Parameters (แสดงผลบน UI Input Dialog เป็นภาษาอังกฤษทั้งหมด) |
//+------------------------------------------------------------------+
input group "=== General Settings ==="
input ulong             InpMagicNumber    = 100101;          // Magic Number
input ENUM_TRADE_MODE   InpTradeMode      = TRADE_MODE_BUY;  // Trading Mode
input double            InpLotSize        = 0.01;            // Fixed Lot Size
input int               InpGridStepPoints = 100;             // Grid Step (Points)

input group "=== Safety Boundaries (SRS Compliant) ==="
input bool              InpUseBounds      = true;            // Enable Price Boundaries
input double            InpUpperBound     = 3000.00;         // Upper Boundary Price
input double            InpLowerBound     = 2000.00;         // Lower Boundary Price

input group "=== Testing & Diagnostics ==="
input bool              InpRunUnitTests   = true;            // Run Unit Tests on Startup

//+------------------------------------------------------------------+
//| Interface: ISignalEngine (สถาปัตยกรรมรองรับ Version 2)             |
//+------------------------------------------------------------------+
class ISignalEngine
{
public:
   virtual                 ~ISignalEngine() {}
   virtual ENUM_TRADE_MODE  GetCurrentSignal() = 0;
   virtual bool             HasSignalFlipped(ENUM_TRADE_MODE &newMode) = 0;
};

//+------------------------------------------------------------------+
//| Class: CManualSignalEngine (Implementation สำหรับ Version 1)     |
//+------------------------------------------------------------------+
class CManualSignalEngine : public ISignalEngine
{
private:
   ENUM_TRADE_MODE m_mode;

public:
   CManualSignalEngine(ENUM_TRADE_MODE mode) : m_mode(mode) {}

   virtual ENUM_TRADE_MODE GetCurrentSignal() override
   {
      return m_mode;
   }

   virtual bool HasSignalFlipped(ENUM_TRADE_MODE &newMode) override
   {
      return false; // ใน V1 โหมดถูกกำหนดจาก Input คงที่ ไม่มีการพลิกสัญญาณอัตโนมัติ
   }

   void SetMode(ENUM_TRADE_MODE mode)
   {
      m_mode = mode;
   }
};

//+------------------------------------------------------------------+
//| Class: CStatelessGridEngine (Core Grid Trading Logic)             |
//+------------------------------------------------------------------+
class CStatelessGridEngine
{
private:
   ulong             m_magic;
   string            m_symbol;
   double            m_lot;
   int               m_stepPoints;
   double            m_stepPrice;
   bool              m_useBounds;
   double            m_upperBound;
   double            m_lowerBound;
   int               m_digits;
   double            m_point;

   // ระบบป้องกัน Order Flooding
   datetime          m_lastOrderAttemptTime;
   int               m_consecutiveFailures;
   const int         MAX_CONSECUTIVE_FAILURES;
   const int         FAILURE_COOLDOWN_SEC;

   CTrade            m_trade;
   CPositionInfo     m_position;
   ISignalEngine    *m_signalEngine;

public:
   CStatelessGridEngine() : m_signalEngine(NULL),
                            m_lastOrderAttemptTime(0),
                            m_consecutiveFailures(0),
                            MAX_CONSECUTIVE_FAILURES(3),
                            FAILURE_COOLDOWN_SEC(3)
   {
   }

   ~CStatelessGridEngine()
   {
      if(m_signalEngine != NULL)
      {
         delete m_signalEngine;
         m_signalEngine = NULL;
      }
   }

   // ฟังก์ชันกำหนดค่าเริ่มต้น
   bool Init(ulong magic, string symbol, double lot, int stepPoints,
             bool useBounds, double upper, double lower, ISignalEngine *signalEngine)
   {
      if(m_signalEngine != NULL)
      {
         delete m_signalEngine;
         m_signalEngine = NULL;
      }

      m_magic        = magic;
      m_symbol       = symbol;
      m_lot          = lot;
      m_stepPoints   = stepPoints;
      m_useBounds    = useBounds;
      m_upperBound   = upper;
      m_lowerBound   = lower;
      m_signalEngine = signalEngine;

      m_digits    = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_point     = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_stepPrice = NormalizeDouble(m_stepPoints * m_point, m_digits);

      // ตรวจสอบ StopLevel และ FreezeLevel ของโบรกเกอร์
      long stopLevel        = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      long freezeLevel      = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
      long minAllowedPoints = MathMax(stopLevel, freezeLevel);

      if(m_stepPoints < minAllowedPoints)
      {
         PrintFormat("[ERROR] InpGridStepPoints (%d pts) is lower than broker min Stop/Freeze level (%d pts)",
                     m_stepPoints, minAllowedPoints);
         return false;
      }

      if(m_useBounds && m_lowerBound >= m_upperBound)
      {
         Print("[ERROR] LowerBound must be less than UpperBound");
         return false;
      }
      if(m_stepPoints <= 0 || m_stepPrice <= 0.0)
      {
         Print("[ERROR] GridStepPoints must be greater than 0");
         return false;
      }

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetDeviationInPoints(20);
      m_trade.SetTypeFillingBySymbol(m_symbol);

      m_consecutiveFailures  = 0;
      m_lastOrderAttemptTime = 0;

      return true;
   }

   bool IsWithinBounds(double price)
   {
      if(!m_useBounds) return true;
      return (price >= m_lowerBound && price <= m_upperBound);
   }

   static bool ShouldOpenNextOrder(ENUM_TRADE_MODE mode, int posCount,
                                   double extremumPrice, double currentPrice,
                                   double stepPrice, int digits, double &calculatedTP)
   {
      if(posCount == 0)
      {
         calculatedTP = (mode == TRADE_MODE_BUY) ? (currentPrice + stepPrice) : (currentPrice - stepPrice);
         calculatedTP = NormalizeDouble(calculatedTP, digits);
         return true;
      }

      if(mode == TRADE_MODE_BUY)
      {
         if(currentPrice <= (extremumPrice - stepPrice + 0.00001))
         {
            calculatedTP = NormalizeDouble(currentPrice + stepPrice, digits);
            return true;
         }
      }
      else if(mode == TRADE_MODE_SELL)
      {
         if(currentPrice >= (extremumPrice + stepPrice - 0.00001))
         {
            calculatedTP = NormalizeDouble(currentPrice - stepPrice, digits);
            return true;
         }
      }

      return false;
   }

   int ScanPositions(ENUM_TRADE_MODE mode, double &lowestBuy, double &highestSell)
   {
      int count   = 0;
      lowestBuy   = DBL_MAX;
      highestSell = -DBL_MAX;

      int total = PositionsTotal();
      for(int i = total - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket > 0)
         {
            if(PositionGetString(POSITION_SYMBOL) == m_symbol &&
               PositionGetInteger(POSITION_MAGIC) == m_magic)
            {
               long type        = PositionGetInteger(POSITION_TYPE);
               double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);

               if(mode == TRADE_MODE_BUY && type == POSITION_TYPE_BUY)
               {
                  count++;
                  if(openPrice < lowestBuy)
                     lowestBuy = openPrice;
               }
               else if(mode == TRADE_MODE_SELL && type == POSITION_TYPE_SELL)
               {
                  count++;
                  if(openPrice > highestSell)
                     highestSell = openPrice;
               }
            }
         }
      }
      return count;
   }

   void CloseAllPositions()
   {
      int total = PositionsTotal();
      for(int i = total - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket > 0)
         {
            if(PositionGetString(POSITION_SYMBOL) == m_symbol &&
               PositionGetInteger(POSITION_MAGIC) == m_magic)
            {
               m_trade.PositionClose(ticket);
            }
         }
      }
   }

   void OnTickProcess()
   {
      if(m_signalEngine == NULL) return;

      if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
      {
         datetime now = TimeCurrent();
         if(now - m_lastOrderAttemptTime < FAILURE_COOLDOWN_SEC)
         {
            return;
         }
      }

      ENUM_TRADE_MODE flippedMode;
      if(m_signalEngine.HasSignalFlipped(flippedMode))
      {
         Print("[SIGNAL] Direction flipped! Closing all positions to switch mode");
         CloseAllPositions();
      }

      ENUM_TRADE_MODE currentMode = m_signalEngine.GetCurrentSignal();

      double ask          = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double bid          = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double currentPrice = (currentMode == TRADE_MODE_BUY) ? ask : bid;

      if(!IsWithinBounds(currentPrice))
      {
         return;
      }

      double lowestBuy   = 0.0;
      double highestSell = 0.0;
      int activeCount    = ScanPositions(currentMode, lowestBuy, highestSell);

      double extremumPrice = (currentMode == TRADE_MODE_BUY) ? lowestBuy : highestSell;

      double targetTP = 0.0;
      if(ShouldOpenNextOrder(currentMode, activeCount, extremumPrice, currentPrice, m_stepPrice, m_digits, targetTP))
      {
         double anchorPrice = (activeCount == 0) ? currentPrice : extremumPrice;
         ExecuteGridOrder(currentMode, currentPrice, targetTP, activeCount + 1, anchorPrice);
      }
   }

private:
   void ExecuteGridOrder(ENUM_TRADE_MODE mode, double marketPrice, double tp, int orderIndex, double anchorPrice)
   {
      string comment = "";
      if(orderIndex == 1)
      {
         comment = StringFormat("Grid_#1 (Init:%.2f)", marketPrice);
      }
      else
      {
         comment = StringFormat("Grid_#%d (A:%.2f,S:%.2f)", orderIndex, anchorPrice, marketPrice);
      }

      bool success           = false;
      m_lastOrderAttemptTime = TimeCurrent();

      if(mode == TRADE_MODE_BUY)
      {
         success = m_trade.Buy(m_lot, m_symbol, marketPrice, 0.0, tp, comment);
      }
      else if(mode == TRADE_MODE_SELL)
      {
         success = m_trade.Sell(m_lot, m_symbol, marketPrice, 0.0, tp, comment);
      }

      if(success)
      {
         m_consecutiveFailures = 0;
         PrintFormat("[SUCCESS] Order #%d (%s) opened at %.*f, TP: %.*f | Comment: \"%s\" (Anchor: %.*f, Step: %.*f)",
                     orderIndex, (mode == TRADE_MODE_BUY ? "BUY" : "SELL"),
                     m_digits, marketPrice, m_digits, tp, comment, m_digits, anchorPrice, m_digits, marketPrice);
      }
      else
      {
         m_consecutiveFailures++;
         uint err = GetLastError();
         PrintFormat("[ORDER FAIL] Order #%d failed (Attempt %d)! Error Code: %d (Cooldown Active)",
                     orderIndex, m_consecutiveFailures, err);

         if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
         {
            PrintFormat("[ALERT] Detected %d consecutive failures! Cooldown activated for %d seconds to protect account",
                        m_consecutiveFailures, FAILURE_COOLDOWN_SEC);
         }
      }
   }
};

//+------------------------------------------------------------------+
//| Global Instances                                                 |
//+------------------------------------------------------------------+
CStatelessGridEngine ExtGridEngine;

//+------------------------------------------------------------------+
//| Unit Testing Framework                                           |
//+------------------------------------------------------------------+
void RunUnitTests()
{
   Print("==================================================");
   Print("    STARTING UNIT TESTS: StatelessGridEA (v1.23)  ");
   Print("==================================================");

   int passed       = 0;
   int failed       = 0;
   double stepPrice = 1.00;
   int digits       = 2;
   double calcTP    = 0.0;

   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, DBL_MAX, 2650.00, stepPrice, digits, calcTP) &&
      MathAbs(calcTP - 2651.00) < 0.001)
   {
      Print("[PASS] Test 1: First Order Entry on Empty Portfolio");
      passed++;
   }
   else { Print("[FAIL] Test 1: First Order Entry Failed"); failed++; }

   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 1, 2650.00, 2649.00, stepPrice, digits, calcTP) &&
      MathAbs(calcTP - 2650.00) < 0.001)
   {
      Print("[PASS] Test 2: Normal Step Trigger (TP = Entry + 1 Step)");
      passed++;
   }
   else { Print("[FAIL] Test 2: Normal Step Trigger Failed"); failed++; }

   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 1, 2650.00, 2647.00, stepPrice, digits, calcTP) &&
      MathAbs(calcTP - 2648.00) < 0.001)
   {
      Print("[PASS] Test 3: Price Gap Handling (TP strictly locked to Entry + 1 Step)");
      passed++;
   }
   else { PrintFormat("[FAIL] Test 3: Price Gap TP Failed! Got: %.2f", calcTP); failed++; }

   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_SELL, 1, 2650.00, 2652.00, stepPrice, digits, calcTP) &&
      MathAbs(calcTP - 2651.00) < 0.001)
   {
      Print("[PASS] Test 4: SELL Price Gap Handling (TP = Entry - 1 Step)");
      passed++;
   }
   else { PrintFormat("[FAIL] Test 4: SELL Gap TP Failed! Got: %.2f", calcTP); failed++; }

   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 1, 2650.00, 2649.00, stepPrice, digits, calcTP))
   {
      Print("[PASS] Test 5: Re-entry / Grid Recycling Trigger");
      passed++;
   }
   else { Print("[FAIL] Test 5: Re-entry Failed"); failed++; }

   Print("==================================================");
   PrintFormat(" UNIT TESTS COMPLETED: Total: %d | Passed: %d | Failed: %d", (passed + failed), passed, failed);
   Print("==================================================");
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   PrintFormat("[INIT] Initializing StatelessGridEA v1.23 on %s...", _Symbol);

   if(InpRunUnitTests)
   {
      RunUnitTests();
   }

   ISignalEngine *signalEngine = new CManualSignalEngine(InpTradeMode);

   if(!ExtGridEngine.Init(InpMagicNumber, _Symbol, InpLotSize, InpGridStepPoints,
                          InpUseBounds, InpUpperBound, InpLowerBound, signalEngine))
   {
      Print("[INIT FAILED] Grid Engine setup failed safety checks");
      delete signalEngine;
      return INIT_FAILED;
   }

   PrintFormat("[INIT SUCCESS] Grid Step: %d Points | Mode: %s | Bounds: %s [%.2f - %.2f]",
               InpGridStepPoints,
               (InpTradeMode == TRADE_MODE_BUY ? "BUY" : "SELL"),
               (InpUseBounds ? "ENABLED" : "DISABLED"),
               InpLowerBound, InpUpperBound);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   PrintFormat("[DEINIT] StatelessGridEA stopped (Reason: %d)", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   ExtGridEngine.OnTickProcess();
}
//+------------------------------------------------------------------+
