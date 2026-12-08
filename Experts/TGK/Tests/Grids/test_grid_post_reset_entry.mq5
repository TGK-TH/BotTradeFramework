#property strict
#property version "1.00"
#property description "WP-06D POST_RESET Initial Entry runtime tests; fake ports only, no trading."

// WP-06D review round 1 (CTO item 1).
//
// The suite drives the real canonical Reducer, the real Production Snapshot
// Storage, the real Mode Reset Orchestrator (only to reach the committed
// anchorless epoch) and the real POST_RESET Initial Entry runtime. Execution
// and Position ports are fakes; no Trade Request is ever sent.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridPersistence.mqh>
#include <BotTrade/Grid/GridModeResetOrchestrator.mqh>
#include <BotTrade/Grid/GridPostResetEntryRuntime.mqh>

CTGKTestRunner Tests;

#define UT_MAGIC 710488
#define UT_LOWER 3980.0
#define UT_UPPER 4020.0
#define UT_STEP 5.0
#define UT_ANCHOR 4000.0
#define UT_TARGET_STEP 10.0
#define UT_TARGET_LOWER 3900.0
#define UT_TARGET_UPPER 4100.0
#define UT_ORDER "910000001"
#define UT_POSITION "910000002"
#define UT_POSITION_TICKET 910000003

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------

class CFakeEntryPort : public ITGKGridEntryExecutionPort
{
public:
  int send_count;
  uint retcode;
  string order_ticket;
  bool last_is_buy;
  double last_volume;

  CFakeEntryPort()
  {
    send_count = 0;
    retcode = TRADE_RETCODE_DONE;
    order_ticket = UT_ORDER;
    last_is_buy = true;
    last_volume = 0.0;
  }

  virtual bool NextSequence(long &sequence)
  {
    sequence = 0;
    return false;
  }

  virtual bool AppendRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    const string payload)
  {
    return false;
  }

  virtual datetime ServerTime()
  {
    return (datetime)1700000000;
  }

  virtual bool SendMarketOrder(
    bool is_buy,
    string symbol,
    double volume,
    long magic_number,
    string comment,
    uint &result_retcode,
    string &order_ticket_result,
    string &deal_ticket_result)
  {
    send_count++;
    last_is_buy = is_buy;
    last_volume = volume;
    result_retcode = retcode;
    order_ticket_result = order_ticket;
    deal_ticket_result = "910000004";
    return retcode == TRADE_RETCODE_DONE;
  }
};

class CFakePositionSource : public CTGKGridOpenPositionSource
{
public:
  STGKGridOpenPositionRecord records[];
  ulong selected_ticket;

  CFakePositionSource()
  {
    selected_ticket = 0;
  }

  void Clear()
  {
    ArrayResize(records, 0);
  }

  void AddPosition(
    string position_identifier,
    ulong ticket,
    double volume,
    double price_open)
  {
    int index = ArraySize(records);
    ArrayResize(records, index + 1);
    records[index].position_identifier = position_identifier;
    records[index].ticket = ticket;
    records[index].symbol = _Symbol;
    records[index].magic_number = UT_MAGIC;
    records[index].volume = volume;
    records[index].price_open = price_open;
  }

  virtual bool TotalPositions(int &total)
  {
    total = ArraySize(records);
    return true;
  }

  virtual bool TicketAt(int index, ulong &ticket)
  {
    ticket = 0;
    if(index < 0 || index >= ArraySize(records))
      return false;
    ticket = records[index].ticket;
    return true;
  }

  virtual bool SelectTicket(ulong ticket)
  {
    selected_ticket = ticket;
    return ticket != 0;
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    record.position_identifier = "";
    record.ticket = 0;
    record.symbol = "";
    record.magic_number = 0;
    record.volume = 0.0;
    record.price_open = 0.0;

    for(int index = 0; index < ArraySize(records); index++)
    {
      if(records[index].ticket != selected_ticket)
        continue;
      record = records[index];
      return true;
    }
    return false;
  }
};

