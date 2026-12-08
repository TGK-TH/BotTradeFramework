#ifndef BOTTRADE_GRID_MODE_RESET_ORCHESTRATOR_MQH
#define BOTTRADE_GRID_MODE_RESET_ORCHESTRATOR_MQH

#include <BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh>
#include <BotTrade/Grid/GridOpenPositionReconciliation.mqh>
#include <BotTrade/Grid/GridOpenPositionSnapshot.mqh>
#include <BotTrade/Grid/GridPositionProtection.mqh>

// WP-06D Mode Reset Orchestrator.
//
// It owns the close/commit half of a Mode Reset, never the configuration
// authority: the canonical Journal + Reducer remain the only source of truth,
// and the Mirror is refreshed by the Bootstrap after a successful commit.
//
// Rules implemented here:
// - only exact owned Positions of this Instance are closed;
// - every attempt is preceded by a fresh complete/stable snapshot and an exact
//   Position reselection/revalidation;
// - at most one attempt per Position Identifier per serialized cycle and at
//   most 3 attempts including the first (D-06-12);
// - the attempt reservation is persisted before the close request is sent;
// - a restored IN_FLIGHT reservation is never resent automatically;
// - MODE_RESET_COMMITTED is appended only after the canonical Mapping count is
//   zero and a complete/stable snapshot proves this Instance is flat.

enum ENUM_TGK_GRID_RESET_CYCLE_RESULT
{
  TGK_GRID_RESET_CYCLE_IDLE = 0,
  TGK_GRID_RESET_CYCLE_CLOSE_SENT,
  TGK_GRID_RESET_CYCLE_COMMITTED,
  TGK_GRID_RESET_CYCLE_INVALID,
  TGK_GRID_RESET_CYCLE_UNRESOLVED,
  TGK_GRID_RESET_CYCLE_ERROR
};

struct STGKGridResetCycleOutcome
{
  string reset_key;
  string position_identifier;
  string error_stage;
  int close_attempts;
  int owned_positions;
  int mapped_positions;
  bool close_sent;
  bool committed;
};

#define TGK_GRID_RESET_MAX_ATTEMPTS 3
#define TGK_GRID_RESET_KEY_PREFIX "MR"

class CTGKGridModeResetOrchestrator
{
private:
  CTGKGridEntryMappingReducer *m_reducer;
  ITGKGridPositionOperationsPort *m_port;
  CTGKGridPositionOrchestrationMetadata *m_metadata;
  CTGKGridOpenPositionAcquirer m_acquirer;
  CTGKGridSnapshotStorageJournalPort m_journal;

  string m_instance_id;
  string m_symbol;
  long m_magic_number;
  bool m_initialized;
  bool m_restored_in_flight;

  ENUM_TGK_GRID_RESET_CYCLE_RESULT m_status;

  void ResetOutcome(STGKGridResetCycleOutcome &outcome)
  {
    outcome.reset_key = "";
    outcome.position_identifier = "";
    outcome.error_stage = "";
    outcome.close_attempts = 0;
    outcome.owned_positions = 0;
    outcome.mapped_positions = 0;
    outcome.close_sent = false;
    outcome.committed = false;
  }

  bool IsValidMode(ENUM_TGK_GRID_MODE mode)
  {
    return mode == TGK_GRID_MODE_BUY || mode == TGK_GRID_MODE_SELL;
  }

  string ModeToken(ENUM_TGK_GRID_MODE mode)
  {
    return mode == TGK_GRID_MODE_BUY ? "BUY" : "SELL";
  }

  bool IsVolumeEqual(double left, double right)
  {
    return MathAbs(left - right) <= 0.00000001;
  }

  // A transient broker/transport answer may be retried in a later cycle. Every
  // other non-zero retcode is a documented rejection: retrying it would only
  // repeat the same refusal, so it goes straight to RESET_CLOSE_ERROR.
  bool IsRetryableCloseRetcode(uint retcode)
  {
    if(retcode == 0)
      return true;

    return retcode == TRADE_RETCODE_REQUOTE ||
           retcode == TRADE_RETCODE_TIMEOUT ||
           retcode == TRADE_RETCODE_PRICE_CHANGED ||
           retcode == TRADE_RETCODE_PRICE_OFF ||
           retcode == TRADE_RETCODE_TOO_MANY_REQUESTS ||
           retcode == TRADE_RETCODE_CONNECTION ||
           retcode == TRADE_RETCODE_POSITION_CLOSED ||
           retcode == TRADE_RETCODE_CLOSE_ORDER_EXIST ||
           retcode == TRADE_RETCODE_DONE ||
           retcode == TRADE_RETCODE_DONE_PARTIAL ||
           retcode == TRADE_RETCODE_PLACED;
  }

