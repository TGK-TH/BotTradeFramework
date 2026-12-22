#property strict
#property version "1.00"
#property description "WP-06C.1 Initial Entry & Atomic Bootstrap tests; fake ports only, no trading."

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>

// WP-06C.1 unit tests. They exercise the real Reducer, the real Production
// Snapshot Storage envelope and the real Initial Entry runtime with fake
// execution and Position ports. No test sends a Trade Request, touches a real
// Position or runs in the Strategy Tester trading mode.

CTGKTestRunner Tests;

#define UT_MAGIC 710001
#define UT_LOWER 3960.0
#define UT_UPPER 4040.0
#define UT_STEP 5.0
#define UT_ANCHOR 4000.0
#define UT_ORDER "900000001"
#define UT_POSITION "900000002"
#define UT_POSITION_TICKET "900000003"

// Fake execution port. It records every request instead of sending one, and it
// deliberately fails both AppendRecord and NextSequence so any accidental
// dependency on the port's own storage writer is caught by the tests.
class CTGKGridInitialEntryFakePort : public ITGKGridEntryExecutionPort
{
public:
  int send_count;
  bool send_return;
  uint retcode;
  string order_ticket;
  string deal_ticket;
  bool last_is_buy;
  string last_symbol;
  double last_volume;
  string last_comment;
  int append_count;
  int next_sequence_count;

  CTGKGridInitialEntryFakePort()
  {
    send_count = 0;
    send_return = true;
    retcode = TRADE_RETCODE_DONE;
    order_ticket = UT_ORDER;
    deal_ticket = "900000004";
    last_is_buy = true;
    last_symbol = "";
    last_volume = 0.0;
    last_comment = "";
    append_count = 0;
    next_sequence_count = 0;
  }

  virtual bool NextSequence(long &sequence)
  {
    next_sequence_count++;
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
    last_is_buy = is_buy;
    last_symbol = symbol;
    last_volume = volume;
    last_comment = comment;
    result_retcode = retcode;
    order_ticket_result = order_ticket;
    deal_ticket_result = deal_ticket;
    return send_return;
  }
};

// Scripted read-only Position source. Every scan returns the same array, so the
// two-scan Stable acquisition accepts it. `unstable` alternates the reported
// account total so the pair can never be Stable.
class CTGKGridInitialEntryPositionSource : public CTGKGridOpenPositionSource
{
public:
  STGKGridOpenPositionRecord records[];
  ulong selected_ticket;
  bool unstable;
  int total_call_count;

  CTGKGridInitialEntryPositionSource()
  {
    selected_ticket = 0;
    unstable = false;
    total_call_count = 0;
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
    records[index].symbol = UnitSymbol();
    records[index].magic_number = UT_MAGIC;
    records[index].volume = volume;
    records[index].price_open = price_open;
  }

  virtual bool TotalPositions(int &total)
  {
    total_call_count++;
    if(unstable)
      total = (total_call_count % 2) == 0 ? 0 : 1;
    else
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

// The tests always run on the chart Symbol, so the real Symbol volume/tick
// constraints validate the same configuration the production EA captures.
string UnitSymbol()
{
  return _Symbol;
}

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

void SetBuyRequest(STGKGridInitialEntryRequest &request, double lot)
{
  request.mode = TGK_GRID_MODE_BUY;
  request.lower_bound = UT_LOWER;
  request.upper_bound = UT_UPPER;
  request.grid_step = UT_STEP;
  request.fixed_lot = lot;
}

string BuildIntentPayload(
  string request_id,
  string instance_id,
  ENUM_TGK_GRID_MODE mode,
  double lot,
  double lower_bound,
  double upper_bound,
  double grid_step)
{
  return StringFormat(
    "v4|ENTRY_INTENT|%s|%s|%I64d|%s|ANCHOR|-1|%s|0|%s|INITIAL_ENTRY|1700000000000|%s|%s|%s|%s",
    request_id,
    UnitSymbol(),
    UT_MAGIC,
    mode == TGK_GRID_MODE_BUY ? "BUY" : "SELL",
    LotText(lot),
    instance_id,
    PriceText(upper_bound),
    PriceText(lower_bound),
    PriceText(grid_step),
    LotText(lot));
}

string BuildDealPayload(
  string request_id,
  string order_ticket,
  string deal_ticket,
  string position_identifier,
  ENUM_TGK_GRID_MODE mode,
  double volume,
  double price)
{
  return StringFormat(
    "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|%s|%s|%s|1700000000000",
    request_id,
    order_ticket,
    deal_ticket,
    position_identifier,
    UnitSymbol(),
    UT_MAGIC,
    mode == TGK_GRID_MODE_BUY ? "BUY" : "SELL",
    PriceText(volume),
    PriceText(price));
}

string BuildFinalizationPayload(
  string request_id,
  string order_ticket,
  string status,
  string position_identifier,
  int deal_count,
  double aggregate_volume,
  double vwap,
  string order_state)
{
  return StringFormat(
    "v1|ENTRY_ORDER_FINALIZED|%s|%s|%s|%s|%d|%s|%s|%s|1700000000000",
    request_id,
    order_ticket,
    status,
    position_identifier,
    deal_count,
    PriceText(aggregate_volume),
    PriceText(vwap),
    order_state);
}

string BuildBootstrapPayload(
  string request_id,
  string instance_id,
  ENUM_TGK_GRID_MODE mode,
  double lot,
  double lower_bound,
  double upper_bound,
  double grid_step,
  double anchor,
  int level_count,
  string order_ticket,
  string position_identifier,
  string position_ticket,
  int deal_count,
  double aggregate_volume,
  double vwap)
{
  return StringFormat(
    "v1|INITIAL_BOOTSTRAP|%s|%s|%I64d|%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%d|%s|%s|1|%s",
    request_id,
    UnitSymbol(),
    UT_MAGIC,
    mode == TGK_GRID_MODE_BUY ? "BUY" : "SELL",
    PriceText(lower_bound),
    PriceText(upper_bound),
    PriceText(grid_step),
    LotText(lot),
    PriceText(anchor),
    level_count,
    order_ticket,
    position_identifier,
    position_ticket,
    deal_count,
    PriceText(aggregate_volume),
    PriceText(vwap),
    instance_id);
}

// Appends one record through the real Storage and applies it to the Reducer.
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

// Full fixture: real Storage/Reducer, fake port and scripted Position source.
bool BeginFixture(
  CTGKGridInitialEntryRuntime &runtime,
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridLevelRuntimeCoordinator &coordinator,
  CTGKGridInitialEntryFakePort &port,
  CTGKGridInitialEntryPositionSource &source,
  string instance_id)
{
  if(!storage.Initialize(UnitSymbol(), instance_id))
    return false;
  if(storage.RecoveryStatus() != TGK_GRID_MAPPING_STATUS_NORMAL)
    return false;
  if(!reducer.Initialize(UnitSymbol(), UT_MAGIC, instance_id))
    return false;
  if(!runtime.Initialize(
       storage,
       reducer,
       coordinator,
       source,
       port,
       instance_id,
       UnitSymbol(),
       UT_MAGIC))
    return false;
  return runtime.EnsurePreConfiguration();
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

// Current request-id of the one durable Initial attempt.
string InitialRequestId(CTGKGridEntryMappingReducer &reducer)
{
  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  if(!reducer.TryGetInitialIntentProjection(has_request, projection) ||
     !has_request)
    return "";
  return projection.request_id;
}

// Adds an accepted Initial Request with a positive exact Order Ticket.
bool AddAcceptedInitialRequest(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id,
  ENUM_TGK_GRID_MODE mode,
  double lot)
{
  long sequence = reducer.LastSequence() + 1;
  string request_id = StringFormat("%s-INIT-%I64d", instance_id, sequence);
  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
       BuildIntentPayload(
         request_id,
         instance_id,
         mode,
         lot,
         UT_LOWER,
         UT_UPPER,
         UT_STEP)))
    return false;

  string result_payload = StringFormat(
    "v1|%s|DONE|%s|%s",
    request_id,
    UT_ORDER,
    "900000004");
  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
    result_payload);
}

