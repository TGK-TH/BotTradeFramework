#ifndef BOTTRADE_GRID_NORMAL_ENTRY_RUNTIME_MQH
#define BOTTRADE_GRID_NORMAL_ENTRY_RUNTIME_MQH

#include <BotTrade/Grid/GridEntryExecutionAdapter.mqh>
#include <BotTrade/Grid/GridEntryExecutionPipeline.mqh>
#include <BotTrade/Grid/GridOpenPositionReconciliation.mqh>
#include <BotTrade/Grid/GridOpenPositionSnapshot.mqh>

// WP-06C.2 Normal Entry Runtime & Position Mapping orchestration.
//
// One serialized runtime cycle consumes the WP-06B completed-fill projection,
// matches it against the exact current unresolved Entry Request, proves one
// exact owned Position from a complete/stable snapshot, appends the existing
// POSITION_MAPPING record, publishes it through Reducer ApplyCommittedRecord,
// hydrates the Coordinator from the canonical projection and releases the
// WP-05C Reconciliation Gate before any new candidate is offered.
//
// It also persists every normal Level activation the Engine observed before
// the existing Candidate -> Resolver -> Policy -> Adapter path may authorize a
// Request, preserves one process-local deferred candidate across the
// post-Mapping Coordinator hydration, and enforces one candidate evaluation per
// quote identity, canonical Bounds and the canonical Fixed Lot.
//
// This adapter never sends a Trade Request itself, never creates a second
// Mapping store, never adopts a Foreign/other-instance Position and never
// closes or modifies a Position.

#define TGK_GRID_NORMAL_ENTRY_VOLUME_EPSILON 0.00000001

enum ENUM_TGK_GRID_NORMAL_ENTRY_STATUS
{
  // Initialization was refused before any durable or runtime action.
  TGK_GRID_NORMAL_ENTRY_BLOCKED = 0,
  // Gate open, no Candidate offered by this cycle.
  TGK_GRID_NORMAL_ENTRY_IDLE,
  // The current Entry Request still waits for exact WP-06B evidence.
  TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED,
  // A durable Mapping/No-fill hand-off still waits for WP-05C Gate release.
  TGK_GRID_NORMAL_ENTRY_RECONCILIATION_PENDING,
  // A Coordinator Candidate was discarded because the executable quote was
  // outside the inclusive canonical Bounds. No Request was sent.
  TGK_GRID_NORMAL_ENTRY_CANDIDATE_DISCARDED,
  // One Candidate was routed through the existing Pipeline and recorded.
  TGK_GRID_NORMAL_ENTRY_CANDIDATE_RECORDED,
  // Fail Closed: evidence, storage or reconciliation is not trustworthy.
  TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR
};

// Diagnostics of one serialized runtime cycle. Every field is derived from the
// work this cycle actually performed.
struct STGKGridNormalEntryCycleOutcome
{
  bool new_tick;
  bool reconciliation_run;
  bool mapping_committed;
  bool level_activation_committed;
  bool adapter_called;
  bool candidate_discarded_outside_bounds;
  int activated_level_count;
  string request_id;
};

class CTGKGridNormalEntryRuntime
{
private:
  CTGKGridEntryMappingSnapshotStorage *m_storage;
  CTGKGridEntryMappingReducer *m_reducer;
  CTGKGridLevelRuntimeCoordinator *m_coordinator;
  ITGKGridEntryExecutionPort *m_port;

  CTGKGridOpenPositionAcquirer m_mapping_acquirer;
  CTGKGridOpenPositionAcquirer m_reconciliation_acquirer;
  CTGKGridSnapshotStorageJournalPort m_journal_port;
  CTGKGridOpenPositionReconciliation m_reconciliation;
  CTGKGridEntryExecutionAdapter m_adapter;
  CTGKGridEntryExecutionPipeline m_pipeline;

  string m_instance_id;
  string m_symbol;
  long m_magic_number;
  bool m_initialized;
  bool m_recovery_required;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS m_status;

  // Last quote identity that authorized a price evaluation. A new tuple
  // (time_msc, Bid, Ask) is required before another evaluation.
  bool m_has_quote_identity;
  long m_last_time_msc;
  double m_last_bid;
  double m_last_ask;

  // Exact Request ID of the Request this process sent and has not resolved.
  string m_active_request_id;
  int m_evaluation_count;

  bool m_fail_mapping_append_for_test;
  bool m_fail_mapping_consume_for_test;
  bool m_fail_reconciliation_gate_for_test;
  bool m_fail_reconciliation_hydration_for_test;

