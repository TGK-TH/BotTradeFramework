//+------------------------------------------------------------------+
//|                                           StatelessGridEA_v2.mq5 |
//|                                  Developer Team - Grid Trading EA|
//|              Architecture: Stateless EMA Regime & Relative Grid  |
//|                           Version: 2.00 (EMA Auto-Switch Edition)|
//|                                      Platform: MetaTrader 5 MQL5 |
//+------------------------------------------------------------------+
#property copyright "Developer Team"
#property link      "https://www.mql5.com"
#property version   "2.00"
#property strict

// เรียกใช้ Standard Trade Library ของ MT5
#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

//+------------------------------------------------------------------+
//| Enum กำหนดโหมดการเทรด (รวมสถานะ NONE กรณีรอข้อมูล Indicator)        |
//+------------------------------------------------------------------+
enum ENUM_TRADE_MODE
{
   TRADE_MODE_NONE = -1, // Neutral / Waiting for EMA Data
   TRADE_MODE_BUY  = 0,  // BUY Mode (Long Grid)
   TRADE_MODE_SELL = 1   // SELL Mode (Short Grid)
};

//+------------------------------------------------------------------+
//| Input Parameters (UI แสดงผลเป็นภาษาอังกฤษทั้งหมด)                   |
//+------------------------------------------------------------------+
input group "=== General Grid Settings ==="
input ulong             InpMagicNumber    = 100201;          // Magic Number (V2 Default)
input double            InpLotSize        = 0.01;            // Fixed Lot Size
input int               InpGridStepPoints = 100;             // Grid Step (Points)

input group "=== EMA Trend Regime Settings ==="
input ENUM_TIMEFRAMES   InpEmaTimeframe   = PERIOD_H1;       // EMA Timeframe (H1 Default)
input int               InpFastPeriod     = 12;              // Fast EMA Period
input int               InpSlowPeriod     = 26;              // Slow EMA Period

input group "=== Testing & Diagnostics ==="
input bool              InpRunUnitTests   = true;            // Run Unit Tests on Startup

//+------------------------------------------------------------------+
//| Interface: ISignalEngine                                         |
//+------------------------------------------------------------------+
class ISignalEngine
{
public:
   virtual                 ~ISignalEngine() {}
   virtual bool             InitSignal() = 0;
   virtual ENUM_TRADE_MODE  GetCurrentSignal() = 0;
};

//+------------------------------------------------------------------+
//| Class: CEmaCrossSignalEngine (Implementation สำหรับ Version 2)   |
//+------------------------------------------------------------------+
class CEmaCrossSignalEngine : public ISignalEngine
{
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_timeframe;
   int               m_fastPeriod;
   int               m_slowPeriod;
   int               m_fastHandle;
   int               m_slowHandle;

public:
   CEmaCrossSignalEngine(string symbol, ENUM_TIMEFRAMES timeframe, int fastPeriod, int slowPeriod)
      : m_symbol(symbol),
        m_timeframe(timeframe),
        m_fastPeriod(fastPeriod),
        m_slowPeriod(slowPeriod),
        m_fastHandle(INVALID_HANDLE),
        m_slowHandle(INVALID_HANDLE)
   {
   }

   virtual ~CEmaCrossSignalEngine()
   {
      ReleaseHandles();
   }

   // คืนทรัพยากร Indicator Handles
   void ReleaseHandles()
   {
      if(m_fastHandle != INVALID_HANDLE)
      {
         IndicatorRelease(m_fastHandle);
         m_fastHandle = INVALID_HANDLE;
      }
      if(m_slowHandle != INVALID_HANDLE)
      {
         IndicatorRelease(m_slowHandle);
         m_slowHandle = INVALID_HANDLE;
      }
   }

