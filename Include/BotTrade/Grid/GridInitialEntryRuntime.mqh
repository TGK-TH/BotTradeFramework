#ifndef BOTTRADE_GRID_INITIAL_ENTRY_RUNTIME_MQH
#define BOTTRADE_GRID_INITIAL_ENTRY_RUNTIME_MQH

#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridEntryExecutionAdapter.mqh>
#include <BotTrade/Grid/GridOpenPositionSnapshot.mqh>

// WP-06C.1 Initial Entry & Atomic Bootstrap runtime.
//
// This adapter owns only the pre-configuration Initial Entry path:
//   EMPTY_PRECONFIG -> durable Initial Intent -> accepted request ->
//   finalized no-fill resolution (record 8) or atomic Initial Bootstrap
//   (record 9).
//
// Every durable write happens through the Entry Execution port, which is also
// the only component that sends a Trade Request. Durable append always
// precedes the in-memory publication, and an unresolved or ambiguous attempt
// never produces a second request. Normal Grid candidate evaluation belongs to
// WP-06C.2 and is not implemented here.

enum ENUM_TGK_GRID_INITIAL_ENTRY_STATUS
{
  // Initialization was refused before any durable or runtime action.
  TGK_GRID_INITIAL_ENTRY_BLOCKED = 0,
  // Valid pre-configuration instance with no Initial attempt in flight.
  TGK_GRID_INITIAL_ENTRY_IDLE,
  // An accepted Initial Request is waiting for WP-06B Order/Deal evidence.
  TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED,
  // WP-06B finalized an Initial NO_FILL; record 8 is not yet durable.
  TGK_GRID_INITIAL_ENTRY_RESOLUTION_PENDING,
  // WP-06B finalized a positive fill; record 9 is not yet durable.
  TGK_GRID_INITIAL_ENTRY_FILL_PENDING,
  // A finalized Initial NO_FILL was durably cleared by record 8.
  TGK_GRID_INITIAL_ENTRY_NO_FILL_RESOLVED,
  // The atomic Initial Bootstrap is durably committed.
  TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED,
  // Fail Closed: evidence is ambiguous, conflicting or unsafe.
  TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR
};

// Validated request-time configuration. It is captured once, persisted in the
// Initial Intent and never re-read from current Inputs while unresolved.
struct STGKGridInitialEntryRequest
{
  ENUM_TGK_GRID_MODE mode;
  double lower_bound;
  double upper_bound;
  double grid_step;
  double fixed_lot;

  void Reset()
  {
    mode = TGK_GRID_MODE_BUY;
    lower_bound = 0.0;
    upper_bound = 0.0;
    grid_step = 0.0;
    fixed_lot = 0.0;
  }
};

#define TGK_GRID_INITIAL_ENTRY_VOLUME_EPSILON 0.00000001

class CTGKGridInitialEntryRuntime
{
private:
  CTGKGridEntryMappingSnapshotStorage *m_storage;
  CTGKGridEntryMappingReducer *m_reducer;
  CTGKGridLevelRuntimeCoordinator *m_coordinator;
  ITGKGridEntryExecutionPort *m_port;
  CTGKGridOpenPositionAcquirer m_acquirer;

  string m_instance_id;
  string m_symbol;
  long m_magic_number;

  bool m_initialized;
  bool m_recovery_required;
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS m_status;
  // Failure-injection seams for the durable append branches. Production never
  // enables them; they let the Fail Closed guarantees be verified without an
  // unwritable Journal.
  bool m_fail_intent_append_for_test;
  bool m_fail_bootstrap_append_for_test;
  bool m_fail_no_fill_append_for_test;

  // Replay scratch space. Each Restore overwrites them completely.
  string m_snapshot_payload;
  long m_checkpoint_sequence;
  STGKGridMappingJournalRecord m_records[];
  int m_record_count;
  long m_next_sequence;

