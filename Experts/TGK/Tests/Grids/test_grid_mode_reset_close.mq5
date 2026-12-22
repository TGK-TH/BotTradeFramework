#property strict
#property version "1.00"
#property description "WP-06D Mode Reset close orchestration tests; fake ports only, no trading."

// WP-06D review round 1 (CTO items 3, 6, 7).
//
// The suite drives the real canonical Reducer, the real Production Snapshot
// Storage, the real Initial Entry runtime (only to establish one committed
// anchored Grid) and the real Mode Reset Orchestrator. Position and execution
// ports are fakes; no Trade Request is ever sent.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>
#include <BotTrade/Grid/GridModeResetOrchestrator.mqh>

CTGKTestRunner Tests;

#define UT_MAGIC 710477
#define UT_LOWER 3960.0
#define UT_UPPER 4040.0
#define UT_STEP 5.0
#define UT_ANCHOR 4000.0
#define UT_ORDER "900000001"
#define UT_POSITION "900000002"
#define UT_POSITION_TICKET 900000003

// ---------------------------------------------------------------------------
// Fake execution port (initial entry only)
// ---------------------------------------------------------------------------

class CFakeEntryPort : public ITGKGridEntryExecutionPort
{
public:
  int send_count;
  int append_count;

  CFakeEntryPort()
  {
    send_count = 0;
    append_count = 0;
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
    append_count++;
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
    result_retcode = TRADE_RETCODE_DONE;
    order_ticket_result = UT_ORDER;
    deal_ticket_result = "900000004";
    return true;
  }
};

