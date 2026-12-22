#ifndef BOTTRADE_GRID_ENTRY_DEAL_CORRELATION_MQH
#define BOTTRADE_GRID_ENTRY_DEAL_CORRELATION_MQH

#include <BotTrade/Grid/GridEntryMappingSnapshotStorage.mqh>

// WP-06B fixed implementation constants. They are bounded on purpose: the
// callback only enqueues, and every History observation happens in the
// serialized worker.
#define TGK_GRID_DEAL_QUEUE_CAPACITY 128
#define TGK_GRID_DEAL_OVERFLOW_CAPACITY 128
#define TGK_GRID_DEAL_MAX_NEW_PER_CYCLE 32
#define TGK_GRID_DEAL_MAX_WINDOW_RECORDS 256
#define TGK_GRID_DEAL_MAX_ACQUISITION_ATTEMPTS 3
#define TGK_GRID_DEAL_MAX_ORDER_AGE_SECONDS 86400
#define TGK_GRID_DEAL_WINDOW_LEAD_SECONDS 60
#define TGK_GRID_DEAL_ORDER_SETUP_EARLY_TOLERANCE_MS 2000

enum ENUM_TGK_GRID_DEAL_CYCLE_RESULT
{
  TGK_GRID_DEAL_CYCLE_NO_WORK = 0,
  TGK_GRID_DEAL_CYCLE_PROCESSED,
  TGK_GRID_DEAL_CYCLE_PAGINATE,
  TGK_GRID_DEAL_CYCLE_FINALIZED,
  TGK_GRID_DEAL_CYCLE_NO_FILL_RESOLVED,
  TGK_GRID_DEAL_CYCLE_INCOMPLETE,
  TGK_GRID_DEAL_CYCLE_RECOVERY_ERROR
};

struct STGKGridHistoryOrder
{
  string order_ticket;
  string symbol;
  long magic_number;
  long order_type;
  datetime setup_time;
  long position_identifier;
  double requested_volume;
  long state;
};

struct STGKGridHistoryDeal
{
  string deal_ticket;
  string order_ticket;
  string symbol;
  long magic_number;
  long entry_type;
  long deal_type;
  long position_identifier;
  double volume;
  double price;
  datetime time;
  long time_ms;
};

struct STGKGridDealCycleOutcome
{
  ENUM_TGK_GRID_DEAL_CYCLE_RESULT result;
  int new_deals;
  int acquisition_attempts;
  bool finalized;
  bool no_fill;
  bool bounded_work_exceeded;
  bool recovery_error;
};

// Narrow read-only History boundary. Unit Tests provide an in-memory fake; the
// production port below is the only place that calls MT5 History functions.
interface ITGKGridDealHistoryPort
{
  bool ReadOrder(string order_ticket, STGKGridHistoryOrder &order);
  bool ReadDealOrderTicket(string deal_ticket, string &order_ticket);
  bool SelectDealWindow(datetime from, datetime to);
  int DealsTotal();
  bool ReadDealAt(int index, string expected_order_ticket, STGKGridHistoryDeal &deal);
  datetime ServerTime();
};

// Durable append boundary. The Correlator never writes a record directly; it
// appends through the port and only then applies it to the Reducer.
interface ITGKGridDealJournalPort
{
  bool NextSequence(long &next_sequence);
  bool AppendRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    const string payload
  );
};

// Serialized exact Order -> Deal correlator. OnTradeTransaction only calls
// EnqueueDeal(); History access, durable append and Reducer mutation happen in
// ProcessCycle() outside the callback.
class CTGKGridEntryDealCorrelator
{
private:
  string m_symbol;
  string m_instance_id;
  long m_magic_number;
  string m_mode_token;
  bool m_initialized;

  ulong m_queue[];
  ulong m_queue_orders[];
  int m_queue_count;
  ulong m_overflow_queue[];
  ulong m_overflow_queue_orders[];
  int m_overflow_queue_count;
  bool m_recovery_needed;
  bool m_overflow_detected;
  bool m_overflow_unrecoverable;
  bool m_recovery_error;
  bool m_bounded_work_exceeded;
  int m_failed_acquisitions;

  void ClearQueue(bool recovery_completed = false)
  {
    // Primary and overflow storage are allocated once during Initialize.
    // The callback writes Deal/Order identifiers only; it never resizes them.
    m_queue_count = 0;
    m_overflow_queue_count = 0;
    if(recovery_completed)
    {
      m_overflow_detected = false;
      m_overflow_unrecoverable = false;
    }
  }

  int PendingEventCount()
  {
    return m_queue_count + m_overflow_queue_count;
  }

  ulong PendingDealTicket(int index)
  {
    if(index < 0 || index >= PendingEventCount())
      return 0;
    if(index < m_queue_count)
      return m_queue[index];
    return m_overflow_queue[index - m_queue_count];
  }

  ulong PendingOrderTicket(int index)
  {
    if(index < 0 || index >= PendingEventCount())
      return 0;
    if(index < m_queue_count)
      return m_queue_orders[index];
    return m_overflow_queue_orders[index - m_queue_count];
  }

  void SetPendingOrderTicket(int index, ulong order_ticket)
  {
    if(index < 0 || index >= PendingEventCount())
      return;
    if(index < m_queue_count)
      m_queue_orders[index] = order_ticket;
    else
      m_overflow_queue_orders[index - m_queue_count] = order_ticket;
  }

