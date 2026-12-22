#property strict
#property version "1.00"
#property description "WP-06D Position Protection (TP) tests; fake ports only, no trading."

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh>
#include <BotTrade/Grid/GridPositionProtection.mqh>

// WP-06D unit tests for the broker-side TP protection layer.
//
// These tests use the real Reducer, the real production Snapshot Storage
// envelope and the real TP manager with a fake Position operations port and an
// in-memory orchestration metadata store.
//
// No test sends a Trade Request, opens, modifies or closes a real Position,
// touches a real account or runs the Strategy Tester. The fake port records
// every modification and close it is asked for.
//
// Position reset/close orchestration (TEST_PLAN D-13..D-16) is not exercised
// here: see IMPLEMENTATION_REPORT.md for the open contract finding.

CTGKTestRunner Tests;

#define UT_MAGIC 730002
#define UT_LOWER 3980.0
#define UT_UPPER 4020.0
#define UT_STEP 5.0
#define UT_ANCHOR 4000.0

string Sym()
{
  return _Symbol;
}

double BaseLot()
{
  double lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
  if(!MathIsValidNumber(lot) || lot <= 0.0)
    lot = 0.01;
  return lot;
}

string LotText(double lot)
{
  return DoubleToString(
    lot,
    TGKGridVolumeDigits(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP)));
}

double TickSize()
{
  double tick = SymbolInfoDouble(Sym(), SYMBOL_TRADE_TICK_SIZE);
  if(!MathIsValidNumber(tick) || tick <= 0.0)
    tick = 0.01;
  return tick;
}

// In-memory orchestration metadata store. `corrupt` makes Load fail so the
// Fail Closed branch can be verified; `fail_save` injects a write failure.
class CTGKGridFakeMetadataStore : public CTGKGridPositionMetadataStore
{
public:
  STGKGridPositionOrchestrationRecord records[];
  bool corrupt;
  bool fail_save;
  int save_count;

  CTGKGridFakeMetadataStore()
  {
    ArrayResize(records, 0);
    corrupt = false;
    fail_save = false;
    save_count = 0;
  }