class CFakeClosePort : public ITGKGridPositionOperationsPort
{
public:
  int close_calls;

  CFakeClosePort()
  {
    close_calls = 0;
  }

  virtual bool SelectPosition(ulong ticket)
  {
    return false;
  }

  virtual bool ClosePosition(ulong ticket, uint &result_retcode)
  {
    close_calls++;
    result_retcode = 0;
    return false;
  }
};

class CMemoryMetadataStore : public CTGKGridPositionMetadataStore
{
private:
  STGKGridPositionOrchestrationRecord m_records[];

public:
  virtual bool Load(
    STGKGridPositionOrchestrationRecord &records[],
    bool &exists)
  {
    exists = true;
    int count = ArraySize(m_records);
    if(ArrayResize(records, count) != count)
      return false;
    for(int index = 0; index < count; index++)
      records[index] = m_records[index];
    return true;
  }

  virtual bool Save(STGKGridPositionOrchestrationRecord &records[])
  {
    int count = ArraySize(records);
    if(ArrayResize(m_records, count) != count)
      return false;
    for(int index = 0; index < count; index++)
      m_records[index] = records[index];
    return true;
  }
};

// ---------------------------------------------------------------------------
// Canonical fixtures
// ---------------------------------------------------------------------------

double UnitLot()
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

string PriceText(double price)
{
  return DoubleToString(price, 8);
}

string HexEncode(string value)
{
  uchar bytes[];
  int count = StringToCharArray(value, bytes, 0, WHOLE_ARRAY, CP_UTF8);
  if(count <= 0)
    return "";
  count--;
  if(ArrayResize(bytes, count) != count)
    return "";

  string digits = "0123456789ABCDEF";
  string encoded = "";
  for(int i = 0; i < count; i++)
  {
    int current = (int)bytes[i];
    encoded += ShortToString(StringGetCharacter(digits, current >> 4));
    encoded += ShortToString(StringGetCharacter(digits, current & 15));
  }
  return encoded;
}

// Legacy STATE v1 anchored canonical state: epoch 1, BUY, 9 levels.
string BuildAnchoredPayload(string instance_id)
{
  string payload = StringFormat(
    "v1|STATE|%s|%I64d|%s|0|1|BUY|%s|%s|%s|%s|9|0|0|0|8|0",
    _Symbol,
    UT_MAGIC,
    instance_id,
    DoubleToString(UT_STEP, 16),
    DoubleToString(UT_LOWER, 16),
    DoubleToString(UT_UPPER, 16),
    DoubleToString(UT_ANCHOR, 16));

  for(int level_index = 0; level_index < 8; level_index++)
    payload += "|L" + HexEncode(StringFormat("1|%d|0", level_index));

  return payload;
}

bool AppendDurable(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
  string payload)
{
  long next_sequence = 0;
  if(!storage.NextSequence(next_sequence) ||
     next_sequence != reducer.LastSequence() + 1 ||
     !storage.Append(record_type, payload))
    return false;

  STGKGridMappingJournalRecord record;
  record.sequence = next_sequence;
  record.record_type = record_type;
  record.payload = payload;
  STGKGridMappingJournalRecord records[];
  ArrayResize(records, 1);
  records[0] = record;
  return reducer.Replay(records, 1);
}

bool SeedAnchoredCanonical(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id)
{
  if(!storage.Initialize(_Symbol, instance_id))
    return false;
  storage.DeleteAllFilesForTest();
  if(!storage.Initialize(_Symbol, instance_id))
    return false;

  string anchored_payload = BuildAnchoredPayload(instance_id);
  if(!storage.Bootstrap(anchored_payload, 0))
    return false;

  if(!reducer.Initialize(_Symbol, UT_MAGIC, instance_id))
    return false;
  if(!reducer.RestoreSnapshot(anchored_payload, 0))
    return false;

  string migration_key = TGKGridFixedLotMigrationKey(
    instance_id,
    UT_MAGIC,
    1);
  string migration_payload = StringFormat(
    "%s|FIXED_LOT_MIGRATION|%s|%s|%I64d|%I64d|%s|%s",
    TGK_GRID_MAPPING_PAYLOAD_VERSION,
    instance_id,
    _Symbol,
    UT_MAGIC,
    1,
    migration_key,
    LotText(UnitLot()));

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
    migration_payload);
}

