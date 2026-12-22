#property strict
#property version   "1.00"
#property description "WP-06D EA runtime gate wiring tests; pure decisions, no trading."

// WP-06D CTO Code Review round 2.
//
// The EA used to run the POST_RESET Initial Entry worker only when
// `g_entry_gate_open` was true. That flag is false in WAIT_ANCHOR_BOOTSTRAP by
// contract, so the one Trade Request that establishes the new Anchor could
// never be sent, neither after a Mode Reset commit nor after a restart.
//
// These cases pin the production gate resolver (GridRuntimeGates.mqh) that
// TGK_GridV1.mq5 now uses, for both entry points, and prove that:
//   - the POST_RESET Initial Entry has its own authorization,
//   - Normal Entry never opens before ANCHOR_BOOTSTRAP + Mirror read-back,
//   - every other Bootstrap status keeps exactly the workers it should.
//
// No port, no account and no Trade Request is involved.

#include <BotTrade/Testing/TestRunner.mqh>
#include <BotTrade/Grid/GridRuntimeGates.mqh>

CTGKTestRunner Tests;

STGKGridRuntimeGateState Resolve(
  ENUM_TGK_GRID_BOOTSTRAP_STATUS status,
  bool post_reset_active,
  ENUM_TGK_GRID_POST_RESET_STATUS post_reset_status)
{
  STGKGridRuntimeGateState gates;
  TGKGridResolveRuntimeGates(
    status,
    post_reset_active,
    post_reset_status,
    gates);
  return gates;
}

void AssertAllClosed(STGKGridRuntimeGateState &gates)
{
  Tests.AssertFalse("runtime not ready", gates.runtime_ready);
  Tests.AssertFalse("normal entry closed", gates.normal_entry_open);
  Tests.AssertFalse("post-reset entry closed", gates.post_reset_entry_open);
  Tests.AssertFalse("reset worker inactive", gates.mode_reset_active);
  Tests.AssertFalse("mirror repair inactive", gates.mirror_repair_active);
  Tests.AssertFalse("anchor refresh inactive", gates.anchor_refresh_active);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

// Right after RunModeResetCycle committed the anchorless epoch, the EA parks at
// WAIT_ANCHOR_BOOTSTRAP. The POST_RESET worker must be the one that runs.
void RunPostResetAfterCommit()
{
  Tests.BeginTest("post-reset commit authorizes the POST_RESET Initial Entry only");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
    true,
    TGK_GRID_POST_RESET_IDLE);

  Tests.AssertTrue("management runtime is usable", gates.runtime_ready);
  Tests.AssertTrue(
    "POST_RESET Initial Entry is authorized",
    gates.post_reset_entry_open);
  Tests.AssertFalse("Normal Entry stays closed", gates.normal_entry_open);
  Tests.AssertFalse("reset worker inactive", gates.mode_reset_active);
  Tests.AssertFalse("mirror repair inactive", gates.mirror_repair_active);
  Tests.AssertFalse("anchor refresh inactive", gates.anchor_refresh_active);

  // The historical condition (post_reset_active && normal entry gate) can never
  // be true here; that is exactly the defect this suite prevents from returning.
  Tests.AssertFalse(
    "Normal Entry gate is unrelated to the POST_RESET authorization",
    gates.normal_entry_open && gates.post_reset_entry_open);
  Tests.EndTest();
}

// A restart inside the anchorless epoch restores the same POST_RESET state and
// must keep the Initial Entry authorized while Normal Entry stays closed.
void RunRestartWhileAnchorless()
{
  Tests.BeginTest("restart while anchorless authorizes the POST_RESET Initial Entry");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
    true,
    TGK_GRID_POST_RESET_IDLE);

  Tests.AssertTrue("management runtime is usable", gates.runtime_ready);
  Tests.AssertTrue(
    "POST_RESET Initial Entry is authorized after restart",
    gates.post_reset_entry_open);
  Tests.AssertFalse("Normal Entry stays closed after restart", gates.normal_entry_open);
  Tests.EndTest();
}

// Every in-flight POST_RESET state still owes the Anchor, so the worker keeps
// its authorization to advance or resolve the captured evidence.
void RunPostResetEvidenceStatesRemainAuthorized()
{
  Tests.BeginTest("in-flight POST_RESET states keep their authorization");

  ENUM_TGK_GRID_POST_RESET_STATUS statuses[3];
  statuses[0] = TGK_GRID_POST_RESET_REQUEST_UNRESOLVED;
  statuses[1] = TGK_GRID_POST_RESET_RESOLUTION_PENDING;
  statuses[2] = TGK_GRID_POST_RESET_FILL_PENDING;

  for(int index = 0; index < 3; index++)
  {
    STGKGridRuntimeGateState gates = Resolve(
      TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
      true,
      statuses[index]);
    Tests.AssertTrue("POST_RESET worker authorized", gates.post_reset_entry_open);
    Tests.AssertFalse("Normal Entry still closed", gates.normal_entry_open);
  }

  Tests.EndTest();
}

// Once ANCHOR_BOOTSTRAP is durable the runtime has nothing left to send, and
// the Normal Entry gate waits for the Mirror read-back.
void RunAnchorBootstrappedClosesPostResetEntry()
{
  Tests.BeginTest("bootstrapped POST_RESET runtime stops authorizing requests");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
    false,
    TGK_GRID_POST_RESET_BOOTSTRAPPED);

  Tests.AssertFalse("no POST_RESET request is authorized", gates.post_reset_entry_open);
  Tests.AssertFalse("Normal Entry still waits for the Mirror", gates.normal_entry_open);
  Tests.EndTest();
}

