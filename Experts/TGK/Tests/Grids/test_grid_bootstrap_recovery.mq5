#property strict
#property version   "1.00"
#property description "WP-06A Production EA Bootstrap & Recovery Gate tests; no trading."

// WP-06A no-trade test suite (A-01..A-26). Every test drives the Bootstrap
// adapter against fake account snapshots and the real canonical file stores.
// No Trade Request is ever sent: this program has no trade API dependency.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridBootstrapRecovery.mqh>

CTGKTestRunner Tests;

string g_symbol;
long g_magic = 710450;
double g_bid = 3999.5;
double g_ask = 4000.5;
double g_step = 5.0;
double g_lower = 3980.0;
double g_upper = 4020.0;
double g_lot = 0.01;

string VolumeText(double volume)
{
  double step = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_STEP);
  return DoubleToString(volume, TGKGridVolumeDigits(step));
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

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

ulong JournalChecksum(string value)
{
  ulong hash = 5381;
  for(int i = 0; i < StringLen(value); i++)
    hash = (hash * 33 + (ulong)StringGetCharacter(value, i)) % 2147483647;
  return hash;
}

bool WriteTextFile(string name, string content)
{
  uchar bytes[];
  int count = StringToCharArray(content, bytes, 0, WHOLE_ARRAY, CP_UTF8);
  if(count <= 0)
    return false;
  count--;
  if(ArrayResize(bytes, count) != count)
    return false;

  ResetLastError();
  int handle = FileOpen(name, FILE_WRITE | FILE_BIN);
  if(handle == INVALID_HANDLE)
    return false;

  uint written = 0;
  if(count > 0)
    written = FileWriteArray(handle, bytes, 0, (uint)count);
  FileFlush(handle);
  FileClose(handle);
  return written == count;
}

bool ReadTextFile(string name, string &content)
{
  content = "";
  int handle = FileOpen(name, FILE_READ | FILE_BIN | FILE_SHARE_READ);
  if(handle == INVALID_HANDLE)
    return false;

  ulong size = FileSize(handle);
  if(size > 16777216)
  {
    FileClose(handle);
    return false;
  }

  uchar bytes[];
  if(ArrayResize(bytes, (int)size) != (int)size)
  {
    FileClose(handle);
    return false;
  }

  uint read = 0;
  if(size > 0)
    read = FileReadArray(handle, bytes, 0, (uint)size);
  FileClose(handle);
  if(read != size)
    return false;

  content = CharArrayToString(bytes, 0, ArraySize(bytes), CP_UTF8);
  return true;
}

// Fake read-only account source. It never mutates an account.
class CFakePositionSource : public CTGKGridOpenPositionSource
{
private:
  STGKGridOpenPositionRecord m_records[];
  int m_selected;
  int m_total_calls;
  int m_scan_number;
  bool m_unstable;

public:
  CFakePositionSource()
  {
    m_selected = -1;
    m_total_calls = 0;
    m_scan_number = 0;
    m_unstable = false;
  }

  void Clear()
  {
    ArrayResize(m_records, 0);
    m_selected = -1;
    m_total_calls = 0;
    m_scan_number = 0;
    m_unstable = false;
  }

  void SetUnstable(bool unstable)
  {
    m_unstable = unstable;
    m_total_calls = 0;
    m_scan_number = 0;
  }

  bool Add(
    string identifier,
    ulong ticket,
    string symbol,
    long magic_number,
    double volume)
  {
    int index = ArraySize(m_records);
    if(ArrayResize(m_records, index + 1) != index + 1)
      return false;

    m_records[index].position_identifier = identifier;
    m_records[index].ticket = ticket;
    m_records[index].symbol = symbol;
    m_records[index].magic_number = magic_number;
    m_records[index].volume = volume;
    return true;
  }

  int Count()
  {
    return ArraySize(m_records);
  }

  string IdentifierAt(int index)
  {
    if(index < 0 || index >= ArraySize(m_records))
      return "";
    return m_records[index].position_identifier;
  }

  virtual bool TotalPositions(int &total)
  {
    if((m_total_calls % 2) == 0)
      m_scan_number++;
    m_total_calls++;
    total = ArraySize(m_records);
    return true;
  }

  virtual bool TicketAt(int index, ulong &ticket)
  {
    ticket = 0;
    if(index < 0 || index >= ArraySize(m_records))
      return false;

    ticket = m_records[index].ticket;
    return ticket != 0;
  }

  virtual bool SelectTicket(ulong ticket)
  {
    for(int index = 0; index < ArraySize(m_records); index++)
    {
      if(m_records[index].ticket == ticket)
      {
        m_selected = index;
        return true;
      }
    }
    return false;
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    record.position_identifier = "";
    record.ticket = 0;
    record.symbol = "";
    record.magic_number = 0;
    record.volume = 0.0;

    if(m_selected < 0 || m_selected >= ArraySize(m_records))
      return false;

    record = m_records[m_selected];

    // Alternate the reported volume between scan pairs so the Acquirer can
    // never accept a Complete/Stable Snapshot.
    if(m_unstable && (m_scan_number % 2) == 0)
      record.volume += 0.01;

    return true;
  }
};

