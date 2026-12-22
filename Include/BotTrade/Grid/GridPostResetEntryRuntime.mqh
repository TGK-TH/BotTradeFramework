#ifndef BOTTRADE_GRID_POST_RESET_ENTRY_RUNTIME_MQH
#define BOTTRADE_GRID_POST_RESET_ENTRY_RUNTIME_MQH

#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridEntryExecutionAdapter.mqh>
#include <BotTrade/Grid/GridOpenPositionSnapshot.mqh>

// WP-06D POST_RESET Initial Entry runtime (Architecture §6, record type 12).
//
// After MODE_RESET_COMMITTED the canonical state is anchorless at Config Epoch
// N+1. Only this worker may establish the new Anchor:
//   anchorless epoch -> POST_RESET Intent (v5) -> accepted request ->
//   finalized no-fill (INITIAL_ENTRY_RESOLVED) or one ANCHOR_BOOTSTRAP (v1).
//
// The configuration always comes from the committed canonical projection, never
// from current Inputs. The Config Epoch is never advanced here. Every durable
// write goes through the same Storage/Journal the rest of the runtime uses, and
// a request is never repeated while an attempt is unresolved.

enum ENUM_TGK_GRID_POST_RESET_STATUS
{
  // Initialization was refused before any durable or runtime action.
  TGK_GRID_POST_RESET_BLOCKED = 0,
  // Anchorless committed epoch with no attempt in flight.
  TGK_GRID_POST_RESET_IDLE,
  // An accepted POST_RESET Request is waiting for WP-06B evidence.
  TGK_GRID_POST_RESET_REQUEST_UNRESOLVED,
  // A finalized POST_RESET no-fill is not yet durably cleared.
  TGK_GRID_POST_RESET_RESOLUTION_PENDING,
  // A finalized positive fill is not yet attached as the new Anchor.
  TGK_GRID_POST_RESET_FILL_PENDING,
  // ANCHOR_BOOTSTRAP is durably committed; the Mirror refresh is the EA's job.
  TGK_GRID_POST_RESET_BOOTSTRAPPED,
  // Fail Closed: the canonical state or its evidence is not trustworthy.
  TGK_GRID_POST_RESET_RECOVERY_ERROR
};

#define TGK_GRID_POST_RESET_VOLUME_EPSILON 0.00000001
#define TGK_GRID_POST_RESET_REQUEST_SUFFIX "-POST"

