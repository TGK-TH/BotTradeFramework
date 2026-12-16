//+------------------------------------------------------------------+
//|                                         StatelessGridEA_v2_2.mq5 |
//|                                  Developer Team - Grid Trading EA|
//|    Architecture: Stateless EMA + ADX + Combo Set Risk Management |
//|      Version: 2.21 (Unified Server-Side BreakEven TP + Combo Set)|
//|                                      Platform: MetaTrader 5 MQL5 |
//+------------------------------------------------------------------+
#property copyright "Developer Team"
#property link      "https://www.mql5.com"
#property version   "2.21"
#property strict

// เรียกใช้ Standard Trade Library ของ MT5
#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

//+------------------------------------------------------------------+
//| Enum กำหนดโหมดการเทรด                                             |
//+------------------------------------------------------------------+
enum ENUM_TRADE_MODE
{
   TRADE_MODE_NONE = -1, // Neutral / Waiting for Indicator Data
   TRADE_MODE_BUY  = 0,  // BUY Mode (Long Grid)
   TRADE_MODE_SELL = 1   // SELL Mode (Short Grid)
};

//+------------------------------------------------------------------+
//| Struct เก็บค่าสถานะสัญญาณจากแท่งเทียนที่ปิดแล้ว (Bar[1])            |
//+------------------------------------------------------------------+
struct SSignalSnapshot
{
   bool              isValid;         // สถานะความพร้อมของข้อมูล
   ENUM_TRADE_MODE   regime;          // ทิศทาง EMA (BUY / SELL / NONE)
   double            fastEma;         // ค่า Fast EMA ของแท่ง Bar[1]
   double            slowEma;         // ค่า Slow EMA ของแท่ง Bar[1]
   double            adx;             // ค่า ADX Main Line ของแท่ง Bar[1]
   double            closedBarPrice;  // ราคาปิด Close[1] ของแท่ง Bar[1]
};

//+------------------------------------------------------------------+
//| Input Parameters (UI แสดงผลเป็นภาษาอังกฤษทั้งหมด)                   |
//+------------------------------------------------------------------+
input group "=== General Grid Settings ==="
input ulong             InpMagicNumber          = 100221;    // Magic Number (V2.2 Default)
input double            InpLotSize              = 0.01;      // Fixed Lot Size
input int               InpGridStepPoints       = 100;       // Grid Step (Points)
input int               InpMaxOrders            = 4;         // Max Grid Orders Per Cycle

input group "=== EMA Trend Regime Settings ==="
input ENUM_TIMEFRAMES   InpEmaTimeframe         = PERIOD_H1; // Indicator Timeframe
input int               InpFastPeriod           = 12;        // Fast EMA Period
input int               InpSlowPeriod           = 26;        // Slow EMA Period

input group "=== ADX Flip Filter & Emergency Guard ==="
input int               InpAdxPeriod            = 14;        // ADX Period
input double            InpAdxThreshold         = 25.0;      // Min ADX for Trend Flip Reconciliation
input double            InpEmergencyStepMult    = 2.0;       // Emergency Cut Multiplier (x Grid Step)

input group "=== Combo Set: Anti-Top Trap & Basket Protection ==="
input double            InpMaxFloatingLossUSD   = 200.0;     // Max Basket Floating Loss in USD (0 = Off)
input bool              InpUseBreakEvenAtMax    = true;      // Enable Unified Break-Even TP at MaxOrders
input double            InpBreakEvenProfitUSD   = 2.0;       // Target Net Profit USD for Break-Even Basket
input double            InpMaxEntryDistMult     = 3.0;       // Max Entry Distance from Fast EMA (x Step, 0 = Off)

input group "=== Testing & Diagnostics ==="
input bool              InpRunUnitTests         = true;      // Run Unit Tests on Startup

//+------------------------------------------------------------------+
//| Interface: ISignalEngine                                         |
//+------------------------------------------------------------------+
class ISignalEngine
{
public:
   virtual      ~ISignalEngine() {}
   virtual bool  InitSignal() = 0;
   virtual bool  GetSignalSnapshot(SSignalSnapshot &snapshot) = 0;
};

//+------------------------------------------------------------------+
//| Class: CEmaAdxSignalEngine (Implementation สำหรับ Version 2.21)  |
//+------------------------------------------------------------------+
class CEmaAdxSignalEngine : public ISignalEngine
{
private:
   string            m_symbol;
   ENUM_TIMEFRAMES   m_timeframe;
   int               m_fastPeriod;
   int               m_slowPeriod;
   int               m_adxPeriod;
   int               m_fastHandle;
   int               m_slowHandle;
   int               m_adxHandle;

public:
   CEmaAdxSignalEngine(string symbol, ENUM_TIMEFRAMES timeframe, int fastPeriod, int slowPeriod, int adxPeriod)
      : m_symbol(symbol),
        m_timeframe(timeframe),
        m_fastPeriod(fastPeriod),
        m_slowPeriod(slowPeriod),
        m_adxPeriod(adxPeriod),
        m_fastHandle(INVALID_HANDLE),
        m_slowHandle(INVALID_HANDLE),
        m_adxHandle(INVALID_HANDLE)
   {
   }

   virtual ~CEmaAdxSignalEngine()
   {
      ReleaseHandles();
   }