// A POST_RESET runtime that failed closed, or never initialized, never sends.
void RunPostResetFailureIsClosed()
{
  Tests.BeginTest("POST_RESET failure or absence never authorizes a request");

  STGKGridRuntimeGateState blocked = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
    false,
    TGK_GRID_POST_RESET_BLOCKED);
  Tests.AssertFalse("blocked runtime sends nothing", blocked.post_reset_entry_open);

  STGKGridRuntimeGateState error = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_ANCHOR_BOOTSTRAP,
    true,
    TGK_GRID_POST_RESET_RECOVERY_ERROR);
  Tests.AssertFalse("recovery error sends nothing", error.post_reset_entry_open);
  Tests.AssertFalse("recovery error does not open Normal Entry", error.normal_entry_open);

  Tests.EndTest();
}

// §8.6: the post-ANCHOR_BOOTSTRAP Mirror refresh failure blocks only new
// entries; management and the refresh worker keep running.
void RunAnchorRefreshPending()
{
  Tests.BeginTest("anchor Mirror refresh pending blocks new entries only");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_ANCHOR_MIRROR_REFRESH_PENDING,
    false,
    TGK_GRID_POST_RESET_BOOTSTRAPPED);

  Tests.AssertTrue("management runtime keeps running", gates.runtime_ready);
  Tests.AssertTrue("anchor refresh owns the entry gate", gates.anchor_refresh_active);
  Tests.AssertFalse("Normal Entry stays closed", gates.normal_entry_open);
  Tests.AssertFalse("no POST_RESET request", gates.post_reset_entry_open);
  Tests.EndTest();
}

// Only an anchored, Mirror-proven Bootstrap status opens Normal Entry.
void RunReadyOpensNormalEntry()
{
  Tests.BeginTest("a Mirror-proven anchored status opens Normal Entry");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_READY,
    false,
    TGK_GRID_POST_RESET_BOOTSTRAPPED);

  Tests.AssertTrue("runtime ready", gates.runtime_ready);
  Tests.AssertTrue("Normal Entry open", gates.normal_entry_open);
  Tests.AssertFalse("no POST_RESET request", gates.post_reset_entry_open);
  Tests.EndTest();
}

// The WP-06C.1 fresh Initial Entry path still uses the Normal Entry gate.
void RunWaitInitialEntry()
{
  Tests.BeginTest("a fresh instance keeps the WP-06C.1 Initial Entry gate");

  STGKGridRuntimeGateState gates = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_INITIAL_ENTRY,
    false,
    TGK_GRID_POST_RESET_BLOCKED);

  Tests.AssertTrue("runtime ready", gates.runtime_ready);
  Tests.AssertTrue("Normal Entry path open", gates.normal_entry_open);
  Tests.AssertFalse("no POST_RESET request", gates.post_reset_entry_open);
  Tests.EndTest();
}

// A pending reset and a pending Mirror repair each own the cycle exclusively.
void RunSerializedMaintenanceStatuses()
{
  Tests.BeginTest("maintenance statuses enable exactly one worker");

  STGKGridRuntimeGateState reset = Resolve(
    TGK_GRID_BOOTSTRAP_PENDING_MODE_RESET,
    false,
    TGK_GRID_POST_RESET_BLOCKED);
  Tests.AssertTrue("reset worker active", reset.mode_reset_active);
  Tests.AssertFalse("reset worker does not make the runtime ready", reset.runtime_ready);
  Tests.AssertFalse("no Normal Entry during reset", reset.normal_entry_open);
  Tests.AssertFalse("no POST_RESET request during reset", reset.post_reset_entry_open);

  STGKGridRuntimeGateState repair = Resolve(
    TGK_GRID_BOOTSTRAP_WAIT_MIRROR_REPAIR,
    false,
    TGK_GRID_POST_RESET_BLOCKED);
  Tests.AssertTrue("mirror repair active", repair.mirror_repair_active);
  Tests.AssertFalse("repair does not make the runtime ready", repair.runtime_ready);
  Tests.AssertFalse("no Normal Entry during repair", repair.normal_entry_open);

  Tests.EndTest();
}

// Every terminal failure and every unknown status keeps all gates closed.
void RunFailClosedStatuses()
{
  Tests.BeginTest("blocked, recovery error and unknown statuses fail closed");

  STGKGridRuntimeGateState blocked = Resolve(
    TGK_GRID_BOOTSTRAP_BLOCKED,
    true,
    TGK_GRID_POST_RESET_IDLE);
  AssertAllClosed(blocked);

  STGKGridRuntimeGateState recovery = Resolve(
    TGK_GRID_BOOTSTRAP_RECOVERY_ERROR,
    true,
    TGK_GRID_POST_RESET_IDLE);
  AssertAllClosed(recovery);

  STGKGridRuntimeGateState gates;
  Tests.AssertFalse(
    "an unknown status is refused",
    TGKGridResolveRuntimeGates(
      (ENUM_TGK_GRID_BOOTSTRAP_STATUS)99,
      true,
      TGK_GRID_POST_RESET_IDLE,
      gates));
  AssertAllClosed(gates);

  Tests.EndTest();
}

int OnInit()
{
  Tests.BeginSuite("TGK Grid EA runtime gates");

  RunPostResetAfterCommit();
  RunRestartWhileAnchorless();
  RunPostResetEvidenceStatesRemainAuthorized();
  RunAnchorBootstrappedClosesPostResetEntry();
  RunPostResetFailureIsClosed();
  RunAnchorRefreshPending();
  RunReadyOpensNormalEntry();
  RunWaitInitialEntry();
  RunSerializedMaintenanceStatuses();
  RunFailClosedStatuses();

  Tests.EndSuite();
  return INIT_SUCCEEDED;
}

void OnTick()
{
}
