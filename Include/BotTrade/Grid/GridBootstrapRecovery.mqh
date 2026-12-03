#ifndef BOTTRADE_GRID_BOOTSTRAP_RECOVERY_MQH
#define BOTTRADE_GRID_BOOTSTRAP_RECOVERY_MQH

#include <BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh>
#include <BotTrade/Grid/GridOpenPositionReconciliation.mqh>
#include <BotTrade/Grid/GridPersistence.mqh>

// WP-06A Bootstrap & Recovery Gate.
//
// This adapter composes the already-approved core components in the order the
// WP-06A contract requires: input/symbol validation, canonical Mapping
// Snapshot + Journal recovery, the D-06-04 Fixed Lot migration, Lifecycle
// mirror validation, Runtime Hydration from the canonical projection and the
// WP-05C Reconciliation Gate. It never sends, modifies or closes a trade.
//
// A fresh instance with no canonical Grid state reaches WAIT_INITIAL_ENTRY and
// persists nothing; WP-06C's Initial Bootstrap owns that state.

enum ENUM_TGK_GRID_BOOTSTRAP_STATUS
{
  // Initialization was refused before any durable or runtime action.
  TGK_GRID_BOOTSTRAP_BLOCKED = 0,
  // A genuinely fresh instance is waiting for WP-06C Initial Entry.
  TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY,
  // Durable recovery and WP-05C reconciliation succeeded; the gate is open.
  TGK_GRID_BOOTSTRAP_READY,
  // Recovery failed and every entry/management gate stays closed.
  TGK_GRID_BOOTSTRAP_RECOVERY_ERROR
};

// Stage that produced the current status, used for diagnostics. A failure
// always names the exact stage instead of a generic error.
enum ENUM_TGK_GRID_BOOTSTRAP_STAGE
{
  TGK_GRID_BOOTSTRAP_STAGE_NONE = 0,
  TGK_GRID_BOOTSTRAP_STAGE_INPUT,
  TGK_GRID_BOOTSTRAP_STAGE_IDENTITY,
  TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY,
  TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION,
  TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION,
  TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR,
  TGK_GRID_BOOTSTRAP_STAGE_HYDRATION,
  TGK_GRID_BOOTSTRAP_STAGE_RECONCILIATION
};

struct STGKGridBootstrapInputs
{
  ENUM_TGK_GRID_MODE mode;
  double grid_step;
  double lower_bound;
  double upper_bound;
  double fixed_lot;
};

class CTGKGridBootstrapRecovery
{
private:
  CTGKGridEntryMappingSnapshotStorage *m_storage;
  CTGKGridEntryMappingReducer *m_reducer;
  CTGKGridLevelRuntimeCoordinator *m_coordinator;
  CTGKGridOpenPositionAcquirer m_acquirer;
  CTGKGridOpenPositionReconciliation m_reconciliation;
  CTGKGridSnapshotStorageJournalPort m_journal_port;
  CTGKGridPersistence m_lifecycle_mirror;

  string m_instance_id;
  string m_symbol;
  long m_magic_number;
  bool m_initialized;

  ENUM_TGK_GRID_BOOTSTRAP_STATUS m_status;
  ENUM_TGK_GRID_BOOTSTRAP_STAGE m_stage;
  bool m_has_canonical_state;
  bool m_migrated_fixed_lot;
  bool m_pending_input_change;
  bool m_fail_migration_append_for_test;
  bool m_lifecycle_mirror_absent;

  void SetResult(
    ENUM_TGK_GRID_BOOTSTRAP_STATUS status,
    ENUM_TGK_GRID_BOOTSTRAP_STAGE stage)
  {
    m_status = status;
    m_stage = stage;
  }

  bool IsValidMode(ENUM_TGK_GRID_MODE mode)
  {
    return mode == TGK_GRID_MODE_BUY || mode == TGK_GRID_MODE_SELL;
  }

  // Chart Symbol trading constraints. No account mutation and no Trade
  // Request is performed here.
  bool ValidateSymbolConstraints()
  {
    double tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
    int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
    double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
    if(!MathIsValidNumber(tick_size) ||
       !MathIsValidNumber(point) ||
       tick_size <= 0.0 ||
       point <= 0.0 ||
       digits < 0)
      return false;

    return true;
  }