   // คืนทรัพยากร Indicator Handles ทั้งหมด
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
      if(m_adxHandle != INVALID_HANDLE)
      {
         IndicatorRelease(m_adxHandle);
         m_adxHandle = INVALID_HANDLE;
      }
   }

   // สร้าง Indicator Handles สำหรับ Fast EMA, Slow EMA และ ADX
   virtual bool InitSignal() override
   {
      ReleaseHandles();

      if(m_fastPeriod <= 0 || m_slowPeriod <= 0 || m_adxPeriod <= 0)
      {
         Print("[ERROR] EMA and ADX periods must be greater than 0");
         return false;
      }
      if(m_fastPeriod >= m_slowPeriod)
      {
         PrintFormat("[ERROR] InpFastPeriod (%d) must be less than InpSlowPeriod (%d)", m_fastPeriod, m_slowPeriod);
         return false;
      }

      m_fastHandle = iMA(m_symbol, m_timeframe, m_fastPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_slowHandle = iMA(m_symbol, m_timeframe, m_slowPeriod, 0, MODE_EMA, PRICE_CLOSE);
      m_adxHandle  = iADX(m_symbol, m_timeframe, m_adxPeriod);

      if(m_fastHandle == INVALID_HANDLE || m_slowHandle == INVALID_HANDLE || m_adxHandle == INVALID_HANDLE)
      {
         PrintFormat("[ERROR] Failed to create indicator handles! Error Code: %d", GetLastError());
         ReleaseHandles();
         return false;
      }

      return true;
   }

   // Pure Function ประเมินทิศทาง Regime จากค่า EMA ของแท่งเทียนที่ปิดแล้ว (Bar[1])
   static ENUM_TRADE_MODE EvaluateEmaRegime(double fastEmaClosedBar, double slowEmaClosedBar)
   {
      if(fastEmaClosedBar > slowEmaClosedBar + 0.0000001)
         return TRADE_MODE_BUY;
      if(fastEmaClosedBar < slowEmaClosedBar - 0.0000001)
         return TRADE_MODE_SELL;

      return TRADE_MODE_NONE;
   }

   // ดึงค่า Fast EMA, Slow EMA, ADX และราคาปิดจากแท่งที่ปิดสมบูรณ์แล้ว (Index 1 = Bar[1])
   virtual bool GetSignalSnapshot(SSignalSnapshot &snapshot) override
   {
      snapshot.isValid        = false;
      snapshot.regime         = TRADE_MODE_NONE;
      snapshot.fastEma        = 0.0;
      snapshot.slowEma        = 0.0;
      snapshot.adx            = 0.0;
      snapshot.closedBarPrice = 0.0;

      if(m_fastHandle == INVALID_HANDLE || m_slowHandle == INVALID_HANDLE || m_adxHandle == INVALID_HANDLE)
         return false;

      double fastBuffer[];
      double slowBuffer[];
      double adxBuffer[];
      double closeBuffer[];

      ArraySetAsSeries(fastBuffer, true);
      ArraySetAsSeries(slowBuffer, true);
      ArraySetAsSeries(adxBuffer, true);
      ArraySetAsSeries(closeBuffer, true);

      // ดึงข้อมูลจาก Shift = 1 (แท่งที่ปิดแล้วเท่านั้น เพื่อป้องกันสัญญาณหลอกระหว่างแท่ง)
      if(CopyBuffer(m_fastHandle, 0, 1, 1, fastBuffer) != 1)
         return false;
      if(CopyBuffer(m_slowHandle, 0, 1, 1, slowBuffer) != 1)
         return false;
      if(CopyBuffer(m_adxHandle, 0, 1, 1, adxBuffer) != 1)
         return false;
      if(CopyClose(m_symbol, m_timeframe, 1, 1, closeBuffer) != 1)
         return false;

      snapshot.fastEma        = fastBuffer[0];
      snapshot.slowEma        = slowBuffer[0];
      snapshot.adx            = adxBuffer[0];
      snapshot.closedBarPrice = closeBuffer[0];
      snapshot.regime         = EvaluateEmaRegime(snapshot.fastEma, snapshot.slowEma);
      snapshot.isValid        = (snapshot.regime != TRADE_MODE_NONE);

      return snapshot.isValid;
   }
};

//+------------------------------------------------------------------+
//| Class: CStatelessGridEngine (Core Grid & Combo Set Logic v2.21)  |
//+------------------------------------------------------------------+
class CStatelessGridEngine
{
private:
   ulong             m_magic;
   string            m_symbol;
   double            m_lot;
   int               m_stepPoints;
   double            m_stepPrice;
   int               m_maxOrders;
   double            m_adxThreshold;
   double            m_emergencyStepMult;
   double            m_emergencyDistance;

