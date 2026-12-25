//+------------------------------------------------------------------+
//|                                                LotCalculator.mqh |
//|                                               Tatchagon Koonkoei |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Tatchagon Koonkoei"
#property link      "https://www.mql5.com"

//=====================================================
// POSITION SIZE
//=====================================================

double CalcLot(
   string symbol,
   ENUM_ORDER_TYPE type,
   double entryPrice,
   double stopPrice,
   double riskUSD,
   double maxLot
) {
   if(riskUSD <= 0 || entryPrice <= 0 || stopPrice <= 0 || entryPrice == stopPrice)
      return 0.0;

   // เช็กทิศทาง SL ให้ถูกต้อง
   bool isBuy = (type == ORDER_TYPE_BUY || type == ORDER_TYPE_BUY_LIMIT || type == ORDER_TYPE_BUY_STOP);
   if(isBuy && stopPrice >= entryPrice) return 0.0;
   if(!isBuy && stopPrice <= entryPrice) return 0.0;

   // ดึงค่า Tick Value และ Tick Size จริงจากโบรกเกอร์ (เสถียรที่สุดใน Strategy Tester)
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0) {
      tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   }
   double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tickValue <= 0 || tickSize <= 0) return 0.0;

   // คำนวณระยะ SL และจำนวน Tick
   double slDistance = MathAbs(entryPrice - stopPrice);
   double ticks      = slDistance / tickSize;

   // ขาดทุนต่อ 1.0 Lot
   double lossPerLot = ticks * tickValue;
   if(lossPerLot <= 0) return 0.0;

   // คำนวณ Lot ดิบ
   double rawLot = riskUSD / lossPerLot;

   // ปัดเศษตาม lotStep
   double lotStep      = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   double minLot       = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLotBroker = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);

   // ใช้ MathFloor เพื่อไม่ให้ขาดทุนเกิน riskUSD (หากต้องการให้ใกล้เคียงโค้ดเดิมมากขึ้น เปลี่ยนเป็น MathRound ได้)
   double finalLot = MathFloor(rawLot / lotStep) * lotStep;
   // double finalLot = MathRound(rawLot / lotStep) * lotStep;

   double upperLimit = MathMin(maxLot, maxLotBroker);
   if(finalLot > upperLimit) finalLot = upperLimit;
   if(finalLot < minLot)     finalLot = minLot;

   int lotDigits = 0;
   if(lotStep < 1.0) {
      lotDigits = (int)MathRound(-MathLog10(lotStep));
   }

   return NormalizeDouble(finalLot, lotDigits);
}
