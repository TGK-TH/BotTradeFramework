#property strict
#property version   "1.00"
#property description "TGK Grid V1 production EA (WP-06A bootstrap + WP-06B deal correlation); no entry execution."

// WP-06A / WP-06B Production EA entry point.
//
// Scope: chart Symbol only, canonical-first startup, D-06-04 Fixed Lot
// migration, Lifecycle mirror validation, Runtime Hydration, WP-05C
// Reconciliation Gate, bounded OnTradeTransaction intake and serialized
// exact-order Deal correlation. Entry execution (WP-06C), TP/close/reset
// execution (WP-06D) and Tester E2E (WP-06E) are not implemented here.
// OnInit, OnTick and OnDeinit never send, modify or close a trade and never
// erase durable Grid state.

#include <BotTrade/Grid/GridIdentity.mqh>
#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridEntryDealCorrelation.mqh>

enum ENUM_TGK_GRID_INPUT_MODE
{
  GRID_INPUT_MODE_BUY = 0,   // BUY
  GRID_INPUT_MODE_SELL = 1   // SELL
};

input ENUM_TGK_GRID_INPUT_MODE InpMode = GRID_INPUT_MODE_BUY; // Grid Mode
input double InpUpperBound = 0.0;                             // Upper Bound
input double InpLowerBound = 0.0;                             // Lower Bound
input double InpGridStep = 0.0;                               // Grid Step
input double InpFixedLot = 0.01;                              // Fixed Lot

CTGKGridIdentity g_identity;
CTGKGridMT5OpenPositionSource g_position_source;
CTGKGridEntryMappingSnapshotStorage g_storage;
CTGKGridEntryMappingReducer g_reducer;
CTGKGridLevelRuntimeCoordinator g_coordinator;
CTGKGridBootstrapRecovery g_bootstrap;
CTGKGridDealHistoryMT5Port g_deal_history;
CTGKGridDealJournalPort g_deal_journal;
CTGKGridEntryDealCorrelator g_deal_correlator;

bool g_runtime_ready = false;
bool g_deal_recovery_error = false;
string g_status_text = "BLOCKED";

void ShowDiagnostics(string instance_id, long magic_number)
{
  string text = StringFormat(
    "TGK Grid V1 | %s | status=%s | stage=%s | instance=%s | magic=%I64d",
    _Symbol,
    g_bootstrap.StatusText(),
    g_bootstrap.StageText(),
    instance_id,
    magic_number);

  if(g_bootstrap.HasPendingInputChange())
    text += " | pending input change (not applied)";

  if(g_bootstrap.MigratedFixedLot())
    text += " | Fixed Lot migrated";

  if(g_deal_correlator.NeedsRecovery())
    text += " | deal recovery pending";

  if(g_deal_correlator.OverflowDetected())
    text += " | deal queue overflow; History recovery active";

  if(g_deal_correlator.BoundedWorkExceeded())
    text += " | bounded History window exceeded";

  if(g_deal_recovery_error)
    text += " | deal correlation RECOVERY ERROR";

  Comment(text);
}