// ---------------------------------------------------------------------------
// Scripted Position source and close port
// ---------------------------------------------------------------------------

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

  bool SetVolume(string position_identifier, double volume)
  {
    for(int index = 0; index < ArraySize(records); index++)
    {
      if(records[index].position_identifier != position_identifier)
        continue;
      records[index].volume = volume;
      return true;
    }
    return false;
  }

  bool RemovePosition(string position_identifier)
  {
    STGKGridOpenPositionRecord kept[];
    ArrayResize(kept, 0);
    bool removed = false;
    for(int index = 0; index < ArraySize(records); index++)
    {
      if(records[index].position_identifier == position_identifier)
      {
        removed = true;
        continue;
      }
      int kept_index = ArraySize(kept);
      ArrayResize(kept, kept_index + 1);
      kept[kept_index] = records[index];
    }

    if(!removed)
      return false;

    int total = ArraySize(kept);
    ArrayResize(records, total);
    for(int index = 0; index < total; index++)
      records[index] = kept[index];
    return true;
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
  int select_calls;
  uint retcode;
  CFakePositionSource *source;

  CFakeClosePort()
  {
    close_calls = 0;
    select_calls = 0;
    retcode = 0;
    source = NULL;
  }

  virtual bool SelectPosition(ulong ticket)
  {
    select_calls++;
    if(CheckPointer(source) == POINTER_INVALID)
      return false;
    return source.SelectTicket(ticket);
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    if(CheckPointer(source) == POINTER_INVALID)
      return false;
    return source.ReadSelectedPosition(record);
  }

  virtual bool ClosePosition(ulong ticket, uint &result_retcode)
  {
    close_calls++;
    result_retcode = retcode;
    return retcode == TRADE_RETCODE_DONE;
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

string CurrentRequestId(CTGKGridEntryMappingReducer &reducer)
{
  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  if(!reducer.TryGetInitialIntentProjection(has_request, projection) ||
     !has_request)
    return "";
  return projection.request_id;
}

bool AddDeal(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string deal_ticket,
  double volume,
  double price)
{
  string request_id = CurrentRequestId(reducer);
  if(request_id == "")
    return false;

  string payload = StringFormat(
    "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|BUY|%s|%s|1700000000000",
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

bool AddFinalization(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  int deal_count,
  double aggregate_volume,
  double vwap)
{
  string request_id = CurrentRequestId(reducer);
  if(request_id == "")
    return false;

  string payload = StringFormat(
    "v1|ENTRY_ORDER_FINALIZED|%s|%s|FILLED|%s|%d|%s|%s|FILLED|1700000000000",
    request_id,
    UT_ORDER,
    UT_POSITION,
    deal_count,
    PriceText(aggregate_volume),
    PriceText(vwap));

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    payload);
}

// Establishes one committed anchored Grid (epoch 1, BUY, one Anchor Mapping)
// through the real Initial Entry runtime and the real Storage.
bool SeedAnchoredCanonical(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridLevelRuntimeCoordinator &coordinator,
  CFakeEntryPort &port,
  CFakePositionSource &source,
  string instance_id)
{
  CTGKGridInitialEntryRuntime runtime;
  if(!storage.Initialize(_Symbol, instance_id))
    return false;
  storage.DeleteAllFilesForTest();
  if(!storage.Initialize(_Symbol, instance_id))
    return false;
  if(storage.RecoveryStatus() != TGK_GRID_MAPPING_STATUS_NORMAL)
    return false;
  if(!reducer.Initialize(_Symbol, UT_MAGIC, instance_id))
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
  if(!runtime.EnsurePreConfiguration())
    return false;

  STGKGridInitialEntryRequest request;
  request.mode = TGK_GRID_MODE_BUY;
  request.lower_bound = UT_LOWER;
  request.upper_bound = UT_UPPER;
  request.grid_step = UT_STEP;
  request.fixed_lot = UnitLot();

  if(runtime.ProcessCycle(request, UT_ANCHOR, UT_ANCHOR + 0.5) !=
     TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED)
    return false;

  source.Clear();
  source.AddPosition(UT_POSITION, UT_POSITION_TICKET, UnitLot(), UT_ANCHOR);

  if(!AddDeal(storage, reducer, "900000010", UnitLot(), UT_ANCHOR))
    return false;
  if(!AddFinalization(storage, reducer, 1, UnitLot(), UT_ANCHOR))
    return false;

  return runtime.ProcessCycle(request, UT_ANCHOR, UT_ANCHOR + 0.5) ==
         TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED;
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

// Item 6: the legacy 7-field record is still readable, keeps its TP attempts and
// gains an empty reset key that can never match a reset.
void RunLegacyMetadataRecord()
{
  Tests.BeginTest("Legacy 7-field metadata keeps TP attempts and has no reset key");

  string instance_id = "UT_CR01";
  string file_name = StringFormat(
    "TGK.Grid.%I64d.%s.%s.posmeta.csv",
    AccountInfoInteger(ACCOUNT_LOGIN),
    _Symbol,
    instance_id);

  FileDelete(file_name, FILE_COMMON);
  int handle = FileOpen(
    file_name,
    FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
  bool written = handle != INVALID_HANDLE;
  if(written)
  {
    FileWriteString(
      handle,
      StringFormat(
        "%s|%I64d|1|2|%s|2|0\n",
        UT_POSITION,
        UT_POSITION_TICKET,
        PriceText(4050.0)));
    FileFlush(handle);
    FileClose(handle);
  }
  Tests.AssertTrue("legacy record written", written);

  CTGKGridPositionMetadataFileStore store;
  Tests.AssertTrue(
    "file store initialized",
    store.Initialize(_Symbol, instance_id));

  STGKGridPositionOrchestrationRecord records[];
  bool exists = false;
  Tests.AssertTrue("legacy record loads", store.Load(records, exists));
  Tests.AssertTrue("record file observed", exists);
  Tests.AssertEqualInt("one record loaded", ArraySize(records), 1);
  if(ArraySize(records) == 1)
  {
    Tests.AssertEqualInt(
      "legacy TP attempts preserved",
      records[0].protection_attempts,
      1);
    Tests.AssertEqualInt(
      "legacy TP status preserved",
      (int)records[0].protection_status,
      (int)TGK_GRID_PROTECTION_VERIFIED);
    Tests.AssertTrue(
      "legacy TP target preserved",
      MathAbs(records[0].protection_target - 4050.0) < 0.00000001);
    Tests.AssertEqualInt(
      "legacy close attempts preserved",
      records[0].close_attempts,
      2);
    Tests.AssertEqualString(
      "legacy record has no reset key",
      records[0].close_reset_key,
      "");
  }

  // Rewriting upgrades the record to the 8-field form without losing counters.
  Tests.AssertTrue("legacy record saves back", store.Save(records));
  STGKGridPositionOrchestrationRecord upgraded[];
  bool upgraded_exists = false;
  Tests.AssertTrue(
    "upgraded record reloads",
    store.Load(upgraded, upgraded_exists));
  Tests.AssertEqualInt("still one record", ArraySize(upgraded), 1);
  if(ArraySize(upgraded) == 1)
    Tests.AssertEqualInt(
      "TP attempts survive the upgrade",
      upgraded[0].protection_attempts,
      1);

  FileDelete(file_name, FILE_COMMON);
  Tests.EndTest();
}

// Architecture §11.1: a reset-owned retry record outlives the disappearance of
// its Mapping while the reset is pending, and becomes prunable only once the
// reset is terminal.
void RunPendingResetMetadataRetention()
{
  Tests.BeginTest("Pending reset retry metadata is retained until the reset ends");

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  STGKGridPositionOrchestrationRecord reset_record;
  reset_record.position_identifier = "910000001";
  reset_record.position_ticket = "910000011";
  reset_record.protection_attempts = 0;
  reset_record.protection_status = TGK_GRID_PROTECTION_UNKNOWN;
  reset_record.protection_target = 0.0;
  reset_record.close_attempts = 3;
  reset_record.close_status = TGK_GRID_RESET_CLOSE_ERROR;
  reset_record.close_reset_key = "MR_PENDING";
  Tests.AssertTrue("reset record stored", owner.StoreRecord(reset_record));

  STGKGridPositionOrchestrationRecord plain_record;
  plain_record.position_identifier = "910000002";
  plain_record.position_ticket = "910000012";
  plain_record.protection_attempts = 1;
  plain_record.protection_status = TGK_GRID_PROTECTION_VERIFIED;
  plain_record.protection_target = 4050.0;
  plain_record.close_attempts = 1;
  plain_record.close_status = TGK_GRID_RESET_CLOSE_IDLE;
  plain_record.close_reset_key = "";
  Tests.AssertTrue("plain record stored", owner.StoreRecord(plain_record));
  Tests.AssertTrue("records persisted", owner.Persist());

  // The reset close already cleared the Mapping, but the reset is still
  // pending: its retry/error evidence must survive.
  string live_identifiers[];
  ArrayResize(live_identifiers, 0);
  bool changed = false;
  Tests.AssertTrue(
    "prune while the reset is pending",
    owner.PruneExcept(live_identifiers, changed, "MR_PENDING"));
  Tests.AssertTrue("a record was pruned", changed);

  STGKGridPositionOrchestrationRecord loaded;
  Tests.AssertTrue(
    "reset record retained",
    owner.GetRecord("910000001", "910000011", loaded));
  Tests.AssertEqualInt(
    "retry evidence retained",
    loaded.close_attempts,
    3);
  Tests.AssertEqualInt(
    "error state retained",
    (int)loaded.close_status,
    (int)TGK_GRID_RESET_CLOSE_ERROR);
  Tests.AssertTrue(
    "unrelated record pruned",
    owner.FindIndex("910000002") < 0);

  // Once the reset is terminal the record is no longer protected.
  changed = false;
  Tests.AssertTrue(
    "prune after the reset ended",
    owner.PruneExcept(live_identifiers, changed, ""));
  Tests.AssertTrue(
    "terminal reset record pruned",
    owner.FindIndex("910000001") < 0);

  Tests.EndTest();
}

// Item 3: a retryable answer consumes one attempt per serialized cycle and the
// third attempt exhaustion is RESET_CLOSE_ERROR, never a fourth attempt.
void RunRetryableAttemptsExhausted()
{
  Tests.BeginTest("Retryable close rejection consumes three attempts then errors");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_TIMEOUT;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR02"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR02",
      _Symbol,
      UT_MAGIC));

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  for(int attempt = 1; attempt <= 3; attempt++)
  {
    ENUM_TGK_GRID_RESET_CYCLE_RESULT result = reset.RunCycle(outcome);
    Tests.AssertEqualInt(
      StringFormat("attempt %d is sent", attempt),
      (int)result,
      (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
    Tests.AssertEqualInt(
      StringFormat("attempt counter %d", attempt),
      outcome.close_attempts,
      attempt);
  }

  Tests.AssertEqualInt(
    "exactly three close requests",
    close_port.close_calls,
    3);

  // A fourth cycle must not send another request: the budget is exhausted and
  // the reset is terminal until an operator intervenes.
  ENUM_TGK_GRID_RESET_CYCLE_RESULT final_result = reset.RunCycle(outcome);
  Tests.AssertEqualInt(
    "exhausted budget errors",
    (int)final_result,
    (int)TGK_GRID_RESET_CYCLE_ERROR);
  Tests.AssertEqualString(
    "exhaustion stage",
    outcome.error_stage,
    "ATTEMPTS_EXHAUSTED");
  Tests.AssertEqualInt(
    "no fourth close request",
    close_port.close_calls,
    3);
  Tests.AssertEqualInt(
    "mapping retained after exhaustion",
    reducer.PositionCount(),
    1);

  Cleanup(storage);
  Tests.EndTest();
}

// Item 3: a documented non-retryable rejection is terminal immediately.
void RunNonRetryableRejection()
{
  Tests.BeginTest("Non-retryable close rejection is RESET_CLOSE_ERROR at once");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_INVALID_VOLUME;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR03"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR03",
      _Symbol,
      UT_MAGIC));

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "rejection is terminal",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_ERROR);
  Tests.AssertEqualString(
    "rejection stage names the retcode",
    outcome.error_stage,
    StringFormat("CLOSE_REJECTED_%u", TRADE_RETCODE_INVALID_VOLUME));
  Tests.AssertEqualInt(
    "exactly one close request",
    close_port.close_calls,
    1);

  STGKGridPositionOrchestrationRecord record;
  Tests.AssertTrue(
    "metadata readable",
    owner.GetRecord(UT_POSITION, StringFormat("%I64u", UT_POSITION_TICKET), record));
  Tests.AssertEqualInt(
    "one attempt recorded",
    record.close_attempts,
    1);
  Tests.AssertEqualInt(
    "close status is ERROR",
    (int)record.close_status,
    (int)TGK_GRID_RESET_CLOSE_ERROR);
  Tests.AssertEqualString(
    "retry record is bound to the reset key",
    record.close_reset_key,
    key);
  Tests.AssertEqualInt(
    "mapping retained",
    reducer.PositionCount(),
    1);

  // The terminal ERROR must remain terminal within the same process.
  reset.RunCycle(outcome);
  Tests.AssertEqualInt(
    "same-cycle follow-up sends no second close",
    close_port.close_calls,
    1);
  Tests.AssertEqualString(
    "same-cycle follow-up reports the stored error",
    outcome.error_stage,
    "CLOSE_ALREADY_IN_ERROR");

  // Reconstruct both the metadata owner and orchestrator from the same
  // backing store to model an EA restart. ERROR must still suppress a close.
  CTGKGridPositionOrchestrationMetadata restarted_owner;
  Tests.AssertTrue(
    "restarted metadata owner reloads",
    restarted_owner.Initialize(store));

  CTGKGridModeResetOrchestrator restarted;
  Tests.AssertTrue(
    "restarted orchestrator initializes",
    restarted.Initialize(
      reducer,
      close_port,
      &restarted_owner,
      storage,
      source,
      "UT_CR03",
      _Symbol,
      UT_MAGIC));
  restarted.RunCycle(outcome);
  Tests.AssertEqualInt(
    "restart does not resend the rejected close",
    close_port.close_calls,
    1);
  Tests.AssertEqualString(
    "restart reports the terminal error",
    outcome.error_stage,
    "CLOSE_ALREADY_IN_ERROR");
  Tests.AssertEqualInt(
    "mapping remains after restart",
    reducer.PositionCount(),
    1);

  Cleanup(storage);
  Tests.EndTest();
}

// Item 7: a durable PENDING reservation restored after a restart is never
// resent while the Position is still open.
void RunRestoredUnresolvedAttempt()
{
  Tests.BeginTest("Restored PENDING close reservation is never resent");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_DONE;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR04"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  // A reservation written by the previous process, bound to the reset key it
  // reserved under.
  STGKGridPositionOrchestrationRecord record;
  Tests.AssertTrue(
    "record initialized",
    owner.GetRecord(
      UT_POSITION,
      StringFormat("%I64u", UT_POSITION_TICKET),
      record));
  record.close_attempts = 1;
  record.close_status = TGK_GRID_RESET_CLOSE_PENDING;
  record.close_reset_key = "MR_SEEDED";
  Tests.AssertTrue("record stored", owner.StoreRecord(record));
  Tests.AssertTrue("record persisted", owner.Persist());

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR04",
      _Symbol,
      UT_MAGIC));
  Tests.AssertTrue(
    "restored reservation detected",
    reset.HasRestoredInFlight());

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "unresolved cycle",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_UNRESOLVED);
  Tests.AssertEqualString(
    "unresolved stage",
    outcome.error_stage,
    "IN_FLIGHT_UNRESOLVED");
  Tests.AssertEqualInt(
    "no close request was sent",
    close_port.close_calls,
    0);

  // A snapshot proving the Position is gone releases the hold and lets the
  // reconciliation commit the reason-free Full Close.
  source.RemovePosition(UT_POSITION);
  ENUM_TGK_GRID_RESET_CYCLE_RESULT released = reset.RunCycle(outcome);
  Tests.AssertEqualInt(
    "release leads to a committed reset",
    (int)released,
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertEqualInt(
    "no close request in the release cycle",
    close_port.close_calls,
    0);

  Cleanup(storage);
  Tests.EndTest();
}

