#property strict
#property version "1.00"
#property description "WP-06B Trade Event Intake & Entry Deal Correlation tests; no trading."

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridEntryDealCorrelation.mqh>
#include <BotTrade/Grid/GridEntryMappingStorage.mqh>

CTGKTestRunner Tests;

// Fixed test clock: no dependency on the machine clock or market data.
#define UT_NOW_SECONDS 1700001000
#define UT_SETUP_SECONDS 1700000000
#define UT_REQUEST_TIME_MS 1700000000000
#define UT_INSTANCE "UT-DEAL-INSTANCE"
#define UT_SYMBOL "XAUUSD"
#define UT_MAGIC 710001

void AddRecord(
  STGKGridMappingJournalRecord &records[],
  long sequence,
  ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
  string payload)
{
  int index = ArraySize(records);
  ArrayResize(records, index + 1);
  records[index].sequence = sequence;
  records[index].record_type = record_type;
  records[index].payload = payload;
}

class CFakeDealHistory : public ITGKGridDealHistoryPort
{
public:
  STGKGridHistoryOrder m_order;
  STGKGridHistoryOrder m_extra_orders[];
  STGKGridHistoryDeal m_deals[];
  datetime m_now;
  bool m_fail_order;
  bool m_fail_select;
  int m_fail_deal_index;
  datetime m_selected_from;
  datetime m_selected_to;

  CFakeDealHistory()
  {
    m_now = (datetime)UT_NOW_SECONDS;
    m_fail_order = false;
    m_fail_select = false;
    m_fail_deal_index = -1;
    m_selected_from = 0;
    m_selected_to = 0;
    ClearOrder();
  }

  void ClearOrder()
  {
    m_order.order_ticket = "";
    m_order.symbol = "";
    m_order.magic_number = 0;
    m_order.order_type = -1;
    m_order.setup_time = 0;
    m_order.position_identifier = 0;
    m_order.requested_volume = 0.0;
    m_order.state = -1;
    ArrayResize(m_deals, 0);
  }

  void AddOrder(string order_ticket, double volume, long state)
  {
    m_order.order_ticket = order_ticket;
    m_order.symbol = UT_SYMBOL;
    m_order.magic_number = UT_MAGIC;
    m_order.order_type = ORDER_TYPE_BUY;
    m_order.setup_time = (datetime)UT_SETUP_SECONDS;
    m_order.position_identifier = 0;
    m_order.requested_volume = volume;
    m_order.state = state;
  }

  void AddExtraOrder(
    string order_ticket,
    double volume,
    long state,
    string symbol = UT_SYMBOL,
    long magic_number = UT_MAGIC)
  {
    int index = ArraySize(m_extra_orders);
    if(ArrayResize(m_extra_orders, index + 1) != index + 1)
      return;
    m_extra_orders[index].order_ticket = order_ticket;
    m_extra_orders[index].symbol = symbol;
    m_extra_orders[index].magic_number = magic_number;
    m_extra_orders[index].order_type = ORDER_TYPE_BUY;
    m_extra_orders[index].setup_time = (datetime)UT_SETUP_SECONDS;
    m_extra_orders[index].position_identifier = 0;
    m_extra_orders[index].requested_volume = volume;
    m_extra_orders[index].state = state;
  }

  void AddDeal(
    string deal_ticket,
    string order_ticket,
    long position_identifier,
    double volume,
    double price,
    long time_ms)
  {
    int index = ArraySize(m_deals);
    ArrayResize(m_deals, index + 1);
    m_deals[index].deal_ticket = deal_ticket;
    m_deals[index].order_ticket = order_ticket;
    m_deals[index].symbol = UT_SYMBOL;
    m_deals[index].magic_number = UT_MAGIC;
    m_deals[index].entry_type = DEAL_ENTRY_IN;
    m_deals[index].deal_type = DEAL_TYPE_BUY;
    m_deals[index].position_identifier = position_identifier;
    if(m_deals[index].order_ticket == m_order.order_ticket &&
       m_order.position_identifier == 0)
      m_order.position_identifier = position_identifier;
    for(int order_index = 0;
        order_index < ArraySize(m_extra_orders);
        order_index++)
    {
      if(m_deals[index].order_ticket ==
           m_extra_orders[order_index].order_ticket &&
         m_extra_orders[order_index].position_identifier == 0)
        m_extra_orders[order_index].position_identifier = position_identifier;
    }
    m_deals[index].volume = volume;
    m_deals[index].price = price;
    m_deals[index].time = (datetime)UT_SETUP_SECONDS;
    m_deals[index].time_ms = time_ms;
  }

  virtual bool ReadOrder(string order_ticket, STGKGridHistoryOrder &order)
  {
    order = m_order;
    if(m_fail_order)
      return false;
    if(order_ticket == m_order.order_ticket)
      return true;
    for(int index = 0; index < ArraySize(m_extra_orders); index++)
    {
      if(order_ticket == m_extra_orders[index].order_ticket)
      {
        order = m_extra_orders[index];
        return true;
      }
    }
    return false;
  }

  virtual bool ReadDealOrderTicket(
    string deal_ticket,
    string &order_ticket)
  {
    order_ticket = "";
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].deal_ticket != deal_ticket)
        continue;
      order_ticket = m_deals[i].order_ticket;
      long parsed_order_ticket = (long)StringToInteger(order_ticket);
      return parsed_order_ticket > 0 &&
             StringFormat("%I64d", parsed_order_ticket) == order_ticket;
    }
    return false;
  }

  virtual bool SelectDealWindow(datetime from, datetime to)
  {
    m_selected_from = from;
    m_selected_to = to;
    return !m_fail_select;
  }

  virtual int DealsTotal()
  {
    return ArraySize(m_deals);
  }

  virtual bool ReadDealAt(
    int index,
    string expected_order_ticket,
    STGKGridHistoryDeal &deal)
  {
    STGKGridHistoryDeal cleared;
    deal = cleared;
    if(m_fail_deal_index == index ||
       index < 0 ||
       index >= ArraySize(m_deals))
      return false;
    deal = m_deals[index];
    if(deal.order_ticket != expected_order_ticket)
    {
      deal.symbol = "";
      deal.magic_number = 0;
      deal.entry_type = -1;
      deal.deal_type = -1;
      deal.position_identifier = 0;
      deal.volume = 0.0;
      deal.price = 0.0;
      deal.time = 0;
      deal.time_ms = 0;
    }
    return true;
  }

  virtual datetime ServerTime()
  {
    return m_now;
  }
};

class CFakeDealJournal : public ITGKGridDealJournalPort
{
public:
  STGKGridMappingJournalRecord m_records[];
  long m_next_sequence;
  bool m_fail_append;

  CFakeDealJournal()
  {
    m_next_sequence = 1;
    m_fail_append = false;
  }

  void Sync(long next_sequence)
  {
    m_next_sequence = next_sequence;
  }

  virtual bool NextSequence(long &next_sequence)
  {
    next_sequence = m_next_sequence;
    return true;
  }

  virtual bool AppendRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    const string payload)
  {
    if(m_fail_append)
      return false;

    int index = ArraySize(m_records);
    ArrayResize(m_records, index + 1);
    m_records[index].sequence = m_next_sequence;
    m_records[index].record_type = record_type;
    m_records[index].payload = payload;
    m_next_sequence++;
    return true;
  }
};

bool PrepareNormalRequest(
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string order_ticket,
  double volume,
  int level_count = 201)
{
  if(!reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE))
    return false;

  STGKGridMappingJournalRecord records[];
  AddRecord(
    records,
    1,
    TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
    StringFormat(
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|%d",
      level_count));
  AddRecord(
    records,
    2,
    TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
    "v1|LEVEL_STATE|1|1|READY");
  AddRecord(
    records,
    3,
    TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
    StringFormat(
      "v3|ENTRY_INTENT|%s|%s|%I64d|BUY|LEVEL|1|%s|1|%s|ENTRY|%I64d",
      request_id,
      UT_SYMBOL,
      UT_MAGIC,
      DoubleToString(volume, 2),
      UT_INSTANCE,
      (long)UT_REQUEST_TIME_MS));
  AddRecord(
    records,
    4,
    TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
    StringFormat("v1|%s|DONE|%s|0", request_id, order_ticket));
  return reducer.Replay(records, ArraySize(records));
}

bool PrepareInitialRequest(
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string order_ticket)
{
  if(!reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE))
    return false;

  STGKGridMappingJournalRecord records[];
  AddRecord(
    records,
    1,
    TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
    StringFormat(
      "v3|ENTRY_INTENT|%s|%s|%I64d|BUY|ANCHOR|-1|0.01|0|%s|INITIAL_ENTRY|%I64d",
      request_id,
      UT_SYMBOL,
      UT_MAGIC,
      UT_INSTANCE,
      (long)UT_REQUEST_TIME_MS));
  AddRecord(
    records,
    2,
    TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
    StringFormat("v1|%s|DONE|%s|0", request_id, order_ticket));
  return reducer.Replay(records, ArraySize(records));
}

bool AppendNormalRequest(
  CTGKGridEntryMappingReducer &reducer,
  string request_id,
  string order_ticket,
  double volume,
  bool include_execution_result)
{
  if(!reducer.ApplyCommittedRecord(
       TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
       "v1|LEVEL_STATE|1|2|READY"))
    return false;
  string intent_payload = StringFormat(
    "v3|ENTRY_INTENT|%s|%s|%I64d|BUY|LEVEL|2|%s|1|%s|ENTRY|%I64d",
    request_id,
    UT_SYMBOL,
    UT_MAGIC,
    DoubleToString(volume, 2),
    UT_INSTANCE,
    (long)UT_REQUEST_TIME_MS);
  if(!reducer.ApplyCommittedRecord(
       TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
       intent_payload))
    return false;
  if(!include_execution_result)
    return true;
  return reducer.ApplyCommittedRecord(
    TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
    StringFormat("v1|%s|DONE|%s|0", request_id, order_ticket));
}