  void SetStatus(ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status)
  {
    m_status = status;
    if(status == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR ||
       status == TGK_GRID_INITIAL_ENTRY_BLOCKED)
      m_recovery_required = status == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR;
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

  bool IsVolumeEqual(double left, double right)
  {
    return MathAbs(left - right) <= TGK_GRID_INITIAL_ENTRY_VOLUME_EPSILON;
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

  // Price normalized to the Symbol tick grid. A zero result means the Symbol
  // tick information was invalid, never an accepted price.
  double NormalizeToTick(double price)
  {
    double tick_size = TickSize();
    int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
    if(tick_size <= 0.0 || digits < 0 || !MathIsValidNumber(price))
      return 0.0;

    return NormalizeDouble(MathRound(price / tick_size) * tick_size, digits);
  }

  // Mode, Bounds, Step and Fixed Lot. The Fixed Lot authority is WP-06A's
  // TGKGridNormalizeFixedLot; this adapter never creates a second Lot store.
  bool ValidateRequest(
    STGKGridInitialEntryRequest &request,
    double &normalized_lot,
    int &volume_digits)
  {
    normalized_lot = 0.0;
    volume_digits = 0;
    if((request.mode != TGK_GRID_MODE_BUY &&
        request.mode != TGK_GRID_MODE_SELL) ||
       TickSize() <= 0.0 ||
       VolumeStep() <= 0.0 ||
       !MathIsValidNumber(request.grid_step) ||
       request.grid_step <= 0.0 ||
       !MathIsValidNumber(request.lower_bound) ||
       !MathIsValidNumber(request.upper_bound) ||
       request.lower_bound <= 0.0 ||
       request.upper_bound <= 0.0 ||
       request.lower_bound >= request.upper_bound ||
       request.upper_bound - request.lower_bound < request.grid_step)
      return false;

    return TGKGridNormalizeFixedLot(
      m_symbol,
      request.fixed_lot,
      normalized_lot,
      volume_digits);
  }

  // Every durable write goes through the one Storage instance that also owns
  // the WP-06B Deal journal port, so the persisted sequence can never diverge
  // between two in-memory writers over the same files.
  bool NextDurableSequence(long &sequence)
  {
    sequence = m_reducer.LastSequence() + 1;
    long storage_sequence = 0;
    return sequence > 0 &&
           m_storage.NextSequence(storage_sequence) &&
           storage_sequence == sequence;
  }

  bool PublishRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    string payload,
    long sequence)
  {
    STGKGridMappingJournalRecord record;
    record.sequence = sequence;
    record.record_type = record_type;
    record.payload = payload;
    STGKGridMappingJournalRecord records[];
    if(ArrayResize(records, 1) != 1)
      return false;
    records[0] = record;
    return m_reducer.Replay(records, 1);
  }

  // Durably append one record, then publish it. The append always precedes the
  // in-memory publication so a failure can never leave memory ahead of disk.
  bool AppendAndApply(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    string payload)
  {
    long sequence = 0;
    if(!NextDurableSequence(sequence) ||
       !m_storage.Append(record_type, payload))
      return false;

    if(PublishRecord(record_type, payload, sequence))
      return true;

    // The durable append succeeded but the in-memory publication did not.
    // Rebuild from the one committed record instead of appending a second one.
    return ReplayDurableState();
  }

  // Replay the committed Snapshot + Journal into the Reducer. It never writes.
  bool ReplayDurableState()
  {
    if(!m_storage.HasCommittedState())
      return false;

    if(!m_storage.Replay(
         m_snapshot_payload,
         m_checkpoint_sequence,
         m_records,
         m_record_count,
         m_next_sequence))
      return false;

    if(!m_reducer.RestoreSnapshot(
         m_snapshot_payload,
         m_checkpoint_sequence))
      return false;

    return m_reducer.Replay(m_records, m_record_count);
  }

  // A durable record may exist without having been published in memory (an
  // interrupted cycle or a restart). Resynchronise before classifying so the
  // runtime always decides from the durable authority.
  bool SynchronizeDurableState()
  {
    if(!m_storage.HasCommittedState())
      return true;

    if(m_storage.LastSequence() == m_reducer.LastSequence())
      return true;

    return ReplayDurableState();
  }

  string ClassifyOutcome(bool trade_return, uint retcode)
  {
    if(!trade_return)
      return "FAILED";

    if(retcode == TRADE_RETCODE_DONE)
      return "DONE";
    if(retcode == TRADE_RETCODE_DONE_PARTIAL)
      return "DONE_PARTIAL";
    if(retcode == TRADE_RETCODE_PLACED)
      return "PLACED";
    if(retcode == TRADE_RETCODE_MARKET_CLOSED)
      return "MARKET_CLOSED";
    return "REJECTED";
  }

  bool BuildInitialIntentPayload(
    string request_id,
    ENUM_TGK_GRID_MODE mode,
    double normalized_lot,
    int volume_digits,
    STGKGridInitialEntryRequest &request,
    long request_time_ms,
    string &payload)
  {
    string lot_text = DoubleToString(normalized_lot, volume_digits);
    payload = StringFormat(
      "v4|ENTRY_INTENT|%s|%s|%I64d|%s|ANCHOR|-1|%s|0|%s|INITIAL_ENTRY|%I64d|%s|%s|%s|%s",
      request_id,
      m_symbol,
      m_magic_number,
      ModeToken(mode),
      lot_text,
      m_instance_id,
      request_time_ms,
      DoubleToString(request.upper_bound, 8),
      DoubleToString(request.lower_bound, 8),
      DoubleToString(request.grid_step, 8),
      lot_text);
    return true;
  }

  bool BuildBootstrapPayload(
    STGKGridCompletedFillProjection &fill,
    STGKGridOpenPositionRecord &position,
    STGKGridInitialEntryRequest &request,
    double normalized_lot,
    int volume_digits,
    double anchor,
    int level_count,
    string &payload)
  {
    payload = StringFormat(
      "v1|INITIAL_BOOTSTRAP|%s|%s|%I64d|%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%d|%s|%s|%I64d|%s",
      fill.request_id,
      m_symbol,
      m_magic_number,
      ModeToken(request.mode),
      DoubleToString(request.lower_bound, 8),
      DoubleToString(request.upper_bound, 8),
      DoubleToString(request.grid_step, 8),
      DoubleToString(normalized_lot, volume_digits),
      DoubleToString(anchor, 8),
      level_count,
      fill.order_ticket,
      position.position_identifier,
      StringFormat("%I64u", position.ticket),
      fill.deal_count,
      DoubleToString(fill.aggregate_volume, 8),
      DoubleToString(fill.fill_price, 8),
      (long)TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH,
      m_instance_id);
    return true;
  }

public:
  CTGKGridInitialEntryRuntime()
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
    m_status = TGK_GRID_INITIAL_ENTRY_BLOCKED;
    m_fail_intent_append_for_test = false;
    m_fail_bootstrap_append_for_test = false;
    m_fail_no_fill_append_for_test = false;
  }

