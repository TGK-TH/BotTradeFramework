#ifndef BOTTRADE_GRID_TYPES_MQH
#define BOTTRADE_GRID_TYPES_MQH

// Grid direction is the requested direction for this Grid Instance.
// V1 receives it from Inputs; V2 can update it from an EMA strategy.
enum ENUM_TGK_GRID_MODE
{
  TGK_GRID_MODE_BUY = 0,
  TGK_GRID_MODE_SELL = 1
};

// High-level lifecycle state. Order execution is intentionally not implemented here.
enum ENUM_TGK_GRID_STATE
{
  TGK_GRID_STATE_WAIT_INITIAL_ENTRY = 0,
  TGK_GRID_STATE_ACTIVE,
  TGK_GRID_STATE_RESET_CLOSE_OLD,
  TGK_GRID_STATE_RESET_REBUILD,
  TGK_GRID_STATE_RECOVERY_ERROR
};

// Why a running Grid is being reset.
enum ENUM_TGK_GRID_RESET_REASON
{
  TGK_GRID_RESET_NONE = 0,
  TGK_GRID_RESET_MODE_CHANGED,
  TGK_GRID_RESET_STEP_CHANGED,
  TGK_GRID_RESET_MAGIC_CHANGED
};

// State for one price level in the Grid.
// WAIT_RETURN is a legacy persisted value only: its numeric slot is reserved
// and must not be reused, but it is never written by new state transitions.
enum ENUM_TGK_GRID_LEVEL_STATE
{
  TGK_GRID_LEVEL_READY = 0,
  TGK_GRID_LEVEL_ACTIVE = 1,
  TGK_GRID_LEVEL_WAIT_RETURN = 2,
  TGK_GRID_LEVEL_WAIT_ACTIVATION = 3
};

// Normalizes legacy persisted states into the operational state model.
// WAIT_RETURN is consolidated into READY; every other value is unchanged.
ENUM_TGK_GRID_LEVEL_STATE TGKGridNormalizeLevelState(
  ENUM_TGK_GRID_LEVEL_STATE state)
{
  return (state == TGK_GRID_LEVEL_WAIT_RETURN)
         ? TGK_GRID_LEVEL_READY
         : state;
}

// Level counts implied by the Anchor position inside the Bounds. The Engine,
// the canonical Initial Bootstrap and the WP-06C.1 runtime all use this one
// rule so no caller can invent a divergent Grid size.
bool TGKGridComputeLevelCounts(
  double lower_bound,
  double upper_bound,
  double anchor_price,
  double grid_step_price,
  int &lower_count,
  int &upper_count,
  int &total_count)
{
  lower_count = 0;
  upper_count = 0;
  total_count = 0;
  if(!MathIsValidNumber(lower_bound) ||
     !MathIsValidNumber(upper_bound) ||
     !MathIsValidNumber(anchor_price) ||
     !MathIsValidNumber(grid_step_price) ||
     grid_step_price <= 0.0 ||
     lower_bound <= 0.0 ||
     upper_bound <= 0.0 ||
     lower_bound > anchor_price ||
     anchor_price > upper_bound)
    return false;

  double epsilon = grid_step_price * 0.000000001;
  lower_count = (int)MathFloor(
    (anchor_price - lower_bound + epsilon) / grid_step_price);
  upper_count = (int)MathFloor(
    (upper_bound - anchor_price + epsilon) / grid_step_price);
  total_count = lower_count + upper_count + 1;
  return total_count > 1 && total_count <= 1000;
}

// Deterministic Grid Level prices, measured from the Anchor outward to each
// Bound. The Engine and the canonical Initial Bootstrap both call this one
// function so Grid geometry never has two divergent formulas.
// Output order: lower-side levels from lowest price toward the Anchor, then
// upper-side levels from the Anchor toward the highest price.
bool TGKGridBuildLevelPrices(
  double anchor_price,
  double grid_step_price,
  double lower_bound,
  double upper_bound,
  int expected_level_count,
  double &prices[])
{
  ArrayResize(prices, 0);
  if(!MathIsValidNumber(anchor_price) ||
     !MathIsValidNumber(grid_step_price) ||
     !MathIsValidNumber(lower_bound) ||
     !MathIsValidNumber(upper_bound) ||
     grid_step_price <= 0.0 ||
     lower_bound <= 0.0 ||
     upper_bound <= 0.0 ||
     lower_bound > upper_bound ||
     anchor_price < lower_bound ||
     anchor_price > upper_bound ||
     expected_level_count < 0)
    return false;

  double epsilon = grid_step_price * 0.000000001;
  int lower_count = (int)MathFloor(
    (anchor_price - lower_bound + epsilon) / grid_step_price);
  int upper_count = (int)MathFloor(
    (upper_bound - anchor_price + epsilon) / grid_step_price);
  int total_count = lower_count + upper_count;

  if(total_count != expected_level_count ||
     ArrayResize(prices, total_count) != total_count)
    return false;

  int output_index = 0;

  // Store lower-side levels from lowest price toward Anchor.
  for(int step_index = lower_count - 1; step_index >= 0; step_index--)
  {
    prices[output_index] =
      anchor_price - grid_step_price * (step_index + 1);
    output_index++;
  }

  // Store upper-side levels from Anchor toward highest price.
  for(int step_index = 0; step_index < upper_count; step_index++)
  {
    prices[output_index] =
      anchor_price + grid_step_price * (step_index + 1);
    output_index++;
  }

  return output_index == total_count;
}

// Initial Level state relative to the reference price. A BUY Grid activates
// levels at/above the reference price; a SELL Grid activates levels at/below
// it. The Rule is shared so the Engine and the Initial Bootstrap agree.
ENUM_TGK_GRID_LEVEL_STATE TGKGridInitialLevelState(
  ENUM_TGK_GRID_MODE mode,
  double level_price,
  double reference_price)
{
  if(mode == TGK_GRID_MODE_BUY)
    return (level_price >= reference_price)
           ? TGK_GRID_LEVEL_WAIT_ACTIVATION
           : TGK_GRID_LEVEL_READY;

  return (level_price <= reference_price)
         ? TGK_GRID_LEVEL_WAIT_ACTIVATION
         : TGK_GRID_LEVEL_READY;
}

// WP-06D Lifecycle Mirror schema versions. Schema 1 is the legacy set that
// carries no Bounds or Config Epoch evidence; schema 2 adds both so a Mirror
// written after a committed Mode Reset can be compared field by field.
#define TGK_GRID_MIRROR_SCHEMA_LEGACY 1
#define TGK_GRID_MIRROR_SCHEMA_CURRENT 2

// Persisted state for one Grid Instance.
// Keep this structure strategy-neutral so V1 and V2 can share the Grid Engine.
// "mirror_schema_version" reports which schema Restore() actually read; it is
// never written as an independent field.
struct STGKGridInstanceData
{
  string instance_id;
  string symbol;
  long magic_number;

  ENUM_TGK_GRID_MODE mode;
  ENUM_TGK_GRID_STATE state;

  double anchor_price;
  double grid_step_price;
  double fixed_lot;

  ENUM_TGK_GRID_RESET_REASON reset_reason;
  ENUM_TGK_GRID_MODE pending_mode;
  double pending_grid_step_price;
  long pending_magic_number;

  int level_count;
  datetime last_state_change;

  // WP-06D Mirror Schema 2. Schema 1 restores both Bounds and the Config Epoch
  // as 0 and must never be treated as proof that those values match.
  long mirror_schema_version;
  double lower_bound;
  double upper_bound;
  long config_epoch;
};

#endif
