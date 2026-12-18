//+------------------------------------------------------------------+
//|                                             StatelessGridEA_v3.mq5|
//|                                  Developer Team - Grid Trading EA|
//|     Architecture: Zone-Based Risk-Capped Pure Stateless Grid EA  |
//|   Version: 3.01 (QA Fixes + Anchor/Step Comment + Chart HLines)  |
//|                                      Platform: MetaTrader 5 MQL5 |
//+------------------------------------------------------------------+
#property copyright "Developer Team"
#property link      "https://www.mql5.com"
#property version   "3.01"
#property strict

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

//+------------------------------------------------------------------+
//| Enum: Trading Direction Mode                                     |
//+------------------------------------------------------------------+
enum ENUM_TRADE_MODE
{
   TRADE_MODE_BUY  = 0,  // BUY Mode (Long Grid, SL at Lower Bound)
   TRADE_MODE_SELL = 1   // SELL Mode (Short Grid, SL at Upper Bound)
};

//+------------------------------------------------------------------+
//| Enum: Risk Budget Calculation Mode                               |
//+------------------------------------------------------------------+
enum ENUM_RISK_MODE
{
   RISK_FIXED_USD       = 0, // Fixed Risk Budget in USD
   RISK_PERCENT_BALANCE = 1  // Risk Budget as % of Account Balance
};

//+------------------------------------------------------------------+
//| Input Parameters (All English UI & Logs to prevent garbled text) |
//+------------------------------------------------------------------+
input group "=== Trading Mode & Boundaries ==="
input ENUM_TRADE_MODE   InpTradeMode            = TRADE_MODE_BUY;  // Trade Direction (BUY / SELL)
input double            InpLowerBound           = 3000.00;         // Lower Bound Price (SL for BUY / Target for SELL)
input double            InpUpperBound           = 4000.00;         // Upper Bound Price (Target for BUY / SL for SELL)
input int               InpGridStepPoints       = 1000;            // Grid Step (Points, e.g. 1000 pts = $10 on Gold)
input bool              InpDrawBoundaryLines    = true;            // Draw Upper & Lower Bound Lines on Chart

input group "=== Risk & Lot Sizing Management ==="
input ENUM_RISK_MODE    InpRiskMode             = RISK_FIXED_USD;  // Risk Budget Mode (Fixed USD / % Balance)
input double            InpRiskValue            = 1000.0;          // Max Risk Budget Value (USD or %)
input bool              InpUseDynamicLot        = false;           // Enable Dynamic Lot Sizing by Remaining Steps
input double            InpMinLotSize           = 0.01;            // Base / Minimum Lot Size per Order
input double            InpMaxLotPerOrder       = 0.50;            // Max Lot Size Cap per Single Order

input group "=== System & Execution Settings ==="
input ulong             InpMagicNumber          = 300001;          // Magic Number for Plan Identification
input int               InpSlippagePoints       = 20;              // Max Allowed Slippage (Points)
input string            InpTradeCommentPrefix   = "G3";            // Order Comment Prefix (Max 4 chars)
input bool              InpRunUnitTests         = true;            // Run Unit Tests on Startup

//+------------------------------------------------------------------+
//| Class: CZoneStatelessGridEngine (Core Logic Version 3.01)        |
//+------------------------------------------------------------------+
class CZoneStatelessGridEngine
{
private:
   ulong             m_magic;
   string            m_symbol;
   ENUM_TRADE_MODE   m_tradeMode;
   double            m_lowerBound;
   double            m_upperBound;
   int               m_stepPoints;
   double            m_stepPrice;
   bool              m_drawLines;

   ENUM_RISK_MODE    m_riskMode;
   double            m_riskValue;
   bool              m_useDynamicLot;
   double            m_minLotSize;
   double            m_maxLotPerOrder;
   int               m_slippagePoints;
   string            m_commentPrefix;

   int               m_digits;
   double            m_point;
   double            m_brokerMinLot;
   double            m_brokerMaxLot;
   double            m_brokerLotStep;
   double            m_minStopDistPrice;

   string            m_upperLineName;
   string            m_lowerLineName;

   bool              m_isPlanTerminating;
   datetime          m_lastOrderAttemptTime;
   int               m_consecutiveFailures;
   const int         MAX_CONSECUTIVE_FAILURES;
   const int         FAILURE_COOLDOWN_SEC;

   CTrade            m_trade;
   CPositionInfo     m_position;

public:
   CZoneStatelessGridEngine()
      : m_magic(300001),
        m_symbol(""),
        m_tradeMode(TRADE_MODE_BUY),
        m_lowerBound(0.0),
        m_upperBound(0.0),
        m_stepPoints(0),
        m_stepPrice(0.0),
        m_drawLines(true),
        m_riskMode(RISK_FIXED_USD),
        m_riskValue(0.0),
        m_useDynamicLot(false),
        m_minLotSize(0.01),
        m_maxLotPerOrder(0.50),
        m_slippagePoints(20),
        m_commentPrefix("G3"),
        m_digits(2),
        m_point(0.01),
        m_brokerMinLot(0.01),
        m_brokerMaxLot(100.0),
        m_brokerLotStep(0.01),
        m_minStopDistPrice(0.0),
        m_upperLineName(""),
        m_lowerLineName(""),
        m_isPlanTerminating(false),
        m_lastOrderAttemptTime(0),
        m_consecutiveFailures(0),
        MAX_CONSECUTIVE_FAILURES(3),
        FAILURE_COOLDOWN_SEC(3)
   {
   }

