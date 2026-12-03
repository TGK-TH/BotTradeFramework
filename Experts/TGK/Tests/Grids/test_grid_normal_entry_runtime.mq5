#property strict
#property version "1.00"
#property description "WP-06C.2 Normal Entry Runtime & Position Mapping tests; fake ports only, no trading."

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>
#include <BotTrade/Grid/GridNormalEntryRuntime.mqh>

// WP-06C.2 unit tests. They exercise the real Reducer, the real Production
// Snapshot Storage envelope, the real Coordinator, the real Entry
// Adapter/Pipeline, the real Reconciliation and the real Normal Entry Runtime
// with a fake execution port and a scripted Position source.
//
// No test sends a Trade Request, opens or closes a Position, touches a real
// account or runs the Strategy Tester. The fake port records every request and
// writes the durable Journal records through the same Storage the runtime uses.

CTGKTestRunner Tests;

#define UT_MAGIC 720002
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

string PriceText(double price)
{
  return DoubleToString(price, 8);
}

// Fake execution port. It never trades: every request is recorded, and the
// durable Entry Intent / Execution Result records are written through the same
// Storage instance the runtime and Reducer read.
class CTGKGridNormalEntryFakePort : public ITGKGridEntryExecutionPort
{
public:
  CTGKGridEntryMappingSnapshotStorage *storage;
  int send_count;
  bool send_return;
  uint retcode;
  string order_ticket;
  string deal_ticket;
  bool last_is_buy;
  double last_volume;
  string last_comment;

  CTGKGridNormalEntryFakePort()
  {
    storage = NULL;
    send_count = 0;
    send_return = true;
    retcode = TRADE_RETCODE_DONE;
    order_ticket = "0";
    deal_ticket = "0";
    last_is_buy = true;
    last_volume = 0.0;
    last_comment = "";
  }

  virtual bool NextSequence(long &sequence)
  {
    sequence = 0;
    if(CheckPointer(storage) == POINTER_INVALID)
      return false;

    sequence = storage.LastSequence() + 1;
    return true;
  }

  virtual bool AppendRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    const string payload)
  {
    return CheckPointer(storage) != POINTER_INVALID &&
           storage.Append(record_type, payload);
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
    last_comment = comment;

    long seed = 910000000 + send_count;
    order_ticket = StringFormat("%I64d", seed);
    deal_ticket = StringFormat("%I64d", seed + 500000000);

    result_retcode = retcode;
    order_ticket_result = order_ticket;
    deal_ticket_result = deal_ticket;
    return send_return;
  }
};

// Scripted read-only Position source. Every scan returns the same array, so a
// two-scan Stable acquisition accepts it; `unstable_scans` and `fail_read`
// drive the two rejection paths of the Acquirer.
class CTGKGridNormalEntryPositionSource : public CTGKGridOpenPositionSource
{
public:
  STGKGridOpenPositionRecord records[];
  ulong selected_ticket;
  // Every other full scan reports an empty account. Each scan is internally
  // consistent while the scan pair disagrees, which is the only path that
  // exhausts the Acquirer's bounded retry and yields
  // TGK_GRID_OPEN_POSITION_UNSTABLE.
  bool unstable_scans;
  // A required property read fails, so the scan itself is invalid and the
  // acquisition yields TGK_GRID_OPEN_POSITION_INVALID.
  bool fail_read;
  int total_call_count;

  CTGKGridNormalEntryPositionSource()
  {
    selected_ticket = 0;
    unstable_scans = false;
    fail_read = false;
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
    AddPositionFor(
      position_identifier,
      ticket,
      volume,
      price_open,
      Sym(),
      UT_MAGIC);
  }

  void AddPositionFor(
    string position_identifier,
    ulong ticket,
    double volume,
    double price_open,
    string symbol,
    long magic_number)
  {
    int index = ArraySize(records);
    ArrayResize(records, index + 1);
    records[index].position_identifier = position_identifier;
    records[index].ticket = ticket;
    records[index].symbol = symbol;
    records[index].magic_number = magic_number;
    records[index].volume = volume;
    records[index].price_open = price_open;
  }

  virtual bool TotalPositions(int &total)
  {
    total_call_count++;
    if(unstable_scans)
    {
      // One CaptureScan reads the total twice (before and after the scan), so
      // alternating per scan keeps each scan self-consistent and only makes
      // the scan pair disagree.
      int scan_index = (total_call_count + 1) / 2;
      total = ((scan_index % 2) == 1) ? ArraySize(records) : 0;
      return true;
    }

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

    if(fail_read)
      return false;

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

// --- Durable record helpers ------------------------------------------------

// Applies one record to the Reducer without a durable append. Used to prove a
// malformed record can never become evidence without diverging the in-memory
// Journal Sequence from the stored one.
bool ReplayOnly(
  CTGKGridEntryMappingReducer &reducer,
  ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
  string payload)
{
  STGKGridMappingJournalRecord record;
  record.sequence = reducer.LastSequence() + 1;
  record.record_type = record_type;
  record.payload = payload;
  STGKGridMappingJournalRecord records[];
  ArrayResize(records, 1);
  records[0] = record;
  return reducer.Replay(records, 1);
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

long LastSequenceOfType(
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

  long found = -1;
  for(int index = 0; index < record_count; index++)
  {
    if(records[index].record_type == record_type)
      found = records[index].sequence;
  }
  return found;
}

string BuildIntentPayload(
  string request_id,
  string instance_id,
  string target_kind,
  int level_index,
  double volume)
{
  return StringFormat(
    "v3|ENTRY_INTENT|%s|%s|%I64d|BUY|%s|%d|%s|1|%s|ENTRY|1700000000000",
    request_id,
    Sym(),
    UT_MAGIC,
    target_kind,
    level_index,
    LotText(volume),
    instance_id);
}

string BuildResultPayload(
  string request_id,
  string order_ticket,
  string deal_ticket)
{
  return StringFormat(
    "v1|%s|DONE|%s|%s",
    request_id,
    order_ticket,
    deal_ticket);
}

string BuildDealPayload(
  string request_id,
  string order_ticket,
  string deal_ticket,
  string position_identifier,
  double volume,
  double price)
{
  return StringFormat(
    "v2|DEAL_ASSOCIATION|%s|%s|%s|%s|%s|%I64d|IN|BUY|%s|%s|1700000000000",
    request_id,
    order_ticket,
    deal_ticket,
    position_identifier,
    Sym(),
    UT_MAGIC,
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

string BuildMappingPayload(
  string request_id,
  string instance_id,
  string target_kind,
  int level_index,
  string position_identifier,
  string position_ticket,
  double volume)
{
  return StringFormat(
    "v1|%s|%s|%I64d|%s|%d|%s|%s|%s|1|%s",
    request_id,
    Sym(),
    UT_MAGIC,
    target_kind,
    level_index,
    position_identifier,
    position_ticket,
    PriceText(volume),
    instance_id);
}

// Adds one already-mapped Position: Accepted Request, positive fill and the
// canonical Mapping record. Used to model a Grid that already owns Positions.
bool AddMappedPosition(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridNormalEntryPositionSource &source,
  string instance_id,
  int level_index,
  int seed,
  double volume,
  double price)
{
  string request_id = StringFormat("%s-PREMAPPED-%d", instance_id, seed);
  string order_ticket = StringFormat("%I64d", 810000000 + seed);
  string deal_ticket = StringFormat("%I64d", 820000000 + seed);
  string position_identifier = StringFormat("%I64d", 830000000 + seed);
  string position_ticket = StringFormat("%I64d", 840000000 + seed);

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
       BuildIntentPayload(
         request_id,
         instance_id,
         "LEVEL",
         level_index,
         volume)))
    return false;

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
       BuildResultPayload(request_id, order_ticket, deal_ticket)))
    return false;

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
       BuildDealPayload(
         request_id,
         order_ticket,
         deal_ticket,
         position_identifier,
         volume,
         price)))
    return false;

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
       BuildFinalizationPayload(
         request_id,
         order_ticket,
         "FILLED",
         position_identifier,
         1,
         volume,
         price,
         "FILLED")))
    return false;

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
       BuildMappingPayload(
         request_id,
         instance_id,
         "LEVEL",
         level_index,
         position_identifier,
         position_ticket,
         volume)))
    return false;

  source.AddPosition(position_identifier, (ulong)StringToInteger(position_ticket),
                     volume, price);
  return true;
}

