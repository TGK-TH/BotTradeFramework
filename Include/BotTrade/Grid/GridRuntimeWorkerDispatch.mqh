#ifndef BOTTRADE_GRID_RUNTIME_WORKER_DISPATCH_MQH
#define BOTTRADE_GRID_RUNTIME_WORKER_DISPATCH_MQH

#include <BotTrade/Grid/GridRuntimeGates.mqh>

// WP-06D Architecture §8.6 / §9: the single serialized worker dispatch of the
// EA. OnTick() and OnTimer() both reach exactly this function through
// RunRuntimeCycle(), and the WP-06D no-trade tests call the same function, so
// the worker order and the exclusive ownership of a cycle while the Lifecycle
// Mirror repair is pending cannot diverge between production and test.
//
// This component decides and invokes only. Which code performs the work stays
// behind CTGKGridRuntimeWorkerPort, so the EA keeps its account-specific,
// trade-capable workers and a test can supply fake, no-trade ones: the seam
// itself gains no trade capability.

// The worker that owns one runtime cycle.
enum ENUM_TGK_GRID_RUNTIME_WORKER
{
  TGK_GRID_RUNTIME_WORKER_NONE = 0,       // no worker may run this cycle
  TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR,  // Lifecycle Mirror repair only
  TGK_GRID_RUNTIME_WORKER_MODE_RESET,     // Mode Reset only
  TGK_GRID_RUNTIME_WORKER_RUNTIME         // the ordered runtime-ready chain
};

// The workers of one cycle. The EA implements them with its real components;
// a no-trade test implements them with fake adapters. Neither the order nor the
// early return lives here.
class CTGKGridRuntimeWorkerPort
{
public:
  virtual void OnMirrorRepairCycle() {}
  virtual void OnModeResetCycle() {}
  virtual void OnRuntimeWorkers() {}
};

// Runs exactly one worker and returns which one owned the cycle.
//
// Order (unchanged from the approved architecture):
//   1. Mirror repair pending  -> one repair cycle, then return;
//   2. Mode Reset pending     -> one reset cycle, then return;
//   3. runtime not ready or a Deal recovery error -> no worker at all;
//   4. otherwise              -> the ordered runtime-ready chain.
//
// While the Mirror repair gate is active no other worker can be reached: the
// function returns immediately after the repair worker, so a second worker can
// only run on a later invocation of this same serialized cycle.
ENUM_TGK_GRID_RUNTIME_WORKER TGKGridRunSerializedRuntimeCycle(
  const STGKGridRuntimeGateState &gates,
  bool deal_recovery_error,
  CTGKGridRuntimeWorkerPort &workers)
{
  if(gates.mirror_repair_active)
  {
    workers.OnMirrorRepairCycle();
    return TGK_GRID_RUNTIME_WORKER_MIRROR_REPAIR;
  }

  if(gates.mode_reset_active)
  {
    workers.OnModeResetCycle();
    return TGK_GRID_RUNTIME_WORKER_MODE_RESET;
  }

  if(!gates.runtime_ready || deal_recovery_error)
    return TGK_GRID_RUNTIME_WORKER_NONE;

  workers.OnRuntimeWorkers();
  return TGK_GRID_RUNTIME_WORKER_RUNTIME;
}

#endif