// Moves the seeded anchored canonical state to the committed anchorless epoch
// through the real Mode Reset Orchestrator (no owned Position exists).
bool CommitModeReset(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CFakePositionSource &source,
  string instance_id)
{
  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  if(!owner.Initialize(store))
    return false;

  CFakeClosePort close_port;
  CTGKGridModeResetOrchestrator reset;
  if(!reset.Initialize(
    reducer,
    close_port,
    &owner,
    storage,
    source,
    instance_id,
    _Symbol,
    UT_MAGIC))
    return false;

  string key = "";
  string stage = "";
  if(!reset.RequestReset(
    TGK_GRID_MODE_SELL,
    UT_TARGET_STEP,
    UT_TARGET_LOWER,
    UT_TARGET_UPPER,
    UnitLot(),
    key,
    stage))
    return false;

  STGKGridResetCycleOutcome outcome;
  return reset.RunCycle(outcome) == TGK_GRID_RESET_CYCLE_COMMITTED;
}

bool AppendDeal(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string deal_ticket,
  double volume,
  double price)
{
  string payload = StringFormat(
    "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|SELL|%s|%s|1700000000000",
    request_id,
    UT_ORDER,
    deal_ticket,
    UT_POSITION,
    _Symbol,
    UT_MAGIC,
    PriceText(volume),
    PriceText(price));

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
    payload);
}

bool AppendFinalization(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string status,
  string position_identifier,
  int deal_count,
  double aggregate_volume,
  double vwap,
  string order_state)
{
  string payload = StringFormat(
    "v1|ENTRY_ORDER_FINALIZED|%s|%s|%s|%s|%d|%s|%s|%s|1700000000000",
    request_id,
    UT_ORDER,
    status,
    position_identifier,
    deal_count,
    PriceText(aggregate_volume),
    PriceText(vwap),
    order_state);

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    payload);
}

string CurrentRequestId(CTGKGridEntryMappingReducer &reducer)
{
  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  if(!reducer.TryGetInitialIntentProjection(has_request, projection) ||
     !has_request)
    return "";
  return projection.request_id;
}

// A full POST_RESET fixture: committed anchorless epoch 2, SELL, step 10.
bool BeginPostResetFixture(
  CTGKGridPostResetEntryRuntime &runtime,
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridLevelRuntimeCoordinator &coordinator,
  CFakeEntryPort &port,
  CFakePositionSource &source,
  string instance_id)
{
  source.Clear();
  if(!SeedAnchoredCanonical(storage, reducer, instance_id))
    return false;
  if(!CommitModeReset(storage, reducer, source, instance_id))
    return false;

  if(!runtime.Initialize(
    storage,
    reducer,
    coordinator,
    source,
    port,
    instance_id,
    _Symbol,
    UT_MAGIC))
    return false;

  return runtime.Restore() != TGK_GRID_POST_RESET_RECOVERY_ERROR;
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

// A pre-configuration store is not a POST_RESET origin.
void RunFreshStoreRefused()
{
  Tests.BeginTest("A fresh store is not a POST_RESET origin");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort port;
  CFakePositionSource source;

  Tests.AssertTrue("storage initialized", storage.Initialize(_Symbol, "UT_PR1"));
  storage.DeleteAllFilesForTest();
  Tests.AssertTrue("storage reinitialized", storage.Initialize(_Symbol, "UT_PR1"));
  Tests.AssertTrue(
    "reducer initialized",
    reducer.Initialize(_Symbol, UT_MAGIC, "UT_PR1"));

  CTGKGridPostResetEntryRuntime runtime;
  Tests.AssertTrue(
    "runtime initialized",
    runtime.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      port,
      "UT_PR1",
      _Symbol,
      UT_MAGIC));

  Tests.AssertEqualInt(
    "restore fails closed",
    (int)runtime.Restore(),
    (int)TGK_GRID_POST_RESET_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "no trade request was sent",
    port.send_count,
    0);

  Cleanup(storage);
  Tests.EndTest();
}