class CTGKGridPostResetEntryRuntime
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
  ENUM_TGK_GRID_POST_RESET_STATUS m_status;

  bool m_fail_intent_append_for_test;
  bool m_fail_bootstrap_append_for_test;
  bool m_fail_no_fill_append_for_test;

  string m_snapshot_payload;
  long m_checkpoint_sequence;
  STGKGridMappingJournalRecord m_records[];
  int m_record_count;
  long m_next_sequence;

  void SetStatus(ENUM_TGK_GRID_POST_RESET_STATUS status)
  {
    m_status = status;
    if(status == TGK_GRID_POST_RESET_RECOVERY_ERROR ||
       status == TGK_GRID_POST_RESET_BLOCKED)
      m_recovery_required = status == TGK_GRID_POST_RESET_RECOVERY_ERROR;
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
    return MathAbs(left - right) <= TGK_GRID_POST_RESET_VOLUME_EPSILON;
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

  double NormalizeToTick(double price)
  {
    double tick_size = TickSize();
    int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
    if(tick_size <= 0.0 || digits < 0 || !MathIsValidNumber(price))
      return 0.0;

    return NormalizeDouble(MathRound(price / tick_size) * tick_size, digits);
  }

  bool ValidateConfig(
    STGKGridPersistedConfigProjection &config,
    double &normalized_lot,
    int &volume_digits)
  {
    normalized_lot = 0.0;
    volume_digits = 0;
    if(TickSize() <= 0.0 ||
       VolumeStep() <= 0.0 ||
       !config.has_fixed_lot ||
       !MathIsValidNumber(config.grid_step) ||
       config.grid_step <= 0.0 ||
       !MathIsValidNumber(config.lower_bound) ||
       !MathIsValidNumber(config.upper_bound) ||
       config.lower_bound <= 0.0 ||
       config.upper_bound <= config.lower_bound ||
       config.upper_bound - config.lower_bound < config.grid_step)
      return false;

    return TGKGridNormalizeFixedLot(
      m_symbol,
      config.fixed_lot,
      normalized_lot,
      volume_digits);
  }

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

    if(!m_reducer.RestoreSnapshot(m_snapshot_payload, m_checkpoint_sequence))
      return false;

    return m_reducer.Replay(m_records, m_record_count);
  }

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

    return ReplayDurableState();
  }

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

  // The committed anchorless projection this worker is allowed to act on.
  bool TryGetCommittedAnchorless(
    STGKGridPersistedConfigProjection &config)
  {
    bool has_config = false;
    if(!m_reducer.TryGetAnchorlessConfig(config, has_config) || !has_config)
      return false;

    if(config.config_epoch <= 0 || !config.has_fixed_lot)
      return false;

    return m_reducer.HasCommittedModeReset();
  }

  bool BuildIntentPayload(
    string request_id,
    STGKGridPersistedConfigProjection &config,
    double normalized_lot,
    int volume_digits,
    long request_time_ms,
    string &payload)
  {
    string lot_text = DoubleToString(normalized_lot, volume_digits);
    payload = StringFormat(
      "v5|ENTRY_INTENT|%s|%s|%I64d|%s|ANCHOR|-1|%s|%I64d|%s|INITIAL_ENTRY|%I64d|%s|%s|%s|%s",
      request_id,
      m_symbol,
      m_magic_number,
      ModeToken(config.mode),
      lot_text,
      config.config_epoch,
      m_instance_id,
      request_time_ms,
      DoubleToString(config.upper_bound, 8),
      DoubleToString(config.lower_bound, 8),
      DoubleToString(config.grid_step, 8),
      lot_text);
    return true;
  }

  bool BuildAnchorBootstrapPayload(
    STGKGridCompletedFillProjection &fill,
    STGKGridOpenPositionRecord &position,
    STGKGridPersistedConfigProjection &config,
    double normalized_lot,
    int volume_digits,
    double anchor,
    int level_count,
    string &payload)
  {
    payload = StringFormat(
      "v1|ANCHOR_BOOTSTRAP|%s|%s|%I64d|%s|%s|%s|%s|%s|%s|%d|%s|%s|%s|%d|%s|%s|%I64d|%s",
      fill.request_id,
      m_symbol,
      m_magic_number,
      ModeToken(config.mode),
      DoubleToString(config.lower_bound, 8),
      DoubleToString(config.upper_bound, 8),
      DoubleToString(config.grid_step, 8),
      DoubleToString(normalized_lot, volume_digits),
      DoubleToString(anchor, 8),
      level_count,
      fill.order_ticket,
      position.position_identifier,
      StringFormat("%I64u", position.ticket),
      fill.deal_count,
      DoubleToString(fill.aggregate_volume, 8),
      DoubleToString(fill.fill_price, 8),
      config.config_epoch,
      m_instance_id);
    return true;
  }