  void ResetOutcome(STGKGridDealCycleOutcome &outcome)
  {
    outcome.result = TGK_GRID_DEAL_CYCLE_NO_WORK;
    outcome.new_deals = 0;
    outcome.acquisition_attempts = m_failed_acquisitions;
    outcome.finalized = false;
    outcome.no_fill = false;
    outcome.bounded_work_exceeded = false;
    outcome.recovery_error = false;
  }

  bool FailRecovery(STGKGridDealCycleOutcome &outcome)
  {
    m_recovery_error = true;
    outcome.result = TGK_GRID_DEAL_CYCLE_RECOVERY_ERROR;
    outcome.recovery_error = true;
    outcome.acquisition_attempts = m_failed_acquisitions;
    return false;
  }

  // An acquisition failure is never evidence of "no fill". The Request stays
  // unresolved and the Entry Gate stays closed; only after the retry budget is
  // exhausted does the Correlator enter Recovery Error.
  bool AcquisitionIncomplete(STGKGridDealCycleOutcome &outcome)
  {
    m_failed_acquisitions++;
    outcome.acquisition_attempts = m_failed_acquisitions;
    if(m_failed_acquisitions >= TGK_GRID_DEAL_MAX_ACQUISITION_ATTEMPTS)
      return FailRecovery(outcome);

    outcome.result = TGK_GRID_DEAL_CYCLE_INCOMPLETE;
    return true;
  }

  bool IsAcceptedOutcome(string outcome)
  {
    return outcome == "ACCEPTED" ||
           outcome == "PLACED" ||
           outcome == "DONE" ||
           outcome == "DONE_PARTIAL";
  }

  bool IsTerminalState(long state)
  {
    return state == ORDER_STATE_FILLED ||
           state == ORDER_STATE_CANCELED ||
           state == ORDER_STATE_REJECTED ||
           state == ORDER_STATE_EXPIRED;
  }

  string OrderStateToken(long state)
  {
    if(state == ORDER_STATE_FILLED)
      return "FILLED";
    if(state == ORDER_STATE_CANCELED)
      return "CANCELED";
    if(state == ORDER_STATE_REJECTED)
      return "REJECTED";
    if(state == ORDER_STATE_EXPIRED)
      return "EXPIRED";
    return "";
  }

  bool IsVolumeEqual(double left, double right)
  {
    return MathAbs(left - right) <= 0.00000001;
  }

  bool IsPositiveVolume(double volume)
  {
    return MathIsValidNumber(volume) && volume > 0.0;
  }

  // History Order must match the persisted Request exactly. No heuristic
  // matching by Comment, approximate price, nearby time or Magic alone.
  bool IsOrderMatchingRequest(
    STGKGridHistoryOrder &order,
    STGKGridMappingRequestState &request,
    datetime now)
  {
    long expected_type = request.mode == "BUY" ? ORDER_TYPE_BUY :
                                                    ORDER_TYPE_SELL;
    if(order.order_ticket != request.order_ticket ||
       order.symbol != m_symbol ||
       order.magic_number != m_magic_number ||
       order.order_type != expected_type ||
       !IsPositiveVolume(order.requested_volume) ||
       !IsVolumeEqual(order.requested_volume, request.requested_volume) ||
       order.setup_time <= 0 ||
       order.setup_time > now ||
       request.request_time_ms <= 0 ||
       (long)order.setup_time * 1000 +
         TGK_GRID_DEAL_ORDER_SETUP_EARLY_TOLERANCE_MS <
           request.request_time_ms)
      return false;

    // Active (nonterminal) states stay pending; they are never rejected as an
    // Order mismatch, and they never authorize finalization.
    return true;
  }

  bool IsKnownOrderState(long state)
  {
    return state >= ORDER_STATE_STARTED && state <= ORDER_STATE_REQUEST_CANCEL;
  }

  bool IsDealMatchingRequest(
    STGKGridHistoryDeal &deal,
    STGKGridMappingRequestState &request,
    datetime now,
    long &position_identifier)
  {
    long expected_deal_type = request.mode == "BUY" ? DEAL_TYPE_BUY :
                                                        DEAL_TYPE_SELL;
    if(deal.deal_ticket == "" ||
       deal.order_ticket != request.order_ticket ||
       deal.symbol != m_symbol ||
       deal.magic_number != m_magic_number ||
       deal.entry_type != DEAL_ENTRY_IN ||
       deal.deal_type != expected_deal_type ||
       !IsPositiveVolume(deal.volume) ||
       !IsPositiveVolume(deal.price) ||
       deal.position_identifier <= 0 ||
       deal.time <= 0 ||
       deal.time > now)
      return false;

    if(position_identifier == 0)
      position_identifier = deal.position_identifier;
    else if(position_identifier != deal.position_identifier)
      return false;

    return true;
  }

  string DealTypeToken(string mode)
  {
    return mode;
  }

  bool IsSameDealEvidence(
    STGKGridMappingDealState &existing,
    STGKGridHistoryDeal &deal,
    string request_id)
  {
    long time_ms = deal.time_ms > 0
                   ? deal.time_ms
                   : (long)deal.time * 1000;
    return existing.request_id == request_id &&
           existing.order_ticket == deal.order_ticket &&
           existing.position_identifier ==
             StringFormat("%I64d", deal.position_identifier) &&
           existing.symbol == m_symbol &&
           existing.magic_number == m_magic_number &&
           existing.deal_entry == "IN" &&
           existing.deal_type == DealTypeToken(m_mode_token) &&
           IsVolumeEqual(existing.volume, deal.volume) &&
           IsVolumeEqual(existing.price, deal.price) &&
           existing.deal_time_ms == time_ms &&
           existing.has_full_evidence;
  }

