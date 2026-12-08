#ifndef BOTTRADE_GRID_RUNTIME_GATES_MQH
#define BOTTRADE_GRID_RUNTIME_GATES_MQH

#include <BotTrade/Grid/GridBootstrapRecovery.mqh>
#include <BotTrade/Grid/GridPostResetEntryRuntime.mqh>

// WP-06D Architecture §8.6 / §9: one pure decision point that maps the durable
// Bootstrap status and the POST_RESET runtime state onto the EA worker gates.
//
// The POST_RESET Initial Entry is NOT a Normal Entry. It is the single Trade
// Request that may establish the new Anchor inside an already committed
// anchorless epoch, so it has its own authorization flag
// (`post_reset_entry_open`). It stays available while `normal_entry_open` is
// closed, and it never opens the Normal Entry gate by itself: that gate opens
// only from an anchored, Mirror-proven Bootstrap status.
//
// This resolver is deliberately free of EA globals so the production wiring can
// be proven by a no-trade test instead of by reading TGK_GridV1.mq5.

struct STGKGridRuntimeGateState
{
  // Management workers (Deal correlation, TP/protection, close) may run.
  bool runtime_ready;
  // A new Normal grid Level Position may be opened.
  bool normal_entry_open;
  // The POST_RESET Initial Entry worker may send its one request.
  bool post_reset_entry_open;
  // The serialized Lifecycle Mirror repair worker owns the cycle.
  bool mirror_repair_active;
  // The serialized Mode Reset worker owns the cycle.
  bool mode_reset_active;
  // Only the post-ANCHOR_BOOTSTRAP Mirror refresh may run; new entries wait.
  bool anchor_refresh_active;
};

// A POST_RESET runtime status that still owes an Anchor, i.e. the state in
// which the one Initial Entry request may be issued.
bool TGKGridPostResetEntryPending(ENUM_TGK_GRID_POST_RESET_STATUS status)
{
  return status == TGK_GRID_POST_RESET_IDLE ||
         status == TGK_GRID_POST_RESET_REQUEST_UNRESOLVED ||
         status == TGK_GRID_POST_RESET_RESOLUTION_PENDING ||
         status == TGK_GRID_POST_RESET_FILL_PENDING;
}

// Fail closed: every gate starts closed, an unknown status keeps them closed,
// and only an explicitly anchored status opens the Normal Entry gate.
bool TGKGridResolveRuntimeGates(
  ENUM_TGK_GRID_BOOTSTRAP_STATUS status,
  bool post_reset_active,
  ENUM_TGK_GRID_POST_RESET_STATUS post_reset_status,
  STGKGridRuntimeGateState &gates)
{
  gates.runtime_ready = false;
  gates.normal_entry_open = false;
  gates.post_reset_entry_open = false;
  gates.mirror_repair_active = false;
  gates.mode_reset_active = false;
  gates.anchor_refresh_active = false;

  switch(status)
  {
    case TGK_GRID_BOOTSTRAP_READY:
    case TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY:
      // An anchored canonical Grid, or the WP-06C.1 fresh Initial Entry path
      // that owns its own first request through the normal entry gate.
      gates.runtime_ready = true;
      gates.normal_entry_open = true;
      return true;

    case TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP:
      // §6: management stays ready (no Position exists yet), the Normal Entry
      // gate stays closed, and only the POST_RESET worker may act.
      gates.runtime_ready = true;
      gates.post_reset_entry_open =
        post_reset_active && TGKGridPostResetEntryPending(post_reset_status);
      return true;

    case TGK_GRID_BOOTSTRAP_ANCHOR_MIRROR_REFRESH_PENDING:
      // §8.6: an Anchor already exists; only new entries wait for the read-back.
      gates.runtime_ready = true;
      gates.anchor_refresh_active = true;
      return true;

    case TGK_GRID_BOOTSTRAP_PENDING_MODE_RESET:
      gates.mode_reset_active = true;
      return true;

    case TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR:
      gates.mirror_repair_active = true;
      return true;

    case TGK_GRID_BOOTSTRAP_BLOCKED:
    case TGK_GRID_BOOTSTRAP_RECOVERY_ERROR:
      return true;

    default:
      return false;
  }
}

#endif