  // Outcome of the last Position acquisition attempted for Mapping. INVALID
  // (enumeration/property read failure) and UNSTABLE (bounded two-scan retries
  // exhausted) are kept distinct for diagnostics, but both fail closed.
  ENUM_TGK_GRID_OPEN_POSITION_STATUS m_last_acquisition_status;

  void ResetOutcome(STGKGridNormalEntryCycleOutcome &outcome)
  {
    outcome.new_tick = false;
    outcome.reconciliation_run = false;
    outcome.mapping_committed = false;
    outcome.level_activation_committed = false;
    outcome.adapter_called = false;
    outcome.candidate_discarded_outside_bounds = false;
    outcome.activated_level_count = 0;
    outcome.request_id = "";
  }

  void ResetQuoteIdentity()
  {
    m_has_quote_identity = false;
    m_last_time_msc = 0;
    m_last_bid = 0.0;
    m_last_ask = 0.0;
  }

  bool IsValidQuote(double bid, double ask)
  {
    return MathIsValidNumber(bid) &&
           MathIsValidNumber(ask) &&
           bid > 0.0 &&
           ask >= bid;
  }

  bool IsNewQuote(long time_msc, double bid, double ask)
  {
    if(!m_has_quote_identity)
      return true;

    return time_msc != m_last_time_msc ||
           bid != m_last_bid ||
           ask != m_last_ask;
  }

  void MarkQuoteObserved(long time_msc, double bid, double ask)
  {
    m_has_quote_identity = true;
    m_last_time_msc = time_msc;
    m_last_bid = bid;
    m_last_ask = ask;
  }

  bool IsToken(string value)
  {
    return value != "" &&
           StringFind(value, "|") < 0 &&
           StringFind(value, "\n") < 0 &&
           StringFind(value, "\r") < 0;
  }

  string ModeToken(ENUM_TGK_GRID_MODE mode)
  {
    if(mode == TGK_GRID_MODE_BUY)
      return "BUY";
    if(mode == TGK_GRID_MODE_SELL)
      return "SELL";
    return "";
  }

  double TickSize()
  {
    double tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
    if(!MathIsValidNumber(tick_size) || tick_size <= 0.0)
      return 0.0;
    return tick_size;
  }

  double VolumeStep()
  {
    double step = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
    if(!MathIsValidNumber(step) || step <= 0.0)
      return 0.0;
    return step;
  }

  // Volume normalized to the Symbol volume grid. A zero result means the
  // Symbol volume constraints were invalid, never an accepted volume.
  double NormalizeVolume(double volume)
  {
    double step = VolumeStep();
    if(!MathIsValidNumber(volume) || volume <= 0.0 || step <= 0.0)
      return 0.0;

    int digits = TGKGridVolumeDigits(step);
    return NormalizeDouble(MathRound(volume / step) * step, digits);
  }

  // The exact Position volume and the finalized aggregate Deal volume must
  // agree after Symbol volume normalization.
  bool VolumesEqual(double position_volume, double deal_volume)
  {
    double normalized_position = NormalizeVolume(position_volume);
    double normalized_deal = NormalizeVolume(deal_volume);
    if(normalized_position <= 0.0 || normalized_deal <= 0.0)
      return false;

    return MathAbs(normalized_position - normalized_deal) <=
           TGK_GRID_NORMAL_ENTRY_VOLUME_EPSILON;
  }

  bool HasPositionMapping(bool is_anchor, int level_index, bool &has_mapping)
  {
    has_mapping = false;
    return m_reducer.TryGetPositionMapping(
      is_anchor,
      level_index,
      has_mapping);
  }