  bool AppendAndApply(
    ITGKGridDealJournalPort &journal,
    CTGKGridEntryMappingReducer &reducer,
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    string payload)
  {
    long next_sequence = 0;
    if(!journal.NextSequence(next_sequence) ||
       next_sequence != reducer.LastSequence() + 1 ||
       !journal.AppendRecord(record_type, payload))
      return false;

    STGKGridMappingJournalRecord record;
    record.sequence = next_sequence;
    record.record_type = record_type;
    record.payload = payload;
    STGKGridMappingJournalRecord records[];
    if(ArrayResize(records, 1) != 1)
      return false;
    records[0] = record;
    return reducer.Replay(records, 1);
  }

  bool BuildFinalizationPayload(
    STGKGridMappingRequestState &request,
    STGKGridHistoryOrder &order,
    int deal_count,
    double aggregate_volume,
    double vwap,
    string position_identifier,
    datetime finalized_at,
    string &payload)
  {
    string state_token = OrderStateToken(order.state);
    if(state_token == "")
      return false;

    string status = "NO_FILL";
    if(deal_count > 0)
      status = state_token == "FILLED" ? "FILLED" : "PARTIAL";

    long time_ms = (long)finalized_at * 1000;
    if(finalized_at <= 0)
      return false;

    payload = StringFormat(
      "%s|ENTRY_ORDER_FINALIZED|%s|%s|%s|%s|%d|%s|%s|%s|%I64d",
      TGK_GRID_MAPPING_FINALIZATION_PAYLOAD_VERSION,
      request.request_id,
      request.order_ticket,
      status,
      position_identifier,
      deal_count,
      DoubleToString(aggregate_volume, 8),
      DoubleToString(vwap, 8),
      state_token,
      time_ms);
    return true;
  }

public:
  CTGKGridEntryDealCorrelator()
  {
    m_symbol = "";
    m_instance_id = "";
    m_magic_number = 0;
    m_initialized = false;
    m_queue_count = 0;
    m_overflow_queue_count = 0;
    m_recovery_needed = false;
    m_overflow_detected = false;
    m_overflow_unrecoverable = false;
    m_recovery_error = false;
    m_bounded_work_exceeded = false;
    m_failed_acquisitions = 0;
    m_mode_token = "";
  }

  bool Initialize(string symbol, string instance_id, long magic_number)
  {
    m_initialized = false;
    if(symbol == "" || instance_id == "" || magic_number <= 0)
      return false;

    if(ArrayResize(m_queue, TGK_GRID_DEAL_QUEUE_CAPACITY) !=
         TGK_GRID_DEAL_QUEUE_CAPACITY ||
       ArrayResize(m_queue_orders, TGK_GRID_DEAL_QUEUE_CAPACITY) !=
         TGK_GRID_DEAL_QUEUE_CAPACITY ||
       ArrayResize(m_overflow_queue, TGK_GRID_DEAL_OVERFLOW_CAPACITY) !=
         TGK_GRID_DEAL_OVERFLOW_CAPACITY ||
       ArrayResize(m_overflow_queue_orders, TGK_GRID_DEAL_OVERFLOW_CAPACITY) !=
         TGK_GRID_DEAL_OVERFLOW_CAPACITY)
      return false;

    m_symbol = symbol;
    m_instance_id = instance_id;
    m_magic_number = magic_number;
    ClearQueue();
    m_recovery_needed = false;
    m_overflow_detected = false;
    m_overflow_unrecoverable = false;
    m_recovery_error = false;
    m_bounded_work_exceeded = false;
    m_failed_acquisitions = 0;
    m_initialized = true;
    return true;
  }

  // Callback-safe: no History API, Reducer mutation, Journal append or
  // Position scan is performed here.
  bool EnqueueDeal(ulong deal_ticket, ulong order_ticket = 0)
  {
    if(!m_initialized || deal_ticket == 0)
      return false;

    if(m_queue_count >= TGK_GRID_DEAL_QUEUE_CAPACITY)
    {
      m_recovery_needed = true;
      m_overflow_detected = true;
      if(m_overflow_queue_count >= TGK_GRID_DEAL_OVERFLOW_CAPACITY)
      {
        // Both fixed buffers are full. The callback cannot retain this Deal
        // identity, so the next serialized cycle must fail closed permanently.
        m_overflow_unrecoverable = true;
        return false;
      }

      m_overflow_queue[m_overflow_queue_count] = deal_ticket;
      m_overflow_queue_orders[m_overflow_queue_count] = order_ticket;
      m_overflow_queue_count++;
      return true;
    }

    // Both arrays were preallocated to full capacity in Initialize().
    m_queue[m_queue_count] = deal_ticket;
    m_queue_orders[m_queue_count] = order_ticket;
    m_queue_count++;
    m_recovery_needed = true;
    return true;
  }

  int QueueCount()
  {
    return m_queue_count;
  }

  int OverflowQueueCount()
  {
    return m_overflow_queue_count;
  }

  bool OverflowUnrecoverable()
  {
    return m_overflow_unrecoverable;
  }

