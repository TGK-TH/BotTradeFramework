#property strict
#property version   "1.00"
#property description "TGK Grid V1 production EA (WP-06A bootstrap + WP-06B deal correlation + WP-06C.1 initial entry + WP-06C.2 normal entry runtime + WP-06D TP protection); no close/reset."

// WP-06A / WP-06B / WP-06C Production EA entry point.
//
// Scope: chart Symbol only, canonical-first startup, D-06-04 Fixed Lot
// migration, Lifecycle mirror validation, Runtime Hydration, WP-05C
// Reconciliation Gate, bounded OnTradeTransaction intake, serialized
// exact-order Deal correlation, the WP-06C.1 Initial Entry & Atomic
// Bootstrap path and the WP-06C.2 Normal Entry Runtime & Position Mapping
// path. TP/close/reset execution (WP-06D) and Tester E2E (WP-06E) are not
// implemented here. OnDeinit never closes a trade and never erases durable
// Grid state.
//
// OnTick and OnTimer call one shared serialized runtime worker. The worker
// processes bounded WP-06B Deal evidence first, then the WP-06C.2 normal Entry
// Runtime, which resolves the exact current Request, commits Position Mapping
// and releases WP-05C before it may evaluate a new candidate.

#include <BotTrade/Grid/GridIdentity.mqh>
#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridEntryDealCorrelation.mqh>
#include <BotTrade/Grid/GridInitialEntryRuntime.mqh>
#include <BotTrade/Grid/GridNormalEntryRuntime.mqh>
#include <BotTrade/Grid/GridPositionProtection.mqh>
#include <BotTrade/Grid/GridModeResetOrchestrator.mqh>
#include <BotTrade/Grid/GridPostResetEntryRuntime.mqh>
#include <BotTrade/Grid/GridRuntimeGates.mqh>
#include <BotTrade/Grid/GridRuntimeWorkerDispatch.mqh>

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
CTGKGridNormalEntryRuntime g_normal_entry;
CTGKGridPositionCTradePort g_position_port;
CTGKGridPositionMetadataFileStore g_position_metadata;
CTGKGridPositionTpManager g_tp_manager;
CTGKGridModeResetOrchestrator g_mode_reset;
CTGKGridPostResetEntryRuntime g_post_reset;

// g_runtime_ready means the canonical runtime and its management workers are
// usable. g_entry_gate_open additionally requires that opening a NEW Position
// is allowed; §8.6 blocks only this second flag while the post-ANCHOR_BOOTSTRAP
// Mirror refresh or the reset entry path is outstanding.
bool g_runtime_ready = false;
bool g_entry_gate_open = false;
// WP-06D CTO review round 2: the POST_RESET Initial Entry is not a Normal
// Entry. It owns its own authorization flag so the one Trade Request that may
// establish the new Anchor is not blocked by the Normal Entry gate, and so it
// can never open the Normal Entry gate by itself.
bool g_post_reset_entry_open = false;
bool g_post_reset_active = false;
bool g_anchor_refresh_active = false;
string g_last_post_reset_status = "";
bool g_deal_recovery_error = false;
bool g_initial_entry_active = false;
// WP-06D serialized maintenance states. Both run under OnTimer independently
// of g_runtime_ready and never open a new Position.
bool g_mirror_repair_active = false;
bool g_mode_reset_active = false;
string g_last_reset_status = "";
string g_status_text = "BLOCKED";
string g_last_normal_status = "";
string g_last_tp_status = "";
STGKGridInitialEntryRequest g_initial_request;