   ~CZoneStatelessGridEngine()
   {
      RemoveBoundaryLines();
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Sanitize Comment Prefix (Max 4 chars for 31-limit)|
   //+------------------------------------------------------------------+
   static string SanitizeCommentPrefix(string rawPrefix)
   {
      string clean = rawPrefix;
      StringTrimLeft(clean);
      StringTrimRight(clean);
      if(StringLen(clean) == 0)
         return "G3";
      if(StringLen(clean) > 4)
         clean = StringSubstr(clean, 0, 4);
      return clean;
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Build Order Comment (Matches v2.2 A: / S: format) |
   //+------------------------------------------------------------------+
   static string BuildOrderComment(string prefix, int orderNumber, double anchorPrice, double stepEntryPrice)
   {
      string safePrefix = SanitizeCommentPrefix(prefix);
      if(orderNumber <= 1)
         return StringFormat("%s_#1 (Init:%.2f)", safePrefix, stepEntryPrice);

      return StringFormat("%s_#%d (A:%.2f,S:%.2f)", safePrefix, orderNumber, anchorPrice, stepEntryPrice);
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Pre-Flight Market Price Validation Inside Bounds  |
   //+------------------------------------------------------------------+
   static bool IsInitialMarketPriceValid(double bidPrice, double askPrice, double lowerBound, double upperBound)
   {
      if(bidPrice <= 0.0 || askPrice <= 0.0)
         return false;

      if(bidPrice <= (lowerBound + 0.0000001) || askPrice >= (upperBound - 0.0000001))
         return false;

      return true;
   }

   //+------------------------------------------------------------------+
   //| Initialize Engine & Validate All Input Parameters                |
   //+------------------------------------------------------------------+
   bool Init(ulong magic, string symbol, ENUM_TRADE_MODE tradeMode,
             double lowerBound, double upperBound, int stepPoints, bool drawLines,
             ENUM_RISK_MODE riskMode, double riskValue,
             bool useDynamicLot, double minLotSize, double maxLotPerOrder,
             int slippagePoints, string commentPrefix)
   {
      m_magic          = magic;
      m_symbol         = symbol;
      m_tradeMode      = tradeMode;
      m_digits         = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_point          = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
      m_lowerBound     = NormalizeDouble(lowerBound, m_digits);
      m_upperBound     = NormalizeDouble(upperBound, m_digits);
      m_stepPoints     = stepPoints;
      m_stepPrice      = NormalizeDouble(m_stepPoints * m_point, m_digits);
      m_drawLines      = drawLines;

      m_riskMode       = riskMode;
      m_riskValue      = riskValue;
      m_useDynamicLot  = useDynamicLot;
      m_minLotSize     = minLotSize;
      m_maxLotPerOrder = maxLotPerOrder;
      m_slippagePoints = (slippagePoints >= 0) ? slippagePoints : 20;
      m_commentPrefix  = SanitizeCommentPrefix(commentPrefix);

      m_upperLineName  = StringFormat("%s_UpperBound_%I64u", m_commentPrefix, m_magic);
      m_lowerLineName  = StringFormat("%s_LowerBound_%I64u", m_commentPrefix, m_magic);

      m_brokerMinLot   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
      m_brokerMaxLot   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
      m_brokerLotStep  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
      if(m_brokerMinLot <= 0.0)  m_brokerMinLot  = 0.01;
      if(m_brokerMaxLot <= 0.0)  m_brokerMaxLot  = 100.0;
      if(m_brokerLotStep <= 0.0) m_brokerLotStep = 0.01;

      if(m_lowerBound <= 0.0 || m_upperBound <= 0.0 || m_lowerBound >= m_upperBound)
      {
         PrintFormat("[ERROR] Invalid Boundaries! InpLowerBound (%.*f) must be > 0 and < InpUpperBound (%.*f)",
                     m_digits, m_lowerBound, m_digits, m_upperBound);
         return false;
      }

      if(m_stepPoints <= 0 || m_stepPrice <= 0.0)
      {
         Print("[ERROR] InpGridStepPoints must be greater than 0");
         return false;
      }

      if((m_upperBound - m_lowerBound) < (m_stepPrice * 2.0 - 0.0000001))
      {
         PrintFormat("[ERROR] Range (%.*f) is too narrow for Grid Step (%.*f). Must be at least 2 steps wide.",
                     m_digits, (m_upperBound - m_lowerBound), m_digits, m_stepPrice);
         return false;
      }

      long stopLevel        = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
      long freezeLevel      = SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
      long minAllowedPoints = MathMax(stopLevel, freezeLevel);
      m_minStopDistPrice    = NormalizeDouble(minAllowedPoints * m_point, m_digits);

      if(m_stepPoints < minAllowedPoints)
      {
         PrintFormat("[ERROR] InpGridStepPoints (%d pts) is lower than broker min Stop/Freeze level (%d pts)",
                     m_stepPoints, minAllowedPoints);
         return false;
      }

      // QA Finding #1 Fix: Pre-Flight Current Market Price Check
      double currentBid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double currentAsk = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      if(currentBid > 0.0 && currentAsk > 0.0)
      {
         if(!IsInitialMarketPriceValid(currentBid, currentAsk, m_lowerBound, m_upperBound))
         {
            PrintFormat("[ERROR] Current Market Price (Bid: %.*f, Ask: %.*f) is outside or touching grid boundaries (%.*f - %.*f)!",
                        m_digits, currentBid, m_digits, currentAsk, m_digits, m_lowerBound, m_digits, m_upperBound);
            return false;
         }
      }

      if(m_riskValue <= 0.0)
      {
         Print("[ERROR] InpRiskValue must be greater than 0");
         return false;
      }

      if(m_minLotSize < m_brokerMinLot - 0.0000001)
      {
         PrintFormat("[ERROR] InpMinLotSize (%.2f) cannot be less than broker minimum lot (%.2f)",
                     m_minLotSize, m_brokerMinLot);
         return false;
      }

      if(m_maxLotPerOrder < m_minLotSize - 0.0000001)
      {
         PrintFormat("[ERROR] InpMaxLotPerOrder (%.2f) must be >= InpMinLotSize (%.2f)",
                     m_maxLotPerOrder, m_minLotSize);
         return false;
      }

      m_trade.SetExpertMagicNumber(m_magic);
      m_trade.SetDeviationInPoints(m_slippagePoints);
      m_trade.SetTypeFillingBySymbol(m_symbol);

      m_isPlanTerminating    = false;
      m_consecutiveFailures  = 0;
      m_lastOrderAttemptTime = 0;

      if(m_drawLines)
      {
         DrawBoundaryLines();
      }

      return true;
   }

   //+------------------------------------------------------------------+
   //| Draw Horizontal Lines for Upper & Lower Bounds on Chart          |
   //+------------------------------------------------------------------+
   void DrawBoundaryLines()
   {
      color upperColor = (m_tradeMode == TRADE_MODE_BUY) ? clrLimeGreen : clrCrimson;
      color lowerColor = (m_tradeMode == TRADE_MODE_BUY) ? clrCrimson   : clrLimeGreen;

      string upperTooltip = StringFormat("Upper Bound: %.*f (%s)",
                                         m_digits, m_upperBound,
                                         (m_tradeMode == TRADE_MODE_BUY ? "BUY Target" : "SELL Hard SL"));
      string lowerTooltip = StringFormat("Lower Bound: %.*f (%s)",
                                         m_digits, m_lowerBound,
                                         (m_tradeMode == TRADE_MODE_BUY ? "BUY Hard SL" : "SELL Target"));

      CreateOrUpdateHLine(m_upperLineName, m_upperBound, upperColor, STYLE_SOLID, 2, upperTooltip);
      CreateOrUpdateHLine(m_lowerLineName, m_lowerBound, lowerColor, STYLE_SOLID, 2, lowerTooltip);
      ChartRedraw(0);
   }

   //+------------------------------------------------------------------+
   //| Remove Boundary Horizontal Lines from Chart                      |
   //+------------------------------------------------------------------+
   void RemoveBoundaryLines()
   {
      if(StringLen(m_upperLineName) > 0 && ObjectFind(0, m_upperLineName) >= 0)
         ObjectDelete(0, m_upperLineName);

      if(StringLen(m_lowerLineName) > 0 && ObjectFind(0, m_lowerLineName) >= 0)
         ObjectDelete(0, m_lowerLineName);

      ChartRedraw(0);
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Calculate Effective Total Risk Budget in USD      |
   //+------------------------------------------------------------------+
   static double CalculateEffectiveRiskBudgetUSD(ENUM_RISK_MODE riskMode, double riskValue, double accountBalance)
   {
      if(riskValue <= 0.0)
         return 0.0;

      if(riskMode == RISK_PERCENT_BALANCE)
      {
         if(accountBalance <= 0.0)
            return 0.0;
         return (accountBalance * (riskValue / 100.0));
      }

      return riskValue;
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Calculate Single Order Risk at SL in USD          |
   //+------------------------------------------------------------------+
   static double CalculateOrderRiskUSD(ENUM_TRADE_MODE mode, double openPrice, double slPrice,
                                       double lotSize, double tickValue, double tickSize, double currentSwapUSD = 0.0)
   {
      if(lotSize <= 0.0 || tickValue <= 0.0 || tickSize <= 0.0)
         return 0.0;

      double slDistance = 0.0;
      if(mode == TRADE_MODE_BUY)
         slDistance = openPrice - slPrice;
      else
         slDistance = slPrice - openPrice;

      if(slDistance <= 0.0)
         return 0.0;

      double valuePerPriceUnit = tickValue / tickSize;
      double priceRiskUSD      = lotSize * slDistance * valuePerPriceUnit;
      double swapBurdenUSD     = (currentSwapUSD < 0.0) ? (-currentSwapUSD) : 0.0;

      return (priceRiskUSD + swapBurdenUSD);
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Normalize Lot Size within Safety & Broker Bounds  |
   //+------------------------------------------------------------------+
   static double NormalizeLotSize(double rawLot, double minLot, double maxLot,
                                  double brokerMinLot, double brokerMaxLot, double brokerLotStep)
   {
      if(brokerLotStep <= 0.0)
         brokerLotStep = 0.01;

      double effectiveMin = MathMax(minLot, brokerMinLot);
      double effectiveMax = MathMin(maxLot, brokerMaxLot);

      if(rawLot < effectiveMin)
         rawLot = effectiveMin;
      if(rawLot > effectiveMax)
         rawLot = effectiveMax;

      double steps      = MathFloor((rawLot + 0.0000001) / brokerLotStep);
      double normalized = steps * brokerLotStep;

      if(normalized < effectiveMin - 0.0000001)
         normalized = effectiveMin;
      if(normalized > effectiveMax + 0.0000001)
         normalized = effectiveMax;

      return NormalizeDouble(normalized, 2);
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Calculate Next Order Lot & Validate Risk Cap      |
   //+------------------------------------------------------------------+
   static bool CalculateNextOrderLotAndCheckRisk(ENUM_TRADE_MODE mode, bool useDynamicLot,
                                                 double currentPrice, double slPrice, double stepPrice,
                                                 double maxRiskBudgetUSD, double currentPortfolioRiskUSD,
                                                 double minLot, double maxLot,
                                                 double brokerMinLot, double brokerMaxLot, double brokerLotStep,
                                                 double tickValue, double tickSize,
                                                 double &lotOut, double &newOrderRiskOut)
   {
      lotOut          = 0.0;
      newOrderRiskOut = 0.0;

      if(stepPrice <= 0.0 || tickValue <= 0.0 || tickSize <= 0.0)
         return false;

      double remainingRiskUSD = maxRiskBudgetUSD - currentPortfolioRiskUSD;
      if(remainingRiskUSD <= 0.00001)
         return false;

      double slDistance = (mode == TRADE_MODE_BUY) ? (currentPrice - slPrice) : (slPrice - currentPrice);
      if(slDistance <= 0.00001)
         return false;

      double candidateLot = minLot;

      if(useDynamicLot)
      {
         int remainingSteps = (int)MathFloor((slDistance + 0.00001) / stepPrice);
         if(remainingSteps < 1)
            remainingSteps = 1;

         double budgetPerStepUSD = remainingRiskUSD / (double)remainingSteps;
         double riskPerOneLotUSD = slDistance * (tickValue / tickSize);
         if(riskPerOneLotUSD <= 0.0)
            return false;

         double rawDynamicLot = budgetPerStepUSD / riskPerOneLotUSD;
         candidateLot = NormalizeLotSize(rawDynamicLot, minLot, maxLot, brokerMinLot, brokerMaxLot, brokerLotStep);
      }
      else
      {
         candidateLot = NormalizeLotSize(minLot, minLot, maxLot, brokerMinLot, brokerMaxLot, brokerLotStep);
      }

      double candidateRiskUSD = CalculateOrderRiskUSD(mode, currentPrice, slPrice, candidateLot, tickValue, tickSize, 0.0);

      // If dynamic lot after normalization slightly exceeds remaining budget, step down towards minLot
      if(useDynamicLot && (currentPortfolioRiskUSD + candidateRiskUSD > maxRiskBudgetUSD + 0.00001))
      {
         double riskPerOneLotUSD = slDistance * (tickValue / tickSize);
         double maxAffordableLot = remainingRiskUSD / riskPerOneLotUSD;
         double effectiveMin     = MathMax(minLot, brokerMinLot);

         if(maxAffordableLot >= effectiveMin - 0.0000001)
         {
            double steps = MathFloor((maxAffordableLot + 0.0000001) / brokerLotStep);
            candidateLot = NormalizeDouble(steps * brokerLotStep, 2);
            if(candidateLot > maxLot) candidateLot = maxLot;
            candidateRiskUSD = CalculateOrderRiskUSD(mode, currentPrice, slPrice, candidateLot, tickValue, tickSize, 0.0);
         }
      }

      // Final Strict Risk Budget Guard: Total Risk at SL must NEVER exceed Max Risk Budget
      if((currentPortfolioRiskUSD + candidateRiskUSD) > (maxRiskBudgetUSD + 0.00001))
         return false;

      lotOut          = candidateLot;
      newOrderRiskOut = candidateRiskUSD;
      return true;
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Check if Market Price Reached Plan Boundaries     |
   //+------------------------------------------------------------------+
   static bool IsBoundaryReached(ENUM_TRADE_MODE mode, double bidPrice, double askPrice,
                                 double lowerBound, double upperBound, string &reasonOut)
   {
      reasonOut = "";
      if(bidPrice <= 0.0 || askPrice <= 0.0)
         return false;

      if(mode == TRADE_MODE_BUY)
      {
         if(bidPrice <= (lowerBound + 0.0000001))
         {
            reasonOut = "LOWER_BOUND_SL_HIT";
            return true;
         }
         if(bidPrice >= (upperBound - 0.0000001))
         {
            reasonOut = "UPPER_BOUND_TARGET_HIT";
            return true;
         }
      }
      else // TRADE_MODE_SELL
      {
         if(askPrice >= (upperBound - 0.0000001))
         {
            reasonOut = "UPPER_BOUND_SL_HIT";
            return true;
         }
         if(askPrice <= (lowerBound + 0.0000001))
         {
            reasonOut = "LOWER_BOUND_TARGET_HIT";
            return true;
         }
      }

      return false;
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Check if a Grid Slot is Already Occupied          |
   //+------------------------------------------------------------------+
   static bool IsSlotOccupied(double candidateOpenPrice, double candidateTPPrice,
                              double stepPrice, const double &existingOpenPrices[],
                              const double &existingTPPrices[], int posCount)
   {
      double tolerance = stepPrice * 0.45;

      for(int i = 0; i < posCount; i++)
      {
         if(MathAbs(existingOpenPrices[i] - candidateOpenPrice) <= tolerance)
            return true;

         if(existingTPPrices[i] > 0.0 && MathAbs(existingTPPrices[i] - candidateTPPrice) <= tolerance)
            return true;
      }

      return false;
   }

   //+------------------------------------------------------------------+
   //| Pure Function: Evaluate Whether to Open Next Grid Order          |
   //| Includes QA Finding #2 Fix: Broker StopLevel Distance Guard      |
   //+------------------------------------------------------------------+
   static bool ShouldOpenGridOrder(ENUM_TRADE_MODE mode, int posCount,
                                   double currentEntryPrice, double lowerBound, double upperBound,
                                   double stepPrice, double minStopDistPrice, int digits,
                                   double lowestBuy, double highestSell,
                                   const double &existingOpenPrices[], const double &existingTPPrices[],
                                   double &tpOut, double &slOut, double &anchorOut)
   {
      tpOut     = 0.0;
      slOut     = 0.0;
      anchorOut = 0.0;

      if(stepPrice <= 0.0)
         return false;

      double effectiveMinSlDist = MathMax(minStopDistPrice, 0.00001);

      // Ensure price is strictly inside valid operating zone with safe distance from SL & Target
      if(mode == TRADE_MODE_BUY)
      {
         if((currentEntryPrice - lowerBound) <= (effectiveMinSlDist + 0.0000001))
            return false;
         if((currentEntryPrice + stepPrice) > (upperBound + 0.00001))
            return false;

         slOut = NormalizeDouble(lowerBound, digits);
         tpOut = NormalizeDouble(currentEntryPrice + stepPrice, digits);
      }
      else // TRADE_MODE_SELL
      {
         if((upperBound - currentEntryPrice) <= (effectiveMinSlDist + 0.0000001))
            return false;
         if((currentEntryPrice - stepPrice) < (lowerBound - 0.00001))
            return false;

         slOut = NormalizeDouble(upperBound, digits);
         tpOut = NormalizeDouble(currentEntryPrice - stepPrice, digits);
      }

      // Case 1: Empty Portfolio (Initial Start or Stepping Up after all TPs hit)
      if(posCount == 0)
      {
         anchorOut = currentEntryPrice;
         return true;
      }

      // Case 2: Active Portfolio - Check 1 TP Slot = 1 Order rule first
      if(IsSlotOccupied(currentEntryPrice, tpOut, stepPrice, existingOpenPrices, existingTPPrices, posCount))
         return false;

      // Verify grid step alignment from extremum anchor
      if(mode == TRADE_MODE_BUY)
      {
         anchorOut = lowestBuy;
         if(currentEntryPrice <= (lowestBuy - stepPrice + 0.00001))
            return true;

         double distFromLowest = currentEntryPrice - lowestBuy;
         if(distFromLowest >= (stepPrice - 0.00001))
         {
            double nearestStepMultiple = MathRound(distFromLowest / stepPrice) * stepPrice;
            if(MathAbs(distFromLowest - nearestStepMultiple) <= (stepPrice * 0.15))
               return true;
         }
      }
      else // TRADE_MODE_SELL
      {
         anchorOut = highestSell;
         if(currentEntryPrice >= (highestSell + stepPrice - 0.00001))
            return true;

         double distFromHighest = highestSell - currentEntryPrice;
         if(distFromHighest >= (stepPrice - 0.00001))
         {
            double nearestStepMultiple = MathRound(distFromHighest / stepPrice) * stepPrice;
            if(MathAbs(distFromHighest - nearestStepMultiple) <= (stepPrice * 0.15))
               return true;
         }
      }

      return false;
   }

   //+------------------------------------------------------------------+
   //| Stateless Live Portfolio Scanner                                 |
   //+------------------------------------------------------------------+
   void ScanPortfolio(int &posCount, double &lowestBuy, double &highestSell,
                      double &totalPortfolioRiskUSD, double &floatingPnLUSD,
                      double &openPrices[], double &tpPrices[])
   {
      posCount              = 0;
      lowestBuy             = DBL_MAX;
      highestSell           = -DBL_MAX;
      totalPortfolioRiskUSD = 0.0;
      floatingPnLUSD        = 0.0;

      ArrayResize(openPrices, 0);
      ArrayResize(tpPrices, 0);

      double tickValue = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
      double slBound   = (m_tradeMode == TRADE_MODE_BUY) ? m_lowerBound : m_upperBound;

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
               bool isTargetDir = (m_tradeMode == TRADE_MODE_BUY && type == POSITION_TYPE_BUY) ||
                                  (m_tradeMode == TRADE_MODE_SELL && type == POSITION_TYPE_SELL);

               if(isTargetDir)
               {
                  double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
                  double tpPrice   = PositionGetDouble(POSITION_TP);
                  double slPrice   = PositionGetDouble(POSITION_SL);
                  double volume    = PositionGetDouble(POSITION_VOLUME);
                  double profit    = PositionGetDouble(POSITION_PROFIT);
                  double swap      = PositionGetDouble(POSITION_SWAP);

                  double effectiveSL = (slPrice > 0.0) ? slPrice : slBound;
                  double orderRisk   = CalculateOrderRiskUSD(m_tradeMode, openPrice, effectiveSL, volume, tickValue, tickSize, swap);

                  posCount++;
                  totalPortfolioRiskUSD += orderRisk;
                  floatingPnLUSD        += (profit + swap);

                  if(m_tradeMode == TRADE_MODE_BUY && openPrice < lowestBuy)
                     lowestBuy = openPrice;
                  if(m_tradeMode == TRADE_MODE_SELL && openPrice > highestSell)
                     highestSell = openPrice;

                  ArrayResize(openPrices, posCount);
                  ArrayResize(tpPrices, posCount);
                  openPrices[posCount - 1] = openPrice;
                  tpPrices[posCount - 1]   = tpPrice;
               }
            }
         }
      }
   }

   //+------------------------------------------------------------------+
   //| Close All Positions for Current MagicNumber & Symbol             |
   //+------------------------------------------------------------------+
   bool CloseAllPlanPositions(string reasonTag)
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
               m_lastOrderAttemptTime = TimeCurrent();
               if(!m_trade.PositionClose(ticket))
               {
                  allClosed = false;
                  m_consecutiveFailures++;
                  PrintFormat("[%s CLOSE FAIL] Could not close ticket #%I64u! Error: %d", reasonTag, ticket, GetLastError());
               }
               else
               {
                  PrintFormat("[%s CLOSED] Closed position ticket #%I64u", reasonTag, ticket);
               }
            }
         }
      }

      if(allClosed)
         m_consecutiveFailures = 0;

      return allClosed;
   }

   //+------------------------------------------------------------------+
   //| Main OnTick Processing Loop                                      |
   //+------------------------------------------------------------------+
   void OnTickProcess()
   {
      // 1. Check Failure Cooldown Protection
      if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
      {
         datetime now = TimeCurrent();
         if(now - m_lastOrderAttemptTime < FAILURE_COOLDOWN_SEC)
            return;
      }

      // 2. Scan Current Stateless Portfolio
      int    posCount              = 0;
      double lowestBuy             = DBL_MAX;
      double highestSell           = -DBL_MAX;
      double totalPortfolioRiskUSD = 0.0;
      double floatingPnLUSD        = 0.0;
      double openPrices[];
      double tpPrices[];

      ScanPortfolio(posCount, lowestBuy, highestSell, totalPortfolioRiskUSD, floatingPnLUSD, openPrices, tpPrices);

      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      if(bid <= 0.0 || ask <= 0.0)
         return;

      // 3. Check Plan Boundary Completion (Lower Bound or Upper Bound)
      string boundaryReason = "";
      if(m_isPlanTerminating || IsBoundaryReached(m_tradeMode, bid, ask, m_lowerBound, m_upperBound, boundaryReason))
      {
         if(!m_isPlanTerminating)
         {
            m_isPlanTerminating = true;
            PrintFormat("[PLAN BOUNDARY REACHED] %s! Bid: %.*f, Ask: %.*f (Bounds: %.*f - %.*f). Terminating plan...",
                        boundaryReason, m_digits, bid, m_digits, ask, m_digits, m_lowerBound, m_digits, m_upperBound);
         }

         if(posCount > 0)
         {
            if(!CloseAllPlanPositions("PLAN_END"))
               return;

            ScanPortfolio(posCount, lowestBuy, highestSell, totalPortfolioRiskUSD, floatingPnLUSD, openPrices, tpPrices);
            if(posCount > 0)
               return;
         }

         RemoveBoundaryLines();
         PrintFormat("[PLAN COMPLETED] All positions cleared (Count = 0). Calling ExpertRemove() for Magic #%I64u.", m_magic);
         ExpertRemove();
         return;
      }

      // 4. Evaluate Grid Entry Conditions (Single Start + Stepping / Averaging / Re-entry)
      double currentEntryPrice = (m_tradeMode == TRADE_MODE_BUY) ? ask : bid;
      double targetTP          = 0.0;
      double targetSL          = 0.0;
      double anchorPrice       = 0.0;

      if(!ShouldOpenGridOrder(m_tradeMode, posCount, currentEntryPrice, m_lowerBound, m_upperBound,
                              m_stepPrice, m_minStopDistPrice, m_digits, lowestBuy, highestSell,
                              openPrices, tpPrices, targetTP, targetSL, anchorPrice))
      {
         return;
      }

      // 5. Calculate Order Lot Size & Verify Total Portfolio Risk Cap
      double accountBalance   = AccountInfoDouble(ACCOUNT_BALANCE);
      double maxRiskBudgetUSD = CalculateEffectiveRiskBudgetUSD(m_riskMode, m_riskValue, accountBalance);
      double tickValue        = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize         = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);

      double orderLot         = 0.0;
      double newOrderRiskUSD  = 0.0;

      if(!CalculateNextOrderLotAndCheckRisk(m_tradeMode, m_useDynamicLot,
                                            currentEntryPrice, targetSL, m_stepPrice,
                                            maxRiskBudgetUSD, totalPortfolioRiskUSD,
                                            m_minLotSize, m_maxLotPerOrder,
                                            m_brokerMinLot, m_brokerMaxLot, m_brokerLotStep,
                                            tickValue, tickSize,
                                            orderLot, newOrderRiskUSD))
      {
         return;
      }

      // 6. Execute Market Order with Server-Side Hard SL and Step TP
      ExecuteGridOrder(posCount + 1, orderLot, currentEntryPrice, targetSL, targetTP,
                       anchorPrice, totalPortfolioRiskUSD + newOrderRiskUSD, maxRiskBudgetUSD);
   }

private:
   //+------------------------------------------------------------------+
   //| Helper: Create or Update Horizontal Line Object on Chart         |
   //+------------------------------------------------------------------+
   void CreateOrUpdateHLine(string objName, double price, color lineColor, ENUM_LINE_STYLE style, int width, string tooltip)
   {
      if(ObjectFind(0, objName) < 0)
      {
         ObjectCreate(0, objName, OBJ_HLINE, 0, 0, price);
      }
      ObjectSetDouble(0, objName, OBJPROP_PRICE, price);
      ObjectSetInteger(0, objName, OBJPROP_COLOR, lineColor);
      ObjectSetInteger(0, objName, OBJPROP_STYLE, style);
      ObjectSetInteger(0, objName, OBJPROP_WIDTH, width);
      ObjectSetInteger(0, objName, OBJPROP_BACK, true);
      ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, objName, OBJPROP_SELECTED, false);
      ObjectSetString(0, objName, OBJPROP_TOOLTIP, tooltip);
   }