   // พารามิเตอร์สำหรับ Combo Set (Version 2.21)
   double            m_maxFloatingLossUSD;
   bool              m_useBreakEvenAtMax;
   double            m_breakEvenProfitUSD;
   double            m_maxEntryDistMult;
   double            m_maxEntryDistance;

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
      ClearSignalEngine();
   }

   void ClearSignalEngine()
   {
      if(m_signalEngine != NULL)
      {
         delete m_signalEngine;
         m_signalEngine = NULL;
      }
   }

   // กำหนดค่าเริ่มต้นและตรวจสอบความถูกต้องของพารามิเตอร์ทั้งหมด
   bool Init(ulong magic, string symbol, double lot, int stepPoints, int maxOrders,
             double adxThreshold, double emergencyStepMult,
             double maxFloatingLossUSD, bool useBreakEvenAtMax, double breakEvenProfitUSD,
             double maxEntryDistMult, ISignalEngine *signalEngine)
   {
      ClearSignalEngine();
      m_signalEngine = signalEngine;

      m_magic              = magic;
      m_symbol             = symbol;
      m_lot                = lot;
      m_stepPoints         = stepPoints;
      m_maxOrders          = maxOrders;
      m_adxThreshold       = adxThreshold;
      m_emergencyStepMult  = emergencyStepMult;
      m_maxFloatingLossUSD = maxFloatingLossUSD;
      m_useBreakEvenAtMax  = useBreakEvenAtMax;
      m_breakEvenProfitUSD = breakEvenProfitUSD;
      m_maxEntryDistMult   = maxEntryDistMult;

      if(m_signalEngine == NULL || !m_signalEngine.InitSignal())
      {
         Print("[ERROR] Signal Engine initialization failed");
         ClearSignalEngine();
         return false;
      }

      if(m_maxOrders <= 0)
      {
         Print("[ERROR] InpMaxOrders must be greater than 0");
         ClearSignalEngine();
         return false;
      }

      if(m_adxThreshold < 0.0 || m_emergencyStepMult <= 0.0)
      {
         Print("[ERROR] InpAdxThreshold must be >= 0 and InpEmergencyStepMult must be > 0");
         ClearSignalEngine();
         return false;
      }

      if(m_maxFloatingLossUSD < 0.0 || m_maxEntryDistMult < 0.0)
      {
         Print("[ERROR] InpMaxFloatingLossUSD and InpMaxEntryDistMult must be >= 0");
         ClearSignalEngine();
         return false;
      }

      m_digits            = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_point             = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_stepPrice         = NormalizeDouble(m_stepPoints * m_point, m_digits);
      m_emergencyDistance = NormalizeDouble(m_emergencyStepMult * m_stepPrice, m_digits);
      m_maxEntryDistance  = (m_maxEntryDistMult > 0.0) ? NormalizeDouble(m_maxEntryDistMult * m_stepPrice, m_digits) : 0.0;

      // ตรวจสอบ StopLevel และ FreezeLevel ขั้นต่ำของโบรกเกอร์
      long stopLevel        = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      long freezeLevel      = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
      long minAllowedPoints = MathMax(stopLevel, freezeLevel);

      if(m_stepPoints < minAllowedPoints)
      {
         PrintFormat("[ERROR] InpGridStepPoints (%d pts) is lower than broker min Stop/Freeze level (%d pts)",
                     m_stepPoints, minAllowedPoints);
         ClearSignalEngine();
         return false;
      }

      if(m_stepPoints <= 0 || m_stepPrice <= 0.0)
      {
         Print("[ERROR] GridStepPoints must be greater than 0");
         ClearSignalEngine();
         return false;
      }

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetDeviationInPoints(20);
      m_trade.SetTypeFillingBySymbol(m_symbol);

      m_consecutiveFailures  = 0;
      m_lastOrderAttemptTime = 0;

      return true;
   }

   // Pure Function กลไก A (Combo Set): ตรวจสอบการคัตล้างพอร์ตเมื่อผลรวมขาดทุนเกิน InpMaxFloatingLossUSD
   static bool ShouldCutByMaxLoss(double maxFloatingLossUSD, int posCount, double floatingProfitUSD)
   {
      if(maxFloatingLossUSD <= 0.0 || posCount <= 0)
         return false;

      if(floatingProfitUSD <= (-maxFloatingLossUSD + 0.00001))
         return true;

      return false;
   }

   // Pure Function กลไก C (Combo Set): ตรวจสอบการรวบปิดหนีดอยเท่าทุนเมื่อจำนวนไม้ชนเพดาน InpMaxOrders
   static bool ShouldCloseBreakEvenBasket(bool useBreakEvenAtMax, int posCount, int maxOrders,
                                          double floatingProfitUSD, double breakEvenProfitUSD)
   {
      if(!useBreakEvenAtMax || maxOrders <= 0 || posCount < maxOrders)
         return false;

      if(floatingProfitUSD >= (breakEvenProfitUSD - 0.00001))
         return true;

      return false;
   }

   // Pure Function กลไก C (Version 2.21 - แบบที่ 2):
   // คำนวณราคาเส้น TP รวม (Unified Break-Even TP Price) จากราคาเฉลี่ยถ่วงน้ำหนัก Volume + กำไรเป้าหมาย + ชดเชย Swap
   static double CalculateUnifiedBreakEvenTP(ENUM_TRADE_MODE mode, double weightedPriceSum, double totalVolume,
                                             double breakEvenProfitUSD, double totalSwapUSD,
                                             double tickValue, double tickSize, int digits)
   {
      if(totalVolume <= 0.0 || tickValue <= 0.0 || tickSize <= 0.0)
         return 0.0;

      // 1. คำนวณราคาเปิดเฉลี่ย (Break-Even Average Price) ของทุกไม้ในชุด
      double avgOpenPrice = weightedPriceSum / totalVolume;

      // 2. คำนวณมูลค่าต่อการเคลื่อนที่ 1.0 หน่วยราคา (เช่น $1 บนทองคำ) ของ Volume รวมทั้งหมด
      double valuePerPriceUnit = totalVolume * (tickValue / tickSize);
      if(valuePerPriceUnit <= 0.0)
         return 0.0;

      // 3. คำนวณระยะราคาที่ต้องบวกเพิ่มเพื่อให้ได้กำไรสุทธิ = breakEvenProfitUSD (หักลบชดเชย Swap ที่ค้างอยู่)
      double requiredGrossProfitUSD = breakEvenProfitUSD - totalSwapUSD;
      double priceOffset            = requiredGrossProfitUSD / valuePerPriceUnit;

      double unifiedTP = 0.0;
      if(mode == TRADE_MODE_BUY)
         unifiedTP = avgOpenPrice + priceOffset;
      else if(mode == TRADE_MODE_SELL)
         unifiedTP = avgOpenPrice - priceOffset;
      else
         return 0.0;

      return NormalizeDouble(unifiedTP, digits);
   }

   // Pure Function ตรวจสอบเงื่อนไขคัตหนีตายฉุกเฉิน (Emergency Cut - แบบ B)
   static bool ShouldEmergencyCut(int buyCount, int sellCount, double closedBarPrice,
                                  double slowEma, double emergencyDistance, ENUM_TRADE_MODE &cutModeOut)
   {
      cutModeOut = TRADE_MODE_NONE;
      if(emergencyDistance <= 0.0)
         return false;

      if(buyCount > 0 && closedBarPrice <= (slowEma - emergencyDistance + 0.0000001))
      {
         cutModeOut = TRADE_MODE_BUY;
         return true;
      }

      if(sellCount > 0 && closedBarPrice >= (slowEma + emergencyDistance - 0.0000001))
      {
         cutModeOut = TRADE_MODE_SELL;
         return true;
      }

      return false;
   }

   // Pure Function ตรวจสอบการคัตสลับฝั่งตามเทรนด์ปกติ (ต้องมี ADX >= Threshold ยืนยัน)
   static bool NeedsNormalReconciliation(ENUM_TRADE_MODE currentRegime, double currentAdx,
                                         double adxThreshold, int buyCount, int sellCount)
   {
      if(currentAdx < adxThreshold - 0.0000001)
         return false;

      if(currentRegime == TRADE_MODE_BUY && sellCount > 0)
         return true;
      if(currentRegime == TRADE_MODE_SELL && buyCount > 0)
         return true;

      return false;
   }

   // Pure Function ตรวจสอบการเปิดไม้แรก (Grid #1) และการเปิดไม้ถัวเพิ่ม (Grid #2..#N)
   // รองรับการตั้ง TP = 0.0 ในจังหวะเปิดไม้สุดท้ายที่ชนเพดาน MaxOrders เพื่อรอรวบเส้น TP รวม
   static bool ShouldOpenNextOrder(ENUM_TRADE_MODE currentRegime, int activeModePosCount, int oppositeModePosCount,
                                   int maxOrders, bool useBreakEvenAtMax, double extremumPrice, double currentPrice,
                                   double closedBarPrice, double fastEma, double slowEma,
                                   double emergencyDistance, double maxEntryDistance,
                                   double stepPrice, int digits, double &calculatedTP)
   {
      if(currentRegime != TRADE_MODE_BUY && currentRegime != TRADE_MODE_SELL)
         return false;

      // 1. Anti-Hedging Guard: ห้ามเปิดออเดอร์ฝั่งใหม่หากยังมีออเดอร์ฝั่งตรงข้ามค้างอยู่ในพอร์ต
      if(oppositeModePosCount > 0)
         return false;

      // 2. Max Orders Guard: ห้ามเปิดออเดอร์เกินจำนวนไม้สูงสุดที่กำหนด
      if(activeModePosCount >= maxOrders)
         return false;

      // 3. Anti-PingPong Emergency Zone Guard:
      if(emergencyDistance > 0.0)
      {
         if(currentRegime == TRADE_MODE_BUY && closedBarPrice <= (slowEma - emergencyDistance + 0.0000001))
            return false;
         if(currentRegime == TRADE_MODE_SELL && closedBarPrice >= (slowEma + emergencyDistance - 0.0000001))
            return false;
      }

      // 4. Slow EMA Live Price Guard: ราคาตลาดปัจจุบันต้องไม่หลุดเส้นฐาน Slow EMA
      if(currentRegime == TRADE_MODE_BUY && currentPrice < (slowEma - 0.0000001))
         return false;
      if(currentRegime == TRADE_MODE_SELL && currentPrice > (slowEma + 0.0000001))
         return false;

      // ตรวจสอบว่าไม้ที่กำลังจะเปิดนี้ เป็นไม้ที่ชนเพดาน InpMaxOrders พอดีหรือไม่
      bool isReachingMaxOrders = (useBreakEvenAtMax && (activeModePosCount + 1 >= maxOrders));

      // 5. กรณีพอร์ตว่าง (เปิดไม้แรก Grid #1):
      if(activeModePosCount == 0)
      {
         if(currentRegime == TRADE_MODE_BUY && closedBarPrice < (slowEma - 0.0000001))
            return false;
         if(currentRegime == TRADE_MODE_SELL && closedBarPrice > (slowEma + 0.0000001))
            return false;

         // กลไก B (Combo Set - Overextended Entry Filter):
         if(maxEntryDistance > 0.0)
         {
            if(currentRegime == TRADE_MODE_BUY && currentPrice > (fastEma + maxEntryDistance + 0.0000001))
               return false;
            if(currentRegime == TRADE_MODE_SELL && currentPrice < (fastEma - maxEntryDistance - 0.0000001))
               return false;
         }

         if(isReachingMaxOrders)
            calculatedTP = 0.0; // หากตั้ง MaxOrders = 1 และเปิดโหมด BreakEven ให้ใช้ Unified TP
         else
         {
            calculatedTP = (currentRegime == TRADE_MODE_BUY) ? (currentPrice + stepPrice) : (currentPrice - stepPrice);
            calculatedTP = NormalizeDouble(calculatedTP, digits);
         }
         return true;
      }

      // 6. กรณีมีไม้ในพอร์ตแล้ว (เปิดไม้ถัวเพิ่ม Grid #2..#N): วัดระยะ Grid Step จากไม้ริมสุด
      if(currentRegime == TRADE_MODE_BUY)
      {
         if(currentPrice <= (extremumPrice - stepPrice + 0.00001))
         {
            // หากไม้นี้เป็นไม้ที่ครบเพดาน MaxOrders (เช่น ไม้ที่ #4) ให้เปิดโดยไม่ใส่ TP เดี่ยว (TP = 0.0)
            // เพื่อไม่ให้ชิงตัด TP ไปก่อน แล้วระบบจะสั่ง PositionModify รวบเส้น TP ทั้ง 4 ไม้ไปที่จุดคุ้มทุนรวมทันที!
            calculatedTP = isReachingMaxOrders ? 0.0 : NormalizeDouble(currentPrice + stepPrice, digits);
            return true;
         }
      }
      else if(currentRegime == TRADE_MODE_SELL)
      {
         if(currentPrice >= (extremumPrice + stepPrice - 0.00001))
         {
            calculatedTP = isReachingMaxOrders ? 0.0 : NormalizeDouble(currentPrice - stepPrice, digits);
            return true;
         }
      }

      return false;
   }

   // สแกนพอร์ตสดแบบ Stateless พร้อมคำนวณค่าเฉลี่ยถ่วงน้ำหนัก Volume และ Swap สำหรับคำนวณ Unified Break-Even TP
   void ScanAllPositions(int &buyCount, int &sellCount, double &lowestBuy, double &highestSell,
                         double &buyFloatingUSD, double &sellFloatingUSD,
                         double &buyWeightedPriceSum, double &buyTotalVolume, double &buyTotalSwapUSD,
                         double &sellWeightedPriceSum, double &sellTotalVolume, double &sellTotalSwapUSD)
   {
      buyCount             = 0;
      sellCount            = 0;
      lowestBuy            = DBL_MAX;
      highestSell          = -DBL_MAX;
      buyFloatingUSD       = 0.0;
      sellFloatingUSD      = 0.0;
      buyWeightedPriceSum  = 0.0;
      buyTotalVolume       = 0.0;
      buyTotalSwapUSD      = 0.0;
      sellWeightedPriceSum = 0.0;
      sellTotalVolume      = 0.0;
      sellTotalSwapUSD     = 0.0;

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
               double volume    = PositionGetDouble(POSITION_VOLUME);
               double profit    = PositionGetDouble(POSITION_PROFIT);
               double swap      = PositionGetDouble(POSITION_SWAP);
               double netProfit = profit + swap;

               if(type == POSITION_TYPE_BUY)
               {
                  buyCount++;
                  buyFloatingUSD      += netProfit;
                  buyWeightedPriceSum += (openPrice * volume);
                  buyTotalVolume      += volume;
                  buyTotalSwapUSD     += swap;
                  if(openPrice < lowestBuy)
                     lowestBuy = openPrice;
               }
               else if(type == POSITION_TYPE_SELL)
               {
                  sellCount++;
                  sellFloatingUSD      += netProfit;
                  sellWeightedPriceSum += (openPrice * volume);
                  sellTotalVolume      += volume;
                  sellTotalSwapUSD     += swap;
                  if(openPrice > highestSell)
                     highestSell = openPrice;
               }
            }
         }
      }
   }

   // แบบที่ 2 (Version 2.21): ขยับเส้น TP ของทุกไม้ในฝั่งนั้นไปรวมกันที่จุด Break-Even + Profit บนเซิร์ฟเวอร์โบรกเกอร์
   void SyncUnifiedBreakEvenTP(ENUM_TRADE_MODE mode, double weightedPriceSum, double totalVolume, double totalSwapUSD)
   {
      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);

      double unifiedTP = CalculateUnifiedBreakEvenTP(mode, weightedPriceSum, totalVolume,
                                                     m_breakEvenProfitUSD, totalSwapUSD,
                                                     tickValue, tickSize, m_digits);
      if(unifiedTP <= 0.0)
         return;

      // ตรวจสอบระยะห่างขั้นต่ำ StopLevel ของโบรกเกอร์ก่อนส่งคำสั่ง Modify
      long stopLevelPts  = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minStopDist = stopLevelPts * m_point;
      double bid         = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask         = SymbolInfoDouble(m_symbol, SYMBOL_ASK);

      if(mode == TRADE_MODE_BUY && unifiedTP <= (bid + minStopDist))
         return; // ถ้าราคาปัจจุบันวิ่งขึ้นมาแตะหรือเกินจุด Unified TP แล้ว ให้ระบบ Market Close จัดการแทน
      if(mode == TRADE_MODE_SELL && unifiedTP >= (ask - minStopDist))
         return;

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
               bool isTargetDir = (mode == TRADE_MODE_BUY && type == POSITION_TYPE_BUY) ||
                                  (mode == TRADE_MODE_SELL && type == POSITION_TYPE_SELL);

               if(isTargetDir)
               {
                  double currentSL = PositionGetDouble(POSITION_SL);
                  double currentTP = PositionGetDouble(POSITION_TP);

                  // หาก TP ของไม้นี้ยังไม่ตรงกับเส้น Unified Break-Even TP ให้สั่งขยับมารวมกันทันที
                  if(MathAbs(currentTP - unifiedTP) > (0.5 * m_point))
                  {
                     if(m_trade.PositionModify(ticket, currentSL, unifiedTP))
                     {
                        PrintFormat("[UNIFIED BE TP] Moved TP of ticket #%I64u (%s) from %.*f to Unified Break-Even TP: %.*f",
                                    ticket, (mode == TRADE_MODE_BUY ? "BUY" : "SELL"),
                                    m_digits, currentTP, m_digits, unifiedTP);
                     }
                     else
                     {
                        PrintFormat("[UNIFIED BE TP WARN] Could not modify TP of ticket #%I64u to %.*f (Error: %d)",
                                    ticket, m_digits, unifiedTP, GetLastError());
                     }
                  }
               }
            }
         }
      }
   }

   // สั่งปิดออเดอร์ตามฝั่งที่ระบุ
   bool ClosePositionsByMode(ENUM_TRADE_MODE modeToClose, string reasonTag)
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
               long type        = PositionGetInteger(POSITION_TYPE);
               bool shouldClose = (modeToClose == TRADE_MODE_BUY && type == POSITION_TYPE_BUY) ||
                                  (modeToClose == TRADE_MODE_SELL && type == POSITION_TYPE_SELL);

               if(shouldClose)
               {
                  m_lastOrderAttemptTime = TimeCurrent();
                  if(!m_trade.PositionClose(ticket))
                  {
                     allClosed = false;
                     m_consecutiveFailures++;
                     PrintFormat("[%s FAIL] Failed to close position ticket #%I64u! Error: %d", reasonTag, ticket, GetLastError());
                  }
                  else
                  {
                     PrintFormat("[%s CLOSE] Closed position ticket #%I64u", reasonTag, ticket);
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

      // ตรวจสอบ Cooldown ป้องกันการยิงคำสั่งรัวกรณีตลาดปิดหรือเซิร์ฟเวอร์ปฏิเสธ
      if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
      {
         datetime now = TimeCurrent();
         if(now - m_lastOrderAttemptTime < FAILURE_COOLDOWN_SEC)
         {
            return;
         }
      }

      // 1. สแกนพอร์ตสดเพื่อดูจำนวนไม้, ราคาริมสุด, กำไร/ขาดทุนสุทธิ และข้อมูลคำนวณราคาเฉลี่ย
      int buyCount                = 0;
      int sellCount               = 0;
      double lowestBuy            = 0.0;
      double highestSell          = 0.0;
      double buyFloatingUSD       = 0.0;
      double sellFloatingUSD      = 0.0;
      double buyWeightedPriceSum  = 0.0;
      double buyTotalVolume       = 0.0;
      double buyTotalSwapUSD      = 0.0;
      double sellWeightedPriceSum = 0.0;
      double sellTotalVolume      = 0.0;
      double sellTotalSwapUSD     = 0.0;

      ScanAllPositions(buyCount, sellCount, lowestBuy, highestSell,
                       buyFloatingUSD, sellFloatingUSD,
                       buyWeightedPriceSum, buyTotalVolume, buyTotalSwapUSD,
                       sellWeightedPriceSum, sellTotalVolume, sellTotalSwapUSD);

      // 2. ตรวจสอบกลไก A (Basket Max Loss Cut): หากติดลบรวมเกินเพดาน ให้คัตทิ้งทันทีเพื่อปลดล็อกพอร์ต
      if(ShouldCutByMaxLoss(m_maxFloatingLossUSD, buyCount, buyFloatingUSD))
      {
         PrintFormat("[MAX LOSS CUT] BUY Basket floating loss (%.2f USD) reached limit (-%.2f USD)! Closing all BUY positions...",
                     buyFloatingUSD, m_maxFloatingLossUSD);
         ClosePositionsByMode(TRADE_MODE_BUY, "MAX_LOSS");
         return;
      }
      if(ShouldCutByMaxLoss(m_maxFloatingLossUSD, sellCount, sellFloatingUSD))
      {
         PrintFormat("[MAX LOSS CUT] SELL Basket floating loss (%.2f USD) reached limit (-%.2f USD)! Closing all SELL positions...",
                     sellFloatingUSD, m_maxFloatingLossUSD);
         ClosePositionsByMode(TRADE_MODE_SELL, "MAX_LOSS");
         return;
      }

      // 3. ตรวจสอบกลไก C (Auto Break-Even Basket at Max Orders):
      // 3.1 หากผลรวมกำไรแตะเป้าแล้วแต่โบรกเกอร์ยังไม่ตัด TP ให้ EA สั่งรวบปิดทันที
      if(ShouldCloseBreakEvenBasket(m_useBreakEvenAtMax, buyCount, m_maxOrders, buyFloatingUSD, m_breakEvenProfitUSD))
      {
         PrintFormat("[BREAKEVEN BASKET] BUY Basket at MaxOrders (%d) reached target profit (+%.2f USD >= +%.2f USD)! Closing basket...",
                     buyCount, buyFloatingUSD, m_breakEvenProfitUSD);
         ClosePositionsByMode(TRADE_MODE_BUY, "BREAKEVEN");
         return;
      }
      if(ShouldCloseBreakEvenBasket(m_useBreakEvenAtMax, sellCount, m_maxOrders, sellFloatingUSD, m_breakEvenProfitUSD))
      {
         PrintFormat("[BREAKEVEN BASKET] SELL Basket at MaxOrders (%d) reached target profit (+%.2f USD >= +%.2f USD)! Closing basket...",
                     sellCount, sellFloatingUSD, m_breakEvenProfitUSD);
         ClosePositionsByMode(TRADE_MODE_SELL, "BREAKEVEN");
         return;
      }

      // 3.2 แบบที่ 2 (Unified Break-Even TP Sync): หากถือไม้ครบ InpMaxOrders ให้ขยับเส้น TP ของทุกไม้มารวมกันที่จุดคุ้มทุนรวม
      if(m_useBreakEvenAtMax && buyCount >= m_maxOrders)
      {
         SyncUnifiedBreakEvenTP(TRADE_MODE_BUY, buyWeightedPriceSum, buyTotalVolume, buyTotalSwapUSD);
      }
      if(m_useBreakEvenAtMax && sellCount >= m_maxOrders)
      {
         SyncUnifiedBreakEvenTP(TRADE_MODE_SELL, sellWeightedPriceSum, sellTotalVolume, sellTotalSwapUSD);
      }

      // 4. ดึงข้อมูลสัญญาณจากแท่งเทียนที่ปิดแล้ว (Bar[1])
      SSignalSnapshot snap;
      if(!m_signalEngine.GetSignalSnapshot(snap))
      {
         return;
      }

      // 5. ตรวจสอบ Emergency Cut (แบบ B): หากราคาปิดฉีกทะลุ Slow EMA เกินระยะฉุกเฉิน ให้ล้างพอร์ตหนีตายทันที
      ENUM_TRADE_MODE emergencyCutSide = TRADE_MODE_NONE;
      if(ShouldEmergencyCut(buyCount, sellCount, snap.closedBarPrice, snap.slowEma, m_emergencyDistance, emergencyCutSide))
      {
         PrintFormat("[EMERGENCY CUT] Close[1] (%.*f) breached Slow EMA (%.*f) by more than %.*f! Cutting %s positions...",
                     m_digits, snap.closedBarPrice, m_digits, snap.slowEma, m_digits, m_emergencyDistance,
                     (emergencyCutSide == TRADE_MODE_BUY ? "BUY" : "SELL"));

         ClosePositionsByMode(emergencyCutSide, "EMERGENCY");
         return;
      }

      // 6. ตรวจสอบการสลับเทรนด์ปกติ (Normal Trend Reconciliation เมื่อ EMA ตัดสลับฝั่ง และ ADX >= Threshold)
      if(NeedsNormalReconciliation(snap.regime, snap.adx, m_adxThreshold, buyCount, sellCount))
      {
         ENUM_TRADE_MODE oppositeMode = (snap.regime == TRADE_MODE_BUY) ? TRADE_MODE_SELL : TRADE_MODE_BUY;
         PrintFormat("[RECONCILE] Confirmed %s Trend (ADX: %.2f >= %.2f). Closing opposite %s positions...",
                     (snap.regime == TRADE_MODE_BUY ? "BUY" : "SELL"),
                     snap.adx, m_adxThreshold,
                     (oppositeMode == TRADE_MODE_BUY ? "BUY" : "SELL"));

         if(!ClosePositionsByMode(oppositeMode, "RECONCILE"))
         {
            return;
         }

         ScanAllPositions(buyCount, sellCount, lowestBuy, highestSell,
                          buyFloatingUSD, sellFloatingUSD,
                          buyWeightedPriceSum, buyTotalVolume, buyTotalSwapUSD,
                          sellWeightedPriceSum, sellTotalVolume, sellTotalSwapUSD);
      }

      // 7. ตรวจสอบการเปิดไม้แรก (Grid #1) หรือไม้ถัวเพิ่ม (Grid #2..#N)
      int activeCount      = (snap.regime == TRADE_MODE_BUY) ? buyCount : sellCount;
      int oppositeCount    = (snap.regime == TRADE_MODE_BUY) ? sellCount : buyCount;
      double extremumPrice = (snap.regime == TRADE_MODE_BUY) ? lowestBuy : highestSell;

      double ask          = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double bid          = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double currentPrice = (snap.regime == TRADE_MODE_BUY) ? ask : bid;

      double targetTP = 0.0;
      if(ShouldOpenNextOrder(snap.regime, activeCount, oppositeCount, m_maxOrders, m_useBreakEvenAtMax,
                             extremumPrice, currentPrice, snap.closedBarPrice,
                             snap.fastEma, snap.slowEma, m_emergencyDistance,
                             m_maxEntryDistance, m_stepPrice, m_digits, targetTP))
      {
         double anchorPrice = (activeCount == 0) ? currentPrice : extremumPrice;
         if(ExecuteGridOrder(snap.regime, currentPrice, targetTP, activeCount + 1, anchorPrice, snap.adx, snap.fastEma, snap.slowEma))
         {
            // ทันทีที่เปิดไม้สุดท้ายครบเพดาน InpMaxOrders สำเร็จ ให้สั่งรวบเส้น TP ของทุกไม้มารวมกันที่จุด Break-Even ทันที!
            if(m_useBreakEvenAtMax && (activeCount + 1 >= m_maxOrders))
            {
               ScanAllPositions(buyCount, sellCount, lowestBuy, highestSell,
                                buyFloatingUSD, sellFloatingUSD,
                                buyWeightedPriceSum, buyTotalVolume, buyTotalSwapUSD,
                                sellWeightedPriceSum, sellTotalVolume, sellTotalSwapUSD);

               if(snap.regime == TRADE_MODE_BUY && buyCount >= m_maxOrders)
                  SyncUnifiedBreakEvenTP(TRADE_MODE_BUY, buyWeightedPriceSum, buyTotalVolume, buyTotalSwapUSD);
               else if(snap.regime == TRADE_MODE_SELL && sellCount >= m_maxOrders)
                  SyncUnifiedBreakEvenTP(TRADE_MODE_SELL, sellWeightedPriceSum, sellTotalVolume, sellTotalSwapUSD);
            }
         }
      }
   }

private:
   bool ExecuteGridOrder(ENUM_TRADE_MODE mode, double marketPrice, double tp, int orderIndex,
                         double anchorPrice, double currentAdx, double fastEma, double slowEma)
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
         PrintFormat("[SUCCESS] Order #%d (%s) opened at %.*f, TP: %.*f | Comment: \"%s\" (Anchor: %.*f, FastEMA: %.*f, SlowEMA: %.*f, ADX: %.1f)",
                     orderIndex, (mode == TRADE_MODE_BUY ? "BUY" : "SELL"),
                     m_digits, marketPrice, m_digits, tp, comment,
                     m_digits, anchorPrice, m_digits, fastEma, m_digits, slowEma, currentAdx);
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

      return success;
   }
};