  bool NeedsRecovery()
  {
    return m_recovery_needed;
  }

  bool OverflowDetected()
  {
    return m_overflow_detected;
  }

  bool HasRecoveryError()
  {
    return m_recovery_error;
  }

  bool BoundedWorkExceeded()
  {
    return m_bounded_work_exceeded;
  }

  int FailedAcquisitions()
  {
    return m_failed_acquisitions;
  }

  // One serialized processing cycle. It never runs from OnTradeTransaction.
  bool ProcessCycle(
    CTGKGridEntryMappingReducer &reducer,
    ITGKGridDealHistoryPort &history,
    ITGKGridDealJournalPort &journal,
    STGKGridDealCycleOutcome &outcome)
  {
    ResetOutcome(outcome);

    if(!m_initialized)
      return FailRecovery(outcome);
    if(m_recovery_error)
    {
      outcome.result = TGK_GRID_DEAL_CYCLE_RECOVERY_ERROR;
      outcome.recovery_error = true;
      outcome.bounded_work_exceeded = m_bounded_work_exceeded;
      return false;
    }

    if(m_overflow_unrecoverable)
      return FailRecovery(outcome);

    bool has_request = false;
    STGKGridMappingRequestState request;
    if(!reducer.TryGetUnresolvedRequest(has_request, request))
      return FailRecovery(outcome);

    // A late callback for an already finalized Order must be checked even
    // after Position Mapping has resolved the Request. The callback Order
    // field is only a hint; exact DEAL_ORDER and the retained durable Deal
    // evidence are authoritative.
    for(int queue_index = 0; queue_index < PendingEventCount(); queue_index++)
    {
      string queued_deal_ticket =
        StringFormat("%I64u", PendingDealTicket(queue_index));
      string queued_order_ticket = "";
      // Resolve the actual DEAL_ORDER by exact Deal Ticket first. trans.order
      // is retained only as a hint and never decides correlation.
      if(!history.ReadDealOrderTicket(
           queued_deal_ticket,
           queued_order_ticket))
        return AcquisitionIncomplete(outcome);
      long parsed_queued_order_ticket =
        (long)StringToInteger(queued_order_ticket);
      if(parsed_queued_order_ticket <= 0 ||
         StringFormat("%I64d", parsed_queued_order_ticket) !=
           queued_order_ticket)
        return FailRecovery(outcome);
      // Replace the callback hint with the actual DEAL_ORDER once resolved.
      SetPendingOrderTicket(queue_index, (ulong)parsed_queued_order_ticket);

      if(has_request && request.order_ticket == queued_order_ticket)
        continue;

      bool has_finalized_request = false;
      STGKGridMappingRequestState finalized_request;
      if(!reducer.TryGetFinalizedRequestForOrderTicket(
           queued_order_ticket,
           has_finalized_request,
           finalized_request))
        return FailRecovery(outcome);

      if(!has_finalized_request)
      {
        // A closed Position may already have released its Mapping/Deal rows.
        // Never silently discard a callback for an Order that History proves
        // belongs to this Grid Instance; without its finalized tombstone the
        // safe result is Recovery Error. Foreign account Orders are ignored.
        STGKGridHistoryOrder unknown_order;
        if(!history.ReadOrder(
             queued_order_ticket,
             unknown_order))
          return AcquisitionIncomplete(outcome);
        if(unknown_order.symbol == m_symbol &&
           unknown_order.magic_number == m_magic_number)
          return FailRecovery(outcome);
        continue;
      }

      datetime late_event_now = history.ServerTime();
      if(late_event_now <= 0)
        return AcquisitionIncomplete(outcome);

      m_mode_token = finalized_request.mode;
      STGKGridHistoryOrder finalized_order;
      if(!history.ReadOrder(
           finalized_request.order_ticket,
           finalized_order))
        return AcquisitionIncomplete(outcome);

      if(!IsKnownOrderState(finalized_order.state) ||
         !IsTerminalState(finalized_order.state) ||
         OrderStateToken(finalized_order.state) !=
           finalized_request.final_order_state ||
         !IsOrderMatchingRequest(
           finalized_order,
           finalized_request,
           late_event_now) ||
         (long)(late_event_now - finalized_order.setup_time) >
           TGK_GRID_DEAL_MAX_ORDER_AGE_SECONDS)
        return FailRecovery(outcome);

      if(finalized_request.no_fill)
      {
        if(finalized_request.final_deal_count != 0)
          return FailRecovery(outcome);
      }
      else if(finalized_order.position_identifier <= 0 ||
              StringFormat(
                "%I64d",
                finalized_order.position_identifier) !=
                  finalized_request.final_position_identifier ||
              finalized_request.final_deal_count <= 0)
        return FailRecovery(outcome);

      datetime late_event_from = finalized_order.setup_time -
                                 TGK_GRID_DEAL_WINDOW_LEAD_SECONDS;
      if(!history.SelectDealWindow(late_event_from, late_event_now))
        return AcquisitionIncomplete(outcome);

      int late_event_total = history.DealsTotal();
      if(late_event_total < 0)
        return AcquisitionIncomplete(outcome);
      if(late_event_total > TGK_GRID_DEAL_MAX_WINDOW_RECORDS)
      {
        m_bounded_work_exceeded = true;
        outcome.bounded_work_exceeded = true;
        return FailRecovery(outcome);
      }

      bool queued_ticket_seen = false;
      bool queued_ticket_matches_order = false;
      int finalized_deal_count = 0;
      double finalized_volume = 0.0;
      double finalized_priced_volume = 0.0;
      long finalized_position_identifier = 0;

      for(int index = 0; index < late_event_total; index++)
      {
        STGKGridHistoryDeal late_deal;
        if(!history.ReadDealAt(
             index,
             queued_order_ticket,
             late_deal))
          return AcquisitionIncomplete(outcome);

        if(late_deal.deal_ticket == queued_deal_ticket)
        {
          queued_ticket_seen = true;
          queued_ticket_matches_order =
            late_deal.order_ticket == queued_order_ticket;
        }

        if(late_deal.order_ticket != queued_order_ticket)
          continue;

        if(finalized_request.no_fill ||
           !IsDealMatchingRequest(
             late_deal,
             finalized_request,
             late_event_now,
             finalized_position_identifier))
          return FailRecovery(outcome);

        STGKGridMappingDealState existing_deal;
        bool has_existing_deal = false;
        if(!reducer.TryGetDealEvidence(
             late_deal.deal_ticket,
             existing_deal,
             has_existing_deal) ||
           !has_existing_deal ||
           !IsSameDealEvidence(
             existing_deal,
             late_deal,
             finalized_request.request_id))
          return FailRecovery(outcome);

        finalized_deal_count++;
        finalized_volume += late_deal.volume;
        finalized_priced_volume += late_deal.volume * late_deal.price;
        if(finalized_volume >
           finalized_request.requested_volume + 0.00000001)
          return FailRecovery(outcome);
      }

      if(finalized_request.no_fill &&
         finalized_order.position_identifier > 0)
        return FailRecovery(outcome);

      // trans.order is only a hint. If the exact Deal Ticket belongs to a
      // different Order, let the persisted Order / DEAL_ORDER path handle it.
      if(queued_ticket_seen && !queued_ticket_matches_order)
        continue;
      if(!queued_ticket_seen)
        return AcquisitionIncomplete(outcome);
      if(!queued_ticket_matches_order)
        return AcquisitionIncomplete(outcome);

      if(finalized_deal_count < finalized_request.final_deal_count)
        return AcquisitionIncomplete(outcome);
      if(finalized_deal_count != finalized_request.final_deal_count ||
         finalized_position_identifier <= 0 ||
         StringFormat("%I64d", finalized_position_identifier) !=
           finalized_request.final_position_identifier ||
         !IsVolumeEqual(
           finalized_volume,
           finalized_request.final_volume))
        return FailRecovery(outcome);

      double finalized_vwap =
        finalized_priced_volume / finalized_volume;
      if(MathAbs(finalized_vwap - finalized_request.final_vwap) >
         0.000001 * (1.0 + MathAbs(finalized_request.final_vwap)))
        return FailRecovery(outcome);

      m_failed_acquisitions = 0;
    }

    // The callback may have arrived before History is updated. Do not process
    // a different Request or infer no-fill until this bounded check completes.
    if(outcome.result == TGK_GRID_DEAL_CYCLE_INCOMPLETE)
      return true;

    if(!has_request)
    {
      m_failed_acquisitions = 0;
      ClearQueue(true);
      m_recovery_needed = false;
      outcome.result = TGK_GRID_DEAL_CYCLE_NO_WORK;
      return true;
    }

    // Poll only this exact unresolved Order on the serialized timer. This
    // also detects terminal no-fill Orders when no DEAL_ADD callback exists,
    // and recovers a missed callback after the startup scan. The History
    // window remains bounded to this Order; it is never a full-account scan.

    if(!request.has_execution_result ||
       !IsAcceptedOutcome(request.execution_outcome))
    {
      ClearQueue(true);
      m_recovery_needed = false;
      outcome.result = TGK_GRID_DEAL_CYCLE_NO_WORK;
      return true;
    }

    // B-MJ-02: correlation is impossible without one exact positive Order
    // Ticket. Never guess by Comment, Magic, price or time.
    if(request.order_ticket == "0" || request.order_ticket == "")
      return FailRecovery(outcome);

    m_mode_token = request.mode;

    datetime now = history.ServerTime();
    if(now <= 0)
      return AcquisitionIncomplete(outcome);

    STGKGridHistoryOrder order;
    if(!history.ReadOrder(request.order_ticket, order))
      return AcquisitionIncomplete(outcome);

    // A successfully-read but contradictory Order is not a transient History
    // acquisition failure. Fail closed immediately instead of retrying it as
    // though the evidence were merely incomplete.
    if(!IsKnownOrderState(order.state) ||
       !IsOrderMatchingRequest(order, request, now))
      return FailRecovery(outcome);

    if((long)(now - order.setup_time) >
       TGK_GRID_DEAL_MAX_ORDER_AGE_SECONDS)
    {
      // An unresolved Order older than the bounded window requires explicit
      // recovery; it is never truncated or guessed.
      return FailRecovery(outcome);
    }

    datetime window_start = order.setup_time -
                            TGK_GRID_DEAL_WINDOW_LEAD_SECONDS;
    if(!history.SelectDealWindow(window_start, now))
      return AcquisitionIncomplete(outcome);

    int total = history.DealsTotal();
    if(total < 0)
      return AcquisitionIncomplete(outcome);

    if(total > TGK_GRID_DEAL_MAX_WINDOW_RECORDS)
    {
      // Never truncate a selected window and continue as if it were complete.
      m_bounded_work_exceeded = true;
      outcome.bounded_work_exceeded = true;
      return FailRecovery(outcome);
    }

    STGKGridHistoryDeal matched[];
    long position_identifier = 0;
    double matched_volume = 0.0;
    for(int index = 0; index < total; index++)
    {
      STGKGridHistoryDeal deal;
      if(!history.ReadDealAt(index, request.order_ticket, deal))
        return AcquisitionIncomplete(outcome);

      if(deal.order_ticket != request.order_ticket)
      {
        bool conflicts_with_queued_event = false;
        for(int queue_index = 0; queue_index < PendingEventCount(); queue_index++)
        {
          if(PendingOrderTicket(queue_index) > 0 &&
             StringFormat("%I64u", PendingOrderTicket(queue_index)) ==
               request.order_ticket &&
             StringFormat("%I64u", PendingDealTicket(queue_index)) ==
               deal.deal_ticket)
          {
            conflicts_with_queued_event = true;
            break;
          }
        }
        if(conflicts_with_queued_event)
          return FailRecovery(outcome);
        continue;
      }

      if(!IsDealMatchingRequest(
           deal,
           request,
           now,
           position_identifier))
        return FailRecovery(outcome);

      matched_volume += deal.volume;
      if(matched_volume > request.requested_volume + 0.00000001)
        return FailRecovery(outcome);

      int matched_index = ArraySize(matched);
      if(ArrayResize(matched, matched_index + 1) != matched_index + 1)
        return FailRecovery(outcome);
      matched[matched_index] = deal;
    }

    // If the callback supplied an exact Order Ticket for this Request, its
    // Deal Ticket must be visible in the selected History set before a terminal
    // no-fill can be inferred. A callback may arrive before History is updated;
    // keep the Request pending and retry rather than finalizing an empty set.
    for(int queue_index = 0; queue_index < PendingEventCount(); queue_index++)
    {
      if(PendingOrderTicket(queue_index) == 0 ||
         StringFormat("%I64u", PendingOrderTicket(queue_index)) !=
           request.order_ticket)
        continue;

      string queued_deal_ticket =
        StringFormat("%I64u", PendingDealTicket(queue_index));
      bool queued_deal_seen = false;
      for(int matched_index = 0; matched_index < ArraySize(matched); matched_index++)
      {
        if(matched[matched_index].deal_ticket == queued_deal_ticket)
        {
          queued_deal_seen = true;
          break;
        }
      }
      if(!queued_deal_seen)
        return AcquisitionIncomplete(outcome);
    }

    // The bounded History acquisition is complete even when persistence must
    // paginate the matching Deals across multiple worker cycles. Successful
    // acquisitions never consume the retry budget.
    m_failed_acquisitions = 0;

    if(ArraySize(matched) > 0)
    {
      // A positive-fill terminal Order must carry its own valid Position
      // Identifier and it must agree with every matching Deal.
      if(order.position_identifier <= 0 ||
         position_identifier <= 0 ||
         order.position_identifier != position_identifier)
        return FailRecovery(outcome);
    }
    else if(order.position_identifier > 0)
      return FailRecovery(outcome);

    int new_deals = 0;
    for(int index = 0; index < ArraySize(matched); index++)
    {
      STGKGridMappingDealState existing;
      bool found = false;
      if(!reducer.TryGetDealEvidence(
        matched[index].deal_ticket,
        existing,
        found))
        return FailRecovery(outcome);

      if(found)
      {
        if(!IsSameDealEvidence(
             existing,
             matched[index],
             request.request_id))
          return FailRecovery(outcome);
        continue;
      }

      if(request.order_finalized)
        return FailRecovery(outcome);

      if(new_deals >= TGK_GRID_DEAL_MAX_NEW_PER_CYCLE)
      {
        outcome.result = TGK_GRID_DEAL_CYCLE_PAGINATE;
        outcome.new_deals = new_deals;
        m_failed_acquisitions = 0;
        return true;
      }

      string deal_payload = StringFormat(
        "%s|DEAL_ASSOCIATION|%s|%s|%s|%I64d|%s|%I64d|IN|%s|%s|%s|%I64d",
        TGK_GRID_MAPPING_DEAL_PAYLOAD_VERSION,
        request.request_id,
        request.order_ticket,
        matched[index].deal_ticket,
        matched[index].position_identifier,
        m_symbol,
        m_magic_number,
        request.mode,
        DoubleToString(matched[index].volume, 8),
        DoubleToString(matched[index].price, 8),
        matched[index].time_ms > 0
          ? matched[index].time_ms
          : (long)matched[index].time * 1000);

      if(!AppendAndApply(
        journal,
        reducer,
        TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
        deal_payload))
        return FailRecovery(outcome);

      new_deals++;
    }

    // The acquisition was complete: this is the only point that may reset the
    // attempt counter. Successful pagination cycles never count as failures.
    m_failed_acquisitions = 0;
    outcome.new_deals = new_deals;

    if(request.order_finalized &&
       OrderStateToken(order.state) != request.final_order_state)
      return FailRecovery(outcome);

    if(!IsTerminalState(order.state))
    {
      // Active/nonterminal Orders (including ORDER_STATE_PARTIAL) keep the
      // Request pending; no finalization and no Mapping. The full bounded
      // History scan has recovered all queued/overflowed events.
      ClearQueue(true);
      m_recovery_needed = false;
      outcome.result = TGK_GRID_DEAL_CYCLE_PROCESSED;
      return true;
    }

    if(request.order_finalized)
    {
      ClearQueue(true);
      m_recovery_needed = false;
      outcome.result = request.no_fill
                       ? TGK_GRID_DEAL_CYCLE_NO_FILL_RESOLVED
                       : TGK_GRID_DEAL_CYCLE_FINALIZED;
      outcome.finalized = true;
      outcome.no_fill = request.no_fill;
      return true;
    }

    double aggregate_volume = 0.0;
    double priced_volume = 0.0;
    for(int index = 0; index < ArraySize(matched); index++)
    {
      aggregate_volume += matched[index].volume;
      priced_volume += matched[index].volume * matched[index].price;
    }

    // A terminal FILLED Order must account for the entire requested volume.
    // Positive Deals on REJECTED/EXPIRED Orders are contradictory; only a
    // terminal CANCELED Order may resolve as a positive partial fill.
    if(ArraySize(matched) == 0)
    {
      if(order.state == ORDER_STATE_FILLED ||
         order.position_identifier > 0)
        return FailRecovery(outcome);
    }
    else if(order.state == ORDER_STATE_FILLED)
    {
      if(!IsVolumeEqual(aggregate_volume, request.requested_volume))
        return FailRecovery(outcome);
    }
    else if(order.state == ORDER_STATE_CANCELED)
    {
      if(aggregate_volume >= request.requested_volume - 0.00000001)
        return FailRecovery(outcome);
    }
    else
      return FailRecovery(outcome);

    double vwap = 0.0;
    string final_position = TGK_GRID_MAPPING_FINALIZATION_NO_POSITION;
    if(ArraySize(matched) > 0)
    {
      vwap = priced_volume / aggregate_volume;
      final_position = StringFormat("%I64d", position_identifier);
    }

    string finalization_payload = "";
    if(!BuildFinalizationPayload(
      request,
      order,
      ArraySize(matched),
      aggregate_volume,
      vwap,
      final_position,
      now,
      finalization_payload))
      return FailRecovery(outcome);

    if(!AppendAndApply(
      journal,
      reducer,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      finalization_payload))
      return FailRecovery(outcome);

    ClearQueue(true);
    m_recovery_needed = false;
    outcome.finalized = true;
    outcome.no_fill = ArraySize(matched) == 0;
    outcome.result = outcome.no_fill
                     ? TGK_GRID_DEAL_CYCLE_NO_FILL_RESOLVED
                     : TGK_GRID_DEAL_CYCLE_FINALIZED;
    return true;
  }
};