bool RunSerializedCycle(
  CTGKGridEntryDealCorrelator &correlator,
  CTGKGridEntryMappingReducer &reducer,
  CFakeDealHistory &history,
  CFakeDealJournal &journal,
  STGKGridDealCycleOutcome &outcome);

bool PrepareMappedOrderFixture(
  CTGKGridEntryMappingReducer &reducer,
  CFakeDealHistory &history,
  CFakeDealJournal &journal,
  CTGKGridEntryDealCorrelator &correlator,
  string request_id,
  string order_ticket,
  string deal_ticket,
  string late_deal_ticket)
{
  STGKGridDealCycleOutcome outcome;
  if(!PrepareNormalRequest(
       reducer,
       request_id,
       order_ticket,
       0.10,
       201))
    return false;
  history.AddOrder(order_ticket, 0.10, ORDER_STATE_FILLED);
  history.AddDeal(
    deal_ticket,
    order_ticket,
    3000041,
    0.10,
    4001.0,
    1700000000000);
  if(!correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC) ||
     !RunSerializedCycle(
       correlator,
       reducer,
       history,
       journal,
       outcome))
    return false;

  string mapping_payload = StringFormat(
    "v1|%s|%s|710001|LEVEL|1|3000041|4000041|0.10|1|UT-DEAL-INSTANCE",
    request_id,
    UT_SYMBOL);
  if(!reducer.ApplyCommittedRecord(
       TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
       mapping_payload))
    return false;

  history.AddDeal(
    late_deal_ticket,
    order_ticket,
    3000041,
    0.01,
    4002.0,
    1700000000001);
  return true;
}