  // Mode, Bounds, Step and Fixed Lot. A valid Lot is positive and aligned with
  // the Symbol volume min/max/step limits.
  bool ValidateInputs(STGKGridBootstrapInputs &inputs)
  {
    if(!IsValidMode(inputs.mode) ||
       !ValidateSymbolConstraints() ||
       !MathIsValidNumber(inputs.grid_step) ||
       inputs.grid_step <= 0.0 ||
       !MathIsValidNumber(inputs.lower_bound) ||
       !MathIsValidNumber(inputs.upper_bound) ||
       inputs.lower_bound <= 0.0 ||
       inputs.upper_bound <= 0.0 ||
       inputs.lower_bound >= inputs.upper_bound ||
       inputs.upper_bound - inputs.lower_bound < inputs.grid_step)
      return false;

    double normalized_lot = 0.0;
    int volume_digits = 0;
    return TGKGridNormalizeFixedLot(
      m_symbol,
      inputs.fixed_lot,
      normalized_lot,
      volume_digits);
  }

  ulong ParseTicketLiteral(string value)
  {
    int length = StringLen(value);
    if(length <= 0 || length > 20)
      return 0;

    ulong parsed = 0;
    for(int index = 0; index < length; index++)
    {
      ushort character = StringGetCharacter(value, index);
      if(character < '0' || character > '9')
        return 0;

      ulong digit = (ulong)(character - '0');
      if(parsed > 1844674407370955161)
        return 0;
      if(parsed == 1844674407370955161 && digit > 5)
        return 0;

      parsed = parsed * 10 + digit;
    }

    return parsed;
  }

  // Read-only projection of the committed Reducer state into the Runtime
  // Hydration inputs. Nothing is derived from Inputs or Order Comments.
  bool BuildHydrationProjection(
    STGKGridPersistedConfigProjection &config,
    ENUM_TGK_GRID_LEVEL_STATE &anchor_state,
    STGKGridLevelStateHydration &level_states[],
    STGKGridLevelPositionRecord &positions[],
    STGKGridEntryRequestHydration &entry_request)
  {
    ArrayResize(level_states, 0);
    ArrayResize(positions, 0);
    entry_request.present = false;
    entry_request.request_id = "";
    entry_request.is_anchor = false;
    entry_request.level_index = -1;
    entry_request.requested_volume = 0.0;
    anchor_state = TGK_GRID_LEVEL_READY;

    if(!m_reducer.TryGetPersistedConfig(config))
      return false;

    if(!m_reducer.TryGetAnchorState(anchor_state))
      return false;

    int normal_level_count = config.persisted_level_count - 1;
    if(normal_level_count <= 0 ||
       m_reducer.LevelCount() != normal_level_count)
      return false;

    if(ArrayResize(level_states, normal_level_count) != normal_level_count)
      return false;

    for(int level_index = 0; level_index < normal_level_count; level_index++)
    {
      int state_value = m_reducer.LevelStateAt(level_index);
      if(state_value < (int)TGK_GRID_LEVEL_READY ||
         state_value > (int)TGK_GRID_LEVEL_WAIT_ACTIVATION)
        return false;

      level_states[level_index].level_index = level_index;
      level_states[level_index].state = (ENUM_TGK_GRID_LEVEL_STATE)state_value;
    }

    int mapping_count = m_reducer.PositionCount();
    if(ArrayResize(positions, mapping_count) != mapping_count)
      return false;

    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection projection;
      if(!m_reducer.TryGetPositionMappingAt(index, projection))
        return false;

      ulong ticket = ParseTicketLiteral(projection.position_ticket);
      if(ticket == 0)
        return false;

      positions[index].ticket = ticket;
      positions[index].symbol = projection.symbol;
      positions[index].magic_number = projection.magic_number;
      positions[index].is_anchor = projection.target_kind == "ANCHOR";
      positions[index].level_index = projection.level_index;
      positions[index].volume = projection.remaining_volume;
      positions[index].position_identifier = projection.position_identifier;
    }