  // Canonical coordinator projection built exclusively from the committed
  // Reducer. Nothing is derived from chart Inputs or Order Comments.
  bool BuildCoordinatorProjection(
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

      ulong ticket = (ulong)StringToInteger(projection.position_ticket);
      if(ticket == 0 ||
         StringFormat("%I64u", ticket) != projection.position_ticket)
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

  // Coordinator hydration exclusively from the canonical Reducer projection.
  // Hydration places the Coordinator in PENDING_RECONCILIATION.
  bool HydrateFromReducer(
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask)
  {
    ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_READY;
    STGKGridLevelStateHydration level_states[];
    STGKGridLevelPositionRecord positions[];
    STGKGridEntryRequestHydration entry_request;

    if(!BuildCoordinatorProjection(
      config,
      anchor_state,
      level_states,
      positions,
      entry_request))
      return false;

    return m_coordinator.HydrateRuntimeState(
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
      bid,
      ask,
      anchor_state,
      level_states,
      positions,
      entry_request);
  }

  // WP-05C with a NEW complete/stable snapshot whose base sequence includes the
  // durable Mapping. Only APPLIED/NO_CHANGE plus an explicit Gate release
  // permits later entry processing.
  bool RunReconciliation(
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    if(!m_coordinator.IsReconciliationPending())
      return false;

    if(!m_reconciliation.Initialize(
      m_reconciliation_acquirer,
      m_journal_port,
      m_symbol,
      m_magic_number,
      m_instance_id,
      config.mode,
      config.config_epoch))
      return false;

    // Initialize() clears the injection seams, so they are re-applied here for
    // the cycle that consumed them.
    m_reconciliation.SetGateFailureInjectionForTest(
      m_fail_reconciliation_gate_for_test);
    m_reconciliation.SetHydrationFailureInjectionForTest(
      m_fail_reconciliation_hydration_for_test);

    ENUM_TGK_GRID_RECONCILIATION_STATUS status = m_reconciliation.Run(
      m_reducer,
      m_coordinator,
      bid,
      ask);

    outcome.reconciliation_run = true;

    if(status != TGK_GRID_RECONCILIATION_APPLIED &&
       status != TGK_GRID_RECONCILIATION_NO_CHANGE)
      return false;

    if(m_reconciliation.IsRecoveryRequired() ||
       m_coordinator.IsReconciliationPending())
      return false;

    return true;
  }

  // Hydrate + reconcile for a fresh process, an un-hydrated Coordinator or a
  // pending post-Bootstrap Gate. The current quote never authorizes a
  // candidate: the caller already marked that identity as observed.
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS HydrateAndReconcile(
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    if(!HydrateFromReducer(config, bid, ask))
      return Fail();

    if(!RunReconciliation(config, bid, ask, outcome))
      return Fail();

    m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
    return m_status;
  }

  // §5.2/§5.3: exact stable Position evidence, durable Mapping, canonical
  // hydration and post-Mapping WP-05C. A failure never creates Mapping/ACTIVE
  // and never offers a candidate.
  void MapExactFill(
    STGKGridMappingRequestState &request,
    STGKGridCompletedFillProjection &fill,
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    // Target must still be an eligible, unmapped, canonical target.
    bool is_anchor = fill.target_kind == "ANCHOR";
    if(is_anchor)
    {
      if(fill.level_index != -1)
      {
        Fail();
        return;
      }

      ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
      if(!m_reducer.TryGetAnchorState(anchor_state) ||
         TGKGridNormalizeLevelState(anchor_state) != TGK_GRID_LEVEL_READY)
      {
        Fail();
        return;
      }
    }
    else
    {
      if(fill.target_kind != "LEVEL" ||
         fill.level_index < 0 ||
         fill.level_index >= m_reducer.LevelCount() ||
         m_reducer.LevelStateAt(fill.level_index) !=
           (int)TGK_GRID_LEVEL_READY)
      {
        Fail();
        return;
      }
    }

    bool has_mapping = true;
    if(!HasPositionMapping(is_anchor, fill.level_index, has_mapping) ||
       has_mapping)
    {
      Fail();
      return;
    }

    // One complete/stable snapshot is the only accepted Position evidence.
    // The Acquirer already performed its bounded internal retries, so a
    // remaining INVALID or UNSTABLE observation is final: SPEC §10 requires
    // Recovery Required instead of an endless "retry later" state. Nothing is
    // mapped or activated and the Request stays durably unresolved.
    long base_sequence = m_reducer.LastSequence();
    STGKGridOpenPositionSnapshot snapshot;
    m_last_acquisition_status = TGK_GRID_OPEN_POSITION_INVALID;
    if(!m_mapping_acquirer.Acquire(base_sequence, snapshot) ||
       snapshot.status != TGK_GRID_OPEN_POSITION_COMPLETE)
    {
      m_last_acquisition_status = snapshot.status;
      Fail();
      return;
    }

    m_last_acquisition_status = snapshot.status;

    int matched_index = -1;
    for(int index = 0; index < m_mapping_acquirer.OwnedCount(); index++)
    {
      STGKGridOpenPositionRecord record;
      if(!m_mapping_acquirer.TryGetOwnedAt(index, record))
      {
        Fail();
        return;
      }

      if(record.position_identifier == fill.position_identifier)
      {
        if(matched_index >= 0)
        {
          Fail();
          return;
        }
        matched_index = index;
      }
    }

    if(matched_index < 0)
    {
      Fail();
      return;
    }

    STGKGridOpenPositionRecord position;
    if(!m_mapping_acquirer.TryGetOwnedAt(matched_index, position))
    {
      Fail();
      return;
    }

    // Identity, ownership, volume and open-price evidence. Foreign Symbol/Magic
    // Positions never reach this branch because the Acquirer filters them out.
    if(position.symbol != m_symbol ||
       position.magic_number != m_magic_number ||
       position.ticket == 0 ||
       position.position_identifier != fill.position_identifier ||
       !TGKGridIsDecimalPositionIdentifier(position.position_identifier) ||
       !MathIsValidNumber(position.volume) ||
       position.volume <= 0.0 ||
       !VolumesEqual(position.volume, fill.aggregate_volume))
    {
      Fail();
      return;
    }

    double tick_size = TickSize();
    if(tick_size <= 0.0 ||
       !MathIsValidNumber(position.price_open) ||
       position.price_open <= 0.0 ||
       MathAbs(position.price_open - fill.fill_price) > tick_size + 0.0000000001)
    {
      Fail();
      return;
    }

    // Consume exactly once against the same LastSequence captured above. A
    // used token, a superseded generation or a Base Sequence that no longer
    // matches the Reducer means the evidence is stale, which SPEC §10 lists as
    // Recovery Required; the evidence must never be silently retried into a
    // later Mapping.
    if(m_fail_mapping_consume_for_test ||
       !m_mapping_acquirer.Consume(snapshot, m_reducer.LastSequence()))
    {
      Fail();
      return;
    }

    long next_sequence = 0;
    if(!m_storage.NextSequence(next_sequence) ||
       next_sequence != m_reducer.LastSequence() + 1)
    {
      Fail();
      return;
    }

    string position_ticket = StringFormat("%I64u", position.ticket);
    string payload = StringFormat(
      "v1|%s|%s|%I64d|%s|%d|%s|%s|%s|%I64d|%s",
      request.request_id,
      m_symbol,
      m_magic_number,
      fill.target_kind,
      fill.level_index,
      position.position_identifier,
      position_ticket,
      DoubleToString(position.volume, 8),
      config.config_epoch,
      m_instance_id);

    // Durable append precedes the in-memory publication. A failed append never
    // publishes Mapping/ACTIVE and keeps the Request unresolved.
    if(m_fail_mapping_append_for_test ||
       !m_storage.Append(
         TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
         payload))
    {
      m_status = TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED;
      return;
    }

    // Mapping + target ACTIVE + Request resolution are published atomically by
    // the existing Reducer dispatch. A failure keeps the durable record and
    // requires canonical replay instead of a compensating Mapping.
    if(!m_reducer.ApplyCommittedRecord(
      TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
      payload))
    {
      Fail();
      return;
    }

    outcome.mapping_committed = true;

    // §8: preserve the one process-local deferred candidate across the
    // canonical Hydration that clears it.
    STGKGridLevelCandidate deferred;
    bool has_deferred = false;
    if(!m_coordinator.CaptureDeferredCandidate(deferred, has_deferred))
    {
      Fail();
      return;
    }

    if(!HydrateFromReducer(config, bid, ask))
    {
      Fail();
      return;
    }

    if(!RunReconciliation(config, bid, ask, outcome))
    {
      Fail();
      return;
    }

    m_active_request_id = "";

    // Only after the Gate is released and the Request resolved may a still
    // eligible, unmapped candidate return. It is offered no earlier than the
    // next new tick because this cycle already consumed its quote identity.
    if(has_deferred && !m_coordinator.RestoreDeferredCandidate(deferred))
      has_deferred = false;

    m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
  }

  // §5.5: an exact terminal no-fill of the current Request creates no Mapping.
  // The Coordinator is rebuilt from the canonical resolved state and WP-05C
  // releases the Gate before the next candidate.
  void ResolveNoFill(
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    bool has_fill = false;
    STGKGridCompletedFillProjection fill;
    if(!m_reducer.TryGetCompletedFillProjection(has_fill, fill) ||
       !has_fill ||
       !fill.finalized ||
       !fill.no_fill)
    {
      Fail();
      return;
    }

    string expected_request_id = m_coordinator.PendingRequestId();
    if(expected_request_id == "")
      expected_request_id = m_active_request_id;

    if(expected_request_id == "" ||
       fill.request_id != expected_request_id)
    {
      Fail();
      return;
    }

    if(!HydrateFromReducer(config, bid, ask))
    {
      Fail();
      return;
    }

    if(!RunReconciliation(config, bid, ask, outcome))
    {
      Fail();
      return;
    }

    m_active_request_id = "";
    m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
  }

  // §4 step 4-5 and §5.1: resolve only the exact current Request from exact
  // evidence. A finalized projection of an older Request is ignored while the
  // current Request stays unresolved.
  void ResolveCurrentRequest(
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    bool has_request = false;
    STGKGridMappingRequestState request;
    if(!m_reducer.TryGetUnresolvedRequest(has_request, request) ||
       !has_request)
    {
      Fail();
      return;
    }

    if(request.request_type != TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY ||
       request.config_epoch != config.config_epoch ||
       request.mode != ModeToken(config.mode))
    {
      Fail();
      return;
    }

    if(!request.has_execution_result ||
       request.order_ticket == "" ||
       request.order_ticket == "0")
      return;

    bool has_fill = false;
    STGKGridCompletedFillProjection fill;
    if(!m_reducer.TryGetCompletedFillProjection(has_fill, fill))
    {
      Fail();
      return;
    }

    if(!has_fill || !fill.finalized)
      return;

    // A finalized projection that belongs to an older Request is not evidence
    // for the current Request. Never map by "latest fill" alone.
    if(fill.request_id != request.request_id)
    {
      m_status = TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED;
      return;
    }

    // Exact current Request match: type, Order Ticket, target and epoch.
    if(fill.request_type != TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY ||
       fill.order_ticket != request.order_ticket ||
       fill.order_ticket == "0" ||
       fill.target_kind != request.target_kind ||
       fill.level_index != request.level_index)
    {
      Fail();
      return;
    }

    if(fill.no_fill)
    {
      // A NO_FILL resolution clears the Request durably, so it never reaches
      // this branch. A contradictory state fails closed.
      Fail();
      return;
    }

    if(fill.deal_count <= 0 ||
       !MathIsValidNumber(fill.aggregate_volume) ||
       fill.aggregate_volume <= 0.0 ||
       !MathIsValidNumber(fill.fill_price) ||
       fill.fill_price <= 0.0 ||
       !TGKGridIsDecimalPositionIdentifier(fill.position_identifier))
    {
      Fail();
      return;
    }

    MapExactFill(request, fill, config, bid, ask, outcome);
  }

  // §7: every normal Level that became READY in the Coordinator must be
  // durable in the Reducer before Candidate -> Resolver -> Policy -> Adapter.
  bool PersistLevelActivations(
    STGKGridPersistedConfigProjection &config,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    int normal_level_count = m_reducer.LevelCount();
    if(normal_level_count <= 0)
      return false;

    for(int level_index = 0; level_index < normal_level_count; level_index++)
    {
      ENUM_TGK_GRID_LEVEL_STATE runtime_state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
      if(!m_coordinator.GetLevelState(level_index, runtime_state))
        return false;

      if(TGKGridNormalizeLevelState(runtime_state) != TGK_GRID_LEVEL_READY)
        continue;

      int canonical_state = m_reducer.LevelStateAt(level_index);
      if(canonical_state == (int)TGK_GRID_LEVEL_READY)
        continue;

      if(canonical_state != (int)TGK_GRID_LEVEL_WAIT_ACTIVATION)
        return false;

      if(!m_adapter.RecordLevelActivation(
        m_instance_id,
        m_symbol,
        m_magic_number,
        config.mode,
        config.config_epoch,
        level_index,
        m_coordinator,
        m_reducer,
        m_port))
        return false;

      outcome.activated_level_count++;
      outcome.level_activation_committed = true;
    }

    return true;
  }

  // One existing-pipeline candidate, gated by canonical Bounds and volume.
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS ProcessCandidate(
    STGKGridLevelCandidate &candidate,
    STGKGridPersistedConfigProjection &config,
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    // Executable side: BUY uses Ask, SELL uses Bid.
    double executable_quote = config.mode == TGK_GRID_MODE_BUY ? ask : bid;
    if(!MathIsValidNumber(executable_quote) ||
       executable_quote < config.lower_bound ||
       executable_quote > config.upper_bound)
    {
      // Outside inclusive Bounds no Entry Adapter call is made. The offered
      // candidate is resolved through the existing failed-candidate rule so it
      // cannot stay offered.
      if(!m_coordinator.RecordEntryRequest(
        candidate,
        TGK_GRID_ENTRY_REQUEST_FAILED))
        return Fail();

      outcome.candidate_discarded_outside_bounds = true;
      m_status = TGK_GRID_NORMAL_ENTRY_CANDIDATE_DISCARDED;
      return m_status;
    }

    // Canonical Fixed Lot only. Changed chart Inputs never reach this point.
    bool has_fixed_lot = false;
    double fixed_lot = 0.0;
    string migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    if(!m_reducer.TryGetFixedLot(
      has_fixed_lot,
      fixed_lot,
      migration_key) ||
       !has_fixed_lot)
      return Fail();

    double requested_volume = 0.0;
    int volume_digits = 0;
    if(!TGKGridNormalizeFixedLot(
      m_symbol,
      fixed_lot,
      requested_volume,
      volume_digits) ||
       requested_volume <= 0.0)
      return Fail();

    STGKGridEntryExecutionCandidate execution_candidate;
    execution_candidate.instance_id = m_instance_id;
    execution_candidate.symbol = m_symbol;
    execution_candidate.magic_number = m_magic_number;
    execution_candidate.mode = config.mode;
    execution_candidate.config_epoch = config.config_epoch;
    execution_candidate.target_level.is_anchor = candidate.is_anchor;
    execution_candidate.target_level.level_index = candidate.level_index;
    execution_candidate.entry_price = candidate.level_price;

    STGKGridEntryPipelineOutcome pipeline_outcome;
    bool processed = m_pipeline.ProcessCandidate(
      candidate,
      execution_candidate,
      requested_volume,
      TGK_GRID_ENTRY_EXECUTION_NORMAL,
      m_coordinator,
      m_reducer,
      m_adapter,
      m_port,
      pipeline_outcome);

    outcome.adapter_called = pipeline_outcome.adapter_called;

    if(pipeline_outcome.recovery_required ||
       m_pipeline.IsRecoveryRequired() ||
       m_adapter.IsRecoveryRequired())
      return Fail();

    if(!processed)
    {
      m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
      return m_status;
    }

    if(pipeline_outcome.execution_outcome.status ==
         TGK_GRID_ENTRY_EXECUTION_STATUS_RECORDED)
    {
      m_active_request_id = pipeline_outcome.execution_outcome.request_id;
      outcome.request_id = m_active_request_id;
      m_status = TGK_GRID_NORMAL_ENTRY_CANDIDATE_RECORDED;
      return m_status;
    }

    m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
    return m_status;
  }

  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS Fail()
  {
    m_recovery_required = true;
    m_status = TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR;
    return m_status;
  }

public:
  CTGKGridNormalEntryRuntime()
  {
    m_storage = NULL;
    m_reducer = NULL;
    m_coordinator = NULL;
    m_port = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;
    m_initialized = false;
    m_recovery_required = false;
    m_status = TGK_GRID_NORMAL_ENTRY_BLOCKED;
    ResetQuoteIdentity();
    m_active_request_id = "";
    m_evaluation_count = 0;
    m_fail_mapping_append_for_test = false;
    m_fail_mapping_consume_for_test = false;
    m_fail_reconciliation_gate_for_test = false;
    m_fail_reconciliation_hydration_for_test = false;
    m_last_acquisition_status = TGK_GRID_OPEN_POSITION_INVALID;
  }

  void SetMappingAppendFailureForTest(bool enabled)
  {
    m_fail_mapping_append_for_test = enabled;
  }

  // Injects a rejected single-use Snapshot token, i.e. the same fail-closed
  // branch a stale generation/Base Sequence or an already consumed Snapshot
  // takes in production.
  void SetMappingConsumeFailureForTest(bool enabled)
  {
    m_fail_mapping_consume_for_test = enabled;
  }

  void SetLevelActivationAppendFailureForTest(bool enabled)
  {
    m_adapter.SetLevelActivationAppendFailureForTest(enabled);
  }

  // Test entry point for the WP-05C failure injection used by the production
  // Reconciliation instance this runtime owns. The flag survives the
  // Initialize() that precedes every Run, so the failure is injected in the
  // same cycle that consumes it.
  bool SetReconciliationGateFailureForTest(bool enabled)
  {
    m_fail_reconciliation_gate_for_test = enabled;
    return true;
  }

  bool SetReconciliationHydrationFailureForTest(bool enabled)
  {
    m_fail_reconciliation_hydration_for_test = enabled;
    return true;
  }

  bool Initialize(
    CTGKGridEntryMappingSnapshotStorage &storage,
    CTGKGridEntryMappingReducer &reducer,
    CTGKGridLevelRuntimeCoordinator &coordinator,
    CTGKGridOpenPositionSource &position_source,
    ITGKGridEntryExecutionPort &port,
    string instance_id,
    string symbol,
    long magic_number)
  {
    m_initialized = false;
    m_recovery_required = false;
    m_status = TGK_GRID_NORMAL_ENTRY_BLOCKED;
    m_storage = NULL;
    m_reducer = NULL;
    m_coordinator = NULL;
    m_port = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;
    ResetQuoteIdentity();
    m_active_request_id = "";

    if(!IsToken(instance_id) ||
       symbol == "" ||
       magic_number <= 0)
      return false;

    if(!m_mapping_acquirer.Initialize(
      position_source,
      symbol,
      magic_number) ||
       !m_reconciliation_acquirer.Initialize(
         position_source,
         symbol,
         magic_number))
      return false;

    if(!m_journal_port.Bind(storage))
      return false;

    if(!m_adapter.Initialize() || !m_pipeline.Initialize())
      return false;

    m_storage = GetPointer(storage);
    m_reducer = GetPointer(reducer);
    m_coordinator = GetPointer(coordinator);
    m_port = GetPointer(port);
    if(CheckPointer(m_storage) == POINTER_INVALID ||
       CheckPointer(m_reducer) == POINTER_INVALID ||
       CheckPointer(m_coordinator) == POINTER_INVALID ||
       CheckPointer(m_port) == POINTER_INVALID)
      return false;

    m_instance_id = instance_id;
    m_symbol = symbol;
    m_magic_number = magic_number;
    m_initialized = true;
    m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
    return true;
  }

  // One serialized runtime cycle. The Production EA calls it from the shared
  // OnTick/OnTimer worker only, after the WP-06B bounded worker ran.
  //
  // "deal_backlog" is the WP-06B verdict: INCOMPLETE/PAGINATE, pending work,
  // queue/overflow or Recovery Error. While true no Mapping and no candidate
  // may occur.
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS RunCycle(
    double bid,
    double ask,
    long time_msc,
    bool deal_backlog,
    STGKGridNormalEntryCycleOutcome &outcome,
    bool block_new_entries = false)
  {
    ResetOutcome(outcome);

    if(!m_initialized)
      return Fail();

    if(m_recovery_required ||
       m_status == TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR)
      return Fail();

    if(!IsValidQuote(bid, ask) || time_msc <= 0)
      return m_status;

    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config) ||
       config.config_epoch <= 0 ||
       config.persisted_level_count <= 1)
      return Fail();