int OnInit()
{
  g_runtime_ready = false;
  g_status_text = "BLOCKED";
  Comment("");

  if(!g_identity.Initialize(ChartID(), _Symbol))
  {
    Print("TGK Grid V1: identity initialization failed; every runtime action is blocked.");
    Comment("TGK Grid V1 | BLOCKED | stage=IDENTITY");
    return(INIT_FAILED);
  }

  string instance_id = g_identity.InstanceId();
  long magic_number = g_identity.MagicNumber();

  if(!g_bootstrap.Initialize(
    g_storage,
    g_reducer,
    g_coordinator,
    g_position_source,
    instance_id,
    _Symbol,
    magic_number))
  {
    Print("TGK Grid V1: bootstrap component initialization failed; every runtime action is blocked.");
    Comment("TGK Grid V1 | BLOCKED | stage=COMPONENTS");
    return(INIT_FAILED);
  }

  STGKGridBootstrapInputs inputs;
  inputs.mode = InpMode == GRID_INPUT_MODE_SELL
                ? TGK_GRID_MODE_SELL
                : TGK_GRID_MODE_BUY;
  inputs.grid_step = InpGridStep;
  inputs.lower_bound = InpLowerBound;
  inputs.upper_bound = InpUpperBound;
  inputs.fixed_lot = InpFixedLot;

  double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
  double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

  ENUM_TGK_GRID_BOOTSTRAP_STATUS status = g_bootstrap.Run(inputs, bid, ask);
  g_status_text = g_bootstrap.StatusText();
  g_runtime_ready = status == TGK_GRID_BOOTSTRAP_READY ||
                    status == TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY;

  ShowDiagnostics(instance_id, magic_number);
  PrintFormat(
    "TGK Grid V1: status=%s stage=%s instance=%s magic=%I64d canonical_state=%s migrated=%s",
    g_status_text,
    g_bootstrap.StageText(),
    instance_id,
    magic_number,
    g_bootstrap.HasCanonicalState() ? "true" : "false",
    g_bootstrap.MigratedFixedLot() ? "true" : "false");

  if(status == TGK_GRID_BOOTSTRAP_BLOCKED)
    return(INIT_PARAMETERS_INCORRECT);

  if(status == TGK_GRID_BOOTSTRAP_RECOVERY_ERROR)
    return(INIT_FAILED);

  // WP-06B serialized worker. OnTradeTransaction only enqueues Deal Tickets;
  // exact Order -> Deal correlation and every durable append happen here.
  g_deal_recovery_error = false;
  if(!g_deal_journal.Bind(g_storage) ||
     !g_deal_correlator.Initialize(_Symbol, instance_id, magic_number))
  {
    Print("TGK Grid V1: Deal correlation initialization failed; the Entry Gate stays closed.");
    g_runtime_ready = false;
    return(INIT_FAILED);
  }

  if(!EventSetTimer(1))
  {
    Print("TGK Grid V1: unable to start the serialized Deal worker timer; the Entry Gate stays closed.");
    g_runtime_ready = false;
    return(INIT_FAILED);
  }

  // WAIT_INITIAL_ENTRY and READY both keep running. No entry is sent: the
  // initial/bootstrap and normal entry paths belong to WP-06C.
  return(INIT_SUCCEEDED);
}

void OnTick()
{
  if(!g_runtime_ready)
    return;

  // WP-06A owns startup recovery only. Candidate evaluation, entry execution
  // and position management are deliberately not implemented here.
}

// OnTradeTransaction is enqueue-only by contract: no History API, Reducer
// mutation, Journal append, Snapshot scan or Position scan runs in a callback.
void OnTradeTransaction(
  const MqlTradeTransaction &trans,
  const MqlTradeRequest &request,
  const MqlTradeResult &result)
{
  if(!g_runtime_ready || trans.type != TRADE_TRANSACTION_DEAL_ADD)
    return;

  g_deal_correlator.EnqueueDeal(trans.deal, trans.order);
}

// Serialized worker. Runs for READY and WAIT_INITIAL_ENTRY, processes at most
// 32 new Deal evidence records per cycle and never sends a Trade Request.
void OnTimer()
{
  if(!g_runtime_ready || g_deal_recovery_error)
    return;

  STGKGridDealCycleOutcome outcome;
  bool processed = g_deal_correlator.ProcessCycle(
    g_reducer,
    g_deal_history,
    g_deal_journal,
    outcome);

  if(!processed && outcome.recovery_error && !g_deal_recovery_error)
  {
    g_deal_recovery_error = true;
    PrintFormat(
      "TGK Grid V1: Deal correlation RECOVERY ERROR (bounded_work_exceeded=%s attempts=%d); the Entry Gate stays closed and requires explicit recovery.",
      outcome.bounded_work_exceeded ? "true" : "false",
      outcome.acquisition_attempts);
  }

  ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
}

void OnDeinit(const int reason)
{
  EventKillTimer();

  // Never close positions and never erase durable Grid state. Only the chart
  // diagnostic comment is cleared.
  Comment("");
  g_runtime_ready = false;
}