    bool has_unresolved_request = false;
    STGKGridMappingRequestState request_state;
    if(!m_reducer.TryGetUnresolvedRequest(
      has_unresolved_request,
      request_state))
      return false;

    if(has_unresolved_request)
    {
      entry_request.present = true;
      entry_request.request_id = request_state.request_id;
      entry_request.is_anchor = request_state.target_kind == "ANCHOR";
      entry_request.level_index = request_state.level_index;
      entry_request.requested_volume = request_state.requested_volume;
    }

    return true;
  }

  // Valid pre-configuration shapes only. Anything else at Config Epoch 0 is a
  // contradictory store and fails closed.
  bool ValidatePreConfigurationState()
  {
    if(m_reducer.ConfigEpoch() != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH ||
       m_reducer.HasCanonicalConfig() ||
       m_reducer.LevelCount() != 0 ||
       m_reducer.PositionCount() != 0)
      return false;

    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    if(!m_reducer.TryGetInitialIntentProjection(has_request, projection))
      return false;

    if(!has_request)
      return m_reducer.RequestCount() == 0 && m_reducer.DealCount() == 0;

    // A restored Initial Request is valid durable evidence. Its capture,
    // no-fill resolution and Bootstrap are validated by WP-06C.1.
    return projection.present;
  }

  // D-06-04: Lifecycle persistence owns orchestration/reset metadata only. Its
  // overlapping configuration fields are legacy mirrors of the canonical
  // projection, so any mismatch fails closed instead of picking a winner.
  bool ValidateLifecycleMirror(
    STGKGridPersistedConfigProjection &config,
    double canonical_lot)
  {
    if(!m_lifecycle_mirror.Initialize(m_symbol, m_instance_id))
      return false;

    if(!m_lifecycle_mirror.HasSnapshot())
    {
      // WP-06C.1: a configuration created by an atomic Initial Bootstrap has no
      // legacy Lifecycle mirror by definition, because it never came from a
      // legacy Grid state. The canonical projection is the sole authority for
      // that origin. The caller may only tolerate an ABSENT mirror, never a
      // conflicting one.
      m_lifecycle_mirror_absent = true;
      return false;
    }

    STGKGridInstanceData data;
    if(!m_lifecycle_mirror.Restore(data))
      return false;

    if(data.instance_id != m_instance_id ||
       data.symbol != m_symbol ||
       data.magic_number != m_magic_number)
      return false;

    if(MathAbs(data.fixed_lot - canonical_lot) > 0.00000001)
      return false;

    if(data.mode != config.mode)
      return false;

    if(MathAbs(data.grid_step_price - config.grid_step) > 0.00000001)
      return false;

    if(config.anchor_price > 0.0 &&
       MathAbs(data.anchor_price - config.anchor_price) > 0.00000001)
      return false;

    if(data.state == TGK_GRID_STATE_ACTIVE &&
       data.level_count != config.persisted_level_count)
      return false;

    return true;
  }

  // Inputs that differ from the committed configuration are a pending config
  // change. WP-06A never applies it: the canonical Config Epoch and geometry
  // stay unchanged until a committed reset transition succeeds (WP-06D).
  void DetectPendingInputChange(
    STGKGridPersistedConfigProjection &config,
    STGKGridBootstrapInputs &inputs,
    double canonical_lot)
  {
    m_pending_input_change =
      inputs.mode != config.mode ||
      MathAbs(inputs.grid_step - config.grid_step) > 0.00000001 ||
      MathAbs(inputs.lower_bound - config.lower_bound) > 0.00000001 ||
      MathAbs(inputs.upper_bound - config.upper_bound) > 0.00000001 ||
      MathAbs(inputs.fixed_lot - canonical_lot) > 0.00000001;
  }