   //+------------------------------------------------------------------+
   //| Execute Market Order & Handle Diagnostics / Cooldown             |
   //+------------------------------------------------------------------+
   bool ExecuteGridOrder(int orderNumber, double lot, double entryPrice, double sl, double tp,
                         double anchorPrice, double projectedTotalRiskUSD, double maxRiskBudgetUSD)
   {
      string comment = BuildOrderComment(m_commentPrefix, orderNumber, anchorPrice, entryPrice);

      m_lastOrderAttemptTime = TimeCurrent();
      bool success           = false;

      if(m_tradeMode == TRADE_MODE_BUY)
         success = m_trade.Buy(lot, m_symbol, entryPrice, sl, tp, comment);
      else
         success = m_trade.Sell(lot, m_symbol, entryPrice, sl, tp, comment);

      if(success)
      {
         m_consecutiveFailures = 0;
         PrintFormat("[GRID ORDER OPEN] #%d %s | Lot: %.2f | Open: %.*f | SL: %.*f | TP: %.*f | TotalRisk: $%.2f / $%.2f | \"%s\"",
                     orderNumber, (m_tradeMode == TRADE_MODE_BUY ? "BUY" : "SELL"),
                     lot, m_digits, entryPrice, m_digits, sl, m_digits, tp,
                     projectedTotalRiskUSD, maxRiskBudgetUSD, comment);
      }
      else
      {
         m_consecutiveFailures++;
         PrintFormat("[ORDER FAIL] Failed to open #%d %s (Attempt %d) | Error: %d",
                     orderNumber, (m_tradeMode == TRADE_MODE_BUY ? "BUY" : "SELL"),
                     m_consecutiveFailures, GetLastError());

         if(m_consecutiveFailures >= MAX_CONSECUTIVE_FAILURES)
         {
            PrintFormat("[COOLDOWN ALERT] %d consecutive failures! Pausing order attempts for %d seconds.",
                        m_consecutiveFailures, FAILURE_COOLDOWN_SEC);
         }
      }

      return success;
   }
};

