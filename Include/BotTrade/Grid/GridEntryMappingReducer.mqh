#ifndef BOTTRADE_GRID_ENTRY_MAPPING_REDUCER_MQH
#define BOTTRADE_GRID_ENTRY_MAPPING_REDUCER_MQH

#include <BotTrade/Grid/GridTypes.mqh>
#include <BotTrade/Grid/GridEntryMappingStorage.mqh>

// Typed payload version is independent from the outer Journal record schema.
#define TGK_GRID_MAPPING_PAYLOAD_VERSION "v1"

// D-06-04 advanced the STATE Snapshot payload to v2 for the canonical Fixed
// STATE v3 carries Deal Association v2 and finalization evidence. STATE v4
// adds the durable Request timestamp and retains finalized Deal evidence after
// Mapping so late callbacks can be checked after Snapshot restore.
#define TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION "v4"
// WP-06C.1 STATE v5 adds the Initial Intent request-time configuration to the
// Request row while keeping STATE v1-v4 readable. This payload version is
// independent of the outer Snapshot Storage envelope version.
// WP-06D STATE v6 adds has_anchor plus the complete pending Mode Reset target
// and the last committed reset key. STATE v1-v5 remain readable; a legacy
// Snapshot can only describe an anchored epoch, so has_anchor is inferred from
// anchor > 0 and no pending reset exists.
#define TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION "v6"
#define TGK_GRID_MAPPING_STATE_INITIAL_PAYLOAD_VERSION "v5"
#define TGK_GRID_MAPPING_STATE_DEAL_V2_PAYLOAD_VERSION "v3"
#define TGK_GRID_MAPPING_STATE_FIXED_LOT_PAYLOAD_VERSION "v2"
#define TGK_GRID_MAPPING_STATE_LEGACY_PAYLOAD_VERSION "v1"

// WP-06B typed payloads. Deal Association v2 is a new version of record type 3;
// ENTRY_ORDER_FINALIZED is a dedicated record type 7 carried only by Journal
// schema v3. Neither LIFECYCLE_UPDATE nor unrelated payload versions changed.
#define TGK_GRID_MAPPING_DEAL_PAYLOAD_VERSION "v2"
#define TGK_GRID_MAPPING_ENTRY_INTENT_PAYLOAD_VERSION "v3"
#define TGK_GRID_MAPPING_ENTRY_INTENT_LEGACY_TYPED_PAYLOAD_VERSION "v2"
// WP-06C.1 Initial Intent payload v4 carries the complete immutable
// request-time configuration. v3 remains readable for Requests written before
// WP-06C.1, but such a Request has no captured configuration and can never be
// bootstrapped.
#define TGK_GRID_MAPPING_INITIAL_ENTRY_PAYLOAD_VERSION "v4"
// WP-06D POST_RESET Initial Intent. Same 17-field layout as v4 but it is legal
// only against an anchorless canonical epoch > 0 and its configuration must
// equal the committed canonical projection.
#define TGK_GRID_MAPPING_INITIAL_ENTRY_POST_RESET_PAYLOAD_VERSION "v5"
#define TGK_GRID_MAPPING_INITIAL_ENTRY_RESOLVED_PAYLOAD_VERSION "v1"
#define TGK_GRID_MAPPING_INITIAL_BOOTSTRAP_PAYLOAD_VERSION "v1"

// WP-06D Mode Reset canonical records. Record types 10-12 are carried only by
// Journal envelope schema 5 and Snapshot envelope schema 3.
#define TGK_GRID_MAPPING_MODE_RESET_PAYLOAD_VERSION "v1"
#define TGK_GRID_MAPPING_MODE_RESET_REQUESTED_TOKEN "MODE_RESET_REQUESTED"
#define TGK_GRID_MAPPING_MODE_RESET_COMMITTED_TOKEN "MODE_RESET_COMMITTED"
#define TGK_GRID_MAPPING_ANCHOR_BOOTSTRAP_TOKEN "ANCHOR_BOOTSTRAP"
#define TGK_GRID_MAPPING_ANCHOR_BOOTSTRAP_PAYLOAD_VERSION "v1"
#define TGK_GRID_MAPPING_PRE_CONFIG_EPOCH 0
#define TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH 1
#define TGK_GRID_MAPPING_FINALIZATION_PAYLOAD_VERSION "v1"
#define TGK_GRID_MAPPING_FINALIZATION_NO_POSITION "-"
#define TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY "ENTRY"
#define TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY "INITIAL_ENTRY"
#define TGK_GRID_FIXED_LOT_MIGRATION_SCHEMA_VERSION 1
#define TGK_GRID_FIXED_LOT_ABSENT_TOKEN "-"

// Number of decimals carried by a volume step, capped at the framework limit.
int TGKGridVolumeDigits(double step)
{
  int digits = 0;
  double scaled = step;
  while(digits < 8 && MathAbs(scaled - MathRound(scaled)) > 0.0000001)
  {
    scaled *= 10.0;
    digits++;
  }
  return digits;
}

// Fixed Lot must be a positive, step-aligned volume inside the Symbol volume
// limits. The normalized value is the authoritative persisted representation.
bool TGKGridNormalizeFixedLot(
  string symbol,
  double lot,
  double &normalized,
  int &volume_digits)
{
  normalized = 0.0;
  volume_digits = 0;

  if(symbol == "" || !MathIsValidNumber(lot) || lot <= 0.0)
    return false;

  double min_volume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
  double max_volume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
  double step = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
  if(!MathIsValidNumber(min_volume) ||
     !MathIsValidNumber(max_volume) ||
     !MathIsValidNumber(step) ||
     min_volume <= 0.0 ||
     step <= 0.0 ||
     max_volume < min_volume)
    return false;

  volume_digits = TGKGridVolumeDigits(step);
  normalized = NormalizeDouble(lot, volume_digits);
  if(normalized <= 0.0 ||
     normalized < min_volume - step * 0.0000001 ||
     normalized > max_volume + step * 0.0000001)
    return false;

  // The requested Lot must already be at Symbol volume precision; rounding an
  // arbitrary value into a valid volume is never an implicit conversion.
  if(MathAbs(lot - normalized) > step * 0.0000001)
    return false;

  double step_count = normalized / step;
  if(MathAbs(step_count - MathRound(step_count)) > 0.0000001)
    return false;

  return true;
}

// Deterministic migration key derived from the canonical identity plus the
// source Config Epoch and migration schema version. The projection retains it
// after Journal rotation, so duplicate/conflict detection survives compaction.
string TGKGridFixedLotMigrationKey(
  string instance_id,
  long magic_number,
  long source_config_epoch)
{
  return StringFormat(
    "FLM%d_%s_%I64d_%I64d",
    TGK_GRID_FIXED_LOT_MIGRATION_SCHEMA_VERSION,
    instance_id,
    magic_number,
    source_config_epoch);
}

// Validate a persisted migration key and recover the epoch at which the
// migration was created. The source epoch is immutable even when later
// RESET_COMMITTED records advance the current configuration epoch.
bool TGKGridParseFixedLotMigrationKey(
  string migration_key,
  string instance_id,
  long magic_number,
  long &source_config_epoch)
{
  source_config_epoch = 0;
  string prefix = StringFormat(
    "FLM%d_%s_%I64d_",
    TGK_GRID_FIXED_LOT_MIGRATION_SCHEMA_VERSION,
    instance_id,
    magic_number);
  if(StringFind(migration_key, prefix) != 0)
    return false;

  string epoch_text = StringSubstr(migration_key, StringLen(prefix));
  int length = StringLen(epoch_text);
  if(length <= 0)
    return false;
  for(int index = 0; index < length; index++)
  {
    ushort character = StringGetCharacter(epoch_text, index);
    if(character < '0' || character > '9')
      return false;
  }

  long parsed_epoch = StringToInteger(epoch_text);
  if(parsed_epoch <= 0 ||
     StringFormat("%I64d", parsed_epoch) != epoch_text ||
     migration_key != TGKGridFixedLotMigrationKey(
       instance_id, magic_number, parsed_epoch))
    return false;

  source_config_epoch = parsed_epoch;
  return true;
}

struct STGKGridMappingRequestState
{
  string request_id;
  string mode;
  string target_kind;
  int level_index;
  double requested_volume;
  long config_epoch;
  string execution_outcome;
  string order_ticket;
  string deal_ticket;
  bool has_execution_result;
  bool unresolved;
  // WP-06B: a typed Request projection distinguishes a normal Entry Request
  // from a pre-configuration INITIAL_ENTRY without inventing a Config Epoch for
  // Initial Intent (B-MJ-07).
  string request_type;
  // Server timestamp captured immediately before the Entry Intent is
  // persisted and the market request is sent. Legacy v1/v2 intents carry 0
  // and cannot be correlated by WP-06B.
  long request_time_ms;
  // WP-06C.1 D-06-08 immutable request-time configuration captured in a
  // pre-configuration INITIAL_ENTRY. It is in-flight evidence only; only an
  // atomic INITIAL_BOOTSTRAP promotes it into the canonical configuration.
  bool has_initial_config;
  double initial_lower_bound;
  double initial_upper_bound;
  double initial_grid_step;
  double initial_fixed_lot;
  // Durable terminal Order / fill-set finalization projection (B-CR-01).
  bool order_finalized;
  bool no_fill;
  string final_order_state;
  string final_position_identifier;
  int final_deal_count;
  double final_volume;
  double final_vwap;
  long final_time_ms;
};

// Versioned Deal Association evidence. Legacy v1 evidence carries only the
// Request/Deal/Position Identifier/Volume tuple and is marked as incomplete so
// it can never authorize a finalization or a Position Mapping.
struct STGKGridMappingDealState
{
  string request_id;
  string order_ticket;
  string deal_ticket;
  string position_identifier;
  string symbol;
  long magic_number;
  string deal_entry;
  string deal_type;
  double volume;
  double price;
  long deal_time_ms;
  bool has_full_evidence;
};

// Read-only completed-fill projection for WP-06C. It never mutates evidence and
// never performs a Mapping or Bootstrap.
struct STGKGridCompletedFillProjection
{
  string request_id;
  string request_type;
  string target_kind;
  int level_index;
  string order_ticket;
  string position_identifier;
  int deal_count;
  double aggregate_volume;
  double fill_price;
  bool finalized;
  bool no_fill;
};

// WP-06C.1 read-only projection of a pre-configuration INITIAL_ENTRY Request.
// It reports the captured configuration and the durable execution/finalization
// evidence without ever prompting a Bootstrap or a new Request.
struct STGKGridInitialIntentProjection
{
  bool present;
  string request_id;
  string mode;
  string order_ticket;
  long request_time_ms;
  double requested_volume;
  bool has_config;
  double lower_bound;
  double upper_bound;
  double grid_step;
  double fixed_lot;
  bool has_execution_result;
  bool accepted_outcome;
  bool has_positive_order_ticket;
  bool order_finalized;
  bool no_fill;
  int final_deal_count;
  double final_volume;
  double final_vwap;
  string final_position_identifier;
  bool unresolved;
  // WP-06D: the Config Epoch the Initial Intent targets. 0 is FRESH,
  // > 0 is POST_RESET against the committed anchorless configuration.
  long config_epoch;
  bool post_reset;
};

struct STGKGridMappingPositionState
{
  string request_id;
  string symbol;
  long magic_number;
  string target_kind;
  int level_index;
  string position_identifier;
  string position_ticket;
  double volume;
  long config_epoch;
};

struct STGKGridMappingLevelState
{
  long config_epoch;
  int level_index;
  ENUM_TGK_GRID_LEVEL_STATE state;
};

// Typed read-only projection of one committed Position Mapping. Runtime
// Restore consumes this instead of re-deriving Mapping identity from Order
// Comments, prices or the operational Ticket. Position Identifier stays the
// canonical identity; the Ticket is only its current operational handle.
struct STGKGridPositionMappingProjection
{
  string position_identifier;
  string position_ticket;
  double remaining_volume;
  string symbol;
  long magic_number;
  string instance_id;
  string target_kind;
  int level_index;
  long config_epoch;
};

// Typed read-only projection of the committed Grid configuration. Runtime
// Hydration validates its requested configuration against this canonical
// projection, so the persisted configuration stays the only authority.
// "persisted_level_count" includes the Anchor, so the Engine Level count is
// one less than this value.
struct STGKGridPersistedConfigProjection
{
  string instance_id;
  string symbol;
  long magic_number;
  ENUM_TGK_GRID_MODE mode;
  double anchor_price;
  double grid_step;
  double lower_bound;
  double upper_bound;
  int persisted_level_count;
  long config_epoch;
  // WP-06D: false means the configuration is committed but no Anchor exists
  // yet (a post-Mode-Reset anchorless epoch). "identical to the anchor being
  // 0" is NOT used as the only signal.
  bool has_anchor;
  // D-06-04 canonical Fixed Lot. Absence is an explicit state, never a
  // default Lot value. "fixed_lot_migration_key" is "-" when the Lot came
  // from a later Initial Bootstrap instead of a legacy migration.
  bool has_fixed_lot;
  double fixed_lot;
  string fixed_lot_migration_key;
};

// Read-only projection of a durable, not yet committed Mode Reset intent.
struct STGKGridPendingModeResetProjection
{
  bool present;
  string reset_key;
  long source_epoch;
  ENUM_TGK_GRID_MODE target_mode;
  double target_grid_step;
  double target_lower_bound;
  double target_upper_bound;
};

enum ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS
{
  TGK_GRID_MAPPING_STATUS_NORMAL = 0,
  TGK_GRID_MAPPING_STATUS_MAINTENANCE_ERROR,
  TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR
};

#define TGK_GRID_MAPPING_MAX_LEVELS 1000
#define TGK_GRID_MAPPING_MAX_POSITIONS 1000
#define TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST 256
#define TGK_GRID_MAPPING_MAX_DURABLE_DEALS 1000
#define TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES 16777216
#define TGK_GRID_MAPPING_MAX_STRING_FIELD_BYTES 4096
#define TGK_GRID_MAPPING_MAX_RECORD_BYTES 65536
#define TGK_GRID_MAPPING_MAX_RECONCILIATION_EVENTS TGK_GRID_MAPPING_MAX_POSITIONS

// Deterministically reduces typed Journal events into the current mapping state.
// It has no Trade API dependency and never reads Order Comments.
class CTGKGridEntryMappingReducer
{
private:
  string m_symbol;
  string m_instance_id;
  long m_magic_number;
  long m_last_sequence;
  long m_config_epoch;
  string m_mode;
  double m_grid_step;
  double m_lower_bound;
  double m_upper_bound;
  double m_anchor_price;
  int m_level_count;
  int m_lower_level_count;
  int m_upper_level_count;
  bool m_has_fixed_lot;
  double m_fixed_lot;
  string m_fixed_lot_migration_key;
  // WP-06D canonical Mode Reset projection. The pending target is durable
  // intent only; it never changes the committed configuration until the
  // MODE_RESET_COMMITTED record is applied.
  bool m_has_anchor;
  string m_last_mode_reset_key;
  bool m_pending_mode_reset;
  string m_pending_reset_key;
  long m_pending_source_epoch;
  string m_pending_mode;
  double m_pending_grid_step;
  double m_pending_lower_bound;
  double m_pending_upper_bound;
  bool m_initialized;
  bool m_failed;
  ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS m_recovery_status;
  bool m_restore_failure_injected;
  ENUM_TGK_GRID_LEVEL_STATE m_anchor_state;

  STGKGridMappingRequestState m_requests[];
  STGKGridMappingDealState m_deals[];
  STGKGridMappingPositionState m_positions[];
  STGKGridMappingLevelState m_levels[];

  bool IsToken(string value)
  {
    int length = StringLen(value);
    if(length <= 0)
      return false;

    for(int i = 0; i < length; i++)
    {
      ushort c = StringGetCharacter(value, i);
      bool valid = (c >= 'A' && c <= 'Z') ||
                   (c >= 'a' && c <= 'z') ||
                   (c >= '0' && c <= '9') ||
                   c == '_' || c == '-';
      if(!valid)
        return false;
    }
    return true;
  }

  bool IsSnapshotStringFieldValid(string value)
  {
    uchar bytes[];
    int byte_count = StringToCharArray(
      value,
      bytes,
      0,
      WHOLE_ARRAY,
      CP_UTF8);
    if(byte_count <= 0)
      return false;
    return byte_count - 1 <= TGK_GRID_MAPPING_MAX_STRING_FIELD_BYTES;
  }

  bool ValidateSnapshotRecordFields(string record)
  {
    string fields[];
    int field_count = StringSplit(record, '|', fields);
    if(field_count <= 0)
      return false;
    for(int i = 0; i < field_count; i++)
    {
      if(!IsSnapshotStringFieldValid(fields[i]))
        return false;
    }
    return true;
  }

  string EncodeSnapshotRecord(string record)
  {
    if(!ValidateSnapshotRecordFields(record))
      return "";
    uchar bytes[];
    int byte_count = StringToCharArray(
      record,
      bytes,
      0,
      WHOLE_ARRAY,
      CP_UTF8);
    if(byte_count <= 0)
      return "";

    byte_count--;
    if(ArrayResize(bytes, byte_count) != byte_count)
      return "";
    if(byte_count * 2 + 1 > TGK_GRID_MAPPING_MAX_RECORD_BYTES)
      return "";

    string encoded;
    if(!StringInit(encoded, byte_count * 2, '0'))
      return "";

    string digits = "0123456789ABCDEF";
    for(int i = 0; i < byte_count; i++)
    {
      int value_byte = (int)bytes[i];
      StringSetCharacter(
        encoded,
        i * 2,
        StringGetCharacter(digits, value_byte >> 4));
      StringSetCharacter(
        encoded,
        i * 2 + 1,
        StringGetCharacter(digits, value_byte & 15));
    }
    return encoded;
  }

  bool DecodeSnapshotRecord(string encoded, string &record)
  {
    int length = StringLen(encoded);
    if((length % 2) != 0)
      return false;

    uchar bytes[];
    if(ArrayResize(bytes, length / 2) != length / 2)
      return false;

    for(int i = 0; i < length; i += 2)
    {
      ushort high = StringGetCharacter(encoded, i);
      ushort low = StringGetCharacter(encoded, i + 1);
      int high_value = (high >= '0' && high <= '9')
                       ? (int)(high - '0')
                       : ((high >= 'A' && high <= 'F')
                          ? (int)(high - 'A' + 10)
                          : ((high >= 'a' && high <= 'f')
                             ? (int)(high - 'a' + 10)
                             : -1));
      int low_value = (low >= '0' && low <= '9')
                      ? (int)(low - '0')
                      : ((low >= 'A' && low <= 'F')
                         ? (int)(low - 'A' + 10)
                         : ((low >= 'a' && low <= 'f')
                            ? (int)(low - 'a' + 10)
                            : -1));
      if(high_value < 0 || low_value < 0)
        return false;
      bytes[i / 2] = (uchar)(high_value * 16 + low_value);
    }

    record = CharArrayToString(bytes, 0, ArraySize(bytes), CP_UTF8);
    return true;
  }

  bool IsBooleanToken(string value)
  {
    return value == "0" || value == "1";
  }

  // CR-03: the Reducer must not carry its own rounding rule. It delegates to
  // the one canonical count helper in GridTypes.mqh so Runtime, Reducer and
  // Engine can never disagree near an integer step boundary.
  bool ComputeLevelCounts(
    double lower_bound,
    double upper_bound,
    double anchor_price,
    double grid_step,
    int &lower_count,
    int &upper_count,
    int &total_count)
  {
    lower_count = 0;
    upper_count = 0;
    total_count = 0;
    if(!TGKGridComputeLevelCounts(
      lower_bound,
      upper_bound,
      anchor_price,
      grid_step,
      lower_count,
      upper_count,
      total_count))
      return false;

    if(total_count > TGK_GRID_MAPPING_MAX_LEVELS)
    {
      lower_count = 0;
      upper_count = 0;
      total_count = 0;
      return false;
    }

    return true;
  }

  bool IsValidGridLevelIndexForCounts(
    int level_index,
    int lower_count,
    int upper_count)
  {
    if(level_index < 0)
      return false;
    return level_index < lower_count + upper_count;
  }

  bool IsValidGridLevelIndex(int level_index)
  {
    return IsValidGridLevelIndexForCounts(
      level_index,
      m_lower_level_count,
      m_upper_level_count);
  }

  int FindRequestInSnapshot(
    STGKGridMappingRequestState &requests[],
    string request_id)
  {
    for(int i = 0; i < ArraySize(requests); i++)
    {
      if(requests[i].request_id == request_id)
        return i;
    }
    return -1;
  }

  int FindPositionByIdentifierInSnapshot(
    STGKGridMappingPositionState &positions[],
    string position_identifier)
  {
    for(int i = 0; i < ArraySize(positions); i++)
    {
      if(positions[i].position_identifier == position_identifier)
        return i;
    }
    return -1;
  }

  int FindPositionByTicketInSnapshot(
    STGKGridMappingPositionState &positions[],
    string position_ticket)
  {
    for(int i = 0; i < ArraySize(positions); i++)
    {
      if(positions[i].position_ticket == position_ticket)
        return i;
    }
    return -1;
  }

  int FindPositionByTargetInSnapshot(
    STGKGridMappingPositionState &positions[],
    string target_kind,
    int level_index)
  {
    for(int i = 0; i < ArraySize(positions); i++)
    {
      if(positions[i].target_kind == target_kind &&
         positions[i].level_index == level_index)
        return i;
    }
    return -1;
  }

  bool IsDecimalString(string value, bool allow_zero = false)
  {
    int length = StringLen(value);
    if(length <= 0)
      return false;
    if(length > 1 && StringGetCharacter(value, 0) == '0')
      return false;

    for(int i = 0; i < length; i++)
    {
      ushort c = StringGetCharacter(value, i);
      if(c < '0' || c > '9')
        return false;
    }

    if(!allow_zero && value == "0")
      return false;
    return true;
  }

  bool IsSignedIntegerString(string value)
  {
    int length = StringLen(value);
    if(length <= 0)
      return false;

    int start = 0;
    if(StringGetCharacter(value, 0) == '-')
    {
      if(length == 1)
        return false;
      start = 1;
    }

    if(length - start > 1 && StringGetCharacter(value, start) == '0')
      return false;

    for(int i = start; i < length; i++)
    {
      ushort c = StringGetCharacter(value, i);
      if(c < '0' || c > '9')
        return false;
    }
    return true;
  }

