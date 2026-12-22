#property strict
#property version "1.00"
#property description "WP-06D Gap 3b integrated Reset/Mapping/TP orchestration tests; fake ports only, no trading."

// WP-06D Gap 3b.
//
// This suite drives the real production components together:
// - CTGKGridModeResetOrchestrator (close/commit half);
// - CTGKGridEntryMappingReducer and CTGKGridEntryMappingSnapshotStorage
//   (canonical Mapping state and the durable POSITION_CLOSED batch path);
// - CTGKGridOpenPositionAcquirer (fresh complete/stable snapshot);
// - CTGKGridPositionTpManager (the shared orchestration metadata owner and the
//   Reset-owned skip list).
//
// Only the external boundaries are fakes: the account Position/Trade port and
// the metadata file store. No Trade Request is ever sent and no MT5 test suite
// is run by this file.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>
#include <BotTrade/Grid/GridModeResetOrchestrator.mqh>

CTGKTestRunner Tests;

#define UT_MAGIC 710477
#define UT_FOREIGN_MAGIC 710478
#define UT_LOWER 3960.0
#define UT_UPPER 4040.0
#define UT_STEP 5.0
#define UT_ANCHOR 4000.0
#define UT_ORDER "900000001"
#define UT_POSITION "900000002"
#define UT_POSITION_TICKET 900000003
#define UT_LEVEL_INDEX 7
#define UT_LEVEL_PRICE 3995.0
#define UT_LEVEL_POSITION "900000102"
#define UT_LEVEL_TICKET 900000103
#define UT_FOREIGN_POSITION "900000202"
#define UT_FOREIGN_TICKET 900000203

// ---------------------------------------------------------------------------
// Fake execution port (initial entry only)
// ---------------------------------------------------------------------------

class CFakeEntryPort : public ITGKGridEntryExecutionPort
{
public:
  int send_count;

  CFakeEntryPort()
  {
    send_count = 0;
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
    result_retcode = TRADE_RETCODE_DONE;
    order_ticket_result = UT_ORDER;
    deal_ticket_result = "900000004";
    return true;
  }
};

// ---------------------------------------------------------------------------
// Scripted Position source
// ---------------------------------------------------------------------------

class CFakePositionSource : public CTGKGridOpenPositionSource
{
public:
  STGKGridOpenPositionRecord records[];
  ulong selected_ticket;
  ulong fail_read_ticket;
  bool flip_volume_on_read;
  bool flipped;

  CFakePositionSource()
  {
    selected_ticket = 0;
    fail_read_ticket = 0;
    flip_volume_on_read = false;
    flipped = false;
  }

  void Clear()
  {
    ArrayResize(records, 0);
  }

  void AddPosition(
    string position_identifier,
    ulong ticket,
    long magic_number,
    double volume,
    double price_open)
  {
    int index = ArraySize(records);
    ArrayResize(records, index + 1);
    records[index].position_identifier = position_identifier;
    records[index].ticket = ticket;
    records[index].symbol = _Symbol;
    records[index].magic_number = magic_number;
    records[index].volume = volume;
    records[index].price_open = price_open;
    records[index].stop_loss = 0.0;
    records[index].take_profit = 0.0;
  }

  int FindTicket(ulong ticket)
  {
    for(int index = 0; index < ArraySize(records); index++)
    {
      if(records[index].ticket == ticket)
        return index;
    }

    return -1;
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

  bool SetTakeProfit(ulong ticket, double take_profit)
  {
    int index = FindTicket(ticket);
    if(index < 0)
      return false;

    records[index].take_profit = take_profit;
    return true;
  }

  bool RemoveByTicket(ulong ticket)
  {
    int index = FindTicket(ticket);
    if(index < 0)
      return false;

    STGKGridOpenPositionRecord kept[];
    ArrayResize(kept, 0);
    for(int other = 0; other < ArraySize(records); other++)
    {
      if(other == index)
        continue;

      int kept_index = ArraySize(kept);
      ArrayResize(kept, kept_index + 1);
      kept[kept_index] = records[other];
    }

    int total = ArraySize(kept);
    ArrayResize(records, total);
    for(int other = 0; other < total; other++)
      records[other] = kept[other];
    return true;
  }

  bool HasTicket(ulong ticket)
  {
    return FindTicket(ticket) >= 0;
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
    record.stop_loss = 0.0;
    record.take_profit = 0.0;

    if(fail_read_ticket != 0 && selected_ticket == fail_read_ticket)
      return false;

    int index = FindTicket(selected_ticket);
    if(index < 0)
      return false;

    record = records[index];

    // Deliberately unstable evidence: consecutive scans disagree, so the
    // acquirer must retry and then reject the pair instead of accepting it.
    if(flip_volume_on_read)
    {
      flipped = !flipped;
      record.volume += flipped ? 0.01 : 0.0;
    }

    return true;
  }
};

// ---------------------------------------------------------------------------
// Fake Position/Trade port (TP modify + reset close)
// ---------------------------------------------------------------------------

class CFakeOperationsPort : public ITGKGridPositionOperationsPort
{
public:
  int modify_calls;
  int close_calls;
  int select_calls;
  uint modify_retcode;
  uint close_retcode;
  bool apply_take_profit;
  bool remove_on_close;
  ulong modified_tickets[];
  ulong closed_tickets[];
  CFakePositionSource *source;