// Owns one isolated Instance store plus its adapter so each case stays small.
class CBootstrapHarness
{
public:
  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakePositionSource source;
  CTGKGridBootstrapRecovery bootstrap;
  string instance;

  CBootstrapHarness()
  {
    instance = "";
  }

  bool Prepare(string instance_id)
  {
    instance = instance_id;
    source.Clear();

    if(!storage.Initialize(g_symbol, instance))
      return false;
    storage.DeleteAllFilesForTest();

    CTGKGridPersistence mirror;
    if(mirror.Initialize(g_symbol, instance))
      mirror.DeleteState(64);

    // Recover from the now-empty file set so the Adapter starts fresh.
    if(!storage.Initialize(g_symbol, instance))
      return false;

    return bootstrap.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      instance,
      g_symbol,
      g_magic);
  }

  bool ReopenStore()
  {
    return storage.Initialize(g_symbol, instance);
  }

  bool ReopenAdapter()
  {
    return bootstrap.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      instance,
      g_symbol,
      g_magic);
  }

  // Legacy canonical STATE v1 payload: 18 header fields plus Level States and
  // no Fixed Lot. This is exactly the pre-D-06-04 persisted shape.
  string BuildLegacyPayload(long magic_number)
  {
    string payload = StringFormat(
      "v1|STATE|%s|%I64d|%s|0|1|BUY|%s|%s|%s|%s|9|0|0|0|8|0",
      g_symbol,
      magic_number,
      instance,
      DoubleToString(g_step, 16),
      DoubleToString(g_lower, 16),
      DoubleToString(g_upper, 16),
      DoubleToString(4000.0, 16));

    for(int level_index = 0; level_index < 8; level_index++)
      payload += "|L" + HexEncode(
        StringFormat("1|%d|0", level_index));

    return payload;
  }

  bool SeedLegacyState(long magic_number)
  {
    return storage.Bootstrap(BuildLegacyPayload(magic_number), 0);
  }

  bool SeedLegacyState()
  {
    return SeedLegacyState(g_magic);
  }

  bool SeedMirror(double fixed_lot)
  {
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;

    STGKGridInstanceData data;
    data.instance_id = instance;
    data.symbol = g_symbol;
    data.magic_number = g_magic;
    data.mode = TGK_GRID_MODE_BUY;
    data.state = TGK_GRID_STATE_ACTIVE;
    data.anchor_price = 4000.0;
    data.grid_step_price = g_step;
    data.fixed_lot = fixed_lot;
    data.reset_reason = TGK_GRID_RESET_NONE;
    data.pending_mode = TGK_GRID_MODE_BUY;
    data.pending_grid_step_price = g_step;
    data.pending_magic_number = g_magic;
    data.level_count = 8;
    data.last_state_change = TimeLocal();
    // WP-06D Mirror Schema 2: the canonical projection carries Bounds and the
    // Config Epoch, so a seeded Mirror must prove the same values.
    data.lower_bound = g_lower;
    data.upper_bound = g_upper;
    data.config_epoch = 1;
    data.mirror_schema_version = TGK_GRID_MIRROR_SCHEMA_CURRENT;
    return mirror.Save(data);
  }

  // Read-only Mirror inspection for the fail-closed assertions. It never
  // writes, so an assertion after a Bootstrap failure observes exactly what
  // the adapter left behind.
  bool ReadMirrorConfigEpoch(long &config_epoch)
  {
    config_epoch = 0;
    CTGKGridPersistence mirror;
    if(!mirror.Initialize(g_symbol, instance))
      return false;

    STGKGridInstanceData data;
    if(!mirror.Restore(data))
      return false;

    config_epoch = data.config_epoch;
    return true;
  }

  ENUM_TGK_GRID_BOOTSTRAP_STATUS Run(
    double fixed_lot,
    double grid_step)
  {
    STGKGridBootstrapInputs inputs;
    inputs.mode = TGK_GRID_MODE_BUY;
    inputs.grid_step = grid_step;
    inputs.lower_bound = g_lower;
    inputs.upper_bound = g_upper;
    inputs.fixed_lot = fixed_lot;
    return bootstrap.Run(inputs, g_bid, g_ask);
  }

  ENUM_TGK_GRID_BOOTSTRAP_STATUS Run(double fixed_lot)
  {
    return Run(fixed_lot, g_step);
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

  bool ReadCanonicalFixedLot(
    bool &has_fixed_lot,
    double &fixed_lot,
    string &migration_key)
  {
    has_fixed_lot = false;
    fixed_lot = 0.0;
    migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;

    CTGKGridEntryMappingReducer fresh;
    if(!ReplayInto(fresh))
      return false;

    return fresh.TryGetFixedLot(has_fixed_lot, fixed_lot, migration_key);
  }

  bool ExportCanonical(string &payload, long &checkpoint)
  {
    CTGKGridEntryMappingReducer fresh;
    if(!ReplayInto(fresh))
      return false;

    checkpoint = fresh.LastSequence();
    return fresh.ExportSnapshot(payload);
  }

  // Rewrites every Journal record line as legacy schema 1 (recomputing the
  // checksum) so a mixed v1/v2 file can be replayed.
  bool DowngradeJournalToSchemaOne()
  {
    string file_name = storage.FileStem() + "_journal_1.log";
    string content = "";
    if(!ReadTextFile(file_name, content))
      return false;

    string lines[];
    int line_count = StringSplit(content, '\n', lines);
    string rebuilt = "";

    for(int index = 0; index < line_count; index++)
    {
      string line = lines[index];
      if(line == "")
        continue;

      string fields[];
      if(StringSplit(line, '|', fields) != 6)
        return false;

      if(fields[0] == "TGKJH")
      {
        rebuilt += line + "\n";
        continue;
      }

      if(fields[0] != "TGKJ")
        return false;

      string body = StringFormat(
        "TGKJ|1|%s|%s|%s",
        fields[2],
        fields[3],
        fields[4]);
      rebuilt += body + "|" +
                 StringFormat("%I64d", (long)JournalChecksum(body)) +
                 "\n";
    }

    return WriteTextFile(file_name, rebuilt);
  }

  // Migrates once with an empty account so later cases start from a canonical
  // state that already owns its Fixed Lot.
  bool MigrateThroughEmptyAccount()
  {
    if(!SeedLegacyState())
      return false;
    if(!SeedMirror(g_lot))
      return false;
    return Run(g_lot) == TGK_GRID_BOOTSTRAP_READY;
  }

  bool AppendMappedAnchor()
  {
    string instance_id = instance;
    string request_id = "R_ANCHOR";

    if(!storage.Append(
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      StringFormat(
        "v1|%s|%s|%I64d|BUY|ANCHOR|-1|0.01|1|%s",
        request_id,
        g_symbol,
        g_magic,
        instance_id)))
      return false;

    if(!storage.Append(
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      StringFormat("v1|%s|DONE|900001|0", request_id)))
      return false;

    if(!storage.Append(
      TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
      StringFormat(
        "v2|DEAL_ASSOCIATION|%s|900001|900002|500001|%s|%I64d|IN|BUY|0.01|4000.0|1700000000000",
        request_id,
        g_symbol,
        g_magic)) ||
       !storage.Append(
         TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
         StringFormat(
           "v1|ENTRY_ORDER_FINALIZED|%s|900001|FILLED|500001|1|0.01|4000.0|FILLED|1700000000000",
           request_id)))
      return false;

    return storage.Append(
      TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
      StringFormat(
        "v1|%s|%s|%I64d|ANCHOR|-1|500001|600001|0.01|1|%s",
        request_id,
        g_symbol,
        g_magic,
        instance_id));
  }

  bool AppendUnresolvedAnchorRequest()
  {
    return storage.Append(
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      StringFormat(
        "v1|R_OPEN|%s|%I64d|BUY|ANCHOR|-1|0.01|1|%s",
        g_symbol,
        g_magic,
        instance));
  }

  bool AppendMigrationRecord(string payload)
  {
    return storage.Append(
      TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
      payload);
  }

  string MigrationPayload(double fixed_lot)
  {
    return StringFormat(
      "v1|FIXED_LOT_MIGRATION|%s|%s|%I64d|1|%s|%s",
      instance,
      g_symbol,
      g_magic,
      TGKGridFixedLotMigrationKey(instance, g_magic, 1),
      VolumeText(fixed_lot));
  }
};