  bool IsNumberString(string value, bool allow_negative = false)
  {
    int length = StringLen(value);
    if(length <= 0)
      return false;

    int start = 0;
    if(StringGetCharacter(value, 0) == '-')
    {
      if(!allow_negative || length == 1)
        return false;
      start = 1;
    }

    bool has_digit = false;
    bool has_dot = false;
    for(int i = start; i < length; i++)
    {
      ushort c = StringGetCharacter(value, i);
      if(c >= '0' && c <= '9')
      {
        has_digit = true;
        continue;
      }
      if(c == '.' && !has_dot)
      {
        has_dot = true;
        continue;
      }
      return false;
    }
    return has_digit;
  }

  bool ParsePositiveDouble(string value, double &parsed)
  {
    if(!IsNumberString(value))
      return false;
    parsed = StringToDouble(value);
    return MathIsValidNumber(parsed) && parsed > 0.0;
  }

  bool ParseSignedInteger(string value, int &parsed)
  {
    if(!IsSignedIntegerString(value))
      return false;
    long parsed_long = StringToInteger(value);
    if(parsed_long < -2147483647 || parsed_long > 2147483647)
      return false;
    parsed = (int)parsed_long;
    return StringFormat("%d", parsed) == value;
  }

  bool ParsePositiveLong(string value, long &parsed)
  {
    if(!IsDecimalString(value))
      return false;
    parsed = StringToInteger(value);
    return parsed > 0 && StringFormat("%I64d", parsed) == value;
  }

  bool ParseLongText(string value, long &parsed)
  {
    if(!IsSignedIntegerString(value))
      return false;
    parsed = StringToInteger(value);
    return StringFormat("%I64d", parsed) == value;
  }

  bool ParseMagic(string value, long &parsed)
  {
    if(!IsDecimalString(value, true))
      return false;
    parsed = StringToInteger(value);
    return parsed > 0 && StringFormat("%I64d", parsed) == value;
  }

  bool SplitPayload(
    string payload,
    string &fields[],
    int expected_count)
  {
    ArrayResize(fields, 0);
    int count = StringSplit(payload, '|', fields);
    if(count != expected_count)
      return false;
    if(fields[0] != TGK_GRID_MAPPING_PAYLOAD_VERSION)
      return false;
    for(int i = 0; i < count; i++)
    {
      if(fields[i] == "")
        return false;
    }
    return true;
  }