  CFakeOperationsPort()
  {
    modify_calls = 0;
    close_calls = 0;
    select_calls = 0;
    modify_retcode = TRADE_RETCODE_DONE;
    close_retcode = TRADE_RETCODE_DONE;
    apply_take_profit = true;
    remove_on_close = true;
    source = NULL;
  }

  bool ClosedTicket(ulong ticket)
  {
    for(int index = 0; index < ArraySize(closed_tickets); index++)
    {
      if(closed_tickets[index] == ticket)
        return true;
    }

    return false;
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

  virtual bool ModifyTakeProfit(
    ulong ticket,
    double stop_loss,
    double take_profit,
    uint &result_retcode)
  {
    int index = ArraySize(modified_tickets);
    ArrayResize(modified_tickets, index + 1);
    modified_tickets[index] = ticket;
    modify_calls++;

    result_retcode = modify_retcode;
    if(result_retcode != TRADE_RETCODE_DONE)
      return false;

    if(apply_take_profit && CheckPointer(source) != POINTER_INVALID)
      source.SetTakeProfit(ticket, take_profit);

    return true;
  }

  virtual bool ClosePosition(ulong ticket, uint &result_retcode)
  {
    int index = ArraySize(closed_tickets);
    ArrayResize(closed_tickets, index + 1);
    closed_tickets[index] = ticket;
    close_calls++;

    result_retcode = close_retcode;
    if(result_retcode != TRADE_RETCODE_DONE)
      return false;

    if(remove_on_close && CheckPointer(source) != POINTER_INVALID)
      source.RemoveByTicket(ticket);

    return true;
  }
};

// ---------------------------------------------------------------------------
// Metadata store fakes (external persistence boundary)
// ---------------------------------------------------------------------------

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

class CFailingMetadataStore : public CTGKGridPositionMetadataStore
{
public:
  virtual bool Load(
    STGKGridPositionOrchestrationRecord &records[],
    bool &exists)
  {
    exists = true;
    ArrayResize(records, 0);
    return true;
  }

  virtual bool Save(STGKGridPositionOrchestrationRecord &records[])
  {
    return false;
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

bool AddAnchorDeal(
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

bool AddAnchorFinalization(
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

// Adds a second, genuinely mapped (not injected) owned Position through the
// same durable record sequence the Normal Entry runtime appends. `level_index`
// must reference a level that the canonical bootstrap left READY (for BUY,
// levels at/above the Anchor). Volume must equal the canonical Fixed Lot so the
// Mapping aggregate-volume check matches its finalization evidence.
bool AddLevelMapping(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id,
  int level_index,
  string position_identifier,
  ulong position_ticket,
  double price)
{
  double lot = UnitLot();
  string request_id = StringFormat("UT_LEVEL_REQ_%d", level_index);
  string order_ticket = StringFormat("%I64u", position_ticket + 1);
  string deal_ticket = StringFormat("%I64u", position_ticket + 2);
  string lot_text = LotText(lot);
  string price_text = PriceText(price);

  if(!AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
    StringFormat(
      "v1|%s|%s|%I64d|BUY|LEVEL|%d|%s|1|%s",
      request_id,
      _Symbol,
      UT_MAGIC,
      level_index,
      lot_text,
      instance_id)))
    return false;

  if(!AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
    StringFormat("v1|%s|DONE|%s|0", request_id, order_ticket)))
    return false;

  if(!AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
    StringFormat(
      "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|BUY|%s|%s|1700000000100",
      request_id,
      order_ticket,
      deal_ticket,
      position_identifier,
      _Symbol,
      UT_MAGIC,
      lot_text,
      price_text)))
    return false;

  if(!AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    StringFormat(
      "v1|ENTRY_ORDER_FINALIZED|%s|%s|FILLED|%s|1|%s|%s|FILLED|1700000000100",
      request_id,
      order_ticket,
      position_identifier,
      lot_text,
      price_text)))
    return false;

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
    StringFormat(
      "v1|%s|%s|%I64d|LEVEL|%d|%s|%I64u|%s|1|%s",
      request_id,
      _Symbol,
      UT_MAGIC,
      level_index,
      position_identifier,
      position_ticket,
      lot_text,
      instance_id));
}

// Establishes one committed anchored Grid (epoch 1, BUY, Anchor Mapping) via
// the real Initial Entry runtime and the real Snapshot Storage.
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
  source.AddPosition(
    UT_POSITION,
    UT_POSITION_TICKET,
    UT_MAGIC,
    UnitLot(),
    UT_ANCHOR);