// Production read-only History port. It is instantiated by the EA only and
// never sends, modifies or closes a trade.
class CTGKGridDealHistoryMT5Port : public ITGKGridDealHistoryPort
{
public:
  virtual bool ReadOrder(string order_ticket, STGKGridHistoryOrder &order)
  {
    order.order_ticket = "";
    order.symbol = "";
    order.magic_number = 0;
    order.order_type = -1;
    order.setup_time = 0;
    order.position_identifier = 0;
    order.requested_volume = 0.0;
    order.state = -1;

    long parsed_ticket = (long)StringToInteger(order_ticket);
    ulong ticket = (ulong)parsed_ticket;
    if(parsed_ticket <= 0 ||
       StringFormat("%I64d", parsed_ticket) != order_ticket)
      return false;

    // An active Order is not necessarily available through HistoryOrderSelect.
    // Check the live order pool first so PLACED/PARTIAL Orders remain pending
    // rather than being counted as three failed History acquisitions.
    bool active_order = OrderSelect(ticket);
    if(!active_order && !HistoryOrderSelect(ticket))
      return false;

    string symbol = "";
    long magic_number = 0;
    long order_type = -1;
    long setup_time = 0;
    long position_identifier = 0;
    long state = -1;
    double requested_volume = 0.0;
    bool properties_read = false;

    if(active_order)
    {
      properties_read =
        OrderGetString(ORDER_SYMBOL, symbol) &&
        OrderGetInteger(ORDER_MAGIC, magic_number) &&
        OrderGetInteger(ORDER_TYPE, order_type) &&
        OrderGetInteger(ORDER_TIME_SETUP, setup_time) &&
        OrderGetInteger(ORDER_POSITION_ID, position_identifier) &&
        OrderGetDouble(ORDER_VOLUME_INITIAL, requested_volume) &&
        OrderGetInteger(ORDER_STATE, state);
    }
    else
    {
      // Use the bool-returning History property overloads. A default zero
      // value is not accepted as proof that a required property was read.
      properties_read =
        HistoryOrderGetString(ticket, ORDER_SYMBOL, symbol) &&
        HistoryOrderGetInteger(ticket, ORDER_MAGIC, magic_number) &&
        HistoryOrderGetInteger(ticket, ORDER_TYPE, order_type) &&
        HistoryOrderGetInteger(ticket, ORDER_TIME_SETUP, setup_time) &&
        HistoryOrderGetInteger(ticket, ORDER_POSITION_ID, position_identifier) &&
        HistoryOrderGetDouble(ticket, ORDER_VOLUME_INITIAL, requested_volume) &&
        HistoryOrderGetInteger(ticket, ORDER_STATE, state);
    }

    if(!properties_read)
      return false;

    order.order_ticket = order_ticket;
    order.symbol = symbol;
    order.magic_number = magic_number;
    order.order_type = order_type;
    order.setup_time = (datetime)setup_time;
    order.position_identifier = position_identifier;
    order.requested_volume = requested_volume;
    order.state = state;

    return order.symbol != "" &&
           order.setup_time > 0 &&
           order.requested_volume > 0.0 &&
           order.state >= ORDER_STATE_STARTED &&
           order.state <= ORDER_STATE_REQUEST_CANCEL;
  }

