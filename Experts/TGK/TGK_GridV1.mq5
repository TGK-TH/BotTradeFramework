#property strict
#property version   "1.00"
#property description "TGK Grid V1 production EA (WP-06A bootstrap + WP-06B deal correlation + WP-06C.1 initial entry); no normal entry runtime, no TP/close."

// WP-06A / WP-06B / WP-06C.1 Production EA entry point.
//
// Scope: chart Symbol only, canonical-first startup, D-06-04 Fixed Lot
// migration, Lifecycle mirror validation, Runtime Hydration, WP-05C
// Reconciliation Gate, bounded OnTradeTransaction intake, serialized
// exact-order Deal correlation and the WP-06C.1 Initial Entry & Atomic
// Bootstrap path. Normal Grid candidate entry (WP-06C.2), TP/close/reset
// execution (WP-06D) and Tester E2E (WP-06E) are not implemented here.
// OnDeinit never closes a trade and never erases durable Grid state.

#include <BotTrade/Grid/GridIdentity.mqh>
#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridEntryDealCorrelation.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>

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
CTGKGridEntryCTradePort g_entry_port;
CTGKGridInitialEntryRuntime g_initial_entry;

bool g_runtime_ready = false;
bool g_deal_recovery_error = false;
bool g_initial_entry_active = false;
string g_status_text = "BLOCKED";
STGKGridInitialEntryRequest g_initial_request;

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

  if(g_initial_entry_active)
    text += StringFormat(
      " | initial=%s",
      g_initial_entry.StatusText());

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

  // WP-06C.1 Initial Entry path. Only a pre-configuration instance starts it;
  // a canonical READY instance keeps its normal-entry path (WP-06C.2) closed.
  g_initial_entry_active = false;
  g_initial_request.Reset();
  if(status == TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY)
  {
    if(!g_initial_entry.Initialize(
      g_storage,
      g_reducer,
      g_coordinator,
      g_position_source,
      g_entry_port,
      instance_id,
      _Symbol,
      magic_number))
    {
      Print("TGK Grid V1: Initial Entry runtime initialization failed; nothing is sent.");
      g_runtime_ready = false;
      return(INIT_FAILED);
    }

    // D-06-03: the empty pre-configuration Snapshot must be committed before
    // any Initial Intent can be appended.
    if(!g_initial_entry.EnsurePreConfiguration())
    {
      Print("TGK Grid V1: empty pre-configuration Snapshot commit failed; the Entry Gate stays closed.");
      g_runtime_ready = false;
      return(INIT_FAILED);
    }

    if(!g_entry_port.Initialize(
      _Symbol,
      instance_id,
      magic_number,
      g_storage.SnapshotPayload(),
      g_storage.CheckpointSequence()))
    {
      Print("TGK Grid V1: Entry Execution port initialization failed; nothing is sent.");
      g_runtime_ready = false;
      return(INIT_FAILED);
    }

    if(g_initial_entry.Restore() ==
         TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR)
    {
      PrintFormat(
        "TGK Grid V1: Initial Entry RECOVERY ERROR (%s); no Trade Request is sent and the captured evidence is preserved.",
        g_initial_entry.StatusText());
      g_runtime_ready = false;
      return(INIT_FAILED);
    }

    g_initial_entry_active = true;
  }

  return(INIT_SUCCEEDED);
}

void OnTick()
{
  // CR-01: the Entry Gate is closed whenever the runtime or the WP-06B Deal
  // worker is in Recovery Error. No Initial Entry cycle may run then.
  if(!g_runtime_ready || g_deal_recovery_error)
    return;

  // WP-06C.1 serialized Initial Entry cycle. It waits outside the inclusive
  // Bounds, sends at most one Initial Request and only advances durable
  // evidence afterwards. Normal candidate evaluation belongs to WP-06C.2 and
  // position management belongs to WP-06D, so neither runs here.
  if(!g_initial_entry_active)
    return;

  g_initial_request.mode = InpMode == GRID_INPUT_MODE_SELL
                           ? TGK_GRID_MODE_SELL
                           : TGK_GRID_MODE_BUY;
  g_initial_request.lower_bound = InpLowerBound;
  g_initial_request.upper_bound = InpUpperBound;
  g_initial_request.grid_step = InpGridStep;
  g_initial_request.fixed_lot = InpFixedLot;

  double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
  double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS previous_status =
    g_initial_entry.Status();
  ENUM_TGK_GRID_INITIAL_ENTRY_STATUS status =
    g_initial_entry.ProcessCycle(g_initial_request, bid, ask);

  if(status != previous_status)
  {
    PrintFormat(
      "TGK Grid V1: initial entry status=%s",
      g_initial_entry.StatusText());
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }

  if(status == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR)
  {
    Print("TGK Grid V1: Initial Entry RECOVERY ERROR; the Entry Gate stays closed and requires explicit recovery.");
    g_runtime_ready = false;
  }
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

    // CR-01: propagate the Recovery Error into the Initial Entry runtime so its
    // own status is Fail Closed as well. An already bootstrapped instance has
    // no Initial Entry cycle left to block.
    if(g_initial_entry_active &&
       g_initial_entry.Status() != TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED)
      g_initial_entry.EnterRecoveryError();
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