  if(!AddAnchorDeal(storage, reducer, "900000010", UnitLot(), UT_ANCHOR))
    return false;
  if(!AddAnchorFinalization(storage, reducer, 1, UnitLot(), UT_ANCHOR))
    return false;

  return runtime.ProcessCycle(request, UT_ANCHOR, UT_ANCHOR + 0.5) ==
         TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED;
}

// Seeds the Anchor plus one additional mapped owned Position and a foreign
// Position that belongs to another Magic (never closed, never TP-modified).
bool SeedMultiPositionScenario(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridLevelRuntimeCoordinator &coordinator,
  CFakeEntryPort &entry_port,
  CFakePositionSource &source,
  string instance_id,
  bool include_foreign)
{
  if(!SeedAnchoredCanonical(
    storage,
    reducer,
    coordinator,
    entry_port,
    source,
    instance_id))
    return false;

  if(!AddLevelMapping(
    storage,
    reducer,
    instance_id,
    UT_LEVEL_INDEX,
    UT_LEVEL_POSITION,
    UT_LEVEL_TICKET,
    UT_LEVEL_PRICE))
    return false;

  if(reducer.PositionCount() != 2)
    return false;

  source.AddPosition(
    UT_LEVEL_POSITION,
    UT_LEVEL_TICKET,
    UT_MAGIC,
    UnitLot(),
    UT_LEVEL_PRICE);

  if(include_foreign)
  {
    source.AddPosition(
      UT_FOREIGN_POSITION,
      UT_FOREIGN_TICKET,
      UT_FOREIGN_MAGIC,
      UnitLot(),
      UT_LEVEL_PRICE);
  }

  return source.HasTicket(UT_POSITION_TICKET) &&
         source.HasTicket(UT_LEVEL_TICKET) &&
         source.HasTicket(UT_FOREIGN_TICKET) == include_foreign;
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

bool RequestSellReset(
  CTGKGridModeResetOrchestrator &reset,
  string &key)
{
  string stage = "";
  return reset.RequestReset(
    TGK_GRID_MODE_SELL,
    10.0,
    3900.0,
    4100.0,
    UnitLot(),
    key,
    stage);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

// Scenarios 1, 2, 3, 7 and 8 in one serialized run:
// - only owned mapped Positions are closed, the foreign Position is untouched;
// - a close request result never removes the Mapping;
// - partial evidence is absent (the Position is simply still open) so the
//   Mapping survives, and Full Close needs snapshot absence + the durable
//   reconciliation batch;
// - TP Manager and Reset Orchestrator share one metadata owner, and the TP
//   worker skips every Reset-owned Identifier in the same cycle;
// - with the foreign Position still open, the stable empty owned set proves
//   this instance flat (WP-05C Foreign Position flatness), so the reset commits
//   exactly once without ever touching the foreign Position.
void RunIntegratedMultiPositionReset()
{
  Tests.BeginTest("Integrated Reset/Mapping/TP cycle closes owned Positions only");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);
  // The broker outcome is scripted separately, so a DONE request result can
  // never be mistaken for closure evidence by the fixture itself.
  port.remove_on_close = false;

  Tests.AssertTrue(
    "canonical multi-position scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT01",
      true));

  CMemoryMetadataStore store;
  CTGKGridPositionTpManager tp;
  Tests.AssertTrue(
    "TP manager initialized",
    tp.Initialize(
      reducer,
      port,
      store,
      "UT_IT01",
      _Symbol,
      UT_MAGIC));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized with the TP manager's metadata owner",
    reset.Initialize(
      reducer,
      port,
      tp.Metadata(),
      storage,
      source,
      "UT_IT01",
      _Symbol,
      UT_MAGIC));

  // The TP worker protects both owned Positions before any reset exists.
  STGKGridProtectionCycleOutcome protection;
  Tests.AssertEqualInt(
    "initial TP cycle verifies both Positions",
    (int)tp.RunCycle(UT_ANCHOR - 1.0, UT_ANCHOR - 0.5, protection),
    (int)TGK_GRID_PROTECTION_CYCLE_VERIFIED);
  Tests.AssertEqualInt("two Positions mapped", protection.mapped_positions, 2);
  Tests.AssertEqualInt("two TP modifications", protection.modify_attempts, 2);
  Tests.AssertEqualInt(
    "anchor TP attempt recorded",
    tp.ProtectionAttempts(UT_POSITION),
    1);
  Tests.AssertEqualInt(
    "level TP attempt recorded",
    tp.ProtectionAttempts(UT_LEVEL_POSITION),
    1);

  string reset_key = "";
  Tests.AssertTrue("reset intent requested", RequestSellReset(reset, reset_key));
  Tests.AssertTrue("reset key recorded", reset_key != "");

  // CTO decision 11.6: the same cycle's Reset-owned Identifiers are skipped by
  // the TP worker, so no TP modification races the close.
  string reset_owned[];
  Tests.AssertTrue(
    "orchestrator exposes its owned Identifiers",
    reset.CopyMappedIdentifiers(reset_owned));
  Tests.AssertEqualInt("two Reset-owned Identifiers", ArraySize(reset_owned), 2);
  tp.SetResetOwnedIdentifiers(reset_owned);

  int modify_before = port.modify_calls;
  STGKGridProtectionCycleOutcome skipped;
  tp.RunCycle(UT_ANCHOR - 1.0, UT_ANCHOR - 0.5, skipped);
  Tests.AssertEqualInt(
    "no TP modification for a Reset-owned Identifier",
    port.modify_calls,
    modify_before);
  Tests.AssertEqualInt(
    "skipped cycle reports no modification attempt",
    skipped.modify_attempts,
    0);
  Tests.AssertEqualInt(
    "skipped cycle still counts both mappings",
    skipped.mapped_positions,
    2);
  tp.ClearResetOwnedIdentifiers();

  // Cycle 1: one close request, for the first mapped Identifier only.
  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "first close cycle sends one request",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertEqualInt("exactly one close request", port.close_calls, 1);
  Tests.AssertTrue(
    "the Anchor Position was closed first",
    port.ClosedTicket(UT_POSITION_TICKET));
  Tests.AssertFalse(
    "the foreign Position was never closed",
    port.ClosedTicket(UT_FOREIGN_TICKET));
  Tests.AssertEqualInt(
    "two owned Positions observed, foreign excluded",
    outcome.owned_positions,
    2);

  // The broker accepted the request but the Position is still in the snapshot:
  // the request result is not closure evidence, the Mapping must survive.
  Tests.AssertTrue(
    "the Position is still open after the close request",
    source.HasTicket(UT_POSITION_TICKET));
  Tests.AssertEqualInt(
    "close result alone leaves the Mapping",
    reducer.PositionCount(),
    2);

  STGKGridPositionOrchestrationRecord shared_record;
  CTGKGridPositionOrchestrationMetadata *shared_owner = tp.Metadata();
  Tests.AssertTrue("shared owner available", CheckPointer(shared_owner) != POINTER_INVALID);
  Tests.AssertTrue(
    "shared metadata readable",
    shared_owner.GetRecord(
      UT_POSITION,
      StringFormat("%I64u", UT_POSITION_TICKET),
      shared_record));
  Tests.AssertEqualInt(
    "close attempt recorded in the shared owner",
    shared_record.close_attempts,
    1);
  Tests.AssertEqualInt(
    "reset write did not clobber the TP attempt",
    shared_record.protection_attempts,
    1);
  Tests.AssertEqualInt(
    "reset write did not clobber the TP status",
    (int)shared_record.protection_status,
    (int)TGK_GRID_PROTECTION_VERIFIED);

  // A later complete/stable snapshot proves the Anchor is gone; the durable
  // reconciliation batch clears exactly that Mapping and the next Identifier is
  // closed in the same cycle.
  Tests.AssertTrue(
    "broker closed the Anchor Position",
    source.RemoveByTicket(UT_POSITION_TICKET));
  Tests.AssertEqualInt(
    "second cycle advances to the next Identifier",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertEqualInt("second close request", port.close_calls, 2);
  Tests.AssertTrue(
    "the level Position was closed second",
    port.ClosedTicket(UT_LEVEL_TICKET));
  Tests.AssertFalse(
    "foreign Position untouched in the second cycle",
    port.ClosedTicket(UT_FOREIGN_TICKET));
  Tests.AssertEqualInt(
    "only the level Mapping remains",
    reducer.PositionCount(),
    1);

  // The last owned Mapping is cleared by the durable reconciliation batch and
  // the stable empty owned set now proves this instance flat while the foreign
  // Position is still open, so the reset commits exactly once. The foreign
  // Position is never adopted, closed or otherwise touched.
  Tests.AssertTrue(
    "broker closed the level Position",
    source.RemoveByTicket(UT_LEVEL_TICKET));
  Tests.AssertEqualInt(
    "a foreign Position does not block the commit",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertEqualInt(
    "no close request in the commit cycle",
    port.close_calls,
    2);
  Tests.AssertEqualInt(
    "the last Mapping was cleared from snapshot evidence",
    reducer.PositionCount(),
    0);
  Tests.AssertTrue(
    "the foreign Position survives the reset",
    source.HasTicket(UT_FOREIGN_TICKET));
  Tests.AssertFalse(
    "the foreign Position was never closed",
    port.ClosedTicket(UT_FOREIGN_TICKET));

  bool has_pending = true;
  STGKGridPendingModeResetProjection pending;
  Tests.AssertTrue(
    "pending projection readable after the commit",
    reducer.TryGetPendingModeReset(has_pending, pending));
  Tests.AssertFalse("the committed reset is no longer pending", has_pending);

  STGKGridPersistedConfigProjection config;
  bool has_config = false;
  Tests.AssertTrue(
    "committed configuration readable",
    reducer.TryGetAnchorlessConfig(config, has_config));
  Tests.AssertTrue("committed anchorless configuration exists", has_config);
  Tests.AssertEqualInt(
    "Mode committed to the target mode",
    (int)config.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualLong("Epoch advanced once", config.config_epoch, 2);
  Tests.AssertEqualDouble(
    "new GridStep committed",
    config.grid_step,
    10.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Lower Bound committed",
    config.lower_bound,
    3900.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Upper Bound committed",
    config.upper_bound,
    4100.0,
    0.00000001);
  Tests.AssertFalse(
    "the anchored accessor rejects the post-reset configuration",
    reducer.TryGetPersistedConfig(config));

  Tests.AssertEqualInt(
    "an extra cycle is idle after the commit",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_IDLE);
  Tests.AssertEqualInt("never a third close request", port.close_calls, 2);
  Tests.AssertEqualInt("still no Mapping", reducer.PositionCount(), 0);

  Cleanup(storage);
  Tests.EndTest();
}

// Commit exactly once on a fully empty account (a second, independent shape of
// the same commit path): proves exactly-once commit, the committed
// configuration, and that a further cycle appends nothing.
void RunCommitExactlyOnceWithoutForeign()
{
  Tests.BeginTest("Mode Reset commits exactly once when the Instance is flat");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);
  port.remove_on_close = false;

  Tests.AssertTrue(
    "scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT06",
      false));

  CMemoryMetadataStore store;
  CTGKGridPositionTpManager tp;
  Tests.AssertTrue(
    "TP manager initialized",
    tp.Initialize(
      reducer,
      port,
      store,
      "UT_IT06",
      _Symbol,
      UT_MAGIC));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      port,
      tp.Metadata(),
      storage,
      source,
      "UT_IT06",
      _Symbol,
      UT_MAGIC));

  string reset_key = "";
  Tests.AssertTrue("reset requested", RequestSellReset(reset, reset_key));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "first close sent",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertTrue(
    "broker closed the Anchor Position",
    source.RemoveByTicket(UT_POSITION_TICKET));
  Tests.AssertEqualInt(
    "second close sent",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertTrue(
    "broker closed the level Position",
    source.RemoveByTicket(UT_LEVEL_TICKET));

  Tests.AssertEqualInt(
    "reset commits once both owned Mappings are proven flat",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertEqualInt(
    "no close request in the commit cycle",
    port.close_calls,
    2);
  Tests.AssertEqualInt("no Mapping remains", reducer.PositionCount(), 0);

  // A committed Mode Reset is anchorless: the anchored accessor must reject it
  // and the anchorless projection is the canonical view.
  STGKGridPersistedConfigProjection committed;
  bool has_committed = false;
  Tests.AssertTrue(
    "committed configuration readable",
    reducer.TryGetAnchorlessConfig(committed, has_committed));
  Tests.AssertTrue("committed anchorless configuration exists", has_committed);
  Tests.AssertEqualInt(
    "new mode committed",
    (int)committed.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualLong("epoch advanced once", committed.config_epoch, 2);
  Tests.AssertEqualDouble(
    "new GridStep committed",
    committed.grid_step,
    10.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Lower Bound committed",
    committed.lower_bound,
    3900.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Upper Bound committed",
    committed.upper_bound,
    4100.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "Fixed Lot unchanged",
    committed.fixed_lot,
    UnitLot(),
    0.00000001);

  STGKGridPersistedConfigProjection anchored_view;
  Tests.AssertFalse(
    "the anchored accessor rejects the post-reset configuration",
    reducer.TryGetPersistedConfig(anchored_view));

  // Idempotent commit: a further cycle appends nothing and does not advance the
  // epoch again.
  long sequence_before = 0;
  Tests.AssertTrue(
    "journal sequence readable",
    storage.NextSequence(sequence_before));
  Tests.AssertEqualInt(
    "an extra cycle is idle after the commit",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_IDLE);
  long sequence_after = 0;
  Tests.AssertTrue(
    "journal sequence still readable",
    storage.NextSequence(sequence_after));
  Tests.AssertEqualLong(
    "no duplicate commit or close event was appended",
    sequence_after,
    sequence_before);

  STGKGridPersistedConfigProjection after_extra;
  bool has_after_extra = false;
  Tests.AssertTrue(
    "configuration still readable",
    reducer.TryGetAnchorlessConfig(after_extra, has_after_extra));
  Tests.AssertTrue("anchorless configuration still exists", has_after_extra);
  Tests.AssertEqualLong("epoch still 2", after_extra.config_epoch, 2);

  Cleanup(storage);
  Tests.EndTest();
}

// Scenario: an incomplete snapshot scan and an unstable scan pair must both
// block the cycle before any close request, Mapping change or commit.
void RunIncompleteAndUnstableSnapshotBlocks()
{
  Tests.BeginTest("Incomplete or unstable snapshot blocks the reset cycle");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);

  Tests.AssertTrue(
    "scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT02",
      true));

  CMemoryMetadataStore store;
  CTGKGridModeResetOrchestrator reset;

  // The orchestrator requires a shared metadata owner.
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner initialized", owner.Initialize(store));
  Tests.AssertTrue(
    "orchestrator initialized with an owner",
    reset.Initialize(
      reducer,
      port,
      &owner,
      storage,
      source,
      "UT_IT02",
      _Symbol,
      UT_MAGIC));

  string reset_key = "";
  Tests.AssertTrue("reset requested", RequestSellReset(reset, reset_key));

  // A failed property read makes the whole account scan incomplete.
  source.fail_read_ticket = UT_LEVEL_TICKET;
  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "incomplete scan is INVALID",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_INVALID);
  Tests.AssertEqualString("incomplete scan stage", outcome.error_stage, "SNAPSHOT");
  Tests.AssertEqualInt("no close sent on incomplete scan", port.close_calls, 0);
  Tests.AssertEqualInt("no Mapping changed", reducer.PositionCount(), 2);

  // Consecutive scans disagree: the acquirer retries and then rejects.
  source.fail_read_ticket = 0;
  source.flip_volume_on_read = true;
  Tests.AssertEqualInt(
    "unstable scan pair is INVALID",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_INVALID);
  Tests.AssertEqualString("unstable scan stage", outcome.error_stage, "SNAPSHOT");
  Tests.AssertEqualInt("no close sent on unstable scan", port.close_calls, 0);
  source.flip_volume_on_read = false;

  bool has_pending = false;
  STGKGridPendingModeResetProjection pending;
  Tests.AssertTrue(
    "pending projection readable",
    reducer.TryGetPendingModeReset(has_pending, pending));
  Tests.AssertTrue("reset is still pending", has_pending);
  Tests.AssertEqualString("pending key unchanged", pending.reset_key, reset_key);
  STGKGridPersistedConfigProjection config;
  Tests.AssertTrue(
    "current configuration readable",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualInt(
    "mode was not committed",
    (int)config.mode,
    (int)TGK_GRID_MODE_BUY);
  Tests.AssertEqualLong("epoch was not advanced", config.config_epoch, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// Scenario: persistence failure of the retry reservation must stop the cycle
// before the close request, so no request ever uses non-durable state.
void RunMetadataPersistenceFailureSendsNoClose()
{
  Tests.BeginTest("Metadata persistence failure sends no close request");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);

  Tests.AssertTrue(
    "scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT03",
      true));

  CFailingMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner initialized", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      port,
      &owner,
      storage,
      source,
      "UT_IT03",
      _Symbol,
      UT_MAGIC));

  string reset_key = "";
  Tests.AssertTrue("reset requested", RequestSellReset(reset, reset_key));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "persistence failure is a reset error",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_ERROR);
  Tests.AssertEqualString(
    "failure stage is METADATA",
    outcome.error_stage,
    "METADATA");
  Tests.AssertEqualInt(
    "no close request used non-durable state",
    port.close_calls,
    0);
  Tests.AssertEqualInt("Mappings retained", reducer.PositionCount(), 2);

  bool has_pending = false;
  STGKGridPendingModeResetProjection pending;
  Tests.AssertTrue(
    "pending projection readable",
    reducer.TryGetPendingModeReset(has_pending, pending));
  Tests.AssertTrue("reset remains pending", has_pending);
  Tests.AssertEqualString("pending key unchanged", pending.reset_key, reset_key);

  Cleanup(storage);
  Tests.EndTest();
}