  virtual bool ReadDealOrderTicket(
    string deal_ticket,
    string &order_ticket)
  {
    order_ticket = "";
    long parsed_ticket = (long)StringToInteger(deal_ticket);
    ulong ticket = (ulong)parsed_ticket;
    if(parsed_ticket <= 0 ||
       StringFormat("%I64d", parsed_ticket) != deal_ticket ||
       !HistoryDealSelect(ticket))
      return false;

    long order = 0;
    if(!HistoryDealGetInteger(ticket, DEAL_ORDER, order) ||
       order <= 0)
      return false;

    order_ticket = StringFormat("%I64d", order);
    return true;
  }

  virtual bool SelectDealWindow(datetime from, datetime to)
  {
    return HistorySelect(from, to);
  }

  virtual int DealsTotal()
  {
    return HistoryDealsTotal();
  }

  virtual bool ReadDealAt(
    int index,
    string expected_order_ticket,
    STGKGridHistoryDeal &deal)
  {
    deal.deal_ticket = "";
    deal.order_ticket = "";
    deal.symbol = "";
    deal.magic_number = 0;
    deal.entry_type = -1;
    deal.deal_type = -1;
    deal.position_identifier = 0;
    deal.volume = 0.0;
    deal.price = 0.0;
    deal.time = 0;
    deal.time_ms = 0;

    ulong ticket = HistoryDealGetTicket(index);
    if(ticket == 0)
      return false;

    long order_ticket = 0;
    if(!HistoryDealGetInteger(ticket, DEAL_ORDER, order_ticket))
      return false;

    if(order_ticket < 0)
      return false;

    deal.deal_ticket = StringFormat("%I64u", ticket);
    deal.order_ticket = order_ticket > 0
                        ? StringFormat("%I64d", order_ticket)
                        : "0";

    // Nonmatching account Deals (including balance/commission records with
    // DEAL_ORDER=0) need no trade-specific properties. A successful
    // DEAL_ORDER read is enough to exclude them from this exact Order scan.
    if(order_ticket <= 0 ||
       deal.order_ticket != expected_order_ticket)
      return HistoryDealGetTicket(index) == ticket;

    long magic_number = 0;
    long entry_type = -1;
    long deal_type = -1;
    long position_identifier = 0;
    long deal_time = 0;
    long deal_time_ms = 0;
    string symbol = "";
    double volume = 0.0;
    double price = 0.0;

    // Required properties for a matching Deal use bool-returning overloads.
    // A failed getter makes the exact-order History acquisition incomplete.
    if(!HistoryDealGetString(ticket, DEAL_SYMBOL, symbol) ||
       !HistoryDealGetInteger(ticket, DEAL_MAGIC, magic_number) ||
       !HistoryDealGetInteger(ticket, DEAL_ENTRY, entry_type) ||
       !HistoryDealGetInteger(ticket, DEAL_TYPE, deal_type) ||
       !HistoryDealGetInteger(ticket, DEAL_POSITION_ID, position_identifier) ||
       !HistoryDealGetDouble(ticket, DEAL_VOLUME, volume) ||
       !HistoryDealGetDouble(ticket, DEAL_PRICE, price) ||
       !HistoryDealGetInteger(ticket, DEAL_TIME, deal_time) ||
       !HistoryDealGetInteger(ticket, DEAL_TIME_MSC, deal_time_ms))
      return false;

    if(HistoryDealGetTicket(index) != ticket)
      return false;

    deal.symbol = symbol;
    deal.magic_number = magic_number;
    deal.entry_type = entry_type;
    deal.deal_type = deal_type;
    deal.position_identifier = position_identifier;
    deal.volume = volume;
    deal.price = price;
    deal.time = (datetime)deal_time;
    deal.time_ms = deal_time_ms;
    return true;
  }

  virtual datetime ServerTime()
  {
    return TimeTradeServer();
  }
};

// Journal port bound to the EA's single canonical SnapshotStorage instance, so
// the correlator never opens a second, divergent journal writer.
class CTGKGridDealJournalPort : public ITGKGridDealJournalPort
{
private:
  CTGKGridEntryMappingSnapshotStorage *m_storage;

public:
  CTGKGridDealJournalPort()
  {
    m_storage = NULL;
  }

  bool Bind(CTGKGridEntryMappingSnapshotStorage &storage)
  {
    m_storage = GetPointer(storage);
    return m_storage != NULL;
  }

  bool IsBound()
  {
    return m_storage != NULL;
  }

  virtual bool NextSequence(long &next_sequence)
  {
    next_sequence = 0;
    return m_storage != NULL &&
           m_storage.NextSequence(next_sequence);
  }

  virtual bool AppendRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    const string payload)
  {
    return m_storage != NULL &&
           m_storage.Append(record_type, payload);
  }
};

#endif