    bool new_tick = IsNewQuote(time_msc, bid, ask);
    outcome.new_tick = new_tick;

    // A fresh process, a failed hydration or the post-Initial-Bootstrap handoff
    // always reconciles from canonical state before any candidate. The quote
    // that completed Bootstrap/reconciliation never authorizes a candidate.
    if(!m_coordinator.MatchesGridContext(
      m_symbol,
      m_magic_number,
      config.mode,
      config.config_epoch) ||
       m_coordinator.IsReconciliationPending())
    {
      MarkQuoteObserved(time_msc, bid, ask);
      m_status = TGK_GRID_NORMAL_ENTRY_RECONCILIATION_PENDING;
      return HydrateAndReconcile(config, bid, ask, outcome);
    }

    // §4 step 3: no Mapping and no candidate while Deal evidence is pending.
    if(deal_backlog)
    {
      m_status = (m_reducer.HasUnresolvedRequest() ||
                  m_coordinator.IsRequestUnresolved())
                 ? TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED
                 : TGK_GRID_NORMAL_ENTRY_IDLE;
      return m_status;
    }

    // §4 step 4-5: an in-process Request must be resolved from exact evidence
    // before any new candidate.
    if(m_reducer.HasUnresolvedRequest() ||
       m_coordinator.IsRequestUnresolved())
    {
      m_status = TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED;

      if(m_reducer.HasUnresolvedRequest())
      {
        if(!m_coordinator.IsRequestUnresolved())
          return Fail();

        MarkQuoteObserved(time_msc, bid, ask);
        ResolveCurrentRequest(config, bid, ask, outcome);
      }
      else
      {
        MarkQuoteObserved(time_msc, bid, ask);
        ResolveNoFill(config, bid, ask, outcome);
      }

      if(m_recovery_required)
        return m_status;

      // The Request is still unresolved: keep the Coordinator price baseline
      // and its one deferred candidate current, but never offer or send a
      // candidate. Any crossing is retained inside the Coordinator only.
      if((m_reducer.HasUnresolvedRequest() ||
          m_coordinator.IsRequestUnresolved()) &&
         new_tick)
      {
        MarkQuoteObserved(time_msc, bid, ask);

        ENUM_TGK_GRID_COORDINATOR_RESULT deferred_result =
          TGK_GRID_COORDINATOR_ERROR;
        STGKGridLevelCandidate deferred_candidate;
        m_coordinator.UpdatePrice(
          bid,
          ask,
          deferred_result,
          deferred_candidate);
        m_evaluation_count++;

        if(m_coordinator.HasPendingAnchorActivation())
        {
          if(!m_adapter.RecordAnchorActivation(
            m_instance_id,
            m_symbol,
            m_magic_number,
            config.mode,
            config.config_epoch,
            m_coordinator,
            m_reducer,
            m_port))
            return Fail();

          outcome.level_activation_committed = true;
        }

        if(!PersistLevelActivations(config, outcome))
          return Fail();
      }

      return m_status;
    }

