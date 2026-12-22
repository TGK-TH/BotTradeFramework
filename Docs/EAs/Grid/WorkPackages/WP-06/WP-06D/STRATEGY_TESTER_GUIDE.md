# WP-06D — Strategy Tester คู่มือทดสอบ (เอกสารเดิม)

สถานะ: **SUPERSEDED 2026-12-08.** WP-06D ปิดแล้วโดยไม่รวม Strategy Tester. ให้ใช้ `../WP-06E/TEST_PLAN.md` สำหรับ BUY Entry & TP; SELL, Re-entry และ Reset จะมี WP แยกตามลำดับ. เนื้อหาด้านล่างเป็นแนวทางเดิม ไม่ใช่เกณฑ์ปิด WP-06D และไม่ใช่การอนุมัติให้ส่ง Trade Requests.

สถานะ: **คู่มือสำหรับ Product Owner — ยังไม่ได้อนุมัติให้เริ่มส่ง Trade Requests ใน Strategy Tester**
ขอบเขต: ทดสอบ EA `TGK_GridV1` ใน MT5 Strategy Tester เท่านั้น ไม่ใช่บัญชี Demo/Live

## 1. ก่อนเริ่ม

1. ตรวจว่า EA `Experts/TGK/TGK_GridV1.mq5` compile ผ่าน 0 errors / 0 warnings
2. เปิด MT5 และเลือก **View → Strategy Tester** (หรือกด Ctrl+R)
3. เลือก Expert: `TGK_GridV1`
4. เลือก Symbol ที่ต้องการทดสอบ (แนะนำ XAUUSD หากมีข้อมูลย้อนหลังครบ)
5. เลือกช่วงวันที่มีข้อมูลราคาเพียงพอ และเปิด **Visual mode** เพื่อสังเกตการเปิด/ปิด Position
6. เลือกการจำลองราคาแบบ **Every tick based on real ticks** หากโบรกเกอร์มีข้อมูลจริงครบในช่วงนั้น; หากไม่มี ให้หยุดและแจ้งก่อนเปลี่ยนเป็นแบบจำลองอื่น
7. ใช้บัญชีจำลองของ Strategy Tester เท่านั้น ตรวจให้แน่ใจว่าไม่ได้เปิด EA บนกราฟบัญชี Demo/Live ควบคู่เพื่อทดสอบ
8. ก่อนแต่ละกรณี ตรวจว่าเป็นการทดสอบ Instance ใหม่ที่ไม่มี Position หรือสถานะค้างจากการทดสอบก่อน ห้ามลบไฟล์/Global Variables ด้วยตนเองเพื่อเคลียร์สถานะ

## 2. ตั้งค่า Inputs

EA มี Inputs ดังนี้:

| Input | สิ่งที่ต้องกำหนด |
|---|---|
| Grid Mode | BUY หรือ SELL ตามกรณีทดสอบ |
| Upper Bound | ขอบเขตบนที่ครอบคลุมช่วงราคาที่จะทดสอบ |
| Lower Bound | ขอบเขตล่างที่ครอบคลุมช่วงราคาที่จะทดสอบ |
| Grid Step | ระยะห่าง Grid ที่มากกว่า 0 และเหมาะกับจำนวน Digits/Tick Size ของ Symbol |
| Fixed Lot | Lot ที่โบรกเกอร์รองรับตาม Minimum / Maximum / Volume Step |

ข้อควรระวัง:
- ต้องกำหนด Lower Bound < Upper Bound และให้ราคามีโอกาสอยู่ภายใน Bounds เพื่อให้ Initial Entry ทำงาน
- อย่าตั้ง Grid Step หรือ Fixed Lot โดยเดา หากไม่แน่ใจให้ตรวจ Specification ของ Symbol ใน MT5 ก่อน
- Bounds เป็นตัวกันการเปิด Position ใหม่เท่านั้น ไม่ได้หยุด TP หรือการจัดการ Position ที่เปิดอยู่
- จดค่าทั้ง 5 รายการไว้ในบันทึกผลทุกครั้ง

## 3. กรณีทดสอบ TP — BUY

