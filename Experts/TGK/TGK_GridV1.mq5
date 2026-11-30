#property strict
#property version   "1.00"
#property description "TGK Grid V1 production shell (WP-06A). Bootstrap and recovery gate only; it sends no Trade Requests."

// WP-06A Production EA entry point.
//
// Scope: chart Symbol only, canonical-first startup, D-06-04 Fixed Lot
// migration, Lifecycle mirror validation, Runtime Hydration and the WP-05C
// Reconciliation Gate. Entry execution (WP-06C), deal correlation (WP-06B),
// TP/close/reset execution (WP-06D) and Tester E2E (WP-06E) are not implemented
// here. OnInit, OnTick and OnDeinit never send, modify or close a trade and
// never erase durable Grid state.

#include <BotTrade/Grid/GridIdentity.mqh>
#include <BotTrade/Grid/GridBootstrapRecovery.mqh>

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

bool g_runtime_ready = false;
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
  g_runtime_ready = status == TGK_GRID_BOOTSTRAP_READY;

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

void OnDeinit(const int reason)
{
  // Never close positions and never erase durable Grid state. Only the chart
  // diagnostic comment is cleared.
  Comment("");
  g_runtime_ready = false;
}
