#ifndef BOTTRADE_GRID_ENTRY_MAPPING_REDUCER_MQH
#define BOTTRADE_GRID_ENTRY_MAPPING_REDUCER_MQH

#include <BotTrade/Grid/GridTypes.mqh>
#include <BotTrade/Grid/GridEntryMappingStorage.mqh>

// Typed payload version is independent from the outer Journal record schema.
#define TGK_GRID_MAPPING_PAYLOAD_VERSION "v1"

// D-06-04: only the STATE Snapshot payload advanced to v2 so it can carry the
// canonical Fixed Lot projection. Every other typed payload stays at v1.
#define TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION "v2"
#define TGK_GRID_MAPPING_STATE_LEGACY_PAYLOAD_VERSION "v1"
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
};

struct STGKGridMappingDealState
{
  string request_id;
  string deal_ticket;
  string position_identifier;
  double volume;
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
  // D-06-04 canonical Fixed Lot. Absence is an explicit state, never a
  // default Lot value. "fixed_lot_migration_key" is "-" when the Lot came
  // from a later Initial Bootstrap instead of a legacy migration.
  bool has_fixed_lot;
  double fixed_lot;
  string fixed_lot_migration_key;
};

enum ENUM_TGK_GRID_MAPPING_RECOVERY_STATUS
{
  TGK_GRID_MAPPING_STATUS_NORMAL = 0,
  TGK_GRID_MAPPING_STATUS_MAINTENANCE_ERROR,
  TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR
};