//+------------------------------------------------------------------+
//| Global Engine Instance                                           |
//+------------------------------------------------------------------+
CZoneStatelessGridEngine ExtGridEngine;

//+------------------------------------------------------------------+
//| Unit Testing Suite: 12 Comprehensive Verification Cases (v3.01)  |
//+------------------------------------------------------------------+
void RunUnitTests()
{
   Print("================================================================");
   Print("  STARTING UNIT TESTS: StatelessGridEA_v3 (Version 3.01)        ");
   Print("================================================================");

   int    passed      = 0;
   int    failed      = 0;
   int    digits      = 2;
   double stepPrice   = 10.00; // 1000 points on Gold ($10.00)
   double minStopDist = 0.50;  // 50 points broker StopLevel ($0.50)
   double tickValue   = 1.00;  // $1 per $0.01 move per 1.00 lot
   double tickSize    = 0.01;

   // ----------------------------------------------------------------
   // Test 1: Risk Budget Mode Calculation (Fixed USD vs % of Balance)
   // ----------------------------------------------------------------
   double fixedRisk = CZoneStatelessGridEngine::CalculateEffectiveRiskBudgetUSD(RISK_FIXED_USD, 1000.0, 25000.0);
   double pctRisk   = CZoneStatelessGridEngine::CalculateEffectiveRiskBudgetUSD(RISK_PERCENT_BALANCE, 5.0, 20000.0);
   if(MathAbs(fixedRisk - 1000.0) < 0.001 && MathAbs(pctRisk - 1000.0) < 0.001)
   {
      Print("[PASS] Test 1: Risk Budget Calculation (Fixed $1,000 & 5% of $20,000 = $1,000)");
      passed++;
   }
   else { Print("[FAIL] Test 1: Risk Budget Calculation Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 2: Single Order Risk at SL Calculation (BUY & SELL + Swap)
   // ----------------------------------------------------------------
   double buyRisk  = CZoneStatelessGridEngine::CalculateOrderRiskUSD(TRADE_MODE_BUY, 3200.00, 3000.00, 0.01, tickValue, tickSize, -5.0);
   double sellRisk = CZoneStatelessGridEngine::CalculateOrderRiskUSD(TRADE_MODE_SELL, 3800.00, 4000.00, 0.02, tickValue, tickSize, 0.0);
   if(MathAbs(buyRisk - 205.0) < 0.001 && MathAbs(sellRisk - 400.0) < 0.001)
   {
      Print("[PASS] Test 2: Order Risk Calculation at Hard SL (BUY 0.01 + Swap = $205, SELL 0.02 = $400)");
      passed++;
   }
   else { Print("[FAIL] Test 2: Order Risk Calculation Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 3: Fixed Min Lot Sizing & Strict Risk Budget Guard
   // ----------------------------------------------------------------
   double lotOut = 0.0, riskOut = 0.0;
   bool allowFixed = CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                        TRADE_MODE_BUY, false, 3200.00, 3000.00, stepPrice,
                        1000.0, 750.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, lotOut, riskOut);
   double blockedLot = 0.0, blockedRisk = 0.0;
   bool blockFixed = !CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                        TRADE_MODE_BUY, false, 3200.00, 3000.00, stepPrice,
                        1000.0, 850.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, blockedLot, blockedRisk);
   if(allowFixed && MathAbs(lotOut - 0.01) < 0.001 && MathAbs(riskOut - 200.0) < 0.001 && blockFixed)
   {
      Print("[PASS] Test 3: Fixed Min Lot Sizing & Risk Cap Guard (Allows within $1,000, blocks when exceeding)");
      passed++;
   }
   else { Print("[FAIL] Test 3: Fixed Min Lot Sizing & Risk Cap Guard Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 4: Dynamic Lot Distribution by Remaining Steps & Safety Rails
   // ----------------------------------------------------------------
   double dynLot = 0.0, dynRisk = 0.0;
   bool dynOk = CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                   TRADE_MODE_BUY, true, 3100.00, 3000.00, stepPrice,
                   5000.0, 0.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, dynLot, dynRisk);
   double cappedLot = 0.0, cappedRisk = 0.0;
   bool capOk = CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                   TRADE_MODE_BUY, true, 3100.00, 3000.00, stepPrice,
                   500000.0, 0.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, cappedLot, cappedRisk);
   if(dynOk && MathAbs(dynLot - 0.05) < 0.001 && capOk && MathAbs(cappedLot - 0.50) < 0.001)
   {
      Print("[PASS] Test 4: Dynamic Lot Distribution (0.05 Lot across 10 steps) & MaxLotPerOrder Cap (0.50 Lot)");
      passed++;
   }
   else { Print("[FAIL] Test 4: Dynamic Lot Distribution & Cap Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 5: Single Initial Order Entry & Trend Stepping Up (Empty Port)
   // ----------------------------------------------------------------
   double emptyOpen[], emptyTP[];
   double tp = 0.0, sl = 0.0, anchor = 0.0;
   bool initBuyOk = CZoneStatelessGridEngine::ShouldOpenGridOrder(
                       TRADE_MODE_BUY, 0, 3200.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                       DBL_MAX, -DBL_MAX, emptyOpen, emptyTP, tp, sl, anchor);
   if(initBuyOk && MathAbs(tp - 3210.00) < 0.001 && MathAbs(sl - 3000.00) < 0.001)
   {
      Print("[PASS] Test 5: Single Start & Trend Stepping Entry (BUY @ 3200 -> TP: 3210, SL: 3000)");
      passed++;
   }
   else { Print("[FAIL] Test 5: Single Start Entry Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 6: Averaging Down Entry on Pullback (-1 Grid Step)
   // ----------------------------------------------------------------
   double openArr1[] = {3200.00};
   double tpArr1[]   = {3210.00};
   bool blockMidStep = !CZoneStatelessGridEngine::ShouldOpenGridOrder(
                          TRADE_MODE_BUY, 1, 3195.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                          3200.00, -DBL_MAX, openArr1, tpArr1, tp, sl, anchor);
   bool allowStepDown = CZoneStatelessGridEngine::ShouldOpenGridOrder(
                           TRADE_MODE_BUY, 1, 3190.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                           3200.00, -DBL_MAX, openArr1, tpArr1, tp, sl, anchor);
   if(blockMidStep && allowStepDown && MathAbs(tp - 3200.00) < 0.001 && MathAbs(sl - 3000.00) < 0.001)
   {
      Print("[PASS] Test 6: Averaging Down Entry (Blocks mid-step 3195, Opens at 3190 -> TP: 3200, SL: 3000)");
      passed++;
   }
   else { Print("[FAIL] Test 6: Averaging Down Entry Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 7: 1 TP Slot = 1 Order Rule (Blocks Duplicate, Allows Vacated)
   // ----------------------------------------------------------------
   double openArr2[] = {3190.00, 3210.00};
   double tpArr2[]   = {3200.00, 3220.00};
   bool blockDuplicateAt3190 = !CZoneStatelessGridEngine::ShouldOpenGridOrder(
                                  TRADE_MODE_BUY, 2, 3190.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                                  3190.00, -DBL_MAX, openArr2, tpArr2, tp, sl, anchor);
   bool allowVacatedAt3200   = CZoneStatelessGridEngine::ShouldOpenGridOrder(
                                  TRADE_MODE_BUY, 2, 3200.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                                  3190.00, -DBL_MAX, openArr2, tpArr2, tp, sl, anchor);
   if(blockDuplicateAt3190 && allowVacatedAt3200 && MathAbs(tp - 3210.00) < 0.001)
   {
      Print("[PASS] Test 7: 1 TP Slot = 1 Order Rule (Blocks occupied 3190, Re-enters vacated slot 3200 -> TP: 3210)");
      passed++;
   }
   else { Print("[FAIL] Test 7: 1 TP Slot = 1 Order Rule Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 8: SELL Mode Mirror Logic (SL at Upper Bound, Step Down TP)
   // ----------------------------------------------------------------
   double sellOpenArr[] = {3800.00};
   double sellTpArr[]   = {3790.00};
   bool allowSellAvgUp = CZoneStatelessGridEngine::ShouldOpenGridOrder(
                            TRADE_MODE_SELL, 1, 3810.00, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                            DBL_MAX, 3800.00, sellOpenArr, sellTpArr, tp, sl, anchor);
   if(allowSellAvgUp && MathAbs(tp - 3800.00) < 0.001 && MathAbs(sl - 4000.00) < 0.001)
   {
      Print("[PASS] Test 8: SELL Mode Mirror Logic (Opens at 3810 -> TP: 3800, Hard SL: 4000)");
      passed++;
   }
   else { Print("[FAIL] Test 8: SELL Mode Mirror Logic Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 9: Boundary Detection for Plan Completion & ExpertRemove()
   // ----------------------------------------------------------------
   string reason = "";
   bool inZoneNoTrigger = !CZoneStatelessGridEngine::IsBoundaryReached(TRADE_MODE_BUY, 3500.00, 3500.20, 3000.00, 4000.00, reason);
   bool hitLowerSL      = CZoneStatelessGridEngine::IsBoundaryReached(TRADE_MODE_BUY, 3000.00, 3000.20, 3000.00, 4000.00, reason);
   bool hitUpperTarget  = CZoneStatelessGridEngine::IsBoundaryReached(TRADE_MODE_BUY, 4000.00, 4000.20, 3000.00, 4000.00, reason);
   if(inZoneNoTrigger && hitLowerSL && hitUpperTarget)
   {
      Print("[PASS] Test 9: Plan Boundary Detection (Triggers accurately at Lower Bound 3000 & Upper Bound 4000)");
      passed++;
   }
   else { Print("[FAIL] Test 9: Plan Boundary Detection Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 10: Minimum Budget Verification ($200 for 3000-3200 @ 0.01)
   // ----------------------------------------------------------------
   double minBudgetLot = 0.0, minBudgetRisk = 0.0;
   bool exact200Ok = CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                        TRADE_MODE_BUY, false, 3200.00, 3000.00, stepPrice,
                        200.0, 0.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, minBudgetLot, minBudgetRisk);
   bool under200Blocked = !CZoneStatelessGridEngine::CalculateNextOrderLotAndCheckRisk(
                             TRADE_MODE_BUY, false, 3200.00, 3000.00, stepPrice,
                             199.0, 0.0, 0.01, 0.50, 0.01, 100.0, 0.01, tickValue, tickSize, minBudgetLot, minBudgetRisk);
   if(exact200Ok && under200Blocked)
   {
      Print("[PASS] Test 10: Minimum Budget Verification ($200 allows 0.01 at 3200 with SL 3000, $199 blocks)");
      passed++;
   }
   else { Print("[FAIL] Test 10: Minimum Budget Verification Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 11: QA Finding #1 & #2 (Pre-Flight Price & StopLevel Guard)
   // ----------------------------------------------------------------
   bool validMarket   = CZoneStatelessGridEngine::IsInitialMarketPriceValid(3200.00, 3200.20, 3000.00, 4000.00);
   bool outsideMarket = !CZoneStatelessGridEngine::IsInitialMarketPriceValid(2950.00, 2950.20, 3000.00, 4000.00);
   // Price at 3000.30 is within 0.50 StopLevel of 3000.00 SL -> Must be blocked
   bool blockTooCloseToSL = !CZoneStatelessGridEngine::ShouldOpenGridOrder(
                               TRADE_MODE_BUY, 0, 3000.30, 3000.00, 4000.00, stepPrice, minStopDist, digits,
                               DBL_MAX, -DBL_MAX, emptyOpen, emptyTP, tp, sl, anchor);
   if(validMarket && outsideMarket && blockTooCloseToSL)
   {
      Print("[PASS] Test 11: QA Fixes #1 & #2 (Pre-Flight Market Price Check & StopLevel Proximity Guard)");
      passed++;
   }
   else { Print("[FAIL] Test 11: QA Fixes #1 & #2 Failed"); failed++; }

   // ----------------------------------------------------------------
   // Test 12: QA Finding #3 & Anchor/Step OrderComment Format
   // ----------------------------------------------------------------
   string cmt1 = CZoneStatelessGridEngine::BuildOrderComment("G3", 1, 3200.00, 3200.00);
   string cmt2 = CZoneStatelessGridEngine::BuildOrderComment("VeryLongPrefixName", 2, 3200.00, 3190.00);
   if(cmt1 == "G3_#1 (Init:3200.00)" &&
      cmt2 == "Very_#2 (A:3200.00,S:3190.00)" &&
      StringLen(cmt2) <= 31)
   {
      PrintFormat("[PASS] Test 12: OrderComment Format & 31-Char Limit (\"%s\" & \"%s\")", cmt1, cmt2);
      passed++;
   }
   else { Print("[FAIL] Test 12: OrderComment Format & Length Check Failed"); failed++; }

   Print("================================================================");
   PrintFormat(" UNIT TESTS COMPLETED: Total: %d | Passed: %d | Failed: %d", (passed + failed), passed, failed);
   Print("================================================================");
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   PrintFormat("[INIT] Starting StatelessGridEA_v3 (v3.01) on %s...", _Symbol);

   if(InpRunUnitTests)
   {
      RunUnitTests();
   }

   if(!ExtGridEngine.Init(InpMagicNumber, _Symbol, InpTradeMode,
                          InpLowerBound, InpUpperBound, InpGridStepPoints, InpDrawBoundaryLines,
                          InpRiskMode, InpRiskValue,
                          InpUseDynamicLot, InpMinLotSize, InpMaxLotPerOrder,
                          InpSlippagePoints, InpTradeCommentPrefix))
   {
      Print("[INIT FAILED] StatelessGridEA_v3 (v3.01) initialization failed validation!");
      return INIT_FAILED;
   }

   PrintFormat("[INIT SUCCESS] v3.01 | Mode: %s | Bounds: %.2f - %.2f | Step: %d pts | Risk: %s (%.2f) | DynLot: %s (Min:%.2f, Max:%.2f) | Lines: %s | Magic: %I64u",
               (InpTradeMode == TRADE_MODE_BUY ? "BUY" : "SELL"),
               InpLowerBound,
               InpUpperBound,
               InpGridStepPoints,
               (InpRiskMode == RISK_FIXED_USD ? "FIXED_USD" : "PCT_BAL"),
               InpRiskValue,
               (InpUseDynamicLot ? "ON" : "OFF"),
               InpMinLotSize,
               InpMaxLotPerOrder,
               (InpDrawBoundaryLines ? "ON" : "OFF"),
               InpMagicNumber);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   ExtGridEngine.RemoveBoundaryLines();
   PrintFormat("[DEINIT] StatelessGridEA_v3 (v3.01) stopped and chart lines cleaned up (Reason Code: %d)", reason);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   ExtGridEngine.OnTickProcess();
}
//+------------------------------------------------------------------+