1. ตั้ง Grid Mode = BUY และกำหนด Bounds, Grid Step, Fixed Lot
2. เริ่ม Strategy Tester และรอให้ Initial Entry เปิด Position
3. เปิดแท็บ Trade และจดราคาเปิดจริง (Entry Price) กับ TP ที่แสดง
4. ตรวจว่า TP ของ Position เท่ากับ Entry Price + Grid Step (ภายในความละเอียด Tick ของ Symbol)
5. เมื่อมี Position ปกติเพิ่มขึ้น ให้ตรวจ TP ของแต่ละ Position ด้วยหลักเดียวกัน โดยใช้ราคา Fill จริงของ Position นั้น
6. เมื่อ TP ถูกชน ตรวจใน History ว่า Position ปิดด้วย TP และจดราคา/เวลา
7. หลังปิด ให้สังเกต Level เดิม: ต้องไม่เปิดซ้ำทันทีขณะที่ Bid ยังอยู่เลย Entry Level ไปทาง TP; ต้องรอ Bid กลับมาแตะ/ข้าม Entry Level ก่อนจึงจะมีสิทธิ์เปิดใหม่

**ผลที่ต้องได้:** TP ของ BUY ทุก Position คำนวณจาก Fill จริง + Grid Step ณ เวลาที่เปิด และไม่มีการเข้าใหม่ก่อนราคา Bid กลับมาแตะ/ข้าม Entry Level

## 4. กรณีทดสอบ TP — SELL

ทำซ้ำตามข้อ 3 แต่ตั้ง Grid Mode = SELL

ตรวจว่า:
- TP = Entry Price − Grid Step
- ใช้ราคา Fill จริงของแต่ละ Position
- หลัง TP ปิด ต้องไม่เปิดซ้ำทันทีขณะที่ Ask ยังอยู่เลย Entry Level ไปทาง TP
- ต้องรอ Ask กลับมาแตะ/ข้าม Entry Level ก่อน

**ผลที่ต้องได้:** TP ของ SELL ทุก Position คำนวณจาก Fill จริง − Grid Step และไม่มีการเข้าใหม่ก่อนราคา Ask กลับมาแตะ/ข้าม Entry Level

## 5. ตรวจว่า GridStep เดิมไม่เปลี่ยน TP ของ Position ที่เปิดอยู่

กรณีนี้ต้องเปลี่ยน GridStep หลังมี Position เปิดอยู่ แต่ MT5 Strategy Tester ใช้ Inputs คงที่ตลอดหนึ่งรอบทดสอบ และไม่มีช่องให้แก้ EA Inputs ระหว่าง Backtest

ดังนั้น **อย่าพยายามทดสอบโดยหยุดแล้วเริ่มรอบใหม่พร้อมค่า GridStep ใหม่** เพราะยังไม่ได้พิสูจน์ว่าเป็น Instance เดิมและ Position เดิม

กรณีนี้ยังไม่พร้อมให้กดทดสอบด้วยขั้นตอน UI ปกติ ต้องกำหนดวิธีทดสอบที่รักษาสถานะ Instance เดิมและเปลี่ยน Input ได้อย่างถูกต้องก่อน อาจต้องมี Test Harness/การทดสอบเฉพาะเพิ่มเติม แต่ยังไม่มีการอนุมัติให้แก้โค้ดเพื่อทำสิ่งนี้

## 6. ตรวจ Mode Reset และ GridStep Reset

สิ่งที่ต้องพิสูจน์ตามสัญญา:
- ปิดเฉพาะ Position ของ Instance นี้
- รอหลักฐาน Snapshot ที่สมบูรณ์และยืนยันว่า Position ของ Instance นี้ปิดหมด
- จึง Commit การตั้งค่าใหม่
- Mode Reset ต้องเปลี่ยน Mode + GridStep + Bounds พร้อมกัน โดย FixedLot คงเดิม และรอ Fill ใหม่เพื่อสร้าง Anchor ใหม่
- GridStep Reset ต้องรักษา Anchor เดิมและสร้าง Grid ใหม่หลังยืนยันว่าปิด Position เดิมหมด

**ข้อจำกัดสำคัญ:** EA อ่าน Inputs จากค่าที่กำหนดตอนเริ่มรอบ Strategy Tester; ผู้ใช้ไม่สามารถแก้ Inputs ระหว่างรอบทดสอบผ่านหน้าต่าง Tester ได้ตามปกติ ดังนั้นการทดสอบ Reset ที่เกิดจากการเปลี่ยน Inputs ขณะ Instance ทำงานยังไม่มีขั้นตอน UI ที่ยืนยันได้ในคู่มือนี้