  virtual bool Load(
    STGKGridPositionOrchestrationRecord &output[],
    bool &exists)
  {
    ArrayResize(output, 0);
    exists = ArraySize(records) > 0;

    if(corrupt)
      return false;

    int total = ArraySize(records);
    if(ArrayResize(output, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      output[index] = records[index];

    return true;
  }

  virtual bool Save(STGKGridPositionOrchestrationRecord &stored[])
  {
    save_count++;

    if(fail_save)
      return false;

    int total = ArraySize(stored);
    if(ArrayResize(records, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      records[index] = stored[index];

    return true;
  }
};

// Scripted Position operations port. It never reaches a broker.
class CTGKGridFakePositionOps : public ITGKGridPositionOperationsPort
{
private:
  STGKGridOpenPositionRecord m_positions[];
  ulong m_selected;

  int FindIndex(ulong ticket)
  {
    for(int index = 0; index < ArraySize(m_positions); index++)
    {
      if(m_positions[index].ticket == ticket)
        return index;
    }
    return -1;
  }

public:
  int select_count;
  int modify_count;
  int close_count;
  bool select_fail;
  bool read_fail;
  bool foreign_read;
  bool modify_return;
  bool ignore_modify;
  uint modify_retcode;
  double last_modify_tp;
  double last_modify_sl;

  CTGKGridFakePositionOps()
  {
    ArrayResize(m_positions, 0);
    m_selected = 0;
    select_count = 0;
    modify_count = 0;
    close_count = 0;
    select_fail = false;
    read_fail = false;
    foreign_read = false;
    modify_return = true;
    ignore_modify = false;
    modify_retcode = TRADE_RETCODE_DONE;
    last_modify_tp = 0.0;
    last_modify_sl = 0.0;
  }

  bool AddPosition(
    string position_identifier,
    ulong ticket,
    long magic_number,
    double volume,
    double price_open,
    double take_profit)
  {
    int index = ArraySize(m_positions);
    if(ArrayResize(m_positions, index + 1) != index + 1)
      return false;

    m_positions[index].position_identifier = position_identifier;
    m_positions[index].ticket = ticket;
    m_positions[index].symbol = Sym();
    m_positions[index].magic_number = magic_number;
    m_positions[index].volume = volume;
    m_positions[index].price_open = price_open;
    m_positions[index].stop_loss = 0.0;
    m_positions[index].take_profit = take_profit;
    return true;
  }

  double TakeProfitOf(ulong ticket)
  {
    int index = FindIndex(ticket);
    if(index < 0)
      return 0.0;
    return m_positions[index].take_profit;
  }

  void RemovePosition(ulong ticket)
  {
    int index = FindIndex(ticket);
    if(index < 0)
      return;

    for(int current = index; current < ArraySize(m_positions) - 1; current++)
      m_positions[current] = m_positions[current + 1];

    ArrayResize(m_positions, ArraySize(m_positions) - 1);
  }

  virtual bool SelectPosition(ulong ticket)
  {
    select_count++;
    if(select_fail)
      return false;

    if(FindIndex(ticket) < 0)
      return false;

    m_selected = ticket;
    return true;
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    record.position_identifier = "";
    record.ticket = 0;
    record.symbol = "";
    record.magic_number = 0;
    record.volume = 0.0;
    record.price_open = 0.0;
    record.stop_loss = 0.0;
    record.take_profit = 0.0;

    if(read_fail)
      return false;

    int index = FindIndex(m_selected);
    if(index < 0)
      return false;

    record = m_positions[index];
    if(foreign_read)
      record.magic_number = UT_MAGIC + 1;

    return true;
  }

  virtual bool ModifyTakeProfit(
    ulong ticket,
    double stop_loss,
    double take_profit,
    uint &result_retcode)
  {
    modify_count++;
    last_modify_tp = take_profit;
    last_modify_sl = stop_loss;
    result_retcode = modify_retcode;

    if(!modify_return)
      return false;

    if(!ignore_modify)
    {
      int index = FindIndex(ticket);
      if(index < 0)
        return false;
      m_positions[index].take_profit = take_profit;
    }

    return true;
  }

  virtual bool ClosePosition(ulong ticket, uint &result_retcode)
  {
    close_count++;
    result_retcode = TRADE_RETCODE_DONE;
    return false;
  }
};

bool PrepareFreshStore(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id)
{
  if(!storage.Initialize(Sym(), instance_id))
    return false;

  storage.DeleteAllFilesForTest();

  if(!storage.Initialize(Sym(), instance_id))
    return false;

  if(storage.RecoveryStatus() != TGK_GRID_MAPPING_STATUS_NORMAL)
    return false;

  if(!reducer.Initialize(Sym(), UT_MAGIC, instance_id))
    return false;

  string empty_payload = "";
  if(!reducer.ExportSnapshot(empty_payload) || empty_payload == "")
    return false;

  return storage.Bootstrap(empty_payload, reducer.LastSequence());
}

bool AppendDurable(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
  string payload)
{
  long next_sequence = 0;
  if(!storage.NextSequence(next_sequence) ||
     next_sequence != reducer.LastSequence() + 1)
    return false;

  if(!storage.Append(record_type, payload))
    return false;

  return reducer.ApplyCommittedRecord(record_type, payload);
}

// Commits one mapped Position at `level_index` (-1 = Anchor) for the current
// canonical configuration. Every record is the real Reducer payload, so the
// fixture reaches the same Mapping state Production does.
bool AppendMappedPosition(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id,
  string request_id,
  string target_kind,
  int level_index,
  string position_identifier,
  string position_ticket,
  string order_ticket,
  string deal_ticket,
  double volume,
  double fill_price)
{
  string intent_payload = StringFormat(
    "v3|ENTRY_INTENT|%s|%s|%I64d|BUY|%s|%d|%s|1|%s|ENTRY|1700000000000",
    request_id,
    Sym(),
    UT_MAGIC,
    target_kind,
    level_index,
    LotText(volume),
    instance_id);

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
       intent_payload))
    return false;

  string result_payload = StringFormat(
    "v1|%s|DONE|%s|%s",
    request_id,
    order_ticket,
    deal_ticket);

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
       result_payload))
    return false;