//+------------------------------------------------------------------+
//| Global Instances                                                 |
//+------------------------------------------------------------------+
CStatelessGridEngine ExtGridEngine;

//+------------------------------------------------------------------+
//| Unit Testing Framework (ทดสอบตรรกะ V2.21 ครบทั้ง 10 กรณี)        |
//+------------------------------------------------------------------+
void RunUnitTests()
{
   Print("==================================================");
   Print("  STARTING UNIT TESTS: StatelessGridEA_v2_2 (2.21)");
   Print("==================================================");

   int passed           = 0;
   int failed           = 0;
   double stepPrice     = 5.00;  // สมมติ Step = 500 points (5.00 USD)
   double emergencyDist = 10.00; // 2.0 x Step = 10.00 USD
   double maxEntryDist  = 15.00; // 3.0 x Step = 15.00 USD
   double adxThreshold  = 25.0;
   int maxOrders        = 4;
   int digits           = 2;
   double calcTP        = 0.0;

   // Test 1: Combo A - Basket Max Loss Cut ($200)
   bool noLossCutAt150  = !CStatelessGridEngine::ShouldCutByMaxLoss(200.0, 4, -150.0);
   bool cutAt200        = CStatelessGridEngine::ShouldCutByMaxLoss(200.0, 4, -200.0);
   bool disabledMaxLoss = !CStatelessGridEngine::ShouldCutByMaxLoss(0.0, 4, -500.0);
   if(noLossCutAt150 && cutAt200 && disabledMaxLoss)
   {
      Print("[PASS] Test 1: Combo A - Basket Max Loss Cut (Triggers accurately at -$200, respects 0=Off)");
      passed++;
   }
   else { Print("[FAIL] Test 1: Combo A - Basket Max Loss Cut Failed"); failed++; }

   // Test 2: Combo C - Auto Break-Even Basket Close Tied to InpMaxOrders
   bool noBeUnderMax   = !CStatelessGridEngine::ShouldCloseBreakEvenBasket(true, 3, maxOrders, 10.0, 2.0);
   bool noBeNegative   = !CStatelessGridEngine::ShouldCloseBreakEvenBasket(true, 4, maxOrders, -5.0, 2.0);
   bool triggerBeAtMax = CStatelessGridEngine::ShouldCloseBreakEvenBasket(true, 4, maxOrders, 2.50, 2.0);
   bool disabledBe     = !CStatelessGridEngine::ShouldCloseBreakEvenBasket(false, 4, maxOrders, 10.0, 2.0);
   if(noBeUnderMax && noBeNegative && triggerBeAtMax && disabledBe)
   {
      Print("[PASS] Test 2: Combo C - Auto Break-Even Basket at MaxOrders (Escapes 4-order trap on rebound)");
      passed++;
   }
   else { Print("[FAIL] Test 2: Combo C - Auto Break-Even Basket Failed"); failed++; }

   // Test 3 (New in v2.21): Unified Break-Even TP Price Calculation & 4th Order Zero-TP Prevention
   // สมมติถือ BUY 4 ไม้ (0.01 Lot ต่อไม้ = รวม 0.04 Lot) ที่ราคา 3000, 2995, 2990, 2985 -> ราคาเฉลี่ย = 2992.50
   // weightedPriceSum = (3000+2995+2990+2985)*0.01 = 119.70, totalVolume = 0.04
   // บน XAUUSD: tickSize = 0.01, tickValue = 1.00 (1.00 USD move per 1.0 lot = $100 -> สำหรับ 0.04 lot = $4.00 ต่อ $1.00 move)
   // เป้ากำไร +$2.00 USD (Swap = 0) -> ต้องบวกเพิ่ม 2.00 / 4.00 = +0.50 USD -> Unified TP = 2992.50 + 0.50 = 2993.00!
   double unifiedBuyTP = CStatelessGridEngine::CalculateUnifiedBreakEvenTP(TRADE_MODE_BUY, 119.70, 0.04, 2.0, 0.0, 1.0, 0.01, digits);
   // และตรวจสอบว่าตอนเปิดไม้ที่ #4 (activeModePosCount = 3 -> กำลังจะครบ 4 ไม้) ระบบจะตั้ง calculatedTP = 0.0 เพื่อรอขยับมารวมที่ 2993.00
   bool fourthOrderOk  = CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 3, 0, maxOrders, true, 2990.00,
                                                                   2985.00, 2988.00, 2995.00, 2980.00,
                                                                   emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(MathAbs(unifiedBuyTP - 2993.00) < 0.001 && fourthOrderOk && MathAbs(calcTP - 0.0) < 0.001)
   {
      Print("[PASS] Test 3: Unified Break-Even TP Calculation (2993.00) & 4th Order Individual TP Suppression");
      passed++;
   }
   else { Print("[FAIL] Test 3: Unified Break-Even TP Calculation Failed"); failed++; }

   // Test 4: Combo B - Overextended Entry Filter Blocks Chasing Parabolic Tops/Bottoms
   bool blockParabolicBuy = !CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, 0, maxOrders, true, DBL_MAX,
                                                                       2685.00, 2680.00, 2660.00, 2650.00,
                                                                       emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   bool allowPullbackBuy  = CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, 0, maxOrders, true, DBL_MAX,
                                                                      2668.00, 2665.00, 2660.00, 2650.00,
                                                                      emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(blockParabolicBuy && allowPullbackBuy && MathAbs(calcTP - 2673.00) < 0.001)
   {
      Print("[PASS] Test 4: Combo B - Overextended Entry Filter (Blocks chasing parabolic top, enters on pullback)");
      passed++;
   }
   else { Print("[FAIL] Test 4: Combo B - Overextended Entry Filter Failed"); failed++; }

   // Test 5: Better-Price Re-entry After Max Loss Cut (Value Zone between Slow EMA and Fast EMA)
   bool valueZoneReentry = CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, 0, maxOrders, true, DBL_MAX,
                                                                     2654.00, 2655.00, 2660.00, 2650.00,
                                                                     emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(valueZoneReentry && MathAbs(calcTP - 2659.00) < 0.001)
   {
      Print("[PASS] Test 5: Better-Price Re-entry in Value Zone (Re-enters cleanly near Slow EMA support)");
      passed++;
   }
   else { Print("[FAIL] Test 5: Better-Price Re-entry Failed"); failed++; }

   // Test 6: ADX Sideway Filter Prevents Whipsaw Reconciliation
   bool sidewayNoCut = !CStatelessGridEngine::NeedsNormalReconciliation(TRADE_MODE_SELL, 18.0, adxThreshold, 2, 0);
   bool trendCut     = CStatelessGridEngine::NeedsNormalReconciliation(TRADE_MODE_SELL, 28.0, adxThreshold, 2, 0);
   if(sidewayNoCut && trendCut)
   {
      Print("[PASS] Test 6: ADX Sideway Filter (Blocks Whipsaw Cut when ADX < 25, Allows Cut when ADX >= 25)");
      passed++;
   }
   else { Print("[FAIL] Test 6: ADX Sideway Filter Failed"); failed++; }

   // Test 7: Emergency Cut (Type B) when Close[1] Breaches Slow EMA Beyond Emergency Distance
   ENUM_TRADE_MODE cutSide = TRADE_MODE_NONE;
   bool noCutAt2642        = !CStatelessGridEngine::ShouldEmergencyCut(2, 0, 2642.00, 2650.00, emergencyDist, cutSide);
   bool cutBuyAt2639       = CStatelessGridEngine::ShouldEmergencyCut(2, 0, 2639.50, 2650.00, emergencyDist, cutSide) && (cutSide == TRADE_MODE_BUY);
   if(noCutAt2642 && cutBuyAt2639)
   {
      Print("[PASS] Test 7: Emergency Cut Type B (Triggers when Close[1] breaches Slow EMA by 2x Step)");
      passed++;
   }
   else { Print("[FAIL] Test 7: Emergency Cut Type B Failed"); failed++; }

   // Test 8: Anti-PingPong Intra-bar Protection
   bool blockPingPong = !CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, 0, maxOrders, true, DBL_MAX,
                                                                   2652.00, 2635.00, 2660.00, 2650.00,
                                                                   emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(blockPingPong)
   {
      Print("[PASS] Test 8: Anti-PingPong Protection (Blocks intra-bar re-entry when Close[1] < Slow EMA)");
      passed++;
   }
   else { Print("[FAIL] Test 8: Anti-PingPong Protection Failed"); failed++; }

   // Test 9: Slow EMA Guard Blocks Knife-Catching on Grid #2..#N
   bool blockBelowSlowEma = !CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 1, 0, maxOrders, true, 2654.00,
                                                                       2648.00, 2652.00, 2660.00, 2650.00,
                                                                       emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(blockBelowSlowEma)
   {
      Print("[PASS] Test 9: Slow EMA Guard (Blocks adding Grid #2..#N below Slow EMA)");
      passed++;
   }
   else { Print("[FAIL] Test 9: Slow EMA Guard Failed"); failed++; }

   // Test 10: Max Orders Cap & Anti-Hedging Protection
   bool blockMaxOrders = !CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 4, 0, maxOrders, true, 2660.00,
                                                                    2654.00, 2655.00, 2660.00, 2650.00,
                                                                    emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   bool blockOpposite  = !CStatelessGridEngine::ShouldOpenNextOrder(TRADE_MODE_BUY, 0, 2, maxOrders, true, DBL_MAX,
                                                                    2655.00, 2655.00, 2660.00, 2650.00,
                                                                    emergencyDist, maxEntryDist, stepPrice, digits, calcTP);
   if(blockMaxOrders && blockOpposite)
   {
      Print("[PASS] Test 10: Max Orders Cap & Anti-Hedging Protection");
      passed++;
   }
   else { Print("[FAIL] Test 10: Max Orders Cap & Anti-Hedging Failed"); failed++; }

   Print("==================================================");
   PrintFormat(" UNIT TESTS COMPLETED: Total: %d | Passed: %d | Failed: %d", (passed + failed), passed, failed);
   Print("==================================================");
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   PrintFormat("[INIT] Initializing StatelessGridEA_v2_2 (v2.21) on %s...", _Symbol);

   if(InpRunUnitTests)
   {
      RunUnitTests();
   }

   // สร้าง Signal Engine ที่รวมทั้ง Dual EMA และ ADX
   ISignalEngine *signalEngine = new CEmaAdxSignalEngine(_Symbol, InpEmaTimeframe, InpFastPeriod, InpSlowPeriod, InpAdxPeriod);

   if(!ExtGridEngine.Init(InpMagicNumber, _Symbol, InpLotSize, InpGridStepPoints, InpMaxOrders,
                          InpAdxThreshold, InpEmergencyStepMult,
                          InpMaxFloatingLossUSD, InpUseBreakEvenAtMax, InpBreakEvenProfitUSD,
                          InpMaxEntryDistMult, signalEngine))
   {
      Print("[INIT FAILED] Grid Engine v2.21 setup failed validation checks");
      return INIT_FAILED;
   }

   PrintFormat("[INIT SUCCESS] v2.21 | Step: %d pts | MaxOrders: %d | TF: %s | EMA: %d/%d | MaxLoss: -$%.1f | UnifiedBE@Max: %s (+$%.1f) | MaxEntryDist: %.1fx",
               InpGridStepPoints,
               InpMaxOrders,
               EnumToString(InpEmaTimeframe),
               InpFastPeriod,
               InpSlowPeriod,
               InpMaxFloatingLossUSD,
               (InpUseBreakEvenAtMax ? "ON" : "OFF"),
               InpBreakEvenProfitUSD,
               InpMaxEntryDistMult);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   PrintFormat("[DEINIT] StatelessGridEA_v2_2 (v2.21) stopped (Reason: %d)", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   ExtGridEngine.OnTickProcess();
}
//+------------------------------------------------------------------+