  int FindRequest(string request_id)
  {
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].request_id == request_id)
        return i;
    }
    return -1;
  }

  int FindDeal(string deal_ticket)
  {
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].deal_ticket == deal_ticket)
        return i;
    }
    return -1;
  }

  int FindPositionByIdentifier(string position_identifier)
  {
    for(int i = 0; i < ArraySize(m_positions); i++)
    {
      if(m_positions[i].position_identifier == position_identifier)
        return i;
    }
    return -1;
  }

  int FindPositionByTarget(string target_kind, int level_index)
  {
    for(int i = 0; i < ArraySize(m_positions); i++)
    {
      if(m_positions[i].target_kind == target_kind &&
         m_positions[i].level_index == level_index)
        return i;
    }
    return -1;
  }

  int FindPositionByTicket(string position_ticket)
  {
    for(int i = 0; i < ArraySize(m_positions); i++)
    {
      if(m_positions[i].position_ticket == position_ticket)
        return i;
    }
    return -1;
  }

  int FindLevel(int level_index)
  {
    for(int i = 0; i < ArraySize(m_levels); i++)
    {
      if(m_levels[i].config_epoch == m_config_epoch &&
         m_levels[i].level_index == level_index)
        return i;
    }
    return -1;
  }

  bool HasUnresolvedRequestInternal()
  {
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].unresolved)
        return true;
    }
    return false;
  }

  // A committed configuration and a healthy Recovery status are the minimum
  // preconditions for any Runtime Restore projection.
  bool IsRuntimeViewHealthy()
  {
    return m_initialized &&
           !m_failed &&
           m_recovery_status == TGK_GRID_MAPPING_STATUS_NORMAL &&
           m_config_epoch > 0;
  }

  // Pre-configuration INITIAL_ENTRY evidence is valid before any Config Epoch
  // exists, so the evidence projections use this narrower health check.
  bool IsEvidenceViewHealthy()
  {
    return m_initialized &&
           !m_failed &&
           m_recovery_status == TGK_GRID_MAPPING_STATUS_NORMAL;
  }

  void RemoveRequestAt(int index)
  {
    int count = ArraySize(m_requests);
    for(int i = index; i < count - 1; i++)
      m_requests[i] = m_requests[i + 1];
    ArrayResize(m_requests, count - 1);
  }

  void RemoveDealAt(int index)
  {
    int count = ArraySize(m_deals);
    for(int i = index; i < count - 1; i++)
      m_deals[i] = m_deals[i + 1];
    ArrayResize(m_deals, count - 1);
  }

  void RemovePositionAt(int index)
  {
    int count = ArraySize(m_positions);
    for(int i = index; i < count - 1; i++)
      m_positions[i] = m_positions[i + 1];
    ArrayResize(m_positions, count - 1);
  }

  void RemoveDealsForRequest(string request_id)
  {
    for(int i = ArraySize(m_deals) - 1; i >= 0; i--)
    {
      if(m_deals[i].request_id == request_id)
        RemoveDealAt(i);
    }
  }

  bool CopyRequests(
    STGKGridMappingRequestState &destination[],
    STGKGridMappingRequestState &source[])
  {
    int total = ArraySize(source);
    if(ArrayResize(destination, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      destination[index] = source[index];
    return true;
  }

  bool CopyDeals(
    STGKGridMappingDealState &destination[],
    STGKGridMappingDealState &source[])
  {
    int total = ArraySize(source);
    if(ArrayResize(destination, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      destination[index] = source[index];
    return true;
  }

  bool CopyPositions(
    STGKGridMappingPositionState &destination[],
    STGKGridMappingPositionState &source[])
  {
    int total = ArraySize(source);
    if(ArrayResize(destination, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      destination[index] = source[index];
    return true;
  }

  bool CopyLevels(
    STGKGridMappingLevelState &destination[],
    STGKGridMappingLevelState &source[])
  {
    int total = ArraySize(source);
    if(ArrayResize(destination, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      destination[index] = source[index];
    return true;
  }

  // A Reconciliation Batch must be all-or-nothing. Every mutable collection a
  // sub-event can touch is copied first, so a malformed or conflicting event
  // can never leave a prefix of the batch applied.
  bool BackupState(
    STGKGridMappingRequestState &requests[],
    STGKGridMappingDealState &deals[],
    STGKGridMappingPositionState &positions[],
    STGKGridMappingLevelState &levels[])
  {
    return CopyRequests(requests, m_requests) &&
           CopyDeals(deals, m_deals) &&
           CopyPositions(positions, m_positions) &&
           CopyLevels(levels, m_levels);
  }

  // Restores the pre-batch state. A false return means the rollback guarantee
  // could not be honoured, so the Caller must fail the Reducer closed instead
  // of continuing with a partially mutated state.
  bool RestoreState(
    STGKGridMappingRequestState &requests[],
    STGKGridMappingDealState &deals[],
    STGKGridMappingPositionState &positions[],
    STGKGridMappingLevelState &levels[],
    ENUM_TGK_GRID_LEVEL_STATE anchor_state,
    ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS recovery_status)
  {
    if(m_restore_failure_injected)
      return false;

    if(!CopyRequests(m_requests, requests) ||
       !CopyDeals(m_deals, deals) ||
       !CopyPositions(m_positions, positions) ||
       !CopyLevels(m_levels, levels))
      return false;

    m_anchor_state = anchor_state;
    m_recovery_status = recovery_status;
    return true;
  }

  bool SetLevelState(int level_index, ENUM_TGK_GRID_LEVEL_STATE state)
  {
    int index = FindLevel(level_index);
    if(index < 0)
    {
      index = ArraySize(m_levels);
      if(index >= TGK_GRID_MAPPING_MAX_LEVELS - 1)
      {
        m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
        return false;
      }
      if(ArrayResize(m_levels, index + 1) != index + 1)
        return false;
      m_levels[index].config_epoch = m_config_epoch;
      m_levels[index].level_index = level_index;
    }
    m_levels[index].state = TGKGridNormalizeLevelState(state);
    return true;
  }

  bool IsAcceptedOutcome(string outcome)
  {
    return outcome == "ACCEPTED" ||
           outcome == "PLACED" ||
           outcome == "DONE" ||
           outcome == "DONE_PARTIAL";
  }

  bool IsFailedOutcome(string outcome)
  {
    return outcome == "FAILED" ||
           outcome == "REJECTED" ||
           outcome == "MARKET_CLOSED";
  }

  bool ParseLevelState(
    string value,
    ENUM_TGK_GRID_LEVEL_STATE &state)
  {
    if(value == "READY")
      state = TGK_GRID_LEVEL_READY;
    else if(value == "ACTIVE")
      state = TGK_GRID_LEVEL_ACTIVE;
    else if(value == "WAIT_RETURN")
      state = TGK_GRID_LEVEL_READY; // Legacy value normalized on replay.
    else if(value == "WAIT_ACTIVATION")
      state = TGK_GRID_LEVEL_WAIT_ACTIVATION;
    else
      return false;
    return true;
  }

  bool IsValidGridLevelStateValue(ENUM_TGK_GRID_LEVEL_STATE state)
  {
    int state_value = (int)state;
    return state_value >= (int)TGK_GRID_LEVEL_READY &&
           state_value <= (int)TGK_GRID_LEVEL_WAIT_ACTIVATION;
  }

  bool IsVolumeEqual(double left, double right)
  {
    return MathAbs(left - right) <= 0.00000001;
  }

  // Only a complete exact-order scan that proved a terminal Order state may
  // write these statuses. "PARTIAL" is a terminal canceled/expired Order with a
  // positive, stable partial fill (D-06-07).
  bool IsFinalizationStatus(string status)
  {
    return status == "FILLED" ||
           status == "PARTIAL" ||
           status == "NO_FILL";
  }

  bool IsTerminalOrderState(string state)
  {
    return state == "FILLED" ||
           state == "CANCELED" ||
           state == "REJECTED" ||
           state == "EXPIRED";
  }

  // Normal Entry Intent v1 remains readable. v2 adds the typed Request kind so
  // a pre-configuration INITIAL_ENTRY can be correlated without fabricating a
  // normal Config Epoch or Anchor state (B-MJ-07).
  bool ApplyEntryIntent(string payload)
  {
    string fields[];
    int field_count = StringSplit(payload, '|', fields);
    if(field_count <= 0)
      return false;

    bool is_typed_v5 =
      fields[0] == TGK_GRID_MAPPING_INITIAL_ENTRY_POST_RESET_PAYLOAD_VERSION;
    bool is_typed_v4 =
      fields[0] == TGK_GRID_MAPPING_INITIAL_ENTRY_PAYLOAD_VERSION;
    bool is_typed_v3 =
      fields[0] == TGK_GRID_MAPPING_ENTRY_INTENT_PAYLOAD_VERSION;
    bool is_typed_v2 =
      fields[0] == TGK_GRID_MAPPING_ENTRY_INTENT_LEGACY_TYPED_PAYLOAD_VERSION;
    bool is_typed = is_typed_v4 || is_typed_v5 || is_typed_v3 || is_typed_v2;
    if((!is_typed && !SplitPayload(payload, fields, 10)) ||
       ((is_typed_v4 || is_typed_v5) &&
        (field_count != 17 || fields[1] != "ENTRY_INTENT")) ||
       (is_typed_v3 &&
        (field_count != 13 || fields[1] != "ENTRY_INTENT")) ||
       (is_typed_v2 &&
        (field_count != 12 || fields[1] != "ENTRY_INTENT")))
      return false;

    int offset = is_typed ? 2 : 1;
    string request_id = fields[offset];
    string symbol = fields[offset + 1];
    string mode = fields[offset + 3];
    string request_type = is_typed ? fields[offset + 9] :
                                     TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY;
    long magic = 0;
    long config_epoch = 0;
    int level_index = 0;
    double volume = 0.0;

    if(!IsToken(request_id) ||
       symbol != m_symbol ||
       !ParseMagic(fields[offset + 2], magic) ||
       magic != m_magic_number ||
       (mode != "BUY" && mode != "SELL") ||
       (fields[offset + 4] != "ANCHOR" && fields[offset + 4] != "LEVEL") ||
       !ParseSignedInteger(fields[offset + 5], level_index) ||
       !ParsePositiveDouble(fields[offset + 6], volume) ||
       !IsDecimalString(fields[offset + 7], true) ||
       fields[offset + 8] != m_instance_id ||
       (request_type != TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY &&
        request_type != TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY))
      return false;

    if(!ParsePositiveLong(fields[offset + 7], config_epoch))
      config_epoch = 0;

    long request_time_ms = 0;
    if((is_typed_v3 || is_typed_v4 || is_typed_v5) &&
       (!ParsePositiveLong(fields[offset + 10], request_time_ms) ||
        request_time_ms <= 0))
      return false;

    // WP-06C.1 D-06-08 captured request-time configuration (payload v4 only).
    // It must already be a valid, Symbol-aligned configuration and the
    // requested volume must be exactly the captured Fixed Lot.
    bool has_initial_config = false;
    double initial_lower_bound = 0.0;
    double initial_upper_bound = 0.0;
    double initial_grid_step = 0.0;
    double initial_fixed_lot = 0.0;
    if(is_typed_v4 || is_typed_v5)
    {
      if(!IsNumberString(fields[offset + 11], false) ||
         !IsNumberString(fields[offset + 12], false) ||
         !IsNumberString(fields[offset + 13], false))
        return false;

      initial_upper_bound = StringToDouble(fields[offset + 11]);
      initial_lower_bound = StringToDouble(fields[offset + 12]);
      initial_grid_step = StringToDouble(fields[offset + 13]);

      int volume_digits = 0;
      double normalized_lot = 0.0;
      if(!MathIsValidNumber(initial_upper_bound) ||
         !MathIsValidNumber(initial_lower_bound) ||
         !MathIsValidNumber(initial_grid_step) ||
         initial_lower_bound <= 0.0 ||
         initial_upper_bound <= 0.0 ||
         initial_lower_bound >= initial_upper_bound ||
         initial_grid_step <= 0.0 ||
         initial_upper_bound - initial_lower_bound < initial_grid_step ||
         !TGKGridNormalizeFixedLot(
           m_symbol,
           StringToDouble(fields[offset + 14]),
           normalized_lot,
           volume_digits) ||
         DoubleToString(normalized_lot, volume_digits) !=
           fields[offset + 14] ||
         !IsVolumeEqual(volume, normalized_lot))
        return false;

      has_initial_config = true;
      initial_fixed_lot = normalized_lot;
    }

    bool is_initial = request_type ==
      TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY;

    // Payload v4 exists only for the pre-configuration Initial Intent;
    // payload v5 exists only for the POST_RESET Initial Intent.
    if(is_typed_v4 && !is_initial)
      return false;
    if(is_typed_v5 && !is_initial)
      return false;

    if(is_initial)
    {
      if(fields[offset + 4] != "ANCHOR" || level_index != -1)
        return false;

      if(is_typed_v5)
      {
        // POST_RESET Intent: legal only against the committed anchorless
        // canonical epoch, and its configuration must be the canonical one.
        if(config_epoch != m_config_epoch ||
           m_config_epoch <= 0 ||
           m_has_anchor ||
           m_level_count != 0 ||
           !m_has_fixed_lot ||
           mode != m_mode)
          return false;

        if(MathAbs(initial_lower_bound - m_lower_bound) > 0.00000001 ||
           MathAbs(initial_upper_bound - m_upper_bound) > 0.00000001 ||
           MathAbs(initial_grid_step - m_grid_step) > 0.00000001 ||
           MathAbs(initial_fixed_lot - m_fixed_lot) > 0.00000001)
          return false;
      }
      else
      {
        // Initial Intent is pre-configuration: it must not carry or require a
        // normal Config Epoch, and WP-06B never creates one.
        if(config_epoch != 0 || fields[offset + 7] != "0")
          return false;
      }

      // An Initial Intent is legal only while the instance owns no Position,
      // Deal or Request; POST_RESET additionally owns no Anchor or geometry.
      if((!is_typed_v5 &&
          m_config_epoch != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH) ||
         ArraySize(m_levels) != 0 ||
         ArraySize(m_positions) != 0 ||
         ArraySize(m_deals) != 0)
        return false;
    }
    else if(config_epoch != m_config_epoch || mode != m_mode)
      return false;

    if(FindRequest(request_id) >= 0 ||
       HasUnresolvedRequestInternal())
      return false;

    if(fields[offset + 4] == "ANCHOR")
    {
      if(level_index != -1 ||
         FindPositionByTarget("ANCHOR", -1) >= 0 ||
         TGKGridNormalizeLevelState(m_anchor_state) != TGK_GRID_LEVEL_READY)
        return false;
    }
    else
    {
      if(is_initial)
        return false;

      int level_state_index = FindLevel(level_index);
      if(!IsValidGridLevelIndex(level_index) ||
         level_state_index < 0 ||
         TGKGridNormalizeLevelState(
           m_levels[level_state_index].state) != TGK_GRID_LEVEL_READY ||
         FindPositionByTarget("LEVEL", level_index) >= 0)
        return false;
    }

    int index = ArraySize(m_requests);
    if(ArrayResize(m_requests, index + 1) != index + 1)
      return false;

    m_requests[index].request_id = request_id;
    m_requests[index].mode = mode;
    m_requests[index].target_kind = fields[offset + 4];
    m_requests[index].level_index = level_index;
    m_requests[index].requested_volume = volume;
    m_requests[index].config_epoch = config_epoch;
    m_requests[index].execution_outcome = "";
    m_requests[index].order_ticket = "0";
    m_requests[index].deal_ticket = "0";
    m_requests[index].has_execution_result = false;
    m_requests[index].unresolved = true;
    m_requests[index].request_type = request_type;
    m_requests[index].request_time_ms = request_time_ms;
    m_requests[index].has_initial_config = has_initial_config;
    m_requests[index].initial_lower_bound = initial_lower_bound;
    m_requests[index].initial_upper_bound = initial_upper_bound;
    m_requests[index].initial_grid_step = initial_grid_step;
    m_requests[index].initial_fixed_lot = initial_fixed_lot;
    m_requests[index].order_finalized = false;
    m_requests[index].no_fill = false;
    m_requests[index].final_order_state = "";
    m_requests[index].final_position_identifier =
      TGK_GRID_MAPPING_FINALIZATION_NO_POSITION;
    m_requests[index].final_deal_count = 0;
    m_requests[index].final_volume = 0.0;
    m_requests[index].final_vwap = 0.0;
    m_requests[index].final_time_ms = 0;
    return true;
  }

  bool ApplyExecutionResult(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 5))
      return false;

    int request_index = FindRequest(fields[1]);
    if(request_index < 0 ||
       !m_requests[request_index].unresolved ||
       m_requests[request_index].has_execution_result ||
       !IsToken(fields[1]))
      return false;

    string outcome = fields[2];
    if(!IsAcceptedOutcome(outcome) && !IsFailedOutcome(outcome))
      return false;

    if(!IsDecimalString(fields[3], true) ||
       !IsDecimalString(fields[4], true))
      return false;

    // B-MJ-02: an accepted outcome without one exact positive Order Ticket can
    // never be correlated. ResultDeal remains a hint only.
    if(IsAcceptedOutcome(outcome))
    {
      long accepted_order_ticket = 0;
      if(!ParsePositiveLong(fields[3], accepted_order_ticket))
      {
        m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
        return false;
      }
    }

    if(IsFailedOutcome(outcome))
    {
      for(int i = 0; i < ArraySize(m_deals); i++)
      {
        if(m_deals[i].request_id == fields[1])
          return false;
      }
      m_requests[request_index].unresolved = false;
    }

    m_requests[request_index].execution_outcome = outcome;
    m_requests[request_index].order_ticket = fields[3];
    m_requests[request_index].deal_ticket = fields[4];
    m_requests[request_index].has_execution_result = true;
    if(IsFailedOutcome(outcome))
      RemoveRequestAt(request_index);
    return true;
  }

  // B-CR-02: an identical Deal Ticket + identical evidence is an idempotent
  // no-op; any changed field is a Recovery Error. A Deal observed for an Order
  // that is already finalized is a conflict (B-16).
  bool ApplyDealAssociation(string payload)
  {
    string fields[];
    int field_count = StringSplit(payload, '|', fields);
    if(field_count <= 0)
      return false;

    bool is_v2 = fields[0] == TGK_GRID_MAPPING_DEAL_PAYLOAD_VERSION;
    if(is_v2)
    {
      if(field_count != 13 || fields[1] != "DEAL_ASSOCIATION")
        return false;
    }
    else if(!SplitPayload(payload, fields, 5))
      return false;

    int offset = is_v2 ? 2 : 1;
    string request_id = fields[offset];
    string order_ticket = is_v2 ? fields[offset + 1] : "0";
    string deal_ticket = is_v2 ? fields[offset + 2] : fields[offset + 1];
    string position_identifier = is_v2 ? fields[offset + 3] : fields[offset + 2];
    string volume_text = is_v2 ? fields[offset + 8] : fields[offset + 3];

    int request_index = FindRequest(request_id);
    if(request_index < 0 ||
       !m_requests[request_index].unresolved ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !IsToken(request_id) ||
       !IsDecimalString(deal_ticket) ||
       !IsDecimalString(position_identifier))
      return false;

    double volume = 0.0;
    if(!ParsePositiveDouble(volume_text, volume) ||
       FindPositionByIdentifier(position_identifier) >= 0)
      return false;

    STGKGridMappingDealState candidate;
    candidate.request_id = request_id;
    candidate.order_ticket = order_ticket;
    candidate.deal_ticket = deal_ticket;
    candidate.position_identifier = position_identifier;
    candidate.symbol = m_symbol;
    candidate.magic_number = m_magic_number;
    candidate.deal_entry = "IN";
    candidate.deal_type = m_requests[request_index].mode;
    candidate.volume = volume;
    candidate.price = 0.0;
    candidate.deal_time_ms = 0;
    candidate.has_full_evidence = false;

    if(is_v2)
    {
      long magic = 0;
      long deal_time_ms = 0;
      double price = 0.0;
      if(fields[offset + 4] != m_symbol ||
         !ParseMagic(fields[offset + 5], magic) ||
         magic != m_magic_number ||
         fields[offset + 6] != "IN" ||
         fields[offset + 7] != m_requests[request_index].mode ||
         !ParsePositiveDouble(fields[offset + 9], price) ||
         !ParseLongText(fields[offset + 10], deal_time_ms) ||
         deal_time_ms < 0 ||
         !IsDecimalString(order_ticket) ||
         order_ticket != m_requests[request_index].order_ticket)
        return false;

      candidate.deal_time_ms = deal_time_ms;
      candidate.price = price;
      candidate.has_full_evidence = true;
    }

    int existing_index = FindDeal(deal_ticket);
    if(existing_index >= 0)
    {
      if(m_deals[existing_index].request_id == candidate.request_id &&
         m_deals[existing_index].order_ticket == candidate.order_ticket &&
         m_deals[existing_index].position_identifier ==
           candidate.position_identifier &&
         IsVolumeEqual(m_deals[existing_index].volume, candidate.volume) &&
         m_deals[existing_index].deal_entry == candidate.deal_entry &&
         m_deals[existing_index].deal_type == candidate.deal_type &&
         m_deals[existing_index].symbol == candidate.symbol &&
         m_deals[existing_index].magic_number == candidate.magic_number &&
         IsVolumeEqual(m_deals[existing_index].price, candidate.price) &&
         m_deals[existing_index].deal_time_ms == candidate.deal_time_ms &&
         m_deals[existing_index].has_full_evidence ==
           candidate.has_full_evidence)
        return true;

      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }

    // Any unseen Deal after finalization contradicts the completed fill set.
    if(m_requests[request_index].order_finalized)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }

    double associated_volume = volume;
    int request_deal_count = 1;
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].position_identifier == position_identifier &&
         m_deals[i].request_id != request_id)
      {
        m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
        return false;
      }
      if(m_deals[i].request_id == request_id)
      {
        if(m_deals[i].position_identifier != position_identifier)
        {
          m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
          return false;
        }
        request_deal_count++;
        associated_volume += m_deals[i].volume;
      }
    }
    // STATE v4 retains mapped Deal evidence for late callback validation.
    // The bounded snapshot contract caps the durable per-instance evidence set.
    if(request_deal_count > TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST ||
       ArraySize(m_deals) >= TGK_GRID_MAPPING_MAX_DURABLE_DEALS)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }
    if(associated_volume >
       m_requests[request_index].requested_volume + 0.00000001)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }

    int index = ArraySize(m_deals);
    if(ArrayResize(m_deals, index + 1) != index + 1)
      return false;

    m_deals[index] = candidate;
    return true;
  }

  // Durable terminal Order / fill-set finalization (record type 7). The
  // Correlator writes it only after a complete exact-order History scan proved
  // a terminal Order state. The Reducer re-validates every deal against this
  // record so a forged or partial finalization cannot authorize a Mapping.
  bool ApplyEntryOrderFinalized(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 11))
      return false;
    if(fields[1] != "ENTRY_ORDER_FINALIZED")
      return false;

    int request_index = FindRequest(fields[2]);
    if(request_index < 0 ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !IsToken(fields[2]) ||
       !IsDecimalString(fields[3]) ||
       !IsFinalizationStatus(fields[4]) ||
       !IsTerminalOrderState(fields[9]))
      return false;

    string status = fields[4];
    string position_identifier = fields[5];
    int deal_count = 0;
    double aggregate_volume = 0.0;
    double vwap = 0.0;
    long final_time_ms = 0;
    if(!ParseSignedInteger(fields[6], deal_count) ||
       deal_count < 0 ||
       !IsNumberString(fields[7], false) ||
       !IsNumberString(fields[8], false) ||
       !ParseLongText(fields[10], final_time_ms) ||
       final_time_ms < 0)
      return false;

    aggregate_volume = StringToDouble(fields[7]);
    vwap = StringToDouble(fields[8]);

    if(fields[3] != m_requests[request_index].order_ticket)
      return false;

    if(status == "NO_FILL")
    {
      if(position_identifier != TGK_GRID_MAPPING_FINALIZATION_NO_POSITION ||
         fields[9] == "FILLED" ||
         deal_count != 0 ||
         !IsVolumeEqual(aggregate_volume, 0.0) ||
         !IsVolumeEqual(vwap, 0.0))
        return false;
    }
    else
    {
      if(!IsDecimalString(position_identifier) ||
         deal_count <= 0 ||
         aggregate_volume <= 0.0 ||
         vwap <= 0.0)
        return false;

      // FILLED means the exact requested volume was completed. Under the
      // approved contract, a positive partial fill is accepted only when the
      // terminal History Order is CANCELED.
      if((status == "FILLED" &&
          (fields[9] != "FILLED" ||
           !IsVolumeEqual(aggregate_volume,
                          m_requests[request_index].requested_volume))) ||
         (status == "PARTIAL" &&
          (fields[9] != "CANCELED" ||
           aggregate_volume >=
             m_requests[request_index].requested_volume - 0.00000001)))
        return false;

      // Re-derive the complete deal set. Legacy v1 evidence cannot prove the
      // exact Order/Price fields, so it can never authorize finalization.
      double computed_volume = 0.0;
      double priced_volume = 0.0;
      int computed_count = 0;
      for(int i = 0; i < ArraySize(m_deals); i++)
      {
        if(m_deals[i].request_id != fields[2])
          continue;
        if(!m_deals[i].has_full_evidence ||
           m_deals[i].order_ticket != fields[3] ||
           m_deals[i].position_identifier != position_identifier)
        {
          m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
          return false;
        }
        computed_count++;
        computed_volume += m_deals[i].volume;
        priced_volume += m_deals[i].volume * m_deals[i].price;
      }
      if(computed_count != deal_count ||
         !IsVolumeEqual(computed_volume, aggregate_volume) ||
         computed_volume >
           m_requests[request_index].requested_volume + 0.00000001)
        return false;

      double computed_vwap = priced_volume / computed_volume;
      if(MathAbs(computed_vwap - vwap) > 0.000001 * (1.0 + MathAbs(vwap)))
        return false;
    }

    if(m_requests[request_index].order_finalized)
    {
      if(m_requests[request_index].no_fill == (status == "NO_FILL") &&
         m_requests[request_index].final_order_state == fields[9] &&
         m_requests[request_index].final_position_identifier ==
           position_identifier &&
         m_requests[request_index].final_deal_count == deal_count &&
         IsVolumeEqual(m_requests[request_index].final_volume,
                       aggregate_volume) &&
         IsVolumeEqual(m_requests[request_index].final_vwap, vwap) &&
         m_requests[request_index].final_time_ms == final_time_ms)
        return true;

      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }

    // A NO_FILL resolution requires every Deal observation to be complete and
    // absent; a conflicting deal set must already have failed closed above.
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].request_id == fields[2])
      {
        if(status == "NO_FILL")
          return false;
      }
    }

    int no_fill_level_state_index = -1;
    if(status == "NO_FILL" &&
       m_requests[request_index].request_type ==
         TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY &&
       m_requests[request_index].target_kind == "LEVEL")
    {
      no_fill_level_state_index = FindLevel(
        m_requests[request_index].level_index);
      if(no_fill_level_state_index < 0)
        return false;
    }

    m_requests[request_index].order_finalized = true;
    m_requests[request_index].no_fill = status == "NO_FILL";
    m_requests[request_index].final_order_state = fields[9];
    m_requests[request_index].final_position_identifier =
      position_identifier;
    m_requests[request_index].final_deal_count = deal_count;
    m_requests[request_index].final_volume = aggregate_volume;
    m_requests[request_index].final_vwap = vwap;
    m_requests[request_index].final_time_ms = final_time_ms;

    // D-06-07: a durable normal no-fill resolution clears the unresolved
    // Request and explicitly returns its target to READY. Initial Intent
    // lifecycle stays with WP-06C, which consumes the typed no-fill projection.
    if(status == "NO_FILL")
    {
      if(m_requests[request_index].request_type ==
         TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY)
      {
        if(m_requests[request_index].target_kind == "ANCHOR")
          m_anchor_state = TGK_GRID_LEVEL_READY;
        else
          m_levels[no_fill_level_state_index].state = TGK_GRID_LEVEL_READY;
      }
      m_requests[request_index].unresolved = false;
    }
    return true;
  }

  bool ApplyPositionMapping(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 11))
      return false;

    int request_index = FindRequest(fields[1]);
    if(request_index < 0 ||
       !m_requests[request_index].unresolved ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !IsToken(fields[1]))
      return false;

    long magic = 0;
    long config_epoch = 0;
    int level_index = 0;
    double volume = 0.0;

    if(fields[2] != m_symbol ||
       !ParseMagic(fields[3], magic) ||
       magic != m_magic_number ||
       (fields[4] != "ANCHOR" && fields[4] != "LEVEL") ||
       !ParseSignedInteger(fields[5], level_index) ||
       !IsDecimalString(fields[6]) ||
       !IsDecimalString(fields[7]) ||
       !ParsePositiveDouble(fields[8], volume) ||
       !ParsePositiveLong(fields[9], config_epoch) ||
       fields[10] != m_instance_id)
      return false;

    if(config_epoch != m_config_epoch ||
       m_requests[request_index].config_epoch != config_epoch ||
       m_requests[request_index].target_kind != fields[4] ||
       m_requests[request_index].level_index != level_index)
      return false;

    if(fields[4] == "ANCHOR" &&
       (level_index != -1 ||
        TGKGridNormalizeLevelState(m_anchor_state) != TGK_GRID_LEVEL_READY))
      return false;
    if(fields[4] == "LEVEL" && !IsValidGridLevelIndex(level_index))
      return false;

    // B-CR-01: Mapping requires the durable finalization marker, one exact
    // Position Identifier and a Position volume equal to the complete aggregate
    // Deal volume, not merely "not greater than" it.
    if(!m_requests[request_index].order_finalized ||
       m_requests[request_index].no_fill ||
       m_requests[request_index].final_position_identifier != fields[6] ||
       !IsVolumeEqual(volume, m_requests[request_index].final_volume))
      return false;

    if(FindPositionByIdentifier(fields[6]) >= 0 ||
       FindPositionByTicket(fields[7]) >= 0 ||
       FindPositionByTarget(fields[4], level_index) >= 0 ||
       volume > m_requests[request_index].requested_volume + 0.00000001)
      return false;

    if(ArraySize(m_positions) >= TGK_GRID_MAPPING_MAX_POSITIONS)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }

    int matching_deals = 0;
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].request_id != fields[1])
        continue;
      if(m_deals[i].position_identifier != fields[6])
        return false;
      matching_deals++;
    }
    if(matching_deals != m_requests[request_index].final_deal_count)
      return false;

    if(fields[4] == "LEVEL")
    {
      int level_index_in_state = FindLevel(level_index);
      if(level_index_in_state < 0 ||
         TGKGridNormalizeLevelState(
           m_levels[level_index_in_state].state) != TGK_GRID_LEVEL_READY)
        return false;
    }

    int index = ArraySize(m_positions);
    if(ArrayResize(m_positions, index + 1) != index + 1)
      return false;

    m_positions[index].request_id = fields[1];
    m_positions[index].symbol = fields[2];
    m_positions[index].magic_number = magic;
    m_positions[index].target_kind = fields[4];
    m_positions[index].level_index = level_index;
    m_positions[index].position_identifier = fields[6];
    m_positions[index].position_ticket = fields[7];
    m_positions[index].volume = volume;
    m_positions[index].config_epoch = config_epoch;

    if(fields[4] == "LEVEL" &&
       !SetLevelState(level_index, TGK_GRID_LEVEL_ACTIVE))
      return false;

    // One mapping confirmation drives the durable ACTIVE state for both the
    // normal Level and the Anchor.
    if(fields[4] == "ANCHOR")
      m_anchor_state = TGK_GRID_LEVEL_ACTIVE;

    // Keep the finalized Deal evidence after Mapping. A delayed
    // DEAL_ADD callback must still be checked against the exact durable
    // Deal Ticket/evidence tuple instead of being silently discarded.
    m_requests[request_index].unresolved = false;
    return true;
  }

  bool ApplyLevelState(string &fields[])
  {
    if(fields[1] != "LEVEL_STATE" || ArraySize(fields) != 5)
      return false;

    long config_epoch = 0;
    int level_index = 0;
    ENUM_TGK_GRID_LEVEL_STATE state;
    if(!ParsePositiveLong(fields[2], config_epoch) ||
       config_epoch != m_config_epoch ||
       !ParseSignedInteger(fields[3], level_index) ||
       !IsValidGridLevelIndex(level_index) ||
       !ParseLevelState(fields[4], state))
      return false;

    state = TGKGridNormalizeLevelState(state);

    int position_index = FindPositionByTarget("LEVEL", level_index);
    if(state == TGK_GRID_LEVEL_ACTIVE && position_index < 0)
      return false;
    if(state != TGK_GRID_LEVEL_ACTIVE && position_index >= 0)
      return false;

    return SetLevelState(level_index, state);
  }

  // The only Anchor lifecycle transition is a validated
  // WAIT_ACTIVATION -> READY activation after the Engine's crossing.
  // Duplicate, conflicting or mapping-backed transitions fail closed, and
  // every precondition is checked before the state changes.
  bool ApplyAnchorState(string &fields[])
  {
    if(ArraySize(fields) != 4 || fields[1] != "ANCHOR_STATE")
      return false;

    long config_epoch = 0;
    ENUM_TGK_GRID_LEVEL_STATE state;
    if(!ParsePositiveLong(fields[2], config_epoch) ||
       config_epoch != m_config_epoch ||
       !ParseLevelState(fields[3], state))
      return false;

    state = TGKGridNormalizeLevelState(state);
    if(state != TGK_GRID_LEVEL_READY ||
       TGKGridNormalizeLevelState(m_anchor_state) !=
         TGK_GRID_LEVEL_WAIT_ACTIVATION ||
       FindPositionByTarget("ANCHOR", -1) >= 0)
      return false;

    m_anchor_state = state;
    return true;
  }

  bool ApplyPositionVolume(string &fields[])
  {
    if(ArraySize(fields) != 4 || fields[1] != "POSITION_VOLUME")
      return false;

    int position_index = FindPositionByIdentifier(fields[2]);
    double volume = 0.0;
    if(position_index < 0 ||
       !ParsePositiveDouble(fields[3], volume) ||
       volume >= m_positions[position_index].volume)
      return false;

    m_positions[position_index].volume = volume;
    return true;
  }

  bool ApplyPositionTicket(string &fields[])
  {
    if(ArraySize(fields) != 4 || fields[1] != "POSITION_TICKET")
      return false;

    int position_index = FindPositionByIdentifier(fields[2]);
    if(position_index < 0 || !IsDecimalString(fields[3]))
      return false;

    int existing_ticket_index = FindPositionByTicket(fields[3]);
    if(existing_ticket_index >= 0 && existing_ticket_index != position_index)
      return false;

    m_positions[position_index].position_ticket = fields[3];
    return true;
  }

  // One metadata record carries the Ticket and Volume of one observation, so
  // they can never describe different snapshots. Volume is never allowed to
  // grow for the same position, and zero volume is a Full Close, not metadata.
  bool ApplyPositionMetadata(string &fields[])
  {
    if(ArraySize(fields) != 5 || fields[1] != "POSITION_METADATA")
      return false;

    int position_index = FindPositionByIdentifier(fields[2]);
    double volume = 0.0;
    if(position_index < 0 ||
       !ParsePositiveDouble(fields[3], volume) ||
       !IsDecimalString(fields[4]))
      return false;

    int existing_ticket_index = FindPositionByTicket(fields[4]);
    if(existing_ticket_index >= 0 && existing_ticket_index != position_index)
      return false;

    if(volume > m_positions[position_index].volume + 0.00000001)
      return false;

    bool same_volume =
      MathAbs(volume - m_positions[position_index].volume) <= 0.00000001;
    bool same_ticket = fields[4] == m_positions[position_index].position_ticket;
    if(same_volume && same_ticket)
      return false;

    m_positions[position_index].volume = volume;
    m_positions[position_index].position_ticket = fields[4];
    return true;
  }

  // Full Close is reason-free and keyed by the mapped Position Identifier.
  // The next state is supplied by the Caller's current executable-side quote
  // rule. Every precondition is validated before any state is mutated.
  // Legacy 5-field payloads (TP/NON_TP + state) remain replay-compatible.
  bool ApplyPositionClosed(string &fields[])
  {
    int field_count = ArraySize(fields);
    if((field_count != 4 && field_count != 5) ||
       fields[1] != "POSITION_CLOSED")
      return false;

    int position_index = FindPositionByIdentifier(fields[2]);
    if(position_index < 0)
      return false;

    bool is_legacy_payload = field_count == 5;
    string state_token = fields[3];
    if(is_legacy_payload)
      state_token = fields[4];
    ENUM_TGK_GRID_LEVEL_STATE next_state = TGK_GRID_LEVEL_READY;

    if(is_legacy_payload &&
       fields[3] != "TP" &&
       fields[3] != "NON_TP")
      return false;

    if(state_token == "NONE")
    {
      // Legacy Anchor close records did not persist a post-close state.
      if(!is_legacy_payload ||
         m_positions[position_index].target_kind != "ANCHOR")
        return false;
      next_state = TGK_GRID_LEVEL_READY;
    }
    else if(!ParseLevelState(state_token, next_state))
      return false;

    next_state = TGKGridNormalizeLevelState(next_state);
    if(next_state == TGK_GRID_LEVEL_ACTIVE)
      return false;

    string request_id = m_positions[position_index].request_id;
    string target_kind = m_positions[position_index].target_kind;
    int level_index = m_positions[position_index].level_index;

    if(target_kind == "LEVEL" && FindLevel(level_index) < 0)
      return false;

    // Apply the state before releasing the mapping. The Level state row was
    // proven to exist above, so no mutation can fail halfway through.
    if(target_kind == "LEVEL")
    {
      if(!SetLevelState(level_index, next_state))
        return false;
    }
    else
      m_anchor_state = next_state;

    RemovePositionAt(position_index);
    RemoveDealsForRequest(request_id);
    int request_index = FindRequest(request_id);
    if(request_index >= 0)
      RemoveRequestAt(request_index);
    return true;
  }

  bool ApplyResetCommitted(string &fields[])
  {
    if(ArraySize(fields) != 9 || fields[1] != "RESET_COMMITTED")
      return false;

    long config_epoch = 0;
    double grid_step = 0.0;
    double lower_bound = 0.0;
    double upper_bound = 0.0;
    double anchor = 0.0;
    long level_count = 0;

    if(!ParsePositiveLong(fields[2], config_epoch) ||
       config_epoch <= m_config_epoch ||
       (fields[3] != "BUY" && fields[3] != "SELL") ||
       !ParsePositiveDouble(fields[4], grid_step) ||
       !IsNumberString(fields[5], true) ||
       !IsNumberString(fields[6], true) ||
       !ParsePositiveDouble(fields[7], anchor) ||
       !ParsePositiveLong(fields[8], level_count) ||
       level_count > TGK_GRID_MAPPING_MAX_LEVELS)
      return false;

    lower_bound = StringToDouble(fields[5]);
    upper_bound = StringToDouble(fields[6]);
    int lower_level_count = 0;
    int upper_level_count = 0;
    int computed_level_count = 0;
    if(!ComputeLevelCounts(
      lower_bound,
      upper_bound,
      anchor,
      grid_step,
      lower_level_count,
      upper_level_count,
      computed_level_count) ||
       computed_level_count != level_count)
      return false;

    if(ArraySize(m_positions) > 0 || HasUnresolvedRequestInternal())
      return false;

    // A pending Mode Reset owns the next configuration transition. A Step
    // Reset can never interleave with it.
    if(m_pending_mode_reset)
      return false;

    ArrayResize(m_levels, 0);
    ArrayResize(m_deals, 0);
    ArrayResize(m_requests, 0);

    // The committed configuration transition never clears or replaces an
    // already migrated Fixed Lot projection (D-06-04).
    m_has_anchor = true;
    m_config_epoch = config_epoch;
    m_mode = fields[3];
    m_grid_step = grid_step;
    m_lower_bound = lower_bound;
    m_upper_bound = upper_bound;
    m_anchor_price = anchor;
    m_level_count = (int)level_count;
    m_lower_level_count = lower_level_count;
    m_upper_level_count = upper_level_count;

    int new_level_state_count = m_level_count - 1;
    if(ArrayResize(m_levels, new_level_state_count) != new_level_state_count)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }
    for(int level_index = 0; level_index < new_level_state_count; level_index++)
    {
      m_levels[level_index].config_epoch = m_config_epoch;
      m_levels[level_index].level_index = level_index;
      m_levels[level_index].state = TGK_GRID_LEVEL_READY;
    }
    m_anchor_state = TGK_GRID_LEVEL_READY;
    return true;
  }

  // One accepted Stable Snapshot may cause several Metadata and Full Close
  // updates. They are carried by a single Lifecycle Journal record with a
  // Versioned Reconciliation Batch payload, and every sub-event is applied
  // against a state backup so one bad event rejects the whole batch.
  //
  // Payload: v1|RECONCILIATION_BATCH|<event_count>|<event_1>|...|<event_N>
  // Event:   POSITION_METADATA|<identifier>|<volume>|<ticket>
  //          POSITION_CLOSED|<identifier>|<READY_OR_WAIT_ACTIVATION>
  bool ApplyReconciliationBatch(string payload)
  {
    string fields[];
    int field_count = StringSplit(payload, '|', fields);
    if(field_count < 3 ||
       fields[0] != TGK_GRID_MAPPING_PAYLOAD_VERSION ||
       fields[1] != "RECONCILIATION_BATCH" ||
       !IsDecimalString(fields[2], true) ||
       StringFormat("%d", (int)StringToInteger(fields[2])) != fields[2])
      return false;

    int event_count = (int)StringToInteger(fields[2]);
    if(event_count <= 0 ||
       event_count > TGK_GRID_MAPPING_MAX_RECONCILIATION_EVENTS)
      return false;

    STGKGridMappingRequestState backup_requests[];
    STGKGridMappingDealState backup_deals[];
    STGKGridMappingPositionState backup_positions[];
    STGKGridMappingLevelState backup_levels[];
    ENUM_TGK_GRID_LEVEL_STATE backup_anchor_state = m_anchor_state;
    ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS backup_recovery_status =
      m_recovery_status;

    if(!BackupState(
      backup_requests,
      backup_deals,
      backup_positions,
      backup_levels))
      return false;

    bool valid = true;
    int field_index = 3;

    for(int event_index = 0; valid && event_index < event_count; event_index++)
    {
      if(field_index >= field_count)
      {
        valid = false;
        break;
      }

      string operation = fields[field_index];
      string sub_fields[];

      if(operation == "POSITION_METADATA")
      {
        if(field_index + 3 >= field_count)
        {
          valid = false;
          break;
        }

        ArrayResize(sub_fields, 5);
        sub_fields[0] = TGK_GRID_MAPPING_PAYLOAD_VERSION;
        sub_fields[1] = operation;
        sub_fields[2] = fields[field_index + 1];
        sub_fields[3] = fields[field_index + 2];
        sub_fields[4] = fields[field_index + 3];
        field_index += 4;
        valid = ApplyPositionMetadata(sub_fields);
      }
      else if(operation == "POSITION_CLOSED")
      {
        if(field_index + 2 >= field_count)
        {
          valid = false;
          break;
        }

        ArrayResize(sub_fields, 4);
        sub_fields[0] = TGK_GRID_MAPPING_PAYLOAD_VERSION;
        sub_fields[1] = operation;
        sub_fields[2] = fields[field_index + 1];
        sub_fields[3] = fields[field_index + 2];
        field_index += 3;
        valid = ApplyPositionClosed(sub_fields);
      }
      else
        valid = false;
    }

    if(valid && field_index != field_count)
      valid = false;

    if(!valid)
    {
      if(!RestoreState(
        backup_requests,
        backup_deals,
        backup_positions,
        backup_levels,
        backup_anchor_state,
        backup_recovery_status))
      {
        // The Batch was rejected but its partial mutations could not be undone.
        // Nothing may keep using this state: mark the Reducer failed and put it
        // into RECOVERY_ERROR with scalar assignments only, so the fail-closed
        // decision cannot depend on another allocation. Recovery is a Journal
        // replay into a fresh Reducer; no compensating record is written here.
        m_failed = true;
        m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      }
      return false;
    }

    return true;
  }

  bool ApplyLifecycleUpdate(string payload)
  {
    string fields[];
    int count = StringSplit(payload, '|', fields);
    if(count < 2 || fields[0] != TGK_GRID_MAPPING_PAYLOAD_VERSION)
      return false;

    if(fields[1] == "RECONCILIATION_BATCH")
      return ApplyReconciliationBatch(payload);
    if(fields[1] == "LEVEL_STATE")
      return ApplyLevelState(fields);
    if(fields[1] == "ANCHOR_STATE")
      return ApplyAnchorState(fields);
    if(fields[1] == "POSITION_VOLUME")
      return ApplyPositionVolume(fields);
    if(fields[1] == "POSITION_TICKET")
      return ApplyPositionTicket(fields);
    if(fields[1] == "POSITION_METADATA")
      return ApplyPositionMetadata(fields);
    if(fields[1] == "POSITION_CLOSED")
      return ApplyPositionClosed(fields);
    if(fields[1] == "RESET_COMMITTED")
      return ApplyResetCommitted(fields);
    return false;
  }

  // D-06-04 legacy Fixed Lot migration. It normalizes an already committed
  // configuration, so it never advances the Config Epoch and never creates a
  // configuration for a fresh instance. An identical replay is an idempotent
  // no-op; conflicting evidence fails closed.
  bool ApplyFixedLotMigration(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 8))
      return false;

    if(fields[1] != "FIXED_LOT_MIGRATION")
      return false;

    long magic = 0;
    long source_epoch = 0;
    if(fields[2] != m_instance_id ||
       fields[3] != m_symbol ||
       !ParseMagic(fields[4], magic) ||
       magic != m_magic_number ||
       !ParsePositiveLong(fields[5], source_epoch) ||
       !IsToken(fields[6]))
      return false;

    // The source epoch belongs to the migration event, not necessarily the
    // current projection epoch: later committed resets may advance the latter.
    if(m_config_epoch <= 0 || source_epoch > m_config_epoch)
      return false;

    double lot = 0.0;
    if(!ParsePositiveDouble(fields[7], lot))
      return false;

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!TGKGridNormalizeFixedLot(
      m_symbol,
      lot,
      normalized_lot,
      volume_digits))
      return false;

    // The persisted Lot already carries the Symbol volume precision.
    if(DoubleToString(normalized_lot, volume_digits) != fields[7])
      return false;

    string migration_key = TGKGridFixedLotMigrationKey(
      m_instance_id,
      m_magic_number,
      source_epoch);
    if(fields[6] != migration_key)
      return false;

    // Migration is only safe on a configuration with no owned Position and no
    // unresolved Entry Request. The Bootstrap proves that from the account
    // snapshot; the canonical projection is re-checked here as well.
    if(ArraySize(m_positions) > 0 || HasUnresolvedRequestInternal())
      return false;

    if(m_has_fixed_lot)
    {
      if(m_fixed_lot_migration_key == migration_key &&
         MathAbs(m_fixed_lot - normalized_lot) <= 0.00000001)
        return true;
      return false;
    }

    // A first migration must originate at the currently committed epoch. Only
    // an already-projected identical migration may replay from an older epoch.
    if(source_epoch != m_config_epoch)
      return false;

    m_has_fixed_lot = true;
    m_fixed_lot = normalized_lot;
    m_fixed_lot_migration_key = migration_key;
    return true;
  }

  // WP-06C.1 record type 8. One durable record clears a finalized Initial
  // no-fill attempt so a later Initial Intent may capture then-current Inputs.
  // It never creates a canonical configuration, Anchor, Mapping or ACTIVE.
  bool ApplyInitialEntryResolved(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 4))
      return false;
    if(fields[1] != "INITIAL_ENTRY_RESOLVED")
      return false;

    int request_index = FindRequest(fields[2]);
    if(request_index < 0 ||
       m_requests[request_index].request_type !=
         TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY ||
       !m_requests[request_index].order_finalized ||
       !m_requests[request_index].no_fill ||
       m_requests[request_index].order_ticket != fields[3] ||
       !IsDecimalString(fields[3]))
      return false;

    // Clearing an Initial attempt must never coexist with canonical geometry.
    // A FRESH attempt is pre-configuration; a POST_RESET attempt belongs to the
    // committed anchorless epoch and clears without advancing it.
    if(m_config_epoch > 0)
    {
      if(m_has_anchor ||
         m_level_count != 0 ||
         ArraySize(m_levels) != 0 ||
         m_requests[request_index].config_epoch != m_config_epoch)
        return false;
    }
    else if(m_config_epoch != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH)
      return false;

    if(ArraySize(m_positions) != 0)
      return false;

    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].request_id == fields[2])
        return false;
    }

    // The cleared attempt is the only pre-configuration Request evidence.
    if(ArraySize(m_requests) != 1)
      return false;

    RemoveRequestAt(request_index);
    return true;
  }

  // WP-06C.1 record type 9. One compound record commits the captured
  // request-time configuration, Config Epoch 1, the actual Deal VWAP Anchor,
  // deterministic geometry, the Anchor Position Mapping and Anchor ACTIVE.
  // Every precondition is validated before any in-memory mutation, so an
  // invalid or forged record can never leave a partial projection.
  bool ApplyInitialBootstrap(string payload)
  {
    string fields[];
    if(StringSplit(payload, '|', fields) != 20 ||
       fields[0] != TGK_GRID_MAPPING_INITIAL_BOOTSTRAP_PAYLOAD_VERSION ||
       fields[1] != "INITIAL_BOOTSTRAP")
      return false;

    long magic = 0;
    long config_epoch = 0;
    long level_count = 0;
    int deal_count = 0;
    double lower_bound = 0.0;
    double upper_bound = 0.0;
    double grid_step = 0.0;
    double captured_lot = 0.0;
    double anchor = 0.0;
    double aggregate_volume = 0.0;
    double vwap = 0.0;

    if(!IsToken(fields[2]) ||
       fields[3] != m_symbol ||
       !ParseMagic(fields[4], magic) ||
       magic != m_magic_number ||
       (fields[5] != "BUY" && fields[5] != "SELL") ||
       !IsNumberString(fields[6], false) ||
       !IsNumberString(fields[7], false) ||
       !IsNumberString(fields[8], false) ||
       !IsNumberString(fields[9], false) ||
       !IsNumberString(fields[10], false) ||
       !ParsePositiveLong(fields[11], level_count) ||
       !IsDecimalString(fields[12]) ||
       !IsDecimalString(fields[13]) ||
       !IsDecimalString(fields[14]) ||
       !ParseSignedInteger(fields[15], deal_count) ||
       !IsNumberString(fields[16], false) ||
       !IsNumberString(fields[17], false) ||
       !ParsePositiveLong(fields[18], config_epoch) ||
       fields[19] != m_instance_id)
      return false;

    lower_bound = StringToDouble(fields[6]);
    upper_bound = StringToDouble(fields[7]);
    grid_step = StringToDouble(fields[8]);
    captured_lot = StringToDouble(fields[9]);
    anchor = StringToDouble(fields[10]);
    aggregate_volume = StringToDouble(fields[16]);
    vwap = StringToDouble(fields[17]);

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!MathIsValidNumber(lower_bound) ||
       !MathIsValidNumber(upper_bound) ||
       !MathIsValidNumber(grid_step) ||
       !MathIsValidNumber(anchor) ||
       !MathIsValidNumber(aggregate_volume) ||
       !MathIsValidNumber(vwap) ||
       lower_bound <= 0.0 ||
       upper_bound <= 0.0 ||
       lower_bound >= upper_bound ||
       grid_step <= 0.0 ||
       upper_bound - lower_bound < grid_step ||
       anchor <= 0.0 ||
       deal_count <= 0 ||
       aggregate_volume <= 0.0 ||
       vwap <= 0.0 ||
       !TGKGridNormalizeFixedLot(
         m_symbol,
         captured_lot,
         normalized_lot,
         volume_digits) ||
       DoubleToString(normalized_lot, volume_digits) != fields[9])
      return false;

    // The record must bootstrap exactly one pre-configuration Initial Request.
    if(config_epoch != TGK_GRID_MAPPING_INITIAL_CONFIG_EPOCH ||
       m_config_epoch != TGK_GRID_MAPPING_PRE_CONFIG_EPOCH ||
       ArraySize(m_positions) != 0 ||
       ArraySize(m_levels) != 0 ||
       ArraySize(m_requests) != 1)
      return false;

    int request_index = FindRequest(fields[2]);
    if(request_index < 0 ||
       m_requests[request_index].request_type !=
         TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY ||
       m_requests[request_index].target_kind != "ANCHOR" ||
       m_requests[request_index].config_epoch != 0 ||
       !m_requests[request_index].has_initial_config ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !m_requests[request_index].order_finalized ||
       m_requests[request_index].no_fill ||
       m_requests[request_index].order_ticket != fields[12] ||
       m_requests[request_index].final_position_identifier != fields[13] ||
       m_requests[request_index].final_deal_count != deal_count ||
       !IsVolumeEqual(
         m_requests[request_index].final_volume,
         aggregate_volume) ||
       MathAbs(m_requests[request_index].final_vwap - vwap) >
         0.000001 * (1.0 + MathAbs(vwap)))
      return false;

    // The record config must be exactly the configuration captured in the
    // originating Initial Intent; it is never re-read from current Inputs.
    if(fields[5] != m_requests[request_index].mode ||
       MathAbs(
         m_requests[request_index].initial_lower_bound - lower_bound) >
           0.00000001 ||
       MathAbs(
         m_requests[request_index].initial_upper_bound - upper_bound) >
           0.00000001 ||
       MathAbs(
         m_requests[request_index].initial_grid_step - grid_step) >
           0.00000001 ||
       MathAbs(
         m_requests[request_index].initial_fixed_lot - normalized_lot) >
           0.00000001 ||
       !IsVolumeEqual(
         m_requests[request_index].requested_volume,
         normalized_lot))
      return false;

    // The Anchor is the actual fill: normalized Deal VWAP, never a quote.
    double tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
    if(!MathIsValidNumber(tick_size) ||
       tick_size <= 0.0 ||
       MathAbs(anchor - vwap) > tick_size * 0.5 + 0.0000000001)
      return false;

    // D-06-09: an out-of-Bounds fill is never promoted and never shifts Bounds.
    if(anchor < lower_bound || anchor > upper_bound)
      return false;

    int lower_level_count = 0;
    int upper_level_count = 0;
    int computed_level_count = 0;
    if(!ComputeLevelCounts(
      lower_bound,
      upper_bound,
      anchor,
      grid_step,
      lower_level_count,
      upper_level_count,
      computed_level_count) ||
       computed_level_count != level_count ||
       level_count <= 1)
      return false;

    int level_state_count = (int)level_count - 1;
    double prices[];
    if(!TGKGridBuildLevelPrices(
      anchor,
      grid_step,
      lower_bound,
      upper_bound,
      level_state_count,
      prices) ||
       ArraySize(prices) != level_state_count)
      return false;

    ENUM_TGK_GRID_MODE mode = fields[5] == "BUY"
                             ? TGK_GRID_MODE_BUY
                             : TGK_GRID_MODE_SELL;
    ENUM_TGK_GRID_LEVEL_STATE level_states[];
    if(ArrayResize(level_states, level_state_count) != level_state_count)
      return false;
    for(int index = 0; index < level_state_count; index++)
      level_states[index] = TGKGridInitialLevelState(
        mode,
        prices[index],
        anchor);

    // Re-derive the complete Deal set from durable evidence.
    int matching_deals = 0;
    double deal_volume = 0.0;
    double priced_volume = 0.0;
    for(int index = 0; index < ArraySize(m_deals); index++)
    {
      if(m_deals[index].request_id != fields[2])
        continue;
      if(!m_deals[index].has_full_evidence ||
         m_deals[index].order_ticket != fields[12] ||
         m_deals[index].position_identifier != fields[13])
        return false;
      matching_deals++;
      deal_volume += m_deals[index].volume;
      priced_volume += m_deals[index].volume * m_deals[index].price;
    }
    if(matching_deals != deal_count ||
       !IsVolumeEqual(deal_volume, aggregate_volume) ||
       deal_volume <= 0.0)
      return false;

    double recomputed_vwap = priced_volume / deal_volume;
    if(MathAbs(recomputed_vwap - vwap) > 0.000001 * (1.0 + MathAbs(vwap)))
      return false;

    if(FindPositionByIdentifier(fields[13]) >= 0 ||
       FindPositionByTicket(fields[14]) >= 0 ||
       FindPositionByTarget("ANCHOR", -1) >= 0)
      return false;

    // Commit only after every check passed, so a rejected record leaves no
    // partial configuration, Anchor, Mapping or ACTIVE state.
    //
    // CR-02: build the complete publication in temporary arrays first, then
    // allocate both published arrays. A failed second allocation rolls the
    // first one back, so no partial Level/Position state becomes observable
    // even when an allocation fails.
    STGKGridMappingLevelState published_levels[];
    STGKGridMappingPositionState published_positions[];
    if(ArrayResize(published_levels, level_state_count) != level_state_count ||
       ArrayResize(published_positions, 1) != 1)
      return false;

    for(int index = 0; index < level_state_count; index++)
    {
      published_levels[index].config_epoch = config_epoch;
      published_levels[index].level_index = index;
      published_levels[index].state = level_states[index];
    }

    published_positions[0].request_id = fields[2];
    published_positions[0].symbol = m_symbol;
    published_positions[0].magic_number = m_magic_number;
    published_positions[0].target_kind = "ANCHOR";
    published_positions[0].level_index = -1;
    published_positions[0].position_identifier = fields[13];
    published_positions[0].position_ticket = fields[14];
    published_positions[0].volume = aggregate_volume;
    published_positions[0].config_epoch = config_epoch;

    int previous_level_size = ArraySize(m_levels);
    if(ArrayResize(m_levels, level_state_count) != level_state_count)
      return false;
    if(ArrayResize(m_positions, 1) != 1)
    {
      ArrayResize(m_levels, previous_level_size);
      return false;
    }
    for(int index = 0; index < level_state_count; index++)
      m_levels[index] = published_levels[index];
    m_positions[0] = published_positions[0];

    m_anchor_state = TGK_GRID_LEVEL_ACTIVE;
    m_has_anchor = true;
    m_requests[request_index].unresolved = false;

    m_config_epoch = config_epoch;
    m_mode = fields[5];
    m_grid_step = grid_step;
    m_lower_bound = lower_bound;
    m_upper_bound = upper_bound;
    m_anchor_price = anchor;
    m_level_count = (int)level_count;
    m_lower_level_count = lower_level_count;
    m_upper_level_count = upper_level_count;
    m_has_fixed_lot = true;
    m_fixed_lot = normalized_lot;
    m_fixed_lot_migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    return true;
  }

  // WP-06D record type 10. Payload:
  // v1|MODE_RESET_REQUESTED|<from_epoch>|<reset_key>|<target_mode>|<target_step>|<target_lower>|<target_upper>|<instance_id>
  //
  // The record creates durable intent only. The committed configuration, the
  // Anchor and the Config Epoch are unchanged until type 11 is applied.
  bool ApplyModeResetRequested(string payload)
  {
    string fields[];
    if(StringSplit(payload, '|', fields) != 9 ||
       fields[0] != TGK_GRID_MAPPING_MODE_RESET_PAYLOAD_VERSION ||
       fields[1] != TGK_GRID_MAPPING_MODE_RESET_REQUESTED_TOKEN)
      return false;

    long from_epoch = 0;
    double target_step = 0.0;
    double target_lower = 0.0;
    double target_upper = 0.0;
    if(!ParsePositiveLong(fields[2], from_epoch) ||
       !IsToken(fields[3]) ||
       (fields[4] != "BUY" && fields[4] != "SELL") ||
       !IsNumberString(fields[5], false) ||
       !IsNumberString(fields[6], false) ||
       !IsNumberString(fields[7], false) ||
       fields[8] != m_instance_id)
      return false;

    target_step = StringToDouble(fields[5]);
    target_lower = StringToDouble(fields[6]);
    target_upper = StringToDouble(fields[7]);

    // Current state must be an anchored canonical configuration, and only one
    // Mode Reset may exist at a time.
    if(!m_has_anchor ||
       m_level_count <= 1 ||
       m_config_epoch <= 0 ||
       from_epoch != m_config_epoch ||
       m_pending_mode_reset ||
       HasUnresolvedRequestInternal() ||
       fields[4] == m_mode)
      return false;

    if(!MathIsValidNumber(target_step) ||
       !MathIsValidNumber(target_lower) ||
       !MathIsValidNumber(target_upper) ||
       target_step <= 0.0 ||
       target_lower <= 0.0 ||
       target_upper <= 0.0 ||
       target_lower >= target_upper ||
       target_upper - target_lower < target_step)
      return false;

    m_pending_mode_reset = true;
    m_pending_reset_key = fields[3];
    m_pending_source_epoch = from_epoch;
    m_pending_mode = fields[4];
    m_pending_grid_step = target_step;
    m_pending_lower_bound = target_lower;
    m_pending_upper_bound = target_upper;
    return true;
  }

  // WP-06D record type 11. Payload:
  // v1|MODE_RESET_COMMITTED|<from_epoch>|<to_epoch>|<reset_key>|<target_mode>|<target_step>|<target_lower>|<target_upper>|<instance_id>
  //
  // The configuration transition is all-or-nothing: Mode, Step, Lower and
  // Upper change together, FixedLot stays unchanged, the Config Epoch advances
  // exactly once and the projection becomes anchorless.
  bool ApplyModeResetCommitted(string payload)
  {
    string fields[];
    if(StringSplit(payload, '|', fields) != 10 ||
       fields[0] != TGK_GRID_MAPPING_MODE_RESET_PAYLOAD_VERSION ||
       fields[1] != TGK_GRID_MAPPING_MODE_RESET_COMMITTED_TOKEN)
      return false;

    long from_epoch = 0;
    long to_epoch = 0;
    double target_step = 0.0;
    double target_lower = 0.0;
    double target_upper = 0.0;
    if(!ParsePositiveLong(fields[2], from_epoch) ||
       !ParsePositiveLong(fields[3], to_epoch) ||
       !IsToken(fields[4]) ||
       (fields[5] != "BUY" && fields[5] != "SELL") ||
       !IsNumberString(fields[6], false) ||
       !IsNumberString(fields[7], false) ||
       !IsNumberString(fields[8], false) ||
       fields[9] != m_instance_id)
      return false;

    target_step = StringToDouble(fields[6]);
    target_lower = StringToDouble(fields[7]);
    target_upper = StringToDouble(fields[8]);

    if(!m_pending_mode_reset ||
       from_epoch != m_pending_source_epoch ||
       from_epoch != m_config_epoch ||
       to_epoch != from_epoch + 1 ||
       fields[4] != m_pending_reset_key ||
       fields[5] != m_pending_mode ||
       MathAbs(target_step - m_pending_grid_step) > 0.00000001 ||
       MathAbs(target_lower - m_pending_lower_bound) > 0.00000001 ||
       MathAbs(target_upper - m_pending_upper_bound) > 0.00000001 ||
       fields[5] == m_mode)
      return false;

    // Flat proof is a Canonical precondition: no Mapping, Request or Deal may
    // remain. The Orchestrator proves broker flatness separately.
    if(ArraySize(m_positions) != 0 ||
       ArraySize(m_requests) != 0 ||
       ArraySize(m_deals) != 0 ||
       !m_has_fixed_lot)
      return false;

    if(!MathIsValidNumber(target_step) ||
       !MathIsValidNumber(target_lower) ||
       !MathIsValidNumber(target_upper) ||
       target_step <= 0.0 ||
       target_lower <= 0.0 ||
       target_upper <= 0.0 ||
       target_lower >= target_upper ||
       target_upper - target_lower < target_step)
      return false;

    ArrayResize(m_levels, 0);
    ArrayResize(m_positions, 0);
    ArrayResize(m_requests, 0);
    ArrayResize(m_deals, 0);

    m_config_epoch = to_epoch;
    m_mode = fields[5];
    m_grid_step = target_step;
    m_lower_bound = target_lower;
    m_upper_bound = target_upper;
    m_anchor_price = 0.0;
    m_level_count = 0;
    m_lower_level_count = 0;
    m_upper_level_count = 0;
    m_has_anchor = false;
    m_anchor_state = TGK_GRID_LEVEL_READY;

    m_last_mode_reset_key = fields[4];
    m_pending_mode_reset = false;
    m_pending_reset_key = "";
    m_pending_source_epoch = 0;
    m_pending_mode = "";
    m_pending_grid_step = 0.0;
    m_pending_lower_bound = 0.0;
    m_pending_upper_bound = 0.0;
    return true;
  }

  // WP-06D record type 12. Payload (same field order as INITIAL_BOOTSTRAP):
  // v1|ANCHOR_BOOTSTRAP|<request_id>|<symbol>|<magic>|<mode>|<lower>|<upper>|<step>|<lot>|<anchor>|<level_count>|<order_ticket>|<position_identifier>|<position_ticket>|<deal_count>|<agg_volume>|<vwap>|<config_epoch>|<instance_id>
  //
  // Unlike INITIAL_BOOTSTRAP this record never advances the Config Epoch: it
  // attaches the actual fill Anchor and geometry to the committed anchorless
  // epoch produced by MODE_RESET_COMMITTED.
  bool ApplyAnchorBootstrap(string payload)
  {
    string fields[];
    if(StringSplit(payload, '|', fields) != 20 ||
       fields[0] != TGK_GRID_MAPPING_ANCHOR_BOOTSTRAP_PAYLOAD_VERSION ||
       fields[1] != TGK_GRID_MAPPING_ANCHOR_BOOTSTRAP_TOKEN)
      return false;

    long magic = 0;
    long config_epoch = 0;
    long level_count = 0;
    int deal_count = 0;
    double lower_bound = 0.0;
    double upper_bound = 0.0;
    double grid_step = 0.0;
    double captured_lot = 0.0;
    double anchor = 0.0;
    double aggregate_volume = 0.0;
    double vwap = 0.0;

    if(!IsToken(fields[2]) ||
       fields[3] != m_symbol ||
       !ParseMagic(fields[4], magic) ||
       magic != m_magic_number ||
       (fields[5] != "BUY" && fields[5] != "SELL") ||
       !IsNumberString(fields[6], false) ||
       !IsNumberString(fields[7], false) ||
       !IsNumberString(fields[8], false) ||
       !IsNumberString(fields[9], false) ||
       !IsNumberString(fields[10], false) ||
       !ParsePositiveLong(fields[11], level_count) ||
       !IsDecimalString(fields[12]) ||
       !IsDecimalString(fields[13]) ||
       !IsDecimalString(fields[14]) ||
       !ParseSignedInteger(fields[15], deal_count) ||
       !IsNumberString(fields[16], false) ||
       !IsNumberString(fields[17], false) ||
       !ParsePositiveLong(fields[18], config_epoch) ||
       fields[19] != m_instance_id)
      return false;

    lower_bound = StringToDouble(fields[6]);
    upper_bound = StringToDouble(fields[7]);
    grid_step = StringToDouble(fields[8]);
    captured_lot = StringToDouble(fields[9]);
    anchor = StringToDouble(fields[10]);
    aggregate_volume = StringToDouble(fields[16]);
    vwap = StringToDouble(fields[17]);

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!MathIsValidNumber(lower_bound) ||
       !MathIsValidNumber(upper_bound) ||
       !MathIsValidNumber(grid_step) ||
       !MathIsValidNumber(anchor) ||
       !MathIsValidNumber(aggregate_volume) ||
       !MathIsValidNumber(vwap) ||
       lower_bound <= 0.0 ||
       upper_bound <= 0.0 ||
       lower_bound >= upper_bound ||
       grid_step <= 0.0 ||
       upper_bound - lower_bound < grid_step ||
       anchor <= 0.0 ||
       deal_count <= 0 ||
       aggregate_volume <= 0.0 ||
       vwap <= 0.0 ||
       !TGKGridNormalizeFixedLot(
         m_symbol,
         captured_lot,
         normalized_lot,
         volume_digits) ||
       DoubleToString(normalized_lot, volume_digits) != fields[9])
      return false;

    // The record attaches to the current committed anchorless epoch only.
    if(config_epoch != m_config_epoch ||
       m_config_epoch <= 0 ||
       m_has_anchor ||
       m_level_count != 0 ||
       ArraySize(m_levels) != 0 ||
       ArraySize(m_positions) != 0 ||
       ArraySize(m_requests) != 1 ||
       !m_has_fixed_lot)
      return false;

    // The configuration must be exactly the committed canonical projection,
    // never a value re-read from Inputs.
    if(fields[5] != m_mode ||
       MathAbs(lower_bound - m_lower_bound) > 0.00000001 ||
       MathAbs(upper_bound - m_upper_bound) > 0.00000001 ||
       MathAbs(grid_step - m_grid_step) > 0.00000001 ||
       MathAbs(normalized_lot - m_fixed_lot) > 0.00000001)
      return false;

    int request_index = FindRequest(fields[2]);
    if(request_index < 0 ||
       request_index != ArraySize(m_requests) - 1 ||
       m_requests[request_index].request_type !=
         TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY ||
       m_requests[request_index].target_kind != "ANCHOR" ||
       m_requests[request_index].config_epoch != m_config_epoch ||
       !m_requests[request_index].has_initial_config ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !m_requests[request_index].order_finalized ||
       m_requests[request_index].no_fill ||
       m_requests[request_index].order_ticket != fields[12] ||
       m_requests[request_index].final_position_identifier != fields[13] ||
       m_requests[request_index].final_deal_count != deal_count ||
       !IsVolumeEqual(
         m_requests[request_index].final_volume,
         aggregate_volume) ||
       MathAbs(m_requests[request_index].final_vwap - vwap) >
         0.000001 * (1.0 + MathAbs(vwap)))
      return false;

    if(MathAbs(m_requests[request_index].initial_lower_bound - lower_bound) >
         0.00000001 ||
       MathAbs(m_requests[request_index].initial_upper_bound - upper_bound) >
         0.00000001 ||
       MathAbs(m_requests[request_index].initial_grid_step - grid_step) >
         0.00000001 ||
       MathAbs(m_requests[request_index].initial_fixed_lot - normalized_lot) >
         0.00000001 ||
       !IsVolumeEqual(
         m_requests[request_index].requested_volume,
         normalized_lot))
      return false;

    // The Anchor is the actual fill: normalized Deal VWAP, never a quote.
    double tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
    if(!MathIsValidNumber(tick_size) ||
       tick_size <= 0.0 ||
       MathAbs(anchor - vwap) > tick_size * 0.5 + 0.0000000001)
      return false;

    if(anchor < lower_bound || anchor > upper_bound)
      return false;

    int lower_level_count = 0;
    int upper_level_count = 0;
    int computed_level_count = 0;
    if(!ComputeLevelCounts(
      lower_bound,
      upper_bound,
      anchor,
      grid_step,
      lower_level_count,
      upper_level_count,
      computed_level_count) ||
       computed_level_count != level_count ||
       level_count <= 1)
      return false;

    int level_state_count = (int)level_count - 1;
    double prices[];
    if(!TGKGridBuildLevelPrices(
      anchor,
      grid_step,
      lower_bound,
      upper_bound,
      level_state_count,
      prices) ||
       ArraySize(prices) != level_state_count)
      return false;

    ENUM_TGK_GRID_MODE mode = fields[5] == "BUY"
                             ? TGK_GRID_MODE_BUY
                             : TGK_GRID_MODE_SELL;
    ENUM_TGK_GRID_LEVEL_STATE level_states[];
    if(ArrayResize(level_states, level_state_count) != level_state_count)
      return false;
    for(int index = 0; index < level_state_count; index++)
      level_states[index] = TGKGridInitialLevelState(
        mode,
        prices[index],
        anchor);

    int matching_deals = 0;
    double deal_volume = 0.0;
    double priced_volume = 0.0;
    for(int index = 0; index < ArraySize(m_deals); index++)
    {
      if(m_deals[index].request_id != fields[2])
        continue;
      if(!m_deals[index].has_full_evidence ||
         m_deals[index].order_ticket != fields[12] ||
         m_deals[index].position_identifier != fields[13])
        return false;
      matching_deals++;
      deal_volume += m_deals[index].volume;
      priced_volume += m_deals[index].volume * m_deals[index].price;
    }
    if(matching_deals != deal_count ||
       !IsVolumeEqual(deal_volume, aggregate_volume) ||
       deal_volume <= 0.0)
      return false;

    double recomputed_vwap = priced_volume / deal_volume;
    if(MathAbs(recomputed_vwap - vwap) > 0.000001 * (1.0 + MathAbs(vwap)))
      return false;

    if(FindPositionByIdentifier(fields[13]) >= 0 ||
       FindPositionByTicket(fields[14]) >= 0 ||
       FindPositionByTarget("ANCHOR", -1) >= 0)
      return false;

    STGKGridMappingLevelState published_levels[];
    STGKGridMappingPositionState published_position;
    if(ArrayResize(published_levels, level_state_count) != level_state_count)
      return false;

    for(int index = 0; index < level_state_count; index++)
    {
      published_levels[index].config_epoch = m_config_epoch;
      published_levels[index].level_index = index;
      published_levels[index].state = level_states[index];
    }

    published_position.request_id = fields[2];
    published_position.symbol = m_symbol;
    published_position.magic_number = m_magic_number;
    published_position.target_kind = "ANCHOR";
    published_position.level_index = -1;
    published_position.position_identifier = fields[13];
    published_position.position_ticket = fields[14];
    published_position.volume = aggregate_volume;
    published_position.config_epoch = m_config_epoch;

    if(ArrayResize(m_levels, level_state_count) != level_state_count)
      return false;
    if(ArrayResize(m_positions, 1) != 1)
    {
      ArrayResize(m_levels, 0);
      return false;
    }

    for(int index = 0; index < level_state_count; index++)
      m_levels[index] = published_levels[index];
    m_positions[0] = published_position;

    m_anchor_state = TGK_GRID_LEVEL_ACTIVE;
    m_anchor_price = anchor;
    m_level_count = (int)level_count;
    m_lower_level_count = lower_level_count;
    m_upper_level_count = upper_level_count;
    m_has_anchor = true;
    m_requests[request_index].unresolved = false;
    return true;
  }

  bool ApplyRecord(STGKGridMappingJournalRecord &record)
  {
    if(record.sequence != m_last_sequence + 1)
      return false;

    bool applied = false;
    switch(record.record_type)
    {
      case TGK_GRID_MAPPING_RECORD_ENTRY_INTENT:
        applied = ApplyEntryIntent(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_EXECUTION_RESULT:
        applied = ApplyExecutionResult(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_DEAL_ASSOCIATION:
        applied = ApplyDealAssociation(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_POSITION_MAPPING:
        applied = ApplyPositionMapping(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_LIFECYCLE_UPDATE:
        applied = ApplyLifecycleUpdate(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_FIXED_LOT_MIGRATION:
        applied = ApplyFixedLotMigration(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_ENTRY_ORDER_FINALIZED:
        applied = ApplyEntryOrderFinalized(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_INITIAL_ENTRY_RESOLVED:
        applied = ApplyInitialEntryResolved(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_INITIAL_BOOTSTRAP:
        applied = ApplyInitialBootstrap(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_MODE_RESET_REQUESTED:
        applied = ApplyModeResetRequested(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_MODE_RESET_COMMITTED:
        applied = ApplyModeResetCommitted(record.payload);
        break;
      case TGK_GRID_MAPPING_RECORD_ANCHOR_BOOTSTRAP:
        applied = ApplyAnchorBootstrap(record.payload);
        break;
      default:
        return false;
    }

    if(!applied)
      return false;
    m_last_sequence = record.sequence;
    return true;
  }

public:
  CTGKGridEntryMappingReducer()
  {
    m_symbol = "";
    m_instance_id = "";
    m_magic_number = 0;
    m_last_sequence = 0;
    m_config_epoch = 0;
    m_mode = "";
    m_grid_step = 0.0;
    m_lower_bound = 0.0;
    m_upper_bound = 0.0;
    m_anchor_price = 0.0;
    m_level_count = 0;
    m_lower_level_count = 0;
    m_upper_level_count = 0;
    m_has_fixed_lot = false;
    m_fixed_lot = 0.0;
    m_fixed_lot_migration_key = "";
    m_has_anchor = false;
    m_last_mode_reset_key = "";
    m_pending_mode_reset = false;
    m_pending_reset_key = "";
    m_pending_source_epoch = 0;
    m_pending_mode = "";
    m_pending_grid_step = 0.0;
    m_pending_lower_bound = 0.0;
    m_pending_upper_bound = 0.0;
    m_initialized = false;
    m_failed = false;
    m_recovery_status = TGK_GRID_MAPPING_STATUS_NORMAL;
    m_restore_failure_injected = false;
    m_anchor_state = TGK_GRID_LEVEL_READY;
  }

  bool Initialize(
    string symbol,
    long magic_number,
    string instance_id)
  {
    m_initialized = false;
    m_failed = false;
    if(symbol == "" ||
       magic_number <= 0 ||
       !IsToken(instance_id))
      return false;

    m_symbol = symbol;
    m_instance_id = instance_id;
    m_magic_number = magic_number;
    m_last_sequence = 0;
    m_config_epoch = 0;
    m_mode = "";
    m_grid_step = 0.0;
    m_lower_bound = 0.0;
    m_upper_bound = 0.0;
    m_anchor_price = 0.0;
    m_level_count = 0;
    m_lower_level_count = 0;
    m_upper_level_count = 0;
    m_has_fixed_lot = false;
    m_fixed_lot = 0.0;
    m_fixed_lot_migration_key = "";
    m_has_anchor = false;
    m_last_mode_reset_key = "";
    m_pending_mode_reset = false;
    m_pending_reset_key = "";
    m_pending_source_epoch = 0;
    m_pending_mode = "";
    m_pending_grid_step = 0.0;
    m_pending_lower_bound = 0.0;
    m_pending_upper_bound = 0.0;
    m_failed = false;
    m_recovery_status = TGK_GRID_MAPPING_STATUS_NORMAL;
    m_restore_failure_injected = false;
    m_anchor_state = TGK_GRID_LEVEL_READY;
    ArrayResize(m_requests, 0);
    ArrayResize(m_deals, 0);
    ArrayResize(m_positions, 0);
    ArrayResize(m_levels, 0);
    m_initialized = true;
    return true;
  }

  bool Replay(
    STGKGridMappingJournalRecord &records[],
    int record_count)
  {
    if(!m_initialized || m_failed ||
       record_count < 0 ||
       record_count != ArraySize(records))
      return false;

    for(int i = 0; i < record_count; i++)
    {
      if(!ApplyRecord(records[i]))
      {
        m_failed = true;
        m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
        return false;
      }
    }
    return true;
  }

  bool ExportSnapshot(string &payload)
  {
    payload = "";
    int request_count = ArraySize(m_requests);
    int deal_count = ArraySize(m_deals);
    int position_count = ArraySize(m_positions);
    int level_state_count = ArraySize(m_levels);

    if(!m_initialized ||
       m_failed ||
       !IsSnapshotStringFieldValid(m_symbol) ||
       !IsSnapshotStringFieldValid(m_instance_id) ||
       !IsSnapshotStringFieldValid(m_mode == "" ? "-" : m_mode) ||
       request_count > TGK_GRID_MAPPING_MAX_POSITIONS + 1 ||
       deal_count > TGK_GRID_MAPPING_MAX_DURABLE_DEALS ||
       position_count > TGK_GRID_MAPPING_MAX_POSITIONS ||
       level_state_count > TGK_GRID_MAPPING_MAX_LEVELS - 1 ||
       m_level_count > TGK_GRID_MAPPING_MAX_LEVELS ||
       (m_config_epoch > 0 && m_has_anchor &&
        level_state_count != m_level_count - 1) ||
       (m_config_epoch > 0 && !m_has_anchor &&
        (level_state_count != 0 || m_level_count != 0 ||
         ArraySize(m_positions) != 0)) ||
       (m_config_epoch == 0 && level_state_count != 0))
      return false;

    // The Fixed Lot projection is always written explicitly, including when it
    // is absent, so a Snapshot can never be read as an implicit default Lot.
    int fixed_lot_digits = 0;
    double fixed_lot_value = 0.0;
    string fixed_lot_text = "0";
    string migration_key_text = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    if(m_has_fixed_lot)
    {
      if(!TGKGridNormalizeFixedLot(
        m_symbol,
        m_fixed_lot,
        fixed_lot_value,
        fixed_lot_digits) ||
         MathAbs(fixed_lot_value - m_fixed_lot) > 0.00000001 ||
         !IsToken(m_fixed_lot_migration_key))
        return false;

      fixed_lot_text = DoubleToString(fixed_lot_value, fixed_lot_digits);
      migration_key_text = m_fixed_lot_migration_key;
    }

    string mode = m_mode == "" ? "-" : m_mode;
    string last_reset_key = m_last_mode_reset_key == ""
                            ? "-"
                            : m_last_mode_reset_key;
    string pending_key = m_pending_mode_reset ? m_pending_reset_key : "-";
    string pending_mode = m_pending_mode_reset ? m_pending_mode : "-";
    string pending_step = m_pending_mode_reset
                          ? DoubleToString(m_pending_grid_step, 16)
                          : "0";
    string pending_lower = m_pending_mode_reset
                           ? DoubleToString(m_pending_lower_bound, 16)
                           : "0";
    string pending_upper = m_pending_mode_reset
                           ? DoubleToString(m_pending_upper_bound, 16)
                           : "0";
    payload = StringFormat(
      "%s|STATE|%s|%I64d|%s|%I64d|%I64d|%s|%s|%s|%s|%s|%d|%d|%d|%d|%d|%d|%d|%s|%s|%d|%s|%d|%s|%I64d|%s|%s|%s|%s",
      TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION,
      m_symbol,
      m_magic_number,
      m_instance_id,
      m_last_sequence,
      m_config_epoch,
      mode,
      DoubleToString(m_grid_step, 16),
      DoubleToString(m_lower_bound, 16),
      DoubleToString(m_upper_bound, 16),
      DoubleToString(m_anchor_price, 16),
      m_level_count,
      request_count,
      deal_count,
      position_count,
      level_state_count,
      (int)TGKGridNormalizeLevelState(m_anchor_state),
      m_has_fixed_lot ? 1 : 0,
      fixed_lot_text,
      migration_key_text,
      m_has_anchor ? 1 : 0,
      last_reset_key,
      m_pending_mode_reset ? 1 : 0,
      pending_key,
      m_pending_source_epoch,
      pending_mode,
      pending_step,
      pending_lower,
      pending_upper);

    for(int i = 0; i < request_count; i++)
    {
      string outcome = m_requests[i].has_execution_result
                       ? m_requests[i].execution_outcome
                       : "-";
      string final_state = m_requests[i].order_finalized
                           ? m_requests[i].final_order_state
                           : "-";
      string final_position = m_requests[i].order_finalized
                              ? m_requests[i].final_position_identifier
                              : "-";
      string record = StringFormat(
        "%s|%s|%s|%d|%s|%I64d|%s|%s|%s|%d|%d|%s|%d|%d|%s|%s|%d|%s|%s|%I64d|%I64d|%d|%s|%s|%s|%s",
        m_requests[i].request_id,
        m_requests[i].mode,
        m_requests[i].target_kind,
        m_requests[i].level_index,
        DoubleToString(m_requests[i].requested_volume, 16),
        m_requests[i].config_epoch,
        outcome,
        m_requests[i].order_ticket,
        m_requests[i].deal_ticket,
        m_requests[i].has_execution_result ? 1 : 0,
        m_requests[i].unresolved ? 1 : 0,
        m_requests[i].request_type,
        m_requests[i].order_finalized ? 1 : 0,
        m_requests[i].no_fill ? 1 : 0,
        final_state,
        final_position,
        m_requests[i].final_deal_count,
        DoubleToString(m_requests[i].final_volume, 16),
        DoubleToString(m_requests[i].final_vwap, 16),
        m_requests[i].final_time_ms,
        m_requests[i].request_time_ms,
        m_requests[i].has_initial_config ? 1 : 0,
        DoubleToString(m_requests[i].initial_upper_bound, 16),
        DoubleToString(m_requests[i].initial_lower_bound, 16),
        DoubleToString(m_requests[i].initial_grid_step, 16),
        DoubleToString(m_requests[i].initial_fixed_lot, 16));
      string encoded = EncodeSnapshotRecord(record);
      if(encoded == "")
        return false;
      payload += "|R" + encoded;
      if(StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
        return false;
    }

    for(int i = 0; i < deal_count; i++)
    {
      string record = StringFormat(
        "%s|%s|%s|%s|%s|%I64d|%s|%s|%s|%s|%I64d|%d",
        m_deals[i].request_id,
        m_deals[i].order_ticket,
        m_deals[i].deal_ticket,
        m_deals[i].position_identifier,
        m_deals[i].symbol,
        m_deals[i].magic_number,
        m_deals[i].deal_entry,
        m_deals[i].deal_type,
        DoubleToString(m_deals[i].volume, 16),
        DoubleToString(m_deals[i].price, 16),
        m_deals[i].deal_time_ms,
        m_deals[i].has_full_evidence ? 1 : 0);
      string encoded = EncodeSnapshotRecord(record);
      if(encoded == "")
        return false;
      payload += "|D" + encoded;
      if(StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
        return false;
    }

    for(int i = 0; i < position_count; i++)
    {
      string record = StringFormat(
        "%s|%s|%I64d|%s|%d|%s|%s|%s|%I64d",
        m_positions[i].request_id,
        m_positions[i].symbol,
        m_positions[i].magic_number,
        m_positions[i].target_kind,
        m_positions[i].level_index,
        m_positions[i].position_identifier,
        m_positions[i].position_ticket,
        DoubleToString(m_positions[i].volume, 16),
        m_positions[i].config_epoch);
      string encoded = EncodeSnapshotRecord(record);
      if(encoded == "")
        return false;
      payload += "|P" + encoded;
      if(StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
        return false;
    }

    for(int i = 0; i < level_state_count; i++)
    {
      string record = StringFormat(
        "%I64d|%d|%d",
        m_levels[i].config_epoch,
        m_levels[i].level_index,
        (int)TGKGridNormalizeLevelState(m_levels[i].state));
      string encoded = EncodeSnapshotRecord(record);
      if(encoded == "")
        return false;
      payload += "|L" + encoded;
      if(StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
        return false;
    }

    if(StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
      return false;

    uchar bytes[];
    int byte_count = StringToCharArray(
      payload,
      bytes,
      0,
      WHOLE_ARRAY,
      CP_UTF8);
    if(byte_count <= 0)
      return false;
    return byte_count - 1 <= TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES;
  }

  bool RestoreSnapshotInternal(string payload, long checkpoint_sequence)
  {
    if(!m_initialized ||
       m_failed ||
       checkpoint_sequence < 0 ||
       StringLen(payload) > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
      return false;

    uchar snapshot_bytes[];
    int snapshot_byte_count = StringToCharArray(
      payload,
      snapshot_bytes,
      0,
      WHOLE_ARRAY,
      CP_UTF8);
    if(snapshot_byte_count <= 0 ||
       snapshot_byte_count - 1 > TGK_GRID_MAPPING_MAX_SERIALIZATION_BUFFER_BYTES)
      return false;

    string fields[];
    int field_count = StringSplit(payload, '|', fields);
    if(field_count < 18 ||
       fields[1] != "STATE" ||
       fields[2] != m_symbol ||
       !IsSnapshotStringFieldValid(fields[2]) ||
       !IsSnapshotStringFieldValid(fields[4]) ||
       !IsSnapshotStringFieldValid(fields[7]))
      return false;

    // Legacy STATE v1 carries the 18 original header fields. STATE v2 adds
    // Fixed Lot; STATE v3 adds Deal Association v2 and finalization evidence;
    // STATE v4 adds Request time and retained post-Mapping Deal evidence;
    // STATE v5 adds the Initial Intent request-time configuration.
    bool has_mode_reset_payload =
      fields[0] == TGK_GRID_MAPPING_STATE_MODE_RESET_PAYLOAD_VERSION;
    bool has_initial_config_payload =
      has_mode_reset_payload ||
      fields[0] == TGK_GRID_MAPPING_STATE_INITIAL_PAYLOAD_VERSION;
    bool has_request_time_payload =
      has_initial_config_payload ||
      fields[0] == TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION;
    bool is_deal_v2_payload =
      has_request_time_payload ||
      fields[0] == TGK_GRID_MAPPING_STATE_DEAL_V2_PAYLOAD_VERSION;
    bool has_fixed_lot_header = is_deal_v2_payload ||
                                fields[0] ==
                                  TGK_GRID_MAPPING_STATE_FIXED_LOT_PAYLOAD_VERSION;
    int header_count = has_mode_reset_payload
                       ? 30
                       : (has_fixed_lot_header ? 21 : 18);
    if(!has_fixed_lot_header &&
       fields[0] != TGK_GRID_MAPPING_STATE_LEGACY_PAYLOAD_VERSION)
      return false;

    long snapshot_magic = 0;
    long last_sequence = 0;
    long config_epoch = 0;
    long level_count_long = 0;
    long request_count_long = 0;
    long deal_count_long = 0;
    long position_count_long = 0;
    long level_state_count_long = 0;
    long anchor_state_long = 0;
    if(!ParseMagic(fields[3], snapshot_magic) ||
       snapshot_magic != m_magic_number ||
       fields[4] != m_instance_id ||
       !IsDecimalString(fields[5], true) ||
       !IsDecimalString(fields[6], true) ||
       !IsDecimalString(fields[12], true) ||
       !IsDecimalString(fields[13], true) ||
       !IsDecimalString(fields[14], true) ||
       !IsDecimalString(fields[15], true) ||
       !IsDecimalString(fields[16], true) ||
       !IsDecimalString(fields[17], true))
      return false;

    last_sequence = StringToInteger(fields[5]);
    config_epoch = StringToInteger(fields[6]);
    level_count_long = StringToInteger(fields[12]);
    request_count_long = StringToInteger(fields[13]);
    deal_count_long = StringToInteger(fields[14]);
    position_count_long = StringToInteger(fields[15]);
    level_state_count_long = StringToInteger(fields[16]);
    anchor_state_long = StringToInteger(fields[17]);

    if(StringFormat("%I64d", last_sequence) != fields[5] ||
       StringFormat("%I64d", config_epoch) != fields[6] ||
       StringFormat("%I64d", level_count_long) != fields[12] ||
       StringFormat("%I64d", request_count_long) != fields[13] ||
       StringFormat("%I64d", deal_count_long) != fields[14] ||
       StringFormat("%I64d", position_count_long) != fields[15] ||
       StringFormat("%I64d", level_state_count_long) != fields[16] ||
       StringFormat("%I64d", anchor_state_long) != fields[17] ||
       anchor_state_long < (long)TGK_GRID_LEVEL_READY ||
       anchor_state_long > (long)TGK_GRID_LEVEL_WAIT_ACTIVATION ||
       last_sequence != checkpoint_sequence ||
       level_count_long > TGK_GRID_MAPPING_MAX_LEVELS ||
       request_count_long > TGK_GRID_MAPPING_MAX_POSITIONS + 1 ||
       deal_count_long > TGK_GRID_MAPPING_MAX_DURABLE_DEALS ||
       position_count_long > TGK_GRID_MAPPING_MAX_POSITIONS ||
       level_state_count_long > TGK_GRID_MAPPING_MAX_LEVELS - 1 ||
       field_count != header_count + request_count_long + deal_count_long +
                      position_count_long + level_state_count_long)
      return false;

    bool snapshot_has_fixed_lot = false;
    double snapshot_fixed_lot = 0.0;
    string snapshot_migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    if(has_fixed_lot_header)
    {
      if(!IsBooleanToken(fields[18]))
        return false;

      snapshot_has_fixed_lot = fields[18] == "1";
      snapshot_migration_key = fields[20];
      if(snapshot_has_fixed_lot)
      {
        double stored_lot = 0.0;
        int stored_digits = 0;
        if(!ParsePositiveDouble(fields[19], stored_lot) ||
           !TGKGridNormalizeFixedLot(
             m_symbol,
             stored_lot,
             snapshot_fixed_lot,
             stored_digits) ||
           DoubleToString(snapshot_fixed_lot, stored_digits) != fields[19] ||
           !IsToken(snapshot_migration_key))
          return false;

        // A recorded migration key must belong to this canonical identity and
        // the persisted source Config Epoch; "-" marks an Initial Bootstrap
        // origin that has not been implemented yet by WP-06C.
        if(snapshot_migration_key != TGK_GRID_FIXED_LOT_ABSENT_TOKEN)
        {
          long migration_source_epoch = 0;
          if(!TGKGridParseFixedLotMigrationKey(
               snapshot_migration_key,
               m_instance_id,
               m_magic_number,
               migration_source_epoch) ||
             migration_source_epoch > config_epoch)
            return false;
        }
      }
      else if(fields[19] != "0" ||
              snapshot_migration_key != TGK_GRID_FIXED_LOT_ABSENT_TOKEN)
        return false;
    }

    // STATE v6 adds the Anchor presence flag, the last committed reset key and
    // the complete pending Mode Reset target. Legacy STATE infers has_anchor
    // from a positive Anchor and cannot describe a pending reset.
    bool snapshot_has_anchor = false;
    string snapshot_last_reset_key = "";
    bool snapshot_pending_mode_reset = false;
    string snapshot_pending_reset_key = "";
    long snapshot_pending_source_epoch = 0;
    string snapshot_pending_mode = "";
    double snapshot_pending_step = 0.0;
    double snapshot_pending_lower = 0.0;
    double snapshot_pending_upper = 0.0;
    if(has_mode_reset_payload)
    {
      if(!IsBooleanToken(fields[21]) ||
         !IsBooleanToken(fields[23]) ||
         !IsDecimalString(fields[25], true))
        return false;

      snapshot_has_anchor = fields[21] == "1";
      snapshot_last_reset_key = fields[22] == "-" ? "" : fields[22];
      snapshot_pending_mode_reset = fields[23] == "1";
      snapshot_pending_reset_key = fields[24] == "-" ? "" : fields[24];
      snapshot_pending_mode = fields[26] == "-" ? "" : fields[26];
      snapshot_pending_source_epoch = StringToInteger(fields[25]);
      snapshot_pending_step = StringToDouble(fields[27]);
      snapshot_pending_lower = StringToDouble(fields[28]);
      snapshot_pending_upper = StringToDouble(fields[29]);

      if(StringFormat("%I64d", snapshot_pending_source_epoch) != fields[25] ||
         !IsNumberString(fields[27], false) ||
         !IsNumberString(fields[28], false) ||
         !IsNumberString(fields[29], false))
        return false;

      if(snapshot_last_reset_key != "" &&
         !IsToken(snapshot_last_reset_key))
        return false;

      if(snapshot_pending_mode_reset)
      {
        if(!IsToken(snapshot_pending_reset_key) ||
           (snapshot_pending_mode != "BUY" &&
            snapshot_pending_mode != "SELL") ||
           snapshot_pending_source_epoch <= 0 ||
           snapshot_pending_source_epoch != config_epoch ||
           !MathIsValidNumber(snapshot_pending_step) ||
           !MathIsValidNumber(snapshot_pending_lower) ||
           !MathIsValidNumber(snapshot_pending_upper) ||
           snapshot_pending_step <= 0.0 ||
           snapshot_pending_lower <= 0.0 ||
           snapshot_pending_upper <= snapshot_pending_lower ||
           snapshot_pending_upper - snapshot_pending_lower <
             snapshot_pending_step)
          return false;
      }
      else if(snapshot_pending_reset_key != "" ||
              snapshot_pending_mode != "" ||
              snapshot_pending_source_epoch != 0 ||
              snapshot_pending_step != 0.0 ||
              snapshot_pending_lower != 0.0 ||
              snapshot_pending_upper != 0.0)
        return false;
    }

    double grid_step = 0.0;
    double lower_bound = 0.0;
    double upper_bound = 0.0;
    double anchor_price = 0.0;
    if(!IsNumberString(fields[8], true) ||
       !IsNumberString(fields[9], true) ||
       !IsNumberString(fields[10], true) ||
       !IsNumberString(fields[11], true))
      return false;

    grid_step = StringToDouble(fields[8]);
    lower_bound = StringToDouble(fields[9]);
    upper_bound = StringToDouble(fields[10]);
    anchor_price = StringToDouble(fields[11]);
    if(!MathIsValidNumber(grid_step) ||
       !MathIsValidNumber(lower_bound) ||
       !MathIsValidNumber(upper_bound) ||
       !MathIsValidNumber(anchor_price))
      return false;

    // Legacy STATE has no Anchor flag: a positive Anchor is the only anchor
    // evidence it can carry. This must be established before the shape gates
    // below, which use the flag to tell an anchorless committed epoch from a
    // fully anchored one.
    if(!has_mode_reset_payload)
      snapshot_has_anchor = anchor_price > 0.0;

    string mode = fields[7] == "-" ? "" : fields[7];
    int snapshot_lower_level_count = 0;
    int snapshot_upper_level_count = 0;
    int snapshot_computed_level_count = 0;
    if(config_epoch == 0)
    {
      // Pre-configuration state may carry only typed INITIAL_ENTRY evidence.
      if(snapshot_has_fixed_lot ||
         mode != "" ||
         level_count_long != 0 ||
         position_count_long != 0 ||
         level_state_count_long != 0 ||
         grid_step != 0.0 ||
         lower_bound != 0.0 ||
         upper_bound != 0.0 ||
         anchor_price != 0.0)
        return false;
    }
    else if(mode != "BUY" && mode != "SELL")
    {
      return false;
    }
    else if(!snapshot_has_anchor)
    {
      // A committed anchorless epoch carries configuration only: no Anchor,
      // no geometry, no Level state and no Position Mapping.
      if(anchor_price != 0.0 ||
         level_count_long != 0 ||
         level_state_count_long != 0 ||
         position_count_long != 0 ||
         !MathIsValidNumber(grid_step) ||
         !MathIsValidNumber(lower_bound) ||
         !MathIsValidNumber(upper_bound) ||
         grid_step <= 0.0 ||
         lower_bound <= 0.0 ||
         upper_bound <= lower_bound ||
         upper_bound - lower_bound < grid_step)
        return false;
    }
    else if(!ComputeLevelCounts(
              lower_bound,
              upper_bound,
              anchor_price,
              grid_step,
              snapshot_lower_level_count,
              snapshot_upper_level_count,
              snapshot_computed_level_count) ||
            snapshot_computed_level_count != level_count_long ||
            level_state_count_long != level_count_long - 1)
    {
      return false;
    }

    STGKGridMappingRequestState snapshot_requests[];
    STGKGridMappingDealState snapshot_deals[];
    STGKGridMappingPositionState snapshot_positions[];
    STGKGridMappingLevelState snapshot_levels[];
    if(ArrayResize(snapshot_requests, (int)request_count_long) != request_count_long ||
       ArrayResize(snapshot_deals, (int)deal_count_long) != deal_count_long ||
       ArrayResize(snapshot_positions, (int)position_count_long) != position_count_long ||
       ArrayResize(snapshot_levels, (int)level_state_count_long) != level_state_count_long)
      return false;

    int request_index = 0;
    int deal_index = 0;
    int position_index = 0;
    int level_state_index = 0;
    int unresolved_count = 0;

    for(int i = header_count; i < field_count; i++)
    {
      if(StringLen(fields[i]) < 2)
        return false;

      ushort record_type = StringGetCharacter(fields[i], 0);
      string record;
      if(!DecodeSnapshotRecord(StringSubstr(fields[i], 1), record) ||
         !ValidateSnapshotRecordFields(record))
        return false;

      string values[];
      int value_count = StringSplit(record, '|', values);
      if(record_type == 'R')
      {
        int request_field_count = has_initial_config_payload
                                  ? 26
                                  : (has_request_time_payload
                                     ? 21
                                     : (is_deal_v2_payload ? 20 : 11));
        if(value_count != request_field_count ||
           request_index >= (int)request_count_long)
          return false;

        STGKGridMappingRequestState request;
        int level_index = 0;
        double requested_volume = 0.0;
        long request_epoch = 0;
        if(!IsToken(values[0]) ||
           (values[1] != "BUY" && values[1] != "SELL") ||
           (values[2] != "ANCHOR" && values[2] != "LEVEL") ||
           !ParseSignedInteger(values[3], level_index) ||
           !ParsePositiveDouble(values[4], requested_volume) ||
           !IsDecimalString(values[5], true) ||
           !IsDecimalString(values[7], true) ||
           !IsDecimalString(values[8], true) ||
           !IsBooleanToken(values[9]) ||
           !IsBooleanToken(values[10]))
          return false;

        request_epoch = StringToInteger(values[5]);

        bool has_execution_result = values[9] == "1";
        bool unresolved = values[10] == "1";
        string outcome = values[6] == "-" ? "" : values[6];
        string request_type = is_deal_v2_payload ? values[11] :
          TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY;
        if((request_type != TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY &&
            request_type != TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY) ||
           (request_epoch != config_epoch &&
            !(request_type ==
                TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY &&
              request_epoch == 0)) ||
           (values[1] != "BUY" && values[1] != "SELL") ||
           (request_type == TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY &&
            values[1] != mode) ||
           (values[2] == "ANCHOR" && level_index != -1) ||
           (values[2] == "LEVEL" &&
            !IsValidGridLevelIndexForCounts(
              level_index,
              snapshot_lower_level_count,
              snapshot_upper_level_count)) ||
           (has_execution_result && !IsAcceptedOutcome(outcome)) ||
           (!has_execution_result &&
            (outcome != "" || values[7] != "0" || values[8] != "0" || !unresolved)) ||
           (has_execution_result && outcome == "-") ||
           (request_type == TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY &&
            (request_epoch != 0 || values[2] != "ANCHOR")))
          return false;

        bool order_finalized = false;
        bool no_fill = false;
        string final_state = "";
        string final_position = TGK_GRID_MAPPING_FINALIZATION_NO_POSITION;
        int final_deal_count = 0;
        double final_volume = 0.0;
        double final_vwap = 0.0;
        long final_time_ms = 0;
        long request_time_ms = 0;
        if(has_request_time_payload &&
           (!ParseLongText(values[20], request_time_ms) ||
            request_time_ms < 0))
          return false;

        // WP-06C.1 STATE v5 request-time configuration (D-06-08).
        bool has_initial_config = false;
        double initial_lower_bound = 0.0;
        double initial_upper_bound = 0.0;
        double initial_grid_step = 0.0;
        double initial_fixed_lot = 0.0;
        if(has_initial_config_payload)
        {
          if(!IsBooleanToken(values[21]) ||
             !IsNumberString(values[22], false) ||
             !IsNumberString(values[23], false) ||
             !IsNumberString(values[24], false) ||
             !IsNumberString(values[25], false))
            return false;

          has_initial_config = values[21] == "1";
          initial_upper_bound = StringToDouble(values[22]);
          initial_lower_bound = StringToDouble(values[23]);
          initial_grid_step = StringToDouble(values[24]);
          initial_fixed_lot = StringToDouble(values[25]);

          if(!has_initial_config)
          {
            if(!IsVolumeEqual(initial_upper_bound, 0.0) ||
               !IsVolumeEqual(initial_lower_bound, 0.0) ||
               !IsVolumeEqual(initial_grid_step, 0.0) ||
               !IsVolumeEqual(initial_fixed_lot, 0.0))
              return false;
          }
          else
          {
            int stored_digits = 0;
            double stored_lot = 0.0;
            if(request_type !=
                 TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY ||
               request_epoch != 0 ||
               !MathIsValidNumber(initial_upper_bound) ||
               !MathIsValidNumber(initial_lower_bound) ||
               !MathIsValidNumber(initial_grid_step) ||
               initial_lower_bound <= 0.0 ||
               initial_upper_bound <= 0.0 ||
               initial_lower_bound >= initial_upper_bound ||
               initial_grid_step <= 0.0 ||
               initial_upper_bound - initial_lower_bound <
                 initial_grid_step ||
               !TGKGridNormalizeFixedLot(
                 m_symbol,
                 initial_fixed_lot,
                 stored_lot,
                 stored_digits) ||
               !IsVolumeEqual(stored_lot, requested_volume))
              return false;
          }
        }
        if(is_deal_v2_payload)
        {
          if(!IsBooleanToken(values[12]) ||
             !IsBooleanToken(values[13]) ||
             !IsSignedIntegerString(values[16]) ||
             !IsNumberString(values[17], false) ||
             !IsNumberString(values[18], false) ||
             !ParseLongText(values[19], final_time_ms) ||
             final_time_ms < 0)
            return false;

          order_finalized = values[12] == "1";
          no_fill = values[13] == "1";
          final_state = values[14];
          final_position = values[15];
          final_deal_count = (int)StringToInteger(values[16]);
          final_volume = StringToDouble(values[17]);
          final_vwap = StringToDouble(values[18]);

          if(!order_finalized)
          {
            if(no_fill ||
               final_state != "-" ||
               final_position != TGK_GRID_MAPPING_FINALIZATION_NO_POSITION ||
               final_deal_count != 0 ||
               !IsVolumeEqual(final_volume, 0.0) ||
               !IsVolumeEqual(final_vwap, 0.0) ||
               final_time_ms != 0)
              return false;
          }
          else
          {
            if(!IsTerminalOrderState(final_state) ||
               !has_execution_result)
              return false;
            if(no_fill)
            {
              if(final_position !=
                   TGK_GRID_MAPPING_FINALIZATION_NO_POSITION ||
                 final_deal_count != 0 ||
                 !IsVolumeEqual(final_volume, 0.0) ||
                 !IsVolumeEqual(final_vwap, 0.0) ||
                 unresolved)
                return false;
            }
            else if(!IsDecimalString(final_position) ||
                    final_deal_count <= 0 ||
                    final_volume <= 0.0 ||
                    final_vwap <= 0.0)
              return false;
          }
        }

        for(int j = 0; j < request_index; j++)
        {
          if(snapshot_requests[j].request_id == values[0])
            return false;
        }

        request.request_id = values[0];
        request.mode = values[1];
        request.target_kind = values[2];
        request.level_index = level_index;
        request.requested_volume = requested_volume;
        request.config_epoch = request_epoch;
        request.execution_outcome = outcome;
        request.order_ticket = values[7];
        request.deal_ticket = values[8];
        request.has_execution_result = has_execution_result;
        request.unresolved = unresolved;
        request.request_type = request_type;
        request.request_time_ms = request_time_ms;
        request.has_initial_config = has_initial_config;
        request.initial_lower_bound = initial_lower_bound;
        request.initial_upper_bound = initial_upper_bound;
        request.initial_grid_step = initial_grid_step;
        request.initial_fixed_lot = initial_fixed_lot;
        request.order_finalized = order_finalized;
        request.no_fill = no_fill;
        request.final_order_state = final_state;
        request.final_position_identifier = final_position;
        request.final_deal_count = final_deal_count;
        request.final_volume = final_volume;
        request.final_vwap = final_vwap;
        request.final_time_ms = final_time_ms;
        snapshot_requests[request_index++] = request;
        if(unresolved)
          unresolved_count++;
      }
      else if(record_type == 'D')
      {
        int deal_field_count = is_deal_v2_payload ? 12 : 4;
        if(value_count != deal_field_count ||
           deal_index >= (int)deal_count_long)
          return false;

        int request_position = FindRequestInSnapshot(snapshot_requests, values[0]);
        string deal_order_ticket = is_deal_v2_payload ? values[1] : "0";
        string deal_ticket = is_deal_v2_payload ? values[2] : values[1];
        string deal_position = is_deal_v2_payload ? values[3] : values[2];
        string deal_volume_text = is_deal_v2_payload ? values[8] : values[3];
        double deal_volume = 0.0;
        double deal_price = 0.0;
        long deal_time_ms = 0;
        bool has_full_evidence = false;
        bool has_finalized_mapped_request =
          request_position >= 0 &&
          has_request_time_payload &&
          snapshot_requests[request_position].order_finalized &&
          !snapshot_requests[request_position].no_fill &&
          !snapshot_requests[request_position].unresolved;
        if(request_position < 0 ||
           (!snapshot_requests[request_position].unresolved &&
            !has_finalized_mapped_request) ||
           !snapshot_requests[request_position].has_execution_result ||
           !IsAcceptedOutcome(snapshot_requests[request_position].execution_outcome) ||
           !IsDecimalString(deal_order_ticket, true) ||
           !IsDecimalString(deal_ticket) ||
           !IsDecimalString(deal_position) ||
           !ParsePositiveDouble(deal_volume_text, deal_volume))
          return false;

        if(is_deal_v2_payload)
        {
          long deal_magic = 0;
          if(!IsBooleanToken(values[11]) ||
             values[4] != m_symbol ||
             !ParseMagic(values[5], deal_magic) ||
             deal_magic != m_magic_number ||
             values[6] != "IN" ||
             values[7] != snapshot_requests[request_position].mode)
            return false;

          has_full_evidence = values[11] == "1";
          if(has_full_evidence)
          {
            if(!IsDecimalString(deal_order_ticket) ||
               !ParsePositiveDouble(values[9], deal_price) ||
               !ParseLongText(values[10], deal_time_ms) ||
               deal_time_ms < 0 ||
               deal_order_ticket !=
                 snapshot_requests[request_position].order_ticket)
              return false;
          }
          else if(deal_order_ticket != "0" ||
                  !IsVolumeEqual(StringToDouble(values[9]), 0.0) ||
                  values[10] != "0")
            return false;
        }

        int request_deal_count = 0;
        double associated_volume = deal_volume;
        for(int j = 0; j < deal_index; j++)
        {
          if(snapshot_deals[j].deal_ticket == deal_ticket)
            return false;
          if(snapshot_deals[j].request_id == values[0])
          {
            if(snapshot_deals[j].position_identifier != deal_position)
              return false;
            request_deal_count++;
            associated_volume += snapshot_deals[j].volume;
          }
        }
        if(request_deal_count >= TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST ||
           associated_volume >
             snapshot_requests[request_position].requested_volume + 0.00000001)
          return false;

        snapshot_deals[deal_index].request_id = values[0];
        snapshot_deals[deal_index].order_ticket = deal_order_ticket;
        snapshot_deals[deal_index].deal_ticket = deal_ticket;
        snapshot_deals[deal_index].position_identifier = deal_position;
        snapshot_deals[deal_index].symbol = m_symbol;
        snapshot_deals[deal_index].magic_number = m_magic_number;
        snapshot_deals[deal_index].deal_entry = "IN";
        snapshot_deals[deal_index].deal_type =
          snapshot_requests[request_position].mode;
        snapshot_deals[deal_index].volume = deal_volume;
        snapshot_deals[deal_index].price = deal_price;
        snapshot_deals[deal_index].deal_time_ms = deal_time_ms;
        snapshot_deals[deal_index].has_full_evidence = has_full_evidence;
        deal_index++;
      }
      else if(record_type == 'P')
      {
        if(value_count != 9 ||
           position_index >= (int)position_count_long)
          return false;

        int request_position = FindRequestInSnapshot(snapshot_requests, values[0]);
        long position_magic = 0;
        int level_index = 0;
        double position_volume = 0.0;
        long position_epoch = 0;
        if(request_position < 0 ||
           snapshot_requests[request_position].unresolved ||
           !snapshot_requests[request_position].has_execution_result ||
           !IsAcceptedOutcome(snapshot_requests[request_position].execution_outcome) ||
           values[1] != m_symbol ||
           !ParseMagic(values[2], position_magic) ||
           position_magic != m_magic_number ||
           (values[3] != "ANCHOR" && values[3] != "LEVEL") ||
           !ParseSignedInteger(values[4], level_index) ||
           !IsDecimalString(values[5]) ||
           !IsDecimalString(values[6]) ||
           !ParsePositiveDouble(values[7], position_volume) ||
           !ParsePositiveLong(values[8], position_epoch) ||
           position_epoch != config_epoch ||
           snapshot_requests[request_position].target_kind != values[3] ||
           snapshot_requests[request_position].level_index != level_index ||
           position_volume >
             snapshot_requests[request_position].requested_volume + 0.00000001 ||
           (values[3] == "ANCHOR" && level_index != -1) ||
           (values[3] == "LEVEL" &&
            !IsValidGridLevelIndexForCounts(
              level_index,
              snapshot_lower_level_count,
              snapshot_upper_level_count)))
          return false;

        // B-CR-01: a durable Mapping requires finalized fill evidence, the
        // exact final Position Identifier and the exact aggregate volume.
        if(!snapshot_requests[request_position].order_finalized ||
           snapshot_requests[request_position].no_fill ||
           snapshot_requests[request_position].final_position_identifier !=
             values[5] ||
           !IsVolumeEqual(
             position_volume,
             snapshot_requests[request_position].final_volume))
          return false;

        for(int j = 0; j < position_index; j++)
        {
          if(snapshot_positions[j].request_id == values[0] ||
             snapshot_positions[j].position_identifier == values[5] ||
             snapshot_positions[j].position_ticket == values[6] ||
             (snapshot_positions[j].target_kind == values[3] &&
              snapshot_positions[j].level_index == level_index))
            return false;
        }

        // STATE v4 retains finalized Deal evidence after Mapping. Older
        // STATE v1-v3 snapshots intentionally remain readable with their
        // historical prune-after-Mapping representation.
        if(!has_request_time_payload)
        {
          for(int j = 0; j < deal_index; j++)
          {
            if(snapshot_deals[j].request_id == values[0])
              return false;
          }
        }

        snapshot_positions[position_index].request_id = values[0];
        snapshot_positions[position_index].symbol = values[1];
        snapshot_positions[position_index].magic_number = position_magic;
        snapshot_positions[position_index].target_kind = values[3];
        snapshot_positions[position_index].level_index = level_index;
        snapshot_positions[position_index].position_identifier = values[5];
        snapshot_positions[position_index].position_ticket = values[6];
        snapshot_positions[position_index].volume = position_volume;
        snapshot_positions[position_index].config_epoch = position_epoch;
        position_index++;
      }
      else if(record_type == 'L')
      {
        if(value_count != 3 ||
           level_state_index >= (int)level_state_count_long)
          return false;

        long level_epoch = 0;
        int level_index = 0;
        int state_value = (int)StringToInteger(values[2]);
        if(!ParsePositiveLong(values[0], level_epoch) ||
           level_epoch != config_epoch ||
           !ParseSignedInteger(values[1], level_index) ||
           !IsValidGridLevelIndexForCounts(
             level_index,
             snapshot_lower_level_count,
             snapshot_upper_level_count) ||
           state_value < (int)TGK_GRID_LEVEL_READY ||
           state_value > (int)TGK_GRID_LEVEL_WAIT_ACTIVATION ||
           StringFormat("%d", state_value) != values[2])
          return false;

        for(int j = 0; j < level_state_index; j++)
        {
          if(snapshot_levels[j].level_index == level_index)
            return false;
        }

        snapshot_levels[level_state_index].config_epoch = level_epoch;
        snapshot_levels[level_state_index].level_index = level_index;
        snapshot_levels[level_state_index].state = TGKGridNormalizeLevelState(
          (ENUM_TGK_GRID_LEVEL_STATE)state_value);
        level_state_index++;
      }
      else
      {
        return false;
      }
    }

    if(request_index != request_count_long ||
       deal_index != deal_count_long ||
       position_index != position_count_long ||
       level_state_index != level_state_count_long ||
       unresolved_count > 1)
      return false;

    for(int i = 0; i < request_index; i++)
    {
      if(snapshot_requests[i].unresolved &&
         FindPositionByTargetInSnapshot(
           snapshot_positions,
           snapshot_requests[i].target_kind,
           snapshot_requests[i].level_index) >= 0)
        return false;

      int mapped_position = -1;
      for(int j = 0; j < position_index; j++)
      {
        if(snapshot_positions[j].request_id == snapshot_requests[i].request_id)
        {
          mapped_position = j;
          break;
        }
      }
      if(snapshot_requests[i].unresolved == (mapped_position >= 0))
      {
        // A durable normal no-fill resolution clears the Request without a
        // Mapping; every other resolved/unresolved combination fails closed.
        bool is_resolved_no_fill =
          snapshot_requests[i].order_finalized &&
          snapshot_requests[i].no_fill &&
          !snapshot_requests[i].unresolved &&
          mapped_position < 0;
        if(!is_resolved_no_fill)
          return false;
      }
    }

    for(int i = 0; i < position_index; i++)
    {
      if(snapshot_positions[i].target_kind != "LEVEL")
        continue;

      bool has_active_level = false;
      for(int j = 0; j < level_state_index; j++)
      {
        if(snapshot_levels[j].level_index == snapshot_positions[i].level_index &&
           snapshot_levels[j].state == TGK_GRID_LEVEL_ACTIVE)
        {
          has_active_level = true;
          break;
        }
      }
      if(!has_active_level)
        return false;
    }

    for(int i = 0; i < level_state_index; i++)
    {
      int mapped_position = FindPositionByTargetInSnapshot(
        snapshot_positions,
        "LEVEL",
        snapshot_levels[i].level_index);
      if((snapshot_levels[i].state == TGK_GRID_LEVEL_ACTIVE) !=
         (mapped_position >= 0))
        return false;
    }

    ENUM_TGK_GRID_LEVEL_STATE snapshot_anchor_state = TGKGridNormalizeLevelState(
      (ENUM_TGK_GRID_LEVEL_STATE)anchor_state_long);
    bool has_anchor_mapping =
      FindPositionByTargetInSnapshot(
        snapshot_positions,
        "ANCHOR",
        -1) >= 0;
    if((snapshot_anchor_state == TGK_GRID_LEVEL_ACTIVE) !=
       has_anchor_mapping)
      return false;

    // Validate every durable finalization against the persisted evidence. A
    // legacy v1/v2 snapshot that still carries unresolved provisional Deals
    // cannot prove the exact Order/Price fields, so it fails closed instead of
    // fabricating the missing evidence.
    for(int i = 0; i < request_index; i++)
    {
      if(is_deal_v2_payload)
      {
        if(snapshot_requests[i].order_finalized)
        {
          // A durable Position Mapping does not replace finalized Deal
          // evidence in STATE v4; the exact rows remain available for late
          // callback correlation and must still re-derive finalization.
          bool has_mapping = false;
          for(int k = 0; k < position_index; k++)
          {
            if(snapshot_positions[k].request_id ==
               snapshot_requests[i].request_id)
            {
              has_mapping = true;
              break;
            }
          }
          // STATE v1-v3 snapshots pruned Deal rows after Mapping. Keep
          // those historical snapshots readable, but STATE v4 validates and
          // retains the exact Deal set for late callback correlation.
          int retained_deal_count = 0;
          for(int j = 0; j < deal_index; j++)
          {
            if(snapshot_deals[j].request_id ==
               snapshot_requests[i].request_id)
              retained_deal_count++;
          }
          // Legacy STATE v1-v3 snapshots may have pruned Deal rows after
          // Mapping. STATE v4 must retain the complete positive-fill Deal set;
          // a mapped v4 snapshot with missing evidence is corrupt and fails closed.
          if(has_mapping && !has_request_time_payload)
            continue;

          int finalized_deals = 0;
          double finalized_volume = 0.0;
          double priced_volume = 0.0;
          string finalized_position = "";
          for(int j = 0; j < deal_index; j++)
          {
            if(snapshot_deals[j].request_id !=
               snapshot_requests[i].request_id)
              continue;
            if(!snapshot_deals[j].has_full_evidence ||
               snapshot_deals[j].order_ticket !=
                 snapshot_requests[i].order_ticket)
              return false;
            if(finalized_deals == 0)
              finalized_position =
                snapshot_deals[j].position_identifier;
            else if(finalized_position !=
                    snapshot_deals[j].position_identifier)
              return false;
            finalized_deals++;
            finalized_volume += snapshot_deals[j].volume;
            priced_volume += snapshot_deals[j].volume *
                             snapshot_deals[j].price;
          }

          if(snapshot_requests[i].no_fill)
          {
            if(finalized_deals != 0)
              return false;
          }
          else
          {
            if(finalized_deals !=
                 snapshot_requests[i].final_deal_count ||
               finalized_position !=
                 snapshot_requests[i].final_position_identifier ||
               !IsVolumeEqual(
                 finalized_volume,
                 snapshot_requests[i].final_volume))
              return false;

            double recomputed_vwap = priced_volume / finalized_volume;
            if(MathAbs(recomputed_vwap -
                       snapshot_requests[i].final_vwap) >
               0.000001 * (1.0 + MathAbs(recomputed_vwap)))
              return false;
          }
        }
      }
      else if(snapshot_requests[i].unresolved)
      {
        for(int j = 0; j < deal_index; j++)
        {
          if(snapshot_deals[j].request_id ==
             snapshot_requests[i].request_id)
            return false;
        }
      }
    }

    if(config_epoch == 0 && request_index > 0)
    {
      for(int i = 0; i < request_index; i++)
      {
        if(snapshot_requests[i].request_type !=
           TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY)
          return false;
      }
    }

    if(ArrayResize(m_requests, request_index) != request_index ||
       ArrayResize(m_deals, deal_index) != deal_index ||
       ArrayResize(m_positions, position_index) != position_index ||
       ArrayResize(m_levels, level_state_index) != level_state_index)
      return false;

    for(int i = 0; i < request_index; i++)
      m_requests[i] = snapshot_requests[i];
    for(int i = 0; i < deal_index; i++)
      m_deals[i] = snapshot_deals[i];
    for(int i = 0; i < position_index; i++)
      m_positions[i] = snapshot_positions[i];
    for(int i = 0; i < level_state_index; i++)
      m_levels[i] = snapshot_levels[i];

    m_last_sequence = last_sequence;
    m_config_epoch = config_epoch;
    m_mode = mode;
    m_grid_step = grid_step;
    m_lower_bound = lower_bound;
    m_upper_bound = upper_bound;
    m_anchor_price = anchor_price;
    m_level_count = (int)level_count_long;
    m_lower_level_count = snapshot_lower_level_count;
    m_upper_level_count = snapshot_upper_level_count;
    m_has_fixed_lot = snapshot_has_fixed_lot;
    m_fixed_lot = snapshot_fixed_lot;
    m_fixed_lot_migration_key = snapshot_migration_key;
    m_anchor_state = snapshot_anchor_state;
    m_has_anchor = snapshot_has_anchor;
    m_last_mode_reset_key = snapshot_last_reset_key;
    m_pending_mode_reset = snapshot_pending_mode_reset;
    m_pending_reset_key = snapshot_pending_reset_key;
    m_pending_source_epoch = snapshot_pending_source_epoch;
    m_pending_mode = snapshot_pending_mode;
    m_pending_grid_step = snapshot_pending_step;
    m_pending_lower_bound = snapshot_pending_lower;
    m_pending_upper_bound = snapshot_pending_upper;
    m_failed = false;
    m_recovery_status = TGK_GRID_MAPPING_STATUS_NORMAL;
    return true;
  }

  bool RestoreSnapshot(string payload, long checkpoint_sequence)
  {
    if(!RestoreSnapshotInternal(payload, checkpoint_sequence))
    {
      m_failed = true;
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }
    return true;
  }

  // Test seam for the rollback-failure path. Production never enables it; it
  // exists so the Fail Closed guarantee of ApplyReconciliationBatch() can be
  // verified without inducing an allocation failure.
  bool SetRestoreFailureInjectionForTest(bool enabled)
  {
    m_restore_failure_injected = enabled;
    return true;
  }

  // Applies one already-persisted Journal record to the live Reducer. The
  // Caller must have appended it at LastSequence() + 1; this method never
  // writes. A false return leaves the in-memory state untouched, so the
  // Caller must enter Recovery Required and rebuild from the Journal.
  bool ApplyCommittedRecord(
    ENUM_TGK_GRID_MAPPING_RECORD_TYPE record_type,
    string payload)
  {
    if(!m_initialized ||
       m_failed ||
       m_recovery_status != TGK_GRID_MAPPING_STATUS_NORMAL)
      return false;

    STGKGridMappingJournalRecord record;
    record.sequence = m_last_sequence + 1;
    record.record_type = record_type;
    record.payload = payload;
    return ApplyRecord(record);
  }

  // WP-06D: read-only volume-weighted Deal fill projection for one exact
  // Position Identifier. The broker-side TP target is derived from durable Deal
  // evidence, never from a request quote, a persisted Ticket or the current
  // UI Input. It never mutates Deal evidence and never reads Closing Deals.
  bool TryGetPositionFillProjection(
    string position_identifier,
    bool &has_evidence,
    string &request_id,
    double &aggregate_volume,
    double &fill_vwap)
  {
    has_evidence = false;
    request_id = "";
    aggregate_volume = 0.0;
    fill_vwap = 0.0;

    if(!IsRuntimeViewHealthy() ||
       !IsDecimalString(position_identifier))
      return false;

    int matching_deals = 0;
    double deal_volume = 0.0;
    double priced_volume = 0.0;

    for(int index = 0; index < ArraySize(m_deals); index++)
    {
      if(m_deals[index].position_identifier != position_identifier)
        continue;

      if(!m_deals[index].has_full_evidence ||
         m_deals[index].volume <= 0.0 ||
         m_deals[index].price <= 0.0)
        return false;

      if(matching_deals == 0)
        request_id = m_deals[index].request_id;
      else if(request_id != m_deals[index].request_id)
        return false;

      matching_deals++;
      deal_volume += m_deals[index].volume;
      priced_volume += m_deals[index].volume * m_deals[index].price;
    }

    if(matching_deals == 0)
    {
      request_id = "";
      return true;
    }

    if(deal_volume <= 0.0 || !MathIsValidNumber(priced_volume))
      return false;

    has_evidence = true;
    aggregate_volume = deal_volume;
    fill_vwap = priced_volume / deal_volume;
    return MathIsValidNumber(fill_vwap) && fill_vwap > 0.0;
  }

  // Read-only Deal Association projection. Reconciliation uses it to prove
  // that an Owned Live Position without a Mapping belongs to the single
  // unresolved Entry Request. It never mutates Deal state and never reads
  // Closing Deal History.
  bool TryGetDealAssociationProjection(
    string position_identifier,
    bool &has_association,
    string &request_id,
    double &associated_volume)
  {
    has_association = false;
    request_id = "";
    associated_volume = 0.0;

    if(!IsRuntimeViewHealthy() ||
       !IsDecimalString(position_identifier))
      return false;

    int matching_deals = 0;
    for(int index = 0; index < ArraySize(m_deals); index++)
    {
      if(m_deals[index].position_identifier != position_identifier)
        continue;

      if(matching_deals == 0)
        request_id = m_deals[index].request_id;
      else if(request_id != m_deals[index].request_id)
        return false;

      matching_deals++;
      associated_volume += m_deals[index].volume;
    }

    if(matching_deals == 0)
    {
      request_id = "";
      associated_volume = 0.0;
      return true;
    }

    has_association = true;
    return true;
  }

  long LastSequence()
  {
    return m_last_sequence;
  }

  ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS RecoveryStatus()
  {
    return m_recovery_status;
  }

  // Confirms that this healthy Reducer contains the Candidate's exact
  // Instance and committed Grid configuration.
  bool MatchesContext(
    string instance_id,
    string symbol,
    long magic_number,
    ENUM_TGK_GRID_MODE mode,
    long config_epoch
  )
  {
    string mode_value = "";
    if(mode == TGK_GRID_MODE_BUY)
      mode_value = "BUY";
    else if(mode == TGK_GRID_MODE_SELL)
      mode_value = "SELL";

    return m_initialized &&
           !m_failed &&
           m_recovery_status == TGK_GRID_MAPPING_STATUS_NORMAL &&
           instance_id == m_instance_id &&
           symbol == m_symbol &&
           magic_number == m_magic_number &&
           mode_value != "" &&
           mode_value == m_mode &&
           config_epoch > 0 &&
           config_epoch == m_config_epoch;
  }

  // Returns false when the target is invalid, state is unhealthy, or the
  // Reducer contains more than one mapping for the requested logical target.
  bool TryGetPositionMapping(
    bool is_anchor,
    int level_index,
    bool &has_position_mapping
  )
  {
    has_position_mapping = false;
    if(!m_initialized ||
       m_failed ||
       m_recovery_status != TGK_GRID_MAPPING_STATUS_NORMAL ||
       m_config_epoch <= 0)
      return false;

    string target_kind = "LEVEL";
    if(is_anchor)
    {
      if(level_index != -1)
        return false;
      target_kind = "ANCHOR";
    }
    else if(!IsValidGridLevelIndex(level_index))
    {
      return false;
    }

    int matching_positions = 0;
    for(int index = 0; index < ArraySize(m_positions); index++)
    {
      if(m_positions[index].target_kind == target_kind &&
         m_positions[index].level_index == level_index)
        matching_positions++;
    }

    if(matching_positions > 1)
      return false;

    has_position_mapping = matching_positions == 1;
    return true;
  }

  // Returns the Anchor State of a healthy Reducer only after a committed
  // RESET_COMMITTED established the Grid configuration. An invalid stored
  // value fails closed, and the output always receives a deterministic default.
  bool TryGetAnchorState(ENUM_TGK_GRID_LEVEL_STATE &state)
  {
    state = TGK_GRID_LEVEL_READY;
    if(!m_initialized ||
       m_failed ||
       m_recovery_status != TGK_GRID_MAPPING_STATUS_NORMAL ||
       m_config_epoch <= 0 ||
       !IsValidGridLevelStateValue(m_anchor_state))
      return false;

    state = TGKGridNormalizeLevelState(m_anchor_state);
    return true;
  }

  // Typed read-only projection of the committed Grid configuration. Runtime
  // Hydration compares its requested geometry against this projection before it
  // applies any Runtime state. The projection never mutates the committed
  // configuration and returns false instead of exposing a partial value.
  bool TryGetPersistedConfig(STGKGridPersistedConfigProjection &config)
  {
    config.instance_id = "";
    config.symbol = "";
    config.magic_number = 0;
    config.mode = TGK_GRID_MODE_BUY;
    config.anchor_price = 0.0;
    config.grid_step = 0.0;
    config.lower_bound = 0.0;
    config.upper_bound = 0.0;
    config.persisted_level_count = 0;
    config.config_epoch = 0;
    config.has_anchor = false;
    config.has_fixed_lot = false;
    config.fixed_lot = 0.0;
    config.fixed_lot_migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;

    if(!IsRuntimeViewHealthy() ||
       !IsToken(m_instance_id) ||
       m_symbol == "" ||
       m_magic_number <= 0)
      return false;

    ENUM_TGK_GRID_MODE mode;
    if(m_mode == "BUY")
      mode = TGK_GRID_MODE_BUY;
    else if(m_mode == "SELL")
      mode = TGK_GRID_MODE_SELL;
    else
      return false;

    if(m_level_count <= 1 ||
       ArraySize(m_levels) != m_level_count - 1 ||
       !MathIsValidNumber(m_anchor_price) ||
       !MathIsValidNumber(m_grid_step) ||
       !MathIsValidNumber(m_lower_bound) ||
       !MathIsValidNumber(m_upper_bound) ||
       m_grid_step <= 0.0 ||
       m_lower_bound > m_anchor_price ||
       m_anchor_price > m_upper_bound)
      return false;

    config.instance_id = m_instance_id;
    config.symbol = m_symbol;
    config.magic_number = m_magic_number;
    config.mode = mode;
    config.anchor_price = m_anchor_price;
    config.grid_step = m_grid_step;
    config.lower_bound = m_lower_bound;
    config.upper_bound = m_upper_bound;
    config.persisted_level_count = m_level_count;
    config.config_epoch = m_config_epoch;
    config.has_anchor = m_has_anchor;
    if(m_has_fixed_lot)
    {
      int volume_digits = 0;
      double normalized_lot = 0.0;
      if(!TGKGridNormalizeFixedLot(
        m_symbol,
        m_fixed_lot,
        normalized_lot,
        volume_digits) ||
         !IsToken(m_fixed_lot_migration_key))
        return false;

      config.has_fixed_lot = true;
      config.fixed_lot = normalized_lot;
      config.fixed_lot_migration_key = m_fixed_lot_migration_key;
    }
    return true;
  }

  // WP-06D read-only projection of a committed but anchorless canonical
  // configuration. "has_config" distinguishes "not anchorless" from an
  // unhealthy store, so the anchored-only TryGetPersistedConfig() keeps its
  // exact existing meaning.
  bool TryGetAnchorlessConfig(
    STGKGridPersistedConfigProjection &config,
    bool &has_config)
  {
    config.instance_id = "";
    config.symbol = "";
    config.magic_number = 0;
    config.mode = TGK_GRID_MODE_BUY;
    config.anchor_price = 0.0;
    config.grid_step = 0.0;
    config.lower_bound = 0.0;
    config.upper_bound = 0.0;
    config.persisted_level_count = 0;
    config.config_epoch = 0;
    config.has_anchor = false;
    config.has_fixed_lot = false;
    config.fixed_lot = 0.0;
    config.fixed_lot_migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;
    has_config = false;

    if(!IsRuntimeViewHealthy() ||
       !IsToken(m_instance_id) ||
       m_symbol == "" ||
       m_magic_number <= 0)
      return false;

    if(m_config_epoch <= 0 || m_has_anchor)
      return true;

    if(m_level_count != 0 ||
       ArraySize(m_levels) != 0 ||
       ArraySize(m_positions) != 0 ||
       m_pending_mode_reset ||
       !m_has_fixed_lot)
      return false;

    ENUM_TGK_GRID_MODE mode;
    if(m_mode == "BUY")
      mode = TGK_GRID_MODE_BUY;
    else if(m_mode == "SELL")
      mode = TGK_GRID_MODE_SELL;
    else
      return false;

    if(!MathIsValidNumber(m_grid_step) ||
       !MathIsValidNumber(m_lower_bound) ||
       !MathIsValidNumber(m_upper_bound) ||
       m_grid_step <= 0.0 ||
       m_lower_bound <= 0.0 ||
       m_upper_bound <= m_lower_bound ||
       m_upper_bound - m_lower_bound < m_grid_step)
      return false;

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!TGKGridNormalizeFixedLot(
      m_symbol,
      m_fixed_lot,
      normalized_lot,
      volume_digits) ||
       !IsToken(m_fixed_lot_migration_key))
      return false;

    config.instance_id = m_instance_id;
    config.symbol = m_symbol;
    config.magic_number = m_magic_number;
    config.mode = mode;
    config.anchor_price = 0.0;
    config.grid_step = m_grid_step;
    config.lower_bound = m_lower_bound;
    config.upper_bound = m_upper_bound;
    config.persisted_level_count = 0;
    config.config_epoch = m_config_epoch;
    config.has_anchor = false;
    config.has_fixed_lot = true;
    config.fixed_lot = normalized_lot;
    config.fixed_lot_migration_key = m_fixed_lot_migration_key;
    has_config = true;
    return true;
  }

  // True only when the committed canonical history contains a durably applied
  // Mode Reset. Repair eligibility depends on this evidence.
  bool HasCommittedModeReset()
  {
    return IsRuntimeViewHealthy() &&
           m_last_mode_reset_key != "" &&
           IsToken(m_last_mode_reset_key);
  }

  string LastModeResetKey()
  {
    return m_last_mode_reset_key;
  }

  bool HasAnchor()
  {
    return IsRuntimeViewHealthy() && m_has_anchor;
  }

  // Read-only projection of the durable pending Mode Reset intent. It never
  // mutates state and never approves a close or a commit.
  bool TryGetPendingModeReset(
    bool &has_pending,
    STGKGridPendingModeResetProjection &projection)
  {
    projection.present = false;
    projection.reset_key = "";
    projection.source_epoch = 0;
    projection.target_mode = TGK_GRID_MODE_BUY;
    projection.target_grid_step = 0.0;
    projection.target_lower_bound = 0.0;
    projection.target_upper_bound = 0.0;
    has_pending = false;

    if(!IsRuntimeViewHealthy())
      return false;

    if(!m_pending_mode_reset)
      return true;

    if(!IsToken(m_pending_reset_key) ||
       (m_pending_mode != "BUY" && m_pending_mode != "SELL") ||
       m_pending_source_epoch <= 0)
      return false;

    projection.present = true;
    projection.reset_key = m_pending_reset_key;
    projection.source_epoch = m_pending_source_epoch;
    projection.target_mode = m_pending_mode == "BUY"
                             ? TGK_GRID_MODE_BUY
                             : TGK_GRID_MODE_SELL;
    projection.target_grid_step = m_pending_grid_step;
    projection.target_lower_bound = m_pending_lower_bound;
    projection.target_upper_bound = m_pending_upper_bound;
    has_pending = true;
    return true;
  }

  // D-06-04 migration payload builder. The Caller must append and flush this
  // exact payload, then apply it with ApplyCommittedRecord(), so the durable
  // record always precedes in-memory publication. A fresh instance has no
  // committed configuration, so it can never be migrated here: WP-06C's
  // Initial Bootstrap owns that case.
  bool BuildFixedLotMigrationPayload(double fixed_lot, string &payload)
  {
    payload = "";
    long source_epoch = m_config_epoch;

    if(!IsRuntimeViewHealthy() ||
       source_epoch <= 0 ||
       m_has_fixed_lot ||
       ArraySize(m_positions) > 0 ||
       HasUnresolvedRequestInternal())
      return false;

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!TGKGridNormalizeFixedLot(
      m_symbol,
      fixed_lot,
      normalized_lot,
      volume_digits))
      return false;

    string migration_key = TGKGridFixedLotMigrationKey(
      m_instance_id,
      m_magic_number,
      source_epoch);

    payload = StringFormat(
      "%s|FIXED_LOT_MIGRATION|%s|%s|%I64d|%I64d|%s|%s",
      TGK_GRID_MAPPING_PAYLOAD_VERSION,
      m_instance_id,
      m_symbol,
      m_magic_number,
      source_epoch,
      migration_key,
      DoubleToString(normalized_lot, volume_digits));
    return true;
  }

  // Typed read-only projection of the canonical Fixed Lot. "has_fixed_lot"
  // reports explicit absence, while a false return reports an unhealthy
  // Reducer.
  bool TryGetFixedLot(
    bool &has_fixed_lot,
    double &fixed_lot,
    string &migration_key)
  {
    has_fixed_lot = false;
    fixed_lot = 0.0;
    migration_key = TGK_GRID_FIXED_LOT_ABSENT_TOKEN;

    if(!IsRuntimeViewHealthy())
      return false;

    if(!m_has_fixed_lot)
      return true;

    int volume_digits = 0;
    double normalized_lot = 0.0;
    if(!TGKGridNormalizeFixedLot(
      m_symbol,
      m_fixed_lot,
      normalized_lot,
      volume_digits) ||
       !IsToken(m_fixed_lot_migration_key))
      return false;

    has_fixed_lot = true;
    fixed_lot = normalized_lot;
    migration_key = m_fixed_lot_migration_key;
    return true;
  }

  // Read-only Deal evidence lookup for the Correlator's idempotency check.
  // A found Deal is returned exactly as persisted; the Correlator compares the
  // full tuple and never overwrites or double-counts it.
  bool TryGetDealEvidence(
    string deal_ticket,
    STGKGridMappingDealState &deal,
    bool &found)
  {
    STGKGridMappingDealState cleared;
    deal = cleared;
    found = false;

    if(!m_initialized || m_failed || !IsDecimalString(deal_ticket))
      return false;

    int index = FindDeal(deal_ticket);
    if(index < 0)
      return true;

    deal = m_deals[index];
    found = true;
    return true;
  }

  // WP-06C.1: the committed Config Epoch. A valid pre-configuration instance
  // reports 0, and an unhealthy Reducer never reports a usable epoch.
  long ConfigEpoch()
  {
    if(!m_initialized || m_failed)
      return 0;
    return m_config_epoch;
  }

  // True only for a committed canonical Grid configuration.
  bool HasCanonicalConfig()
  {
    return IsRuntimeViewHealthy() && m_level_count > 1;
  }

  // WP-06C.1 read-only projection of the one pre-configuration INITIAL_ENTRY
  // Request. It reports exactly the durable captured configuration and
  // execution/finalization evidence; it never mutates or approves anything.
  bool TryGetInitialIntentProjection(
    bool &has_projection,
    STGKGridInitialIntentProjection &projection)
  {
    projection.present = false;
    projection.request_id = "";
    projection.mode = "";
    projection.order_ticket = "";
    projection.request_time_ms = 0;
    projection.requested_volume = 0.0;
    projection.has_config = false;
    projection.lower_bound = 0.0;
    projection.upper_bound = 0.0;
    projection.grid_step = 0.0;
    projection.fixed_lot = 0.0;
    projection.has_execution_result = false;
    projection.accepted_outcome = false;
    projection.has_positive_order_ticket = false;
    projection.order_finalized = false;
    projection.no_fill = false;
    projection.final_deal_count = 0;
    projection.final_volume = 0.0;
    projection.final_vwap = 0.0;
    projection.final_position_identifier = "";
    projection.unresolved = false;
    projection.config_epoch = 0;
    projection.post_reset = false;
    has_projection = false;

    if(!IsEvidenceViewHealthy())
      return false;

    // More than one Initial Request at pre-configuration is contradictory.
    int found_index = -1;
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].request_type !=
         TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY)
        continue;
      if(found_index >= 0)
        return false;
      found_index = i;
    }

    if(found_index < 0)
      return true;

    if(!IsToken(m_requests[found_index].request_id) ||
       (m_requests[found_index].mode != "BUY" &&
        m_requests[found_index].mode != "SELL") ||
       !MathIsValidNumber(m_requests[found_index].requested_volume) ||
       m_requests[found_index].requested_volume <= 0.0)
      return false;

    long positive_ticket = 0;
    projection.present = true;
    projection.request_id = m_requests[found_index].request_id;
    projection.mode = m_requests[found_index].mode;
    projection.order_ticket = m_requests[found_index].order_ticket;
    projection.request_time_ms = m_requests[found_index].request_time_ms;
    projection.requested_volume =
      m_requests[found_index].requested_volume;
    projection.has_config = m_requests[found_index].has_initial_config;
    projection.lower_bound = m_requests[found_index].initial_lower_bound;
    projection.upper_bound = m_requests[found_index].initial_upper_bound;
    projection.grid_step = m_requests[found_index].initial_grid_step;
    projection.fixed_lot = m_requests[found_index].initial_fixed_lot;
    projection.has_execution_result =
      m_requests[found_index].has_execution_result;
    projection.accepted_outcome = IsAcceptedOutcome(
      m_requests[found_index].execution_outcome);
    projection.has_positive_order_ticket = ParsePositiveLong(
      m_requests[found_index].order_ticket,
      positive_ticket);
    projection.order_finalized = m_requests[found_index].order_finalized;
    projection.no_fill = m_requests[found_index].no_fill;
    projection.final_deal_count = m_requests[found_index].final_deal_count;
    projection.final_volume = m_requests[found_index].final_volume;
    projection.final_vwap = m_requests[found_index].final_vwap;
    projection.final_position_identifier =
      m_requests[found_index].final_position_identifier;
    projection.unresolved = m_requests[found_index].unresolved;
    projection.config_epoch = m_requests[found_index].config_epoch;
    projection.post_reset = m_requests[found_index].config_epoch > 0;
    has_projection = true;
    return true;
  }

  // Typed read-only completed-fill projection for WP-06C. Only a durable
  // finalization exposes it; a provisional Deal set never does.
  bool TryGetCompletedFillProjection(
    bool &has_projection,
    STGKGridCompletedFillProjection &projection)
  {
    projection.request_id = "";
    projection.request_type = "";
    projection.target_kind = "";
    projection.level_index = -1;
    projection.order_ticket = "";
    projection.position_identifier = "";
    projection.deal_count = 0;
    projection.aggregate_volume = 0.0;
    projection.fill_price = 0.0;
    projection.finalized = false;
    projection.no_fill = false;
    has_projection = false;

    if(!IsEvidenceViewHealthy())
      return false;

    // More than one completed Request may remain in durable history after
    // no-fill retries or later Grid entries. Requests are appended in durable
    // Journal order and only one may be unresolved at a time, so the last
    // finalized Request in this projection is the latest completion.
    int projection_index = -1;
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].order_finalized)
        projection_index = i;
    }

    if(projection_index < 0)
      return true;

    if(!IsToken(m_requests[projection_index].request_id) ||
       !IsDecimalString(m_requests[projection_index].order_ticket) ||
       !IsFinalizationStatus(m_requests[projection_index].no_fill
                             ? "NO_FILL"
                             : (m_requests[projection_index].final_order_state ==
                                "FILLED"
                                ? "FILLED"
                                : "PARTIAL")))
      return false;

    projection.request_id = m_requests[projection_index].request_id;
    projection.request_type = m_requests[projection_index].request_type;
    projection.target_kind = m_requests[projection_index].target_kind;
    projection.level_index = m_requests[projection_index].level_index;
    projection.order_ticket = m_requests[projection_index].order_ticket;
    projection.position_identifier =
      m_requests[projection_index].final_position_identifier;
    projection.deal_count = m_requests[projection_index].final_deal_count;
    projection.aggregate_volume =
      m_requests[projection_index].final_volume;
    projection.fill_price = m_requests[projection_index].final_vwap;
    projection.finalized = true;
    projection.no_fill = m_requests[projection_index].no_fill;
    has_projection = true;
    return true;
  }

  // Exact-ticket lookup for late callbacks after finalization/Mapping. The
  // returned Request retains its finalized fill-set metadata and Deal evidence.
  bool TryGetFinalizedRequestForOrderTicket(
    string order_ticket,
    bool &has_finalized_request,
    STGKGridMappingRequestState &request)
  {
    STGKGridMappingRequestState cleared;
    request = cleared;
    has_finalized_request = false;

    if(!IsEvidenceViewHealthy() ||
       !IsDecimalString(order_ticket))
      return false;

    int found_index = -1;
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(!m_requests[i].order_finalized ||
         m_requests[i].order_ticket != order_ticket)
        continue;
      if(found_index >= 0)
        return false;
      found_index = i;
    }

    if(found_index < 0)
      return true;

    request = m_requests[found_index];
    has_finalized_request = true;
    return true;
  }

  bool HasNoFillFinalizationForOrderTicket(
    string order_ticket,
    bool &has_no_fill_finalization)
  {
    has_no_fill_finalization = false;
    if(!IsEvidenceViewHealthy() ||
       !IsDecimalString(order_ticket))
      return false;

    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].order_finalized &&
         m_requests[i].no_fill &&
         m_requests[i].order_ticket == order_ticket)
      {
        has_no_fill_finalization = true;
        return true;
      }
    }
    return true;
  }

  int RequestCount()
  {
    return ArraySize(m_requests);
  }

  int DealCount()
  {
    return ArraySize(m_deals);
  }

  int PositionCount()
  {
    return ArraySize(m_positions);
  }

  int LevelCount()
  {
    return ArraySize(m_levels);
  }

  bool HasUnresolvedRequest()
  {
    return HasUnresolvedRequestInternal();
  }

  string UnresolvedRequestId()
  {
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(m_requests[i].unresolved)
        return m_requests[i].request_id;
    }
    return "";
  }

  string PositionIdentifierAt(int index)
  {
    if(index < 0 || index >= ArraySize(m_positions))
      return "";
    return m_positions[index].position_identifier;
  }

  string PositionTicketAt(int index)
  {
    if(index < 0 || index >= ArraySize(m_positions))
      return "";
    return m_positions[index].position_ticket;
  }

  double PositionVolumeAt(int index)
  {
    if(index < 0 || index >= ArraySize(m_positions))
      return 0.0;
    return m_positions[index].volume;
  }

  int LevelStateAt(int level_index)
  {
    int index = FindLevel(level_index);
    if(index < 0)
      return -1;
    return (int)m_levels[index].state;
  }

  // Typed read-only projection for Runtime Restore. The index order is the
  // committed Replay order, so repeated Restores of the same dataset produce
  // the same sequence. Invalid committed fields fail closed.
  bool TryGetPositionMappingAt(
    int index,
    STGKGridPositionMappingProjection &projection)
  {
    projection.position_identifier = "";
    projection.position_ticket = "";
    projection.remaining_volume = 0.0;
    projection.symbol = "";
    projection.magic_number = 0;
    projection.instance_id = "";
    projection.target_kind = "";
    projection.level_index = -1;
    projection.config_epoch = 0;

    if(!IsRuntimeViewHealthy() ||
       index < 0 ||
       index >= ArraySize(m_positions))
      return false;

    bool is_anchor = m_positions[index].target_kind == "ANCHOR";
    if(is_anchor)
    {
      if(m_positions[index].level_index != -1)
        return false;
    }
    else if(m_positions[index].target_kind != "LEVEL" ||
            !IsValidGridLevelIndex(m_positions[index].level_index))
      return false;

    if(m_positions[index].symbol != m_symbol ||
       m_positions[index].magic_number != m_magic_number ||
       m_positions[index].config_epoch != m_config_epoch ||
       !IsDecimalString(m_positions[index].position_identifier) ||
       !IsDecimalString(m_positions[index].position_ticket) ||
       !MathIsValidNumber(m_positions[index].volume) ||
       m_positions[index].volume <= 0.0)
      return false;

    projection.position_identifier = m_positions[index].position_identifier;
    projection.position_ticket = m_positions[index].position_ticket;
    projection.remaining_volume = m_positions[index].volume;
    projection.symbol = m_positions[index].symbol;
    projection.magic_number = m_positions[index].magic_number;
    projection.instance_id = m_instance_id;
    projection.target_kind = m_positions[index].target_kind;
    projection.level_index = m_positions[index].level_index;
    projection.config_epoch = m_positions[index].config_epoch;
    return true;
  }

  // Typed read-only projection of the single unresolved Entry Request.
  // "has_unresolved_request" reports absence, while a false return reports an
  // unhealthy Reducer or a state that cannot be Restored deterministically.
  // The Request is evidence only: Restore never turns it into ACTIVE.
  bool TryGetUnresolvedRequest(
    bool &has_unresolved_request,
    STGKGridMappingRequestState &request)
  {
    STGKGridMappingRequestState cleared;
    request = cleared;
    has_unresolved_request = false;

    if(!IsEvidenceViewHealthy())
      return false;

    int unresolved_index = -1;
    for(int i = 0; i < ArraySize(m_requests); i++)
    {
      if(!m_requests[i].unresolved)
        continue;
      if(unresolved_index >= 0)
        return false;
      unresolved_index = i;
    }

    if(unresolved_index < 0)
      return true;

    bool is_anchor = m_requests[unresolved_index].target_kind == "ANCHOR";
    bool is_initial = m_requests[unresolved_index].request_type ==
      TGK_GRID_MAPPING_REQUEST_TYPE_INITIAL_ENTRY;
    if(!IsToken(m_requests[unresolved_index].request_id) ||
       (is_initial
        ? (m_requests[unresolved_index].config_epoch != 0)
        : (m_requests[unresolved_index].config_epoch != m_config_epoch ||
           m_requests[unresolved_index].mode != m_mode)) ||
       (m_requests[unresolved_index].request_type !=
          TGK_GRID_MAPPING_REQUEST_TYPE_ENTRY &&
        !is_initial) ||
       !MathIsValidNumber(m_requests[unresolved_index].requested_volume) ||
       m_requests[unresolved_index].requested_volume <= 0.0)
      return false;

    if(is_anchor)
    {
      if(m_requests[unresolved_index].level_index != -1)
        return false;
    }
    else if(m_requests[unresolved_index].target_kind != "LEVEL" ||
            !IsValidGridLevelIndex(m_requests[unresolved_index].level_index))
      return false;

    request = m_requests[unresolved_index];
    has_unresolved_request = true;
    return true;
  }
};

#endif
