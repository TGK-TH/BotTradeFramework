#property strict
#property version   "1.00"
#property description "WP-06D Mode Reset, Mirror Schema 2 and canonical record tests; no trading."

// WP-06D no-trade suite. It drives the real canonical Reducer, Snapshot Storage,
// Lifecycle Mirror persistence and Mode Reset Orchestrator with fake account
// ports only. No Trade Request is ever sent.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridPersistence.mqh>
#include <BotTrade/Grid/GridModeResetOrchestrator.mqh>

CTGKTestRunner Tests;

string g_symbol;
long g_magic = 710470;
string g_instance;
double g_step = 5.0;
double g_lower = 3980.0;
double g_upper = 4020.0;
double g_anchor = 4000.0;
double g_lot = 0.01;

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

// ---------------------------------------------------------------------------
// Fake ports
// ---------------------------------------------------------------------------

class CFakePositionSource : public CTGKGridOpenPositionSource
{
public:
  int total;

  CFakePositionSource()
  {
    total = 0;
  }

  virtual bool TotalPositions(int &observed)
  {
    observed = total;
    return true;
  }
};

class CFakePositionPort : public ITGKGridPositionOperationsPort
{
public:
  int close_calls;
  int select_calls;

  CFakePositionPort()
  {
    close_calls = 0;
    select_calls = 0;
  }