// Item 6: metadata left by an earlier reset is never reused by a new one.
void RunStaleResetMetadata()
{
  Tests.BeginTest("Metadata from an earlier reset key is not reused");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_DONE;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR05"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  // IDLE (not PENDING) with a different reset key: the stale counter must not
  // be reinterpreted as this reset's progress, and no close may be sent.
  STGKGridPositionOrchestrationRecord record;
  Tests.AssertTrue(
    "record initialized",
    owner.GetRecord(
      UT_POSITION,
      StringFormat("%I64u", UT_POSITION_TICKET),
      record));
  record.close_attempts = 1;
  record.close_status = TGK_GRID_RESET_CLOSE_IDLE;
  record.close_reset_key = "MR_OLD_RESET";
  Tests.AssertTrue("record stored", owner.StoreRecord(record));
  Tests.AssertTrue("record persisted", owner.Persist());

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR05",
      _Symbol,
      UT_MAGIC));

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "stale metadata is unresolved",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_UNRESOLVED);
  Tests.AssertEqualString(
    "stale metadata stage",
    outcome.error_stage,
    "STALE_RESET_METADATA");
  Tests.AssertEqualInt(
    "no close request was sent",
    close_port.close_calls,
    0);
  Tests.AssertTrue(
    "stale record is not silently cleared",
    owner.GetRecord(
      UT_POSITION,
      StringFormat("%I64u", UT_POSITION_TICKET),
      record) &&
    record.close_reset_key == "MR_OLD_RESET" &&
    record.close_attempts == 1);

  Cleanup(storage);
  Tests.EndTest();
}