// ---------------------------------------------------------------------------
// A-01..A-15 — Bootstrap shell, safety and diagnostics
// ---------------------------------------------------------------------------

void TestA01FreshInstance()
{
  Tests.BeginTest("A-01 fresh instance reaches WAIT_INITIAL_ENTRY");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A01"));

  Tests.AssertEqualInt(
    "status is WAIT_INITIAL_ENTRY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY);
  Tests.AssertFalse(
    "no canonical state written",
    h.storage.HasCommittedState());
  Tests.AssertFalse(
    "no migration record",
    h.bootstrap.MigratedFixedLot());
  Tests.EndTest();
}

void TestA02InvalidInputs()
{
  Tests.BeginTest("A-02 invalid Mode/Bounds/Step/Lot is rejected");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A02"));

  Tests.AssertEqualInt(
    "zero step rejected",
    (int)h.Run(g_lot, 0.0),
    (int)TGK_GRID_BOOTSTRAP_BLOCKED);
  Tests.AssertEqualInt(
    "stage is INPUT",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_INPUT);

  STGKGridBootstrapInputs inverted;
  inverted.mode = TGK_GRID_MODE_BUY;
  inverted.grid_step = g_step;
  inverted.lower_bound = g_upper;
  inverted.upper_bound = g_lower;
  inverted.fixed_lot = g_lot;
  Tests.AssertEqualInt(
    "inverted bounds rejected",
    (int)h.bootstrap.Run(inverted, g_bid, g_ask),
    (int)TGK_GRID_BOOTSTRAP_BLOCKED);
  Tests.AssertEqualInt(
    "no durable state after invalid input",
    h.storage.HasCommittedState() ? 1 : 0,
    0);
  Tests.EndTest();
}

void TestA03InvalidFixedLot()
{
  Tests.BeginTest("A-03 Fixed Lot outside Symbol volume constraints is rejected");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A03"));

  double min_volume = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN);
  double step = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_STEP);

  Tests.AssertEqualInt(
    "below minimum volume rejected",
    (int)h.Run(min_volume * 0.5),
    (int)TGK_GRID_BOOTSTRAP_BLOCKED);
  Tests.AssertEqualInt(
    "stage is INPUT",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_INPUT);

  Tests.AssertEqualInt(
    "misaligned volume rejected",
    (int)h.Run(min_volume * 1.5),
    (int)TGK_GRID_BOOTSTRAP_BLOCKED);

  if(step > 0.0)
  {
    double aligned = min_volume;
    Tests.AssertEqualInt(
      "aligned volume accepted",
      (int)h.Run(aligned),
      (int)TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY);
  }
  Tests.EndTest();
}