// Single place that turns the durable Bootstrap status and the POST_RESET
// runtime state into the EA worker gates. It is a pure decision (see
// GridRuntimeGates.mqh) so the wiring is covered by a no-trade test.
void ApplyRuntimeGates(ENUM_TGK_GRID_BOOTSTRAP_STATUS status)
{
  STGKGridRuntimeGateState gates;
  if(!TGKGridResolveRuntimeGates(
       status,
       g_post_reset_active,
       g_post_reset.Status(),
       gates))
  {
    // An unknown status is never trusted.
    g_runtime_ready = false;
    g_entry_gate_open = false;
    g_post_reset_entry_open = false;
    g_mirror_repair_active = false;
    g_mode_reset_active = false;
    g_anchor_refresh_active = false;
    return;
  }

  g_runtime_ready = gates.runtime_ready;
  g_entry_gate_open = gates.normal_entry_open;
  g_post_reset_entry_open = gates.post_reset_entry_open;
  g_mirror_repair_active = gates.mirror_repair_active;
  g_mode_reset_active = gates.mode_reset_active;
  g_anchor_refresh_active = gates.anchor_refresh_active;
}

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

  if(!g_initial_entry_active && g_normal_entry.IsInitialized())
    text += StringFormat(
      " | normal=%s",
      g_normal_entry.StatusText());

  if(g_tp_manager.IsInitialized())
    text += StringFormat(
      " | tp=%s",
      g_tp_manager.StatusText());

  if(g_mirror_repair_active)
    text += StringFormat(
      " | mirror=%s",
      g_bootstrap.MirrorVerdictText());

  if(g_mode_reset_active)
    text += StringFormat(
      " | reset=%s",
      g_mode_reset.StatusText());

  if(g_post_reset_active)
    text += StringFormat(
      " | post_reset=%s",
      g_post_reset.StatusText());

  if(g_anchor_refresh_active)
    text += " | anchor mirror refresh pending";

  if(g_post_reset_entry_open)
    text += " | post-reset initial entry authorized";

  if(!g_entry_gate_open)
    text += " | new entry gate closed";

  Comment(text);
}

int OnInit()
{
  g_runtime_ready = false;
  g_status_text = "BLOCKED";
  g_last_normal_status = "";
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
  // A post-reset instance is not an entry-ready instance, but its management
  // workers (TP/close) must still be able to run once a Position exists, and
  // its POST_RESET Initial Entry keeps its own authorization.
  g_post_reset_active = false;
  ApplyRuntimeGates(status);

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

  // WP-06C.1 Initial Entry path. Only a pre-configuration instance starts it;
  // a canonical READY instance already owns a committed Grid.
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
  }

  // WP-06C.2: the Entry Execution port and the Normal Entry Runtime always bind
  // the SAME committed Snapshot Storage the Bootstrap recovered. The port never
  // bootstraps a second store when committed state already exists.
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

  if(!g_normal_entry.Initialize(
    g_storage,
    g_reducer,
    g_coordinator,
    g_position_source,
    g_entry_port,
    instance_id,
    _Symbol,
    magic_number))
  {
    Print("TGK Grid V1: Normal Entry runtime initialization failed; nothing is sent.");
    g_runtime_ready = false;
    return(INIT_FAILED);
  }

  // WP-06D §6: the POST_RESET Initial Entry runtime owns the anchorless
  // post-reset epoch. It is the only worker that may create the new Anchor, and
  // it never reads current Inputs.
  g_post_reset_active = false;
  g_last_post_reset_status = "";
  g_anchor_refresh_active =
    status == TGK_GRID_BOOTSTRAP_ANCHOR_MIRROR_REFRESH_PENDING;
  if(status == TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP ||
     g_anchor_refresh_active)
  {
    if(!g_post_reset.Initialize(
      g_storage,
      g_reducer,
      g_coordinator,
      g_position_source,
      g_entry_port,
      instance_id,
      _Symbol,
      magic_number))
    {
      Print("TGK Grid V1: POST_RESET Initial Entry initialization failed; nothing is sent.");
      g_runtime_ready = false;
      g_entry_gate_open = false;
      return(INIT_FAILED);
    }

    ENUM_TGK_GRID_POST_RESET_STATUS restored =
      g_post_reset.Restore();
    if(restored == TGK_GRID_POST_RESET_RECOVERY_ERROR)
    {
      PrintFormat(
        "TGK Grid V1: POST_RESET Initial Entry RECOVERY ERROR (%s); no Trade Request is sent and the captured evidence is preserved.",
        g_post_reset.StatusText());
      g_runtime_ready = false;
      g_entry_gate_open = false;
      return(INIT_FAILED);
    }

    g_post_reset_active =
      restored != TGK_GRID_POST_RESET_BOOTSTRAPPED;
    g_last_post_reset_status = g_post_reset.StatusText();
    // Re-resolve with the restored POST_RESET state so an anchorless restart
    // keeps the POST_RESET Initial Entry authorized while Normal Entry stays
    // closed until ANCHOR_BOOTSTRAP and its Mirror read-back succeed.
    ApplyRuntimeGates(status);
  }

  // WP-06D: broker-side TP protection for every committed Position Mapping.
  // The retry budget is persisted in Lifecycle orchestration metadata, so a
  // restart can never silently reset an exhausted counter.
  string position_metadata_ready =
    g_position_metadata.Initialize(_Symbol, instance_id)
    ? "ready"
    : "unavailable";

  g_last_tp_status = "";
  if(!g_position_port.Initialize(_Symbol, magic_number) ||
     !g_tp_manager.Initialize(
       g_reducer,
       g_position_port,
       g_position_metadata,
       instance_id,
       _Symbol,
       magic_number))
  {
    PrintFormat(
      "TGK Grid V1: Position protection initialization failed (metadata=%s); the Entry Gate stays closed.",
      position_metadata_ready);
    g_runtime_ready = false;
    return(INIT_FAILED);
  }

  // WP-06D Mode Reset Orchestrator. It shares the single Position Metadata
  // Owner the TP Manager already loaded, so one read-modify-persist path owns
  // protection and close retry bookkeeping.
  if(!g_mode_reset.Initialize(
    g_reducer,
    g_position_port,
    g_tp_manager.Metadata(),
    g_storage,
    g_position_source,
    instance_id,
    _Symbol,
    magic_number))
  {
    Print("TGK Grid V1: Mode Reset Orchestrator initialization failed; no reset is started.");
    g_mode_reset_active = false;
    if(status == TGK_GRID_BOOTSTRAP_PENDING_MODE_RESET)
    {
      g_runtime_ready = false;
      return(INIT_FAILED);
    }
  }

  // A committed canonical Mode that differs from the Input Mode starts exactly
  // one durable Mode Reset intent. FixedLot is never part of the reset.
  if(g_runtime_ready && !g_mode_reset_active)
  {
    STGKGridPersistedConfigProjection canonical_config;
    if(g_reducer.TryGetPersistedConfig(canonical_config) &&
       canonical_config.mode != inputs.mode)
    {
      string reset_key = "";
      string reset_stage = "";
      if(g_mode_reset.RequestReset(
        inputs.mode,
        inputs.grid_step,
        inputs.lower_bound,
        inputs.upper_bound,
        inputs.fixed_lot,
        reset_key,
        reset_stage))
      {
        g_mode_reset_active = true;
        g_runtime_ready = false;
        PrintFormat(
          "TGK Grid V1: Mode Reset intent committed key=%s target=%s/%s",
          reset_key,
          InpMode == GRID_INPUT_MODE_SELL ? "SELL" : "BUY",
          DoubleToString(inputs.grid_step, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)));
      }
      else
      {
        PrintFormat(
          "TGK Grid V1: Mode Reset request refused at stage=%s; the Entry Gate stays closed and Canonical is unchanged.",
          reset_stage);
        g_runtime_ready = false;
        return(INIT_FAILED);
      }
    }
  }

  if(status == TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY)
  {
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

  if(!EventSetTimer(1))
  {
    Print("TGK Grid V1: unable to start the serialized runtime timer; the Entry Gate stays closed.");
    g_runtime_ready = false;
    return(INIT_FAILED);
  }

  return(INIT_SUCCEEDED);
}