   // สร้าง Indicator Handles สำหรับ Fast EMA และ Slow EMA โดยใช้ราคาปิด (PRICE_CLOSE)
   virtual bool InitSignal() override
   {
      ReleaseHandles();

      if(m_fastPeriod <= 0 || m_slowPeriod <= 0)
      {
         Print("[ERROR] EMA periods must be greater than 0");
         return false;
      }
      if(m_fastPeriod >= m_slowPeriod)
      {
         PrintFormat("[ERROR] InpFastPeriod (%d) must be less than InpSlowPeriod (%d)", m_fastPeriod, m_slowPeriod);
         return false;
      }

      m_fastHandle = iMA(m_symbol, m_timeframe, m_fastPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_slowHandle = iMA(m_symbol, m_timeframe, m_slowPeriod, 0, MODE_EMA, PRICE_CLOSE);

      if(m_fastHandle == INVALID_HANDLE || m_slowHandle == INVALID_HANDLE)
      {
         PrintFormat("[ERROR] Failed to create iMA handles! Error Code: %d", GetLastError());
         ReleaseHandles();
         return false;
      }

      return true;
   }

   // Pure Function ประเมินทิศทาง Regime จากค่า EMA ของแท่งเทียนที่ปิดแล้ว (Bar[1])
   static ENUM_TRADE_MODE EvaluateEmaRegime(double fastEmaClosedBar, double slowEmaClosedBar)
   {
      // เปรียบเทียบค่า EMA ณ แท่งที่ปิดแล้ว (ป้องกันปัญหาตลาดปิดข้ามจังหวะตัดกัน)
      if(fastEmaClosedBar > slowEmaClosedBar + 0.0000001)
         return TRADE_MODE_BUY;
      if(fastEmaClosedBar < slowEmaClosedBar - 0.0000001)
         return TRADE_MODE_SELL;

      return TRADE_MODE_NONE;
   }

   // ดึงค่า EMA จากแท่งที่ปิดแล้ว (Index 1 = Bar[1])
   virtual ENUM_TRADE_MODE GetCurrentSignal() override
   {
      if(m_fastHandle == INVALID_HANDLE || m_slowHandle == INVALID_HANDLE)
         return TRADE_MODE_NONE;

      double fastBuffer[];
      double slowBuffer[];
      ArraySetAsSeries(fastBuffer, true);
      ArraySetAsSeries(slowBuffer, true);

      // ดึงข้อมูลจาก start_pos = 1 (แท่งเทียนก่อนหน้าที่ปิดสมบูรณ์แล้ว ไม่ใช้แท่ง 0 ที่กำลังวิ่ง)
      if(CopyBuffer(m_fastHandle, 0, 1, 1, fastBuffer) != 1)
         return TRADE_MODE_NONE;
      if(CopyBuffer(m_slowHandle, 0, 1, 1, slowBuffer) != 1)
         return TRADE_MODE_NONE;

      return EvaluateEmaRegime(fastBuffer[0], slowBuffer[0]);
   }
};

//+------------------------------------------------------------------+
//| Class: CStatelessGridEngine (Core Grid & Reconciliation Logic)   |
//+------------------------------------------------------------------+
class CStatelessGridEngine
{
private:
   ulong             m_magic;
   string            m_symbol;
   double            m_lot;
   int               m_stepPoints;
   double            m_stepPrice;
   int               m_digits;
   double            m_point;

   // ระบบป้องกัน Order Flooding เมื่อเซิร์ฟเวอร์ปฏิเสธคำสั่งหรือตลาดปิด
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

   // กำหนดค่าเริ่มต้นให้กับ Engine
   bool Init(ulong magic, string symbol, double lot, int stepPoints, ISignalEngine *signalEngine)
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
      m_signalEngine = signalEngine;

      if(m_signalEngine == NULL || !m_signalEngine.InitSignal())
      {
         Print("[ERROR] Signal Engine initialization failed");
         return false;
      }

      m_digits    = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_point     = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_stepPrice = NormalizeDouble(m_stepPoints * m_point, m_digits);

      // ตรวจสอบ StopLevel และ FreezeLevel ขั้นต่ำของโบรกเกอร์
      long stopLevel        = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      long freezeLevel      = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
      long minAllowedPoints = MathMax(stopLevel, freezeLevel);

      if(m_stepPoints < minAllowedPoints)
      {
         PrintFormat("[ERROR] InpGridStepPoints (%d pts) is lower than broker min Stop/Freeze level (%d pts)",
                     m_stepPoints, minAllowedPoints);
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

   // Pure Function ตรวจสอบว่าพอร์ตต้องทำ Reconciliation (ล้างไม้ฝั่งตรงข้าม) หรือไม่
   static bool NeedsReconciliation(ENUM_TRADE_MODE currentRegime, int buyCount, int sellCount)
   {
      if(currentRegime == TRADE_MODE_BUY && sellCount > 0)
         return true; // ตลาดอยู่โหมด BUY แต่มีออเดอร์ SELL ค้างอยู่ ต้องปิด SELL ทิ้ง
      if(currentRegime == TRADE_MODE_SELL && buyCount > 0)
         return true; // ตลาดอยู่โหมด SELL แต่มีออเดอร์ BUY ค้างอยู่ ต้องปิด BUY ทิ้ง

      return false;
   }

   // Pure Function คำนวณการเปิดไม้ถัดไปและล็อกระยะ TP 1 Step
   static bool ShouldOpenNextOrder(ENUM_TRADE_MODE mode, int activeModePosCount,
                                   double extremumPrice, double currentPrice,
                                   double stepPrice, int digits, double &calculatedTP)
   {
      if(mode != TRADE_MODE_BUY && mode != TRADE_MODE_SELL)
         return false;

      if(activeModePosCount == 0)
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

   // สแกนพอร์ตแบบ Stateless แยกนับจำนวนไม้ทั้งฝั่ง BUY และ SELL พร้อมหาค่า Extremum
   void ScanAllPositions(int &buyCount, int &sellCount, double &lowestBuy, double &highestSell)
   {
      buyCount    = 0;
      sellCount   = 0;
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

               if(type == POSITION_TYPE_BUY)
               {
                  buyCount++;
                  if(openPrice < lowestBuy)
                     lowestBuy = openPrice;
               }
               else if(type == POSITION_TYPE_SELL)
               {
                  sellCount++;
                  if(openPrice > highestSell)
                     highestSell = openPrice;
               }
            }
         }
      }
   }