// Adds the finalized positive fill chain for the accepted Initial Request.
bool AddFinalizedFill(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string instance_id,
  ENUM_TGK_GRID_MODE mode,
  double lot,
  double first_price,
  double second_price,
  bool split_deals,
  double vwap,
  double aggregate_volume)
{
  string request_id = InitialRequestId(reducer);
  if(request_id == "")
    return false;

  double first_volume = split_deals ? lot / 2.0 : lot;
  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
       BuildDealPayload(
         request_id,
         UT_ORDER,
         "900000010",
         UT_POSITION,
         mode,
         first_volume,
         first_price)))
    return false;

  if(split_deals)
  {
    if(!AppendDurable(
         storage,
         reducer,
         TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
         BuildDealPayload(
           request_id,
           UT_ORDER,
           "900000011",
           UT_POSITION,
           mode,
           lot - first_volume,
           second_price)))
      return false;
  }

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    BuildFinalizationPayload(
      request_id,
      UT_ORDER,
      "FILLED",
      UT_POSITION,
      split_deals ? 2 : 1,
      aggregate_volume,
      vwap,
      "FILLED"));
}

int CountRecordsOfType(
  CTGKGridEntryMappingSnapshotStorage &storage,
  ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type)
{
  string snapshot_payload = "";
  long checkpoint = 0;
  STGKGridMappingJournalRecord records[];
  int record_count = 0;
  long next_sequence = 0;
  if(!storage.Replay(
       snapshot_payload,
       checkpoint,
       records,
       record_count,
       next_sequence))
    return -1;

  int matching = 0;
  for(int index = 0; index < record_count; index++)
  {
    if(records[index].record_type == record_type)
      matching++;
  }
  return matching;
}