  void SetIntentAppendFailureForTest(bool enabled)
  {
    m_fail_intent_append_for_test = enabled;
  }

  void SetBootstrapAppendFailureForTest(bool enabled)
  {
    m_fail_bootstrap_append_for_test = enabled;
  }

  void SetNoFillAppendFailureForTest(bool enabled)
  {
    m_fail_no_fill_append_for_test = enabled;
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
    m_status = TGK_GRID_INITIAL_ENTRY_BLOCKED;
    m_storage = NULL;
    m_reducer = NULL;
    m_coordinator = NULL;
    m_port = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;

    if(instance_id == "" ||
       symbol == "" ||
       magic_number <= 0)
      return false;

    if(!m_acquirer.Initialize(position_source, symbol, magic_number))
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
    m_status = TGK_GRID_INITIAL_ENTRY_IDLE;
    return true;
  }

  // D-06-03: a fresh instance must commit a valid empty pre-configuration STATE
  // Snapshot at checkpoint sequence 0 before any Initial Intent can be
  // appended, because the storage refuses writes without a committed manifest.
  // An append/flush failure never sends a Trade Request.
  bool EnsurePreConfiguration()
  {
    if(!m_initialized ||
       CheckPointer(m_storage) == POINTER_INVALID ||
       CheckPointer(m_reducer) == POINTER_INVALID)
      return false;

    if(m_storage.HasCommittedState())
      return true;

    if(m_storage.RecoveryStatus() != TGK_GRID_MAPPING_STATUS_NORMAL)
      return false;

    // Only a genuinely empty and untouched Reducer may bootstrap the store.
    if(m_reducer.LastSequence() != 0 ||
       m_reducer.ConfigEpoch() != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH ||
       m_reducer.HasCanonicalConfig() ||
       m_reducer.RequestCount() != 0 ||
       m_reducer.PositionCount() != 0 ||
       m_reducer.DealCount() != 0)
      return false;

    STGKGridOpenPositionSnapshot snapshot;
    if(!m_acquirer.Acquire(0, snapshot) || m_acquirer.OwnedCount() != 0)
      return false;

    string empty_payload = "";
    if(!m_reducer.ExportSnapshot(empty_payload) || empty_payload == "")
      return false;

    return m_storage.Bootstrap(
      empty_payload,
      m_reducer.LastSequence());
  }