  bool IsStaleResetReservation(
    STGKGridPositionOrchestrationRecord &record,
    string reset_key)
  {
    if(record.close_reset_key == reset_key)
      return false;

    return record.close_status == TGK_GRID_RESET_CLOSE_PENDING ||
           record.close_status == TGK_GRID_RESET_CLOSE_ERROR ||
           record.close_attempts > 0;
  }

  int FindLiveIndex(
    STGKGridOpenPositionRecord &live[],
    string position_identifier,
    ulong ticket)
  {
    for(int index = 0; index < ArraySize(live); index++)
    {
      if(live[index].position_identifier == position_identifier &&
         (ticket == 0 || live[index].ticket == ticket))
        return index;
    }

    return -1;
  }

  // A fresh complete/stable snapshot is the only accepted flatness evidence.
  bool AcquireSnapshot(
    STGKGridOpenPositionRecord &live[],
    int &owned_count)
  {
    ArrayResize(live, 0);
    owned_count = 0;

    STGKGridOpenPositionSnapshot snapshot;
    if(!m_acquirer.Acquire(m_reducer.LastSequence(), snapshot))
      return false;

    if(!m_acquirer.CopyOwnedPositions(live))
      return false;

    owned_count = m_acquirer.OwnedCount();
    return true;
  }