STGKGridBootstrapInputs CurrentInputs()
{
  STGKGridBootstrapInputs inputs;
  inputs.mode = InpMode == GRID_INPUT_MODE_SELL
                ? TGK_GRID_MODE_SELL
                : TGK_GRID_MODE_BUY;
  inputs.grid_step = InpGridStep;
  inputs.lower_bound = InpLowerBound;
  inputs.upper_bound = InpUpperBound;
  inputs.fixed_lot = InpFixedLot;
  return inputs;
}

bool CurrentQuote(double &bid, double &ask)
{
  bid = 0.0;
  ask = 0.0;

  MqlTick tick;
  if(!SymbolInfoTick(_Symbol, tick))
    return false;

  if(tick.time_msc <= 0 ||
     !MathIsValidNumber(tick.bid) ||
     !MathIsValidNumber(tick.ask) ||
     tick.bid <= 0.0 ||
     tick.ask < tick.bid)
    return false;

  bid = tick.bid;
  ask = tick.ask;
  return true;
}

// WP-06D Mirror repair path. It runs independently of g_runtime_ready and
// never sends a Trade Request. Success re-runs the full Bootstrap so Runtime
// Hydration and WP-05C still follow their canonical order.
void RunMirrorRepairCycle()
{
  if(!g_bootstrap.HasPendingMirrorRepair())
  {
    g_mirror_repair_active = false;
    return;
  }

  if(!g_bootstrap.RunMirrorRepair())
  {
    g_status_text = g_bootstrap.StatusText();
    return;
  }

  double bid = 0.0;
  double ask = 0.0;
  if(!CurrentQuote(bid, ask))
    return;

  ENUM_TGK_GRID_BOOTSTRAP_STATUS status =
    g_bootstrap.Run(CurrentInputs(), bid, ask);
  g_status_text = g_bootstrap.StatusText();
  g_mirror_repair_active =
    status == TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR;
  g_mode_reset_active =
    status == TGK_GRID_BOOTSTRAP_PENDING_MODE_RESET;
  ApplyRuntimeGates(status);

  PrintFormat(
    "TGK Grid V1: Mirror repair completed; bootstrap status=%s",
    g_status_text);
  ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
}