  // Replay the durable store into the Reducer and classify the pre-configuration
  // state. Current Inputs never replace a restored unresolved Initial Request.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS Restore()
  {
    if(!m_initialized)
      return Fail();

    m_recovery_required = false;

    if(!m_storage.HasCommittedState())
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_IDLE);
      return m_status;
    }

    if(!ReplayDurableState())
      return Fail();

    return Classify();
  }

  // Lightweight classification of the already-hydrated Reducer.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS Classify()
  {
    if(!m_initialized)
      return Fail();

    if(m_reducer.HasCanonicalConfig())
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
      return m_status;
    }

    if(m_reducer.ConfigEpoch() != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH)
      return Fail();

    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    if(!m_reducer.TryGetInitialIntentProjection(has_request, projection))
      return Fail();

    if(!has_request)
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_IDLE);
      return m_status;
    }

    // A legacy Initial Intent carried no captured configuration, so no atomic
    // Bootstrap can ever be built from it.
    if(!projection.has_config)
      return Fail();

    // An Intent without a durable accepted Execution Result and positive exact
    // Order Ticket is an ambiguous dispatch: the process may have stopped
    // before or after the Adapter sent the request. Never resubmit.
    if(!projection.has_execution_result ||
       !projection.accepted_outcome ||
       !projection.has_positive_order_ticket)
      return Fail();

    if(projection.order_finalized)
    {
      SetStatus(projection.no_fill
                ? TGK_GRID_INITIAL_ENTRY_RESOLUTION_PENDING
                : TGK_GRID_INITIAL_ENTRY_FILL_PENDING);
      return m_status;
    }

    SetStatus(TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
    return m_status;
  }

  // One serialized Initial Entry cycle. It either sends the one Initial Request
  // or advances durable evidence; it never does both and never repeats a
  // request while an attempt is unresolved.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS ProcessCycle(
    STGKGridInitialEntryRequest &request,
    double current_bid,
    double current_ask)
  {
    if(!m_initialized)
      return Fail();

    // CR-01: Recovery Error is sticky. It is set by a runtime failure or by
    // the Production EA when the WP-06B Deal worker fails its serialized
    // recovery, so no Initial Request can be sent from untrustworthy evidence.
    if(m_recovery_required ||
       m_status == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR)
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
      return m_status;
    }

    if(m_status == TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED)
      return m_status;

    if(!SynchronizeDurableState())
      return Fail();

    ENUM_TGK_GRID_INITIAL_ENTRY_STATUS classified = Classify();
    if(classified == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR)
      return classified;

    if(classified == TGK_GRID_INITIAL_ENTRY_RESOLUTION_PENDING)
    {
      ResolveInitialNoFill();
      return m_status;
    }

    if(classified == TGK_GRID_INITIAL_ENTRY_FILL_PENDING)
    {
      BootstrapInitialFill(request, current_bid, current_ask);
      return m_status;
    }

    if(classified != TGK_GRID_INITIAL_ENTRY_IDLE)
      return m_status;

    SendInitialEntry(request, current_bid, current_ask);
    return m_status;
  }

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS Status()
  {
    return m_status;
  }

  bool IsRecoveryRequired()
  {
    return m_recovery_required;
  }

  // CR-01: the WP-06B Deal worker reported a Recovery Error. Its Deal evidence
  // can no longer be trusted, so the Initial Entry path must Fail Closed before
  // any further cycle. Recovery requires an explicit operator decision and a
  // restart; this method never resubmits or clears durable evidence.
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS EnterRecoveryError()
  {
    return Fail();
  }

  string StatusText()
  {
    switch(m_status)
    {
      case TGK_GRID_INITIAL_ENTRY_IDLE:
        return "IDLE";
      case TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED:
        return "REQUEST_UNRESOLVED";
      case TGK_GRID_INITIAL_ENTRY_RESOLUTION_PENDING:
        return "NO_FILL_PENDING";
      case TGK_GRID_INITIAL_ENTRY_FILL_PENDING:
        return "FILL_PENDING";
      case TGK_GRID_INITIAL_ENTRY_NO_FILL_RESOLVED:
        return "NO_FILL_RESOLVED";
      case TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED:
        return "BOOTSTRAPPED";
      case TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR:
        return "RECOVERY_ERROR";
      default:
        return "BLOCKED";
    }
  }