  string deal_payload = StringFormat(
    "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|BUY|%s|%s|1700000000100",
    request_id,
    order_ticket,
    deal_ticket,
    position_identifier,
    Sym(),
    UT_MAGIC,
    LotText(volume),
    DoubleToString(fill_price, 8));

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
       deal_payload))
    return false;

  string finalized_payload = StringFormat(
    "v1|ENTRY_ORDER_FINALIZED|%s|%s|FILLED|%s|1|%s|%s|FILLED|1700000000200",
    request_id,
    order_ticket,
    position_identifier,
    LotText(volume),
    DoubleToString(fill_price, 8));

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
       finalized_payload))
    return false;

  string mapping_payload = StringFormat(
    "v1|%s|%s|%I64d|%s|%d|%s|%s|%s|1|%s",
    request_id,
    Sym(),
    UT_MAGIC,
    target_kind,
    level_index,
    position_identifier,
    position_ticket,
    LotText(volume),
    instance_id);

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
    mapping_payload);
}

// Commits the canonical BUY configuration (epoch 1, Step 5.0, 9 levels).
bool BeginGrid(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id,
  double lot)
{
  if(!PrepareFreshStore(storage, reducer, instance_id))
    return false;

  string reset_payload = StringFormat(
    "v1|RESET_COMMITTED|1|BUY|%.1f|%.1f|%.1f|%.1f|9",
    UT_STEP,
    UT_LOWER,
    UT_UPPER,
    UT_ANCHOR);

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
       reset_payload))
    return false;

  string migration_payload = "";
  if(!reducer.BuildFixedLotMigrationPayload(lot, migration_payload))
    return false;

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
    migration_payload);
}