public:
  CTGKGridBootstrapRecovery()
  {
    m_storage = NULL;
    m_reducer = NULL;
    m_coordinator = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;
    m_initialized = false;
    m_status = TGK_GRID_BOOTSTRAP_BLOCKED;
    m_stage = TGK_GRID_BOOTSTRAP_STAGE_NONE;
    m_has_canonical_state = false;
    m_migrated_fixed_lot = false;
    m_pending_input_change = false;
    m_fail_migration_append_for_test = false;
    m_lifecycle_mirror_absent = false;
  }

  // Test seam for the "append/flush failed or uncertain" branch. Production
  // never enables it; it exists so the Fail Closed guarantee can be verified
  // without an unwritable Journal.
  bool SetMigrationAppendFailureForTest(bool enabled)
  {
    m_fail_migration_append_for_test = enabled;
    return true;
  }

  // The Caller must have allocated a stable Instance Identity/Magic first.
  // Storage and Reducer initialization failures keep every gate closed.
  bool Initialize(
    CTGKGridEntryMappingSnapshotStorage &storage,
    CTGKGridEntryMappingReducer &reducer,
    CTGKGridLevelRuntimeCoordinator &coordinator,
    CTGKGridOpenPositionSource &position_source,
    string instance_id,
    string symbol,
    long magic_number)
  {
    m_initialized = false;
    m_storage = NULL;
    m_reducer = NULL;
    m_coordinator = NULL;
    m_status = TGK_GRID_BOOTSTRAP_BLOCKED;
    m_stage = TGK_GRID_BOOTSTRAP_STAGE_NONE;
    m_has_canonical_state = false;
    m_migrated_fixed_lot = false;
    m_pending_input_change = false;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;

    if(instance_id == "" ||
       symbol == "" ||
       magic_number <= 0)
      return false;

    m_stage = TGK_GRID_BOOTSTRAP_STAGE_IDENTITY;
    if(!storage.Initialize(symbol, instance_id))
      return false;

    if(!reducer.Initialize(symbol, magic_number, instance_id))
      return false;

    if(!m_acquirer.Initialize(position_source, symbol, magic_number))
      return false;

    if(!m_journal_port.Bind(storage))
      return false;

    m_storage = GetPointer(storage);
    m_reducer = GetPointer(reducer);
    m_coordinator = GetPointer(coordinator);
    if(CheckPointer(m_storage) == POINTER_INVALID ||
       CheckPointer(m_reducer) == POINTER_INVALID ||
       CheckPointer(m_coordinator) == POINTER_INVALID)
      return false;

    m_instance_id = instance_id;
    m_symbol = symbol;
    m_magic_number = magic_number;
    m_initialized = true;
    m_stage = TGK_GRID_BOOTSTRAP_STAGE_NONE;
    return true;
  }

  // Full WP-06A initialization. Returns only after the durable state is proven
  // and, for a restored instance, WP-05C released the Reconciliation Gate.
  ENUM_TGK_GRID_BOOTSTRAP_STATUS Run(
    STGKGridBootstrapInputs &inputs,
    double current_bid,
    double current_ask)
  {
    SetResult(TGK_GRID_BOOTSTRAP_BLOCKED, TGK_GRID_BOOTSTRAP_STAGE_NONE);
    m_has_canonical_state = false;
    m_migrated_fixed_lot = false;
    m_pending_input_change = false;
    m_lifecycle_mirror_absent = false;

    if(!m_initialized ||
       CheckPointer(m_storage) == POINTER_INVALID ||
       CheckPointer(m_reducer) == POINTER_INVALID ||
       CheckPointer(m_coordinator) == POINTER_INVALID)
    {
      SetResult(
        TGK_GRID_BOOTSTRAP_BLOCKED,
        TGK_GRID_BOOTSTRAP_STAGE_IDENTITY);
      return m_status;
    }

    // 1. Inputs and Symbol trading constraints, before any mutation.
    if(!ValidateInputs(inputs) ||
       !m_reducer.Initialize(m_symbol, m_magic_number, m_instance_id))
    {
      SetResult(
        TGK_GRID_BOOTSTRAP_BLOCKED,
        TGK_GRID_BOOTSTRAP_STAGE_INPUT);
      return m_status;
    }

    // 4. One Complete/Stable full-account Snapshot, acquired before any
    // durable decision, so an unsafe instance is never migrated or adopted.
    STGKGridOpenPositionSnapshot snapshot;
    SetResult(
      TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
      TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION);
    bool acquired = m_acquirer.Acquire(0, snapshot);
    int owned_count = acquired ? m_acquirer.OwnedCount() : -1;

    // 3/5. A genuinely fresh instance owns no canonical Grid state. A corrupt
    // or unreadable store is never "fresh": it must fail closed instead.
    if(!m_storage.HasCommittedState())
    {
      if(m_storage.RecoveryStatus() != TGK_GRID_MAPPING_STATUS_NORMAL)
      {
        SetResult(
          TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
          TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY);
        return m_status;
      }

      if(!acquired || owned_count != 0)
      {
        SetResult(
          TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
          TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION);
        return m_status;
      }

      SetResult(
        TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY,
        TGK_GRID_BOOTSTRAP_STAGE_NONE);
      return m_status;
    }

    // An instance that already owns a committed manifest must prove a Complete
    // and Stable account Snapshot before any recovery decision is taken.
    if(!acquired)
    {
      SetResult(
        TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
        TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION);
      return m_status;
    }

    // 3. Canonical Mapping Snapshot + Journal is the sole configuration
    // authority; it is replayed before any Lifecycle metadata is considered.
    SetResult(
      TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
      TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY);
    string snapshot_payload = "";
    long checkpoint_sequence = 0;
    STGKGridMappingJournalRecord records[];
    int record_count = 0;
    long next_sequence = 0;
    if(!m_storage.Replay(
      snapshot_payload,
      checkpoint_sequence,
      records,
      record_count,
      next_sequence))
      return m_status;

    if(!m_reducer.RestoreSnapshot(snapshot_payload, checkpoint_sequence))
      return m_status;

    if(!m_reducer.Replay(records, record_count))
      return m_status;

    // WP-06C.1 pre-configuration branch. A committed manifest whose Config
    // Epoch is still 0 is a valid empty/pending Initial Entry store, not
    // corruption, and WP-06A must not treat it as a canonical Grid. Its
    // Initial Entry lifecycle belongs to CTGKGridInitialEntryRuntime.
    if(m_reducer.ConfigEpoch() == TGK_GRID_MAPPING_PRE_CONFIG_EPOCH)
    {
      if(!ValidatePreConfigurationState())
        return m_status;

      SetResult(TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY, TGK_GRID_BOOTSTRAP_STAGE_NONE);
      return m_status;
    }

    m_has_canonical_state = true;

    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config))
      return m_status;

    // 5. D-06-04 Fixed Lot migration, only for a persisted legacy canonical
    // Grid state that a Complete/Stable Snapshot proves to be empty.
    bool has_fixed_lot = false;
    double canonical_lot = 0.0;
    string migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    if(!m_reducer.TryGetFixedLot(has_fixed_lot, canonical_lot, migration_key))
      return m_status;

    if(!has_fixed_lot)
    {
      SetResult(
        TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
        TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION);

      if(!acquired || owned_count != 0)
        return m_status;

      bool has_unresolved_request = false;
      STGKGridMappingRequestState unresolved_request;
      if(!m_reducer.TryGetUnresolvedRequest(
        has_unresolved_request,
        unresolved_request) ||
         has_unresolved_request)
        return m_status;

      string migration_payload = "";
      if(!m_reducer.BuildFixedLotMigrationPayload(
        inputs.fixed_lot,
        migration_payload))
        return m_status;

      // Append + flush precedes in-memory publication. A failed or uncertain
      // append must never publish the Lot or release the gate.
      if(m_fail_migration_append_for_test ||
         !m_storage.Append(
           TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
           migration_payload))
        return m_status;

      if(!m_reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION,
        migration_payload))
        return m_status;

      m_migrated_fixed_lot = true;

      if(!m_reducer.TryGetFixedLot(
        has_fixed_lot,
        canonical_lot,
        migration_key) ||
         !has_fixed_lot)
        return m_status;
    }

    SetResult(
      TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
      TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR);
    m_lifecycle_mirror_absent = false;
    if(!ValidateLifecycleMirror(config, canonical_lot))
    {
      bool initial_bootstrap_origin =
        config.has_fixed_lot &&
        config.fixed_lot_migration_key == TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
      if(!initial_bootstrap_origin || !m_lifecycle_mirror_absent)
        return m_status;
    }

    DetectPendingInputChange(config, inputs, canonical_lot);

    // 8. Runtime Hydration exclusively from the canonical projection.
    SetResult(
      TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
      TGK_GRID_BOOTSTRAP_STAGE_HYDRATION);
    ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_READY;
    STGKGridLevelStateHydration level_states[];
    STGKGridLevelPositionRecord positions[];
    STGKGridEntryRequestHydration entry_request;

    if(!BuildHydrationProjection(
      config,
      anchor_state,
      level_states,
      positions,
      entry_request))
      return m_status;

    if(!m_coordinator.HydrateRuntimeState(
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
      current_bid,
      current_ask,
      anchor_state,
      level_states,
      positions,
      entry_request))
      return m_status;

    // 10-12. WP-05C reconciliation with the same authority. An accepted
    // unresolved Request keeps the Entry gate closed after recovery.
    SetResult(
      TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
      TGK_GRID_BOOTSTRAP_STAGE_RECONCILIATION);
    if(!m_reconciliation.Initialize(
      m_acquirer,
      m_journal_port,
      m_symbol,
      m_magic_number,
      m_instance_id,
      config.mode,
      config.config_epoch))
      return m_status;

    ENUM_TGK_GRID_RECONCILIATION_STATUS reconcile_status =
      m_reconciliation.Run(
        m_reducer,
        m_coordinator,
        current_bid,
        current_ask);

    if(reconcile_status != TGK_GRID_RECONCILIATION_APPLIED &&
       reconcile_status != TGK_GRID_RECONCILIATION_NO_CHANGE)
      return m_status;

    if(m_reconciliation.IsRecoveryRequired() ||
       m_coordinator.IsReconciliationPending() ||
       m_coordinator.RestoreStatus() !=
         TGK_GRID_RUNTIME_RESTORE_PENDING_RECONCILIATION)
      return m_status;

    SetResult(TGK_GRID_BOOTSTRAP_READY, TGK_GRID_BOOTSTRAP_STAGE_NONE);
    return m_status;
  }

  ENUM_TGK_GRID_BOOTSTRAP_STATUS Status()
  {
    return m_status;
  }

  ENUM_TGK_GRID_BOOTSTRAP_STAGE Stage()
  {
    return m_stage;
  }

  bool HasCanonicalState()
  {
    return m_has_canonical_state;
  }

  bool MigratedFixedLot()
  {
    return m_migrated_fixed_lot;
  }

  bool HasPendingInputChange()
  {
    return m_pending_input_change;
  }

  string InstanceId()
  {
    return m_instance_id;
  }

  long MagicNumber()
  {
    return m_magic_number;
  }

  string StatusText()
  {
    if(m_status == TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY)
      return "WAIT_INITIAL_ENTRY";
    if(m_status == TGK_GRID_BOOTSTRAP_READY)
      return "READY";
    if(m_status == TGK_GRID_BOOTSTRAP_RECOVERY_ERROR)
      return "RECOVERY_ERROR";
    return "BLOCKED";
  }

  string StageText()
  {
    switch(m_stage)
    {
      case TGK_GRID_BOOTSTRAP_STAGE_INPUT:
        return "INPUT";
      case TGK_GRID_BOOTSTRAP_STAGE_IDENTITY:
        return "IDENTITY";
      case TGK_GRID_BOOTSTRAP_STAGE_CANONICAL_RECOVERY:
        return "CANONICAL_RECOVERY";
      case TGK_GRID_BOOTSTRAP_STAGE_SNAPSHOT_ACQUISITION:
        return "SNAPSHOT_ACQUISITION";
      case TGK_GRID_BOOTSTRAP_STAGE_FIXED_LOT_MIGRATION:
        return "FIXED_LOT_MIGRATION";
      case TGK_GRID_BOOTSTRAP_STAGE_LIFECYCLE_MIRROR:
        return "LIFECYCLE_MIRROR";
      case TGK_GRID_BOOTSTRAP_STAGE_HYDRATION:
        return "HYDRATION";
      case TGK_GRID_BOOTSTRAP_STAGE_RECONCILIATION:
        return "RECONCILIATION";
      default:
        return "NONE";
    }
  }
};

#endif