    // §4 step 8: one candidate evaluation per new quote identity.
    if(!new_tick)
    {
      m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
      return m_status;
    }

    MarkQuoteObserved(time_msc, bid, ask);

    ENUM_TGK_GRID_COORDINATOR_RESULT result = TGK_GRID_COORDINATOR_ERROR;
    STGKGridLevelCandidate candidate;
    m_coordinator.UpdatePrice(bid, ask, result, candidate);
    m_evaluation_count++;

    // §7: an observed Anchor activation keeps its existing record path.
    if(m_coordinator.HasPendingAnchorActivation())
    {
      if(!m_adapter.RecordAnchorActivation(
        m_instance_id,
        m_symbol,
        m_magic_number,
        config.mode,
        config.config_epoch,
        m_coordinator,
        m_reducer,
        m_port))
        return Fail();

      outcome.level_activation_committed = true;
    }

    if(!PersistLevelActivations(config, outcome))
      return Fail();

    if(result != TGK_GRID_COORDINATOR_CANDIDATE_READY)
    {
      m_status = result == TGK_GRID_COORDINATOR_REQUEST_UNRESOLVED
                 ? TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED
                 : TGK_GRID_NORMAL_ENTRY_IDLE;
      return m_status;
    }

    // WP-06D: Position protection or a pending reset keeps the new-entry gate
    // closed. The observation still advanced the price baseline and persisted
    // the Level activations, but no Request may be offered or sent.
    if(block_new_entries)
    {
      m_status = TGK_GRID_NORMAL_ENTRY_IDLE;
      return m_status;
    }