void TestA04IdentityFailureBlocks()
{
  Tests.BeginTest("A-04 identity/component failure blocks every action");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A04"));

  CTGKGridEntryMappingSnapshotStorage storage;
  CTGKGridEntryMappingReducer reducer;
  CTGKGridLevelRuntimeCoordinator coordinator;
  CFakePositionSource source;
  CTGKGridBootstrapRecovery blocked;

  Tests.AssertFalse(
    "empty instance id rejected",
    blocked.Initialize(
      storage,
      reducer,
      coordinator,
      source,
      "",
      g_symbol,
      g_magic));

  STGKGridBootstrapInputs inputs;
  inputs.mode = TGK_GRID_MODE_BUY;
  inputs.grid_step = g_step;
  inputs.lower_bound = g_lower;
  inputs.upper_bound = g_upper;
  inputs.fixed_lot = g_lot;

  Tests.AssertEqualInt(
    "uninitialized adapter is BLOCKED",
    (int)blocked.Run(inputs, g_bid, g_ask),
    (int)TGK_GRID_BOOTSTRAP_BLOCKED);
  Tests.AssertEqualString(
    "diagnostic text",
    blocked.StatusText(),
    "BLOCKED");
  Tests.EndTest();
}

void TestA05FreshNoState()
{
  Tests.BeginTest("A-05 no canonical state and no Position is fresh");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A05"));

  Tests.AssertEqualInt(
    "status is WAIT_INITIAL_ENTRY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY);
  Tests.AssertFalse(
    "no fabricated canonical config",
    h.storage.HasCommittedState());
  Tests.EndTest();
}

void TestA06MissingStateWithPosition()
{
  Tests.BeginTest("A-06 missing Snapshot with owned Position fails closed");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A06"));

  Tests.AssertTrue(
    "owned position added",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is SNAPSHOT_ACQUISITION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION);
  Tests.AssertFalse(
    "no adoption and no state created",
    h.storage.HasCommittedState());
  Tests.EndTest();
}

void TestA07CorruptSnapshot()
{
  Tests.BeginTest("A-07 invalid Snapshot checksum fails closed");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A07"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  string file_name = h.storage.FileStem() + "_snapshot_1.dat";
  Tests.AssertTrue(
    "snapshot replaced with garbage",
    WriteTextFile(file_name, "TGKS|1|broken\n"));

  h.ReopenStore();
  Tests.AssertEqualInt(
    "recovery error reported",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is CANONICAL_RECOVERY",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY);
  Tests.EndTest();
}

void TestA08IdentityMismatch()
{
  Tests.BeginTest("A-08 restored identity/config mismatch fails closed");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A08"));
  Tests.AssertTrue(
    "state seeded for another Magic",
    h.SeedLegacyState(g_magic + 1));
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is CANONICAL_RECOVERY",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY);
  Tests.EndTest();
}

void TestA09GateReleased()
{
  Tests.BeginTest("A-09 complete/stable empty snapshot releases the gate");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A09"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "status is READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertFalse(
    "reconciliation gate released",
    h.coordinator.IsReconciliationPending());
  Tests.AssertFalse(
    "no pending input change",
    h.bootstrap.HasPendingInputChange());
  Tests.EndTest();
}

void TestA10UnstableSnapshot()
{
  Tests.BeginTest("A-10 unstable snapshot leaves the gate closed");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A10"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertTrue(
    "owned position added",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));
  h.source.SetUnstable(true);

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is SNAPSHOT_ACQUISITION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertFalse("no durable migration", has_lot);
  Tests.EndTest();
}