  // A Mapping whose Identifier is absent from the complete/stable snapshot is
  // a reason-free Full Close. The durable batch is appended and flushed before
  // the in-memory Reducer observes it.
  bool ReconcileClosedMappings(
    STGKGridOpenPositionRecord &live[],
    string &error_stage)
  {
    error_stage = "";

    string events[];
    ArrayResize(events, 0);

    int mapping_count = m_reducer.PositionCount();
    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping))
      {
        error_stage = "MAPPING_PROJECTION";
        return false;
      }

      if(FindLiveIndex(live, mapping.position_identifier, 0) >= 0)
        continue;

      int event_index = ArraySize(events);
      if(ArrayResize(events, event_index + 1) != event_index + 1)
      {
        error_stage = "MAPPING_PROJECTION";
        return false;
      }

      events[event_index] = StringFormat(
        "POSITION_CLOSED|%s|READY",
        mapping.position_identifier);
    }

    if(ArraySize(events) == 0)
      return true;

    string payload = StringFormat(
      "%s|RECONCILIATION_BATCH|%d",
      TGK_GRID_MAPPING_PAYLOAD_VERSION,
      ArraySize(events));
    for(int index = 0; index < ArraySize(events); index++)
      payload += "|" + events[index];

    if(!m_journal.AppendOne(
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      payload))
    {
      error_stage = "RECONCILIATION_APPEND";
      return false;
    }

    if(!m_reducer.ApplyCommittedRecord(
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      payload))
    {
      error_stage = "RECONCILIATION_APPLY";
      return false;
    }

    return true;
  }

  bool AppendAndApply(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    string payload,
    string &error_stage)
  {
    if(!m_journal.AppendOne(record_type, payload))
    {
      error_stage = "APPEND";
      return false;
    }

    if(!m_reducer.ApplyCommittedRecord(record_type, payload))
    {
      error_stage = "APPLY";
      return false;
    }

    return true;
  }

  bool CommitPending(
    STGKGridPendingModeResetProjection &pending,
    STGKGridResetCycleOutcome &outcome)
  {
    long from_epoch = pending.source_epoch;
    string payload = StringFormat(
      "%s|%s|%I64d|%I64d|%s|%s|%s|%s|%s|%s",
      TGK_GRID_MAPPING_MODE_RESET_PAYLOAD_VERSION,
      TGK_GRID_MAPPING_MODE_RESET_COMMITTED_TOKEN,
      from_epoch,
      from_epoch + 1,
      pending.reset_key,
      ModeToken(pending.target_mode),
      DoubleToString(pending.target_grid_step, 8),
      DoubleToString(pending.target_lower_bound, 8),
      DoubleToString(pending.target_upper_bound, 8),
      m_instance_id);

    string error_stage = "";
    if(!AppendAndApply(
      TGK_GRID_MAPPING_RECORD_MODE_RESET_COMMITTED,
      payload,
      error_stage))
    {
      outcome.error_stage = "COMMIT_" + error_stage;
      m_status = TGK_GRID_RESET_CYCLE_ERROR;
      return false;
    }

    outcome.committed = true;
    m_status = TGK_GRID_RESET_CYCLE_COMMITTED;
    return true;
  }

  // At most one attempt for one Identifier in this serialized cycle. The
  // reservation is durable before the request is sent.
  ENUM_TGK_GRID_RESET_CYCLE_RESULT AttemptOneClose(
    STGKGridOpenPositionRecord &live[],
    string reset_key,
    STGKGridResetCycleOutcome &outcome)
  {
    int mapping_count = m_reducer.PositionCount();
    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping))
      {
        outcome.error_stage = "MAPPING_PROJECTION";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      int live_index = FindLiveIndex(
        live,
        mapping.position_identifier,
        0);
      if(live_index < 0)
        continue;

      ulong ticket = (ulong)StringToInteger(mapping.position_ticket);
      if(ticket == 0 || live[live_index].volume <= 0.0)
        continue;
      if(ticket != live[live_index].ticket)
      {
        outcome.error_stage = "TICKET_MISMATCH";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      STGKGridPositionOrchestrationRecord record;
      if(!m_metadata.GetRecord(
        mapping.position_identifier,
        mapping.position_ticket,
        record))
      {
        outcome.error_stage = "METADATA";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      // §7.1: a reservation belongs to exactly one reset key. A record left
      // behind by an earlier reset is never reinterpreted as this reset's
      // attempt, and it is never silently cleared either.
      if(IsStaleResetReservation(record, reset_key))
      {
        outcome.position_identifier = mapping.position_identifier;
        outcome.close_attempts = record.close_attempts;
        outcome.error_stage = "STALE_RESET_METADATA";
        m_status = TGK_GRID_RESET_CYCLE_UNRESOLVED;
        return m_status;
      }

      // ERROR is terminal for this Position Identifier and reset key. In
      // particular, a non-retryable broker rejection must not be sent again
      // on a later cycle or after the orchestrator is reconstructed.
      if(record.close_reset_key == reset_key &&
         record.close_status == TGK_GRID_RESET_CLOSE_ERROR)
      {
        outcome.position_identifier = mapping.position_identifier;
        outcome.close_attempts = record.close_attempts;
        outcome.error_stage = "CLOSE_ALREADY_IN_ERROR";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      if(record.close_attempts >= TGK_GRID_RESET_MAX_ATTEMPTS)
      {
        record.close_status = TGK_GRID_RESET_CLOSE_ERROR;
        if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
        {
          outcome.error_stage = "METADATA";
          m_status = TGK_GRID_RESET_CYCLE_ERROR;
          return m_status;
        }

        outcome.position_identifier = mapping.position_identifier;
        outcome.close_attempts = record.close_attempts;
        outcome.error_stage = "ATTEMPTS_EXHAUSTED";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      record.close_attempts++;
      record.close_status = TGK_GRID_RESET_CLOSE_PENDING;
      record.close_reset_key = reset_key;
      if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
      {
        outcome.error_stage = "METADATA";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      // Exact reselection and revalidation immediately before the request.
      STGKGridOpenPositionRecord selected;
      if(!m_port.SelectPosition(ticket) ||
         !m_port.ReadSelectedPosition(selected) ||
         selected.ticket != ticket ||
         selected.position_identifier != mapping.position_identifier ||
         selected.symbol != m_symbol ||
         selected.magic_number != m_magic_number ||
         selected.volume <= 0.0)
      {
        outcome.position_identifier = mapping.position_identifier;
        outcome.close_attempts = record.close_attempts;
        outcome.error_stage = "RESELECT";
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      uint retcode = 0;
      m_port.ClosePosition(ticket, retcode);

      outcome.position_identifier = mapping.position_identifier;
      outcome.close_attempts = record.close_attempts;

      // §7.2: a documented non-retryable rejection is terminal for this reset.
      // The Mapping and the pending target are retained and the retry counter
      // is not advanced by another attempt.
      if(!IsRetryableCloseRetcode(retcode))
      {
        record.close_status = TGK_GRID_RESET_CLOSE_ERROR;
        if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
        {
          outcome.error_stage = "METADATA";
          m_status = TGK_GRID_RESET_CYCLE_ERROR;
          return m_status;
        }

        outcome.error_stage = StringFormat("CLOSE_REJECTED_%u", retcode);
        outcome.close_sent = true;
        m_status = TGK_GRID_RESET_CYCLE_ERROR;
        return m_status;
      }

      // The request result is never closure evidence; the reservation stays
      // PENDING until a later complete/stable snapshot resolves it.
      outcome.close_sent = true;
      m_status = TGK_GRID_RESET_CYCLE_CLOSE_SENT;
      return m_status;
    }

    m_status = TGK_GRID_RESET_CYCLE_IDLE;
    return m_status;
  }

public:
  CTGKGridModeResetOrchestrator()
  {
    m_reducer = NULL;
    m_port = NULL;
    m_metadata = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;
    m_initialized = false;
    m_restored_in_flight = false;
    m_status = TGK_GRID_RESET_CYCLE_IDLE;
  }

  // "owner" must be the same Position Metadata Owner instance the TP Manager
  // uses. Initialize() only binds; it never reloads, so no counter is reset.
  bool Initialize(
    CTGKGridEntryMappingReducer &reducer,
    ITGKGridPositionOperationsPort &port,
    CTGKGridPositionOrchestrationMetadata *owner,
    CTGKGridEntryMappingSnapshotStorage &storage,
    CTGKGridOpenPositionSource &position_source,
    string instance_id,
    string symbol,
    long magic_number)
  {
    m_initialized = false;
    m_reducer = NULL;
    m_port = NULL;
    m_metadata = NULL;
    m_restored_in_flight = false;
    m_status = TGK_GRID_RESET_CYCLE_IDLE;

    if(instance_id == "" || symbol == "" || magic_number <= 0)
      return false;

    m_reducer = GetPointer(reducer);
    m_port = GetPointer(port);
    m_metadata = owner;
    if(CheckPointer(m_reducer) == POINTER_INVALID ||
       CheckPointer(m_port) == POINTER_INVALID ||
       CheckPointer(m_metadata) == POINTER_INVALID)
      return false;

    if(!m_metadata.IsHealthy())
      return false;

    if(!m_acquirer.Initialize(position_source, symbol, magic_number))
      return false;

    if(!m_journal.Bind(storage))
      return false;

    m_instance_id = instance_id;
    m_symbol = symbol;
    m_magic_number = magic_number;

    // A durable PENDING reservation restored from disk is an unresolved
    // attempt. Its outcome is never assumed and it is never resent.
    for(int index = 0; index < m_metadata.Count(); index++)
    {
      STGKGridPositionOrchestrationRecord record;
      if(!m_metadata.GetRecordAt(index, record))
        return false;

      if(record.close_status == TGK_GRID_RESET_CLOSE_PENDING &&
         record.close_attempts > 0)
        m_restored_in_flight = true;
    }

    m_initialized = true;
    return true;
  }

  bool IsInitialized()
  {
    return m_initialized;
  }

  bool HasRestoredInFlight()
  {
    return m_restored_in_flight;
  }

  ENUM_TGK_GRID_RESET_CYCLE_RESULT Status()
  {
    return m_status;
  }

  string StatusText()
  {
    if(m_status == TGK_GRID_RESET_CYCLE_CLOSE_SENT)
      return "RESET_CLOSE_SENT";
    if(m_status == TGK_GRID_RESET_CYCLE_COMMITTED)
      return "RESET_COMMITTED";
    if(m_status == TGK_GRID_RESET_CYCLE_UNRESOLVED)
      return "RESET_CLOSE_UNRESOLVED";
    if(m_status == TGK_GRID_RESET_CYCLE_ERROR)
      return "RESET_CLOSE_ERROR";
    if(m_status == TGK_GRID_RESET_CYCLE_INVALID)
      return "RESET_INVALID";
    return "RESET_IDLE";
  }

  // Creates the durable intent exactly once. The caller must have already
  // replayed Canonical and compared Inputs; FixedLot is never part of a reset.
  bool RequestReset(
    ENUM_TGK_GRID_MODE target_mode,
    double target_step,
    double target_lower,
    double target_upper,
    double input_fixed_lot,
    string &reset_key,
    string &error_stage)
  {
    reset_key = "";
    error_stage = "";

    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config))
    {
      error_stage = "CANONICAL_CONFIG";
      return false;
    }

    if(!m_initialized ||
       !IsValidMode(target_mode) ||
       target_mode == config.mode ||
       !MathIsValidNumber(target_step) ||
       !MathIsValidNumber(target_lower) ||
       !MathIsValidNumber(target_upper) ||
       target_step <= 0.0 ||
       target_lower <= 0.0 ||
       target_upper <= target_lower ||
       target_upper - target_lower < target_step)
    {
      error_stage = "TARGET_INVALID";
      return false;
    }

    // D-06-04: FixedLot is not part of the reset. A changed FixedLot is a
    // separate, unsupported contract.
    if(!config.has_fixed_lot ||
       !MathIsValidNumber(input_fixed_lot) ||
       MathAbs(input_fixed_lot - config.fixed_lot) > 0.00000001)
    {
      error_stage = "FIXED_LOT_CHANGE_UNSUPPORTED";
      return false;
    }

    bool has_pending = false;
    STGKGridPendingModeResetProjection pending;
    if(!m_reducer.TryGetPendingModeReset(has_pending, pending))
    {
      error_stage = "PENDING_PROJECTION";
      return false;
    }

    if(has_pending || m_reducer.HasUnresolvedRequest())
    {
      error_stage = "RESET_ALREADY_PENDING";
      return false;
    }

    reset_key = StringFormat(
      "%s_%I64d_%s_%I64d",
      TGK_GRID_RESET_KEY_PREFIX,
      config.config_epoch,
      m_instance_id,
      (long)TimeLocal());

    string payload = StringFormat(
      "%s|%s|%I64d|%s|%s|%s|%s|%s|%s",
      TGK_GRID_MAPPING_MODE_RESET_PAYLOAD_VERSION,
      TGK_GRID_MAPPING_MODE_RESET_REQUESTED_TOKEN,
      config.config_epoch,
      reset_key,
      ModeToken(target_mode),
      DoubleToString(target_step, 8),
      DoubleToString(target_lower, 8),
      DoubleToString(target_upper, 8),
      m_instance_id);

    if(!AppendAndApply(
      TGK_GRID_MAPPING_RECORD_MODE_RESET_REQUESTED,
      payload,
      error_stage))
    {
      reset_key = "";
      return false;
    }

    return true;
  }

  // Serialized reset cycle. It performs no work unless a durable pending intent
  // exists, so calling it outside a reset is a cheap no-op.
  ENUM_TGK_GRID_RESET_CYCLE_RESULT RunCycle(
    STGKGridResetCycleOutcome &outcome)
  {
    ResetOutcome(outcome);

    if(!m_initialized)
    {
      outcome.error_stage = "UNINITIALIZED";
      m_status = TGK_GRID_RESET_CYCLE_INVALID;
      return m_status;
    }

    bool has_pending = false;
    STGKGridPendingModeResetProjection pending;
    if(!m_reducer.TryGetPendingModeReset(has_pending, pending))
    {
      outcome.error_stage = "PENDING_PROJECTION";
      m_status = TGK_GRID_RESET_CYCLE_ERROR;
      return m_status;
    }

    if(!has_pending)
    {
      m_status = TGK_GRID_RESET_CYCLE_IDLE;
      return m_status;
    }

    outcome.reset_key = pending.reset_key;

    STGKGridOpenPositionRecord live[];
    int owned_count = 0;
    if(!AcquireSnapshot(live, owned_count))
    {
      outcome.error_stage = "SNAPSHOT";
      m_status = TGK_GRID_RESET_CYCLE_INVALID;
      return m_status;
    }

    outcome.owned_positions = owned_count;

    string error_stage = "";
    if(!ReconcileClosedMappings(live, error_stage))
    {
      outcome.error_stage = error_stage;
      m_status = TGK_GRID_RESET_CYCLE_ERROR;
      return m_status;
    }

    outcome.mapped_positions = m_reducer.PositionCount();

    // §7.3: a restored unresolved attempt is never resent. Only a snapshot that
    // proves the previous request finished (no owned Position left) releases
    // the hold.
    if(m_restored_in_flight)
    {
      if(owned_count > 0)
      {
        outcome.error_stage = "IN_FLIGHT_UNRESOLVED";
        m_status = TGK_GRID_RESET_CYCLE_UNRESOLVED;
        return m_status;
      }

      m_restored_in_flight = false;
    }

    if(outcome.mapped_positions == 0 &&
       owned_count == 0 &&
       !m_reducer.HasUnresolvedRequest())
    {
      if(!CommitPending(pending, outcome))
        return m_status;

      return m_status;
    }

    return AttemptOneClose(live, pending.reset_key, outcome);
  }

  // Identifiers this reset currently owns, for the TP worker skip list.
  bool CopyMappedIdentifiers(string &identifiers[])
  {
    ArrayResize(identifiers, 0);
    if(!m_initialized)
      return false;

    int mapping_count = m_reducer.PositionCount();
    if(ArrayResize(identifiers, mapping_count) != mapping_count)
      return false;

    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping))
      {
        ArrayResize(identifiers, 0);
        return false;
      }

      identifiers[index] = mapping.position_identifier;
    }

    return true;
  }
};

#endif