// Item 7: a partial close keeps the Mapping and retries in a later cycle.
void RunPartialCloseRetry()
{
  Tests.BeginTest("Partial close keeps the Mapping and retries next cycle");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_TIMEOUT;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR06"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR06",
      _Symbol,
      UT_MAGIC));

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "first attempt sent",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertEqualInt("one close request", close_port.close_calls, 1);

  // The broker partially filled: the Position still exists with half volume and
  // the Mapping must survive.
  double half = UnitLot() / 2.0;
  Tests.AssertTrue(
    "position volume reduced",
    source.SetVolume(UT_POSITION, half));

  Tests.AssertEqualInt(
    "second attempt sent after the partial close",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertEqualInt("second close request", close_port.close_calls, 2);
  Tests.AssertEqualInt(
    "attempt counter advanced",
    outcome.close_attempts,
    2);
  Tests.AssertEqualInt(
    "mapping still exists after a partial close",
    reducer.PositionCount(),
    1);

  Cleanup(storage);
  Tests.EndTest();
}

// Item 7: a proven Full Close clears the Mapping and commits the reset.
void RunFullCloseCommits()
{
  Tests.BeginTest("Proven Full Close clears the Mapping and commits");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeClosePort close_port;
  close_port.source = GetPointer(source);
  close_port.retcode = TRADE_RETCODE_DONE;

  Tests.AssertTrue(
    "canonical seeded",
    SeedAnchoredCanonical(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_CR07"));

  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      close_port,
      &owner,
      storage,
      source,
      "UT_CR07",
      _Symbol,
      UT_MAGIC));

  string key = "";
  string stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      UnitLot(),
      key,
      stage));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "close sent",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);

  // The close is only proven by a later complete/stable snapshot.
  Tests.AssertTrue(
    "position removed from the snapshot",
    source.RemovePosition(UT_POSITION));

  Tests.AssertEqualInt(
    "reset commits",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertEqualInt(
    "no mapping remains",
    reducer.PositionCount(),
    0);

  STGKGridPersistedConfigProjection anchorless;
  bool has_anchorless = false;
  Tests.AssertTrue(
    "anchorless projection",
    reducer.TryGetAnchorlessConfig(anchorless, has_anchorless));
  Tests.AssertTrue("anchorless exists", has_anchorless);
  Tests.AssertEqualInt(
    "mode committed",
    (int)anchorless.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualInt(
    "epoch advanced once",
    (int)anchorless.config_epoch,
    2);

  Cleanup(storage);
  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid Mode Reset / Close Safety");

  RunLegacyMetadataRecord();
  RunPendingResetMetadataRetention();
  RunRetryableAttemptsExhausted();
  RunNonRetryableRejection();
  RunRestoredUnresolvedAttempt();
  RunStaleResetMetadata();
  RunPartialCloseRetry();
  RunFullCloseCommits();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