bool RunSerializedCycle(
  CTGKGridEntryDealCorrelator &correlator,
  CTGKGridEntryMappingReducer &reducer,
  CFakeDealHistory &history,
  CFakeDealJournal &journal,
  STGKGridDealCycleOutcome &outcome)
{
  journal.Sync(reducer.LastSequence() + 1);
  return correlator.ProcessCycle(reducer, history, journal, outcome);
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid Entry Deal Correlation");

  // B-01
  Tests.BeginTest("B-01 valid Entry Deal correlates through the exact Order Ticket");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    Tests.AssertTrue(
      "prepare request",
      PrepareNormalRequest(reducer, "REQ-B01", "1000001", 0.10));
    Tests.AssertTrue(
      "initialize correlator",
      correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC));
    history.AddOrder("1000001", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000001", "1000001", 3000001, 0.10, 4000.0, 1700000000000);

    Tests.AssertTrue("enqueue Deal Ticket", correlator.EnqueueDeal(2000001));
    Tests.AssertTrue(
      "cycle completes",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt(
      "cycle result finalized",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_FINALIZED);
    Tests.AssertEqualInt("one durable Deal", reducer.DealCount(), 1);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    Tests.AssertTrue(
      "completed fill projection is available",
      reducer.TryGetCompletedFillProjection(has_projection, projection));
    Tests.AssertTrue("projection exists", has_projection);
    Tests.AssertEqualInt("projection Deal count", projection.deal_count, 1);
    Tests.AssertEqualDouble(
      "projection aggregate volume",
      projection.aggregate_volume,
      0.10);
    Tests.AssertEqualDouble("projection fill price", projection.fill_price, 4000.0);
    Tests.AssertEqualString(
      "projection exact Order Ticket",
      projection.order_ticket,
      "1000001");
    Tests.AssertEqualString(
      "projection Position Identifier",
      projection.position_identifier,
      "3000001");
  }
  Tests.EndTest();

  // B-02
  Tests.BeginTest("B-02 multiple partial Deals under one Position Identifier aggregate and VWAP");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    Tests.AssertTrue(
      "prepare request",
      PrepareNormalRequest(reducer, "REQ-B02", "1000002", 0.10));
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000002", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000002", "1000002", 3000002, 0.03, 4000.0, 1700000000000);
    history.AddDeal("2000003", "1000002", 3000002, 0.03, 4010.0, 1700000000001);
    history.AddDeal("2000004", "1000002", 3000002, 0.04, 4020.0, 1700000000002);

    correlator.EnqueueDeal(2000002);
    Tests.AssertTrue(
      "cycle processes partial Deals",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("three Deals retained", reducer.DealCount(), 3);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("fill finalized", has_projection && projection.finalized);
    Tests.AssertEqualInt("aggregate Deal count", projection.deal_count, 3);
    Tests.AssertEqualDouble(
      "aggregate volume equals requested volume",
      projection.aggregate_volume,
      0.10);
    Tests.AssertEqualDouble(
      "volume-weighted fill price",
      projection.fill_price,
      4011.0,
      0.000001);
  }
  Tests.EndTest();

  // B-03
  Tests.BeginTest("B-03 duplicate Deal evidence is a no-op; changed evidence is a conflict");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B03", "1000003", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000003", 0.10, ORDER_STATE_PARTIAL);
    history.AddDeal("2000005", "1000003", 3000005, 0.05, 4000.0, 1700000000000);

    correlator.EnqueueDeal(2000005);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertEqualInt("first observation persisted once", reducer.DealCount(), 1);
    Tests.AssertFalse("active Order is not finalized", outcome.finalized);

    correlator.EnqueueDeal(2000005);
    Tests.AssertTrue(
      "identical duplicate cycle succeeds",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("no double count", reducer.DealCount(), 1);

    history.m_deals[0].volume = 0.06;
    correlator.EnqueueDeal(2000005);
    Tests.AssertFalse(
      "changed evidence fails closed",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertTrue("correlator enters Recovery Error", correlator.HasRecoveryError());
    Tests.AssertEqualInt("conflicting Deal is not double counted", reducer.DealCount(), 1);
  }
  Tests.EndTest();

  // B-04
  Tests.BeginTest("B-04 queue capacity and bounded 32-record pagination");
  {
    CTGKGridEntryDealCorrelator correlator;
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    bool overflow_signal = false;
    for(int i = 1; i <= 128; i++)
      correlator.EnqueueDeal((ulong)(5000000 + i));
    overflow_signal = correlator.EnqueueDeal((ulong)5999999);
    Tests.AssertTrue("129th Deal is retained in bounded overflow buffer", overflow_signal);
    Tests.AssertTrue("queue overflow sets recovery-needed", correlator.NeedsRecovery());
    Tests.AssertTrue("overflow is explicit", correlator.OverflowDetected());
    Tests.AssertEqualInt("bounded primary queue capacity", correlator.QueueCount(), 128);
    Tests.AssertEqualInt("bounded overflow buffer retains 129th Deal", correlator.OverflowQueueCount(), 1);

    // With no unresolved Request, the retained overflow event must still be
    // resolved by exact DEAL_ORDER and checked against finalized Deal evidence.
    // An unseen late Deal for a mapped Order must fail closed.
    CTGKGridEntryMappingReducer mapped_reducer;
    CFakeDealHistory mapped_history;
    CFakeDealJournal mapped_journal;
    CTGKGridEntryDealCorrelator mapped_correlator;
    STGKGridDealCycleOutcome mapped_outcome;
    PrepareNormalRequest(
      mapped_reducer,
      "REQ-B04-MAPPED",
      "1000041",
      0.10);
    mapped_history.AddOrder(
      "1000041",
      0.10,
      ORDER_STATE_FILLED);
    mapped_history.AddDeal(
      "2000041",
      "1000041",
      3000041,
      0.10,
      4001.0,
      1700000000000);
    mapped_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    Tests.AssertTrue(
      "mapped fixture finalizes its original Deal",
      RunSerializedCycle(
        mapped_correlator,
        mapped_reducer,
        mapped_history,
        mapped_journal,
        mapped_outcome));
    Tests.AssertTrue(
      "mapped fixture commits Position Mapping",
      mapped_reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        "v1|REQ-B04-MAPPED|XAUUSD|710001|LEVEL|1|3000041|4000041|0.10|1|UT-DEAL-INSTANCE"));
    mapped_history.AddDeal(
      "2000042",
      "1000041",
      3000041,
      0.01,
      4002.0,
      1700000000001);

    CTGKGridEntryDealCorrelator no_request_overflow;
    no_request_overflow.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    for(int i = 0; i < 128; i++)
      no_request_overflow.EnqueueDeal(2000041, 1000041);
    Tests.AssertTrue(
      "late mapped Deal callback is retained as the 129th event",
      no_request_overflow.EnqueueDeal(2000042, 1000041));
    Tests.AssertTrue(
      "overflow without unresolved Request is processed as Recovery Error",
      !RunSerializedCycle(
        no_request_overflow,
        mapped_reducer,
        mapped_history,
        mapped_journal,
        mapped_outcome));
    Tests.AssertTrue(
      "no-request overflow enters Recovery Error",
      no_request_overflow.HasRecoveryError());
    Tests.AssertTrue(
      "overflow signal remains set until explicit recovery",
      no_request_overflow.OverflowDetected());
    Tests.AssertTrue(
      "recovery-needed remains set after fail-closed outcome",
      no_request_overflow.NeedsRecovery());
    Tests.AssertEqualInt(
      "retained primary queue is not silently cleared",
      no_request_overflow.QueueCount(),
      128);
    Tests.AssertEqualInt(
      "retained overflow event is not silently cleared",
      no_request_overflow.OverflowQueueCount(),
      1);
    Tests.AssertEqualInt(
      "no-request overflow reports Recovery Error",
      (int)mapped_outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_RECOVERY_ERROR);

    // B-34
    // When a Request is unresolved, exact-Order History fallback can recover
    // all 129 Deals, including the callback rejected by the full queue.
    CTGKGridEntryMappingReducer overflow_request_reducer;
    CFakeDealHistory overflow_request_history;
    CFakeDealJournal overflow_request_journal;
    CTGKGridEntryDealCorrelator overflow_request_correlator;
    STGKGridDealCycleOutcome overflow_request_outcome;
    overflow_request_outcome.result = TGK_GRID_DEAL_CYCLE_NO_WORK;
    overflow_request_outcome.new_deals = 0;
    overflow_request_outcome.acquisition_attempts = 0;
    overflow_request_outcome.finalized = false;
    overflow_request_outcome.no_fill = false;
    overflow_request_outcome.bounded_work_exceeded = false;
    overflow_request_outcome.recovery_error = false;
    PrepareNormalRequest(
      overflow_request_reducer,
      "REQ-B04-OVERFLOW",
      "1000042",
      1.29);
    overflow_request_history.AddOrder(
      "1000042",
      1.29,
      ORDER_STATE_FILLED);
    overflow_request_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    for(int i = 0; i < 129; i++)
    {
      ulong ticket = (ulong)(7000000 + i);
      overflow_request_history.AddDeal(
        StringFormat("%I64u", ticket),
        "1000042",
        3000042,
        0.01,
        4000.0 + i,
        1700000000000 + i);
      if(i < 128)
        overflow_request_correlator.EnqueueDeal(ticket, 1000042);
    }
    Tests.AssertTrue(
      "unresolved Request's 129th callback is retained by overflow buffer",
      overflow_request_correlator.EnqueueDeal(7000128, 1000042));
    Tests.AssertEqualInt(
      "unresolved Request overflow retains one secondary event",
      overflow_request_correlator.OverflowQueueCount(),
      1);
    Tests.AssertTrue(
      "unresolved Request overflow enters bounded History recovery",
      overflow_request_correlator.OverflowDetected());
    for(int cycle = 0; cycle < 5; cycle++)
    {
      Tests.AssertTrue(
        "overflow recovery cycle completes without Recovery Error",
        RunSerializedCycle(
          overflow_request_correlator,
          overflow_request_reducer,
          overflow_request_history,
          overflow_request_journal,
          overflow_request_outcome));
    }
    Tests.AssertTrue(
      "exact-order fallback finalizes the complete 129-Deal set",
      overflow_request_outcome.finalized);
    Tests.AssertEqualInt(
      "all 129 Deals including the dropped callback are persisted",
      overflow_request_reducer.DealCount(),
      129);
    Tests.AssertFalse(
      "successfully recovered overflow signal is cleared",
      overflow_request_correlator.OverflowDetected());
    Tests.AssertFalse(
      "successfully recovered overflow no longer needs recovery",
      overflow_request_correlator.NeedsRecovery());
    Tests.AssertEqualInt(
      "successful finalization clears the primary queue",
      overflow_request_correlator.QueueCount(),
      0);
    Tests.AssertEqualInt(
      "successful finalization clears the overflow evidence buffer",
      overflow_request_correlator.OverflowQueueCount(),
      0);

    // B-31
    // Mixed-order overflow: a newer accepted Request must not hide a late
    // Deal callback belonging to a different, already mapped Order.
    CTGKGridEntryMappingReducer mixed_reducer;
    CFakeDealHistory mixed_history;
    CFakeDealJournal mixed_journal;
    CTGKGridEntryDealCorrelator mixed_correlator;
    STGKGridDealCycleOutcome mixed_outcome;
    Tests.AssertTrue(
      "mixed-order fixture creates a finalized mapped older Order",
      PrepareMappedOrderFixture(
        mixed_reducer,
        mixed_history,
        mixed_journal,
        mixed_correlator,
        "REQ-B04-OLD-MIXED",
        "1000044",
        "2000044",
        "2000045"));
    Tests.AssertTrue(
      "mixed-order fixture appends a newer accepted Request",
      AppendNormalRequest(
        mixed_reducer,
        "REQ-B04-NEW-MIXED",
        "1000046",
        0.10,
        true));
    mixed_history.AddExtraOrder(
      "1000046",
      0.10,
      ORDER_STATE_PLACED);
    for(int i = 0; i < 128; i++)
    {
      ulong current_order_deal = (ulong)(9000000 + i);
      mixed_history.AddDeal(
        StringFormat("%I64u", current_order_deal),
        "1000046",
        3000046,
        0.001,
        4000.0 + i,
        1700000000000 + i);
      mixed_correlator.EnqueueDeal(current_order_deal, 1000046);
    }
    Tests.AssertTrue(
      "mixed-order late mapped callback is retained after primary queue fills",
      mixed_correlator.EnqueueDeal(2000045, 1000046));
    Tests.AssertTrue(
      "mixed-order overflow is detected",
      mixed_correlator.OverflowDetected());
    Tests.AssertTrue(
      "mixed-order overflow does not silently pass current Request scan",
      !RunSerializedCycle(
        mixed_correlator,
        mixed_reducer,
        mixed_history,
        mixed_journal,
        mixed_outcome));
    Tests.AssertTrue(
      "mixed-order unseen late Deal enters Recovery Error",
      mixed_correlator.HasRecoveryError());
    Tests.AssertTrue(
      "mixed-order overflow evidence remains retained",
      mixed_correlator.OverflowQueueCount() == 1);
    Tests.AssertTrue(
      "mixed-order recovery-needed flag remains set",
      mixed_correlator.NeedsRecovery());

    // B-32
    // An unresolved Request without an accepted execution result must still
    // validate retained late callbacks before it can clear the overflow.
    CTGKGridEntryMappingReducer no_result_reducer;
    CFakeDealHistory no_result_history;
    CFakeDealJournal no_result_journal;
    CTGKGridEntryDealCorrelator no_result_correlator;
    STGKGridDealCycleOutcome no_result_outcome;
    Tests.AssertTrue(
      "no-result fixture creates a finalized mapped older Order",
      PrepareMappedOrderFixture(
        no_result_reducer,
        no_result_history,
        no_result_journal,
        no_result_correlator,
        "REQ-B04-OLD-NORESULT",
        "1000047",
        "2000047",
        "2000048"));
    Tests.AssertTrue(
      "no-result fixture appends an unresolved Intent without execution result",
      AppendNormalRequest(
        no_result_reducer,
        "REQ-B04-NEW-NORESULT",
        "",
        0.10,
        false));
    no_result_history.AddExtraOrder(
      "1000049",
      0.10,
      ORDER_STATE_PLACED,
      "EURUSD",
      999999);
    for(int i = 0; i < 128; i++)
    {
      ulong foreign_deal_ticket = (ulong)(9100000 + i);
      no_result_history.AddDeal(
        StringFormat("%I64u", foreign_deal_ticket),
        "1000049",
        9000049,
        0.001,
        1.0 + i,
        1700000000000 + i);
      no_result_correlator.EnqueueDeal(foreign_deal_ticket, 1000049);
    }
    Tests.AssertTrue(
      "no-result late mapped callback is retained in overflow buffer",
      no_result_correlator.EnqueueDeal(2000048, 1000049));
    Tests.AssertTrue(
      "no-result overflow is processed as Recovery Error for unseen mapped Deal",
      !RunSerializedCycle(
        no_result_correlator,
        no_result_reducer,
        no_result_history,
        no_result_journal,
        no_result_outcome));
    Tests.AssertTrue(
      "no-result overflow cannot be cleared without accounting for late Deal",
      no_result_correlator.HasRecoveryError());
    Tests.AssertTrue(
      "no-result overflow signal remains set",
      no_result_correlator.OverflowDetected());
    Tests.AssertEqualInt(
      "no-result overflow evidence remains queued",
      no_result_correlator.OverflowQueueCount(),
      1);

    // B-33
    // If both fixed buffers fill, the next callback identity cannot be kept.
    // That condition is unrecoverable and must fail closed before queue clearing.
    CTGKGridEntryDealCorrelator saturated_correlator;
    CTGKGridEntryMappingReducer saturated_reducer;
    CFakeDealHistory saturated_history;
    CFakeDealJournal saturated_journal;
    STGKGridDealCycleOutcome saturated_outcome;
    saturated_correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    for(int i = 0; i < 128; i++)
      saturated_correlator.EnqueueDeal((ulong)(8000000 + i));
    for(int i = 0; i < 128; i++)
      saturated_correlator.EnqueueDeal((ulong)(8100000 + i));
    Tests.AssertFalse(
      "257th callback is refused after both fixed buffers fill",
      saturated_correlator.EnqueueDeal(8200000));
    Tests.AssertTrue(
      "buffer saturation is marked unrecoverable",
      saturated_correlator.OverflowUnrecoverable());
    Tests.AssertTrue(
      "buffer saturation enters Recovery Error",
      !RunSerializedCycle(
        saturated_correlator,
        saturated_reducer,
        saturated_history,
        saturated_journal,
        saturated_outcome));
    Tests.AssertTrue(
      "buffer saturation preserves Recovery Error",
      saturated_correlator.HasRecoveryError());
    Tests.AssertEqualInt(
      "saturated primary queue remains intact",
      saturated_correlator.QueueCount(),
      128);
    Tests.AssertEqualInt(
      "saturated overflow buffer remains intact",
      saturated_correlator.OverflowQueueCount(),
      128);

    CTGKGridEntryDealCorrelator pagination_correlator;
    pagination_correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);

    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    STGKGridDealCycleOutcome outcome;
    PrepareNormalRequest(reducer, "REQ-B04", "1000004", 0.10);
    history.AddOrder("1000004", 0.10, ORDER_STATE_FILLED);
    for(int i = 0; i < 40; i++)
    {
      history.AddDeal(
        StringFormat("%d", 6000000 + i),
        "1000004",
        3000004,
        0.0025,
        4000.0,
        1700000000000 + i);
    }

    Tests.AssertTrue(
      "first bounded cycle",
      RunSerializedCycle(pagination_correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt(
      "pagination stops after 32 new records",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_PAGINATE);
    Tests.AssertEqualInt("32 Deal evidence records persisted", reducer.DealCount(), 32);

    Tests.AssertTrue(
      "second bounded cycle completes",
      RunSerializedCycle(pagination_correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("all 40 Deals persisted", reducer.DealCount(), 40);
    Tests.AssertTrue("terminal complete scan finalizes", outcome.finalized);
  }
  Tests.EndTest();

  // B-05
  Tests.BeginTest("B-05 History acquisition failure is never evidence of no fill");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B05", "1000005", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000005", 0.10, ORDER_STATE_FILLED);
    history.m_fail_select = true;

    correlator.EnqueueDeal(2000006);
    Tests.AssertTrue(
      "incomplete acquisition does not abort the worker",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt(
      "cycle reports incomplete acquisition",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_INCOMPLETE);
    Tests.AssertTrue("Request remains unresolved", reducer.HasUnresolvedRequest());

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertFalse("no fill was inferred", has_projection);

    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertFalse(
      "third failed acquisition exhausts the retry budget",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertTrue("Retry exhaustion enters Recovery Error", correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-06
  Tests.BeginTest("B-06 wrong Symbol/Magic/direction/entry/price creates no Association");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B06", "1000006", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000006", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000007", "1000006", 3000007, 0.10, 4000.0, 1700000000000);
    history.m_deals[0].deal_type = DEAL_TYPE_SELL;

    correlator.EnqueueDeal(2000007);
    Tests.AssertFalse(
      "contradictory direction fails closed",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("no Association is stored", reducer.DealCount(), 0);
    Tests.AssertTrue("correlator enters Recovery Error", correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-07
  Tests.BeginTest("B-07 multiple Position Identifiers or overfill fail closed");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B07A", "1000007", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000007", 0.10, ORDER_STATE_PARTIAL);
    history.AddDeal("2000008", "1000007", 3000008, 0.05, 4000.0, 1700000000000);
    history.AddDeal("2000009", "1000007", 3000009, 0.05, 4000.0, 1700000000001);
    correlator.EnqueueDeal(2000008);
    Tests.AssertFalse(
      "second Position Identifier fails closed",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("no Association is stored", reducer.DealCount(), 0);

    CTGKGridEntryMappingReducer overfill_reducer;
    CFakeDealHistory overfill_history;
    CFakeDealJournal overfill_journal;
    CTGKGridEntryDealCorrelator overfill_correlator;
    PrepareNormalRequest(overfill_reducer, "REQ-B07B", "1000008", 0.10);
    overfill_correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    overfill_history.AddOrder("1000008", 0.10, ORDER_STATE_PARTIAL);
    overfill_history.AddDeal(
      "2000010",
      "1000008",
      3000010,
      0.11,
      4000.0,
      1700000000000);
    overfill_correlator.EnqueueDeal(2000010);
    Tests.AssertFalse(
      "aggregate overfill fails closed",
      RunSerializedCycle(
        overfill_correlator,
        overfill_reducer,
        overfill_history,
        overfill_journal,
        outcome));
    Tests.AssertEqualInt("overfill stores no Association", overfill_reducer.DealCount(), 0);
    Tests.AssertTrue(
      "overfill enters Recovery Error",
      overfill_correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-08 / B-21
  Tests.BeginTest("B-08/B-21 Mapping before finalization is rejected; handoff order is enforced");
  {
    STGKGridMappingJournalRecord base_records[];
    AddRecord(
      base_records,
      1,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|201");
    AddRecord(
      base_records,
      2,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|1|READY");
    AddRecord(
      base_records,
      3,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v3|ENTRY_INTENT|REQ-B08|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE|ENTRY|1700000000000");
    AddRecord(
      base_records,
      4,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B08|DONE|1000009|0");

    // Obtain the Deal and Finalization records from the production Correlator.
    // This avoids hand-authoring a Journal payload that can drift from the
    // canonical serializer while still testing full Journal Replay ordering.
    CTGKGridEntryMappingReducer live_reducer;
    Tests.AssertTrue(
      "prepare request",
      PrepareNormalRequest(live_reducer, "REQ-B08", "1000009", 0.10));

    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;
    Tests.AssertTrue(
      "initialize correlator",
      correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC));
    history.AddOrder("1000009", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000011", "1000009", 3000011, 0.10, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000011);
    Tests.AssertTrue(
      "production Deal set finalizes",
      RunSerializedCycle(correlator, live_reducer, history, journal, outcome));
    Tests.AssertTrue("terminal fill finalized", outcome.finalized);
    Tests.AssertEqualInt("two durable evidence records", ArraySize(journal.m_records), 2);

    STGKGridMappingJournalRecord records[];
    for(int i = 0; i < ArraySize(base_records); i++)
      AddRecord(
        records,
        base_records[i].sequence,
        base_records[i].record_type,
        base_records[i].payload);
    for(int i = 0; i < ArraySize(journal.m_records); i++)
      AddRecord(
        records,
        journal.m_records[i].sequence,
        journal.m_records[i].record_type,
        journal.m_records[i].payload);

    STGKGridMappingJournalRecord evidence_records[];
    for(int i = 0; i < 5; i++)
      AddRecord(
        evidence_records,
        records[i].sequence,
        records[i].record_type,
        records[i].payload);

    CTGKGridEntryMappingReducer evidence;
    evidence.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "configuration, Intent, accepted Order and Deal evidence replay",
      evidence.Replay(evidence_records, ArraySize(evidence_records)));

    STGKGridMappingJournalRecord premature_records[];
    for(int i = 0; i < 5; i++)
      AddRecord(
        premature_records,
        records[i].sequence,
        records[i].record_type,
        records[i].payload);
    AddRecord(
      premature_records,
      6,
      TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
      "v1|REQ-B08|XAUUSD|710001|LEVEL|1|3000011|4000011|0.10|1|UT-DEAL-INSTANCE");

    CTGKGridEntryMappingReducer premature;
    premature.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertFalse(
      "Mapping before durable finalization is rejected",
      premature.Replay(premature_records, ArraySize(premature_records)));
    Tests.AssertEqualInt("no Mapping is created", premature.PositionCount(), 0);

    CTGKGridEntryMappingReducer finalized;
    finalized.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "durable finalization applies before Mapping",
      finalized.Replay(records, ArraySize(records)));

    AddRecord(
      records,
      7,
      TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
      "v1|REQ-B08|XAUUSD|710001|LEVEL|1|3000011|4000011|0.10|1|UT-DEAL-INSTANCE");

    CTGKGridEntryMappingReducer ordered;
    ordered.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "finalized Deal set then stable Position Mapping is accepted",
      ordered.Replay(records, ArraySize(records)));
    Tests.AssertEqualInt("one mapping", ordered.PositionCount(), 1);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    Tests.AssertTrue(
      "projection query",
      ordered.TryGetCompletedFillProjection(has_projection, projection));
    Tests.AssertTrue("finalized projection is exposed", has_projection);
  }
  Tests.EndTest();

  // B-09
  Tests.BeginTest("B-09 versioned Deal evidence survives Snapshot persist/restore and replay");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B09", "1000010", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000010", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000012", "1000010", 3000012, 0.10, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000012);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    string snapshot_payload = "";
    Tests.AssertTrue("export Snapshot", reducer.ExportSnapshot(snapshot_payload));
    // WP-06D advanced the STATE writer to v6 (Anchor presence, committed Mode
    // Reset history and the pending reset target). Assert the current writer
    // constant so this stays correct when the version advances again.
    Tests.AssertTrue(
      "STATE payload uses the current writer version",
      StringFind(
        snapshot_payload,
        TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION + "|STATE|") == 0);

    CTGKGridEntryMappingReducer restored;
    restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "restore Snapshot",
      restored.RestoreSnapshot(snapshot_payload, reducer.LastSequence()));
    Tests.AssertEqualInt("Deal evidence retained", restored.DealCount(), 1);
    Tests.AssertEqualLong(
      "checkpoint sequence retained",
      restored.LastSequence(),
      reducer.LastSequence());

    string deal_payload =
      "v2|DEAL_ASSOCIATION|REQ-B09|1000010|2000012|3000012|XAUUSD|710001|IN|BUY|0.10|4000.0|1700000000000";
    Tests.AssertTrue(
      "identical replay is a no-op",
      restored.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
        deal_payload));

    string conflicting_payload =
      "v2|DEAL_ASSOCIATION|REQ-B09|1000010|2000012|3000012|XAUUSD|710001|IN|BUY|0.09|4000.0|1700000000000";
    Tests.AssertFalse(
      "conflicting replay fails closed",
      restored.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
        conflicting_payload));

    // Legacy Deal v1 evidence lacks Order Ticket and Price, so it can never
    // authorize a finalization.
    STGKGridMappingJournalRecord legacy_records[];
    AddRecord(
      legacy_records,
      1,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|201");
    AddRecord(
      legacy_records,
      2,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|1|READY");
    AddRecord(
      legacy_records,
      3,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v3|ENTRY_INTENT|REQ-B09L|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE|ENTRY|1700000000000");
    AddRecord(
      legacy_records,
      4,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B09L|DONE|1000011|0");
    AddRecord(
      legacy_records,
      5,
      TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
      "v1|REQ-B09L|2000013|3000013|0.10");
    AddRecord(
      legacy_records,
      6,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      "v1|ENTRY_ORDER_FINALIZED|REQ-B09L|1000011|FILLED|3000013|1|0.1|4000.0|FILLED|1700000000000");

    CTGKGridEntryMappingReducer legacy_reducer;
    legacy_reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertFalse(
      "legacy Deal v1 cannot be finalized",
      legacy_reducer.Replay(legacy_records, ArraySize(legacy_records)));
  }
  Tests.EndTest();

  // B-10
  Tests.BeginTest("B-10 accepted execution result without a positive Order Ticket fails closed");
  {
    STGKGridMappingJournalRecord records[];
    AddRecord(
      records,
      1,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|201");
    AddRecord(
      records,
      2,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|1|READY");
    AddRecord(
      records,
      3,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v3|ENTRY_INTENT|REQ-B10|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE|ENTRY|1700000000000");
    AddRecord(
      records,
      4,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B10|DONE|0|0");

    CTGKGridEntryMappingReducer reducer;
    reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertFalse(
      "accepted result with Order Ticket 0 is rejected",
      reducer.Replay(records, ArraySize(records)));
    Tests.AssertEqualInt(
      "Reducer enters RECOVERY_ERROR",
      (int)reducer.RecoveryStatus(),
      (int)TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR);
  }
  Tests.EndTest();

  // B-11
  Tests.BeginTest("B-11 active Order stays pending; terminal transition is found by timer poll");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B11", "1000012", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000012", 0.10, ORDER_STATE_PARTIAL);
    history.AddDeal("2000014", "1000012", 3000014, 0.05, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000014);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    Tests.AssertFalse("partial Order is not finalized", outcome.finalized);
    Tests.AssertTrue("Request remains unresolved", reducer.HasUnresolvedRequest());
    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertFalse("no finalized projection", has_projection);
    Tests.AssertEqualInt("provisional Deal evidence retained", reducer.DealCount(), 1);

    // The terminal transition can occur without another DEAL_ADD callback.
    // The serialized timer must continue polling this exact unresolved Order.
    history.m_order.state = ORDER_STATE_CANCELED;
    Tests.AssertTrue(
      "timer poll discovers terminal partial Order without another callback",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "terminal partial fill is finalized on the later poll",
      outcome.finalized);
    Tests.AssertEqualInt(
      "only the original Deal is retained",
      reducer.DealCount(),
      1);
  }
  Tests.EndTest();

  // B-12
  Tests.BeginTest("B-12 terminal FILLED Order finalizes only a complete consistent Deal set");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B12", "1000013", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000013", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000015", "1000013", 3000015, 0.04, 4000.0, 1700000000000);
    history.AddDeal("2000016", "1000013", 3000015, 0.06, 4000.0, 1700000000001);
    correlator.EnqueueDeal(2000015);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    Tests.AssertTrue("terminal complete scan finalizes", outcome.finalized);
    Tests.AssertFalse("fill is not a no-fill resolution", outcome.no_fill);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("finalized fill projection", has_projection && projection.finalized);
    Tests.AssertEqualInt("two Deals", projection.deal_count, 2);
  }
  Tests.EndTest();

  // B-13
  Tests.BeginTest("B-13 terminal CANCELED partial fill accepts one Identifier and exact volume");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B13", "1000014", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000014", 0.10, ORDER_STATE_CANCELED);
    history.AddDeal("2000017", "1000014", 3000017, 0.05, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000017);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    Tests.AssertTrue("canceled partial fill finalizes", outcome.finalized);
    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertFalse("partial fill is not a no-fill", projection.no_fill);
    Tests.AssertEqualDouble("actual filled volume", projection.aggregate_volume, 0.05);

    string mapping_payload =
      "v1|REQ-B13|XAUUSD|710001|LEVEL|1|3000017|4000017|0.05|1|UT-DEAL-INSTANCE";
    Tests.AssertTrue(
      "stable Position volume equal to aggregate is accepted",
      reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        mapping_payload));

    CTGKGridEntryMappingReducer mismatched;
    PrepareNormalRequest(mismatched, "REQ-B13M", "1000015", 0.10);
    CFakeDealHistory second_history;
    CFakeDealJournal second_journal;
    CTGKGridEntryDealCorrelator second_correlator;
    second_correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    second_history.AddOrder("1000015", 0.10, ORDER_STATE_CANCELED);
    second_history.AddDeal(
      "2000018",
      "1000015",
      3000018,
      0.05,
      4000.0,
      1700000000000);
    second_correlator.EnqueueDeal(2000018);
    RunSerializedCycle(
      second_correlator,
      mismatched,
      second_history,
      second_journal,
      outcome);
    Tests.AssertFalse(
      "Position volume different from aggregate is rejected",
      mismatched.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        "v1|REQ-B13M|XAUUSD|710001|LEVEL|1|3000018|4000018|0.06|1|UT-DEAL-INSTANCE"));
  }
  Tests.EndTest();

  // B-14
  Tests.BeginTest("B-14 terminal no-fill resolves only after a complete exact scan");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B14", "1000016", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000016", 0.10, ORDER_STATE_CANCELED);
    // No callback is required: the serialized timer poll must resolve a
    // terminal no-fill Order from a complete exact-order History scan.
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    Tests.AssertEqualInt(
      "no-fill resolution",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_NO_FILL_RESOLVED);
    Tests.AssertFalse("Request is cleared", reducer.HasUnresolvedRequest());
    Tests.AssertEqualInt(
      "normal no-fill target returns to READY",
      reducer.LevelStateAt(1),
      (int)TGK_GRID_LEVEL_READY);
    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("durable no-fill projection", has_projection && projection.no_fill);
    Tests.AssertEqualInt("zero Deals", projection.deal_count, 0);

    CTGKGridEntryMappingReducer incomplete;
    CFakeDealHistory incomplete_history;
    CFakeDealJournal incomplete_journal;
    CTGKGridEntryDealCorrelator incomplete_correlator;
    STGKGridDealCycleOutcome incomplete_outcome;
    PrepareNormalRequest(incomplete, "REQ-B14I", "1000017", 0.10);
    incomplete_correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    incomplete_history.AddOrder("1000017", 0.10, ORDER_STATE_CANCELED);
    incomplete_history.m_fail_select = true;
    incomplete_correlator.EnqueueDeal(2000020);
    RunSerializedCycle(
      incomplete_correlator,
      incomplete,
      incomplete_history,
      incomplete_journal,
      incomplete_outcome);
    Tests.AssertTrue(
      "incomplete History does not resolve a no-fill",
      incomplete.HasUnresolvedRequest());
    bool incomplete_has_projection = true;
    STGKGridCompletedFillProjection incomplete_projection;
    incomplete.TryGetCompletedFillProjection(
      incomplete_has_projection,
      incomplete_projection);
    Tests.AssertFalse("no no-fill marker", incomplete_has_projection);
  }
  Tests.EndTest();

  // B-15
  Tests.BeginTest("B-15 identical duplicates across callback/History/restore are no-ops");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B15", "1000018", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000018", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000021", "1000018", 3000021, 0.10, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000021);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertEqualInt("finalized once", reducer.DealCount(), 1);

    correlator.EnqueueDeal(2000021);
    Tests.AssertTrue(
      "duplicate callback after finalization",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertEqualInt("no double count", reducer.DealCount(), 1);

    string snapshot_payload = "";
    reducer.ExportSnapshot(snapshot_payload);
    CTGKGridEntryMappingReducer restored;
    restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "restore finalized evidence",
      restored.RestoreSnapshot(snapshot_payload, reducer.LastSequence()));

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    restored.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("restored projection", has_projection && projection.finalized);

    string changed =
      "v2|DEAL_ASSOCIATION|REQ-B15|1000018|2000021|3000021|XAUUSD|710001|IN|BUY|0.05|4000.0|1700000000000";
    Tests.AssertFalse(
      "changed evidence after restore is a conflict",
      restored.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION,
        changed));
  }
  Tests.EndTest();

  // B-16
  Tests.BeginTest("B-16 unseen Deal after finalization is a Recovery Error");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B16", "1000019", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000019", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000022", "1000019", 3000022, 0.10, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000022);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertTrue("first fill finalized", outcome.finalized);

    history.AddDeal("2000023", "1000019", 3000022, 0.01, 4000.0, 1700000000002);
    correlator.EnqueueDeal(2000023);
    Tests.AssertFalse(
      "unseen Deal after finalization fails closed",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertTrue("Recovery Error", correlator.HasRecoveryError());
    Tests.AssertEqualInt("known Deal set unchanged", reducer.DealCount(), 1);
  }
  Tests.EndTest();

  // B-17
  Tests.BeginTest("B-17 selected History above 256 records fails closed");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B17", "1000020", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000020", 0.10, ORDER_STATE_FILLED);
    for(int i = 0; i < 257; i++)
      history.AddDeal(
        StringFormat("%d", 7000000 + i),
        "9999999",
        3000099,
        0.01,
        4000.0,
        1700000000000);

    // Exercise the exact-order timer scan directly. A queued foreign Deal
    // would take the late-callback path before the selected-window cap check.
    Tests.AssertFalse(
      "bounded window fails closed instead of truncating",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertTrue(
      "bounded-work diagnostic is explicit",
      outcome.bounded_work_exceeded);
    Tests.AssertEqualInt("no evidence truncated into state", reducer.DealCount(), 0);
  }
  Tests.EndTest();

  // B-18
  Tests.BeginTest("B-18 failed reads count as acquisition attempts, not pagination");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B18", "1000021", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000021", 0.10, ORDER_STATE_FILLED);
    history.AddDeal("2000024", "1000021", 3000024, 0.10, 4000.0, 1700000000000);
    history.m_fail_deal_index = 0;

    correlator.EnqueueDeal(2000024);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertEqualInt("first failed acquisition", correlator.FailedAcquisitions(), 1);

    history.m_fail_deal_index = -1;
    history.m_fail_order = true;
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertEqualInt("second failed acquisition", correlator.FailedAcquisitions(), 2);

    history.m_fail_order = true;
    Tests.AssertFalse(
      "third failed acquisition exhausts the budget",
      RunSerializedCycle(correlator, reducer, history, journal, outcome));
    Tests.AssertTrue("Recovery Error after retry limit", correlator.HasRecoveryError());
    Tests.AssertEqualInt("no Deal persisted", reducer.DealCount(), 0);
  }
  Tests.EndTest();

  // B-19
  Tests.BeginTest("B-19 Snapshot v1/v2 and legacy Journal schema compatibility");
  {
    CTGKGridEntryMappingReducer reducer;
    reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    string v1_payload =
      "v1|STATE|XAUUSD|710001|UT-DEAL-INSTANCE|0|0|-|0|0|0|0|0|0|0|0|0|0";
    Tests.AssertTrue(
      "STATE v1 is readable",
      reducer.RestoreSnapshot(v1_payload, 0));

    string v2_payload =
      "v2|STATE|XAUUSD|710001|UT-DEAL-INSTANCE|0|0|-|0|0|0|0|0|0|0|0|0|0|0|0|-";
    CTGKGridEntryMappingReducer v2_reducer;
    v2_reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "STATE v2 is readable",
      v2_reducer.RestoreSnapshot(v2_payload, 0));

    string v3_payload =
      "v3|STATE|XAUUSD|710001|UT-DEAL-INSTANCE|0|0|-|0|0|0|0|0|0|0|0|0|0|0|0|-";
    CTGKGridEntryMappingReducer v3_reducer;
    v3_reducer.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "STATE v3 remains readable after STATE v4 introduction",
      v3_reducer.RestoreSnapshot(v3_payload, 0));

    // This focused case verifies that the current schema-4 Journal accepts
    // and replays the dedicated record type 7. Legacy schema readers remain
    // covered by the existing storage/bootstrap regression suites.
    CTGKGridEntryMappingStorage storage;
    string instance_id = StringFormat(
      "UT-B19-%I64d",
      (long)GetTickCount());
    Tests.AssertTrue(
      "initialize Journal storage",
      storage.Initialize(_Symbol, instance_id));
    storage.DeleteJournal();

    string payload = "v1|ENTRY_ORDER_FINALIZED|x|1|FILLED|2|1|0.1|4000.0|FILLED|1";
    Tests.AssertTrue(
      "current record schema accepts finalization record",
      storage.Append(TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED, payload));
    STGKGridMappingJournalRecord records[];
    int record_count = 0;
    long next_sequence = 0;
    Tests.AssertTrue(
      "current record schema replays finalization record",
      storage.Replay(records, record_count, next_sequence));
    Tests.AssertEqualInt("one record", record_count, 1);
    if(record_count == 1)
    {
      Tests.AssertEqualInt(
        "record type 7",
        (int)records[0].record_type,
        (int)TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED);
    }
    else
    {
      Tests.AssertTrue(
        "record type 7 requires exactly one replayed record",
        false);
    }
    storage.DeleteJournal();

    // WP-06D advances the standalone Journal record schema from 4 to 5 for the
    // Mode Reset records 10-12; schema 1-4 files remain readable.
    Tests.AssertEqualInt(
      "Journal record schema v5",
      TGK_GRID_ENTRY_MAPPING_SCHEMA_VERSION,
      5);
  }
  Tests.EndTest();

  // B-20
  Tests.BeginTest("B-20 typed INITIAL_ENTRY correlates without a normal Config Epoch");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    Tests.AssertTrue(
      "prepare initial request",
      PrepareInitialRequest(reducer, "REQ-B20", "1000022"));
    STGKGridPersistedConfigProjection config;
    Tests.AssertFalse(
      "no normal configuration was created",
      reducer.TryGetPersistedConfig(config));

    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000022", 0.01, ORDER_STATE_FILLED);
    history.AddDeal("2000025", "1000022", 3000025, 0.01, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000025);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("initial fill finalized", has_projection && projection.finalized);
    Tests.AssertEqualString(
      "typed INITIAL_ENTRY preserved",
      projection.request_type,
      "INITIAL_ENTRY");
    Tests.AssertEqualDouble("actual Deal price", projection.fill_price, 4000.0);
    Tests.AssertFalse(
      "no normal configuration was fabricated",
      reducer.TryGetPersistedConfig(config));

    string snapshot_payload = "";
    Tests.AssertTrue("export initial evidence", reducer.ExportSnapshot(snapshot_payload));
    CTGKGridEntryMappingReducer restored;
    restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "restore initial evidence",
      restored.RestoreSnapshot(snapshot_payload, reducer.LastSequence()));
    bool restored_has_projection = false;
    STGKGridCompletedFillProjection restored_projection;
    restored.TryGetCompletedFillProjection(
      restored_has_projection,
      restored_projection);
    Tests.AssertTrue(
      "initial projection survives restore",
      restored_has_projection && restored_projection.finalized);
  }
  Tests.EndTest();

  // B-21 handoff order
  Tests.BeginTest("B-21 finalized evidence precedes Position snapshot and Mapping");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(reducer, "REQ-B21", "1000023", 0.10);
    correlator.Initialize(UT_SYMBOL, UT_INSTANCE, UT_MAGIC);
    history.AddOrder("1000023", 0.10, ORDER_STATE_PARTIAL);
    history.AddDeal("2000026", "1000023", 3000026, 0.05, 4000.0, 1700000000000);
    correlator.EnqueueDeal(2000026);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);

    Tests.AssertFalse(
      "provisional evidence cannot Mapping",
      reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        "v1|REQ-B21|XAUUSD|710001|LEVEL|1|3000026|4000026|0.05|1|UT-DEAL-INSTANCE"));

    history.m_order.state = ORDER_STATE_CANCELED;
    correlator.EnqueueDeal(2000026);
    RunSerializedCycle(correlator, reducer, history, journal, outcome);
    Tests.AssertTrue("terminal evidence finalized", outcome.finalized);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    reducer.TryGetCompletedFillProjection(has_projection, projection);
    Tests.AssertTrue("finalized Deal set exposed", has_projection && projection.finalized);
    Tests.AssertEqualDouble(
      "finalized aggregate compared to Position snapshot",
      projection.aggregate_volume,
      0.05);

    Tests.AssertTrue(
      "exact aggregate Mapping is accepted after finalization",
      reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        "v1|REQ-B21|XAUUSD|710001|LEVEL|1|3000026|4000026|0.05|1|UT-DEAL-INSTANCE"));
    Tests.AssertEqualInt("Mapping committed", reducer.PositionCount(), 1);
  }
  Tests.EndTest();

  // B-22: startup / missed-callback fallback must not depend on a queued event.
  Tests.BeginTest("B-22 accepted Request is recovered when no Deal callback was queued");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      reducer,
      "REQ-B22",
      "1000024",
      0.10);
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000024",
      0.10,
      ORDER_STATE_FILLED);
    history.AddDeal(
      "2000027",
      "1000024",
      3000027,
      0.10,
      4000.0,
      1700000000000);

    Tests.AssertEqualInt(
      "no callback ticket was queued",
      correlator.QueueCount(),
      0);
    Tests.AssertTrue(
      "bounded startup scan recovers the fill",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "missed callback fill is finalized",
      outcome.finalized);
    Tests.AssertEqualInt(
      "one Deal persisted",
      reducer.DealCount(),
      1);
  }
  Tests.EndTest();

  // B-23: Initial no-fill is surfaced as typed evidence for WP-06C.
  Tests.BeginTest("B-23 INITIAL_ENTRY no-fill remains typed and does not create configuration");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareInitialRequest(
      reducer,
      "REQ-B23",
      "1000025");
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000025",
      0.01,
      ORDER_STATE_CANCELED);

    Tests.AssertTrue(
      "terminal no-fill is resolved without callback",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "no-fill outcome",
      outcome.no_fill);

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    Tests.AssertTrue(
      "typed no-fill projection is readable",
      reducer.TryGetCompletedFillProjection(
        has_projection,
        projection));
    Tests.AssertTrue(
      "INITIAL_ENTRY no-fill projection exists",
      has_projection && projection.no_fill);
    Tests.AssertEqualString(
      "Initial Intent type preserved",
      projection.request_type,
      "INITIAL_ENTRY");

    STGKGridPersistedConfigProjection config;
    Tests.AssertFalse(
      "no normal configuration or Anchor is fabricated",
      reducer.TryGetPersistedConfig(config));
  }
  Tests.EndTest();

  // B-24: terminal state and fill quantity must agree.
  Tests.BeginTest("B-24 terminal FILLED underfill and REJECTED positive fill fail closed");
  {
    CTGKGridEntryMappingReducer underfill;
    CFakeDealHistory underfill_history;
    CFakeDealJournal underfill_journal;
    CTGKGridEntryDealCorrelator underfill_correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      underfill,
      "REQ-B24A",
      "1000026",
      0.10);
    underfill_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    underfill_history.AddOrder(
      "1000026",
      0.10,
      ORDER_STATE_FILLED);
    underfill_history.AddDeal(
      "2000028",
      "1000026",
      3000028,
      0.05,
      4000.0,
      1700000000000);
    underfill_correlator.EnqueueDeal(2000028);
    Tests.AssertFalse(
      "FILLED Order with less than requested volume is rejected",
      RunSerializedCycle(
        underfill_correlator,
        underfill,
        underfill_history,
        underfill_journal,
        outcome));
    Tests.AssertTrue(
      "underfilled FILLED Order enters Recovery Error",
      underfill_correlator.HasRecoveryError());

    CTGKGridEntryMappingReducer rejected;
    CFakeDealHistory rejected_history;
    CFakeDealJournal rejected_journal;
    CTGKGridEntryDealCorrelator rejected_correlator;
    PrepareNormalRequest(
      rejected,
      "REQ-B24B",
      "1000027",
      0.10);
    rejected_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    rejected_history.AddOrder(
      "1000027",
      0.10,
      ORDER_STATE_REJECTED);
    rejected_history.AddDeal(
      "2000029",
      "1000027",
      3000029,
      0.05,
      4000.0,
      1700000000000);
    rejected_correlator.EnqueueDeal(2000029);
    Tests.AssertFalse(
      "REJECTED Order with positive Deals is contradictory",
      RunSerializedCycle(
        rejected_correlator,
        rejected,
        rejected_history,
        rejected_journal,
        outcome));
    Tests.AssertTrue(
      "contradictory terminal state enters Recovery Error",
      rejected_correlator.HasRecoveryError());
    Tests.AssertEqualInt(
      "valid provisional Deal evidence is retained for explicit recovery",
      rejected.DealCount(),
      1);
    bool rejected_has_projection = false;
    STGKGridCompletedFillProjection rejected_projection;
    rejected.TryGetCompletedFillProjection(
      rejected_has_projection,
      rejected_projection);
    Tests.AssertFalse(
      "contradictory Order/Deal evidence is not finalized",
      rejected_has_projection);
  }
  Tests.EndTest();

  // B-25: old durable no-fill projections must not hide a later retry result.
  Tests.BeginTest("B-25 latest completed-fill projection survives normal no-fill retry history");
  {
    CTGKGridEntryMappingReducer reducer;
    reducer.Initialize(
      UT_SYMBOL,
      UT_MAGIC,
      UT_INSTANCE);

    STGKGridMappingJournalRecord records[];
    AddRecord(
      records,
      1,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|201");
    AddRecord(
      records,
      2,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|1|READY");
    AddRecord(
      records,
      3,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v3|ENTRY_INTENT|REQ-B25-NF|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE|ENTRY|1700000000000");
    AddRecord(
      records,
      4,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B25-NF|DONE|1000028|0");
    AddRecord(
      records,
      5,
      TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED,
      "v1|ENTRY_ORDER_FINALIZED|REQ-B25-NF|1000028|NO_FILL|-|0|0|0|CANCELED|1700000000000");
    AddRecord(
      records,
      6,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v3|ENTRY_INTENT|REQ-B25-RETRY|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE|ENTRY|1700000000000");
    AddRecord(
      records,
      7,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B25-RETRY|DONE|1000029|0");

    Tests.AssertTrue(
      "no-fill then retry request is a valid journal sequence",
      reducer.Replay(
        records,
        ArraySize(records)));

    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000029",
      0.10,
      ORDER_STATE_FILLED);
    history.AddDeal(
      "2000030",
      "1000029",
      3000030,
      0.10,
      4010.0,
      1700000000001);

    Tests.AssertTrue(
      "retry fill is finalized",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));

    bool has_projection = false;
    STGKGridCompletedFillProjection projection;
    Tests.AssertTrue(
      "latest completion projection remains available",
      reducer.TryGetCompletedFillProjection(
        has_projection,
        projection));
    Tests.AssertTrue(
      "latest projection is the retry fill",
      has_projection &&
      projection.finalized &&
      !projection.no_fill);
    Tests.AssertEqualString(
      "latest Request ID",
      projection.request_id,
      "REQ-B25-RETRY");
  }
  Tests.EndTest();

  // B-26: a callback for this exact Order must be visible in History before
  // a terminal empty set can be treated as no-fill.
  Tests.BeginTest("B-26 matching queued Deal missing from History remains incomplete");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      reducer,
      "REQ-B26",
      "1000030",
      0.10);
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000030",
      0.10,
      ORDER_STATE_FILLED);

    Tests.AssertTrue(
      "matching Order/Deal event is queued",
      correlator.EnqueueDeal(
        2000031,
        1000030));
    Tests.AssertTrue(
      "missing callback Deal in History is treated as incomplete, not no-fill",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertEqualInt(
      "first acquisition is incomplete",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_INCOMPLETE);
    Tests.AssertTrue(
      "Request remains unresolved while callback evidence is missing",
      reducer.HasUnresolvedRequest());

    history.AddDeal(
      "2000031",
      "1000030",
      3000031,
      0.10,
      4015.0,
      1700000000001);
    Tests.AssertTrue(
      "next timer cycle finds the queued Deal in History",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "complete History finalizes the exact fill",
      outcome.finalized);
  }
  Tests.EndTest();

  // B-27: a late callback for an Order already finalized as no-fill must not
  // be silently discarded just because its Request is no longer unresolved.
  Tests.BeginTest("B-27 late Deal callback for durable no-fill Order enters Recovery Error");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      reducer,
      "REQ-B27",
      "1000031",
      0.10);
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000031",
      0.10,
      ORDER_STATE_CANCELED);
    Tests.AssertTrue(
      "complete zero-Deal History durably resolves no-fill",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "no-fill projection exists",
      outcome.no_fill);

    Tests.AssertTrue(
      "late exact-order Deal callback is queued",
      correlator.EnqueueDeal(
        2000032,
        1000031));
    Tests.AssertTrue(
      "late callback not yet visible in History remains incomplete",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertEqualInt(
      "late callback History acquisition is incomplete",
      (int)outcome.result,
      (int)TGK_GRID_DEAL_CYCLE_INCOMPLETE);

    history.AddDeal(
      "2000032",
      "1000031",
      3000032,
      0.10,
      4015.0,
      1700000000001);
    Tests.AssertFalse(
      "exact DEAL_ORDER contradicts durable no-fill",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue(
      "late no-fill contradiction fails closed",
      correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-28: mapped finalized evidence remains available for late callbacks.
  Tests.BeginTest("B-28 late Deal callbacks after positive Mapping are idempotent or fail closed");
  {
    CTGKGridEntryMappingReducer reducer;
    CFakeDealHistory history;
    CFakeDealJournal journal;
    CTGKGridEntryDealCorrelator correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      reducer,
      "REQ-B28",
      "1000032",
      0.10);
    correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    history.AddOrder(
      "1000032",
      0.10,
      ORDER_STATE_CANCELED);
    history.AddDeal(
      "2000033",
      "1000032",
      3000033,
      0.05,
      4010.0,
      1700000000000);
    correlator.EnqueueDeal(2000033);
    Tests.AssertTrue(
      "terminal partial fill finalizes",
      RunSerializedCycle(
        correlator,
        reducer,
        history,
        journal,
        outcome));
    Tests.AssertTrue("fill is finalized", outcome.finalized);
    Tests.AssertTrue(
      "Position Mapping is committed",
      reducer.ApplyCommittedRecord(
        TGK_GRID_MAPPING_RECORD_POSITION_MAPPING,
        "v1|REQ-B28|XAUUSD|710001|LEVEL|1|3000033|4000033|0.05|1|UT-DEAL-INSTANCE"));
    Tests.AssertEqualInt(
      "Deal evidence remains after Mapping",
      reducer.DealCount(),
      1);

    string snapshot_payload = "";
    Tests.AssertTrue(
      "mapped state exports retained evidence",
      reducer.ExportSnapshot(snapshot_payload));
    CTGKGridEntryMappingReducer restored;
    restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "mapped snapshot restores retained evidence",
      restored.RestoreSnapshot(
        snapshot_payload,
        reducer.LastSequence()));
    Tests.AssertEqualInt(
      "restored mapped Deal evidence count",
      restored.DealCount(),
      1);

    // CR-06: the current STATE writer must reject a mapped positive-fill
    // Snapshot if its retained Deal evidence is missing, rather than silently
    // restoring it.
    string missing_evidence_payload = "";
    string mapped_snapshot_fields[];
    int mapped_snapshot_field_count = StringSplit(
      snapshot_payload,
      '|',
      mapped_snapshot_fields);
    int removed_deal_records = 0;
    if(mapped_snapshot_field_count > 21 &&
       (mapped_snapshot_fields[0] == TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION ||
        mapped_snapshot_fields[0] ==
          TGK_GRID_MAPPING_STATE_INITIAL_PAYLOAD_VERSION ||
        mapped_snapshot_fields[0] ==
          TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION) &&
       mapped_snapshot_fields[14] == "1")
    {
      mapped_snapshot_fields[14] = "0";
      missing_evidence_payload = mapped_snapshot_fields[0];
      for(int field_index = 1;
          field_index < mapped_snapshot_field_count;
          field_index++)
      {
        if(StringLen(mapped_snapshot_fields[field_index]) > 1 &&
           StringGetCharacter(mapped_snapshot_fields[field_index], 0) == 'D')
        {
          removed_deal_records++;
          continue;
        }
        missing_evidence_payload += "|" + mapped_snapshot_fields[field_index];
      }
    }
    Tests.AssertEqualInt(
      "corrupt mapped Snapshot fixture removes one retained Deal record",
      removed_deal_records,
      1);
    CTGKGridEntryMappingReducer missing_evidence_restored;
    missing_evidence_restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertFalse(
      "current STATE mapped Snapshot without Deal evidence is rejected",
      missing_evidence_restored.RestoreSnapshot(
        missing_evidence_payload,
        reducer.LastSequence()));

    CTGKGridEntryDealCorrelator duplicate_correlator;
    duplicate_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    Tests.AssertTrue(
      "exact duplicate callback is queued with a deliberately wrong Order hint",
      duplicate_correlator.EnqueueDeal(
        2000033,
        1000999));
    Tests.AssertTrue(
      "exact duplicate remains a no-op after Snapshot restore despite wrong callback hint",
      RunSerializedCycle(
        duplicate_correlator,
        restored,
        history,
        journal,
        outcome));
    Tests.AssertFalse(
      "exact duplicate does not enter Recovery Error",
      duplicate_correlator.HasRecoveryError());

    CTGKGridEntryMappingReducer unseen_restored;
    unseen_restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "restore the same finalized evidence for unseen-Deal case",
      unseen_restored.RestoreSnapshot(
        snapshot_payload,
        reducer.LastSequence()));
    CFakeDealHistory unseen_history;
    CFakeDealJournal unseen_journal;
    CTGKGridEntryDealCorrelator unseen_correlator;
    unseen_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    unseen_history.AddOrder(
      "1000032",
      0.10,
      ORDER_STATE_CANCELED);
    unseen_history.AddDeal(
      "2000033",
      "1000032",
      3000033,
      0.05,
      4010.0,
      1700000000000);
    unseen_history.AddDeal(
      "2000034",
      "1000032",
      3000033,
      0.01,
      4011.0,
      1700000000001);
    Tests.AssertTrue(
      "unseen Deal callback is queued after Mapping",
      unseen_correlator.EnqueueDeal(
        2000034,
        1000032));
    Tests.AssertFalse(
      "unseen Deal after Mapping fails closed",
      RunSerializedCycle(
        unseen_correlator,
        unseen_restored,
        unseen_history,
        unseen_journal,
        outcome));
    Tests.AssertTrue(
      "unseen Deal enters Recovery Error",
      unseen_correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-29: positive-fill Order Position Identifier must be explicit and exact.
  Tests.BeginTest("B-29 terminal positive-fill Order requires matching ORDER_POSITION_ID");
  {
    CTGKGridEntryMappingReducer zero_identifier;
    CFakeDealHistory zero_history;
    CFakeDealJournal zero_journal;
    CTGKGridEntryDealCorrelator zero_correlator;
    STGKGridDealCycleOutcome outcome;

    PrepareNormalRequest(
      zero_identifier,
      "REQ-B29-ZERO",
      "1000035",
      0.10);
    zero_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    zero_history.AddOrder(
      "1000035",
      0.10,
      ORDER_STATE_FILLED);
    zero_history.AddDeal(
      "2000035",
      "1000035",
      3000035,
      0.10,
      4010.0,
      1700000000000);
    zero_history.m_order.position_identifier = 0;
    zero_correlator.EnqueueDeal(2000035);
    Tests.AssertFalse(
      "zero Order Position Identifier is rejected",
      RunSerializedCycle(
        zero_correlator,
        zero_identifier,
        zero_history,
        zero_journal,
        outcome));
    Tests.AssertTrue(
      "zero Order Position Identifier enters Recovery Error",
      zero_correlator.HasRecoveryError());

    CTGKGridEntryMappingReducer mismatched_identifier;
    CFakeDealHistory mismatch_history;
    CFakeDealJournal mismatch_journal;
    CTGKGridEntryDealCorrelator mismatch_correlator;
    PrepareNormalRequest(
      mismatched_identifier,
      "REQ-B29-MISMATCH",
      "1000036",
      0.10);
    mismatch_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    mismatch_history.AddOrder(
      "1000036",
      0.10,
      ORDER_STATE_FILLED);
    mismatch_history.AddDeal(
      "2000036",
      "1000036",
      3000036,
      0.10,
      4010.0,
      1700000000000);
    mismatch_history.m_order.position_identifier = 3999999;
    mismatch_correlator.EnqueueDeal(2000036);
    Tests.AssertFalse(
      "mismatched Order Position Identifier is rejected",
      RunSerializedCycle(
        mismatch_correlator,
        mismatched_identifier,
        mismatch_history,
        mismatch_journal,
        outcome));
    Tests.AssertTrue(
      "mismatched Order Position Identifier enters Recovery Error",
      mismatch_correlator.HasRecoveryError());
  }
  Tests.EndTest();

  // B-30: Request time is durable and constrains History Order setup time.
  Tests.BeginTest("B-30 Request timestamp is persisted and validated against Order setup time");
  {
    CTGKGridEntryMappingReducer source;
    PrepareNormalRequest(
      source,
      "REQ-B30-SNAPSHOT",
      "1000037",
      0.10);
    string snapshot_payload = "";
    Tests.AssertTrue(
      "unresolved Request snapshot exports",
      source.ExportSnapshot(snapshot_payload));
    CTGKGridEntryMappingReducer restored;
    restored.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    Tests.AssertTrue(
      "unresolved Request snapshot restores",
      restored.RestoreSnapshot(
        snapshot_payload,
        source.LastSequence()));
    bool has_request = false;
    STGKGridMappingRequestState request;
    Tests.AssertTrue(
      "timestamped unresolved Request projection is readable",
      restored.TryGetUnresolvedRequest(has_request, request));
    Tests.AssertTrue("unresolved Request exists", has_request);
    Tests.AssertEqualLong(
      "Request timestamp survives Snapshot v4",
      request.request_time_ms,
      (long)UT_REQUEST_TIME_MS);

    CTGKGridEntryMappingReducer within_tolerance;
    CFakeDealHistory valid_history;
    CFakeDealJournal valid_journal;
    CTGKGridEntryDealCorrelator valid_correlator;
    STGKGridDealCycleOutcome outcome;
    PrepareNormalRequest(
      within_tolerance,
      "REQ-B30-VALID",
      "1000038",
      0.10);
    valid_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    valid_history.AddOrder(
      "1000038",
      0.10,
      ORDER_STATE_FILLED);
    valid_history.m_order.setup_time =
      (datetime)(UT_SETUP_SECONDS - 2);
    valid_history.AddDeal(
      "2000038",
      "1000038",
      3000038,
      0.10,
      4010.0,
      1700000000000);
    valid_correlator.EnqueueDeal(2000038);
    Tests.AssertTrue(
      "Order setup within two-second clock-resolution tolerance is accepted",
      RunSerializedCycle(
        valid_correlator,
        within_tolerance,
        valid_history,
        valid_journal,
        outcome));
    Tests.AssertTrue("valid time relationship finalizes", outcome.finalized);

    CTGKGridEntryMappingReducer too_early;
    CFakeDealHistory early_history;
    CFakeDealJournal early_journal;
    CTGKGridEntryDealCorrelator early_correlator;
    PrepareNormalRequest(
      too_early,
      "REQ-B30-EARLY",
      "1000039",
      0.10);
    early_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    early_history.AddOrder(
      "1000039",
      0.10,
      ORDER_STATE_FILLED);
    early_history.m_order.setup_time =
      (datetime)(UT_SETUP_SECONDS - 3);
    early_history.AddDeal(
      "2000039",
      "1000039",
      3000039,
      0.10,
      4010.0,
      1700000000000);
    early_correlator.EnqueueDeal(2000039);
    Tests.AssertFalse(
      "Order setup more than two seconds before Request is rejected",
      RunSerializedCycle(
        early_correlator,
        too_early,
        early_history,
        early_journal,
        outcome));
    Tests.AssertTrue(
      "implausible setup time enters Recovery Error",
      early_correlator.HasRecoveryError());

    CTGKGridEntryMappingReducer legacy;
    legacy.Initialize(UT_SYMBOL, UT_MAGIC, UT_INSTANCE);
    STGKGridMappingJournalRecord legacy_records[];
    AddRecord(
      legacy_records,
      1,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|RESET_COMMITTED|1|BUY|1.0|3900.0|4100.0|4000.0|201");
    AddRecord(
      legacy_records,
      2,
      TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE,
      "v1|LEVEL_STATE|1|1|READY");
    AddRecord(
      legacy_records,
      3,
      TGK_GRID_MAPPING_RECORD_ENTRY_INTENT,
      "v1|REQ-B30-LEGACY|XAUUSD|710001|BUY|LEVEL|1|0.10|1|UT-DEAL-INSTANCE");
    AddRecord(
      legacy_records,
      4,
      TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT,
      "v1|REQ-B30-LEGACY|DONE|1000040|0");
    Tests.AssertTrue(
      "legacy Request without time remains readable",
      legacy.Replay(
        legacy_records,
        ArraySize(legacy_records)));
    CFakeDealHistory legacy_history;
    CFakeDealJournal legacy_journal;
    CTGKGridEntryDealCorrelator legacy_correlator;
    legacy_correlator.Initialize(
      UT_SYMBOL,
      UT_INSTANCE,
      UT_MAGIC);
    legacy_history.AddOrder(
      "1000040",
      0.10,
      ORDER_STATE_FILLED);
    legacy_history.AddDeal(
      "2000040",
      "1000040",
      3000040,
      0.10,
      4010.0,
      1700000000000);
    legacy_correlator.EnqueueDeal(2000040);
    Tests.AssertFalse(
      "legacy unresolved Request without timestamp fails closed",
      RunSerializedCycle(
        legacy_correlator,
        legacy,
        legacy_history,
        legacy_journal,
        outcome));
    Tests.AssertTrue(
      "legacy missing timestamp enters Recovery Error",
      legacy_correlator.HasRecoveryError());
  }
  Tests.EndTest();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