void TestA11OrphanPosition()
{
  Tests.BeginTest("A-11 orphan owned Position fails closed without a guess");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A11"));
  Tests.AssertTrue("migrated once", h.MigrateThroughEmptyAccount());

  Tests.AssertTrue(
    "orphan position added",
    h.source.Add("500009", 600009, g_symbol, g_magic, 0.01));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is RECONCILIATION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_RECONCILIATION);
  Tests.EndTest();
}

void TestA12ForeignPositions()
{
  Tests.BeginTest("A-12 foreign Symbol/Magic Positions stay untouched");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A12"));
  Tests.AssertTrue("migrated once", h.MigrateThroughEmptyAccount());
  Tests.AssertTrue("anchor mapping appended", h.AppendMappedAnchor());

  Tests.AssertTrue(
    "owned mapped position",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));
  Tests.AssertTrue(
    "foreign magic position",
    h.source.Add("500101", 600101, g_symbol, g_magic + 7, 0.10));
  Tests.AssertTrue(
    "foreign symbol position",
    h.source.Add("500102", 600102, "OTHER_SYMBOL", g_magic, 0.10));

  Tests.AssertEqualInt(
    "status is READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertEqualInt(
    "foreign positions unmodified",
    h.source.Count(),
    3);
  Tests.AssertEqualString(
    "foreign identifier intact",
    h.source.IdentifierAt(1),
    "500101");
  Tests.AssertEqualString(
    "second foreign identifier intact",
    h.source.IdentifierAt(2),
    "500102");
  Tests.AssertEqualInt(
    "one canonical mapping only",
    h.reducer.PositionCount(),
    1);
  Tests.EndTest();
}

void TestA13RepeatedInit()
{
  Tests.BeginTest("A-13 repeated init creates no duplicate transition");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A13"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "first run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  long first_sequence = h.storage.LastSequence();
  int first_records = h.JournalRecordCount();

  Tests.AssertEqualInt(
    "second run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertEqualLong(
    "sequence unchanged",
    h.storage.LastSequence(),
    first_sequence);
  Tests.AssertEqualInt(
    "record count unchanged",
    h.JournalRecordCount(),
    first_records);
  Tests.EndTest();
}

void TestA14DeinitKeepsState()
{
  Tests.BeginTest("A-14 re-init with a Position keeps durable state");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A14"));
  Tests.AssertTrue("migrated once", h.MigrateThroughEmptyAccount());
  Tests.AssertTrue("anchor mapping appended", h.AppendMappedAnchor());
  Tests.AssertTrue(
    "mapped live position",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));

  Tests.AssertEqualInt(
    "restored with a mapped Position",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  long sequence = h.storage.LastSequence();

  Tests.AssertTrue("adapter re-initialized", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "second initialization READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertEqualLong(
    "durable sequence retained",
    h.storage.LastSequence(),
    sequence);
  Tests.AssertEqualInt(
    "owned position still present",
    h.source.Count(),
    1);
  Tests.EndTest();
}

void TestA15DiagnosticStage()
{
  Tests.BeginTest("A-15 failure names the exact stage");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A15"));

  Tests.AssertTrue(
    "owned position added",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertFalse(
    "stage is not NONE",
    h.bootstrap.StageText() == "NONE");
  Tests.AssertEqualString(
    "status text",
    h.bootstrap.StatusText(),
    "RECOVERY_ERROR");
  Tests.EndTest();
}

// ---------------------------------------------------------------------------
// A-16..A-26 — Fixed Lot migration and schema compatibility
// ---------------------------------------------------------------------------

void TestA16MigrationAdoptsInput()
{
  Tests.BeginTest("A-16 legacy state migrates the validated Input Lot");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A16"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "status is READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue("migration reported", h.bootstrap.MigratedFixedLot());
  Tests.AssertEqualLong(
    "exactly one migration record",
    h.storage.LastSequence(),
    1);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("canonical Fixed Lot present", has_lot);
  Tests.AssertEqualDouble("canonical Lot is the Input", lot, g_lot, 0.00000001);
  Tests.AssertEqualString(
    "migration key is deterministic",
    key,
    TGKGridFixedLotMigrationKey(h.instance, g_magic, 1));
  Tests.EndTest();
}

void TestA17MigrationBlockedByPosition()
{
  Tests.BeginTest("A-17 owned live Position blocks migration");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A17"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertTrue(
    "owned position added",
    h.source.Add("500001", 600001, g_symbol, g_magic, 0.01));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is FIXED_LOT_MIGRATION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertFalse("Fixed Lot not inferred", has_lot);
  Tests.EndTest();
}