// An anchored canonical state needs no POST_RESET bootstrap.
void RunAnchoredStateHasNothingToDo()
{
  Tests.BeginTest("Anchored canonical state has no POST_RESET work");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort port;
  CFakePositionSource source;

  Tests.AssertTrue(
    "anchored canonical seeded",
    SeedAnchoredCanonical(storage, reducer, "UT_PR2"));

  CTGKGridPostResetEntryRuntime runtime;
  Tests.AssertTrue(
    "runtime initialized",
    runtime.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      port,
      "UT_PR2",
      _Symbol,
      UT_MAGIC));

  Tests.AssertEqualInt(
    "state classified as already bootstrapped",
    (int)runtime.Restore(),
    (int)TGK_GRID_POST_RESET_BOOTSTRAPPED);
  Tests.AssertEqualInt(
    "no trade request was sent",
    port.send_count,
    0);

  Cleanup(storage);
  Tests.EndTest();
}

// §6: one POST_RESET Intent built from the committed canonical projection.
void RunPostResetIntent()
{
  Tests.BeginTest("POST_RESET Intent uses the committed canonical config once");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort port;
  CFakePositionSource source;

  CTGKGridPostResetEntryRuntime runtime;
  Tests.AssertTrue(
    "fixture ready",
    BeginPostResetFixture(
      runtime,
      storage,
      reducer,
      coordinator,
      port,
      source,
      "UT_PR3"));

  Tests.AssertEqualInt(
    "idle before the first request",
    (int)runtime.Status(),
    (int)TGK_GRID_POST_RESET_IDLE);

  // Outside the committed Bounds nothing is sent.
  Tests.AssertEqualInt(
    "outside Bounds stays idle",
    (int)runtime.ProcessCycle(3800.0, 3800.5),
    (int)TGK_GRID_POST_RESET_IDLE);
  Tests.AssertEqualInt("no request outside Bounds", port.send_count, 0);

  Tests.AssertEqualInt(
    "request sent inside Bounds",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("exactly one request", port.send_count, 1);
  Tests.AssertFalse("SELL mode sends a sell order", port.last_is_buy);
  Tests.AssertTrue(
    "volume equals the canonical Fixed Lot",
    MathAbs(port.last_volume - UnitLot()) < 0.00000001);

  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  Tests.AssertTrue(
    "intent projected",
    reducer.TryGetInitialIntentProjection(has_request, projection));
  Tests.AssertTrue("intent exists", has_request);
  Tests.AssertTrue("intent is POST_RESET", projection.post_reset);
  Tests.AssertEqualInt(
    "intent targets the committed epoch",
    (int)projection.config_epoch,
    2);
  Tests.AssertEqualDouble(
    "intent carries the committed step",
    projection.grid_step,
    UT_TARGET_STEP,
    0.00000001);
  Tests.AssertEqualDouble(
    "intent carries the committed lower bound",
    projection.lower_bound,
    UT_TARGET_LOWER,
    0.00000001);
  Tests.AssertEqualDouble(
    "intent carries the committed upper bound",
    projection.upper_bound,
    UT_TARGET_UPPER,
    0.00000001);

  // An unresolved attempt is never repeated.
  Tests.AssertEqualInt(
    "unresolved stays unresolved",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("no duplicate request", port.send_count, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// §6: a finalized no-fill is cleared and a later attempt is allowed in the same
// Config Epoch without advancing it.
void RunNoFillThenRetry()
{
  Tests.BeginTest("POST_RESET no-fill clears and retries in the same epoch");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort port;
  CFakePositionSource source;

  CTGKGridPostResetEntryRuntime runtime;
  Tests.AssertTrue(
    "fixture ready",
    BeginPostResetFixture(
      runtime,
      storage,
      reducer,
      coordinator,
      port,
      source,
      "UT_PR4"));

  Tests.AssertEqualInt(
    "request sent",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);

  string request_id = CurrentRequestId(reducer);
  Tests.AssertTrue("request id known", request_id != "");
  Tests.AssertTrue(
    "no-fill finalized",
    AppendFinalization(
      storage,
      reducer,
      request_id,
      "NO_FILL",
      "-",
      0,
      0.0,
      0.0,
      "CANCELED"));

  Tests.AssertEqualInt(
    "no-fill is durably cleared",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_IDLE);

  STGKGridPersistedConfigProjection anchorless;
  bool has_anchorless = false;
  Tests.AssertTrue(
    "still anchorless",
    reducer.TryGetAnchorlessConfig(anchorless, has_anchorless));
  Tests.AssertTrue("anchorless exists", has_anchorless);
  Tests.AssertEqualInt(
    "epoch unchanged by the no-fill",
    (int)anchorless.config_epoch,
    2);
  Tests.AssertEqualInt(
    "no request remains",
    reducer.RequestCount(),
    0);

  Tests.AssertEqualInt(
    "a new attempt is allowed in the same epoch",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("second request sent", port.send_count, 2);

  Cleanup(storage);
  Tests.EndTest();
}

// §4.3: the fill attaches the new Anchor and geometry without an epoch advance.
void RunAnchorBootstrap()
{
  Tests.BeginTest("POST_RESET fill commits ANCHOR_BOOTSTRAP at the same epoch");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort port;
  CFakePositionSource source;

  CTGKGridPostResetEntryRuntime runtime;
  Tests.AssertTrue(
    "fixture ready",
    BeginPostResetFixture(
      runtime,
      storage,
      reducer,
      coordinator,
      port,
      source,
      "UT_PR5"));

  Tests.AssertEqualInt(
    "request sent",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);

  string request_id = CurrentRequestId(reducer);
  Tests.AssertTrue("request id known", request_id != "");

  source.Clear();
  source.AddPosition(
    UT_POSITION,
    UT_POSITION_TICKET,
    UnitLot(),
    UT_ANCHOR);

  Tests.AssertTrue(
    "deal appended",
    AppendDeal(
      storage,
      reducer,
      request_id,
      "910000010",
      UnitLot(),
      UT_ANCHOR));
  Tests.AssertTrue(
    "fill finalized",
    AppendFinalization(
      storage,
      reducer,
      request_id,
      "FILLED",
      UT_POSITION,
      1,
      UnitLot(),
      UT_ANCHOR,
      "FILLED"));

  Tests.AssertEqualInt(
    "anchor bootstrap committed",
    (int)runtime.ProcessCycle(UT_ANCHOR, UT_ANCHOR + 0.5),
    (int)TGK_GRID_POST_RESET_BOOTSTRAPPED);

  STGKGridPersistedConfigProjection anchored;
  Tests.AssertTrue(
    "anchored projection readable",
    reducer.TryGetPersistedConfig(anchored));
  Tests.AssertEqualInt(
    "epoch never advanced by the anchor bootstrap",
    (int)anchored.config_epoch,
    2);
  Tests.AssertTrue(
    "anchor is the actual fill",
    MathAbs(anchored.anchor_price - UT_ANCHOR) < 0.00000001);
  Tests.AssertEqualInt(
    "mode is still the committed target",
    (int)anchored.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertTrue(
    "geometry was created",
    anchored.persisted_level_count > 1);
  Tests.AssertEqualInt(
    "anchor mapping exists",
    reducer.PositionCount(),
    1);
  Tests.AssertEqualInt(
    "exactly one trade request",
    port.send_count,
    1);

  Cleanup(storage);
  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid POST_RESET Initial Entry");

  RunFreshStoreRefused();
  RunAnchoredStateHasNothingToDo();
  RunPostResetIntent();
  RunNoFillThenRetry();
  RunAnchorBootstrap();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