#define TGK_GRID_MAPPING_MAX_LEVELS 1000
#define TGK_GRID_MAPPING_MAX_POSITIONS 1000
#define TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST 100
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
    if(!MathIsValidNumber(lower_bound) ||
       !MathIsValidNumber(upper_bound) ||
       !MathIsValidNumber(anchor_price) ||
       !MathIsValidNumber(grid_step) ||
       grid_step <= 0.0 ||
       lower_bound > anchor_price ||
       anchor_price > upper_bound)
      return false;

    double lower_steps = (anchor_price - lower_bound) / grid_step;
    double upper_steps = (upper_bound - anchor_price) / grid_step;
    if(!MathIsValidNumber(lower_steps) ||
       !MathIsValidNumber(upper_steps) ||
       lower_steps > TGK_GRID_MAPPING_MAX_LEVELS - 1 + 0.0000001 ||
       upper_steps > TGK_GRID_MAPPING_MAX_LEVELS - 1 + 0.0000001)
      return false;

    lower_count = (int)MathFloor(lower_steps + 0.0000000001);
    upper_count = (int)MathFloor(upper_steps + 0.0000000001);
    total_count = lower_count + upper_count + 1;
    return total_count > 0 && total_count <= TGK_GRID_MAPPING_MAX_LEVELS;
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

  bool ApplyEntryIntent(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 10))
      return false;

    string request_id = fields[1];
    string symbol = fields[2];
    long magic = 0;
    long config_epoch = 0;
    int level_index = 0;
    double volume = 0.0;

    if(!IsToken(request_id) ||
       symbol != m_symbol ||
       !ParseMagic(fields[3], magic) ||
       magic != m_magic_number ||
       (fields[4] != "BUY" && fields[4] != "SELL") ||
       (fields[5] != "ANCHOR" && fields[5] != "LEVEL") ||
       !ParseSignedInteger(fields[6], level_index) ||
       !ParsePositiveDouble(fields[7], volume) ||
       !ParsePositiveLong(fields[8], config_epoch) ||
       fields[9] != m_instance_id)
      return false;

    if(config_epoch != m_config_epoch ||
       fields[4] != m_mode ||
       FindRequest(request_id) >= 0 ||
       HasUnresolvedRequestInternal())
      return false;

    if(fields[5] == "ANCHOR")
    {
      if(level_index != -1 ||
         FindPositionByTarget("ANCHOR", -1) >= 0 ||
         TGKGridNormalizeLevelState(m_anchor_state) != TGK_GRID_LEVEL_READY)
        return false;
    }
    else
    {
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
    m_requests[index].mode = fields[4];
    m_requests[index].target_kind = fields[5];
    m_requests[index].level_index = level_index;
    m_requests[index].requested_volume = volume;
    m_requests[index].config_epoch = config_epoch;
    m_requests[index].execution_outcome = "";
    m_requests[index].order_ticket = "0";
    m_requests[index].deal_ticket = "0";
    m_requests[index].has_execution_result = false;
    m_requests[index].unresolved = true;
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

  bool ApplyDealAssociation(string payload)
  {
    string fields[];
    if(!SplitPayload(payload, fields, 5))
      return false;

    int request_index = FindRequest(fields[1]);
    if(request_index < 0 ||
       !m_requests[request_index].unresolved ||
       !m_requests[request_index].has_execution_result ||
       !IsAcceptedOutcome(m_requests[request_index].execution_outcome) ||
       !IsToken(fields[1]) ||
       !IsDecimalString(fields[2]) ||
       !IsDecimalString(fields[3]))
      return false;

    double volume = 0.0;
    if(!ParsePositiveDouble(fields[4], volume) ||
       FindDeal(fields[2]) >= 0 ||
       FindPositionByIdentifier(fields[3]) >= 0)
      return false;

    double associated_volume = volume;
    int request_deal_count = 0;
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].position_identifier == fields[3] &&
         m_deals[i].request_id != fields[1])
        return false;
      if(m_deals[i].request_id == fields[1])
      {
        if(m_deals[i].position_identifier != fields[3])
          return false;
        request_deal_count++;
        associated_volume += m_deals[i].volume;
      }
    }
    if(request_deal_count >= TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST)
    {
      m_recovery_status = TGK_GRID_MAPPING_STATUS_RECOVERY_ERROR;
      return false;
    }
    if(associated_volume > m_requests[request_index].requested_volume + 0.00000001)
      return false;

    int index = ArraySize(m_deals);
    if(ArrayResize(m_deals, index + 1) != index + 1)
      return false;

    m_deals[index].request_id = fields[1];
    m_deals[index].deal_ticket = fields[2];
    m_deals[index].position_identifier = fields[3];
    m_deals[index].volume = volume;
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
    double associated_volume = 0.0;
    for(int i = 0; i < ArraySize(m_deals); i++)
    {
      if(m_deals[i].request_id != fields[1])
        continue;
      if(m_deals[i].position_identifier != fields[6])
        return false;
      matching_deals++;
      associated_volume += m_deals[i].volume;
    }
    if(matching_deals == 0 ||
       volume > associated_volume + 0.00000001)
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

    m_requests[request_index].unresolved = false;
    RemoveDealsForRequest(fields[1]);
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

    ArrayResize(m_levels, 0);
    ArrayResize(m_deals, 0);
    ArrayResize(m_requests, 0);

    // The committed configuration transition never clears or replaces an
    // already migrated Fixed Lot projection (D-06-04).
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
       deal_count > TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST ||
       position_count > TGK_GRID_MAPPING_MAX_POSITIONS ||
       level_state_count > TGK_GRID_MAPPING_MAX_LEVELS - 1 ||
       m_level_count > TGK_GRID_MAPPING_MAX_LEVELS ||
       (m_config_epoch > 0 && level_state_count != m_level_count - 1) ||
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
    payload = StringFormat(
      "%s|STATE|%s|%I64d|%s|%I64d|%I64d|%s|%s|%s|%s|%s|%d|%d|%d|%d|%d|%d|%d|%s|%s",
      TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION,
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
      migration_key_text);

    for(int i = 0; i < request_count; i++)
    {
      string outcome = m_requests[i].has_execution_result
                       ? m_requests[i].execution_outcome
                       : "-";
      string record = StringFormat(
        "%s|%s|%s|%d|%s|%I64d|%s|%s|%s|%d|%d",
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
        m_requests[i].unresolved ? 1 : 0);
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
        "%s|%s|%s|%s",
        m_deals[i].request_id,
        m_deals[i].deal_ticket,
        m_deals[i].position_identifier,
        DoubleToString(m_deals[i].volume, 16));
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

    // Legacy STATE v1 carries the 18 original header fields and therefore no
    // Fixed Lot. STATE v2 appends the presence flag, value and migration key.
    bool has_fixed_lot_header = false;
    int header_count = 18;
    if(fields[0] == TGK_GRID_MAPPING_STATE_PAYLOAD_VERSION)
    {
      has_fixed_lot_header = true;
      header_count = 21;
    }
    else if(fields[0] != TGK_GRID_MAPPING_STATE_LEGACY_PAYLOAD_VERSION)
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
       deal_count_long > TGK_GRID_MAPPING_MAX_DEALS_PER_REQUEST ||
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

    string mode = fields[7] == "-" ? "" : fields[7];
    int snapshot_lower_level_count = 0;
    int snapshot_upper_level_count = 0;
    int snapshot_computed_level_count = 0;
    if(config_epoch == 0)
    {
      if(snapshot_has_fixed_lot ||
         mode != "" ||
         level_count_long != 0 ||
         request_count_long != 0 ||
         deal_count_long != 0 ||
         position_count_long != 0 ||
         level_state_count_long != 0 ||
         grid_step != 0.0 ||
         lower_bound != 0.0 ||
         upper_bound != 0.0 ||
         anchor_price != 0.0)
        return false;
    }
    else if((mode != "BUY" && mode != "SELL") ||
            !ComputeLevelCounts(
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
        if(value_count != 11 ||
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
           !ParsePositiveLong(values[5], request_epoch) ||
           request_epoch != config_epoch ||
           !IsDecimalString(values[7], true) ||
           !IsDecimalString(values[8], true) ||
           !IsBooleanToken(values[9]) ||
           !IsBooleanToken(values[10]) ||
           values[1] != mode)
          return false;

        bool has_execution_result = values[9] == "1";
        bool unresolved = values[10] == "1";
        string outcome = values[6] == "-" ? "" : values[6];
        if((values[2] == "ANCHOR" && level_index != -1) ||
           (values[2] == "LEVEL" &&
            !IsValidGridLevelIndexForCounts(
              level_index,
              snapshot_lower_level_count,
              snapshot_upper_level_count)) ||
           (has_execution_result && !IsAcceptedOutcome(outcome)) ||
           (!has_execution_result &&
            (outcome != "" || values[7] != "0" || values[8] != "0" || !unresolved)) ||
           (has_execution_result && outcome == "-"))
          return false;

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
        snapshot_requests[request_index++] = request;
        if(unresolved)
          unresolved_count++;
      }
      else if(record_type == 'D')
      {
        if(value_count != 4 ||
           deal_index >= (int)deal_count_long)
          return false;

        int request_position = FindRequestInSnapshot(snapshot_requests, values[0]);
        double deal_volume = 0.0;
        if(request_position < 0 ||
           !snapshot_requests[request_position].unresolved ||
           !snapshot_requests[request_position].has_execution_result ||
           !IsAcceptedOutcome(snapshot_requests[request_position].execution_outcome) ||
           !IsDecimalString(values[1]) ||
           !IsDecimalString(values[2]) ||
           !ParsePositiveDouble(values[3], deal_volume))
          return false;

        int request_deal_count = 0;
        double associated_volume = deal_volume;
        for(int j = 0; j < deal_index; j++)
        {
          if(snapshot_deals[j].deal_ticket == values[1])
            return false;
          if(snapshot_deals[j].request_id == values[0])
          {
            if(snapshot_deals[j].position_identifier != values[2])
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
        snapshot_deals[deal_index].deal_ticket = values[1];
        snapshot_deals[deal_index].position_identifier = values[2];
        snapshot_deals[deal_index].volume = deal_volume;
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

        for(int j = 0; j < position_index; j++)
        {
          if(snapshot_positions[j].request_id == values[0] ||
             snapshot_positions[j].position_identifier == values[5] ||
             snapshot_positions[j].position_ticket == values[6] ||
             (snapshot_positions[j].target_kind == values[3] &&
              snapshot_positions[j].level_index == level_index))
            return false;
        }

        for(int j = 0; j < deal_index; j++)
        {
          if(snapshot_deals[j].request_id == values[0])
            return false;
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
        return false;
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

    if(!IsRuntimeViewHealthy())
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
    if(!IsToken(m_requests[unresolved_index].request_id) ||
       m_requests[unresolved_index].config_epoch != m_config_epoch ||
       m_requests[unresolved_index].mode != m_mode ||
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
