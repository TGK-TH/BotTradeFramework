#property strict
#property version   "1.00"
#property description "WP-06D Mirror feasibility tests MT-2..MT-8; no trading."

// WP-06D no-trade suite for the Lifecycle Mirror repair path.
//
// Every case drives the real Bootstrap adapter (GridBootstrapRecovery.mqh)
// against the real canonical Snapshot Storage / Reducer / Journal and the real
// Lifecycle Mirror persistence (Terminal Global Variables). The account is a
// fake read-only source that always reports zero Positions, so no Trade
// Request, Close or Position mutation is ever possible from this program: it
// has no trade API dependency at all.
//
// The canonical state is seeded the same way the other WP-06D suites do it:
// a legacy anchored STATE v1 payload, a D-06-04 Fixed Lot migration, then the
// approved record types 10/11 (MODE_RESET_REQUESTED / MODE_RESET_COMMITTED)
// appended to the Journal. The result is exactly the durable shape a crash
// after a committed Mode Reset leaves behind: anchored history replaced by an
// anchorless Config Epoch N+1 with a committed reset key.
//
// Cases map to Docs/EAs/Grid/WorkPackages/WP-06/WP-06D/TEST_PLAN.md:
//   MT-2 Anchorless canonical + Mirror absent
//   MT-3 Schema 2 Bounds/Epoch comparison and legacy Schema 1 read
//   MT-4 Injected Mirror Save failure
//   MT-5 Missing commit marker / partially written fields
//   MT-6 Canonical immutability during repair
//   MT-7 Repeated serialized repair failures
//   MT-8 Cross-version schema behaviour and GV namespace isolation

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridRuntimeGates.mqh>
#include <BotTrade/Grid/GridRuntimeWorkerDispatch.mqh>

CTGKTestRunner Tests;

string g_symbol;
long g_magic = 710480;
double g_step = 5.0;
double g_lower = 3980.0;
double g_upper = 4020.0;
double g_anchor = 4000.0;
double g_lot = 0.01;

// Committed Mode Reset target (record type 11).
double g_target_step = 10.0;
double g_target_lower = 3900.0;
double g_target_upper = 4100.0;
string g_reset_key = "MRKEY1";

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// The exact, delimiter-terminated Global Variable prefix of one isolated
// instance, taken from the production persistence implementation. The test
// never re-formats the namespace: CTGKGridPersistence::NamespacePrefix() is the
// single source of truth, so a future format change cannot drift away from what
// this cleanup proof checks. The trailing separator is what makes instance
// "ABC" never match the key of a different instance such as "ABC2".
string MirrorPrefixFor(string instance_id)
{
  CTGKGridPersistence mirror;
  if(!mirror.Initialize(g_symbol, instance_id))
    return "";

  return mirror.NamespacePrefix();
}

// One individual Mirror key of an instance (production namespace + suffix).
// MT-5 and MT-8 must remove or partially write individual keys, which the
// persistence API deliberately does not expose. The namespace itself still
// comes from MirrorPrefixFor(), never from a second format string.
string MirrorKeyFor(string instance_id, string suffix)
{
  string prefix = MirrorPrefixFor(instance_id);
  if(prefix == "")
    return "";

  return prefix + suffix;
}

// Collects every Terminal Global Variable name under one exact instance
// prefix. GlobalVariablesTotal()/GlobalVariableName() are the only enumeration
// the platform offers. Returns false when the scan is not known to be complete:
// a name that cannot be read makes the whole enumeration fail, because an
// incomplete scan must never be interpreted as "this namespace is empty".
bool CollectKeysWithPrefix(string prefix, string &names[])
{
  ArrayResize(names, 0);
  if(prefix == "")
    return false;

  int total = GlobalVariablesTotal();
  for(int i = 0; i < total; i++)
  {
    ResetLastError();
    string name = GlobalVariableName(i);
    if(name == "")
    {
      // The MQL5 Reference documents NULL plus a non-zero error for an index
      // that cannot be read, and offers no separate reliable signal for a
      // legitimately empty name. Fail closed instead of skipping the index and
      // reporting a partial list as complete.
      PrintFormat(
        "Mirror repair test: GlobalVariableName(%d) failed (error=%d); "
        "namespace enumeration is incomplete for %s",
        i,
        GetLastError(),
        prefix);
      ArrayResize(names, 0);
      return false;
    }

    if(StringFind(name, prefix) != 0)
      continue;

    int count = ArraySize(names);
    ArrayResize(names, count + 1, 16);
    names[count] = name;
  }

  return true;
}

// Complete count of the names under one prefix. Returns false when the
// enumeration itself failed, so an empty namespace (a successful count of 0)
// and an unreadable scan can never be confused.
bool CountKeysWithPrefix(string prefix, int &count)
{
  count = 0;
  string names[];
  if(!CollectKeysWithPrefix(prefix, names))
    return false;

  count = ArraySize(names);
  return true;
}

// Deletes exactly the names collected under one prefix. The names are collected
// before any deletion because deleting a Global Variable changes the
// enumeration indices. Cleanup passes only when every deletion succeeded, the
// flush was issued, and a fresh complete enumeration proves zero matching keys
// (GlobalVariablesFlush() itself is void and reports no status).
bool DeleteKeysWithPrefix(string prefix)
{
  string names[];
  if(!CollectKeysWithPrefix(prefix, names))
    return false;

  int count = ArraySize(names);
  for(int i = 0; i < count; i++)
  {
    ResetLastError();
    if(!GlobalVariableDel(names[i]))
    {
      PrintFormat(
        "Mirror repair test: GlobalVariableDel(%s) failed (error=%d)",
        names[i],
        GetLastError());
      return false;
    }
  }

  GlobalVariablesFlush();

  int remaining = -1;
  if(!CountKeysWithPrefix(prefix, remaining))
    return false;

  return remaining == 0;
}

// Canonical Snapshot/Journal files of one instance. The storage API deletes the
// generations it knows; this enumeration is the extra proof that no file with
// this instance's exact file stem survived.
int CollectStoredFiles(string file_stem, string &names[])
{
  ArrayResize(names, 0);
  if(file_stem == "")
    return 0;

  string found = "";
  long handle = FileFindFirst(file_stem + "_*", found);
  if(handle == INVALID_HANDLE)
    return 0;

  do
  {
    if(found == "")
      continue;

    int count = ArraySize(names);
    ArrayResize(names, count + 1, 16);
    names[count] = found;
  }
  while(FileFindNext(handle, found));

  FileFindClose(handle);
  return ArraySize(names);
}

bool HasStoredFiles(string file_stem)
{
  string names[];
  return CollectStoredFiles(file_stem, names) > 0;
}

bool DeleteStoredFiles(string file_stem)
{
  string names[];
  int count = CollectStoredFiles(file_stem, names);
  for(int i = 0; i < count; i++)
  {
    if(!FileDelete(names[i]))
      return false;
  }

  return true;
}

// Removes exactly one isolated instance namespace: its canonical Snapshot /
// Journal files and every Mirror key, including keys the fixed DeleteState()
// field/level list does not know. Returns true only when a fresh reopen proves
// nothing is committed and no key or file with this instance's exact prefix
// survived.
bool CleanupInstance(string instance_id)
{
  if(instance_id == "")
    return false;

  CTGKGridPersistence mirror;
  if(!mirror.Initialize(g_symbol, instance_id))
    return false;
  if(!mirror.DeleteState(64))
    return false;

  // DeleteState() covers the 17 current fields and lv.0..lv.63 only. The
  // exact-prefix sweep is what proves a future field, an unknown suffix or a
  // level key above that range is removed too.
  if(!DeleteKeysWithPrefix(MirrorPrefixFor(instance_id)))
    return false;

  CTGKGridEntryMappingSnapshotStorage storage;
  if(!storage.Initialize(g_symbol, instance_id))
    return false;
  if(!storage.DeleteAllFilesForTest())
    return false;

  string file_stem = storage.FileStem();
  if(!DeleteStoredFiles(file_stem))
    return false;
  if(HasStoredFiles(file_stem))
    return false;

  CTGKGridEntryMappingSnapshotStorage reloaded;
  if(!reloaded.Initialize(g_symbol, instance_id))
    return false;

  return !reloaded.HasCommittedState();
}