public:
  CTGKGridPostResetEntryRuntime()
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
    m_status = TGK_GRID_POST_RESET_BLOCKED;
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
    m_status = TGK_GRID_POST_RESET_BLOCKED;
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
    m_status = TGK_GRID_POST_RESET_IDLE;
    return true;
  }

  bool IsInitialized()
  {
    return m_initialized;
  }

  ENUM_TGK_GRID_POST_RESET_STATUS Status()
  {
    return m_status;
  }

  bool IsRecoveryRequired()
  {
    return m_recovery_required;
  }

  string StatusText()
  {
    switch(m_status)
    {
      case TGK_GRID_POST_RESET_IDLE:
        return "POST_RESET_IDLE";
      case TGK_GRID_POST_RESET_REQUEST_UNRESOLVED:
        return "POST_RESET_REQUEST_UNRESOLVED";
      case TGK_GRID_POST_RESET_RESOLUTION_PENDING:
        return "POST_RESET_NO_FILL_PENDING";
      case TGK_GRID_POST_RESET_FILL_PENDING:
        return "POST_RESET_FILL_PENDING";
      case TGK_GRID_POST_RESET_BOOTSTRAPPED:
        return "ANCHOR_BOOTSTRAPPED";
      case TGK_GRID_POST_RESET_RECOVERY_ERROR:
        return "POST_RESET_RECOVERY_ERROR";
      default:
        return "POST_RESET_BLOCKED";
    }
  }

  // Replay the durable store and classify the anchorless/post-reset state.
  ENUM_TGK_GRID_POST_RESET_STATUS Restore()
  {
    if(!m_initialized)
      return Fail();

    m_recovery_required = false;

    if(!m_storage.HasCommittedState())
      return Fail();

    if(!ReplayDurableState())
      return Fail();

    return Classify();
  }

  // Lightweight classification of the already-hydrated Reducer.
  ENUM_TGK_GRID_POST_RESET_STATUS Classify()
  {
    if(!m_initialized)
      return Fail();

    // An anchored canonical state means the new Anchor already exists; this
    // worker has nothing left to do and the normal runtime owns the instance.
    if(m_reducer.HasCanonicalConfig())
    {
      SetStatus(TGK_GRID_POST_RESET_BOOTSTRAPPED);
      return m_status;
    }

    STGKGridPersistedConfigProjection config;
    if(!TryGetCommittedAnchorless(config))
      return Fail();

    bool has_request = false;
    STGKGridInitialIntentProjection projection;
    if(!m_reducer.TryGetInitialIntentProjection(has_request, projection))
      return Fail();

    if(!has_request)
    {
      SetStatus(TGK_GRID_POST_RESET_IDLE);
      return m_status;
    }

    // Only a POST_RESET attempt belonging to this exact committed epoch is
    // interpretable. Anything else is untrustworthy evidence.
    if(!projection.post_reset ||
       projection.config_epoch != config.config_epoch ||
       !projection.has_config)
      return Fail();

    if(!projection.has_execution_result ||
       !projection.accepted_outcome ||
       !projection.has_positive_order_ticket)
      return Fail();

    if(projection.order_finalized)
    {
      SetStatus(projection.no_fill
                ? TGK_GRID_POST_RESET_RESOLUTION_PENDING
                : TGK_GRID_POST_RESET_FILL_PENDING);
      return m_status;
    }

    SetStatus(TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);
    return m_status;
  }

  // One serialized POST_RESET cycle. It either sends the single Initial Request
  // or advances durable evidence, never both and never a repeated request.
  ENUM_TGK_GRID_POST_RESET_STATUS ProcessCycle(
    double current_bid,
    double current_ask)
  {
    if(!m_initialized)
      return Fail();

    if(m_recovery_required ||
       m_status == TGK_GRID_POST_RESET_RECOVERY_ERROR)
    {
      SetStatus(TGK_GRID_POST_RESET_RECOVERY_ERROR);
      return m_status;
    }

    if(m_status == TGK_GRID_POST_RESET_BOOTSTRAPPED)
      return m_status;

    if(!SynchronizeDurableState())
      return Fail();

    ENUM_TGK_GRID_POST_RESET_STATUS classified = Classify();
    if(classified == TGK_GRID_POST_RESET_RECOVERY_ERROR)
      return classified;

    if(classified == TGK_GRID_POST_RESET_RESOLUTION_PENDING)
    {
      ResolveNoFill();
      return m_status;
    }

    if(classified == TGK_GRID_POST_RESET_FILL_PENDING)
    {
      BootstrapAnchorFill(current_bid, current_ask);
      return m_status;
    }

    if(classified != TGK_GRID_POST_RESET_IDLE)
      return m_status;

    SendPostResetEntry(current_bid, current_ask);
    return m_status;
  }