// WP-06D Mode Reset path. Only this worker runs while a durable intent exists.
// TP and Normal Entry never act on a Reset-owned Identifier in that cycle.
void RunModeResetCycle()
{
  string identifiers[];
  if(g_mode_reset.CopyMappedIdentifiers(identifiers))
    g_tp_manager.SetResetOwnedIdentifiers(identifiers);

  STGKGridResetCycleOutcome outcome;
  ENUM_TGK_GRID_RESET_CYCLE_RESULT result = g_mode_reset.RunCycle(outcome);

  g_tp_manager.ClearResetOwnedIdentifiers();

  string reset_text = g_mode_reset.StatusText();
  if(reset_text != g_last_reset_status)
  {
    g_last_reset_status = reset_text;
    PrintFormat(
      "TGK Grid V1: mode reset status=%s key=%s identifier=%s attempts=%d owned=%d mapped=%d stage=%s",
      reset_text,
      outcome.reset_key,
      outcome.position_identifier,
      outcome.close_attempts,
      outcome.owned_positions,
      outcome.mapped_positions,
      outcome.error_stage);
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }

  if(result == TGK_GRID_RESET_CYCLE_ERROR ||
     result == TGK_GRID_RESET_CYCLE_UNRESOLVED)
  {
    // Reset pending, Entry Gate closed, Mapping retained, no rebuild. Position
    // management of a still-open Position is not blocked by this worker.
    g_entry_gate_open = false;
    g_status_text = g_bootstrap.StatusText();
    return;
  }

  if(result != TGK_GRID_RESET_CYCLE_COMMITTED)
    return;

  // Canonical now holds an anchorless epoch. Refresh the Mirror from that exact
  // projection before anything else may act.
  STGKGridPersistedConfigProjection anchorless_config;
  bool has_anchorless_config = false;
  if(g_reducer.TryGetAnchorlessConfig(
       anchorless_config,
       has_anchorless_config) &&
     has_anchorless_config)
  {
    if(!g_bootstrap.RefreshAnchorMirror(
         anchorless_config,
         anchorless_config.fixed_lot))
      Print("TGK Grid V1: post-reset Mirror refresh failed; nothing trades until it is proven.");
  }

  double bid = 0.0;
  double ask = 0.0;
  if(!CurrentQuote(bid, ask))
    return;

  ENUM_TGK_GRID_BOOTSTRAP_STATUS status =
    g_bootstrap.Run(CurrentInputs(), bid, ask);
  g_status_text = g_bootstrap.StatusText();
  g_mode_reset_active =
    status == TGK_GRID_BOOTSTRAP_PENDING_MODE_RESET;
  g_mirror_repair_active =
    status == TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR;
  ApplyRuntimeGates(status);

  // The committed anchorless epoch hands over to the POST_RESET Initial Entry
  // runtime. Its absence would leave the instance parked at
  // WAIT_ANCHOR_BOOTSTRAP with no worker able to establish the new Anchor.
  if(status == TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP &&
     !g_post_reset_active)
  {
    if(g_post_reset.Initialize(
         g_storage,
         g_reducer,
         g_coordinator,
         g_position_source,
         g_entry_port,
         g_identity.InstanceId(),
         _Symbol,
         g_identity.MagicNumber()))
    {
      ENUM_TGK_GRID_POST_RESET_STATUS restored =
        g_post_reset.Restore();
      if(restored == TGK_GRID_POST_RESET_RECOVERY_ERROR)
      {
        g_runtime_ready = false;
        g_entry_gate_open = false;
        PrintFormat(
          "TGK Grid V1: POST_RESET Initial Entry RECOVERY ERROR (%s); no Trade Request is sent.",
          g_post_reset.StatusText());
      }
      else
      {
        g_post_reset_active =
          restored != TGK_GRID_POST_RESET_BOOTSTRAPPED;
        g_last_post_reset_status = g_post_reset.StatusText();
      }
    }
    else
    {
      g_post_reset_entry_open = false;
      g_runtime_ready = false;
      g_entry_gate_open = false;
      Print("TGK Grid V1: POST_RESET Initial Entry initialization failed; nothing is sent.");
    }

    // The committed anchorless epoch is only actionable through the POST_RESET
    // worker; re-resolve so its authorization is derived, not assumed.
    ApplyRuntimeGates(status);
  }

  PrintFormat(
    "TGK Grid V1: Mode Reset committed; bootstrap status=%s. No new Position is opened until the post-reset Initial Entry establishes the new Anchor.",
    g_status_text);
  ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
}