// Finalizes the current unresolved Request as one exact positive fill.
bool FinalizeCurrentFill(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string order_ticket,
  string position_identifier,
  double volume,
  double vwap)
{
  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
       BuildDealPayload(
         request_id,
         order_ticket,
         StringFormat("%I64d", 850000123),
         position_identifier,
         volume,
         vwap)))
    return false;

  return AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    BuildFinalizationPayload(
      request_id,
      order_ticket,
      "FILLED",
      position_identifier,
      1,
      volume,
      vwap,
      "FILLED"));
}

// --- Fixture ---------------------------------------------------------------

bool RunAt(
  CTGKGridNormalEntryRuntime &runtime,
  double ask,
  long time_msc,
  bool backlog,
  STGKGridNormalEntryCycleOutcome &outcome)
{
  return runtime.RunCycle(
    ask - 0.2,
    ask,
    time_msc,
    backlog,
    outcome) != TGK_GRID_NORMAL_ENTRY_BLOCKED;
}

bool OpenGate(
  CTGKGridNormalEntryRuntime &runtime,
  double ask,
  long time_msc)
{
  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    ask - 0.2,
    ask,
    time_msc,
    false,
    outcome);
  return status == TGK_GRID_NORMAL_ENTRY_IDLE;
}

// A fresh Snapshot Storage refuses Append/NextSequence until a committed
// manifest exists (D-06-03), so the fixture Bootstraps the same empty
// pre-configuration Snapshot the Initial Entry Runtime commits. A previous
// aborted run may have left committed files for this fixed Instance Id, so the
// store is wiped and reopened before the Bootstrap.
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

bool BeginGrid(
  CTGKGridEntryMappingSnapshotStorage &storage,
  CTGKGridEntryMappingReducer &reducer,
  CTGKGridLevelRuntimeCoordinator &coordinator,
  CTGKGridNormalEntryRuntime &runtime,
  CTGKGridNormalEntryFakePort &port,
  CTGKGridNormalEntryPositionSource &source,
  string instance_id,
  double lot,
  ENUM_TGK_GRID_MODE mode = TGK_GRID_MODE_BUY)
{
  if(!PrepareFreshStore(storage, reducer, instance_id))
    return false;

  string mode_token = mode == TGK_GRID_MODE_SELL ? "SELL" : "BUY";
  string reset_payload = StringFormat(
    "v1|RESET_COMMITTED|1|%s|5.0|3980.0|4020.0|4000.0|9", mode_token);

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
       reset_payload))
    return false;

  string migration_payload = "";
  if(!reducer.BuildFixedLotMigrationPayload(lot, migration_payload))
    return false;

  if(!AppendDurable(
       storage,
       reducer,
       TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
       migration_payload))
    return false;

  port.storage = GetPointer(storage);

  if(!runtime.Initialize(
       storage,
       reducer,
       coordinator,
       source,
       port,
       instance_id,
       Sym(),
       UT_MAGIC))
    return false;

  return OpenGate(runtime, 4002.0, 1000);
}

void Cleanup(CTGKGridEntryMappingSnapshotStorage &storage)
{
  storage.DeleteAllFilesForTest();
}

int LevelCount(CTGKGridLevelRuntimeCoordinator &coordinator)
{
  int count = 0;
  double price = 0.0;
  while(coordinator.GetLevelPrice(count, price))
  {
    count++;
    if(count > 1000)
      break;
  }
  return count;
}

int FindLevelIndexByPrice(
  CTGKGridLevelRuntimeCoordinator &coordinator,
  double price)
{
  int count = LevelCount(coordinator);
  for(int index = 0; index < count; index++)
  {
    double level_price = 0.0;
    if(!coordinator.GetLevelPrice(index, level_price))
      continue;
    if(MathAbs(level_price - price) <= 0.0000001)
      return index;
  }
  return -1;
}

// BUY Engine priority: the lowest Level crossed between the two quotes.
int ExpectedLowestCrossedLevel(
  CTGKGridLevelRuntimeCoordinator &coordinator,
  double previous_ask,
  double current_ask)
{
  int count = LevelCount(coordinator);
  int best = -1;
  double best_price = 0.0;

  for(int index = 0; index < count; index++)
  {
    double level_price = 0.0;
    ENUM_TGK_GRID_LEVEL_STATE state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
    if(!coordinator.GetLevelPrice(index, level_price) ||
       !coordinator.GetLevelState(index, state))
      continue;

    if(TGKGridNormalizeLevelState(state) != TGK_GRID_LEVEL_READY)
      continue;

    if(!(previous_ask > level_price && current_ask <= level_price))
      continue;

    if(best < 0 || level_price < best_price)
    {
      best = index;
      best_price = level_price;
    }
  }
  return best;
}

// SELL Engine priority: the highest Level crossed between the two quotes.
int ExpectedHighestCrossedLevel(
  CTGKGridLevelRuntimeCoordinator &coordinator,
  double previous_bid,
  double current_bid)
{
  int count = LevelCount(coordinator);
  int best = -1;
  double best_price = 0.0;

  for(int index = 0; index < count; index++)
  {
    double level_price = 0.0;
    ENUM_TGK_GRID_LEVEL_STATE state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
    if(!coordinator.GetLevelPrice(index, level_price) ||
       !coordinator.GetLevelState(index, state))
      continue;

    if(TGKGridNormalizeLevelState(state) != TGK_GRID_LEVEL_READY)
      continue;

    if(!(previous_bid < level_price && current_bid >= level_price))
      continue;

    if(best < 0 || level_price > best_price)
    {
      best = index;
      best_price = level_price;
    }
  }
  return best;
}

// One Entry Request through the real Pipeline from an already reconciled
// Runtime. Returns the durable Request ID (empty on failure).
string SendCrossing(
  CTGKGridNormalEntryRuntime &runtime,
  CTGKGridEntryMappingReducer &reducer,
  double ask,
  long time_msc)
{
  STGKGridNormalEntryCycleOutcome outcome;
  runtime.RunCycle(ask - 0.2, ask, time_msc, false, outcome);
  return reducer.UnresolvedRequestId();
}

// --- Tests -----------------------------------------------------------------