private:
  ENUM_TGK_GRID_POST_RESET_STATUS Fail()
  {
    SetStatus(TGK_GRID_POST_RESET_RECOVERY_ERROR);
    return m_status;
  }

  void SendPostResetEntry(double current_bid, double current_ask)
  {
    if(!MathIsValidNumber(current_bid) ||
       !MathIsValidNumber(current_ask) ||
       current_bid <= 0.0 ||
       current_ask < current_bid)
      return;

    STGKGridPersistedConfigProjection config;
    if(!TryGetCommittedAnchorless(config))
    {
      Fail();
      return;
    }

    double normalized_lot = 0.0;
    int volume_digits = 0;
    if(!ValidateConfig(config, normalized_lot, volume_digits))
    {
      SetStatus(TGK_GRID_POST_RESET_BLOCKED);
      return;
    }

    double executable_quote = config.mode == TGK_GRID_MODE_BUY
                              ? current_ask
                              : current_bid;
    if(!MathIsValidNumber(executable_quote) ||
       executable_quote < config.lower_bound ||
       executable_quote > config.upper_bound)
    {
      SetStatus(TGK_GRID_POST_RESET_IDLE);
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
      "%s%s-%I64d",
      m_instance_id,
      TGK_GRID_POST_RESET_REQUEST_SUFFIX,
      request_sequence);

    string intent_payload = "";
    if(!BuildIntentPayload(
      request_id,
      config,
      normalized_lot,
      volume_digits,
      (long)request_time * 1000,
      intent_payload))
    {
      Fail();
      return;
    }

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
      SetStatus(TGK_GRID_POST_RESET_BLOCKED);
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

    string comment = StringFormat(
      "TGK GRID %s RESET",
      ModeToken(config.mode));
    uint retcode = 0;
    string order_ticket = "0";
    string deal_ticket = "0";
    bool trade_return = m_port.SendMarketOrder(
      config.mode == TGK_GRID_MODE_BUY,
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

    string result_payload = StringFormat(
      "v1|%s|%s|%s|%s",
      request_id,
      ClassifyOutcome(trade_return, retcode),
      order_ticket,
      deal_ticket);

    if(!AppendAndApply(
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      result_payload))
    {
      Fail();
      return;
    }

    SetStatus(TGK_GRID_POST_RESET_REQUEST_UNRESOLVED);
  }

  void ResolveNoFill()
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

    // The cleared attempt returns the worker to IDLE so the next quote may
    // produce a fresh POST_RESET Intent in the same Config Epoch.
    SetStatus(TGK_GRID_POST_RESET_IDLE);
  }

  void BootstrapAnchorFill(double current_bid, double current_ask)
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
       !projection.post_reset ||
       !projection.has_config ||
       projection.request_id != fill.request_id)
    {
      Fail();
      return;
    }

    STGKGridPersistedConfigProjection config;
    if(!TryGetCommittedAnchorless(config) ||
       projection.config_epoch != config.config_epoch)
    {
      Fail();
      return;
    }

    double normalized_lot = 0.0;
    int volume_digits = 0;
    if(!ValidateConfig(config, normalized_lot, volume_digits))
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

    // A fill outside the committed Bounds is never shifted into place.
    if(fill.fill_price < config.lower_bound ||
       fill.fill_price > config.upper_bound)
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
      config.lower_bound,
      config.upper_bound,
      anchor,
      config.grid_step,
      lower_level_count,
      upper_level_count,
      level_count))
    {
      Fail();
      return;
    }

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
    if(!BuildAnchorBootstrapPayload(
      fill,
      position,
      config,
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
         TGK_GRID_MAPPING_RECORD_ANCHOR_BOOTSTRAP,
         payload))
    {
      Fail();
      return;
    }

    HydratePublishedState(config.config_epoch, anchor, current_bid, current_ask);
  }

  // Hydrate from the committed projection only. The Config Epoch must still be
  // the one ANCHOR_BOOTSTRAP attached to; it never advances here.
  void HydratePublishedState(
    long expected_epoch,
    double anchor_price,
    double current_bid,
    double current_ask)
  {
    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config) ||
       config.config_epoch != expected_epoch ||
       MathAbs(config.anchor_price - anchor_price) > 0.00000001)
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

    SetStatus(TGK_GRID_POST_RESET_BOOTSTRAPPED);
  }
};

#endif