// The runtime-ready half of the cycle: everything that may only run when no
// Mirror repair or Mode Reset owns the cycle. Whether it is reached at all is
// decided by the shared dispatcher (GridRuntimeWorkerDispatch.mqh), so the
// order below is not a second dispatch. It never sends a Trade Request
// directly; the WP-06C Adapter is the only component that does.
void RunReadyRuntimeWorkers()
{
  // 1. WP-06B first: bounded callback/History work.
  STGKGridDealCycleOutcome deal_outcome;
  bool processed = g_deal_correlator.ProcessCycle(
    g_reducer,
    g_deal_history,
    g_deal_journal,
    deal_outcome);

  if(!processed && deal_outcome.recovery_error && !g_deal_recovery_error)
  {
    g_deal_recovery_error = true;
    PrintFormat(
      "TGK Grid V1: Deal correlation RECOVERY ERROR (bounded_work_exceeded=%s attempts=%d); the Entry Gate stays closed and requires explicit recovery.",
      deal_outcome.bounded_work_exceeded ? "true" : "false",
      deal_outcome.acquisition_attempts);

    if(g_initial_entry_active &&
       g_initial_entry.Status() != TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED)
      g_initial_entry.EnterRecoveryError();
  }

  MqlTick tick;
  if(!SymbolInfoTick(_Symbol, tick))
    return;

  if(tick.time_msc <= 0 ||
     !MathIsValidNumber(tick.bid) ||
     !MathIsValidNumber(tick.ask) ||
     tick.bid <= 0.0 ||
     tick.ask < tick.bid)
    return;

  // 2. WP-06C.1 Initial Entry runtime, until the atomic Initial Bootstrap is
  // durable. A bootstrapped instance hands over to the normal runtime and is
  // never treated as a pending Initial Entry again.
  if(g_initial_entry_active && g_entry_gate_open)
  {
    g_initial_request.mode = InpMode == GRID_INPUT_MODE_SELL
                             ? TGK_GRID_MODE_SELL
                             : TGK_GRID_MODE_BUY;
    g_initial_request.lower_bound = InpLowerBound;
    g_initial_request.upper_bound = InpUpperBound;
    g_initial_request.grid_step = InpGridStep;
    g_initial_request.fixed_lot = InpFixedLot;

    ENUM_TGK_GRID_INITIAL_ENTRY_STATUS previous_status =
      g_initial_entry.Status();
    ENUM_TGK_GRID_INITIAL_ENTRY_STATUS entry_status =
      g_initial_entry.ProcessCycle(
        g_initial_request,
        tick.bid,
        tick.ask);

    if(entry_status != previous_status)
    {
      PrintFormat(
        "TGK Grid V1: initial entry status=%s",
        g_initial_entry.StatusText());
      ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
    }

    if(entry_status == TGK_GRID_INITIAL_ENTRY_RECOVERY_ERROR)
    {
      Print("TGK Grid V1: Initial Entry RECOVERY ERROR; the Entry Gate stays closed and requires explicit recovery.");
      g_runtime_ready = false;
      return;
    }

    if(entry_status == TGK_GRID_INITIAL_ENTRY_BOOTSTRAPPED)
    {
      g_initial_entry_active = false;

      // WP-06D §8.1: the Lifecycle Mirror follows the new Canonical state. A
      // fresh atomic INITIAL_BOOTSTRAP has no earlier Mirror to repair from, so
      // it is written here from the committed projection. This is the normal
      // write path, not a repair exemption.
      STGKGridPersistedConfigProjection anchored_config;
      bool proved = false;
      if(g_reducer.TryGetPersistedConfig(anchored_config))
        proved = g_bootstrap.RefreshAnchorMirror(
          anchored_config,
          anchored_config.fixed_lot);

      g_anchor_refresh_active = !proved;
      g_entry_gate_open = proved;
      g_status_text = g_bootstrap.StatusText();

      PrintFormat(
        "TGK Grid V1: Initial Bootstrap committed; Lifecycle Mirror %s; normal runtime %s.",
        proved ? "proven" : "PENDING",
        proved ? "enabled after WP-05C reconciliation" : "stays closed until the Mirror is proven");
      ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
    }

    return;
  }

  // 3. WP-06D §8.6: retry a failed post-ANCHOR_BOOTSTRAP Mirror refresh. It
  // gates new entries only, so the TP/close management below keeps running for
  // the Position that already exists.
  if(g_anchor_refresh_active)
  {
    if(g_bootstrap.RunMirrorRepair())
    {
      ApplyRuntimeGates(g_bootstrap.Status());
      g_status_text = g_bootstrap.StatusText();
      PrintFormat(
        "TGK Grid V1: anchor Mirror refresh proven; new entry gate opened (status=%s).",
        g_status_text);
      ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
    }
  }

  // 4. WP-06D §6: POST_RESET Initial Entry owns the one Trade Request that may
  // establish the new Anchor. It is authorized by its own gate, never by the
  // Normal Entry gate, and no normal entry is evaluated in that cycle.
  bool post_reset_cycle = false;
  if(g_post_reset_entry_open)
  {
    post_reset_cycle = true;
    ENUM_TGK_GRID_POST_RESET_STATUS post_previous = g_post_reset.Status();
    ENUM_TGK_GRID_POST_RESET_STATUS post_status =
      g_post_reset.ProcessCycle(tick.bid, tick.ask);

    string post_text = g_post_reset.StatusText();
    if(post_text != g_last_post_reset_status || post_status != post_previous)
    {
      g_last_post_reset_status = post_text;
      PrintFormat(
        "TGK Grid V1: post-reset initial entry status=%s",
        post_text);
      ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
    }

    if(post_status == TGK_GRID_POST_RESET_RECOVERY_ERROR)
    {
      Print("TGK Grid V1: POST_RESET Initial Entry RECOVERY ERROR; the Entry Gate stays closed and requires explicit recovery.");
      g_post_reset_entry_open = false;
      g_runtime_ready = false;
      g_entry_gate_open = false;
      return;
    }

    if(post_status == TGK_GRID_POST_RESET_BOOTSTRAPPED)
    {
      g_post_reset_active = false;
      g_post_reset_entry_open = false;

      // §8.6: the anchored Mirror is refreshed from the committed projection
      // and proven by read-back before the gate may open. A failure only keeps
      // new entries closed.
      STGKGridPersistedConfigProjection anchored_config;
      bool proved = false;
      if(g_reducer.TryGetPersistedConfig(anchored_config))
        proved = g_bootstrap.RefreshAnchorMirror(
          anchored_config,
          anchored_config.fixed_lot);

      g_anchor_refresh_active = !proved;
      g_entry_gate_open = proved;
      g_status_text = g_bootstrap.StatusText();
      PrintFormat(
        "TGK Grid V1: ANCHOR_BOOTSTRAP committed; anchor Mirror refresh %s; new entry gate %s.",
        proved ? "proven" : "PENDING",
        proved ? "open" : "closed");
      ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
    }
  }

  // 5. WP-06D: TP protection is evaluated BEFORE any new entry and a protection
  // error in this cycle closes the Entry Gate for the same cycle.
  STGKGridProtectionCycleOutcome protection_outcome;
  ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT protection_status =
    g_tp_manager.RunCycle(tick.bid, tick.ask, protection_outcome);

  string protection_text = g_tp_manager.StatusText();
  if(protection_text != g_last_tp_status)
  {
    g_last_tp_status = protection_text;
    PrintFormat(
      "TGK Grid V1: position protection status=%s mapped=%d verified=%d attempted=%d failed=%s",
      protection_text,
      protection_outcome.mapped_positions,
      protection_outcome.verified_positions,
      protection_outcome.modify_attempts,
      protection_outcome.failed_identifier);
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }

  bool protection_error =
    protection_status == TGK_GRID_PROTECTION_CYCLE_ERROR ||
    g_tp_manager.IsProtectionError();
  if(protection_error)
  {
    // The manager keeps its protection error sticky until a fresh read proves
    // the broker-side TP, so this closes the gate for as long as the error
    // lasts without permanently disabling the instance.
    Print("TGK Grid V1: POSITION PROTECTION ERROR; the Entry Gate stays closed for this cycle, the Position Mapping is retained and no new Entry is sent.");
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }

  // 6. WP-06C.2 Normal Entry Runtime & Position Mapping, only after TP
  // protection proved healthy in this same cycle.
  if(post_reset_cycle || !g_entry_gate_open || protection_error)
    return;

  bool deal_backlog =
    !processed ||
    deal_outcome.result == TGK_GRID_DEAL_CYCLE_INCOMPLETE ||
    deal_outcome.result == TGK_GRID_DEAL_CYCLE_PAGINATE ||
    g_deal_correlator.NeedsRecovery() ||
    g_deal_correlator.QueueCount() > 0 ||
    g_deal_correlator.OverflowQueueCount() > 0;

  STGKGridNormalEntryCycleOutcome normal_outcome;
  ENUM_TGK_GRID_NORMAL_ENTRY_STATUS normal_status = g_normal_entry.RunCycle(
    tick.bid,
    tick.ask,
    (long)tick.time_msc,
    deal_backlog,
    normal_outcome,
    false);

  string normal_text = g_normal_entry.StatusText();
  if(normal_text != g_last_normal_status ||
     normal_outcome.mapping_committed ||
     normal_outcome.adapter_called)
  {
    g_last_normal_status = normal_text;
    PrintFormat(
      "TGK Grid V1: normal entry status=%s mapping=%s activated=%d request=%s backlog=%s",
      normal_text,
      normal_outcome.mapping_committed ? "true" : "false",
      normal_outcome.activated_level_count,
      normal_outcome.request_id,
      deal_backlog ? "true" : "false");
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }

  if(normal_status == TGK_GRID_NORMAL_ENTRY_RECOVERY_ERROR)
  {
    Print("TGK Grid V1: Normal Entry RECOVERY ERROR; the Entry Gate stays closed and requires canonical replay.");
    ShowDiagnostics(g_identity.InstanceId(), g_identity.MagicNumber());
  }
}