   // สั่งปิดออเดอร์ฝั่งตรงข้ามทั้งหมด คืนค่า true เมื่อปิดสำเร็จครบทุกไม้
   bool CloseOppositePositions(ENUM_TRADE_MODE targetMode)
   {
      bool allClosed = true;
      int total      = PositionsTotal();

      for(int i = total - 1; i >= 0; i--)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket > 0)
         {
            if(PositionGetString(POSITION_SYMBOL) == m_symbol &&
               PositionGetInteger(POSITION_MAGIC) == m_magic)
            {
               long type = PositionGetInteger(POSITION_TYPE);
               bool isOpposite = (targetMode == TRADE_MODE_BUY && type == POSITION_TYPE_SELL) ||
                                 (targetMode == TRADE_MODE_SELL && type == POSITION_TYPE_BUY);

               if(isOpposite)
               {
                  m_lastOrderAttemptTime = TimeCurrent();
                  if(!m_trade.PositionClose(ticket))
                  {
                     allClosed = false;
                     m_consecutiveFailures++;
                     PrintFormat("[RECONCILE FAIL] Failed to close opposite ticket #%I64u! Error: %d", ticket, GetLastError());
                  }
                  else
                  {
                     PrintFormat("[RECONCILE CLOSE] Closed opposite position ticket #%I64u", ticket);
                  }
               }
            }
         }
      }

      if(allClosed)
         m_consecutiveFailures = 0;

      return allClosed;
   }

   // ประมวลผลหลักทุก Tick แบบ Stateless
   void OnTickProcess()
   {
      if(m_signalEngine == NULL) return;

      // ตรวจสอบ Cooldown ป้องกันการยิงรัวกรณีตลาดปิดหรือเกิด Error
      if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
      {
         datetime now = TimeCurrent();
         if(now - m_lastOrderAttemptTime < FAILURE_COOLDOWN_SEC)
         {
            return;
         }
      }

      // 1. อ่านสภาวะเทรนด์ปัจจุบันจากแท่งเทียนที่ปิดแล้ว (Bar[1])
      ENUM_TRADE_MODE currentMode = m_signalEngine.GetCurrentSignal();
      if(currentMode == TRADE_MODE_NONE)
      {
         return; // รอให้ข้อมูล EMA พร้อม หรือกรณีเส้นทับกันสนิท
      }

      // 2. สแกนพอร์ตสดเพื่อดูจำนวนไม้ BUY และ SELL ที่มีอยู่จริง
      int buyCount       = 0;
      int sellCount      = 0;
      double lowestBuy   = 0.0;
      double highestSell = 0.0;
      ScanAllPositions(buyCount, sellCount, lowestBuy, highestSell);

      // 3. Stateless Reconciliation: หากมีไม้ฝั่งตรงข้ามค้างอยู่ (เช่น ค้างมาจากช่วงตลาดปิด) ให้สั่งปิดทั้งหมดก่อน
      if(NeedsReconciliation(currentMode, buyCount, sellCount))
      {
         PrintFormat("[RECONCILE] EMA Regime is %s, but opposite positions exist (BUY:%d, SELL:%d). Closing opposite positions...",
                     (currentMode == TRADE_MODE_BUY ? "BUY" : "SELL"), buyCount, sellCount);

         if(!CloseOppositePositions(currentMode))
         {
            // หากยังปิดไม้ฝั่งตรงข้ามไม่หมด (เช่น ตลาดปิด) ให้จบ Tick นี้และรอทำซ้ำในรอบถัดไป ห้ามเปิดไม้ใหม่ซ้อน
            return;
         }

         // สแกนพอร์ตใหม่อีกครั้งหลังปิดไม้ฝั่งตรงข้ามสำเร็จ
         ScanAllPositions(buyCount, sellCount, lowestBuy, highestSell);
      }

      // 4. ดำเนินการคำนวณและเปิดออเดอร์ Grid ตามทิศทาง Regime ปัจจุบัน
      int activeCount      = (currentMode == TRADE_MODE_BUY) ? buyCount : sellCount;
      double extremumPrice = (currentMode == TRADE_MODE_BUY) ? lowestBuy : highestSell;

      double ask          = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double bid          = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double currentPrice = (currentMode == TRADE_MODE_BUY) ? ask : bid;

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
//| Unit Testing Framework (ทดสอบตรรกะ V2 & Market-Closed Reconcile)  |
//+------------------------------------------------------------------+
void RunUnitTests()
{
   Print("==================================================");
   Print("   STARTING UNIT TESTS: StatelessGridEA_v2 (2.00) ");
   Print("==================================================");

   int passed       = 0;
   int failed       = 0;
   double stepPrice = 1.00;
   int digits       = 2;
   double calcTP    = 0.0;

   // Test 1: EMA Regime Detection on Closed Bar (Bar[1])
   if(CEmaCrossSignalEngine::EvaluateEmaRegime(2655.50, 2650.00) == TRADE_MODE_BUY &&
      CEmaCrossSignalEngine::EvaluateEmaRegime(2645.00, 2650.00) == TRADE_MODE_SELL &&
      CEmaCrossSignalEngine::EvaluateEmaRegime(2650.00, 2650.00) == TRADE_MODE_NONE)
   {
      Print("[PASS] Test 1: EMA Closed-Bar Regime Detection (BUY / SELL / NONE)");
      passed++;
   }
   else { Print("[FAIL] Test 1: EMA Regime Detection Failed"); failed++; }

   // Test 2: Market-Closed Crossover Stateless Reconciliation
   // จำลองเคส 22:00 ตัดขึ้นเป็น BUY แต่ตลาดปิดตอน 23:00 ทำให้ยังมีไม้ SELL ค้างอยู่ 3 ไม้ตอน 01:00
   bool reconcileBuy  = CStatelessGridEngine::NeedsReconciliation(TRADE_MODE_BUY, 0, 3);
   bool reconcileSell = CStatelessGridEngine::NeedsReconciliation(TRADE_MODE_SELL, 2, 0);
   bool noReconcile   = !CStatelessGridEngine::NeedsReconciliation(TRADE_MODE_BUY, 2, 0);
   if(reconcileBuy && reconcileSell && noReconcile)
   {
      Print("[PASS] Test 2: Stateless Reconciliation on Market-Closed Crossover");
      passed++;
   }
   else { Print("[FAIL] Test 2: Stateless Reconciliation Logic Failed"); failed++; }

   // Test 3: First Order Entry on Empty Portfolio (BUY & SELL)
   if(CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, DBL_MAX, 2650.00, stepPrice, digits, calcTP) &&
      MathAbs(calcTP - 2651.00) < 0.001)
   {
      Print("[PASS] Test 3: First Order Entry on Empty Portfolio");
      passed++;
   }
   else { Print("[FAIL] Test 3: First Order Entry Failed"); failed++; }

   // Test 4: Price Gap Handling (BUY 3 Steps Gap & SELL 2 Steps Gap)
   double buyGapTP  = 0.0;
   double sellGapTP = 0.0;
   bool buyGapOk    = CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 1, 2650.00, 2647.00, stepPrice, digits, buyGapTP);
   bool sellGapOk   = CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_SELL, 1, 2650.00, 2652.00, stepPrice, digits, sellGapTP);
   if(buyGapOk && MathAbs(buyGapTP - 2648.00) < 0.001 &&
      sellGapOk && MathAbs(sellGapTP - 2651.00) < 0.001)
   {
      Print("[PASS] Test 4: BUY & SELL Price Gap Handling (TP strictly locked to 1 Step)");
      passed++;
   }
   else { Print("[FAIL] Test 4: Price Gap Handling Failed"); failed++; }

   // Test 5: Re-entry / Grid Recycling Trigger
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
   PrintFormat("[INIT] Initializing StatelessGridEA_v2 (v2.00) on %s...", _Symbol);

   if(InpRunUnitTests)
   {
      RunUnitTests();
   }

   // สร้าง EMA Cross Signal Engine ตามพารามิเตอร์ที่ผู้ใช้กำหนด
   ISignalEngine *signalEngine = new CEmaCrossSignalEngine(_Symbol, InpEmaTimeframe, InpFastPeriod, InpSlowPeriod);

   if(!ExtGridEngine.Init(InpMagicNumber, _Symbol, InpLotSize, InpGridStepPoints, signalEngine))
   {
      Print("[INIT FAILED] Grid Engine v2 setup failed safety or indicator checks");
      return INIT_FAILED;
   }

   PrintFormat("[INIT SUCCESS] Grid Step: %d Points | EMA Timeframe: %s | Fast EMA: %d | Slow EMA: %d",
               InpGridStepPoints,
               EnumToString(InpEmaTimeframe),
               InpFastPeriod,
               InpSlowPeriod);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   PrintFormat("[DEINIT] StatelessGridEA_v2 stopped (Reason: %d)", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   ExtGridEngine.OnTickProcess();
}
//+------------------------------------------------------------------+