void TestA18MigrationBlockedByUnresolvedRequest()
{
  Tests.BeginTest("A-18 unresolved Entry Request blocks migration");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A18"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertTrue(
    "unresolved request appended",
    h.AppendUnresolvedAnchorRequest());

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is FIXED_LOT_MIGRATION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertFalse("Fixed Lot not inferred", has_lot);
  Tests.EndTest();
}

void TestA19MirrorMismatch()
{
  Tests.BeginTest("A-19 Lifecycle Lot mirror mismatch fails closed");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A19"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded with another Lot", h.SeedMirror(0.02));

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is LIFECYCLE_MIRROR",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("migration stayed durable", has_lot);
  Tests.AssertEqualDouble("no silent repair", lot, g_lot, 0.00000001);
  Tests.EndTest();
}

void TestA20MigrationAppendFailure()
{
  Tests.BeginTest("A-20 failed migration append publishes nothing");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A20"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  h.bootstrap.SetMigrationAppendFailureForTest(true);

  Tests.AssertEqualInt(
    "status is RECOVERY_ERROR",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "stage is FIXED_LOT_MIGRATION",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION);
  Tests.AssertEqualLong(
    "in-memory publication skipped",
    h.reducer.LastSequence(),
    0);
  Tests.AssertFalse(
    "gate closed",
    h.bootstrap.Status() == TGK_GRID_BOOTSTRAP_READY);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertFalse("durable Lot absent", has_lot);
  Tests.EndTest();
}

void TestA21RestartAfterMigration()
{
  Tests.BeginTest("A-21 restart restores the migrated Lot once");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A21"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "first run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  long sequence = h.storage.LastSequence();

  Tests.AssertTrue("adapter restarted", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "restart READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertFalse(
    "migration not applied twice",
    h.bootstrap.MigratedFixedLot());
  Tests.AssertEqualLong(
    "sequence unchanged",
    h.storage.LastSequence(),
    sequence);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("Lot restored", has_lot);
  Tests.AssertEqualDouble("same Lot", lot, g_lot, 0.00000001);
  Tests.EndTest();
}