// C-01: an executable quote outside the inclusive Bounds sends nothing.
void RunC01OutsideBoundsSendsNothing()
{
  Tests.BeginTest("C-01 Initial quote outside Bounds sends no request");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C01");
  Tests.AssertTrue("fixture is ready", ready);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, UT_LOWER - 5.0, UT_LOWER - 4.0);
  Tests.AssertEqualInt(
    "status stays IDLE",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_IDLE);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Tests.AssertEqualInt(
    "no Initial Intent was appended",
    reducer.RequestCount(),
    0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-02: a BUY and a SELL quote inside Bounds each persist one typed Intent and
// send exactly one request.
void RunC02InsideBoundsSendsOnce()
{
  Tests.BeginTest("C-02 Initial BUY/SELL inside Bounds sends one request");
  ENUM_TGK_GRID_MODE modes[2] = {TGK_GRID_MODE_BUY, TGK_GRID_MODE_SELL};
  string instance_ids[2] = {"UT_C02_B", "UT_C02_S"};

  for(int index = 0; index < 2; index++)
  {
    CTGKGridInitialEntryRuntime runtime;
    CTGKGridEntryMappingSnapshotStorage storage;
    CTGKGridEntryMappingReducer reducer;
    CTGKGridLevelRuntimeCoordinator coordinator;
    CTGKGridInitialEntryFakePort port;
    CTGKGridInitialEntryPositionSource source;
    STGKGridInitialEntryRequest request;
    SetBuyRequest(request, UnitLot());
    request.mode = modes[index];

    bool ready = BeginFixture(
      runtime,
      storage,
      reducer,
      coordinator,
      port,
      source,
      instance_ids[index]);
    ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
      runtime.ProcessCycle(request, 4000.0, 4000.5);
    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    bool projected = reducer.TryGetInitialIntentProjection(
      has_request,
      projection);

    Tests.AssertTrue("fixture is ready", ready);
    Tests.AssertEqualInt(
      "request is unresolved after the send",
      (int)status,
      (int)TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
    Tests.AssertEqualInt("exactly one trade request", port.send_count, 1);
    Tests.AssertEqualInt(
      "direction matches the Mode",
      port.last_is_buy ? 0 : 1,
      modes[index] == TGK_GRID_MODE_BUY ? 0 : 1);
    Tests.AssertTrue("typed Intent projection is readable", projected);
    Tests.AssertTrue("typed Initial Intent exists", has_request);
    Tests.AssertTrue(
      "Intent carries the captured configuration",
      projection.has_config);
    Tests.AssertEqualDouble(
      "captured upper bound",
      projection.upper_bound,
      UT_UPPER,
      0.00000001);
    Tests.AssertEqualDouble(
      "captured lower bound",
      projection.lower_bound,
      UT_LOWER,
      0.00000001);
    Tests.AssertEqualDouble(
      "captured grid step",
      projection.grid_step,
      UT_STEP,
      0.00000001);
    Tests.AssertEqualDouble(
      "captured Fixed Lot",
      projection.fixed_lot,
      UnitLot(),
      0.00000001);
    Tests.AssertTrue(
      "Intent is durable before the request",
      projection.has_execution_result);
    Tests.AssertFalse(
      "no canonical configuration exists",
      reducer.HasCanonicalConfig());
    Cleanup(storage);
  }
  Tests.EndTest();
}

// C-03: a failed Intent append never sends a Trade Request.
void RunC03IntentAppendFailureSendsNothing()
{
  Tests.BeginTest("C-03 failed Initial Intent append sends no request");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C03");
  runtime.SetIntentAppendFailureForTest(true);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt(
    "append failure blocks the attempt",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_BLOCKED);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Tests.AssertEqualInt(
    "no durable Initial Intent exists",
    reducer.RequestCount(),
    0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-04: an accepted request without fill evidence stays unresolved and never
// repeats the request.
void RunC04AcceptedWithoutEvidence()
{
  Tests.BeginTest("C-04 accepted request stays unresolved and suppresses duplicates");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  bool has_anchor_mapping = true;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C04");
  runtime.ProcessCycle(request, 4000.0, 4000.5);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt(
    "accepted request stays unresolved",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("only one trade request", port.send_count, 1);
  Tests.AssertFalse(
    "no canonical configuration was created",
    reducer.HasCanonicalConfig());
  Tests.AssertEqualInt("no Position Mapping", reducer.PositionCount(), 0);
  // Before the canonical configuration exists the mapping query must fail
  // closed instead of answering from an unconfigured Reducer.
  Tests.AssertFalse(
    "Anchor mapping query fails closed before the canonical config",
    reducer.TryGetPositionMapping(true, -1, has_anchor_mapping));
  Tests.AssertFalse("no Anchor mapping exists", has_anchor_mapping);
  Cleanup(storage);
  Tests.EndTest();
}

// C-05: a finalized Initial NO_FILL is durably cleared by record 8 and only
// then may a new attempt start.
void RunC05NoFillResolution()
{
  Tests.BeginTest("C-05 finalized Initial NO_FILL requires durable record 8");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  bool has_anchor_mapping = true;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C05") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C05",
      TGK_GRID_MODE_BUY,
      UnitLot());
  string request_id = InitialRequestId(reducer);
  bool finalized = ready &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(
        request_id,
        UT_ORDER,
        "NO_FILL",
        "-",
        0,
        0.0,
        0.0,
        "CANCELED"));

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS pending = runtime.Classify();
  Tests.AssertTrue("fixture and finalization are ready", finalized);
  Tests.AssertEqualInt(
    "finalized no-fill is pending resolution",
    (int)pending,
    (int)TGK_GRID_INITIAL_ENTRY_RESOLUTION_PENDING);
  Tests.AssertFalse(
    "no canonical configuration before record 8",
    reducer.HasCanonicalConfig());

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS resolved =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  Tests.AssertEqualInt(
    "durable record 8 clears the attempt",
    (int)resolved,
    (int)TGK_GRID_INITIAL_ENTRY_NO_FILL_RESOLVED);
  Tests.AssertEqualInt(
    "record 8 exists exactly once",
    CountRecordsOfType(
      storage,
      TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED),
    1);
  Tests.AssertEqualInt(
    "the Initial attempt was cleared",
    reducer.RequestCount(),
    0);
  Tests.AssertEqualInt("no trade request was repeated", port.send_count, 0);
  Tests.AssertFalse(
    "no canonical configuration was created",
    reducer.HasCanonicalConfig());
  // Before the canonical configuration exists the mapping query must fail
  // closed instead of answering from an unconfigured Reducer.
  Tests.AssertFalse(
    "Anchor mapping query fails closed before the canonical config",
    reducer.TryGetPositionMapping(true, -1, has_anchor_mapping));
  Tests.AssertFalse("no Anchor mapping exists", has_anchor_mapping);
  Cleanup(storage);
  Tests.EndTest();
}

// C-06 / C-12 / C-36: the actual fill price becomes the Anchor and one atomic
// Bootstrap publishes config, Anchor, geometry, Mapping and ACTIVE.
void RunC06BootstrapFromActualFill()
{
  Tests.BeginTest("C-06/C-12/C-36 atomic Bootstrap uses the actual fill Anchor");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  STGKGridPersistedConfigProjection config;
  ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_READY;
  bool has_anchor_mapping = false;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C06") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C06",
      TGK_GRID_MODE_BUY,
      UnitLot());
  // The request quote was 4000.5 but the Deal filled at 4000.0.
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C06",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertEqualInt(
    "Bootstrap commits and hydrates",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "canonical configuration exists",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualDouble(
    "Anchor is the actual Deal VWAP",
    config.anchor_price,
    UT_ANCHOR,
    0.00000001);
  Tests.AssertEqualLong("Config Epoch becomes 1", config.config_epoch, 1);
  Tests.AssertEqualDouble("captured Grid Step", config.grid_step, UT_STEP, 0.00000001);
  Tests.AssertEqualDouble(
    "captured Lower Bound",
    config.lower_bound,
    UT_LOWER,
    0.00000001);
  Tests.AssertEqualDouble(
    "captured Upper Bound",
    config.upper_bound,
    UT_UPPER,
    0.00000001);
  Tests.AssertTrue("canonical Fixed Lot is published", config.has_fixed_lot);
  Tests.AssertEqualString(
    "Fixed Lot is an Initial BootStrap origin",
    config.fixed_lot_migration_key,
    "-");
  Tests.AssertEqualInt("one Anchor Position Mapping", reducer.PositionCount(), 1);
  Tests.AssertTrue(
    "Anchor mapping query is healthy",
    reducer.TryGetPositionMapping(true, -1, has_anchor_mapping));
  Tests.AssertTrue("Anchor is mapped", has_anchor_mapping);
  Tests.AssertTrue("Anchor state is queryable", reducer.TryGetAnchorState(anchor_state));
  Tests.AssertEqualInt(
    "Anchor is ACTIVE",
    (int)anchor_state,
    (int)TGK_GRID_LEVEL_ACTIVE);
  double first_level_price = 0.0;
  double out_of_range_price = 0.0;
  Tests.AssertTrue(
    "Coordinator geometry comes from the canonical projection",
    coordinator.GetLevelPrice(0, first_level_price));
  Tests.AssertEqualDouble(
    "first canonical Level price",
    first_level_price,
    UT_ANCHOR - UT_STEP * 8.0,
    0.00000001);
  Tests.AssertFalse(
    "no Level exists beyond the canonical count",
    coordinator.GetLevelPrice(
      config.persisted_level_count - 1,
      out_of_range_price));
  Tests.AssertEqualDouble(
    "Coordinator Anchor price",
    coordinator.AnchorPrice(),
    UT_ANCHOR,
    0.00000001);
  Tests.AssertTrue(
    "Bootstrap leaves reconciliation pending",
    coordinator.IsReconciliationPending());
  Tests.AssertEqualInt(
    "record 9 exists exactly once",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    1);
  Cleanup(storage);
  Tests.EndTest();
}

// C-07: several partial Deals for one Position Identifier produce a weighted
// VWAP Anchor and the aggregate volume.
void RunC07PartialDealsVwap()
{
  Tests.BeginTest("C-07 partial Deals use volume-weighted VWAP");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  STGKGridPersistedConfigProjection config;

  double lot = UnitLot();
  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C07") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C07",
      TGK_GRID_MODE_BUY,
      lot);
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C07",
      TGK_GRID_MODE_BUY,
      lot,
      UT_ANCHOR - 1.0,
      UT_ANCHOR + 1.0,
      true,
      UT_ANCHOR,
      lot);
  source.AddPosition(UT_POSITION, 900000003, lot, UT_ANCHOR);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture with two partial Deals is ready", filled);
  Tests.AssertEqualInt(
    "Bootstrap succeeds",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "canonical configuration exists",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualDouble(
    "Anchor is the weighted VWAP",
    config.anchor_price,
    UT_ANCHOR,
    0.00000001);
  Tests.AssertEqualInt(
    "one Position Mapping for the aggregate fill",
    reducer.PositionCount(),
    1);
  Tests.AssertEqualDouble(
    "mapped volume is the aggregate Deal volume",
    reducer.PositionVolumeAt(0),
    lot,
    0.00000001);
  Cleanup(storage);
  Tests.EndTest();
}

// C-08: more than one owned Position fails closed with no Bootstrap.
void RunC08MultiplePositionsFailClosed()
{
  Tests.BeginTest("C-08 more than one owned Position blocks the Bootstrap");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C08") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C08",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C08",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);
  source.AddPosition("900000099", 900000098, UnitLot(), UT_ANCHOR);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertEqualInt(
    "multiple Position Identifiers fail closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertFalse(
    "no canonical configuration was published",
    reducer.HasCanonicalConfig());
  Tests.AssertEqualInt("no Position Mapping", reducer.PositionCount(), 0);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-09: an unstable or incomplete Position snapshot never authorizes a Bootstrap.
void RunC09UnstableSnapshot()
{
  Tests.BeginTest("C-09 unstable Position snapshot keeps the gate closed");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C09") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C09",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C09",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);
  source.unstable = true;

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertEqualInt(
    "unstable snapshot fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertFalse(
    "no canonical configuration was published",
    reducer.HasCanonicalConfig());
  Tests.AssertEqualInt(
    "record 9 was never appended",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-10: a Bootstrap append failure publishes nothing at all.
void RunC10BootstrapAppendFailure()
{
  Tests.BeginTest("C-10 failed Bootstrap append publishes no partial state");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C10") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C10",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C10",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);
  runtime.SetBootstrapAppendFailureForTest(true);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertEqualInt(
    "append failure fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertFalse(
    "no canonical configuration was published",
    reducer.HasCanonicalConfig());
  Tests.AssertEqualInt("no Position Mapping", reducer.PositionCount(), 0);
  Tests.AssertEqualInt(
    "record 9 was never appended",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-11 / C-13 / C-37: a durable record 9 with a failed publication is rebuilt
// by replay exactly once and never appended again.
void RunC11ReplayAfterDurableBootstrap()
{
  Tests.BeginTest("C-11/C-13 durable Bootstrap replays once with no second record");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  STGKGridPersistedConfigProjection config;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C11") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C11",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C11",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  string request_id = InitialRequestId(reducer);
  int lower_level_count = 0;
  int upper_level_count = 0;
  int level_count = 0;
  bool counted = TGKGridComputeLevelCounts(
    UT_LOWER,
    UT_UPPER,
    UT_ANCHOR,
    UT_STEP,
    lower_level_count,
    upper_level_count,
    level_count);

  // The durable append succeeded but its in-memory publication did not: the
  // record exists only in the Journal at this point.
  bool appended = filled && counted &&
    storage.Append(
      TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP,
      BuildBootstrapPayload(
        request_id,
        "UT_C11",
        TGK_GRID_MODE_BUY,
        UnitLot(),
        UT_LOWER,
        UT_UPPER,
        UT_STEP,
        UT_ANCHOR,
        level_count,
        UT_ORDER,
        UT_POSITION,
        UT_POSITION_TICKET,
        1,
        UnitLot(),
        UT_ANCHOR));

  // A fresh Restore replays the one committed record.
  CTGKGridEntryMappingReducer replay_reducer;
  bool reinitialized = replay_reducer.Initialize(UnitSymbol(), UT_MAGIC, "UT_C11");
  string snapshot_payload = "";
  long checkpoint = 0;
  STGKGridMappingJournalRecord records[];
  int record_count = 0;
  long next_sequence = 0;
  bool replayed = appended && reinitialized &&
    storage.Replay(
      snapshot_payload,
      checkpoint,
      records,
      record_count,
      next_sequence) &&
    replay_reducer.RestoreSnapshot(snapshot_payload, checkpoint) &&
    replay_reducer.Replay(records, record_count);

  Tests.AssertTrue("fixture and durable record are ready", appended);
  Tests.AssertTrue("replay rebuilds the canonical state", replayed);
  Tests.AssertTrue(
    "replayed configuration is canonical",
    replay_reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualDouble(
    "replayed Anchor",
    config.anchor_price,
    UT_ANCHOR,
    0.00000001);
  Tests.AssertEqualLong("replayed Config Epoch", config.config_epoch, 1);
  Tests.AssertEqualInt(
    "replayed Anchor mapping",
    replay_reducer.PositionCount(),
    1);
  Tests.AssertEqualInt(
    "record 9 exists exactly once",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    1);

  // A later cycle must not append a second Bootstrap.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  Tests.AssertEqualInt(
    "no second Bootstrap is appended",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    1);
  Tests.AssertFalse(
    "the retry does not become an unresolved new request",
    status == TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  Cleanup(storage);
  Tests.EndTest();
}

// C-23 / C-27 / C-33 / C-48 / C-24: restore classification of a pending Intent.
void RunC23RestorePendingIntent()
{
  Tests.BeginTest("C-23/C-27/C-33/C-48 restore uses the captured configuration");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  STGKGridInitialEntryRequest changed;
  SetBuyRequest(request, UnitLot());
  changed.mode = TGK_GRID_MODE_SELL;
  changed.lower_bound = 3900.0;
  changed.upper_bound = 4100.0;
  changed.grid_step = 10.0;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C23") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C23",
      TGK_GRID_MODE_BUY,
      UnitLot());

  // A fresh runtime restores the accepted, still unresolved Intent.
  CTGKGridInitialEntryRuntime restored_runtime;
  bool restored = ready &&
    restored_runtime.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      port,
      "UT_C23",
      UnitSymbol(),
      UT_MAGIC) &&
    restored_runtime.Restore() ==
      TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED;

  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  bool projected = reducer.TryGetInitialIntentProjection(has_request, projection);

  Tests.AssertTrue("accepted Intent restores as unresolved", restored);
  Tests.AssertTrue("captured configuration is projected", projected);
  Tests.AssertTrue("captured configuration exists", has_request);
  Tests.AssertEqualDouble(
    "captured Bounds are unchanged",
    projection.lower_bound,
    UT_LOWER,
    0.00000001);
  Tests.AssertEqualString(
    "captured Mode is unchanged",
    projection.mode,
    "BUY");

  // Current Inputs that differ must not mutate the in-flight Request nor send.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    restored_runtime.ProcessCycle(changed, 4000.0, 4000.5);
  bool reprojected = reducer.TryGetInitialIntentProjection(has_request, projection);
  Tests.AssertEqualInt(
    "restored unresolved Intent only waits for evidence",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("no duplicate trade request", port.send_count, 0);
  Tests.AssertTrue("projection is still readable", reprojected);
  Tests.AssertEqualDouble(
    "in-flight captured Bounds win over current Inputs",
    projection.lower_bound,
    UT_LOWER,
    0.00000001);
  Tests.AssertEqualString(
    "in-flight captured Mode wins over current Inputs",
    projection.mode,
    "BUY");
  Cleanup(storage);
  Tests.EndTest();
}

// C-48: an Intent without a durable Execution Result is an ambiguous dispatch.
void RunC48AmbiguousDispatch()
{
  Tests.BeginTest("C-48 Intent without a durable Execution Result never resubmits");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C48");
  string request_id = "UT_C48-INIT-1";
  bool appended = ready &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      BuildIntentPayload(
        request_id,
        "UT_C48",
        TGK_GRID_MODE_BUY,
        UnitLot(),
        UT_LOWER,
        UT_UPPER,
        UT_STEP));

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status = runtime.Classify();
  Tests.AssertTrue("Intent without a result is durable", appended);
  Tests.AssertEqualInt(
    "ambiguous dispatch fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS cycle =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  Tests.AssertEqualInt(
    "no automatic resubmission",
    (int)cycle,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-25 / C-34 / C-35: after a durable record 8 a new attempt captures the
// then-current Inputs, and replay applies record 8 exactly once.
void RunC25NoFillRetryCapturesNewInputs()
{
  Tests.BeginTest("C-25/C-34/C-35 retry after record 8 captures current Inputs");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  STGKGridInitialEntryRequest changed;
  SetBuyRequest(request, UnitLot());
  SetBuyRequest(changed, UnitLot());
  changed.mode = TGK_GRID_MODE_BUY;
  changed.lower_bound = 3900.0;
  changed.upper_bound = 4200.0;
  changed.grid_step = 10.0;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C25") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C25",
      TGK_GRID_MODE_BUY,
      UnitLot());
  string request_id = InitialRequestId(reducer);
  bool finalized = ready &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(
        request_id,
        UT_ORDER,
        "NO_FILL",
        "-",
        0,
        0.0,
        0.0,
        "CANCELED"));
  runtime.ProcessCycle(request, 4000.0, 4000.5);

  // A new attempt may now capture the then-current validated Inputs.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(changed, 4000.0, 4000.5);
  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  bool projected = reducer.TryGetInitialIntentProjection(has_request, projection);

  Tests.AssertTrue("no-fill finalization is durable", finalized);
  Tests.AssertEqualInt(
    "new attempt is unresolved",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("exactly one new trade request", port.send_count, 1);
  Tests.AssertTrue("new Intent projection is readable", projected);
  Tests.AssertTrue("new Intent exists", has_request);
  Tests.AssertEqualDouble(
    "new Intent captured the new Lower Bound",
    projection.lower_bound,
    3900.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Intent captured the new Upper Bound",
    projection.upper_bound,
    4200.0,
    0.00000001);
  Tests.AssertEqualDouble(
    "new Intent captured the new Grid Step",
    projection.grid_step,
    10.0,
    0.00000001);
  Tests.AssertEqualInt(
    "record 8 exists exactly once",
    CountRecordsOfType(
      storage,
      TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED),
    1);
  Cleanup(storage);
  Tests.EndTest();
}

// C-26: a fill after Inputs changed still bootstraps the captured configuration.
void RunC26BootstrapUsesCapturedConfig()
{
  Tests.BeginTest("C-26 Bootstrap uses captured config, not changed Inputs");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest changed;
  SetBuyRequest(changed, UnitLot());
  changed.mode = TGK_GRID_MODE_SELL;
  changed.lower_bound = 3900.0;
  changed.upper_bound = 4200.0;
  changed.grid_step = 10.0;
  STGKGridPersistedConfigProjection config;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C26") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C26",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C26",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(changed, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertEqualInt(
    "Bootstrap succeeds with changed current Inputs",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "canonical configuration exists",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualDouble(
    "captured Grid Step wins",
    config.grid_step,
    UT_STEP,
    0.00000001);
  Tests.AssertEqualDouble(
    "captured Upper Bound wins",
    config.upper_bound,
    UT_UPPER,
    0.00000001);
  Tests.AssertEqualInt(
    "captured Mode wins",
    (int)config.mode,
    (int)TGK_GRID_MODE_BUY);
  Cleanup(storage);
  Tests.EndTest();
}

// C-29: malformed, conflicting and unsupported Initial Intents fail closed.
void RunC29MalformedIntent()
{
  Tests.BeginTest("C-29 malformed or unsupported Initial Intent is rejected");
  CTGKGridEntryMappingReducer reducer;
  STGKGridMappingJournalRecord records[];
  STGKGridMappingJournalRecord intent;
  bool initialized = reducer.Initialize(UnitSymbol(), UT_MAGIC, "UT_C29");
  Tests.AssertTrue("reducer initializes", initialized);

  string lot_text = LotText(UnitLot());
  string double_lot_text = LotText(UnitLot() * 2.0);
  string payloads[4];
  payloads[0] = StringFormat(
    "v9|ENTRY_INTENT|REQ|%s|710001|BUY|ANCHOR|-1|%s|0|UT_C29|INITIAL_ENTRY|1700000000000|4040|3960|5|%s",
    UnitSymbol(),
    lot_text,
    lot_text);
  payloads[1] = StringFormat(
    "v4|ENTRY_INTENT|REQ|%s|710001|BUY|ANCHOR|-1|%s|0|UT_C29|INITIAL_ENTRY|1700000000000|4040|3960|5|%s",
    UnitSymbol(),
    double_lot_text,
    lot_text);
  payloads[2] = StringFormat(
    "v4|ENTRY_INTENT|REQ|%s|710001|BUY|ANCHOR|-1|%s|1|UT_C29|INITIAL_ENTRY|1700000000000|4040|3960|5|%s",
    UnitSymbol(),
    lot_text,
    lot_text);
  payloads[3] = StringFormat(
    "v4|ENTRY_INTENT|REQ|%s|710001|BUY|ANCHOR|-1|%s|0|UT_C29|INITIAL_ENTRY|1700000000000|4040|4100|5|%s",
    UnitSymbol(),
    lot_text,
    lot_text);

  for(int index = 0; index < 4; index++)
  {
    CTGKGridEntryMappingReducer local;
    local.Initialize(UnitSymbol(), UT_MAGIC, "UT_C29");
    ArrayResize(records, 1);
    records[0].sequence = 1;
    records[0].record_type = TGK_GRID_MAPPING_RECORD_ENTRY_INTENT;
    records[0].payload = payloads[index];
    Tests.AssertFalse(
      StringFormat("schema/payload variant %d is rejected", index),
      local.Replay(records, 1));
    Tests.AssertEqualInt(
      StringFormat("variant %d leaves no Request", index),
      local.RequestCount(),
      0);
  }
  Tests.EndTest();
}

// C-30: a Bootstrap record whose configuration differs from the originating
// Intent is rejected with no partial publication.
void RunC30BootstrapConfigMismatch()
{
  Tests.BeginTest("C-30 Bootstrap config mismatch publishes nothing");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  bool ready = BeginFixture(
                 runtime,
                 storage,
                 reducer,
                 coordinator,
                 port,
                 source,
                 "UT_C30") &&
               AddAcceptedInitialRequest(
                 storage,
                 reducer,
                 "UT_C30",
                 TGK_GRID_MODE_BUY,
                 UnitLot());
  string request_id = InitialRequestId(reducer);
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C30",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  int lower_level_count = 0;
  int upper_level_count = 0;
  int level_count = 0;
  TGKGridComputeLevelCounts(
    UT_LOWER,
    UT_UPPER,
    UT_ANCHOR,
    UT_STEP,
    lower_level_count,
    upper_level_count,
    level_count);

  // The record claims a different Grid Step than the captured Intent.
  CTGKGridEntryMappingReducer local;
  local.Initialize(UnitSymbol(), UT_MAGIC, "UT_C30");
  string snapshot_payload = "";
  long checkpoint = 0;
  STGKGridMappingJournalRecord records[];
  int record_count = 0;
  long next_sequence = 0;
  bool restored = filled &&
    storage.Replay(
      snapshot_payload,
      checkpoint,
      records,
      record_count,
      next_sequence) &&
    local.RestoreSnapshot(snapshot_payload, checkpoint) &&
    local.Replay(records, record_count);
  long sequence = local.LastSequence() + 1;
  ArrayResize(records, 1);
  records[0].sequence = sequence;
  records[0].record_type = TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP;
  records[0].payload = BuildBootstrapPayload(
    request_id,
    "UT_C30",
    TGK_GRID_MODE_BUY,
    UnitLot(),
    UT_LOWER,
    UT_UPPER,
    UT_STEP + 1.0,
    UT_ANCHOR,
    level_count,
    UT_ORDER,
    UT_POSITION,
    UT_POSITION_TICKET,
    1,
    UnitLot(),
    UT_ANCHOR);

  Tests.AssertTrue("fixture and fill evidence are ready", restored);
  Tests.AssertFalse(
    "mismatched Bootstrap is rejected",
    local.Replay(records, 1));
  Tests.AssertFalse(
    "no canonical configuration was published",
    local.HasCanonicalConfig());
  Tests.AssertEqualInt("no Position Mapping", local.PositionCount(), 0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-31 / C-32: the empty pre-configuration Snapshot is committed at sequence 0
// and restores as a valid empty instance.
void RunC31EmptyPreConfiguration()
{
  Tests.BeginTest("C-31/C-32 empty pre-configuration Snapshot restores as empty");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C31");
  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("Storage has a committed manifest", storage.HasCommittedState());
  Tests.AssertEqualLong("checkpoint sequence is zero", storage.CheckpointSequence(), 0);
  Tests.AssertEqualInt(
    "no durable record exists yet",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_ENTRY_INTENT),
    0);
  Tests.AssertEqualLong("Reducer sequence is zero", reducer.LastSequence(), 0);
  Tests.AssertEqualLong("Reducer Config Epoch is zero", reducer.ConfigEpoch(), 0);

  CTGKGridInitialEntryRuntime restored_runtime;
  bool restored = restored_runtime.Initialize(
    storage,
    reducer,
    coordinator,
    source,
    port,
    "UT_C31",
    UnitSymbol(),
    UT_MAGIC) &&
    restored_runtime.Restore() == TGK_GRID_INITIAL_ENTRY_IDLE;
  Tests.AssertTrue("empty pre-configuration restores as IDLE", restored);
  Cleanup(storage);
  Tests.EndTest();
}

// C-49: an actual fill outside the captured Bounds is a Recovery Error.
void RunC49FillOutsideBounds()
{
  Tests.BeginTest("C-49 out-of-Bounds fill is a Recovery Error with no promotion");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  double slipped_price = UT_UPPER + 5.0;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C49") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C49",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C49",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      slipped_price,
      0.0,
      false,
      slipped_price,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), slipped_price);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  STGKGridPersistedConfigProjection config;

  Tests.AssertTrue("fixture and slipped fill are ready", filled);
  Tests.AssertEqualInt(
    "slipped fill fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertFalse(
    "no Anchor or geometry was published",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualInt("no Position Mapping", reducer.PositionCount(), 0);
  Tests.AssertEqualInt(
    "record 9 was never appended",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    0);
  bool has_request = false;
  STGKGridInitialIntentProjection projection;
  bool projected = reducer.TryGetInitialIntentProjection(has_request, projection);
  Tests.AssertTrue("captured Intent evidence is preserved", projected);
  Tests.AssertTrue("captured Intent still exists", has_request);
  Tests.AssertEqualDouble(
    "captured Upper Bound was not shifted",
    projection.upper_bound,
    UT_UPPER,
    0.00000001);
  Tests.AssertEqualDouble(
    "captured Lower Bound was not shifted",
    projection.lower_bound,
    UT_LOWER,
    0.00000001);
  Tests.AssertEqualInt("no compensating trade was sent", port.send_count, 0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-45 / C-46: schema 1 files stay readable, and records 8/9 are refused inside
// a schema 1 envelope.
void RunC45SchemaOneCompatibility()
{
  Tests.BeginTest("C-45/C-46 schema 1 replay and record-type limits");
  CTGKGridEntryMappingSnapshotStorage storage;
  Tests.AssertTrue("storage initializes", storage.Initialize(UnitSymbol(), "UT_C45"));
  Tests.AssertEqualLong(
    "new writes use envelope schema 2",
    storage.WriteEnvelopeSchemaForTest(),
    TGK_GRID_MAPPING_SNAPSHOT_SCHEMA_VERSION);

  storage.SetWriteEnvelopeSchemaForTest(
    TGK_GRID_MAPPING_SNAPSHOT_LEGACY_SCHEMA_VERSION);
  Tests.AssertEqualLong(
    "test seam selects envelope schema 1",
    storage.WriteEnvelopeSchemaForTest(),
    TGK_GRID_MAPPING_SNAPSHOT_LEGACY_SCHEMA_VERSION);

  CTGKGridEntryMappingReducer reducer;
  bool ready = reducer.Initialize(UnitSymbol(), UT_MAGIC, "UT_C45");
  string empty_payload = "";
  bool exported = ready && reducer.ExportSnapshot(empty_payload);
  bool bootstrapped = exported && storage.Bootstrap(empty_payload, 0);
  Tests.AssertTrue("schema 1 store bootstraps", bootstrapped);

  // A legacy envelope must refuse both WP-06C.1 records.
  bool type8_refused = !storage.Append(
    TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED,
    "v1|INITIAL_ENTRY_RESOLVED|REQ|900000001");
  bool type9_refused = !storage.Append(
    TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP,
    "v1|INITIAL_BOOTSTRAP|REQ");
  Tests.AssertTrue("schema 1 refuses record 8", type8_refused);
  Tests.AssertTrue("schema 1 refuses record 9", type9_refused);
  Tests.AssertFalse(
    "schema 1 gate rejects record 8",
    TGKGridMappingRecordTypeAllowedInSnapshotSchema(
      1,
      (int)TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED));
  Tests.AssertFalse(
    "schema 1 gate rejects record 9",
    TGKGridMappingRecordTypeAllowedInSnapshotSchema(
      1,
      (int)TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP));
  Tests.AssertTrue(
    "schema 2 gate accepts record 8",
    TGKGridMappingRecordTypeAllowedInSnapshotSchema(
      2,
      (int)TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED));
  Tests.AssertTrue(
    "schema 2 gate accepts record 9",
    TGKGridMappingRecordTypeAllowedInSnapshotSchema(
      2,
      (int)TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP));

  // A fresh Storage of the same instance reads the schema 1 file set.
  CTGKGridEntryMappingSnapshotStorage reopened;
  bool reopened_ok = reopened.Initialize(UnitSymbol(), "UT_C45") &&
                     reopened.RecoveryStatus() ==
                       TGK_GRID_MAPPING_STATUS_NORMAL &&
                     reopened.HasCommittedState();
  string snapshot_payload = "";
  long checkpoint = 0;
  STGKGridMappingJournalRecord records[];
  int record_count = 0;
  long next_sequence = 0;
  bool replayed = reopened_ok &&
    reopened.Replay(
      snapshot_payload,
      checkpoint,
      records,
      record_count,
      next_sequence);
  CTGKGridEntryMappingReducer replay_reducer;
  bool restored = replayed &&
    replay_reducer.Initialize(UnitSymbol(), UT_MAGIC, "UT_C45") &&
    replay_reducer.RestoreSnapshot(snapshot_payload, checkpoint) &&
    replay_reducer.Replay(records, record_count);
  Tests.AssertTrue("schema 1 files replay with the current code", restored);
  Tests.AssertEqualLong("replayed Config Epoch is zero", replay_reducer.ConfigEpoch(), 0);
  Cleanup(storage);
  Cleanup(reopened);
  Tests.EndTest();
}

// C-34 / C-35: a failed record 8 append keeps the attempt pending.
void RunC34NoFillResolutionFailure()
{
  Tests.BeginTest("C-34/C-35 failed record 8 append keeps the attempt pending");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C34") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C34",
      TGK_GRID_MODE_BUY,
      UnitLot());
  string request_id = InitialRequestId(reducer);
  bool finalized = ready &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(
        request_id,
        UT_ORDER,
        "NO_FILL",
        "-",
        0,
        0.0,
        0.0,
        "CANCELED"));
  runtime.Classify();
  runtime.SetNoFillAppendFailureForTest(true);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("no-fill finalization is durable", finalized);
  Tests.AssertEqualInt(
    "append failure fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "record 8 was never appended",
    CountRecordsOfType(
      storage,
      TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED),
    0);
  Tests.AssertEqualInt(
    "the attempt is still durable evidence",
    reducer.RequestCount(),
    1);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Cleanup(storage);
  Tests.EndTest();
}

// C-28: the Stable Position snapshot must expose an average open price that
// agrees with the Deal VWAP inside one Symbol tick.
void RunC28PriceOpenMismatch()
{
  Tests.BeginTest("C-28 POSITION_PRICE_OPEN must match the Deal VWAP in one tick");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());
  double tick_size = SymbolInfoDouble(UnitSymbol(), SYMBOL_TRADE_TICK_SIZE);
  double mismatched_price = UT_ANCHOR + tick_size * 10.0;
  double matched_price = UT_ANCHOR + tick_size * 0.4;

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_C28") &&
    AddAcceptedInitialRequest(
      storage,
      reducer,
      "UT_C28",
      TGK_GRID_MODE_BUY,
      UnitLot());
  bool filled = ready &&
    AddFinalizedFill(
      storage,
      reducer,
      "UT_C28",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), mismatched_price);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertTrue(
    "the Symbol exposes a positive tick size",
    MathIsValidNumber(tick_size) && tick_size > 0.0);
  Tests.AssertEqualInt(
    "a mismatched average open price fails closed",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertFalse(
    "no canonical configuration was published",
    reducer.HasCanonicalConfig());
  Tests.AssertEqualInt(
    "record 9 was never appended",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    0);

  // The same evidence inside half a tick is accepted, so the tick comparison is
  // the reason the mismatched case failed above.
  CTGKGridInitialEntryRuntime matched_runtime;
  CTGKGridEntryMappingSnapshotStorage matched_storage;
  CTGKGridEntryMappingReducer matched_reducer;
  CTGKGridLevelRuntimeCoordinator matched_coordinator;
  CTGKGridInitialEntryFakePort matched_port;
  CTGKGridInitialEntryPositionSource matched_source;
  bool matched_ready = matched_storage.Initialize(UnitSymbol(), "UT_C28B") &&
                       matched_reducer.Initialize(
                         UnitSymbol(),
                         UT_MAGIC,
                         "UT_C28B") &&
                       matched_runtime.Initialize(
                         matched_storage,
                         matched_reducer,
                         matched_coordinator,
                         matched_source,
                         matched_port,
                         "UT_C28B",
                         UnitSymbol(),
                         UT_MAGIC) &&
                       matched_runtime.EnsurePreConfiguration() &&
                       AddAcceptedInitialRequest(
                         matched_storage,
                         matched_reducer,
                         "UT_C28B",
                         TGK_GRID_MODE_BUY,
                         UnitLot());
  bool matched_filled = matched_ready &&
    AddFinalizedFill(
      matched_storage,
      matched_reducer,
      "UT_C28B",
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  matched_source.AddPosition(UT_POSITION, 900000003, UnitLot(), matched_price);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS matched_status =
    matched_runtime.ProcessCycle(request, 4000.0, 4000.5);
  STGKGridPersistedConfigProjection matched_config;

  Tests.AssertTrue("matched fixture is ready", matched_filled);
  Tests.AssertEqualInt(
    "a price inside half a tick is accepted",
    (int)matched_status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "the matched fixture published the canonical config",
    matched_reducer.TryGetPersistedConfig(matched_config));
  Cleanup(matched_storage);
  Cleanup(storage);
  Tests.EndTest();
}

// CR-01: a WP-06B Deal worker Recovery Error must close the Initial Entry path
// before any cycle, even when the executable quote is inside Bounds.
void RunCR01DealRecoveryBlocksInitialEntry()
{
  Tests.BeginTest("CR-01 Deal recovery error sends no Initial Request");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    "UT_CR01");
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS blocked =
    runtime.EnterRecoveryError();
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS repeated =
    runtime.ProcessCycle(request, 4000.0, 4000.5);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt(
    "Deal recovery closes the Initial Entry runtime",
    (int)blocked,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertTrue("recovery is required", runtime.IsRecoveryRequired());
  Tests.AssertEqualInt(
    "the cycle stays in RECOVERY_ERROR",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "the next cycle stays Fail Closed",
    (int)repeated,
    (int)TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("no trade request was sent", port.send_count, 0);
  Tests.AssertEqualInt(
    "no Initial Intent was published",
    reducer.RequestCount(),
    0);
  Tests.AssertEqualInt(
    "no Initial Intent record is durable",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_ENTRY_INTENT),
    0);
  Cleanup(storage);
  Tests.EndTest();
}

// CR-03: near an integer step boundary the Reducer must use the same count rule
// as the runtime/Engine, otherwise a valid atomic Bootstrap would be rejected.
void RunCR03NearBoundaryLevelCounts()
{
  Tests.BeginTest("CR-03 near-boundary Level counts use the canonical rule");
  CTGKGridInitialEntryRuntime runtime;
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridInitialEntryFakePort port;
  CTGKGridInitialEntryPositionSource source;
  STGKGridInitialEntryRequest request;
  SetBuyRequest(request, UnitLot());

  // (4000 - 3500.00000005) / 100 = 4.9999999995 steps: only the canonical
  // relative epsilon rounds this to the five-step Level the geometry uses.
  double boundary_lower = 3500.00000005;
  double boundary_upper = 4500.0;
  double boundary_step = 100.0;
  string instance_id = "UT_CR03";

  bool ready = BeginFixture(
    runtime,
    storage,
    reducer,
    coordinator,
    port,
    source,
    instance_id);
  string request_id = StringFormat(
    "%s-INIT-%I64d",
    instance_id,
    reducer.LastSequence() + 1);
  bool accepted = ready &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      BuildIntentPayload(
        request_id,
        instance_id,
        TGK_GRID_MODE_BUY,
        UnitLot(),
        boundary_lower,
        boundary_upper,
        boundary_step)) &&
    AppendDurable(
      storage,
      reducer,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      StringFormat(
        "v1|%s|DONE|%s|%s",
        request_id,
        UT_ORDER,
        "900000004"));
  bool filled = accepted &&
    AddFinalizedFill(
      storage,
      reducer,
      instance_id,
      TGK_GRID_MODE_BUY,
      UnitLot(),
      UT_ANCHOR,
      0.0,
      false,
      UT_ANCHOR,
      UnitLot());
  source.AddPosition(UT_POSITION, 900000003, UnitLot(), UT_ANCHOR);

  int lower_count = 0;
  int upper_count = 0;
  int expected_level_count = 0;
  bool counted = TGKGridComputeLevelCounts(
    boundary_lower,
    boundary_upper,
    UT_ANCHOR,
    boundary_step,
    lower_count,
    upper_count,
    expected_level_count);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    runtime.ProcessCycle(request, 4000.0, 4000.5);
  STGKGridPersistedConfigProjection config;

  Tests.AssertTrue("fixture and fill evidence are ready", filled);
  Tests.AssertTrue("the canonical helper counts the boundary", counted);
  Tests.AssertEqualInt(
    "boundary lower count follows the canonical rule",
    lower_count,
    5);
  Tests.AssertEqualInt(
    "boundary total Level count",
    expected_level_count,
    11);
  Tests.AssertEqualInt(
    "atomic Bootstrap is accepted at the boundary",
    (int)status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "canonical configuration exists",
    reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualLong(
    "persisted Level count matches the canonical rule",
    config.persisted_level_count,
    expected_level_count);
  Tests.AssertEqualInt(
    "record 9 exists exactly once",
    CountRecordsOfType(storage, TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP),
    1);
  Cleanup(storage);
  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("WP-06C.1 Initial Entry & Atomic Bootstrap");
  RunC01OutsideBoundsSendsNothing();
  RunC02InsideBoundsSendsOnce();
  RunC03IntentAppendFailureSendsNothing();
  RunC04AcceptedWithoutEvidence();
  RunC05NoFillResolution();
  RunC06BootstrapFromActualFill();
  RunC07PartialDealsVwap();
  RunC08MultiplePositionsFailClosed();
  RunC09UnstableSnapshot();
  RunC10BootstrapAppendFailure();
  RunC11ReplayAfterDurableBootstrap();
  RunC23RestorePendingIntent();
  RunC25NoFillRetryCapturesNewInputs();
  RunC26BootstrapUsesCapturedConfig();
  RunC29MalformedIntent();
  RunC30BootstrapConfigMismatch();
  RunC31EmptyPreConfiguration();
  RunC34NoFillResolutionFailure();
  RunC45SchemaOneCompatibility();
  RunC48AmbiguousDispatch();
  RunC28PriceOpenMismatch();
  RunC49FillOutsideBounds();
  RunCR01DealRecoveryBlocksInitialEntry();
  RunCR03NearBoundaryLevelCounts();
  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick() {}