  virtual bool SelectPosition(ulong ticket)
  {
    select_calls++;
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

// Legacy STATE v1 anchored canonical state: epoch 1, BUY, 9 levels.
string BuildAnchoredPayload()
{
  string payload = StringFormat(
    "v1|STATE|%s|%I64d|%s|0|1|BUY|%s|%s|%s|%s|9|0|0|0|8|0",
    g_symbol,
    g_magic,
    g_instance,
    DoubleToString(g_step, 16),
    DoubleToString(g_lower, 16),
    DoubleToString(g_upper, 16),
    DoubleToString(g_anchor, 16));

  for(int level_index = 0; level_index < 8; level_index++)
    payload += "|L" + HexEncode(StringFormat("1|%d|0", level_index));

  return payload;
}

bool SeedAnchoredCanonical(
  CTGKGridEntryMappingReducer &reducer,
  bool with_fixed_lot)
{
  if(!reducer.Initialize(g_symbol, g_magic, g_instance))
    return false;

  if(!reducer.RestoreSnapshot(BuildAnchoredPayload(), 0))
    return false;

  if(!with_fixed_lot)
    return true;

  string migration_key = TGKGridFixedLotMigrationKey(
    g_instance,
    g_magic,
    1);
  string payload = StringFormat(
    "%s|FIXED_LOT_MIGRATION|%s|%s|%I64d|%I64d|%s|%s",
    TGK_GRID_MAPPING_PAYLOAD_VERSION,
    g_instance,
    g_symbol,
    g_magic,
    1,
    migration_key,
    DoubleToString(g_lot, 2));

  return reducer.ApplyCommittedRecord(
    TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
    payload);
}

void FillMirrorData(STGKGridInstanceData &data)
{
  data.instance_id = g_instance;
  data.symbol = g_symbol;
  data.magic_number = g_magic;
  data.mode = TGK_GRID_MODE_BUY;
  data.state = TGK_GRID_STATE_ACTIVE;
  data.anchor_price = g_anchor;
  data.grid_step_price = g_step;
  data.fixed_lot = g_lot;
  data.reset_reason = TGK_GRID_RESET_NONE;
  data.pending_mode = TGK_GRID_MODE_BUY;
  data.pending_grid_step_price = g_step;
  data.pending_magic_number = g_magic;
  data.level_count = 9;
  data.last_state_change = (datetime)1760000000;
  data.mirror_schema_version = TGK_GRID_MIRROR_SCHEMA_CURRENT;
  data.lower_bound = g_lower;
  data.upper_bound = g_upper;
  data.config_epoch = 1;
}

string MirrorKey(string suffix)
{
  return StringFormat(
    "TGK.G.%I64d.%s.%s.%s",
    AccountInfoInteger(ACCOUNT_LOGIN),
    g_symbol,
    g_instance,
    suffix);
}

// ---------------------------------------------------------------------------

int OnInit()
{
  g_symbol = _Symbol;
  // CTGKGridPersistence caps the whole Global Variable name at 63 characters,
  // so the Instance ID must stay short. A truncated Chart ID plus the clock
  // keeps the namespace unique per chart and per run without exceeding it.
  g_instance = StringFormat(
    "UTMR%d_%I64d",
    (int)((long)ChartID() % 100000),
    (long)TimeLocal());

  Tests.BeginSuite("TGK Grid Mode Reset / Mirror");

  CTGKGridPersistence mirror;
  if(!mirror.Initialize(g_symbol, g_instance))
  {
    Print("FATAL: mirror persistence initialization failed.");
    return INIT_FAILED;
  }
  mirror.DeleteState(64);

  // -------------------------------------------------------------------------
  Tests.BeginTest("Mirror Schema 2 roundtrip stores Bounds and Epoch");
  STGKGridInstanceData data;
  FillMirrorData(data);
  Tests.AssertTrue("save succeeds", mirror.Save(data));
  STGKGridInstanceData restored;
  bool restored_ok = mirror.Restore(restored);
  Tests.AssertTrue("restore succeeds", restored_ok);
  if(restored_ok)
  {
    Tests.AssertEqualInt(
      "schema version is 2",
      (int)restored.mirror_schema_version,
      TGK_GRID_MIRROR_SCHEMA_CURRENT);
    Tests.AssertTrue(
      "lower bound restored",
      MathAbs(restored.lower_bound - g_lower) < 0.00000001);
    Tests.AssertTrue(
      "upper bound restored",
      MathAbs(restored.upper_bound - g_upper) < 0.00000001);
    Tests.AssertEqualInt(
      "config epoch restored",
      (int)restored.config_epoch,
      1);
  }
  Tests.AssertTrue("verify succeeds", mirror.Verify(data));
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("SaveIfChanged does not rewrite an identical Mirror");
  double commit_before = GlobalVariableGet(MirrorKey("commit"));
  STGKGridInstanceData unchanged = data;
  unchanged.last_state_change = TimeLocal() + 30;
  Tests.AssertTrue(
    "identical save is skipped",
    mirror.SaveIfChanged(unchanged));
  double commit_after = GlobalVariableGet(MirrorKey("commit"));
  Tests.AssertTrue(
    "commit marker unchanged",
    MathAbs(commit_after - commit_before) < 0.5);
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("Legacy Schema 1 Mirror is readable but cannot prove Bounds");
  mirror.DeleteState(64);
  GlobalVariableSet(MirrorKey("schema"), 1.0);
  GlobalVariableSet(MirrorKey("magic"), (double)g_magic);
  GlobalVariableSet(MirrorKey("mode"), (double)TGK_GRID_MODE_BUY);
  GlobalVariableSet(MirrorKey("state"), (double)TGK_GRID_STATE_ACTIVE);
  GlobalVariableSet(MirrorKey("anchor"), g_anchor);
  GlobalVariableSet(MirrorKey("step"), g_step);
  GlobalVariableSet(MirrorKey("lot"), g_lot);
  GlobalVariableSet(MirrorKey("reset_reason"), 0.0);
  GlobalVariableSet(MirrorKey("pending_mode"), (double)TGK_GRID_MODE_BUY);
  GlobalVariableSet(MirrorKey("pending_step"), g_step);
  GlobalVariableSet(MirrorKey("pending_magic"), (double)g_magic);
  GlobalVariableSet(MirrorKey("level_count"), 9.0);
  GlobalVariableSet(MirrorKey("state_time"), 1760000000.0);
  GlobalVariableSet(MirrorKey("commit"), 1760000000.0);
  GlobalVariablesFlush();

  STGKGridInstanceData legacy;
  bool legacy_ok = mirror.Restore(legacy);
  Tests.AssertTrue("schema 1 restores", legacy_ok);
  if(legacy_ok)
  {
    Tests.AssertEqualInt(
      "legacy schema reported",
      (int)legacy.mirror_schema_version,
      TGK_GRID_MIRROR_SCHEMA_LEGACY);
    Tests.AssertTrue("legacy has no Bounds", legacy.lower_bound == 0.0);
    Tests.AssertTrue("legacy has no Epoch", legacy.config_epoch == 0);
  }
  Tests.AssertFalse(
    "legacy Mirror cannot verify Schema 2 expectation",
    mirror.Verify(data));
  mirror.DeleteState(64);
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("MODE_RESET_REQUESTED is durable intent only");
  CTGKGridEntryMappingSnapshotStorage storage;
  Tests.AssertTrue(
    "storage initialized",
    storage.Initialize(g_symbol, g_instance));
  storage.DeleteAllFilesForTest();
  Tests.AssertTrue(
    "storage reinitialized",
    storage.Initialize(g_symbol, g_instance));
  Tests.AssertTrue(
    "canonical bootstrapped",
    storage.Bootstrap(BuildAnchoredPayload(), 0));

  CTGKGridEntryMappingReducer reducer;
  Tests.AssertTrue(
    "canonical reducer restored",
    SeedAnchoredCanonical(reducer, true));

  CFakePositionSource source;
  CFakePositionPort port;
  CMemoryMetadataStore store;
  CTGKGridPositionOrchestrationMetadata owner;
  Tests.AssertTrue("metadata owner", owner.Initialize(store));

  CTGKGridModeResetOrchestrator reset;
  Tests.AssertTrue(
    "orchestrator initialized",
    reset.Initialize(
      reducer,
      port,
      &owner,
      storage,
      source,
      g_instance,
      g_symbol,
      g_magic));

  string reset_key = "";
  string reset_stage = "";
  Tests.AssertTrue(
    "reset requested",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      g_lot,
      reset_key,
      reset_stage));

  STGKGridPersistedConfigProjection before_commit;
  Tests.AssertTrue(
    "canonical config still readable",
    reducer.TryGetPersistedConfig(before_commit));
  Tests.AssertEqualInt(
    "mode unchanged before commit",
    (int)before_commit.mode,
    (int)TGK_GRID_MODE_BUY);
  Tests.AssertEqualInt(
    "epoch unchanged before commit",
    (int)before_commit.config_epoch,
    1);

  bool has_pending = false;
  STGKGridPendingModeResetProjection pending;
  Tests.AssertTrue(
    "pending projection",
    reducer.TryGetPendingModeReset(has_pending, pending));
  Tests.AssertTrue("pending exists", has_pending);
  Tests.AssertEqualString(
    "pending key",
    pending.reset_key,
    reset_key);
  Tests.AssertEqualInt(
    "pending target mode",
    (int)pending.target_mode,
    (int)TGK_GRID_MODE_SELL);

  // RequestReset() clears its output parameters on entry, so the refused
  // request must use throwaway variables; otherwise it would erase the key
  // captured from the accepted request that the next case still asserts.
  string refused_key = "";
  string refused_stage = "";
  Tests.AssertFalse(
    "second reset refused while one is pending",
    reset.RequestReset(
      TGK_GRID_MODE_SELL,
      10.0,
      3900.0,
      4100.0,
      g_lot,
      refused_key,
      refused_stage));
  Tests.AssertEqualString(
    "refusal stage",
    refused_stage,
    "RESET_ALREADY_PENDING");
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("STATE v6 preserves the pending Mode Reset target");
  string exported = "";
  Tests.AssertTrue("snapshot exported", reducer.ExportSnapshot(exported));
  Tests.AssertTrue(
    "v6 payload header",
    StringFind(exported, "v6|STATE|") == 0);

  CTGKGridEntryMappingReducer restored_reducer;
  Tests.AssertTrue(
    "restored reducer initialized",
    restored_reducer.Initialize(g_symbol, g_magic, g_instance));
  Tests.AssertTrue(
    "v6 snapshot restored",
    restored_reducer.RestoreSnapshot(exported, reducer.LastSequence()));
  bool restored_pending = false;
  STGKGridPendingModeResetProjection restored_projection;
  Tests.AssertTrue(
    "restored pending projection",
    restored_reducer.TryGetPendingModeReset(
      restored_pending,
      restored_projection));
  Tests.AssertTrue("restored pending exists", restored_pending);
  Tests.AssertEqualString(
    "restored pending key",
    restored_projection.reset_key,
    reset_key);
  Tests.AssertTrue(
    "restored reducer sees committed reset history",
    !restored_reducer.HasCommittedModeReset());
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("MODE_RESET_COMMITTED is atomic and leaves epoch N+1 anchorless");
  STGKGridResetCycleOutcome outcome;
  ENUM_TGK_GRID_RESET_CYCLE_RESULT cycle = reset.RunCycle(outcome);
  Tests.AssertEqualInt(
    "commit cycle result",
    (int)cycle,
    (int)TGK_GRID_RESET_CYCLE_COMMITTED);
  Tests.AssertTrue("outcome committed", outcome.committed);

  STGKGridPersistedConfigProjection anchorless;
  bool has_anchorless = false;
  Tests.AssertTrue(
    "anchorless projection",
    reducer.TryGetAnchorlessConfig(anchorless, has_anchorless));
  Tests.AssertTrue("anchorless config exists", has_anchorless);
  Tests.AssertEqualInt(
    "new mode committed",
    (int)anchorless.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualInt(
    "epoch advanced once",
    (int)anchorless.config_epoch,
    2);
  Tests.AssertTrue("no anchor", !anchorless.has_anchor);
  Tests.AssertTrue(
    "new step committed",
    MathAbs(anchorless.grid_step - 10.0) < 0.00000001);
  Tests.AssertTrue(
    "new lower bound committed",
    MathAbs(anchorless.lower_bound - 3900.0) < 0.00000001);
  Tests.AssertTrue(
    "new upper bound committed",
    MathAbs(anchorless.upper_bound - 4100.0) < 0.00000001);
  Tests.AssertTrue(
    "fixed lot preserved",
    anchorless.has_fixed_lot &&
    MathAbs(anchorless.fixed_lot - g_lot) < 0.00000001);
  Tests.AssertTrue(
    "committed reset history recorded",
    reducer.HasCommittedModeReset());
  Tests.AssertFalse(
    "anchored accessor no longer applies",
    reducer.TryGetPersistedConfig(before_commit));
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("Committed anchorless state survives STATE v6 roundtrip");
  string committed_payload = "";
  Tests.AssertTrue(
    "committed snapshot exported",
    reducer.ExportSnapshot(committed_payload));
  CTGKGridEntryMappingReducer replay;
  Tests.AssertTrue(
    "replay reducer initialized",
    replay.Initialize(g_symbol, g_magic, g_instance));
  Tests.AssertTrue(
    "committed snapshot restored",
    replay.RestoreSnapshot(committed_payload, reducer.LastSequence()));
  STGKGridPersistedConfigProjection replayed;
  bool replayed_ok = false;
  Tests.AssertTrue(
    "replayed anchorless projection",
    replay.TryGetAnchorlessConfig(replayed, replayed_ok));
  Tests.AssertTrue("replayed anchorless exists", replayed_ok);
  Tests.AssertEqualInt(
    "replayed epoch",
    (int)replayed.config_epoch,
    2);
  Tests.AssertTrue(
    "replayed reset history",
    replay.HasCommittedModeReset());
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("Fixed Lot change is never part of a Mode Reset");
  Tests.AssertTrue(
    "canonical restored for Fixed Lot case",
    SeedAnchoredCanonical(reducer, true));
  CTGKGridModeResetOrchestrator reset_two;
  Tests.AssertTrue(
    "orchestrator reinitialized",
    reset_two.Initialize(
      reducer,
      port,
      &owner,
      storage,
      source,
      g_instance,
      g_symbol,
      g_magic));
  string lot_key = "";
  string lot_stage = "";
  Tests.AssertFalse(
    "changed Fixed Lot refused",
    reset_two.RequestReset(
      TGK_GRID_MODE_SELL,
      g_step,
      g_lower,
      g_upper,
      0.02,
      lot_key,
      lot_stage));
  Tests.AssertEqualString(
    "Fixed Lot refusal stage",
    lot_stage,
    "FIXED_LOT_CHANGE_UNSUPPORTED");
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("Same-mode target is rejected");
  string same_key = "";
  string same_stage = "";
  Tests.AssertFalse(
    "same mode refused",
    reset_two.RequestReset(
      TGK_GRID_MODE_BUY,
      g_step,
      g_lower,
      g_upper,
      g_lot,
      same_key,
      same_stage));
  Tests.AssertEqualString(
    "same mode refusal stage",
    same_stage,
    "TARGET_INVALID");
  Tests.EndTest();

  // -------------------------------------------------------------------------
  Tests.BeginTest("No close is sent when no owned Position exists");
  Tests.AssertEqualInt(
    "fake port never closed",
    port.close_calls,
    0);
  Tests.EndTest();

  mirror.DeleteState(64);
  storage.DeleteAllFilesForTest();
  GlobalVariablesFlush();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