อย่าใช้การเริ่ม Backtest รอบใหม่เป็นหลักฐานว่า Reset ทำงาน เพราะอาจเป็นคนละ Instance/สถานะใหม่ ต้องให้ CTO กำหนดวิธีทดสอบที่ถูกต้องก่อน และหากต้องเพิ่มเครื่องมือทดสอบจะต้องขออนุมัติแยก

## 7. TP Modification Failure

TEST_PLAN ระบุให้ทดสอบกรณี TP modification ล้มเหลวเฉพาะเมื่อ Strategy Tester สามารถทำให้เกิดความล้มเหลวได้อย่างแน่นอนและทำซ้ำได้

หากไม่สามารถบังคับให้เกิดความล้มเหลวได้:
- ไม่ต้องสุ่มเปลี่ยนเงื่อนไขตลาดเพื่อหวังให้เกิด Error
- ใช้ผล No-Trade Tests ที่ผ่านแล้วเป็นหลักฐานสำหรับเส้นทาง Failure
- บันทึกว่า Broker/Tester failure path นี้ยังไม่ได้ยืนยันใน Strategy Tester

## 8. หลักฐานที่ต้องเก็บ

สำหรับแต่ละรอบ เก็บ:
1. ภาพหน้า Inputs ของ Strategy Tester
2. Symbol, timeframe, วันที่เริ่ม/สิ้นสุด และ tick model
3. ภาพ Trade tab ที่เห็น Entry Price และ TP
4. ภาพ History หลัง TP ปิด
5. ภาพกราฟช่วงที่ราคาออกจาก Entry Level และกลับมาแตะ/ข้าม Entry Level
6. ข้อความจากแท็บ Journal ที่เกี่ยวข้อง โดยเฉพาะบรรทัด `TGK Grid V1` และสถานะ TP/Reset
7. สรุป PASS / FAIL / NOT TESTABLE พร้อมเหตุผล

หากพบ `POSITION_PROTECTION_ERROR`, `RESET_CLOSE_ERROR`, `RESET_CLOSE_UNRESOLVED`, `RECOVERY_ERROR`, หรือสถานะที่ไม่คาดหมาย ให้หยุดรอบทดสอบ เก็บ Journal และภาพหน้าจอไว้ ห้ามลบสถานะหรือเริ่มรอบใหม่เพื่อกลบปัญหา

## 9. แบบบันทึกผล

| รายการ | ค่า |
|---|---|
| วันที่ทดสอบ | |
| Symbol / Timeframe | |
| ช่วงวันที่ Backtest | |
| Tick model | |
| Grid Mode | |
| Lower / Upper Bound | |
| Grid Step | |
| Fixed Lot | |
| จำนวน Position ที่เปิด/ปิด | |
| TP ตรวจตรงตามสูตรหรือไม่ | |
| Retouch ก่อน Re-entry หรือไม่ | |
| Reset scenario | PASS / FAIL / NOT TESTABLE |
| TP failure scenario | PASS / FAIL / NOT TESTABLE |
| ผลรวม | PASS / FAIL / PARTIAL |
| หมายเหตุ / Journal | |

## 10. จุดหยุดและการอนุมัติ

- คู่มือนี้ **ไม่ได้อนุมัติให้เริ่ม Strategy Tester**; ต้องได้รับคำยืนยันจาก Product Owner ก่อนเริ่มรอบที่ส่ง Trade Requests จำลอง
- เริ่มจาก TP BUY และ TP SELL ตามลำดับ โดยใช้ Tester เท่านั้น
- ยังไม่ถือว่า WP-06D ผ่าน Strategy Tester จนกว่าจะตรวจหลักฐานและสรุปผลครบ
- Mode/Step Reset ที่ต้องเปลี่ยน Inputs ระหว่าง Instance ทำงาน และ TP modification failure ที่จำลองไม่ได้ ให้รายงานเป็น NOT TESTABLE แทนการอ้างว่าผ่าน
- ไม่มี Demo/Live testing, Commit หรือ Push รวมอยู่ในขั้นตอนนี้