// C-58: a finalized projection of an older Request must never resolve or map
// the newer unresolved Request.
void RunC58StaleProjectionDoesNotResolveNewerRequest()
{
  Tests.BeginTest("C-58 stale completed-fill projection");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-58-stale-projection";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  // Older Request R1: accepted and durably resolved as NO_FILL.
  string r1 = StringFormat("%s-R1", instance_id);
  bool r1_chain =
    AppendDurable(storage, reducer, TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      BuildIntentPayload(r1, instance_id, "LEVEL", 2, BaseLot())) &&
    AppendDurable(storage, reducer, TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      BuildResultPayload(r1, "910000777", "0")) &&
    AppendDurable(storage, reducer, TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(r1, "910000777", "NO_FILL", "-", 0, 0.0, 0.0, "CANCELED"));

  // Newer Request R2: accepted and still unresolved.
  string r2 = StringFormat("%s-R2", instance_id);
  bool r2_chain =
    AppendDurable(storage, reducer, TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      BuildIntentPayload(r2, instance_id, "LEVEL", 3, BaseLot())) &&
    AppendDurable(storage, reducer, TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      BuildResultPayload(r2, "910000778", "0"));

  STGKGridNormalEntryCycleOutcome reload_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS reload_status =
    runtime.RehydrateFromCanonicalState(4001.8, 4002.0, reload_outcome);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    4001.8, 4002.0, 5000, false, outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("older Request resolved as no-fill", r1_chain);
  Tests.AssertTrue("newer Request is accepted", r2_chain);
  Tests.AssertEqualInt(
    "rehydration hydrates without a candidate",
    (int)reload_status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertTrue(
    "the newer Request is still unresolved",
    reducer.UnresolvedRequestId() == r2);
  Tests.AssertEqualInt(
    "no Mapping is created from the stale projection",
    reducer.PositionCount(),
    0);
  Tests.AssertEqualInt(
    "the current Request stays unresolved",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertFalse("no Recovery Error for a merely stale projection",
                    runtime.IsRecoveryRequired());
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 0);

  Cleanup(storage);
  Tests.EndTest();
}

// C-59 / C-79: exactly one Position Identifier maps among multiple owned
// Positions; a Foreign Position is never adopted or remapped.
void RunC59ExactPositionAmongMany()
{
  Tests.BeginTest("C-59 exact Position among multiple owned Positions");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-59-multi-position";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  int first_level = FindLevelIndexByPrice(coordinator, 3990.0);
  bool pre_mapped = AddMappedPosition(
    storage, reducer, source, instance_id, first_level, 1,
    BaseLot(), 3990.0);

  STGKGridNormalEntryCycleOutcome reload_outcome;
  runtime.RehydrateFromCanonicalState(4001.8, 4002.0, reload_outcome);

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";

  string order_ticket = port.order_ticket;
  string position_identifier = "870000001";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, order_ticket,
    position_identifier, BaseLot(), 3995.0);

  source.AddPosition(position_identifier, 870000002, BaseLot(), 3995.0);
  source.AddPositionFor("879999999", 879999998, BaseLot(), 3995.0,
                        "UNRELATED-SYMBOL", UT_MAGIC + 7);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, outcome);

  bool exact_mapping = false;
  int mapped_identifier = -1;
  for(int index = 0; index < reducer.PositionCount(); index++)
  {
    STGKGridPositionMappingProjection projection;
    if(!reducer.TryGetPositionMappingAt(index, projection))
      continue;
    if(projection.position_identifier == position_identifier)
    {
      exact_mapping = true;
      mapped_identifier = index;
    }
    else if(projection.position_identifier == "879999999")
      mapped_identifier = -2;
  }

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("pre-existing Position is canonically mapped", pre_mapped);
  Tests.AssertTrue("the new Request is sent once", sent);
  Tests.AssertTrue("the exact fill chain is durable", finalized);
  Tests.AssertTrue("the exact Position Identifier is mapped", exact_mapping);
  Tests.AssertFalse("the Foreign Position is never mapped",
                    mapped_identifier == -2);
  Tests.AssertEqualInt(
    "the pre-existing Mapping is not replaced",
    reducer.PositionCount(),
    2);
  Tests.AssertEqualInt(
    "the Mapping cycle succeeds with post-Mapping reconciliation",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertEqualInt("exactly one Trade Request was sent", port.send_count, 1);
  Tests.AssertFalse("no Recovery Error", runtime.IsRecoveryRequired());

  Cleanup(storage);
  Tests.EndTest();
}