private:
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS Fail()
  {
    SetStatus(TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR);
    return m_status;
  }

  // One Initial market request. The executable-side quote must be inside the
  // inclusive Bounds; outside Bounds nothing is sent and the instance waits.
  void SendInitialEntry(
    STGKGridInitialEntryRequest &request,
    double current_bid,
    double current_ask)
  {
    if(!MathIsValidNumber(current_bid) ||
       !MathIsValidNumber(current_ask) ||
       current_bid <= 0.0 ||
       current_ask < current_bid)
      return;

    double normalized_lot = 0.0;
    int volume_digits = 0;
    if(!ValidateRequest(request, normalized_lot, volume_digits))
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_BLOCKED);
      return;
    }

    double executable_quote = request.mode == TGK_GRID_MODE_BUY
                              ? current_ask
                              : current_bid;
    if(!MathIsValidNumber(executable_quote) ||
       executable_quote < request.lower_bound ||
       executable_quote > request.upper_bound)
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_IDLE);
      return;
    }

    datetime request_time = m_port.ServerTime();
    if(request_time <= 0)
      return;

    long request_sequence = m_reducer.LastSequence() + 1;
    if(request_sequence <= 0)
    {
      Fail();
      return;
    }

    string request_id = StringFormat(
      "%s-INIT-%I64d",
      m_instance_id,
      request_sequence);

    string intent_payload = "";
    if(!BuildInitialIntentPayload(
      request_id,
      request.mode,
      normalized_lot,
      volume_digits,
      request,
      (long)request_time * 1000,
      intent_payload))
    {
      Fail();
      return;
    }

    // Persist the typed Intent BEFORE the request. A failed or uncertain
    // append must never send a Trade Request; an append that succeeded but
    // could not be published is an ambiguous intent and fails closed.
    long intent_sequence = 0;
    if(!NextDurableSequence(intent_sequence) ||
       intent_sequence != request_sequence)
    {
      Fail();
      return;
    }

    if(m_fail_intent_append_for_test ||
       !m_storage.Append(
         TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
         intent_payload))
    {
      SetStatus(TGK_GRID_INITIAL_ENTRY_BLOCKED);
      return;
    }

    if(!PublishRecord(
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      intent_payload,
      intent_sequence))
    {
      Fail();
      return;
    }

    string comment = StringFormat("TGK GRID %s INIT", ModeToken(request.mode));
    uint retcode = 0;
    string order_ticket = "0";
    string deal_ticket = "0";
    bool trade_return = m_port.SendMarketOrder(
      request.mode == TGK_GRID_MODE_BUY,
      m_symbol,
      normalized_lot,
      m_magic_number,
      comment,
      retcode,
      order_ticket,
      deal_ticket);
    if(!trade_return)
    {
      order_ticket = "0";
      deal_ticket = "0";
    }

    string execution_outcome = ClassifyOutcome(trade_return, retcode);
    string result_payload = StringFormat(
      "v1|%s|%s|%s|%s",
      request_id,
      execution_outcome,
      order_ticket,
      deal_ticket);

    if(!AppendAndApply(
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      result_payload))
    {
      Fail();
      return;
    }

    SetStatus(TGK_GRID_INITIAL_ENTRY_REQUEST_UNRESOLVED);
  }

  // D-06-03 / D-06-07: one durable record clears a finalized Initial no-fill.
  // Only after that durable commit may a later Initial Intent capture the
  // then-current Inputs.
  void ResolveInitialNoFill()
  {
    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    if(!m_reducer.TryGetInitialIntentProjection(has_request, projection) ||
       !has_request)
    {
      Fail();
      return;
    }

    string payload = StringFormat(
      "v1|INITIAL_ENTRY_RESOLVED|%s|%s",
      projection.request_id,
      projection.order_ticket);

    if(m_fail_no_fill_append_for_test ||
       !AppendAndApply(
         TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED,
         payload))
    {
      Fail();
      return;
    }

    SetStatus(TGK_GRID_INITIAL_ENTRY_NO_FILL_RESOLVED);
  }

  // Build and commit the one atomic Initial Bootstrap from the finalized
  // completed-fill evidence and a complete/stable Position snapshot.
  void BootstrapInitialFill(
    STGKGridInitialEntryRequest &current_request,
    double current_bid,
    double current_ask)
  {
    bool has_fill = false;
    STGKGridCompletedFillProjection fill;
    if(!m_reducer.TryGetCompletedFillProjection(has_fill, fill) ||
       !has_fill ||
       fill.request_type != TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY ||
       !fill.finalized ||
       fill.no_fill)
    {
      Fail();
      return;
    }

    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    if(!m_reducer.TryGetInitialIntentProjection(has_request, projection) ||
       !has_request ||
       !projection.has_config ||
       projection.request_id != fill.request_id)
    {
      Fail();
      return;
    }

    // The Bootstrap uses the captured configuration only. Current Inputs are
    // deliberately not consulted here.
    STGKGridInitialEntryRequest captured;
    captured.mode = projection.mode == "SELL"
                    ? TGK_GRID_MODE_SELL
                    : TGK_GRID_MODE_BUY;
    captured.lower_bound = projection.lower_bound;
    captured.upper_bound = projection.upper_bound;
    captured.grid_step = projection.grid_step;
    captured.fixed_lot = projection.fixed_lot;

    double normalized_lot = 0.0;
    int volume_digits = 0;
    if(!ValidateRequest(captured, normalized_lot, volume_digits))
    {
      Fail();
      return;
    }

    double tick_size = TickSize();
    if(tick_size <= 0.0)
    {
      Fail();
      return;
    }

    // D-06-09: a fill outside the captured Bounds is a Recovery Error. The
    // evidence is preserved, Bounds are never shifted and no Position is closed.
    if(fill.fill_price < captured.lower_bound ||
       fill.fill_price > captured.upper_bound)
    {
      Fail();
      return;
    }

    double anchor = NormalizeToTick(fill.fill_price);
    if(anchor <= 0.0 ||
       MathAbs(anchor - fill.fill_price) > tick_size * 0.5000001)
    {
      Fail();
      return;
    }

    int lower_level_count = 0;
    int upper_level_count = 0;
    int level_count = 0;
    if(!TGKGridComputeLevelCounts(
      captured.lower_bound,
      captured.upper_bound,
      anchor,
      captured.grid_step,
      lower_level_count,
      upper_level_count,
      level_count))
    {
      Fail();
      return;
    }

    // One complete/stable snapshot is the only Position evidence accepted, and
    // its average open price must agree with the Deal VWAP within one tick.
    STGKGridOpenPositionSnapshot snapshot;
    if(!m_acquirer.Acquire(m_reducer.LastSequence(), snapshot))
    {
      Fail();
      return;
    }

    STGKGridOpenPositionRecord position;
    if(m_acquirer.OwnedCount() != 1 ||
       !m_acquirer.TryGetOwnedAt(0, position))
    {
      Fail();
      return;
    }

    double volume_step = VolumeStep();
    if(volume_step <= 0.0 ||
       position.symbol != m_symbol ||
       position.magic_number != m_magic_number ||
       position.position_identifier != fill.position_identifier ||
       position.ticket == 0 ||
       !MathIsValidNumber(position.volume) ||
       position.volume <= 0.0 ||
       MathAbs(position.volume - fill.aggregate_volume) >
         volume_step * 0.5 + 0.0000000001)
    {
      Fail();
      return;
    }

    if(!MathIsValidNumber(position.price_open) ||
       position.price_open <= 0.0 ||
       MathAbs(position.price_open - fill.fill_price) >
         tick_size + 0.0000000001)
    {
      Fail();
      return;
    }

    string payload = "";
    if(!BuildBootstrapPayload(
      fill,
      position,
      captured,
      normalized_lot,
      volume_digits,
      anchor,
      level_count,
      payload))
    {
      Fail();
      return;
    }

    if(m_fail_bootstrap_append_for_test ||
       !AppendAndApply(
         TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP,
         payload))
    {
      Fail();
      return;
    }

    // Canonical publication succeeded. The Runtime Geometry is hydrated from
    // the committed projection only; current Inputs never leak into it.
    HydratePublishedState(anchor, current_bid, current_ask);
  }

  // Hydrate only after the durable record exists. A failed hydration keeps
  // every gate closed and requires canonical replay.
  void HydratePublishedState(
    double anchor_price,
    double current_bid,
    double current_ask)
  {
    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config))
    {
      Fail();
      return;
    }

    if(MathAbs(config.anchor_price - anchor_price) > 0.00000001 ||
       config.config_epoch != TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH)
    {
      Fail();
      return;
    }

    ENUM_TGK_GRID_LEVEL_STATE anchor_state = TGK_GRID_LEVEL_READY;
    if(!m_reducer.TryGetAnchorState(anchor_state) ||
       TGKGridNormalizeLevelState(anchor_state) != TGK_GRID_LEVEL_ACTIVE)
    {
      Fail();
      return;
    }

    int normal_level_count = config.persisted_level_count - 1;
    if(normal_level_count <= 0 ||
       m_reducer.LevelCount() != normal_level_count)
    {
      Fail();
      return;
    }

    STGKGridLevelStateHydration level_states[];
    if(ArrayResize(level_states, normal_level_count) != normal_level_count)
    {
      Fail();
      return;
    }
    for(int level_index = 0; level_index < normal_level_count; level_index++)
    {
      int state_value = m_reducer.LevelStateAt(level_index);
      if(state_value < (int)TGK_GRID_LEVEL_READY ||
         state_value > (int)TGK_GRID_LEVEL_WAIT_ACTIVATION)
      {
        Fail();
        return;
      }
      level_states[level_index].level_index = level_index;
      level_states[level_index].state =
        (ENUM_TGK_GRID_LEVEL_STATE)state_value;
    }

    STGKGridLevelPositionRecord positions[];
    if(ArrayResize(positions, m_reducer.PositionCount()) !=
       m_reducer.PositionCount())
    {
      Fail();
      return;
    }
    for(int index = 0; index < m_reducer.PositionCount(); index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping))
      {
        Fail();
        return;
      }
      long ticket = (long)StringToInteger(mapping.position_ticket);
      if(ticket <= 0 ||
         StringFormat("%I64d", ticket) != mapping.position_ticket)
      {
        Fail();
        return;
      }
      positions[index].ticket = (ulong)ticket;
      positions[index].symbol = mapping.symbol;
      positions[index].magic_number = mapping.magic_number;
      positions[index].is_anchor = mapping.target_kind == "ANCHOR";
      positions[index].level_index = mapping.level_index;
      positions[index].volume = mapping.remaining_volume;
      positions[index].position_identifier = mapping.position_identifier;
    }

    STGKGridEntryRequestHydration entry_request;
    entry_request.present = false;
    entry_request.request_id = "";
    entry_request.is_anchor = false;
    entry_request.level_index = -1;
    entry_request.requested_volume = 0.0;

    if(!m_coordinator.HydrateRuntimeState(
      config.mode,
      config.anchor_price,
      config.grid_step,
      config.lower_bound,
      config.upper_bound,
      normal_level_count,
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
    {
      Fail();
      return;
    }

    SetStatus(TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED);
  }
};

#endif