void TestA22UncommittedInputs()
{
  Tests.BeginTest("A-22 uncommitted Input change does not move the epoch");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A22"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertEqualInt(
    "status is READY",
    (int)h.Run(g_lot, 10.0),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue(
    "pending input change reported",
    h.bootstrap.HasPendingInputChange());
  Tests.AssertEqualLong(
    "no configuration commit",
    h.storage.LastSequence(),
    1);

  STGKGridPersistedConfigProjection config;
  Tests.AssertTrue(
    "canonical config readable",
    h.reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualLong(
    "Config Epoch unchanged",
    config.config_epoch,
    1);
  Tests.AssertEqualDouble(
    "canonical Step unchanged",
    config.grid_step,
    g_step,
    0.00000001);
  Tests.EndTest();
}

void TestA23LegacySchemaCompatibility()
{
  Tests.BeginTest("A-23 legacy journal v1 and STATE v1 replay");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A23"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));

  Tests.AssertTrue(
    "legacy Level State record appended",
    h.storage.Append(
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|0|READY"));

  Tests.AssertTrue(
    "journal downgraded to schema 1",
    h.DowngradeJournalToSchemaOne());
  Tests.AssertTrue("store reopened", h.ReopenStore());

  Tests.AssertEqualInt(
    "status is READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue("migration gate evaluated", h.bootstrap.MigratedFixedLot());
  Tests.AssertEqualLong(
    "legacy records replayed before migration",
    h.storage.LastSequence(),
    2);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("Fixed Lot present", has_lot);
  Tests.AssertEqualDouble("Lot adopted", lot, g_lot, 0.00000001);
  Tests.EndTest();
}

void TestA24SchemaTwoReplay()
{
  Tests.BeginTest("A-24 schema v2 migration record replays deterministically");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A24"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertEqualInt(
    "first run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("Lot present", has_lot);
  Tests.AssertEqualString(
    "deterministic key",
    key,
    TGKGridFixedLotMigrationKey(h.instance, g_magic, 1));

  CTGKGridEntryMappingReducer replayed;
  Tests.AssertTrue("journal replayed", h.ReplayInto(replayed));
  bool replayed_has_lot = false;
  double replayed_lot = 0.0;
  string replayed_key = "";
  Tests.AssertTrue(
    "replay projection readable",
    replayed.TryGetFixedLot(
      replayed_has_lot,
      replayed_lot,
      replayed_key));
  Tests.AssertEqualDouble(
    "replay Lot identical",
    replayed_lot,
    lot,
    0.00000001);
  Tests.EndTest();
}

void TestA25DuplicateMigration()
{
  Tests.BeginTest("A-25 duplicate migration is idempotent, conflict fails");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A25"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertEqualInt(
    "first run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  Tests.AssertTrue(
    "identical migration appended",
    h.AppendMigrationRecord(h.MigrationPayload(g_lot)));
  Tests.AssertTrue("adapter restarted", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "identical replay READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertEqualDouble("Lot unchanged", lot, g_lot, 0.00000001);

  // Conflicting migration for the same identity and epoch must fail closed.
  CBootstrapHarness conflict;
  Tests.AssertTrue("second harness prepared", conflict.Prepare("A25B"));
  Tests.AssertTrue("second legacy state seeded", conflict.SeedLegacyState());
  Tests.AssertTrue("second mirror seeded", conflict.SeedMirror(g_lot));
  Tests.AssertEqualInt(
    "second run READY",
    (int)conflict.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);
  Tests.AssertTrue(
    "conflicting migration appended",
    conflict.AppendMigrationRecord(conflict.MigrationPayload(g_lot * 2.0)));
  Tests.AssertTrue("adapter restarted", conflict.ReopenAdapter());
  Tests.AssertEqualInt(
    "conflict fails closed",
    (int)conflict.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.EndTest();
}

void TestA26SnapshotRotation()
{
  Tests.BeginTest("A-26 compaction preserves Fixed Lot and key");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A26"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertEqualInt(
    "first run READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  string payload = "";
  long checkpoint = 0;
  Tests.AssertTrue(
    "canonical snapshot exported",
    h.ExportCanonical(payload, checkpoint));
  Tests.AssertTrue(
    "snapshot rotated",
    h.storage.Rotate(payload, checkpoint));

  Tests.AssertTrue("adapter restarted", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "restart after rotation READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  bool has_lot = false;
  double lot = 0.0;
  string key = "";
  Tests.AssertTrue(
    "canonical read",
    h.ReadCanonicalFixedLot(has_lot, lot, key));
  Tests.AssertTrue("Lot retained across compaction", has_lot);
  Tests.AssertEqualDouble("Lot identical", lot, g_lot, 0.00000001);
  Tests.AssertEqualString(
    "migration key retained",
    key,
    TGKGridFixedLotMigrationKey(h.instance, g_magic, 1));

  Tests.AssertTrue(
    "duplicate migration remains idempotent",
    h.AppendMigrationRecord(h.MigrationPayload(g_lot)));
  Tests.AssertTrue("adapter restarted", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "duplicate after rotation READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  Tests.AssertTrue(
    "conflicting migration appended",
    h.AppendMigrationRecord(h.MigrationPayload(g_lot * 2.0)));
  Tests.AssertTrue("adapter restarted", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "conflict after rotation fails closed",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.EndTest();
}

void TestA27MigrationKeySurvivesCommittedReset()
{
  Tests.BeginTest("A-27 migration key source epoch survives committed reset and compaction");
  CBootstrapHarness h;
  Tests.AssertTrue("harness prepared", h.Prepare("A27"));
  Tests.AssertTrue("legacy state seeded", h.SeedLegacyState());
  Tests.AssertTrue("mirror seeded", h.SeedMirror(g_lot));
  Tests.AssertEqualInt(
    "migration reaches READY",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_READY);

  string original_key = TGKGridFixedLotMigrationKey(h.instance, g_magic, 1);
  string reset_payload = StringFormat(
    "v1|RESET_COMMITTED|2|BUY|%s|%s|%s|%s|9",
    DoubleToString(g_step, 16),
    DoubleToString(g_lower, 16),
    DoubleToString(g_upper, 16),
    DoubleToString(4000.0, 16));
  Tests.AssertTrue(
    "epoch 2 reset record appended",
    h.storage.Append(
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      reset_payload));
  Tests.AssertTrue("adapter restarted after reset", h.ReopenAdapter());

  // WP-06D Gate C §294 and TEST_PLAN MT-1: a legacy anchored Step/Bounds reset
  // is not a committed Mode Reset, so a Mirror left at the previous Config
  // Epoch may never be repaired automatically. The gate must stay closed.
  Tests.AssertEqualInt(
    "stale Mirror after legacy reset fails closed",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.AssertEqualInt(
    "failure stage is LIFECYCLE_MIRROR",
    (int)h.bootstrap.Stage(),
    (int)TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);
  Tests.AssertEqualString(
    "verdict is a repairable config mismatch",
    h.bootstrap.MirrorVerdictText(),
    "REPAIRABLE_CONFIG_MISMATCH");

  long mirror_epoch = 0;
  Tests.AssertTrue("mirror readable", h.ReadMirrorConfigEpoch(mirror_epoch));
  Tests.AssertEqualLong(
    "Mirror was not rewritten from Canonical",
    mirror_epoch,
    1);

  STGKGridPersistedConfigProjection config;
  Tests.AssertTrue(
    "committed configuration readable",
    h.reducer.TryGetPersistedConfig(config));
  Tests.AssertEqualLong("current Config Epoch is 2", config.config_epoch, 2);
  Tests.AssertTrue("Fixed Lot remains present", config.has_fixed_lot);
  Tests.AssertEqualDouble("Fixed Lot unchanged", config.fixed_lot, g_lot, 0.00000001);
  Tests.AssertEqualString(
    "original epoch-1 migration key retained",
    config.fixed_lot_migration_key,
    original_key);

  string snapshot = "";
  long checkpoint = 0;
  Tests.AssertTrue("snapshot exported after reset", h.ExportCanonical(snapshot, checkpoint));
  Tests.AssertTrue("snapshot compacted after reset", h.storage.Rotate(snapshot, checkpoint));
  Tests.AssertTrue("adapter restarted after compaction", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "restore after compaction still fails closed",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);

  CTGKGridEntryMappingReducer replayed;
  Tests.AssertTrue("canonical replay after compaction", h.ReplayInto(replayed));
  STGKGridPersistedConfigProjection compacted_config;
  Tests.AssertTrue(
    "compacted configuration readable",
    replayed.TryGetPersistedConfig(compacted_config));
  Tests.AssertEqualLong(
    "Config Epoch survives compaction",
    compacted_config.config_epoch,
    2);
  Tests.AssertEqualString(
    "migration key survives compaction",
    compacted_config.fixed_lot_migration_key,
    original_key);

  Tests.AssertTrue(
    "original migration duplicate appended after reset",
    h.AppendMigrationRecord(h.MigrationPayload(g_lot)));
  Tests.AssertTrue("adapter restarted for duplicate", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "old-source duplicate keeps the gate closed",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);

  bool has_lot = false;
  double restored_lot = 0.0;
  string restored_key = "";
  Tests.AssertTrue(
    "canonical migration projection readable",
    h.ReadCanonicalFixedLot(has_lot, restored_lot, restored_key));
  Tests.AssertTrue("Lot remains present", has_lot);
  Tests.AssertEqualDouble("Lot remains unchanged", restored_lot, g_lot, 0.00000001);
  Tests.AssertEqualString("migration key remains epoch 1", restored_key, original_key);

  Tests.AssertTrue(
    "conflicting old-source migration appended",
    h.AppendMigrationRecord(h.MigrationPayload(g_lot * 2.0)));
  Tests.AssertTrue("adapter restarted for conflict", h.ReopenAdapter());
  Tests.AssertEqualInt(
    "conflicting duplicate still fails closed",
    (int)h.Run(g_lot),
    (int)TGK_GRID_BOOTSTRAP_RECOVERY_ERROR);
  Tests.EndTest();
}

int OnInit()
{
  g_symbol = _Symbol;
  g_lot = SymbolInfoDouble(g_symbol, SYMBOL_VOLUME_MIN);
  if(!MathIsValidNumber(g_lot) || g_lot <= 0.0)
    g_lot = 0.01;
  Tests.BeginSuite("WP-06A Bootstrap & Recovery Gate");

  TestA01FreshInstance();
  TestA02InvalidInputs();
  TestA03InvalidFixedLot();
  TestA04IdentityFailureBlocks();
  TestA05FreshNoState();
  TestA06MissingStateWithPosition();
  TestA07CorruptSnapshot();
  TestA08IdentityMismatch();
  TestA09GateReleased();
  TestA10UnstableSnapshot();
  TestA11OrphanPosition();
  TestA12ForeignPositions();
  TestA13RepeatedInit();
  TestA14DeinitKeepsState();
  TestA15DiagnosticStage();
  TestA16MigrationAdoptsInput();
  TestA17MigrationBlockedByPosition();
  TestA18MigrationBlockedByUnresolvedRequest();
  TestA19MirrorMismatch();
  TestA20MigrationAppendFailure();
  TestA21RestartAfterMigration();
  TestA22UncommittedInputs();
  TestA23LegacySchemaCompatibility();
  TestA24SchemaTwoReplay();
  TestA25DuplicateMigration();
  TestA26SnapshotRotation();
  TestA27MigrationKeySurvivesCommittedReset();

  Tests.EndSuite();
  return(INIT_SUCCEEDED);
}

void OnTick()
{
  // No trading in this test EA.
}

void OnDeinit(const int reason)
{
  // Nothing to clean up: tests never send a Trade Request.
}