bool BeginManager(
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridPositionTpManager &manager,
  CTGKGridFakePositionOps &port,
  CTGKGridFakeMetadataStore &store,
  string instance_id)
{
  return manager.Initialize(
    reducer,
    port,
    store,
    instance_id,
    Sym(),
    UT_MAGIC);
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

string NewInstanceId(string suffix)
{
  return StringFormat(
    "P%I64d_%d%s",
    (long)TimeLocal(),
    (int)(GetTickCount() % 100000),
    suffix);
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid Position Protection (WP-06D)");

  double lot = BaseLot();
  double tolerance = TickSize() * 0.5 + 0.0000001;

  // D-01: a BUY Anchor Position receives actual fill + one entry-time Step.
  {
    string instance_id = NewInstanceId("A");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-01 BUY Anchor TP is actual fill plus one GridStep");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550001",
                   "777001",
                   "900001",
                   "910001",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550001",
                   777001,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT status =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "one modification is attempted",
      port.modify_count,
      1);
    Tests.AssertEqualDouble(
      "modify target is fill + Step",
      port.last_modify_tp,
      UT_ANCHOR + UT_STEP,
      tolerance);
    Tests.AssertEqualDouble(
      "existing Stop Loss is preserved",
      port.last_modify_sl,
      0.0,
      0.0000001);
    Tests.AssertEqualInt(
      "the verified cycle reports success",
      (int)status,
      (int)TGK_GRID_PROTECTION_CYCLE_VERIFIED);
    Tests.AssertEqualInt(
      "one Position is verified",
      outcome.verified_positions,
      1);
    Tests.AssertEqualInt(
      "the protection status is VERIFIED",
      (int)manager.ProtectionStatus("5550001"),
      (int)TGK_GRID_PROTECTION_VERIFIED);
    Tests.AssertEqualInt(
      "no Position is closed",
      port.close_count,
      0);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-01: a SELL normal Level Position receives actual fill - one Step.
  {
    string instance_id = NewInstanceId("S");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-01 SELL Level TP is actual fill minus one GridStep");

    // A SELL mapping cannot be committed into a BUY configuration, so this case
    // exercises the target rule directly on the manager for a SELL Position.
    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "LEVEL",
                   0,
                   "5550002",
                   "777002",
                   "900002",
                   "910002",
                   lot,
                   UT_LOWER) &&
                 port.AddPosition(
                   "5550002",
                   777002,
                   UT_MAGIC,
                   lot,
                   UT_LOWER,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    Tests.AssertTrue("fixture is ready", ready);

    double sell_target = 0.0;
    Tests.AssertTrue(
      "SELL target derives from fill and Step",
      manager.IntendedTakeProfit(
        TGK_GRID_MODE_SELL,
        4010.0,
        UT_STEP,
        sell_target));
    Tests.AssertEqualDouble(
      "SELL target is fill - Step",
      sell_target,
      4010.0 - UT_STEP,
      0.0000001);

    // The canonical configuration of this fixture is BUY, so the live cycle
    // must protect the Level with fill + Step; the SELL rule above is proven
    // without inventing a second configuration authority.
    STGKGridProtectionCycleOutcome outcome;
    manager.RunCycle(3999.0, 3999.2, outcome);

    Tests.AssertEqualDouble(
      "BUY Level target is fill + Step",
      port.last_modify_tp,
      UT_LOWER + UT_STEP,
      tolerance);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-03: a successful request return with an unchanged TP is not protection.
  {
    string instance_id = NewInstanceId("B");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-03 an unverified modification is not accepted");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550003",
                   "777003",
                   "900003",
                   "910003",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550003",
                   777003,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    port.ignore_modify = true;
    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT status =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "the modification was requested once",
      port.modify_count,
      1);
    Tests.AssertEqualInt(
      "the Position is not verified",
      (int)manager.ProtectionStatus("5550003"),
      (int)TGK_GRID_PROTECTION_PENDING);
    Tests.AssertEqualInt(
      "one attempt is persisted",
      manager.ProtectionAttempts("5550003"),
      1);
    Tests.AssertEqualInt(
      "the cycle reports a pending retry",
      (int)status,
      (int)TGK_GRID_PROTECTION_CYCLE_ATTEMPTED);
    Tests.AssertFalse(
      "one remaining attempt is not yet an error",
      manager.IsProtectionError());

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-04 / D-05: one attempt per cycle, bounded at 3, then a sticky error.
  {
    string instance_id = NewInstanceId("C");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-04/D-05 TP retries are bounded and fail closed");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550004",
                   "777004",
                   "900004",
                   "910004",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550004",
                   777004,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    port.ignore_modify = true;
    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    manager.RunCycle(4000.0, 4000.2, outcome);
    Tests.AssertEqualInt(
      "one attempt in the first cycle",
      port.modify_count,
      1);

    manager.RunCycle(4000.0, 4000.2, outcome);
    Tests.AssertEqualInt(
      "one more attempt in the second cycle",
      port.modify_count,
      2);
    Tests.AssertEqualInt(
      "two attempts are persisted",
      manager.ProtectionAttempts("5550004"),
      2);

    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT third =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "the third attempt is the last one",
      port.modify_count,
      3);
    Tests.AssertEqualInt(
      "exhaustion reports POSITION_PROTECTION_ERROR",
      (int)third,
      (int)TGK_GRID_PROTECTION_CYCLE_ERROR);
    Tests.AssertTrue(
      "the protection error is sticky",
      manager.IsProtectionError());
    Tests.AssertEqualInt(
      "the mapping is retained",
      reducer.PositionCount(),
      1);
    Tests.AssertEqualInt(
      "no automatic close is sent",
      port.close_count,
      0);

    manager.RunCycle(4000.0, 4000.2, outcome);
    Tests.AssertEqualInt(
      "an error state sends no further modification",
      port.modify_count,
      3);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-17: the exhausted budget survives a restart of the management layer.
  {
    string instance_id = NewInstanceId("D");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;
    CTGKGridPositionTpManager restarted;

    Tests.BeginTest("D-17 TP retry metadata survives a restart");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550005",
                   "777005",
                   "900005",
                   "910005",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550005",
                   777005,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    port.ignore_modify = true;
    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    manager.RunCycle(4000.0, 4000.2, outcome);
    manager.RunCycle(4000.0, 4000.2, outcome);
    manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "the budget is exhausted before the restart",
      port.modify_count,
      3);

    // A restarted management layer reads the same durable metadata.
    CTGKGridFakePositionOps restarted_port;
    restarted_port.AddPosition(
      "5550005",
      777005,
      UT_MAGIC,
      lot,
      UT_ANCHOR,
      0.0);

    Tests.AssertTrue(
      "the restarted manager initializes",
      BeginManager(reducer, restarted, restarted_port, store, instance_id));

    restarted.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "the restarted manager sends no fourth attempt",
      restarted_port.modify_count,
      0);
    Tests.AssertTrue(
      "the restarted manager stays in protection error",
      restarted.IsProtectionError());

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-17: corrupt orchestration metadata fails closed.
  {
    string instance_id = NewInstanceId("E");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-17 corrupt retry metadata fails closed");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550006",
                   "777006",
                   "900006",
                   "910006",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550006",
                   777006,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0);

    store.corrupt = true;
    bool initialized = BeginManager(reducer, manager, port, store, instance_id);

    Tests.AssertTrue("fixture is ready", ready);
    Tests.AssertFalse(
      "corrupt metadata refuses initialization",
      initialized);

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT status =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "an uninitialized manager sends nothing",
      port.modify_count,
      0);
    Tests.AssertEqualInt(
      "an uninitialized manager reports INVALID",
      (int)status,
      (int)TGK_GRID_PROTECTION_CYCLE_INVALID);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-06: a Position that does not revalidate as exactly owned is never
  // modified.
  {
    string instance_id = NewInstanceId("F");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-06 a non-exact ownership read is never modified");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550007",
                   "777007",
                   "900007",
                   "910007",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550007",
                   777007,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    port.foreign_read = true;
    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT status =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "a foreign Magic observation is never modified",
      port.modify_count,
      0);
    Tests.AssertEqualInt(
      "the cycle fails closed",
      (int)status,
      (int)TGK_GRID_PROTECTION_CYCLE_ERROR);
    Tests.AssertEqualInt(
      "the attempt budget is not consumed",
      manager.ProtectionAttempts("5550007"),
      0);
    Tests.AssertEqualInt(
      "no Position is closed",
      port.close_count,
      0);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-02: an already verified TP is never rewritten, including after the quote
  // moved far outside the Grid Bounds.
  {
    string instance_id = NewInstanceId("G");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;

    Tests.BeginTest("D-02/D-18 a verified TP is kept and management ignores Bounds");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550008",
                   "777008",
                   "900008",
                   "910008",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550008",
                   777008,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   UT_ANCHOR + UT_STEP) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    Tests.AssertTrue("fixture is ready", ready);

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT first =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "an already correct TP is not rewritten",
      port.modify_count,
      0);
    Tests.AssertEqualInt(
      "the correct TP is accepted as verified",
      (int)first,
      (int)TGK_GRID_PROTECTION_CYCLE_VERIFIED);

    // Management continues while the quote is far outside the Bounds.
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT outside =
      manager.RunCycle(4200.0, 4200.5, outcome);

    Tests.AssertEqualInt(
      "management continues outside Bounds",
      (int)outside,
      (int)TGK_GRID_PROTECTION_CYCLE_VERIFIED);
    Tests.AssertEqualInt(
      "outside Bounds still rewrites nothing",
      port.modify_count,
      0);

    // An externally removed TP is a new protection condition, inside the same
    // durable budget.
    port.RemovePosition(777008);
    port.AddPosition(
      "5550008",
      777008,
      UT_MAGIC,
      lot,
      UT_ANCHOR,
      0.0);

    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT repaired =
      manager.RunCycle(4200.0, 4200.5, outcome);

    Tests.AssertEqualInt(
      "a removed TP is restored once",
      port.modify_count,
      1);
    Tests.AssertEqualInt(
      "the restoration is verified",
      (int)repaired,
      (int)TGK_GRID_PROTECTION_CYCLE_VERIFIED);

    Cleanup(storage);
    Tests.EndTest();
  }

  // D-18: a persisted non-retryable TP error stays terminal after restart.
  {
    string instance_id = NewInstanceId("F");
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridFakePositionOps port;
    CTGKGridFakeMetadataStore store;
    CTGKGridPositionTpManager manager;
    CTGKGridPositionTpManager restarted;

    Tests.BeginTest("D-18 non-retryable TP error survives restart");

    bool ready = BeginGrid(storage, reducer, instance_id, lot) &&
                 AppendMappedPosition(
                   storage,
                   reducer,
                   instance_id,
                   StringFormat("%s-REQ-1", instance_id),
                   "ANCHOR",
                   -1,
                   "5550018",
                   "777018",
                   "900018",
                   "910018",
                   lot,
                   UT_ANCHOR) &&
                 port.AddPosition(
                   "5550018",
                   777018,
                   UT_MAGIC,
                   lot,
                   UT_ANCHOR,
                   0.0) &&
                 BeginManager(reducer, manager, port, store, instance_id);

    Tests.AssertTrue("fixture is ready", ready);

    port.modify_return = false;
    port.modify_retcode = TRADE_RETCODE_INVALID_VOLUME;

    STGKGridProtectionCycleOutcome outcome;
    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT first =
      manager.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "non-retryable rejection becomes protection error",
      (int)first,
      (int)TGK_GRID_PROTECTION_CYCLE_ERROR);
    Tests.AssertEqualInt(
      "only the first modification is attempted",
      port.modify_count,
      1);
    Tests.AssertEqualInt(
      "error status is persisted",
      (int)manager.ProtectionStatus("5550018"),
      (int)TGK_GRID_PROTECTION_ERROR);
    Tests.AssertEqualInt(
      "mapping is retained",
      reducer.PositionCount(),
      1);

    // Reconstruct the manager over the same persisted metadata.
    CTGKGridFakePositionOps restarted_port;
    Tests.AssertTrue(
      "restart fixture position added",
      restarted_port.AddPosition(
        "5550018",
        777018,
        UT_MAGIC,
        lot,
        UT_ANCHOR,
        0.0));
    Tests.AssertTrue(
      "restarted manager initializes",
      BeginManager(reducer, restarted, restarted_port, store, instance_id));

    ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT after_restart =
      restarted.RunCycle(4000.0, 4000.2, outcome);

    Tests.AssertEqualInt(
      "restart reports protection error",
      (int)after_restart,
      (int)TGK_GRID_PROTECTION_CYCLE_ERROR);
    Tests.AssertTrue(
      "restart keeps protection error sticky",
      restarted.IsProtectionError());
    Tests.AssertEqualInt(
      "restart sends no second modification",
      restarted_port.modify_count,
      0);
    Tests.AssertEqualInt(
      "mapping remains after restart",
      reducer.PositionCount(),
      1);

    Cleanup(storage);
    Tests.EndTest();
  }

  Tests.EndSuite();

  return INIT_SUCCEEDED;
}

void OnTick()
{
}