    return ProcessCandidate(candidate, config, bid, ask, outcome);
  }

  // Rebuild the Runtime from the canonical Reducer and run WP-05C, exactly as
  // a new EA process does on startup. It never fabricates a deferred candidate
  // or resumes one from durable state: a true restart may discard a
  // process-local candidate and must wait for a fresh observed crossing.
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS RehydrateFromCanonicalState(
    double bid,
    double ask,
    STGKGridNormalEntryCycleOutcome &outcome)
  {
    ResetOutcome(outcome);

    if(!m_initialized || m_recovery_required)
      return Fail();

    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config) ||
       config.config_epoch <= 0)
      return Fail();

    m_active_request_id = "";
    ResetQuoteIdentity();
    m_status = TGK_GRID_NORMAL_ENTRY_RECONCILIATION_PENDING;
    return HydrateAndReconcile(config, bid, ask, outcome);
  }

  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS Status()
  {
    return m_status;
  }

  bool IsRecoveryRequired()
  {
    return m_recovery_required;
  }

  // Diagnostics for the last Mapping Position acquisition: INVALID and
  // UNSTABLE are distinct reasons, both of which fail closed.
  ENUM_TGK_GRID_OPEN_POSITION_STATUS LastAcquisitionStatus()
  {
    return m_last_acquisition_status;
  }

  bool IsInitialized()
  {
    return m_initialized;
  }

  string ActiveRequestId()
  {
    return m_active_request_id;
  }

  // Number of Coordinator price evaluations this process performed. A new
  // quote identity may produce at most one; a repeated tuple (OnTimer and
  // OnTick of the same observation) produces none. Exposed for the C-73/C-74
  // runtime ordering tests.
  int EvaluationCount()
  {
    return m_evaluation_count;
  }

  // Fail Closed for a runtime cycle failure detected outside this adapter (the
  // WP-06B Deal worker reported an unrecoverable backlog). Nothing is resent or
  // cleared; recovery requires canonical replay.
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS EnterRecoveryError()
  {
    return Fail();
  }

  string StatusText()
  {
    switch(m_status)
    {
      case TGK_GRID_NORMAL_ENTRY_IDLE:
        return "IDLE";
      case TGK_GRID_NORMAL_ENTRY_REQUEST_UNRESOLVED:
        return "REQUEST_UNRESOLVED";
      case TGK_GRID_NORMAL_ENTRY_RECONCILIATION_PENDING:
        return "RECONCILIATION_PENDING";
      case TGK_GRID_NORMAL_ENTRY_CANDIDATE_DISCARDED:
        return "CANDIDATE_DISCARDED";
      case TGK_GRID_NORMAL_ENTRY_CANDIDATE_RECORDED:
        return "CANDIDATE_RECORDED";
      case TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR:
        return "RECOVERY_ERROR";
      default:
        return "BLOCKED";
    }
  }
};

#endif