// Every instance this program created, so the suite can clean up even when a
// case returned early. Assertions never abort execution, but the registry is
// the safety net that does not depend on reaching the end of a test body.
string g_instances[];
int g_instance_count = 0;

void RegisterInstance(string instance_id)
{
  for(int i = 0; i < g_instance_count; i++)
  {
    if(g_instances[i] == instance_id)
      return;
  }

  ArrayResize(g_instances, g_instance_count + 1, 16);
  g_instances[g_instance_count] = instance_id;
  g_instance_count++;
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

// Fake read-only account source. The account is always empty, which is the
// only account state this suite needs (repair never reads Positions).
class CEmptyPositionSource : public CTGKGridOpenPositionSource
{
public:
  virtual bool TotalPositions(int &total)
  {
    total = 0;
    return true;
  }
};

// One outcome of one invocation of the production worker dispatcher (MT-7).
struct STGKGridSerializedCycleOutcome
{
  bool gates_known;                     // the gate state was derived
  STGKGridRuntimeGateState gates;       // the state the dispatcher consumed
  ENUM_TGK_GRID_RUNTIME_WORKER worker;  // the dispatcher's decision
  int  mirror_cycles;                   // Mirror repair worker invocations
  int  mode_reset_cycles;               // Mode Reset worker invocations
  int  runtime_cycles;                  // runtime-ready chain invocations
  int  repair_attempts;                 // repair attempts in this invocation
  bool repair_succeeded;
  ENUM_TGK_GRID_BOOTSTRAP_STATUS status_after;
};

// The no-trade side of the shared dispatch seam. It holds only the Bootstrap
// adapter and is structurally incapable of sending a Trade Request. Its
// per-invocation counters are what MT-7 asserts, so "no other worker was
// dispatched" is measured on the worker the production dispatcher actually
// invoked.
class CMirrorWorkerPort : public CTGKGridRuntimeWorkerPort
{
public:
  CTGKGridBootstrapRecovery *bootstrap;
  int mirror_cycles;
  int mode_reset_cycles;
  int runtime_cycles;
  int repair_attempts;
  bool repair_succeeded;
  long total_repair_attempts;

  CMirrorWorkerPort()
  {
    bootstrap = NULL;
    mirror_cycles = 0;
    mode_reset_cycles = 0;
    runtime_cycles = 0;
    repair_attempts = 0;
    repair_succeeded = false;
    total_repair_attempts = 0;
  }

  void BeginInvocation()
  {
    mirror_cycles = 0;
    mode_reset_cycles = 0;
    runtime_cycles = 0;
    repair_attempts = 0;
    repair_succeeded = false;
  }

  // The Mirror repair worker body (TGK_GridV1.mq5 RunMirrorRepairCycle): at
  // most one attempt per invocation, and the full Bootstrap re-runs from the
  // proven Mirror before the stage may advance.
  virtual void OnMirrorRepairCycle()
  {
    mirror_cycles++;
    if(bootstrap == NULL)
      return;
    if(!bootstrap.HasPendingMirrorRepair())
      return;

    repair_attempts++;
    total_repair_attempts++;
    repair_succeeded = bootstrap.RunMirrorRepair();
    if(repair_succeeded)
      RunBootstrap();
  }

  virtual void OnModeResetCycle() { mode_reset_cycles++; }
  virtual void OnRuntimeWorkers() { runtime_cycles++; }

  void RunBootstrap()
  {
    if(bootstrap == NULL)
      return;

    STGKGridBootstrapInputs inputs;
    inputs.mode = TGK_GRID_MODE_BUY;
    inputs.grid_step = g_step;
    inputs.lower_bound = g_lower;
    inputs.upper_bound = g_upper;
    inputs.fixed_lot = g_lot;
    bootstrap.Run(inputs, g_anchor - 0.5, g_anchor + 0.5);
  }
};

// One isolated canonical store, Mirror namespace and adapter per case.
class CMirrorHarness
{
public:
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CEmptyPositionSource source;
  CTGKGridBootstrapRecovery bootstrap;
  CMirrorWorkerPort workers;
  STGKGridRuntimeGateState gates;
  string instance;

  CMirrorHarness()
  {
    instance = "";
  }

  string MirrorKey(string suffix)
  {
    return MirrorKeyFor(instance, suffix);
  }

  string MirrorPrefix()
  {
    return MirrorPrefixFor(instance);
  }

  bool Prepare(string instance_id)
  {
    instance = instance_id;
    RegisterInstance(instance);

    if(!storage.Initialize(g_symbol, instance))
      return false;
    storage.DeleteAllFilesForTest();

    CTGKGridPersistence mirror;
    if(mirror.Initialize(g_symbol, instance))
      mirror.DeleteState(64);
    // An incomplete or failed sweep is not an empty namespace: a case must not
    // start on top of leftovers it could later be blamed for.
    if(!DeleteKeysWithPrefix(MirrorPrefixFor(instance)))
      return false;

    if(!storage.Initialize(g_symbol, instance))
      return false;

    if(!ReopenAdapter())
      return false;

    workers.bootstrap = &bootstrap;
    ApplyGates();
    return true;
  }

  bool ReopenAdapter()
  {
    if(!bootstrap.Initialize(
         storage,
         reducer,
         coordinator,
         source,
         instance,
         g_symbol,
         g_magic))
      return false;

    ApplyGates();
    return true;
  }

  bool Cleanup()
  {
    return CleanupInstance(instance);
  }

  long RepairAttempts()
  {
    return workers.total_repair_attempts;
  }

  // The production gate derivation (TGK_GridV1.mq5 ApplyRuntimeGates). The
  // dispatcher consumes exactly these flags; the POST_RESET runtime is inactive
  // in every case of this suite.
  void ApplyGates()
  {
    if(!TGKGridResolveRuntimeGates(
         bootstrap.Status(),
         false,
         TGK_GRID_POST_RESET_BLOCKED,
         gates))
    {
      gates.runtime_ready = false;
      gates.normal_entry_open = false;
      gates.post_reset_entry_open = false;
      gates.mirror_repair_active = false;
      gates.mode_reset_active = false;
      gates.anchor_refresh_active = false;
    }
  }

  // One invocation of the SAME production worker dispatcher that OnTick() and
  // OnTimer() reach through RunRuntimeCycle() (GridRuntimeWorkerDispatch.mqh).
  // The gate state is the one ApplyGates() derived, exactly like the EA, so the
  // worker order and the exclusive ownership of the cycle while repair is
  // pending are production code and not a second implementation.
  //
  // This is a direct invocation of the shared worker seam, not an
  // operating-system timer event: the no-trade harness cannot create one.
  bool RunWorkerCycle(STGKGridSerializedCycleOutcome &outcome)
  {
    outcome.gates_known = true;
    outcome.gates = gates;
    outcome.worker = TGK_GRID_RUNTIME_WORKER_NONE;
    outcome.mirror_cycles = 0;
    outcome.mode_reset_cycles = 0;
    outcome.runtime_cycles = 0;
    outcome.repair_attempts = 0;
    outcome.repair_succeeded = false;
    outcome.status_after = bootstrap.Status();

    workers.BeginInvocation();
    outcome.worker = TGKGridRunSerializedRuntimeCycle(
      gates,
      false,
      workers);

    outcome.mirror_cycles = workers.mirror_cycles;
    outcome.mode_reset_cycles = workers.mode_reset_cycles;
    outcome.runtime_cycles = workers.runtime_cycles;
    outcome.repair_attempts = workers.repair_attempts;
    outcome.repair_succeeded = workers.repair_succeeded;
    outcome.status_after = bootstrap.Status();

    // A proven Mirror re-ran the Bootstrap inside the repair worker, so the
    // gates follow that new status exactly like the EA does.
    ApplyGates();
    return true;
  }

  // Legacy canonical STATE v1 payload: anchored, 18 header fields, 8 Levels
  // and no Fixed Lot.
  string BuildLegacyPayload()
  {
    string payload = StringFormat(
      "v1|STATE|%s|%I64d|%s|0|1|BUY|%s|%s|%s|%s|9|0|0|0|8|0",
      g_symbol,
      g_magic,
      instance,
      DoubleToString(g_step, 16),
      DoubleToString(g_lower, 16),
      DoubleToString(g_upper, 16),
      DoubleToString(g_anchor, 16));

    for(int level_index = 0; level_index < 8; level_index++)
      payload += "|L" + HexEncode(
        StringFormat("1|%d|0", level_index));

    return payload;
  }

  bool SeedLegacyState()
  {
    return storage.Bootstrap(BuildLegacyPayload(), 0);
  }

  // Schema 2 Mirror that matches the anchored, migrated canonical state.
  bool SeedAnchoredMirror(double fixed_lot)
  {
    STGKGridInstanceData data;
    data.instance_id = instance;
    data.symbol = g_symbol;
    data.magic_number = g_magic;
    data.mode = TGK_GRID_MODE_BUY;
    data.state = TGK_GRID_STATE_ACTIVE;
    data.anchor_price = g_anchor;
    data.grid_step_price = g_step;
    data.fixed_lot = fixed_lot;
    data.reset_reason = TGK_GRID_RESET_NONE;
    data.pending_mode = TGK_GRID_MODE_BUY;
    data.pending_grid_step_price = g_step;
    data.pending_magic_number = g_magic;
    data.level_count = 8;
    data.last_state_change = (datetime)1760000000;
    data.mirror_schema_version = TGK_GRID_MIRROR_SCHEMA_CURRENT;
    data.lower_bound = g_lower;
    data.upper_bound = g_upper;
    data.config_epoch = 1;
    return SaveMirror(data);
  }

  // Schema 2 Mirror shaped like the committed anchorless projection, with the
  // caller choosing the values so one field at a time can disagree.
  bool SeedAnchorlessMirror(
    ENUM_TGK_GRID_MODE mode,
    double step,
    double lower_bound,
    double upper_bound,
    long config_epoch)
  {
    STGKGridInstanceData data;
    data.instance_id = instance;
    data.symbol = g_symbol;
    data.magic_number = g_magic;
    data.mode = mode;
    data.state = TGK_GRID_STATE_WAIT_INITIAL_ENTRY;
    data.anchor_price = 0.0;
    data.grid_step_price = step;
    data.fixed_lot = g_lot;
    data.reset_reason = TGK_GRID_RESET_NONE;
    data.pending_mode = mode;
    data.pending_grid_step_price = step;
    data.pending_magic_number = g_magic;
    data.level_count = 0;
    data.last_state_change = (datetime)1760000000;
    data.mirror_schema_version = TGK_GRID_MIRROR_SCHEMA_CURRENT;
    data.lower_bound = lower_bound;
    data.upper_bound = upper_bound;
    data.config_epoch = config_epoch;
    return SaveMirror(data);
  }

  // Stale Mirror left over from before the Mode Reset commit.
  bool SeedStaleMirror()
  {
    return SeedAnchoredMirror(g_lot);
  }

  bool SaveMirror(STGKGridInstanceData &data)
  {
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;
    return mirror.Save(data);
  }

  // Legacy Schema 1 Mirror written key by key: it has no Bounds and no Config
  // Epoch, which is exactly what the new build must not trust.
  bool SeedSchemaOneMirror(
    ENUM_TGK_GRID_MODE mode,
    ENUM_TGK_GRID_STATE state,
    double step,
    double anchor,
    double fixed_lot,
    int level_count)
  {
    GlobalVariableDel(MirrorKey("commit"));
    GlobalVariableSet(MirrorKey("schema"), 1.0);
    GlobalVariableSet(MirrorKey("magic"), (double)g_magic);
    GlobalVariableSet(MirrorKey("mode"), (double)mode);
    GlobalVariableSet(MirrorKey("state"), (double)state);
    GlobalVariableSet(MirrorKey("anchor"), anchor);
    GlobalVariableSet(MirrorKey("step"), step);
    GlobalVariableSet(MirrorKey("lot"), fixed_lot);
    GlobalVariableSet(MirrorKey("reset_reason"), 0.0);
    GlobalVariableSet(MirrorKey("pending_mode"), (double)mode);
    GlobalVariableSet(MirrorKey("pending_step"), step);
    GlobalVariableSet(MirrorKey("pending_magic"), (double)g_magic);
    GlobalVariableSet(MirrorKey("level_count"), (double)level_count);
    GlobalVariableSet(MirrorKey("state_time"), 1760000000.0);
    GlobalVariableSet(MirrorKey("commit"), 1760000000.0);
    GlobalVariablesFlush();
    return GlobalVariableCheck(MirrorKey("commit"));
  }

  bool DeleteMirror()
  {
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;
    return mirror.DeleteState(64);
  }

  bool DeleteMirrorKey(string suffix)
  {
    GlobalVariableDel(MirrorKey(suffix));
    GlobalVariablesFlush();
    return !GlobalVariableCheck(MirrorKey(suffix));
  }

  bool HasMirrorKey(string suffix)
  {
    return GlobalVariableCheck(MirrorKey(suffix));
  }

  double MirrorRawValue(string suffix)
  {
    if(!GlobalVariableCheck(MirrorKey(suffix)))
      return -1.0;
    return GlobalVariableGet(MirrorKey(suffix));
  }

  bool ReadMirror(STGKGridInstanceData &data)
  {
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;
    return mirror.Restore(data);
  }

  bool ReadMirrorSchema(long &schema_version)
  {
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;
    return mirror.RestoreSchema(schema_version);
  }

  // Approved durable Mode Reset: intent (type 10) then the atomic commit
  // (type 11). The canonical projection becomes anchorless at Epoch 2.
  bool AppendModeResetRecords()
  {
    if(!storage.Append(
      TGK_GRID_MAPPING_RECORD_MODE_RESET_REQUESTED,
      StringFormat(
        "v1|MODE_RESET_REQUESTED|1|%s|SELL|%s|%s|%s|%s",
        g_reset_key,
        DoubleToString(g_target_step, 16),
        DoubleToString(g_target_lower, 16),
        DoubleToString(g_target_upper, 16),
        instance)))
      return false;

    return storage.Append(
      TGK_GRID_MAPPING_RECORD_MODE_RESET_COMMITTED,
      StringFormat(
        "v1|MODE_RESET_COMMITTED|1|2|%s|SELL|%s|%s|%s|%s",
        g_reset_key,
        DoubleToString(g_target_step, 16),
        DoubleToString(g_target_lower, 16),
        DoubleToString(g_target_upper, 16),
        instance));
  }

  // Legacy canonical state, D-06-04 migration, then a committed Mode Reset.
  bool SetupAnchorlessCommitted()
  {
    if(!SeedLegacyState())
      return false;
    if(!SeedAnchoredMirror(g_lot))
      return false;
    if(Run(g_lot) != TGK_GRID_BOOTSTRAP_READY)
      return false;
    if(!AppendModeResetRecords())
      return false;

    return ReopenAdapter();
  }

  ENUM_TGK_GRID_BOOTSTRAP_STATUS Run(double fixed_lot)
  {
    STGKGridBootstrapInputs inputs;
    inputs.mode = TGK_GRID_MODE_BUY;
    inputs.grid_step = g_step;
    inputs.lower_bound = g_lower;
    inputs.upper_bound = g_upper;
    inputs.fixed_lot = fixed_lot;

    ENUM_TGK_GRID_BOOTSTRAP_STATUS status =
      bootstrap.Run(inputs, g_anchor - 0.5, g_anchor + 0.5);
    ApplyGates();
    return status;
  }

  long Sequence()
  {
    return storage.LastSequence();
  }

  int JournalRecordCount()
  {
    string payload = "";
    long checkpoint = 0;
    STGKGridMappingJournalRecord records[];
    int count = 0;
    long next_sequence = 0;
    if(!storage.Replay(
      payload,
      checkpoint,
      records,
      count,
      next_sequence))
      return -1;

    return count;
  }

  bool ReplayInto(CTGKGridEntryMappingReducer &target)
  {
    string payload = "";
    long checkpoint = 0;
    STGKGridMappingJournalRecord records[];
    int count = 0;
    long next_sequence = 0;
    if(!storage.Replay(
      payload,
      checkpoint,
      records,
      count,
      next_sequence))
      return false;

    if(!target.Initialize(g_symbol, g_magic, instance))
      return false;

    if(!target.RestoreSnapshot(payload, checkpoint))
      return false;

    return target.Replay(records, count);
  }

  bool ExportCanonical(string &payload, long &checkpoint)
  {
    CTGKGridEntryMappingReducer fresh;
    if(!ReplayInto(fresh))
      return false;

    checkpoint = fresh.LastSequence();
    return fresh.ExportSnapshot(payload);
  }
};

// Proves one instance namespace is empty after cleanup by enumerating every
// Terminal Global Variable under that instance's exact delimiter-terminated
// prefix, so an unknown future suffix or a level key above the fixed delete
// range cannot survive unnoticed. Canonical files are re-checked by a fresh
// storage open, so an in-memory flag cannot stand in for what is stored.
void AssertNamespaceCleaned(string instance_id, string label)
{
  string prefix = MirrorPrefixFor(instance_id);
  string names[];
  bool complete = CollectKeysWithPrefix(prefix, names);
  Tests.AssertTrue(
    label + ": the instance namespace was enumerated completely",
    complete);
  // -1 marks an incomplete scan, so a failed enumeration can never be reported
  // as a clean namespace with 0 keys.
  Tests.AssertEqualInt(
    label + ": no Global Variable remains under the exact instance prefix",
    complete ? ArraySize(names) : -1,
    0);

  CTGKGridEntryMappingSnapshotStorage reloaded;
  Tests.AssertTrue(
    label + ": namespace reopens after cleanup",
    reloaded.Initialize(g_symbol, instance_id));
  Tests.AssertFalse(
    label + ": no committed canonical state remains",
    reloaded.HasCommittedState());
  Tests.AssertFalse(
    label + ": no canonical Snapshot/Journal file remains",
    HasStoredFiles(reloaded.FileStem()));
}

// Per-case cleanup: removes only this case's namespace, then verifies it.
void CleanupAndVerify(CMirrorHarness &h, string label)
{
  Tests.AssertTrue(label + ": cleanup succeeded", h.Cleanup());
  AssertNamespaceCleaned(h.instance, label);
}

// Suite-level safety net. It runs even when a case left its assertion path
// early, so no case can leave Terminal Global Variables or files behind.
void CleanupRegisteredInstances()
{
  for(int i = 0; i < g_instance_count; i++)
  {
    Tests.AssertTrue(
      "registry cleanup " + g_instances[i],
      CleanupInstance(g_instances[i]));
    AssertNamespaceCleaned(g_instances[i], "registry " + g_instances[i]);
  }
}

// Silent variant for OnDeinit: it runs after the suite summary, so it must not
// report assertions. It is only a last-resort removal of this program's own
// instance namespaces.
void ForceCleanupRegisteredInstances()
{
  for(int i = 0; i < g_instance_count; i++)
    CleanupInstance(g_instances[i]);
}

// The production worker-gate decision for a Bootstrap status, with the
// POST_RESET runtime inactive (repair must never depend on it).
STGKGridRuntimeGateState GatesForStatus(
  ENUM_TGK_GRID_BOOTSTRAP_STATUS status)
{
  STGKGridRuntimeGateState gates;
  TGKGridResolveRuntimeGates(
    status,
    false,
    TGK_GRID_POST_RESET_BLOCKED,
    gates);
  return gates;
}

void AssertRepairOnlyGates(ENUM_TGK_GRID_BOOTSTRAP_STATUS status)
{
  STGKGridRuntimeGateState gates = GatesForStatus(status);
  Tests.AssertTrue("repair worker owns the cycle", gates.mirror_repair_active);
  Tests.AssertFalse("runtime is not ready during repair", gates.runtime_ready);
  Tests.AssertFalse("Normal Entry stays closed during repair", gates.normal_entry_open);
  Tests.AssertFalse("no POST_RESET request during repair", gates.post_reset_entry_open);
}

// Asserts one whole failed repair invocation of the shared production
// dispatcher, so each MT-7 cycle boundary is proven on its own evidence.
void AssertFailedRepairCycle(
  CMirrorHarness &h,
  string label,
  STGKGridSerializedCycleOutcome &outcome,
  long expected_attempts,
  long sequence_before)
{
  Tests.AssertTrue(
    label + ": the gate state was derived by the production resolver",
    outcome.gates_known);
  Tests.AssertEqualInt(
    label + ": the production dispatcher selected the Mirror repair worker",
    (int)outcome.worker,
    (int)TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR);
  Tests.AssertEqualInt(
    label + ": the repair worker was invoked exactly once",
    outcome.mirror_cycles,
    1);
  Tests.AssertEqualInt(
    label + ": exactly one repair attempt in the invocation",
    outcome.repair_attempts,
    1);
  Tests.AssertEqualLong(
    label + ": cumulative attempts advanced by exactly one",
    h.RepairAttempts(),
    expected_attempts);
  Tests.AssertFalse(label + ": the repair failed", outcome.repair_succeeded);
  Tests.AssertEqualInt(
    label + ": no Mode Reset worker was dispatched",
    outcome.mode_reset_cycles,
    0);
  Tests.AssertEqualInt(
    label + ": no runtime worker was dispatched",
    outcome.runtime_cycles,
    0);
  Tests.AssertEqualInt(
    label + ": status after the invocation is WAIT_MIRROR_REPAIR",
    (int)outcome.status_after,
    (int)TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  Tests.AssertEqualInt(
    label + ": stage is MIRROR_REPAIR",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_MIRROR_REPAIR);
  Tests.AssertTrue(
    label + ": repair stays armed",
    h.bootstrap.HasPendingMirrorRepair());
  Tests.AssertTrue(
    label + ": the repair gate still owns the cycle",
    outcome.gates.mirror_repair_active);
  Tests.AssertFalse(
    label + ": runtime is not ready",
    outcome.gates.runtime_ready);
  Tests.AssertFalse(
    label + ": Normal Entry stays closed",
    outcome.gates.normal_entry_open);
  Tests.AssertFalse(
    label + ": no POST_RESET request",
    outcome.gates.post_reset_entry_open);
  Tests.AssertEqualLong(
    label + ": no journal record and no Trade Request",
    h.Sequence(),
    sequence_before);
  Tests.AssertEqualInt(
    label + ": no canonical request",
    h.reducer.RequestCount(),
    0);
  Tests.AssertEqualInt(
    label + ": no canonical mapping",
    h.reducer.PositionCount(),
    0);
  Tests.AssertFalse(label + ": mirror still absent", h.HasMirrorKey("commit"));
  AssertNoHydration(h);
}

// "No geometry hydration" is proven against the committed projection: the
// Runtime never matches the anchorless Config Epoch N+1 geometry, and no
// reconciliation gate was opened for it.
void AssertNoHydration(CMirrorHarness &h)
{
  Tests.AssertFalse(
    "no reconciliation gate was opened",
    h.coordinator.IsReconciliationPending());
  Tests.AssertFalse(
    "anchorless geometry was never hydrated",
    h.coordinator.MatchesGridContext(
      g_symbol,
      g_magic,
      TGK_GRID_MODE_SELL,
      2));
}

void AssertMirrorMatchesCommittedProjection(CMirrorHarness &h)
{
  STGKGridInstanceData data;
  bool restored = h.ReadMirror(data);
  Tests.AssertTrue("mirror readable after repair", restored);
  if(!restored)
    return;

  Tests.AssertEqualInt(
    "repaired schema is 2",
    (int)data.mirror_schema_version,
    TGK_GRID_MIRROR_SCHEMA_CURRENT);
  Tests.AssertEqualInt(
    "repaired mode is the committed target",
    (int)data.mode,
    (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualDouble("repaired step", data.grid_step_price, g_target_step, 0.00000001);
  Tests.AssertEqualDouble("repaired lower bound", data.lower_bound, g_target_lower, 0.00000001);
  Tests.AssertEqualDouble("repaired upper bound", data.upper_bound, g_target_upper, 0.00000001);
  Tests.AssertEqualLong("repaired config epoch", data.config_epoch, 2);
  Tests.AssertEqualDouble("fixed lot preserved", data.fixed_lot, g_lot, 0.00000001);
  Tests.AssertEqualInt(
    "anchorless mirror state",
    (int)data.state,
    (int)TGK_GRID_STATE_WAIT_INITIAL_ENTRY);
  Tests.AssertEqualInt("no anchor in the mirrored geometry", data.level_count, 0);
}

// ---------------------------------------------------------------------------
// MT-2 — Anchorless canonical after a committed Mode Reset, Mirror absent
// ---------------------------------------------------------------------------

void RunMT2MirrorAbsentBeforeRepair()
{
  Tests.BeginTest("MT-2 anchorless canonical with Mirror absent repairs before any hydration");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT2A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());
  Tests.AssertTrue("mirror removed", h.DeleteMirror());
  Tests.AssertFalse("mirror is absent", h.HasMirrorKey("commit"));

  // The Mirror cannot be written, so the gate must park and prove nothing.
  h.bootstrap.SetMirrorSaveFailureForTest(true);
  long sequence_before = h.Sequence();

  Tests.AssertEqualInt(
    "status is WAIT_MIRROR_REPAIR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  Tests.AssertEqualString("status text", h.bootstrap.StatusText(), "WAIT_MIRROR_REPAIR");
  Tests.AssertEqualInt(
    "stage is MIRROR_REPAIR",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_MIRROR_REPAIR);
  Tests.AssertEqualString(
    "verdict is ABSENT, not a silent pass",
    h.bootstrap.MirrorVerdictText(),
    "ABSENT");
  AssertRepairOnlyGates(TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  AssertNoHydration(h);

  // No geometry, no POST_RESET Intent and no Trade Request before repair.
  Tests.AssertEqualLong(
    "no journal record was appended before repair",
    h.Sequence(),
    sequence_before);
  Tests.AssertEqualInt("no canonical request", h.reducer.RequestCount(), 0);
  Tests.AssertEqualInt("no canonical mapping", h.reducer.PositionCount(), 0);

  // The same production worker dispatcher OnTick()/OnTimer() reach owns the
  // retry and proves the Mirror; the test body never calls the repair method
  // as a substitute for that worker.
  h.bootstrap.SetMirrorSaveFailureForTest(false);
  STGKGridSerializedCycleOutcome repair_cycle;
  Tests.AssertTrue("repair worker cycle ran", h.RunWorkerCycle(repair_cycle));
  Tests.AssertEqualInt(
    "the production dispatcher selected the repair worker",
    (int)repair_cycle.worker,
    (int)TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR);
  Tests.AssertEqualInt(
    "exactly one repair attempt in that invocation",
    repair_cycle.repair_attempts,
    1);
  Tests.AssertTrue("serialized repair succeeds", repair_cycle.repair_succeeded);
  Tests.AssertEqualInt(
    "status advances only after the read-back",
    (int)h.bootstrap.Status(),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(h);
  AssertNoHydration(h);
  Tests.AssertEqualLong("repair appended nothing", h.Sequence(), sequence_before);

  STGKGridPersistedConfigProjection config;
  bool has_config = false;
  Tests.AssertTrue(
    "anchorless projection readable",
    h.reducer.TryGetAnchorlessConfig(config, has_config));
  Tests.AssertTrue("canonical configuration exists", has_config);
  Tests.AssertTrue(
    "committed reset history recorded",
    h.reducer.HasCommittedModeReset());
  CleanupAndVerify(h, "MT-2");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-3 — Schema 2 Lower/Upper/Epoch comparison and legacy Schema 1 read
// ---------------------------------------------------------------------------

void RunMT3SchemaTwoComparison()
{
  Tests.BeginTest("MT-3 schema 2 compares Lower/Upper/Epoch exactly");

  // (a) wrong lower bound
  CMirrorHarness lower;
  Tests.AssertTrue("lower harness prepared", lower.Prepare("MT3A"));
  Tests.AssertTrue("lower canonical seeded", lower.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "lower bound mirror seeded",
    lower.SeedAnchorlessMirror(
      TGK_GRID_MODE_SELL,
      g_target_step,
      g_target_lower + 1.0,
      g_target_upper,
      2));
  Tests.AssertEqualInt(
    "lower-bound mismatch is repairable",
    (int)lower.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(lower);
  CleanupAndVerify(lower, "MT-3a");

  // (b) wrong upper bound
  CMirrorHarness upper;
  Tests.AssertTrue("upper harness prepared", upper.Prepare("MT3B"));
  Tests.AssertTrue("upper canonical seeded", upper.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "upper bound mirror seeded",
    upper.SeedAnchorlessMirror(
      TGK_GRID_MODE_SELL,
      g_target_step,
      g_target_lower,
      g_target_upper - 1.0,
      2));
  Tests.AssertEqualInt(
    "upper-bound mismatch is repairable",
    (int)upper.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(upper);
  CleanupAndVerify(upper, "MT-3b");

  // (c) wrong Config Epoch
  CMirrorHarness epoch;
  Tests.AssertTrue("epoch harness prepared", epoch.Prepare("MT3C"));
  Tests.AssertTrue("epoch canonical seeded", epoch.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "epoch mirror seeded",
    epoch.SeedAnchorlessMirror(
      TGK_GRID_MODE_SELL,
      g_target_step,
      g_target_lower,
      g_target_upper,
      1));
  Tests.AssertEqualInt(
    "epoch mismatch is repairable",
    (int)epoch.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(epoch);
  CleanupAndVerify(epoch, "MT-3c");
  Tests.EndTest();

  Tests.BeginTest("MT-3 legacy Schema 1 Mirror is readable and repairable only with reset history");

  // (d) Schema 1 Mirror + committed Mode Reset history
  CMirrorHarness legacy;
  Tests.AssertTrue("legacy harness prepared", legacy.Prepare("MT3D"));
  Tests.AssertTrue("legacy canonical seeded", legacy.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "schema 1 mirror seeded",
    legacy.SeedSchemaOneMirror(
      TGK_GRID_MODE_BUY,
      TGK_GRID_STATE_ACTIVE,
      g_step,
      g_anchor,
      g_lot,
      8));

  long schema_before = 0;
  Tests.AssertTrue("schema 1 mirror is readable", legacy.ReadMirrorSchema(schema_before));
  Tests.AssertEqualLong(
    "schema read is legacy 1",
    schema_before,
    TGK_GRID_MIRROR_SCHEMA_LEGACY);
  Tests.AssertEqualInt(
    "schema 1 is repaired from committed Canonical",
    (int)legacy.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(legacy);
  CleanupAndVerify(legacy, "MT-3d");

  // (e) Schema 1 Mirror + anchored Canonical without committed reset history
  CMirrorHarness anchored;
  Tests.AssertTrue("anchored harness prepared", anchored.Prepare("MT3E"));
  Tests.AssertTrue("anchored legacy state seeded", anchored.SeedLegacyState());
  Tests.AssertTrue("anchored mirror seeded", anchored.SeedAnchoredMirror(g_lot));
  Tests.AssertEqualInt(
    "migration reaches READY",
    (int)anchored.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue(
    "schema 1 mirror seeded over the migrated state",
    anchored.SeedSchemaOneMirror(
      TGK_GRID_MODE_BUY,
      TGK_GRID_STATE_ACTIVE,
      g_step,
      g_anchor,
      g_lot,
      8));
  Tests.AssertFalse(
    "no committed Mode Reset history",
    anchored.reducer.HasCommittedModeReset());
  Tests.AssertEqualInt(
    "no automatic repair without reset history",
    (int)anchored.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "failure stage is LIFECYCLE_MIRROR",
    (int)anchored.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);

  long schema_after = 0;
  Tests.AssertTrue("mirror still readable", anchored.ReadMirrorSchema(schema_after));
  Tests.AssertEqualLong(
    "legacy mirror was not upgraded without reset history",
    schema_after,
    TGK_GRID_MIRROR_SCHEMA_LEGACY);
  CleanupAndVerify(anchored, "MT-3e");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-4 — Injected Mirror Save failure
// ---------------------------------------------------------------------------

void RunMT4MirrorSaveFailure()
{
  Tests.BeginTest("MT-4 a failed Mirror save keeps every trade worker disabled");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT4A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());
  Tests.AssertTrue("stale mirror seeded", h.SeedStaleMirror());

  h.bootstrap.SetMirrorSaveFailureForTest(true);
  long sequence_before = h.Sequence();

  Tests.AssertEqualInt(
    "status is WAIT_MIRROR_REPAIR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  Tests.AssertEqualString(
    "verdict is a repairable mismatch",
    h.bootstrap.MirrorVerdictText(),
    "REPAIRABLE_CONFIG_MISMATCH");
  AssertRepairOnlyGates(TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  AssertNoHydration(h);

  STGKGridSerializedCycleOutcome retry_cycle;
  Tests.AssertTrue("serialized retry worker cycle ran", h.RunWorkerCycle(retry_cycle));
  Tests.AssertEqualInt(
    "the production dispatcher selected the repair worker",
    (int)retry_cycle.worker,
    (int)TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR);
  Tests.AssertEqualInt(
    "exactly one repair attempt in that invocation",
    retry_cycle.repair_attempts,
    1);
  Tests.AssertFalse(
    "serialized retry also fails while the write fails",
    retry_cycle.repair_succeeded);
  Tests.AssertEqualInt(
    "status stays WAIT_MIRROR_REPAIR",
    (int)h.bootstrap.Status(),
    (int)TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  Tests.AssertEqualLong("no journal record appended", h.Sequence(), sequence_before);

  // The stale Mirror keeps its old values: a failed save never publishes a
  // partially updated projection.
  STGKGridInstanceData stale;
  Tests.AssertTrue("stale mirror readable", h.ReadMirror(stale));
  Tests.AssertEqualInt(
    "stale mirror mode untouched",
    (int)stale.mode,
    (int)TGK_GRID_MODE_BUY);
  Tests.AssertEqualLong("stale mirror epoch untouched", stale.config_epoch, 1);
  Tests.AssertEqualDouble("stale mirror step untouched", stale.grid_step_price, g_step, 0.00000001);
  CleanupAndVerify(h, "MT-4");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-5 — Missing commit marker / partially written fields
// ---------------------------------------------------------------------------

void RunMT5PartialMirror()
{
  Tests.BeginTest("MT-5 missing commit marker is ABSENT and repaired, never accepted as values");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT5A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());
  Tests.AssertTrue("complete mirror seeded", h.SeedStaleMirror());

  // All fields present, commit marker removed: a crash between the field
  // writes and the marker.
  Tests.AssertTrue("commit marker removed", h.DeleteMirrorKey("commit"));
  Tests.AssertFalse("mirror no longer reports a snapshot", h.HasMirrorKey("commit"));
  Tests.AssertEqualInt(
    "status advances after an automatic repair",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  Tests.AssertEqualString(
    "the verdict was repaired, not assumed",
    h.bootstrap.MirrorVerdictText(),
    "MATCH");
  Tests.AssertTrue("commit marker restored", h.HasMirrorKey("commit"));
  AssertMirrorMatchesCommittedProjection(h);
  CleanupAndVerify(h, "MT-5a");
  Tests.EndTest();

  Tests.BeginTest("MT-5 partially written fields without a marker are ABSENT");
  CMirrorHarness partial;
  Tests.AssertTrue("partial harness prepared", partial.Prepare("MT5B"));
  Tests.AssertTrue("partial canonical seeded", partial.SetupAnchorlessCommitted());
  Tests.AssertTrue("mirror cleared", partial.DeleteMirror());

  // A save interrupted very early leaves a few fields and no marker.
  GlobalVariableSet(partial.MirrorKey("schema"), 2.0);
  GlobalVariableSet(partial.MirrorKey("magic"), (double)g_magic);
  GlobalVariableSet(partial.MirrorKey("mode"), (double)TGK_GRID_MODE_BUY);
  GlobalVariableSet(partial.MirrorKey("lot"), g_lot);
  GlobalVariablesFlush();

  Tests.AssertEqualInt(
    "partial mirror is repaired from Canonical",
    (int)partial.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  AssertMirrorMatchesCommittedProjection(partial);
  CleanupAndVerify(partial, "MT-5b");
  Tests.EndTest();

  Tests.BeginTest("MT-5 a committed but incomplete Schema 2 Mirror is UNREADABLE");
  CMirrorHarness broken;
  Tests.AssertTrue("broken harness prepared", broken.Prepare("MT5C"));
  Tests.AssertTrue("broken canonical seeded", broken.SetupAnchorlessCommitted());
  Tests.AssertTrue("complete mirror seeded", broken.SeedStaleMirror());
  Tests.AssertTrue(
    "required schema 2 field removed",
    broken.DeleteMirrorKey("lower_bound"));
  Tests.AssertTrue("commit marker still present", broken.HasMirrorKey("commit"));

  Tests.AssertEqualInt(
    "partial values are never accepted",
    (int)broken.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualString(
    "verdict is UNREADABLE",
    broken.bootstrap.MirrorVerdictText(),
    "UNREADABLE");
  Tests.AssertEqualInt(
    "failure stage is LIFECYCLE_MIRROR",
    (int)broken.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);
  Tests.AssertEqualDouble(
    "the broken mirror was not rewritten",
    broken.MirrorRawValue("config_epoch"),
    1.0,
    0.00000001);
  CleanupAndVerify(broken, "MT-5c");
  Tests.EndTest();

  Tests.BeginTest("MT-5 an absent Mirror without committed reset history fails closed");
  CMirrorHarness origin;
  Tests.AssertTrue("origin harness prepared", origin.Prepare("MT5D"));
  Tests.AssertTrue("origin legacy state seeded", origin.SeedLegacyState());
  Tests.AssertTrue("origin mirror seeded", origin.SeedAnchoredMirror(g_lot));
  Tests.AssertEqualInt(
    "origin migration reaches READY",
    (int)origin.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue("mirror removed", origin.DeleteMirror());
  Tests.AssertEqualInt(
    "no repair without the approved repair origin",
    (int)origin.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualString(
    "verdict is ABSENT",
    origin.bootstrap.MirrorVerdictText(),
    "ABSENT");
  Tests.AssertEqualInt(
    "failure stage is LIFECYCLE_MIRROR",
    (int)origin.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);
  CleanupAndVerify(origin, "MT-5d");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-6 — Canonical immutability during repair
// ---------------------------------------------------------------------------

void RunMT6CanonicalImmutable()
{
  Tests.BeginTest("MT-6 repair never changes Canonical epoch, config or journal");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT6A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());

  long sequence_before = h.Sequence();
  int records_before = h.JournalRecordCount();
  string payload_before = "";
  long checkpoint_before = 0;
  Tests.AssertTrue(
    "canonical exported before repair",
    h.ExportCanonical(payload_before, checkpoint_before));

  Tests.AssertTrue("mirror removed", h.DeleteMirror());
  Tests.AssertEqualInt(
    "repair completes",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);

  string payload_after = "";
  long checkpoint_after = 0;
  Tests.AssertTrue(
    "canonical exported after repair",
    h.ExportCanonical(payload_after, checkpoint_after));
  Tests.AssertEqualString("canonical snapshot unchanged", payload_after, payload_before);
  Tests.AssertEqualLong("canonical checkpoint unchanged", checkpoint_after, checkpoint_before);
  Tests.AssertEqualLong("journal sequence unchanged", h.Sequence(), sequence_before);
  Tests.AssertEqualInt("journal record count unchanged", h.JournalRecordCount(), records_before);

  STGKGridPersistedConfigProjection config;
  bool has_config = false;
  Tests.AssertTrue(
    "canonical projection readable",
    h.reducer.TryGetAnchorlessConfig(config, has_config));
  Tests.AssertTrue("canonical configuration exists", has_config);
  Tests.AssertEqualLong("config epoch unchanged", config.config_epoch, 2);
  Tests.AssertEqualInt("mode unchanged", (int)config.mode, (int)TGK_GRID_MODE_SELL);
  Tests.AssertEqualDouble("step unchanged", config.grid_step, g_target_step, 0.00000001);
  Tests.AssertEqualDouble("lower bound unchanged", config.lower_bound, g_target_lower, 0.00000001);
  Tests.AssertEqualDouble("upper bound unchanged", config.upper_bound, g_target_upper, 0.00000001);
  Tests.AssertEqualDouble("fixed lot unchanged", config.fixed_lot, g_lot, 0.00000001);
  Tests.AssertEqualInt("no mapping created", h.reducer.PositionCount(), 0);
  Tests.AssertEqualInt("no request created", h.reducer.RequestCount(), 0);
  CleanupAndVerify(h, "MT-6");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-7 — Repeated serialized repair failures
// ---------------------------------------------------------------------------

void RunMT7RepeatedRepairFailures()
{
  Tests.BeginTest("MT-7 three separate serialized cycles keep the gate closed");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT7A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());
  Tests.AssertTrue("mirror removed", h.DeleteMirror());

  h.bootstrap.SetMirrorSaveFailureForTest(true);
  Tests.AssertEqualInt(
    "startup evaluation parks at WAIT_MIRROR_REPAIR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR);
  Tests.AssertTrue("repair stays armed", h.bootstrap.HasPendingMirrorRepair());
  Tests.AssertEqualLong(
    "no repair attempt happened before the first invocation",
    h.RepairAttempts(),
    0);

  long sequence_before = h.Sequence();
  int records_before = h.JournalRecordCount();

  // Three individually identifiable invocations of the same production worker
  // dispatcher OnTick()/OnTimer() reach. There is no loop: each boundary is a
  // separate statement, so the evidence of every failed cycle stands alone.

  // Cycle 1
  STGKGridSerializedCycleOutcome cycle1;
  Tests.AssertTrue("cycle 1: worker cycle ran", h.RunWorkerCycle(cycle1));
  AssertFailedRepairCycle(h, "cycle 1", cycle1, 1, sequence_before);

  // Cycle 2
  STGKGridSerializedCycleOutcome cycle2;
  Tests.AssertTrue("cycle 2: worker cycle ran", h.RunWorkerCycle(cycle2));
  AssertFailedRepairCycle(h, "cycle 2", cycle2, 2, sequence_before);

  // Cycle 3
  STGKGridSerializedCycleOutcome cycle3;
  Tests.AssertTrue("cycle 3: worker cycle ran", h.RunWorkerCycle(cycle3));
  AssertFailedRepairCycle(h, "cycle 3", cycle3, 3, sequence_before);

  Tests.AssertEqualLong(
    "three separate invocations made exactly three attempts",
    h.RepairAttempts(),
    3);
  Tests.AssertTrue(
    "repair is still armed after three failures",
    h.bootstrap.HasPendingMirrorRepair());
  Tests.AssertEqualInt(
    "journal record count unchanged after the failed invocations",
    h.JournalRecordCount(),
    records_before);
  Tests.AssertEqualLong("journal sequence unchanged", h.Sequence(), sequence_before);
  Tests.AssertEqualInt(
    "no canonical request exists after three failures",
    h.reducer.RequestCount(),
    0);
  Tests.AssertEqualInt(
    "no canonical mapping exists after three failures",
    h.reducer.PositionCount(),
    0);

  // The recovery cycle is a later invocation of that same production worker;
  // the test body never calls the repair method in its place.
  h.bootstrap.SetMirrorSaveFailureForTest(false);
  STGKGridSerializedCycleOutcome recovered;
  Tests.AssertTrue(
    "recovery cycle ran after the save failure cleared",
    h.RunWorkerCycle(recovered));
  Tests.AssertEqualInt(
    "the production dispatcher selected the repair worker",
    (int)recovered.worker,
    (int)TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR);
  Tests.AssertEqualInt(
    "the recovery invocation made one attempt",
    recovered.repair_attempts,
    1);
  Tests.AssertTrue("the serialized repair succeeded", recovered.repair_succeeded);
  Tests.AssertEqualInt(
    "no Mode Reset worker was dispatched in the recovery invocation",
    recovered.mode_reset_cycles,
    0);
  Tests.AssertEqualInt(
    "no runtime worker was dispatched in the recovery invocation",
    recovered.runtime_cycles,
    0);
  Tests.AssertEqualInt(
    "the invocation advanced to WAIT_ANCHOR_BOOTSTRAP",
    (int)recovered.status_after,
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  Tests.AssertEqualLong("four invocations made four attempts", h.RepairAttempts(), 4);
  Tests.AssertFalse("repair is disarmed after success", h.bootstrap.HasPendingMirrorRepair());
  Tests.AssertEqualInt("no canonical request was created", h.reducer.RequestCount(), 0);
  AssertMirrorMatchesCommittedProjection(h);
  AssertNoHydration(h);

  // With nothing pending, a later invocation must not touch the repair path.
  STGKGridSerializedCycleOutcome idle;
  Tests.AssertTrue("idle cycle ran", h.RunWorkerCycle(idle));
  Tests.AssertFalse(
    "no repair worker when nothing is pending",
    (int)idle.worker == (int)TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR);
  Tests.AssertEqualInt("no repair attempt when nothing is pending", idle.repair_attempts, 0);
  Tests.AssertEqualInt("the repair worker was not invoked", idle.mirror_cycles, 0);
  Tests.AssertEqualInt(
    "the idle invocation reached the runtime-ready workers",
    idle.runtime_cycles,
    1);
  Tests.AssertEqualLong("attempt count unchanged by the idle cycle", h.RepairAttempts(), 4);
  Tests.AssertEqualInt(
    "status is still WAIT_ANCHOR_BOOTSTRAP",
    (int)idle.status_after,
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);

  CleanupAndVerify(h, "MT-7");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// MT-8 — Cross-version schema behaviour and namespace isolation
// ---------------------------------------------------------------------------

void RunMT8CrossVersionSchema()
{
  Tests.BeginTest("MT-8 schema 1 is read, schema 2 is never accepted partially or downgraded");
  CMirrorHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("MT8A"));
  Tests.AssertTrue("anchorless committed canonical seeded", h.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "schema 1 mirror seeded",
    h.SeedSchemaOneMirror(
      TGK_GRID_MODE_BUY,
      TGK_GRID_STATE_ACTIVE,
      g_step,
      g_anchor,
      g_lot,
      8));

  long schema_read = 0;
  Tests.AssertTrue("this build reads the legacy mirror", h.ReadMirrorSchema(schema_read));
  Tests.AssertEqualLong("legacy schema reported", schema_read, TGK_GRID_MIRROR_SCHEMA_LEGACY);
  Tests.AssertEqualInt(
    "legacy mirror is upgraded from Canonical",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP);
  long schema_upgraded = 0;
  Tests.AssertTrue("upgraded mirror readable", h.ReadMirrorSchema(schema_upgraded));
  Tests.AssertEqualLong(
    "no downgrade: the Mirror is now schema 2",
    schema_upgraded,
    TGK_GRID_MIRROR_SCHEMA_CURRENT);
  CleanupAndVerify(h, "MT-8a");
  Tests.EndTest();

  Tests.BeginTest("MT-8 a Schema 2 Mirror without its mandatory evidence fails closed");
  CMirrorHarness missing;
  Tests.AssertTrue("harness prepared", missing.Prepare("MT8B"));
  Tests.AssertTrue("anchorless committed canonical seeded", missing.SetupAnchorlessCommitted());
  Tests.AssertTrue("schema 2 mirror seeded", missing.SeedStaleMirror());
  Tests.AssertTrue("schema 2 evidence removed", missing.DeleteMirrorKey("config_epoch"));
  Tests.AssertTrue("commit marker still present", missing.HasMirrorKey("commit"));

  Tests.AssertEqualInt(
    "an incomplete schema 2 mirror is refused",
    (int)missing.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualString(
    "verdict is UNREADABLE",
    missing.bootstrap.MirrorVerdictText(),
    "UNREADABLE");
  Tests.AssertEqualDouble(
    "stored schema is not downgraded",
    missing.MirrorRawValue("schema"),
    (double)TGK_GRID_MIRROR_SCHEMA_CURRENT,
    0.00000001);
  CleanupAndVerify(missing, "MT-8b");
  Tests.EndTest();

  Tests.BeginTest("MT-8 an unsupported future schema is refused without a rewrite");
  CMirrorHarness future;
  Tests.AssertTrue("harness prepared", future.Prepare("MT8C"));
  Tests.AssertTrue("anchorless committed canonical seeded", future.SetupAnchorlessCommitted());
  Tests.AssertTrue("complete mirror seeded", future.SeedStaleMirror());
  GlobalVariableSet(future.MirrorKey("schema"), 3.0);
  GlobalVariablesFlush();

  Tests.AssertEqualInt(
    "an unknown schema fails closed",
    (int)future.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualString(
    "verdict is UNREADABLE",
    future.bootstrap.MirrorVerdictText(),
    "UNREADABLE");
  Tests.AssertEqualDouble(
    "the unknown schema was not overwritten",
    future.MirrorRawValue("schema"),
    3.0,
    0.00000001);
  CleanupAndVerify(future, "MT-8c");
  Tests.EndTest();

  Tests.BeginTest("MT-8 each case cleans its isolated Global Variable namespace");
  CMirrorHarness isolated;
  Tests.AssertTrue("harness prepared", isolated.Prepare("MT8D"));
  Tests.AssertTrue("anchorless committed canonical seeded", isolated.SetupAnchorlessCommitted());
  Tests.AssertTrue(
    "mirror seeded for the cleanup case",
    isolated.SeedAnchorlessMirror(
      TGK_GRID_MODE_SELL,
      g_target_step,
      g_target_lower,
      g_target_upper,
      2));
  Tests.AssertTrue("mirror present before cleanup", isolated.HasMirrorKey("commit"));
  CleanupAndVerify(isolated, "MT-8d");
  Tests.EndTest();

  Tests.BeginTest("MT-8 cleanup removes unknown suffixes and level keys above the delete range");
  CMirrorHarness stray;
  Tests.AssertTrue("stray harness prepared", stray.Prepare("MT8E"));
  Tests.AssertTrue("stray canonical seeded", stray.SetupAnchorlessCommitted());
  Tests.AssertTrue("stray mirror seeded", stray.SeedStaleMirror());

  // Sibling instance whose name differs only by a trailing character: the
  // exact-prefix sweep of MT8E must never touch its namespace.
  CMirrorHarness sibling;
  Tests.AssertTrue("sibling harness prepared", sibling.Prepare("MT8E2"));
  Tests.AssertTrue("sibling canonical seeded", sibling.SetupAnchorlessCommitted());
  Tests.AssertTrue("sibling mirror seeded", sibling.SeedStaleMirror());

  GlobalVariableSet(stray.MirrorKey("unknown_future_field"), 1.0);
  GlobalVariableSet(stray.MirrorKey("lv.70"), 1.0);
  GlobalVariablesFlush();
  Tests.AssertTrue("an unknown suffix was seeded", stray.HasMirrorKey("unknown_future_field"));
  Tests.AssertTrue("a level key above 63 was seeded", stray.HasMirrorKey("lv.70"));

  Tests.AssertTrue("cleanup succeeded", stray.Cleanup());
  Tests.AssertFalse(
    "the unknown suffix was removed",
    stray.HasMirrorKey("unknown_future_field"));
  Tests.AssertFalse("the level key above 63 was removed", stray.HasMirrorKey("lv.70"));
  int stray_remaining = 0;
  bool stray_complete = CountKeysWithPrefix(MirrorPrefixFor("MT8E"), stray_remaining);
  Tests.AssertTrue(
    "the stray namespace was enumerated completely",
    stray_complete);
  Tests.AssertEqualInt(
    "no Global Variable remains under the stray prefix",
    stray_complete ? stray_remaining : -1,
    0);
  AssertNamespaceCleaned(stray.instance, "MT-8e");

  Tests.AssertTrue(
    "the sibling instance kept its own mirror",
    sibling.HasMirrorKey("commit"));
  Tests.AssertTrue(
    "the sibling instance kept its own schema evidence",
    sibling.HasMirrorKey("config_epoch"));
  CleanupAndVerify(sibling, "MT-8e sibling");
  Tests.EndTest();
}

int OnInit()
{
  g_symbol = _Symbol;
  g_lot = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN);
  if(!MathIsValidNumber(g_lot) || g_lot <= 0.0)
    g_lot = 0.01;

  Tests.BeginSuite("WP-06D Mirror feasibility (MT-2..MT-8)");

  RunMT2MirrorAbsentBeforeRepair();
  RunMT3SchemaTwoComparison();
  RunMT4MirrorSaveFailure();
  RunMT5PartialMirror();
  RunMT6CanonicalImmutable();
  RunMT7RepeatedRepairFailures();
  RunMT8CrossVersionSchema();

  // Safety net: no case may leave Terminal Global Variables or files behind,
  // even if it left its assertion path early.
  CleanupRegisteredInstances();

  Tests.EndSuite();
  return(INIT_SUCCEEDED);
}

void OnTick()
{
  // No trading in this test EA.
}

void OnDeinit(const int reason)
{
  // Last-resort cleanup for every instance this program registered. It runs
  // even when OnInit was interrupted, and never touches another instance's
  // namespace. This program never sends a Trade Request.
  ForceCleanupRegisteredInstances();
}