// The EA side of the shared dispatch seam. It binds the production workers to
// the port the dispatcher invokes; the order and the early return stay in
// GridRuntimeWorkerDispatch.mqh.
class CTGKGridEARuntimeWorkerPort : public CTGKGridRuntimeWorkerPort
{
public:
  virtual void OnMirrorRepairCycle() { RunMirrorRepairCycle(); }
  virtual void OnModeResetCycle()    { RunModeResetCycle(); }
  virtual void OnRuntimeWorkers()    { RunReadyRuntimeWorkers(); }
};

CTGKGridEARuntimeWorkerPort g_runtime_workers;

// One serialized runtime worker. Both OnTick and OnTimer call it, so the two
// handlers can never apply different processing orders or evaluate the same
// quote twice. The gate flags it dispatches on are the ones ApplyRuntimeGates()
// derived from the durable Bootstrap status, so the repair/Mode Reset
// exclusions are the approved ones and are not re-derived per cycle.
void RunRuntimeCycle()
{
  STGKGridRuntimeGateState gates;
  gates.runtime_ready = g_runtime_ready;
  gates.normal_entry_open = g_entry_gate_open;
  gates.post_reset_entry_open = g_post_reset_entry_open;
  gates.mirror_repair_active = g_mirror_repair_active;
  gates.mode_reset_active = g_mode_reset_active;
  gates.anchor_refresh_active = g_anchor_refresh_active;

  TGKGridRunSerializedRuntimeCycle(
    gates,
    g_deal_recovery_error,
    g_runtime_workers);
}

void OnTick()
{
  RunRuntimeCycle();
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

void OnTimer()
{
  RunRuntimeCycle();
}

void OnDeinit(const int reason)
{
  EventKillTimer();

  // Never close positions and never erase durable Grid state. Only the chart
  // diagnostic comment is cleared.
  Comment("");
  g_runtime_ready = false;
}