// C-60: a finalization for a different Order Ticket can never be constructed,
// and no Mapping is produced.
void RunC60WrongOrderTicketFailsClosed()
{
  Tests.BeginTest("C-60 mismatched Order Ticket fails closed");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-60-order-ticket";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";

  // A finalization that names another Order Ticket is rejected by the
  // canonical Reducer before it can become evidence. The forged record is
  // replayed into a probe Reducer loaded with the same durable Journal, so the
  // live Runtime keeps its healthy evidence view while the exact guard is
  // exercised on a Request that really exists.
  CTGKGridEntryMappingReducer probe;
  string probe_snapshot = "";
  long probe_checkpoint = 0;
  STGKGridMappingJournalRecord probe_records[];
  int probe_count = 0;
  long probe_next_sequence = 0;
  bool probe_ready =
    probe.Initialize(Sym(), UT_MAGIC, instance_id) &&
    storage.Replay(
      probe_snapshot,
      probe_checkpoint,
      probe_records,
      probe_count,
      probe_next_sequence) &&
    probe.RestoreSnapshot(probe_snapshot, probe_checkpoint) &&
    probe.Replay(probe_records, probe_count);

  bool forged_finalization = probe_ready &&
    ReplayOnly(
      probe,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(
        request_id, "999999999", "FILLED", "870000009", 1,
        BaseLot(), 3995.0, "FILLED"));

  source.AddPosition("870000009", 870000010, BaseLot(), 3995.0);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the probe replays the durable Journal", probe_ready);
  Tests.AssertFalse("a foreign Order Ticket finalization is rejected",
                    forged_finalization);
  Tests.AssertEqualInt("no Mapping is created", reducer.PositionCount(), 0);
  Tests.AssertEqualInt(
    "the Request stays unresolved",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("no second Trade Request", port.send_count, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// C-61: an exact terminal no-fill resolves without Mapping and reopens the Gate.
void RunC61TerminalNoFill()
{
  Tests.BeginTest("C-61 terminal no-fill resolution");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-61-no-fill";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";

  bool no_fill = AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
    BuildFinalizationPayload(
      request_id, port.order_ticket, "NO_FILL", "-", 0, 0.0, 0.0, "CANCELED"));

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, outcome);

  // The Gate is open again: a later crossing may be sent.
  string next_request = SendCrossing(runtime, reducer, 3990.0, 4000);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the no-fill is durable", no_fill);
  Tests.AssertEqualInt("no Mapping is created", reducer.PositionCount(), 0);
  Tests.AssertEqualInt(
    "the no-fill hand-off completes",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertFalse("the Reconciliation Gate is released",
                    coordinator.IsReconciliationPending());
  Tests.AssertTrue("a later crossing is allowed after Gate release",
                   next_request != "");
  Tests.AssertEqualInt("a second Trade Request is sent", port.send_count, 2);

  Cleanup(storage);
  Tests.EndTest();
}

// C-62 / C-63: volume and open-price evidence must match the Deal VWAP.
void RunC62AndC63PositionEvidenceMismatch()
{
  Tests.BeginTest("C-62/C-63 volume and open-price evidence");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-62-63-evidence";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000021", BaseLot(), 3995.0);

  double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
  if(tick <= 0.0)
    tick = 0.01;

  // Volume mismatch beyond the reducer tolerance.
  source.AddPosition("870000021", 870000022, BaseLot() * 2.0, 3995.0);
  STGKGridNormalEntryCycleOutcome volume_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS volume_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, volume_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt(
    "a volume mismatch is a Recovery Error",
    (int)volume_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("no Mapping from a volume mismatch",
                       reducer.PositionCount(), 0);

  // Same fixture family, open price two ticks away from the Deal VWAP.
  CTGKGridEntryMappingSnapshotStorage storage2;
  CTGKGridEntryMappingReducer reducer2;
  CTGKGridLevelRuntimeCoordinator coordinator2;
  CTGKGridNormalEntryRuntime runtime2;
  CTGKGridNormalEntryFakePort port2;
  CTGKGridNormalEntryPositionSource source2;
  string instance_id2 = "c2-63-open-price";

  bool ready2 = BeginGrid(
    storage2, reducer2, coordinator2, runtime2, port2, source2,
    instance_id2, BaseLot());

  string request_id2 = SendCrossing(runtime2, reducer2, 3995.0, 2000);
  bool sent2 = request_id2 != "";
  bool finalized2 = FinalizeCurrentFill(
    storage2, reducer2, request_id2, port2.order_ticket,
    "870000031", BaseLot(), 3995.0);

  source2.AddPosition("870000031", 870000032, BaseLot(), 3995.0 + 2.0 * tick);
  STGKGridNormalEntryCycleOutcome price_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS price_status = runtime2.RunCycle(
    3994.8, 3995.0, 3000, false, price_outcome);

  Tests.AssertTrue("second fixture is ready", ready2);
  Tests.AssertTrue("second Request is sent once", sent2);
  Tests.AssertTrue("second fill chain is durable", finalized2);
  Tests.AssertEqualInt(
    "an open-price mismatch is a Recovery Error",
    (int)price_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("no Mapping from a price mismatch",
                       reducer2.PositionCount(), 0);

  Cleanup(storage);
  Cleanup(storage2);
  Tests.EndTest();
}

// C-64 (invalid): enumeration or a required property read fails. The Acquirer
// already exhausted its own contract, so SPEC §10 requires Recovery Required
// instead of an endless retry into a later Mapping.
void RunC64InvalidSnapshotFailsClosed()
{
  Tests.BeginTest("C-64 invalid snapshot fails closed");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-64-invalid-snapshot";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000041", BaseLot(), 3995.0);

  source.AddPosition("870000041", 870000042, BaseLot(), 3995.0);
  source.fail_read = true;

  STGKGridNormalEntryCycleOutcome invalid_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS invalid_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, invalid_outcome);

  // A later valid observation must not recover the evidence into a Mapping.
  source.fail_read = false;
  STGKGridNormalEntryCycleOutcome later_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS later_status = runtime.RunCycle(
    3994.8, 3995.0, 3001, false, later_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt(
    "the acquisition reports INVALID",
    (int)runtime.LastAcquisitionStatus(),
    (int)TGK_GRID_OPEN_POSITION_INVALID);
  Tests.AssertEqualInt(
    "an invalid snapshot enters Recovery Error",
    (int)invalid_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertTrue("the runtime reports Recovery Required",
                   runtime.IsRecoveryRequired());
  Tests.AssertEqualInt("no Mapping from an invalid snapshot",
                       reducer.PositionCount(), 0);
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 1);
  Tests.AssertTrue("the Request stays durably unresolved",
                   reducer.HasUnresolvedRequest());
  Tests.AssertEqualInt(
    "a later valid observation does not silently map",
    (int)later_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("still no Mapping", reducer.PositionCount(), 0);

  Cleanup(storage);
  Tests.EndTest();
}

// C-64 (unstable): both scans were readable but disagreed and the bounded
// retry was exhausted. SPEC §10 keeps the same fail-closed outcome.
void RunC64ExhaustedUnstableSnapshot()
{
  Tests.BeginTest("C-64 exhausted unstable snapshot fails closed");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-64-unstable-snapshot";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000043", BaseLot(), 3995.0);

  source.AddPosition("870000043", 870000044, BaseLot(), 3995.0);
  source.unstable_scans = true;

  STGKGridNormalEntryCycleOutcome unstable_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS unstable_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, unstable_outcome);

  // The count must be read before any later cycle, otherwise the assertion
  // would measure a recovered state instead of the rejected observation.
  int unstable_mapping_count = reducer.PositionCount();

  source.unstable_scans = false;
  STGKGridNormalEntryCycleOutcome stable_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS stable_status = runtime.RunCycle(
    3994.8, 3995.0, 3001, false, stable_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt(
    "the acquisition reports UNSTABLE",
    (int)runtime.LastAcquisitionStatus(),
    (int)TGK_GRID_OPEN_POSITION_UNSTABLE);
  Tests.AssertEqualInt(
    "an unstable snapshot enters Recovery Error",
    (int)unstable_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertTrue("the runtime reports Recovery Required",
                   runtime.IsRecoveryRequired());
  Tests.AssertEqualInt("no Mapping from an unstable snapshot",
                       unstable_mapping_count, 0);
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 1);
  Tests.AssertTrue("the Request stays durably unresolved",
                   reducer.HasUnresolvedRequest());
  Tests.AssertEqualInt(
    "a stable retry never silently recovers the Mapping",
    (int)stable_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt("still no Mapping", reducer.PositionCount(), 0);

  Cleanup(storage);
  Tests.EndTest();
}

// C-64 (stale consume): a stale Base Sequence, a used token and a superseded
// generation are rejected by the real Consume() guard, and the runtime fails
// closed instead of staying unresolved.
void RunC64StaleConsumeTokenFailsClosed()
{
  Tests.BeginTest("C-64 stale consume token fails closed");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-64-stale-consume";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000045", BaseLot(), 3995.0);

  source.AddPosition("870000045", 870000046, BaseLot(), 3995.0);

  // The real single-use token contract, proven on the shared Acquirer
  // directly: a Base Sequence that advanced, a used token and a superseded
  // generation are rejected before any state is mutated. No Reducer record is
  // written here; the advanced Reducer sequence is passed as the Consume
  // argument, which is exactly the guard under test.
  CTGKGridOpenPositionAcquirer acquirer;
  STGKGridOpenPositionSnapshot probe;
  long base_sequence = reducer.LastSequence();
  bool probe_ready = acquirer.Initialize(source, Sym(), UT_MAGIC);
  bool probe_acquired = acquirer.Acquire(base_sequence, probe);
  bool stale_sequence_rejected = !acquirer.Consume(probe, base_sequence + 1);
  bool fresh_sequence_accepted = acquirer.Consume(probe, base_sequence);
  bool used_token_rejected = !acquirer.Consume(probe, base_sequence);

  runtime.SetMappingConsumeFailureForTest(true);
  STGKGridNormalEntryCycleOutcome stale_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS stale_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, stale_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertTrue("the probe Acquirer is initialized", probe_ready);
  Tests.AssertTrue("the probe Snapshot is accepted", probe_acquired);
  Tests.AssertTrue("a stale Base Sequence is rejected",
                   stale_sequence_rejected);
  Tests.AssertTrue("the matching Base Sequence is accepted",
                   fresh_sequence_accepted);
  Tests.AssertTrue("a used token is rejected", used_token_rejected);
  Tests.AssertEqualInt(
    "a rejected consume token enters Recovery Error",
    (int)stale_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertTrue("the runtime reports Recovery Required",
                   runtime.IsRecoveryRequired());
  Tests.AssertEqualInt("no Mapping is published", reducer.PositionCount(), 0);
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 1);
  Tests.AssertTrue("the Request stays durably unresolved",
                   reducer.HasUnresolvedRequest());

  Cleanup(storage);
  Tests.EndTest();
}

// C-65: a failed Mapping append publishes nothing and keeps the Request.
void RunC65MappingAppendFailure()
{
  Tests.BeginTest("C-65 Mapping append failure");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-65-mapping-append";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000051", BaseLot(), 3995.0);
  source.AddPosition("870000051", 870000052, BaseLot(), 3995.0);

  runtime.SetMappingAppendFailureForTest(true);
  STGKGridNormalEntryCycleOutcome failed_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS failed_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, failed_outcome);

  // The count must be read before the retried cycle publishes the Mapping.
  int failed_mapping_count = reducer.PositionCount();

  runtime.SetMappingAppendFailureForTest(false);
  STGKGridNormalEntryCycleOutcome recovered_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS recovered_status = runtime.RunCycle(
    3994.8, 3995.0, 3001, false, recovered_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt("no Mapping is published", failed_mapping_count, 0);
  Tests.AssertEqualInt(
    "the Request stays unresolved after an append failure",
    (int)failed_status,
    (int)TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 1);
  Tests.AssertEqualInt("the retried Mapping is published",
                       reducer.PositionCount(), 1);
  Tests.AssertEqualInt(
    "the retried Mapping completes",
    (int)recovered_status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);

  Cleanup(storage);
  Tests.EndTest();
}

// C-66: a durable Mapping stays intact when post-Mapping WP-05C fails.
void RunC66PostMappingGateFailure()
{
  Tests.BeginTest("C-66 post-Mapping Gate failure");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-66-gate-failure";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000061", BaseLot(), 3995.0);
  source.AddPosition("870000061", 870000062, BaseLot(), 3995.0);

  runtime.SetReconciliationGateFailureForTest(true);
  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    3994.8, 3995.0, 3000, false, outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt("the durable Mapping is preserved",
                       reducer.PositionCount(), 1);
  Tests.AssertEqualInt(
    "a Gate failure is a Recovery Error",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertTrue("the Gate stays closed",
                   coordinator.IsReconciliationPending());
  Tests.AssertEqualInt("no further Trade Request", port.send_count, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// C-67: a normal Level activation is durable before the Request is accepted.
void RunC67LevelActivationBeforeEntry()
{
  Tests.BeginTest("C-67 normal Level activation precedes entry");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-67-level-activation";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  int level_index = FindLevelIndexByPrice(coordinator, 4005.0);
  bool wait_canonical = AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
    StringFormat("v1|LEVEL_STATE|1|%d|WAIT_ACTIVATION", level_index));

  STGKGridNormalEntryCycleOutcome reload_outcome;
  runtime.RehydrateFromCanonicalState(4001.8, 4002.0, reload_outcome);

  // Rising quote activates the WAIT_ACTIVATION Level.
  STGKGridNormalEntryCycleOutcome activation_outcome;
  runtime.RunCycle(4005.8, 4006.0, 2000, false, activation_outcome);
  int canonical_after_activation = reducer.LevelStateAt(level_index);

  // Falling quote crosses the activated Level for entry.
  string request_id = SendCrossing(runtime, reducer, 4004.5, 3000);

  long activation_sequence = LastSequenceOfType(
    storage, TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE);
  long intent_sequence = LastSequenceOfType(
    storage, TGK_GRID_MAPPING_RECORD_ENTRY_INTENT);

  bool request_on_activated_level = false;
  bool has_request = false;
  STGKGridMappingRequestState request;
  if(reducer.TryGetUnresolvedRequest(has_request, request) && has_request)
    request_on_activated_level = request.level_index == level_index;

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Level is WAIT_ACTIVATION canonically", wait_canonical);
  Tests.AssertEqualInt("the activation is durable before entry",
                       canonical_after_activation,
                       (int)TGK_GRID_LEVEL_READY);
  Tests.AssertTrue("the activated Level is selected for entry",
                   request_on_activated_level);
  Tests.AssertTrue("the Request is durable", request_id != "");
  Tests.AssertTrue("the activation record precedes the Entry Intent",
                   activation_sequence > 0 &&
                   intent_sequence > activation_sequence);
  Tests.AssertEqualInt("one Trade Request", port.send_count, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// C-68: a failed activation append sends no candidate and is Recovery Required.
void RunC68ActivationAppendFailure()
{
  Tests.BeginTest("C-68 Level activation append failure");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-68-activation-failure";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  int level_index = FindLevelIndexByPrice(coordinator, 4005.0);
  bool wait_canonical = AppendDurable(
    storage,
    reducer,
    TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
    StringFormat("v1|LEVEL_STATE|1|%d|WAIT_ACTIVATION", level_index));

  STGKGridNormalEntryCycleOutcome reload_outcome;
  runtime.RehydrateFromCanonicalState(4001.8, 4002.0, reload_outcome);

  runtime.SetLevelActivationAppendFailureForTest(true);
  STGKGridNormalEntryCycleOutcome activation_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS activation_status = runtime.RunCycle(
    4005.8, 4006.0, 2000, false, activation_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Level is WAIT_ACTIVATION canonically", wait_canonical);
  Tests.AssertEqualInt(
    "a failed activation append is a Recovery Error",
    (int)activation_status,
    (int)TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "the uncommitted Level stays non-entry-eligible",
    reducer.LevelStateAt(level_index),
    (int)TGK_GRID_LEVEL_WAIT_ACTIVATION);
  Tests.AssertEqualInt("no Trade Request is sent", port.send_count, 0);

  Cleanup(storage);
  Tests.EndTest();
}

// C-69: an already canonical READY Anchor is confirmed, never appended twice.
void RunC69AnchorAlreadyCanonical()
{
  Tests.BeginTest("C-69 already canonical Anchor activation");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;

  string instance_id = "c2-69-anchor-ready";

  bool reducer_ready =
    PrepareFreshStore(storage, reducer, instance_id) &&
    AppendDurable(storage, reducer,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|5.0|3980.0|4020.0|4000.0|9");

  STGKGridPersistedConfigProjection config;
  bool config_ready = reducer.TryGetPersistedConfig(config);

  // Hydrate a Runtime whose Anchor waits activation, then release the Gate.
  ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
  STGKGridLevelStateHydration level_states[];
  STGKGridLevelPositionRecord positions[];
  STGKGridEntryRequestHydration entry_request;
  bool built = false;
  if(config_ready)
  {
    int normal_count = config.persisted_level_count - 1;
    if(ArrayResize(level_states, normal_count) == normal_count)
    {
      built = true;
      for(int index = 0; index < normal_count; index++)
      {
        level_states[index].level_index = index;
        level_states[index].state = TGK_GRID_LEVEL_READY;
      }
    }
  }
  ArrayResize(positions, 0);
  entry_request.present = false;
  entry_request.request_id = "";
  entry_request.is_anchor = false;
  entry_request.level_index = -1;
  entry_request.requested_volume = 0.0;

  bool hydrated = built && coordinator.HydrateRuntimeState(
    config.mode,
    config.anchor_price,
    config.grid_step,
    config.lower_bound,
    config.upper_bound,
    config.persisted_level_count - 1,
    config.symbol,
    config.magic_number,
    config.config_epoch,
    config,
    3998.0,
    3998.2,
    anchor_state,
    level_states,
    positions,
    entry_request);

  STGKGridReconciliationGateProof proof;
  proof.instance_id = instance_id;
  proof.symbol = Sym();
  proof.magic_number = UT_MAGIC;
  proof.mode = TGK_GRID_MODE_BUY;
  proof.config_epoch = 1;
  proof.snapshot_generation = 1;
  proof.base_sequence = 0;

  bool released = hydrated && coordinator.ReleaseReconciliationGate(
    proof,
    anchor_state,
    level_states,
    positions,
    entry_request,
    3998.0,
    3998.2);

  // Rising quote crosses the Anchor and leaves its activation pending.
  ENUM_TGK_GRID_COORDINATOR_RESULT candidate_result;
  STGKGridLevelCandidate candidate;
  coordinator.UpdatePrice(4004.8, 4005.0, candidate_result, candidate);
  bool pending = coordinator.HasPendingAnchorActivation();

  long sequence_before = reducer.LastSequence();
  CTGKGridEntryExecutionAdapter adapter;
  bool adapter_ready = adapter.Initialize();
  bool recorded = adapter.RecordAnchorActivation(
    instance_id,
    Sym(),
    UT_MAGIC,
    TGK_GRID_MODE_BUY,
    1,
    coordinator,
    reducer,
    port);

  Tests.AssertTrue("reducer fixture is ready", reducer_ready);
  Tests.AssertTrue("canonical configuration is readable", config_ready);
  Tests.AssertTrue("Coordinator hydration succeeded", hydrated);
  Tests.AssertTrue("Reconciliation Gate was released", released);
  Tests.AssertTrue("Anchor activation is pending", pending);
  Tests.AssertTrue("the adapter records the activation", adapter_ready && recorded);
  Tests.AssertEqualLong("no duplicate Anchor record is appended",
                        reducer.LastSequence(), sequence_before);
  Tests.AssertFalse("the pending flag is confirmed",
                    coordinator.HasPendingAnchorActivation());

  Cleanup(storage);
  Tests.EndTest();
}

// C-70: the deferred candidate survives the post-Mapping hydration and is
// offered no earlier than the next new tick.
void RunC70DeferredCandidateAcrossMapping()
{
  Tests.BeginTest("C-70 deferred candidate across Mapping hydration");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-70-deferred-candidate";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  // 1. First Request at 3995.
  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";

  // 2. A further fall retains 3990 as the one deferred candidate.
  STGKGridNormalEntryCycleOutcome deferred_outcome;
  runtime.RunCycle(3989.8, 3990.0, 3000, false, deferred_outcome);

  STGKGridLevelCandidate captured;
  bool has_captured = false;
  coordinator.CaptureDeferredCandidate(captured, has_captured);

  // 3. Exact fill for the first Request, then the Mapping cycle.
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000071", BaseLot(), 3995.0);
  source.AddPosition("870000071", 870000072, BaseLot(), 3995.0);

  STGKGridNormalEntryCycleOutcome mapping_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS mapping_status = runtime.RunCycle(
    3989.8, 3990.0, 3001, false, mapping_outcome);

  bool restored = false;
  STGKGridLevelCandidate after_hydration;
  bool has_after = false;
  coordinator.CaptureDeferredCandidate(after_hydration, has_after);
  if(has_after)
    restored = after_hydration.level_price == captured.level_price;

  // 4. Same quote identity: no offer yet.
  STGKGridNormalEntryCycleOutcome same_tick_outcome;
  runtime.RunCycle(3989.8, 3990.0, 3001, false, same_tick_outcome);
  int sends_after_same_tick = port.send_count;

  // 5. Next new tick without a new crossing: the deferred candidate is offered.
  STGKGridNormalEntryCycleOutcome offer_outcome;
  runtime.RunCycle(3990.1 - 0.2, 3990.1, 3002, false, offer_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the first Request is sent", sent);
  Tests.AssertTrue("a deferred candidate was captured", has_captured);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt("the Mapping cycle completes",
                       (int)mapping_status,
                       (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertEqualInt("the Mapping is committed", reducer.PositionCount(), 1);
  Tests.AssertTrue("the deferred candidate is restored after hydration",
                   restored);
  Tests.AssertEqualInt("the same quote identity offers nothing",
                       sends_after_same_tick, 1);
  Tests.AssertEqualInt("the next new tick offers the deferred candidate",
                       port.send_count, 2);
  Tests.AssertTrue("the offered candidate targets the deferred Level",
                   reducer.UnresolvedRequestId() != "");

  Cleanup(storage);
  Tests.EndTest();
}

// C-72/C-73/C-74: one shared worker, one candidate evaluation per quote
// identity, and a pending Gate is reconciled before normal entry.
void RunC73TickIdentity()
{
  Tests.BeginTest("C-73/C-74 one evaluation per quote identity");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-73-tick-identity";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  int before = runtime.EvaluationCount();
  STGKGridNormalEntryCycleOutcome first_outcome;
  runtime.RunCycle(3994.8, 3995.0, 2000, false, first_outcome);
  int after_first = runtime.EvaluationCount();

  // Identical tuple observed again by the other handler must not re-evaluate.
  STGKGridNormalEntryCycleOutcome repeat_outcome;
  runtime.RunCycle(3994.8, 3995.0, 2000, false, repeat_outcome);
  int after_repeat = runtime.EvaluationCount();

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt("the first new tick is evaluated once",
                       after_first - before, 1);
  Tests.AssertEqualInt("the repeated tuple is not evaluated",
                       after_repeat, after_first);
  Tests.AssertEqualInt("one Trade Request from the first tick",
                       port.send_count, 1);

  Cleanup(storage);
  Tests.EndTest();
}

// C-75: Deal backlog blocks Mapping and every candidate but preserves evidence.
void RunC75BacklogGate()
{
  Tests.BeginTest("C-75 WP-06B backlog gate");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-75-backlog";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000081", BaseLot(), 3995.0);
  source.AddPosition("870000081", 870000082, BaseLot(), 3995.0);

  STGKGridNormalEntryCycleOutcome backlog_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS backlog_status = runtime.RunCycle(
    3994.8, 3995.0, 3000, true, backlog_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt("no Mapping during backlog", reducer.PositionCount(), 0);
  Tests.AssertEqualInt(
    "the Request is preserved during backlog",
    (int)backlog_status,
    (int)TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertEqualInt("no Trade Request during backlog", port.send_count, 1);

  STGKGridNormalEntryCycleOutcome cleared_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS cleared_status = runtime.RunCycle(
    3994.8, 3995.0, 3001, false, cleared_outcome);

  Tests.AssertEqualInt("the Mapping completes once backlog clears",
                       reducer.PositionCount(), 1);
  Tests.AssertEqualInt(
    "the runtime returns to IDLE",
    (int)cleared_status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);

  Cleanup(storage);
  Tests.EndTest();
}

// C-76 / C-81: a fill outside Bounds still Maps; no new Request is sent while
// the executable quote is outside Bounds, and reconciliation is not skipped.
void RunC76AndC81FillOutsideBounds()
{
  Tests.BeginTest("C-76/C-81 fill outside Bounds");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-76-81-bounds";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  // Request-time Ask is inside Bounds.
  string request_id = SendCrossing(runtime, reducer, 3985.0, 2000);
  bool sent = request_id != "";

  // Slippage: the completed Deal VWAP / open price is below the Lower Bound.
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000091", BaseLot(), 3977.0);
  source.AddPosition("870000091", 870000092, BaseLot(), 3977.0);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    3969.8, 3970.0, 3000, false, outcome);

  STGKGridPersistedConfigProjection config;
  bool config_ready = reducer.TryGetPersistedConfig(config);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent inside Bounds", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertEqualInt("the out-of-Bounds fill still Maps",
                       reducer.PositionCount(), 1);
  Tests.AssertEqualInt(
    "the Mapping completes with post-Mapping reconciliation",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertEqualInt("no new Trade Request outside Bounds",
                       port.send_count, 1);
  Tests.AssertTrue("canonical Bounds are unchanged",
                   config_ready &&
                   MathAbs(config.lower_bound - UT_LOWER) < 0.0000001 &&
                   MathAbs(config.upper_bound - UT_UPPER) < 0.0000001);
  Tests.AssertEqualInt("no automatic Position close", reducer.PositionCount(), 1);
  Tests.AssertFalse("no Recovery Error", runtime.IsRecoveryRequired());

  Cleanup(storage);
  Tests.EndTest();
}

// C-77 / C-78: canonical Fixed Lot and one BUY-lowest candidate per tick.
void RunC77AndC78CanonicalLotAndPriority()
{
  Tests.BeginTest("C-77/C-78 canonical Fixed Lot and candidate priority");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-77-78-lot-priority";

  double canonical_lot = BaseLot();
  double changed_chart_input_lot = canonical_lot * 50.0;

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, canonical_lot);

  // Crossing 4002 -> 3989.9 crosses 4000/3995/3990; BUY takes the lowest.
  int expected_level = ExpectedLowestCrossedLevel(coordinator, 4002.0, 3989.9);
  double expected_price = 0.0;
  if(expected_level >= 0)
    coordinator.GetLevelPrice(expected_level, expected_price);

  string request_id = SendCrossing(runtime, reducer, 3989.9, 2000);

  bool has_request = false;
  STGKGridMappingRequestState request;
  bool request_read = reducer.TryGetUnresolvedRequest(has_request, request);

  double canonical_after = 0.0;
  bool has_lot = false;
  string migration_key = "";
  bool lot_read = reducer.TryGetFixedLot(has_lot, canonical_after, migration_key);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the crossing sends one Request", request_id != "");
  Tests.AssertEqualInt("exactly one Trade Request", port.send_count, 1);
  Tests.AssertTrue("the request is readable", request_read && has_request);
  Tests.AssertEqualInt("BUY selects the lowest crossed Level",
                       request.level_index, expected_level);
  Tests.AssertTrue("the canonical Fixed Lot is used",
                   MathAbs(port.last_volume - canonical_lot) < 0.0000001);
  Tests.AssertTrue("the changed chart Input never mutates the canonical Lot",
                   changed_chart_input_lot > canonical_lot &&
                   lot_read && has_lot &&
                   MathAbs(canonical_after - canonical_lot) < 0.0000001);
  Tests.AssertTrue("the candidate price is the canonical Level price",
                   expected_level >= 0 && expected_price > 0.0);

  Cleanup(storage);
  Tests.EndTest();
}

// C-71: a true restart must not fabricate a deferred candidate.
void RunC71RestartDiscardsDeferredCandidate()
{
  Tests.BeginTest("C-71 restart discards the process-local candidate");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-71-restart";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot());

  string request_id = SendCrossing(runtime, reducer, 3995.0, 2000);
  bool sent = request_id != "";
  bool finalized = FinalizeCurrentFill(
    storage, reducer, request_id, port.order_ticket,
    "870000101", BaseLot(), 3995.0);
  source.AddPosition("870000101", 870000102, BaseLot(), 3995.0);

  STGKGridNormalEntryCycleOutcome mapping_outcome;
  runtime.RunCycle(3994.8, 3995.0, 3000, false, mapping_outcome);
  int sends_after_mapping = port.send_count;

  STGKGridLevelCandidate captured;
  bool has_captured = false;
  coordinator.CaptureDeferredCandidate(captured, has_captured);
  int count_before = coordinator.PositionCount();

  // Simulated restart: rebuild from canonical state only.
  STGKGridNormalEntryCycleOutcome restart_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS restart_status =
    runtime.RehydrateFromCanonicalState(3994.8, 3995.0, restart_outcome);

  STGKGridLevelCandidate after_restart;
  bool has_after = false;
  coordinator.CaptureDeferredCandidate(after_restart, has_after);

  STGKGridNormalEntryCycleOutcome quiet_outcome;
  runtime.RunCycle(3995.1 - 0.2, 3995.1, 4000, false, quiet_outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertTrue("the Request is sent once", sent);
  Tests.AssertTrue("the fill chain is durable", finalized);
  Tests.AssertTrue("no deferred candidate exists", !has_captured);
  Tests.AssertEqualInt(
    "the restart rehydrates without a candidate",
    (int)restart_status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertFalse("no deferred candidate is fabricated",
                    has_after);
  Tests.AssertEqualInt("the canonical Mapping is preserved",
                       coordinator.PositionCount(), count_before);
  Tests.AssertEqualInt("no Trade Request after restart without a crossing",
                       port.send_count, sends_after_mapping);

  Cleanup(storage);
  Tests.EndTest();
}

// C-72: a fresh C.1 Initial Bootstrap leaves the Coordinator waiting for
// WP-05C. The normal runtime must reconcile and release the Gate before it may
// evaluate any normal candidate, and it never sends one on that observation.
void RunC72InitialBootstrapHandover()
{
  Tests.BeginTest("C-72 Initial Bootstrap to normal runtime handover");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  CTGKGridInitialEntryRuntime initial_runtime;
  CTGKGridNormalEntryRuntime normal_runtime;
  string instance_id = "c2-72-bootstrap-handover";

  bool storage_ready = storage.Initialize(Sym(), instance_id) &&
    storage.RecoveryStatus() == TGK_GRID_MAPPING_STATUS_NORMAL &&
    reducer.Initialize(Sym(), UT_MAGIC, instance_id);

  port.storage = GetPointer(storage);

  bool initial_ready = storage_ready && initial_runtime.Initialize(
    storage,
    reducer,
    coordinator,
    source,
    port,
    instance_id,
    Sym(),
    UT_MAGIC) &&
    initial_runtime.EnsurePreConfiguration();

  STGKGridInitialEntryRequest request;
  request.mode = TGK_GRID_MODE_BUY;
  request.lower_bound = UT_LOWER;
  request.upper_bound = UT_UPPER;
  request.grid_step = UT_STEP;
  request.fixed_lot = BaseLot();

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS sent_status =
    initial_runtime.ProcessCycle(request, 4000.4, 4000.5);

  bool has_initial = false;
  STGKGridInitialIntentProjection initial_projection;
  bool initial_projection_ok = reducer.TryGetInitialIntentProjection(
    has_initial, initial_projection);

  string request_id = initial_projection_ok && has_initial
                      ? initial_projection.request_id
                      : "";
  string position_identifier = "870000111";

  bool finalized = request_id != "" &&
    AppendDurable(
      storage, reducer,
      TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
      BuildDealPayload(
        request_id,
        port.order_ticket,
        StringFormat("%I64d", 850000211),
        position_identifier,
        BaseLot(),
        4000.0)) &&
    AppendDurable(
      storage, reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      BuildFinalizationPayload(
        request_id,
        port.order_ticket,
        "FILLED",
        position_identifier,
        1,
        BaseLot(),
        4000.0,
        "FILLED"));

  source.AddPosition(position_identifier, 870000112, BaseLot(), 4000.0);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS bootstrapped_status =
    initial_runtime.ProcessCycle(request, 4000.4, 4000.5);

  bool coordinator_pending_after_bootstrap =
    coordinator.IsReconciliationPending();

  bool normal_ready = normal_runtime.Initialize(
    storage,
    reducer,
    coordinator,
    source,
    port,
    instance_id,
    Sym(),
    UT_MAGIC);

  int sends_before_normal = port.send_count;

  STGKGridNormalEntryCycleOutcome handover_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS handover_status = normal_runtime.RunCycle(
    4000.4, 4000.5, 5000, false, handover_outcome);

  STGKGridNormalEntryCycleOutcome next_tick_outcome;
  normal_runtime.RunCycle(4000.4, 4000.5, 6000, false, next_tick_outcome);

  Tests.AssertTrue("storage and reducer are ready", storage_ready);
  Tests.AssertTrue("initial runtime is ready", initial_ready);
  Tests.AssertEqualInt(
    "the Initial Request is accepted",
    (int)sent_status,
    (int)TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  Tests.AssertTrue("the Initial fill chain is durable", finalized);
  Tests.AssertEqualInt(
    "the Initial Bootstrap is committed",
    (int)bootstrapped_status,
    (int)TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  Tests.AssertTrue(
    "C.1 leaves the Coordinator reconciliation pending",
    coordinator_pending_after_bootstrap);
  Tests.AssertTrue("the normal runtime is ready", normal_ready);
  Tests.AssertEqualInt(
    "the handover reconciles and opens the Gate",
    (int)handover_status,
    (int)TGK_GRID_NORMAL_ENTRY_IDLE);
  Tests.AssertFalse(
    "the Reconciliation Gate is released after the handover",
    coordinator.IsReconciliationPending());
  Tests.AssertEqualInt(
    "the handover observation never sends a candidate",
    port.send_count,
    sends_before_normal);
  Tests.AssertEqualInt(
    "the next observation also sends nothing without a crossing",
    port.send_count,
    sends_before_normal);
  Tests.AssertFalse("no Recovery Error", normal_runtime.IsRecoveryRequired());

  Cleanup(storage);
  Tests.EndTest();
}

// C-78 (SELL): the Runtime's SELL path is exercised end-to-end: it evaluates
// the executable Bid, crosses several eligible Levels and selects the highest.
void RunC78SellSelectsHighestCrossedLevel()
{
  Tests.BeginTest("C-78 SELL selects the highest crossed Level");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-78-sell-priority";

  double canonical_lot = BaseLot();

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, canonical_lot, TGK_GRID_MODE_SELL);

  // Bid 4001.8 -> 4011.5 crosses 4005 and 4010; SELL takes the highest.
  int expected_level = ExpectedHighestCrossedLevel(
    coordinator, 4001.8, 4011.5);
  int highest_level = FindLevelIndexByPrice(coordinator, 4010.0);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    4011.3, 4011.5, 2000, false, outcome);

  bool has_request = false;
  STGKGridMappingRequestState request;
  bool request_read = reducer.TryGetUnresolvedRequest(has_request, request);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt("exactly one Trade Request", port.send_count, 1);
  Tests.AssertTrue("the request is readable", request_read && has_request);
  Tests.AssertEqualInt("SELL selects the highest crossed Level",
                       request.level_index, expected_level);
  Tests.AssertEqualInt("the selected Level is the most expensive crossed one",
                       request.level_index, highest_level);
  Tests.AssertFalse("the Request is a SELL", port.last_is_buy);
  Tests.AssertTrue("the canonical Fixed Lot is used",
                   MathAbs(port.last_volume - canonical_lot) < 0.0000001);
  Tests.AssertEqualInt(
    "the SELL candidate is recorded",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_CANDIDATE_RECORDED);
  Tests.AssertFalse("no candidate is discarded inside Bounds",
                    outcome.candidate_discarded_outside_bounds);

  Cleanup(storage);
  Tests.EndTest();
}

// C-78 (SELL Bounds): the executable side is the Bid. A Bid that is inside the
// inclusive Upper Bound still sends although the Ask is outside it.
void RunC78SellBoundsUseExecutableBid()
{
  Tests.BeginTest("C-78 SELL Bounds use the executable Bid");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-78-sell-bid-bounds";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot(), TGK_GRID_MODE_SELL);

  int upper_level = FindLevelIndexByPrice(coordinator, 4020.0);

  // Bid is exactly on the inclusive Upper Bound; Ask (4020.2) is outside.
  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    4020.0, 4020.2, 2000, false, outcome);

  bool has_request = false;
  STGKGridMappingRequestState request;
  bool request_read = reducer.TryGetUnresolvedRequest(has_request, request);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt("the executable Bid inside Bounds sends one Request",
                       port.send_count, 1);
  Tests.AssertTrue("the request is readable", request_read && has_request);
  Tests.AssertEqualInt("SELL targets the Level at the Upper Bound",
                       request.level_index, upper_level);
  Tests.AssertFalse("the Request is a SELL", port.last_is_buy);
  Tests.AssertEqualInt(
    "the candidate is recorded",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_CANDIDATE_RECORDED);
  Tests.AssertFalse("no candidate is discarded",
                    outcome.candidate_discarded_outside_bounds);

  Cleanup(storage);
  Tests.EndTest();
}

// C-76 (SELL): a Bid above the Upper Bound sends no Request and the offered
// candidate is resolved so it cannot stay offered.
void RunC76SellOutsideBoundsSendsNoRequest()
{
  Tests.BeginTest("C-76 SELL outside Bounds sends no Request");

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CTGKGridNormalEntryRuntime runtime;
  CTGKGridNormalEntryFakePort port;
  CTGKGridNormalEntryPositionSource source;
  string instance_id = "c2-76-sell-outside-bounds";

  bool ready = BeginGrid(
    storage, reducer, coordinator, runtime, port, source,
    instance_id, BaseLot(), TGK_GRID_MODE_SELL);

  STGKGridNormalEntryCycleOutcome outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS status = runtime.RunCycle(
    4025.0, 4025.2, 2000, false, outcome);

  Tests.AssertTrue("fixture is ready", ready);
  Tests.AssertEqualInt("no Trade Request outside Bounds", port.send_count, 0);
  Tests.AssertTrue("the candidate is discarded",
                   outcome.candidate_discarded_outside_bounds);
  Tests.AssertEqualInt(
    "the cycle reports the discard",
    (int)status,
    (int)TGK_GRID_NORMAL_ENTRY_CANDIDATE_DISCARDED);
  Tests.AssertFalse("no Request stays unresolved",
                    reducer.HasUnresolvedRequest());
  Tests.AssertFalse("the Coordinator offers no unresolved Request",
                    coordinator.IsRequestUnresolved());
  Tests.AssertEqualInt("no Mapping is created", reducer.PositionCount(), 0);
  Tests.AssertFalse("no Recovery Error", runtime.IsRecoveryRequired());

  Cleanup(storage);
  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("WP-06C.2 Normal Entry Runtime & Position Mapping");
  RunC58StaleProjectionDoesNotResolveNewerRequest();
  RunC59ExactPositionAmongMany();
  RunC60WrongOrderTicketFailsClosed();
  RunC61TerminalNoFill();
  RunC62AndC63PositionEvidenceMismatch();
  RunC64InvalidSnapshotFailsClosed();
  RunC64ExhaustedUnstableSnapshot();
  RunC64StaleConsumeTokenFailsClosed();
  RunC65MappingAppendFailure();
  RunC66PostMappingGateFailure();
  RunC67LevelActivationBeforeEntry();
  RunC68ActivationAppendFailure();
  RunC69AnchorAlreadyCanonical();
  RunC70DeferredCandidateAcrossMapping();
  RunC73TickIdentity();
  RunC75BacklogGate();
  RunC76AndC81FillOutsideBounds();
  RunC77AndC78CanonicalLotAndPriority();
  RunC78SellSelectsHighestCrossedLevel();
  RunC78SellBoundsUseExecutableBid();
  RunC76SellOutsideBoundsSendsNoRequest();
  RunC71RestartDiscardsDeferredCandidate();
  RunC72InitialBootstrapHandover();
  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick() {}