// Scenarios 4 and 5: the close attempt budget and the IN_FLIGHT reservation
// survive a restart; a restored unresolved reservation is never resent, and the
// attempt counter is not silently reset.
void RunRetryStateSurvivesRestart()
{
  Tests.BeginTest("Close attempt budget and reservation survive a restart");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);
  // The broker keeps the Position open after a DONE answer, so the reservation
  // stays unresolved across the restart.
  port.remove_on_close = false;

  Tests.AssertTrue(
    "scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT04",
      false));

  CMemoryMetadataStore store;
  CTGKGridPositionTpManager tp;
  Tests.AssertTrue(
    "TP manager initialized",
    tp.Initialize(
      reducer,
      port,
      store,
      "UT_IT04",
      _Symbol,
      UT_MAGIC));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      port,
      tp.Metadata(),
      storage,
      source,
      "UT_IT04",
      _Symbol,
      UT_MAGIC));

  string reset_key = "";
  Tests.AssertTrue("reset requested", RequestSellReset(reset, reset_key));

  STGKGridResetCycleOutcome outcome;
  Tests.AssertEqualInt(
    "first attempt sent",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
  Tests.AssertEqualInt("one close request", port.close_calls, 1);
  Tests.AssertEqualInt(
    "first attempt counted",
    outcome.close_attempts,
    1);

  // Restart: new metadata owner, new TP manager and new orchestrator read the
  // same durable store.
  CTGKGridPositionTpManager restarted_tp;
  Tests.AssertTrue(
    "restarted TP manager initialized",
    restarted_tp.Initialize(
      reducer,
      port,
      store,
      "UT_IT04",
      _Symbol,
      UT_MAGIC));

  CTGKGridModeResetOrchestrator restarted_reset;
  Tests.AssertTrue(
    "restarted orchestrator initialized",
    restarted_reset.Initialize(
      reducer,
      port,
      restarted_tp.Metadata(),
      storage,
      source,
      "UT_IT04",
      _Symbol,
      UT_MAGIC));
  Tests.AssertTrue(
    "restored IN_FLIGHT reservation detected",
    restarted_reset.HasRestoredInFlight());

  STGKGridResetCycleOutcome restarted_outcome;
  Tests.AssertEqualInt(
    "restored unresolved reservation is UNRESOLVED",
    (int)restarted_reset.RunCycle(restarted_outcome),
    (int)TGK_GRID_RESET_CYCLE_UNRESOLVED);
  Tests.AssertEqualString(
    "unresolved stage",
    restarted_outcome.error_stage,
    "IN_FLIGHT_UNRESOLVED");
  Tests.AssertEqualInt(
    "no duplicate close request after restart",
    port.close_calls,
    1);

  STGKGridPositionOrchestrationRecord restored_record;
  CTGKGridPositionOrchestrationMetadata *restored_owner =
    restarted_tp.Metadata();
  Tests.AssertTrue(
    "restored owner available",
    CheckPointer(restored_owner) != POINTER_INVALID);
  Tests.AssertTrue(
    "restored metadata readable",
    restored_owner.GetRecord(
      UT_POSITION,
      StringFormat("%I64u", UT_POSITION_TICKET),
      restored_record));
  Tests.AssertEqualInt(
    "attempt budget survived the restart",
    restored_record.close_attempts,
    1);
  Tests.AssertEqualInt(
    "reservation still bound to the reset key",
    (int)(restored_record.close_reset_key == reset_key),
    1);

  // The unresolved request belongs to the whole Instance, so only a snapshot
  // that proves every owned Position flat can release the hold. The reset then
  // commits from the reconciliation evidence without resending any close.
  Tests.AssertTrue(
    "anchor Position removed from the snapshot",
    source.RemoveByTicket(UT_POSITION_TICKET));
  Tests.AssertEqualInt(
    "a still-open owned Position keeps the hold",
    (int)restarted_reset.RunCycle(restarted_outcome),
    (int)TGK_GRID_RESET_CYCLE_UNRESOLVED);
  Tests.AssertEqualInt(
    "no close request while the outcome is unresolved",
    port.close_calls,
    1);

  Tests.AssertTrue(
    "level Position removed from the snapshot",
    source.RemoveByTicket(UT_LEVEL_TICKET));
  Tests.AssertEqualInt(
    "proven flat releases the hold and commits",
    (int)restarted_reset.RunCycle(restarted_outcome),
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertEqualInt(
    "never a resent close request",
    port.close_calls,
    1);
  Tests.AssertEqualInt(
    "both Mappings cleared from snapshot evidence",
    reducer.PositionCount(),
    0);
  Tests.AssertFalse(
    "no owned Position remains in the snapshot",
    source.HasTicket(UT_POSITION_TICKET) ||
    source.HasTicket(UT_LEVEL_TICKET));

  Cleanup(storage);
  Tests.EndTest();
}

// Scenario 6: exhausted retries enter RESET_CLOSE_ERROR, keep the pending reset
// target and every Mapping, and never commit new configuration.
void RunRetryExhaustionKeepsPendingAndMappings()
{
  Tests.BeginTest("Exhausted retries keep the pending reset and Mappings");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakeEntryPort entry_port;
  CFakePositionSource source;
  CFakeOperationsPort port;
  port.source = GetPointer(source);
  port.close_retcode = TRADE_RETCODE_TIMEOUT;

  Tests.AssertTrue(
    "scenario seeded",
    SeedMultiPositionScenario(
      storage,
      reducer,
      coordinator,
      entry_port,
      source,
      "UT_IT05",
      true));

  CMemoryMetadataStore store;
  CTGKGridPositionTpManager tp;
  Tests.AssertTrue(
    "TP manager initialized",
    tp.Initialize(
      reducer,
      port,
      store,
      "UT_IT05",
      _Symbol,
      UT_MAGIC));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      port,
      tp.Metadata(),
      storage,
      source,
      "UT_IT05",
      _Symbol,
      UT_MAGIC));

  string reset_key = "";
  Tests.AssertTrue("reset requested", RequestSellReset(reset, reset_key));

  STGKGridResetCycleOutcome outcome;
  for(int attempt = 1; attempt <= 3; attempt++)
  {
    Tests.AssertEqualInt(
      StringFormat("attempt %d is sent", attempt),
      (int)reset.RunCycle(outcome),
      (int)TGK_GRID_RESET_CYCLE_CLOSE_SENT);
    Tests.AssertEqualInt(
      StringFormat("attempt counter %d", attempt),
      outcome.close_attempts,
      attempt);
  }

  Tests.AssertEqualInt("three close requests", port.close_calls, 3);

  Tests.AssertEqualInt(
    "exhausted budget errors",
    (int)reset.RunCycle(outcome),
    (int)TGK_GRID_RESET_CYCLE_ERROR);
  Tests.AssertEqualString(
    "exhaustion stage",
    outcome.error_stage,
    "ATTEMPTS_EXHAUSTED");
  Tests.AssertEqualInt("no fourth close request", port.close_calls, 3);
  Tests.AssertEqualInt("all Mappings retained", reducer.PositionCount(), 2);
  Tests.AssertEqualInt(
    "the foreign Position was never closed",
    port.ClosedTicket(UT_FOREIGN_TICKET) ? 1 : 0,
    0);

  bool has_pending = false;
  STGKGridPendingModeResetProjection pending;
  Tests.AssertTrue(
    "pending projection readable",
    reducer.TryGetPendingModeReset(has_pending, pending));
  Tests.AssertTrue("pending reset retained", has_pending);
  Tests.AssertEqualString("pending key retained", pending.reset_key, reset_key);
  Tests.AssertEqualInt(
    "pending target mode retained",
    (int)pending.target_mode,
    (int)TGK_GRID_MODE_SELL);

  STGKGridPersistedConfigProjection config;
  Tests.AssertTrue(
    "current configuration readable",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualInt(
    "mode was not committed",
    (int)config.mode,
    (int)TGK_GRID_MODE_BUY);
  Tests.AssertEqualLong("epoch was not advanced", config.config_epoch, 1);

  Cleanup(storage);
  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid Mode Reset / Integrated TP + Mapping");

  RunIntegratedMultiPositionReset();
  RunCommitExactlyOnceWithoutForeign();
  RunIncompleteAndUnstableSnapshotBlocks();
  RunMetadataPersistenceFailureSendsNoClose();
  RunRetryStateSurvivesRestart();
  RunRetryExhaustionKeepsPendingAndMappings();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
