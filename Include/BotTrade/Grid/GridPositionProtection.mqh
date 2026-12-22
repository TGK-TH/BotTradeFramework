#ifndef BOTTRADE_GRID_POSITION_PROTECTION_MQH
#define BOTTRADE_GRID_POSITION_PROTECTION_MQH

#include <Trade/Trade.mqh>

#include <BotTrade/Grid/GridEntryMappingReducer.mqh>
#include <BotTrade/Grid/GridOpenPositionSnapshot.mqh>

// WP-06D Position Protection (broker-side TP).
//
// Scope of this module, and nothing else:
// - Derive the intended broker-side TP of one mapped Position from durable Deal
//   fill evidence plus the canonical GridStep of its committed Config Epoch
//   (BUY = fill + 1 step, SELL = fill - 1 step). Anchor and normal Levels are
//   treated identically; there is no Basket TP.
// - Verify every modification by a fresh Position selection and a fresh
//   property read. A CTrade/request return is a request result only.
// - Keep the Product-Owner-approved D-06-11 bounded retry budget: at most 3
//   modification attempts per Position Identifier including the initial one,
//   at most one attempt per Identifier per serialized management cycle, with
//   per-Identifier status/count persisted in Lifecycle orchestration metadata.
// - Fail closed into POSITION_PROTECTION_ERROR after exhaustion or a
//   non-retryable rejection: the Mapping and ACTIVE state stay, the new-entry
//   gate stays closed, and the Position is never closed automatically.
//
// It never opens a Position, never closes a Position, never reads Closing Deal
// History, never classifies a close as TP/SL/manual and never rewrites an
// existing TP because a GridStep Input changed (a Step reset cannot commit
// while an old Position Mapping remains, so an open Mapping always belongs to
// the current canonical Config Epoch).

#define TGK_GRID_POSITION_MAX_ATTEMPTS 3
#define TGK_GRID_POSITION_METADATA_MAX_RECORDS 1000

enum ENUM_TGK_GRID_PROTECTION_STATUS
{
  // No protection work has been attempted for this Identifier yet.
  TGK_GRID_PROTECTION_UNKNOWN = 0,
  // An attempt was made; the Position is not proven protected yet.
  TGK_GRID_PROTECTION_PENDING,
  // A fresh read proved the broker-side TP equals the intended target.
  TGK_GRID_PROTECTION_VERIFIED,
  // Exhausted or non-retryable: visible protection error, no auto-close.
  TGK_GRID_PROTECTION_ERROR
};

enum ENUM_TGK_GRID_RESET_CLOSE_STATUS
{
  TGK_GRID_RESET_CLOSE_IDLE = 0,
  TGK_GRID_RESET_CLOSE_PENDING,
  TGK_GRID_RESET_CLOSE_ERROR
};

// Lifecycle orchestration metadata for one exact Position Identifier. It is
// operational retry bookkeeping only: it is not a TP, Mapping or configuration
// authority, and every target is recomputed from durable evidence.
struct STGKGridPositionOrchestrationRecord
{
  string position_identifier;
  string position_ticket;
  int protection_attempts;
  ENUM_TGK_GRID_PROTECTION_STATUS protection_status;
  double protection_target;
  int close_attempts;
  ENUM_TGK_GRID_RESET_CLOSE_STATUS close_status;
  // WP-06D Architecture §7.1: a Reset close retry record is bound to the
  // reset key that reserved it. An empty value is a legacy Schema-1 record and
  // proves nothing about which reset it belonged to.
  string close_reset_key;
};

// Durable store boundary for the orchestration metadata. Unit tests implement
// it in memory; Production writes one file per Instance.
class CTGKGridPositionMetadataStore
{
public:
  virtual bool Load(
    STGKGridPositionOrchestrationRecord &records[],
    bool &exists)
  {
    ArrayResize(records, 0);
    exists = false;
    return false;
  }

  virtual bool Save(STGKGridPositionOrchestrationRecord &records[])
  {
    return false;
  }
};

// Production store. One ANSI text file per Account + Symbol + Instance in the
// terminal Common folder, rewritten on every change and flushed before the
// caller acts on the new state. A missing file is an explicit "no metadata
// yet"; a present but unreadable or malformed file fails closed instead of
// silently resetting an exhausted retry counter.
class CTGKGridPositionMetadataFileStore : public CTGKGridPositionMetadataStore
{
private:
  string m_file_name;
  bool m_initialized;

public:
  CTGKGridPositionMetadataFileStore()
  {
    m_file_name = "";
    m_initialized = false;
  }

  bool Initialize(string symbol, string instance_id)
  {
    m_initialized = false;
    m_file_name = "";

    if(symbol == "" || instance_id == "")
      return false;

    string file_name = StringFormat(
      "TGK.Grid.%I64d.%s.%s.posmeta.csv",
      AccountInfoInteger(ACCOUNT_LOGIN),
      symbol,
      instance_id);

    if(StringLen(file_name) > 120)
      return false;

    m_file_name = file_name;
    m_initialized = true;
    return true;
  }

  virtual bool Load(
    STGKGridPositionOrchestrationRecord &records[],
    bool &exists)
  {
    ArrayResize(records, 0);
    exists = false;

    if(!m_initialized)
      return false;

    ResetLastError();
    int handle = FileOpen(
      m_file_name,
      FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
    if(handle == INVALID_HANDLE)
    {
      // A missing file is a valid first-run observation, not corruption.
      if(FileIsExist(m_file_name, FILE_COMMON))
        return false;

      exists = false;
      return true;
    }

    exists = true;

    while(!FileIsEnding(handle))
    {
      string line = FileReadString(handle);
      if(line == "")
        continue;

      // Schema 2 appends close_reset_key as field 8. The legacy 7-field record
      // is still readable and keeps an empty key, which never matches a real
      // reset key. Neither form silently restores an exhausted TP counter.
      string fields[];
      int field_count = StringSplit(line, '|', fields);
      if(field_count != 7 && field_count != 8)
      {
        FileClose(handle);
        ArrayResize(records, 0);
        return false;
      }
      string close_reset_key = field_count == 8 ? fields[7] : "";
      if(StringFind(close_reset_key, "\n") >= 0 ||
         StringFind(close_reset_key, "\r") >= 0)
      {
        FileClose(handle);
        ArrayResize(records, 0);
        return false;
      }

      int protection_attempts = (int)StringToInteger(fields[2]);
      int protection_status = (int)StringToInteger(fields[3]);
      int close_attempts = (int)StringToInteger(fields[5]);
      int close_status = (int)StringToInteger(fields[6]);
      double protection_target = StringToDouble(fields[4]);

      if(!TGKGridIsDecimalPositionIdentifier(fields[0]) ||
         fields[1] == "" ||
         protection_attempts < 0 ||
         protection_attempts > TGK_GRID_POSITION_MAX_ATTEMPTS ||
         close_attempts < 0 ||
         close_attempts > TGK_GRID_POSITION_MAX_ATTEMPTS ||
         protection_status < (int)TGK_GRID_PROTECTION_UNKNOWN ||
         protection_status > (int)TGK_GRID_PROTECTION_ERROR ||
         close_status < (int)TGK_GRID_RESET_CLOSE_IDLE ||
         close_status > (int)TGK_GRID_RESET_CLOSE_ERROR ||
         !MathIsValidNumber(protection_target) ||
         protection_target < 0.0 ||
         ArraySize(records) >= TGK_GRID_POSITION_METADATA_MAX_RECORDS)
      {
        FileClose(handle);
        ArrayResize(records, 0);
        return false;
      }

      int record_index = ArraySize(records);
      if(ArrayResize(records, record_index + 1) != record_index + 1)
      {
        FileClose(handle);
        ArrayResize(records, 0);
        return false;
      }

      records[record_index].position_identifier = fields[0];
      records[record_index].position_ticket = fields[1];
      records[record_index].protection_attempts = protection_attempts;
      records[record_index].protection_status =
        (ENUM_TGK_GRID_PROTECTION_STATUS)protection_status;
      records[record_index].protection_target = protection_target;
      records[record_index].close_attempts = close_attempts;
      records[record_index].close_status =
        (ENUM_TGK_GRID_RESET_CLOSE_STATUS)close_status;
      records[record_index].close_reset_key = close_reset_key;
    }

    FileClose(handle);
    return true;
  }

  virtual bool Save(STGKGridPositionOrchestrationRecord &records[])
  {
    if(!m_initialized)
      return false;

    ResetLastError();
    int handle = FileOpen(
      m_file_name,
      FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
    if(handle == INVALID_HANDLE)
      return false;

    for(int index = 0; index < ArraySize(records); index++)
    {
      string line = StringFormat(
        "%s|%s|%d|%d|%.10f|%d|%d|%s\n",
        records[index].position_identifier,
        records[index].position_ticket,
        records[index].protection_attempts,
        (int)records[index].protection_status,
        records[index].protection_target,
        records[index].close_attempts,
        (int)records[index].close_status,
        records[index].close_reset_key);

      if(FileWriteString(handle, line) <= 0)
      {
        FileClose(handle);
        return false;
      }
    }

    FileFlush(handle);
    FileClose(handle);
    return true;
  }
};

// Lifecycle orchestration metadata owner. Every mutation is persisted before
// the caller may act on it, and a failed write marks this instance unusable so
// the caller fails closed instead of continuing with unpersisted retry state.
class CTGKGridPositionOrchestrationMetadata
{
private:
  CTGKGridPositionMetadataStore *m_store;
  STGKGridPositionOrchestrationRecord m_records[];
  bool m_initialized;
  bool m_failed;

public:
  CTGKGridPositionOrchestrationMetadata()
  {
    m_store = NULL;
    ArrayResize(m_records, 0);
    m_initialized = false;
    m_failed = false;
  }

  bool Initialize(CTGKGridPositionMetadataStore &store)
  {
    m_initialized = false;
    m_failed = false;
    ArrayResize(m_records, 0);
    m_store = GetPointer(store);

    if(CheckPointer(m_store) == POINTER_INVALID)
      return false;

    bool exists = false;
    if(!m_store.Load(m_records, exists))
    {
      m_failed = true;
      return false;
    }

    m_initialized = true;
    return true;
  }

  bool IsHealthy()
  {
    return m_initialized && !m_failed;
  }

  int Count()
  {
    return ArraySize(m_records);
  }

  int FindIndex(string position_identifier)
  {
    for(int index = 0; index < ArraySize(m_records); index++)
    {
      if(m_records[index].position_identifier == position_identifier)
        return index;
    }

    return -1;
  }

  // Returns the current record, or a deterministic first-observation default.
  // A missing record is never treated as an exhausted one.
  bool GetRecord(
    string position_identifier,
    string position_ticket,
    STGKGridPositionOrchestrationRecord &record)
  {
    record.position_identifier = position_identifier;
    record.position_ticket = position_ticket;
    record.protection_attempts = 0;
    record.protection_status = TGK_GRID_PROTECTION_UNKNOWN;
    record.protection_target = 0.0;
    record.close_attempts = 0;
    record.close_status = TGK_GRID_RESET_CLOSE_IDLE;
    record.close_reset_key = "";

    if(!IsHealthy() || !TGKGridIsDecimalPositionIdentifier(
                          position_identifier))
      return false;

    int index = FindIndex(position_identifier);
    if(index >= 0)
      record = m_records[index];

    return true;
  }

  // Deterministic read-only iteration. Used by the shared Reset Orchestrator to
  // detect a durable close reservation restored after a restart.
  bool GetRecordAt(
    int index,
    STGKGridPositionOrchestrationRecord &record)
  {
    if(!IsHealthy() ||
       index < 0 ||
       index >= ArraySize(m_records))
      return false;

    record = m_records[index];
    return true;
  }

  // Memory-only update. The caller must Persist() before acting on it.
  bool StoreRecord(STGKGridPositionOrchestrationRecord &record)
  {
    if(!IsHealthy() ||
       !TGKGridIsDecimalPositionIdentifier(record.position_identifier))
      return false;

    int index = FindIndex(record.position_identifier);
    if(index < 0)
    {
      index = ArraySize(m_records);
      if(index >= TGK_GRID_POSITION_METADATA_MAX_RECORDS ||
         ArrayResize(m_records, index + 1) != index + 1)
        return false;
    }

    m_records[index] = record;
    return true;
  }

  bool Persist()
  {
    if(!IsHealthy())
      return false;

    if(!m_store.Save(m_records))
    {
      m_failed = true;
      return false;
    }

    return true;
  }

  // Drops metadata for Identifiers whose Mapping is durably gone. A closed
  // Position cannot carry a retry budget, so this is not a silent counter reset
  // of a still-open Position.
  //
  // Architecture §11.1: a record reserved by a Mode Reset is retained while
  // that reset is still pending, even after its Mapping disappeared, so the
  // close retry/error evidence outlives the Mapping until the reset is
  // terminal. `pending_reset_key` is empty when no reset is pending.
  bool PruneExcept(
    string &identifiers[],
    bool &changed,
    string pending_reset_key = "")
  {
    changed = false;
    if(!IsHealthy())
      return false;

    STGKGridPositionOrchestrationRecord kept[];
    ArrayResize(kept, 0);

    for(int index = 0; index < ArraySize(m_records); index++)
    {
      bool keep = false;
      for(int other = 0; other < ArraySize(identifiers); other++)
      {
        if(identifiers[other] == m_records[index].position_identifier)
        {
          keep = true;
          break;
        }
      }

      if(!keep &&
         pending_reset_key != "" &&
         m_records[index].close_reset_key == pending_reset_key)
        keep = true;

      if(!keep)
      {
        changed = true;
        continue;
      }

      int kept_index = ArraySize(kept);
      if(ArrayResize(kept, kept_index + 1) != kept_index + 1)
        return false;
      kept[kept_index] = m_records[index];
    }

    if(!changed)
      return true;

    ArrayResize(m_records, 0);
    int total = ArraySize(kept);
    if(ArrayResize(m_records, total) != total)
      return false;

    for(int index = 0; index < total; index++)
      m_records[index] = kept[index];

    return Persist();
  }
};

// Operational Position boundary. Unit tests implement it with fakes; the only
// Production implementation wraps CTrade and the read-only Position API.
class ITGKGridPositionOperationsPort
{
public:
  virtual bool SelectPosition(ulong ticket)
  {
    return false;
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    record.position_identifier = "";
    record.ticket = 0;
    record.symbol = "";
    record.magic_number = 0;
    record.volume = 0.0;
    record.price_open = 0.0;
    record.stop_loss = 0.0;
    record.take_profit = 0.0;
    return false;
  }

  virtual bool ModifyTakeProfit(
    ulong ticket,
    double stop_loss,
    double take_profit,
    uint &result_retcode)
  {
    result_retcode = 0;
    return false;
  }

  virtual bool ClosePosition(
    ulong ticket,
    uint &result_retcode)
  {
    result_retcode = 0;
    return false;
  }
};

// TRADE_RETCODE values that must not be retried: the request never reached a
// state where repeating it could succeed. Everything else (including an
// uncertain return) stays inside the approved bounded retry budget.
bool TGKGridIsNonRetryablePositionRejection(uint retcode)
{
  if(retcode == 0)
    return false;

  if(retcode == TRADE_RETCODE_INVALID ||
     retcode == TRADE_RETCODE_INVALID_VOLUME ||
     retcode == TRADE_RETCODE_INVALID_PRICE ||
     retcode == TRADE_RETCODE_INVALID_STOPS ||
     retcode == TRADE_RETCODE_INVALID_EXPIRATION ||
     retcode == TRADE_RETCODE_INVALID_ORDER ||
     retcode == TRADE_RETCODE_INVALID_FILL ||
     retcode == TRADE_RETCODE_TRADE_DISABLED ||
     retcode == TRADE_RETCODE_MARKET_CLOSED ||
     retcode == TRADE_RETCODE_POSITION_CLOSED ||
     retcode == TRADE_RETCODE_LONG_ONLY ||
     retcode == TRADE_RETCODE_SHORT_ONLY ||
     retcode == TRADE_RETCODE_CLOSE_ONLY)
    return true;

  return false;
}

// Production adapter. Every operation starts from a fresh
// PositionSelectByTicket and revalidates the exact Symbol, Magic Number and
// Position Identifier of the freshly selected Position, so a stale Ticket can
// never address another Position.
class CTGKGridPositionCTradePort : public ITGKGridPositionOperationsPort
{
private:
  CTrade m_trader;
  CTGKGridMT5OpenPositionSource m_source;
  string m_symbol;
  long m_magic_number;
  bool m_initialized;

  bool SelectOwnedPosition(
    ulong ticket,
    STGKGridOpenPositionRecord &record)
  {
    record.position_identifier = "";
    record.ticket = 0;
    record.symbol = "";
    record.magic_number = 0;
    record.volume = 0.0;
    record.price_open = 0.0;
    record.stop_loss = 0.0;
    record.take_profit = 0.0;

    if(!m_initialized || ticket == 0)
      return false;

    if(!m_source.SelectTicket(ticket))
      return false;

    if(!m_source.ReadSelectedPosition(record))
      return false;

    if(record.ticket != ticket ||
       record.symbol != m_symbol ||
       record.magic_number != m_magic_number ||
       !TGKGridIsDecimalPositionIdentifier(record.position_identifier))
      return false;

    return true;
  }

public:
  CTGKGridPositionCTradePort()
  {
    m_symbol = "";
    m_magic_number = 0;
    m_initialized = false;
  }

  bool Initialize(string symbol, long magic_number)
  {
    m_initialized = false;

    if(symbol == "" || magic_number <= 0)
      return false;

    m_trader.SetExpertMagicNumber((ulong)magic_number);
    m_trader.SetAsyncMode(false);
    m_symbol = symbol;
    m_magic_number = magic_number;
    m_initialized = true;
    return true;
  }

  virtual bool SelectPosition(ulong ticket)
  {
    return m_initialized && m_source.SelectTicket(ticket);
  }

  virtual bool ReadSelectedPosition(STGKGridOpenPositionRecord &record)
  {
    return m_initialized && m_source.ReadSelectedPosition(record);
  }

  virtual bool ModifyTakeProfit(
    ulong ticket,
    double stop_loss,
    double take_profit,
    uint &result_retcode)
  {
    result_retcode = 0;

    STGKGridOpenPositionRecord record;
    if(!SelectOwnedPosition(ticket, record))
      return false;

    if(!MathIsValidNumber(take_profit) || take_profit <= 0.0)
      return false;

    // The existing Stop Loss is preserved exactly: this adapter only ever sets
    // the Grid TP and never introduces or removes an SL.
    bool modified = m_trader.PositionModify(
      ticket,
      stop_loss,
      take_profit);

    result_retcode = m_trader.ResultRetcode();
    return modified;
  }

  virtual bool ClosePosition(
    ulong ticket,
    uint &result_retcode)
  {
    result_retcode = 0;

    STGKGridOpenPositionRecord record;
    if(!SelectOwnedPosition(ticket, record))
      return false;

    bool closed = m_trader.PositionClose(ticket);
    result_retcode = m_trader.ResultRetcode();
    return closed;
  }
};

enum ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT
{
  // This cycle could not run or observed untrustworthy state.
  TGK_GRID_PROTECTION_CYCLE_INVALID = 0,
  // No committed configuration or no mapped Position: nothing to protect.
  TGK_GRID_PROTECTION_CYCLE_IDLE,
  // Every mapped Position is proven protected.
  TGK_GRID_PROTECTION_CYCLE_VERIFIED,
  // At least one modification was attempted this cycle and is not yet proven.
  TGK_GRID_PROTECTION_CYCLE_ATTEMPTED,
  // Sticky POSITION_PROTECTION_ERROR: mappings retained, gate must stay closed.
  TGK_GRID_PROTECTION_CYCLE_ERROR
};

struct STGKGridProtectionCycleOutcome
{
  int mapped_positions;
  int verified_positions;
  int modify_attempts;
  string failed_identifier;
};

// One serialized TP management pass over every committed Position Mapping.
class CTGKGridPositionTpManager
{
private:
  CTGKGridEntryMappingReducer *m_reducer;
  ITGKGridPositionOperationsPort *m_port;
  CTGKGridPositionOrchestrationMetadata m_metadata;

  string m_instance_id;
  string m_symbol;
  long m_magic_number;
  bool m_initialized;
  bool m_recovery_required;
  ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT m_status;
  // Identifiers owned by a pending Mode Reset in the current serialized cycle.
  // The TP worker must skip them (CTO decision 11.6); reordering alone is not
  // sufficient.
  string m_reset_owned[];

  bool IsResetOwned(string position_identifier)
  {
    for(int index = 0; index < ArraySize(m_reset_owned); index++)
    {
      if(m_reset_owned[index] == position_identifier)
        return true;
    }

    return false;
  }

  void ResetOutcome(STGKGridProtectionCycleOutcome &outcome)
  {
    outcome.mapped_positions = 0;
    outcome.verified_positions = 0;
    outcome.modify_attempts = 0;
    outcome.failed_identifier = "";
  }

  bool IsValidQuote(double bid, double ask)
  {
    return MathIsValidNumber(bid) &&
           MathIsValidNumber(ask) &&
           bid > 0.0 &&
           ask >= bid;
  }

  bool IsValidTickSize(double tick_size)
  {
    return MathIsValidNumber(tick_size) && tick_size > 0.0;
  }

  // The stored TP must equal the intended target within Symbol tick precision.
  bool TakeProfitMatches(
    double actual_take_profit,
    double intended_take_profit,
    double tick_size)
  {
    if(!MathIsValidNumber(actual_take_profit) ||
       !MathIsValidNumber(intended_take_profit) ||
       !IsValidTickSize(tick_size))
      return false;

    if(actual_take_profit <= 0.0)
      return false;

    double tolerance = tick_size * 0.5000001 + 0.0000000001;
    return MathAbs(actual_take_profit - intended_take_profit) <= tolerance;
  }

  ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT Fail(
    string position_identifier,
    STGKGridProtectionCycleOutcome &outcome)
  {
    m_recovery_required = true;
    m_status = TGK_GRID_PROTECTION_CYCLE_ERROR;
    outcome.failed_identifier = position_identifier;
    return m_status;
  }

public:
  CTGKGridPositionTpManager()
  {
    m_reducer = NULL;
    m_port = NULL;
    m_instance_id = "";
    m_symbol = "";
    m_magic_number = 0;
    m_initialized = false;
    m_recovery_required = false;
    m_status = TGK_GRID_PROTECTION_CYCLE_INVALID;
  }

  bool Initialize(
    CTGKGridEntryMappingReducer &reducer,
    ITGKGridPositionOperationsPort &port,
    CTGKGridPositionMetadataStore &metadata_store,
    string instance_id,
    string symbol,
    long magic_number)
  {
    m_initialized = false;
    m_recovery_required = false;
    m_status = TGK_GRID_PROTECTION_CYCLE_INVALID;
    m_reducer = NULL;
    m_port = NULL;

    if(instance_id == "" ||
       symbol == "" ||
       magic_number <= 0)
      return false;

    m_reducer = GetPointer(reducer);
    m_port = GetPointer(port);
    if(CheckPointer(m_reducer) == POINTER_INVALID ||
       CheckPointer(m_port) == POINTER_INVALID)
      return false;

    if(!m_metadata.Initialize(metadata_store))
      return false;

    m_instance_id = instance_id;
    m_symbol = symbol;
    m_magic_number = magic_number;
    m_initialized = true;
    return true;
  }

  bool IsInitialized()
  {
    return m_initialized;
  }

  // The single Position Metadata Owner for this EA/Instance. The Mode Reset
  // Orchestrator receives this exact instance so TP and close state share one
  // read-modify-persist path instead of clobbering each other.
  CTGKGridPositionOrchestrationMetadata* Metadata()
  {
    return GetPointer(m_metadata);
  }

  void SetResetOwnedIdentifiers(string &identifiers[])
  {
    int count = ArraySize(identifiers);
    if(ArrayResize(m_reset_owned, count) != count)
    {
      ArrayResize(m_reset_owned, 0);
      return;
    }

    for(int index = 0; index < count; index++)
      m_reset_owned[index] = identifiers[index];
  }

  void ClearResetOwnedIdentifiers()
  {
    ArrayResize(m_reset_owned, 0);
  }

  // Sticky once POSITION_PROTECTION_ERROR is reached: the caller must keep the
  // new-entry gate closed and require explicit recovery.
  bool IsProtectionError()
  {
    return m_recovery_required;
  }

  ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT Status()
  {
    return m_status;
  }

  int ProtectionAttempts(string position_identifier)
  {
    STGKGridPositionOrchestrationRecord record;
    if(!m_metadata.GetRecord(position_identifier, "", record))
      return -1;

    return record.protection_attempts;
  }

  ENUM_TGK_GRID_PROTECTION_STATUS ProtectionStatus(
    string position_identifier)
  {
    STGKGridPositionOrchestrationRecord record;
    if(!m_metadata.GetRecord(position_identifier, "", record))
      return TGK_GRID_PROTECTION_ERROR;

    return record.protection_status;
  }

  // Intended TP of one mapped Position, derived from durable Deal fill evidence
  // and the canonical GridStep. It is exposed read-only for diagnostics and
  // tests; it never mutates anything.
  bool IntendedTakeProfit(
    ENUM_TGK_GRID_MODE mode,
    double fill_vwap,
    double grid_step,
    double &take_profit)
  {
    take_profit = 0.0;

    if(!MathIsValidNumber(fill_vwap) ||
       !MathIsValidNumber(grid_step) ||
       fill_vwap <= 0.0 ||
       grid_step <= 0.0 ||
       (mode != TGK_GRID_MODE_BUY && mode != TGK_GRID_MODE_SELL))
      return false;

    take_profit = (mode == TGK_GRID_MODE_BUY)
                  ? fill_vwap + grid_step
                  : fill_vwap - grid_step;

    return MathIsValidNumber(take_profit) && take_profit > 0.0;
  }

  // One serialized management cycle. Every mapped Position is inspected, but at
  // most one modification per Position Identifier is attempted.
  ENUM_TGK_GRID_PROTECTION_CYCLE_RESULT RunCycle(
    double bid,
    double ask,
    STGKGridProtectionCycleOutcome &outcome)
  {
    ResetOutcome(outcome);

    if(!m_initialized)
      return TGK_GRID_PROTECTION_CYCLE_INVALID;

    if(m_recovery_required)
    {
      m_status = TGK_GRID_PROTECTION_CYCLE_ERROR;
      return m_status;
    }

    if(!IsValidQuote(bid, ask))
    {
      m_status = TGK_GRID_PROTECTION_CYCLE_INVALID;
      return m_status;
    }

    STGKGridPersistedConfigProjection config;
    if(!m_reducer.TryGetPersistedConfig(config))
    {
      // A pre-configuration Instance has nothing to protect. An unhealthy
      // Reducer with a committed Epoch must not be guessed around.
      if(m_reducer.ConfigEpoch() <= 0 &&
         m_reducer.RecoveryStatus() == TGK_GRID_MAPPING_STATUS_NORMAL)
      {
        m_status = TGK_GRID_PROTECTION_CYCLE_IDLE;
        return m_status;
      }

      return Fail("", outcome);
    }

    if(config.config_epoch <= 0 ||
       config.instance_id != m_instance_id ||
       config.symbol != m_symbol ||
       config.magic_number != m_magic_number ||
       !MathIsValidNumber(config.grid_step) ||
       config.grid_step <= 0.0)
      return Fail("", outcome);

    double tick_size = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
    if(!IsValidTickSize(tick_size))
      return Fail("", outcome);

    if(!m_metadata.IsHealthy())
      return Fail("", outcome);

    int mapping_count = m_reducer.PositionCount();
    outcome.mapped_positions = mapping_count;

    // Drop orchestration metadata for Identifiers whose Mapping is gone: a
    // full-closed Position cannot carry a retry budget. A failed write fails
    // closed.
    string live_identifiers[];
    if(mapping_count > 0 &&
       ArrayResize(live_identifiers, mapping_count) != mapping_count)
      return Fail("", outcome);

    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping) ||
         mapping.config_epoch != config.config_epoch ||
         mapping.symbol != m_symbol ||
         mapping.magic_number != m_magic_number)
        return Fail("", outcome);

      live_identifiers[index] = mapping.position_identifier;
    }

    // §11.1: the reset-owned retry metadata survives the disappearance of its
    // Mapping until the Mode Reset is terminal. A failed pending-reset read
    // fails closed instead of silently pruning that evidence.
    bool has_pending_reset = false;
    STGKGridPendingModeResetProjection pending_reset;
    if(!m_reducer.TryGetPendingModeReset(has_pending_reset, pending_reset))
      return Fail("", outcome);

    string pending_reset_key = "";
    if(has_pending_reset && pending_reset.present)
      pending_reset_key = pending_reset.reset_key;

    bool pruned = false;
    if(!m_metadata.PruneExcept(live_identifiers, pruned, pending_reset_key))
      return Fail("", outcome);

    if(mapping_count == 0)
    {
      m_status = TGK_GRID_PROTECTION_CYCLE_IDLE;
      return m_status;
    }

    bool attempted = false;

    for(int index = 0; index < mapping_count; index++)
    {
      STGKGridPositionMappingProjection mapping;
      if(!m_reducer.TryGetPositionMappingAt(index, mapping))
        return Fail("", outcome);

      string position_identifier = mapping.position_identifier;

      // CTO decision 11.6: a Reset-owned Identifier is never TP-modified in
      // the cycle that owns it.
      if(IsResetOwned(position_identifier))
        continue;

      bool has_fill_evidence = false;
      string fill_request_id = "";
      double fill_volume = 0.0;
      double fill_vwap = 0.0;
      if(!m_reducer.TryGetPositionFillProjection(
        position_identifier,
        has_fill_evidence,
        fill_request_id,
        fill_volume,
        fill_vwap))
        return Fail(position_identifier, outcome);

      if(!has_fill_evidence ||
         fill_volume <= 0.0 ||
         fill_vwap <= 0.0)
        return Fail(position_identifier, outcome);

      double intended_take_profit = 0.0;
      if(!IntendedTakeProfit(
        config.mode,
        fill_vwap,
        config.grid_step,
        intended_take_profit))
        return Fail(position_identifier, outcome);

      STGKGridPositionOrchestrationRecord record;
      if(!m_metadata.GetRecord(
        position_identifier,
        mapping.position_ticket,
        record))
        return Fail(position_identifier, outcome);

      // POSITION_PROTECTION_ERROR is terminal and durable. Reconstructing the
      // manager after a restart must not turn that record back into a retry.
      if(record.protection_status == TGK_GRID_PROTECTION_ERROR)
        return Fail(position_identifier, outcome);

      // WP-06D D-02: an already verified Position is never rewritten, and a
      // canonical GridStep change under an open Mapping is a contract
      // violation, not a reason to move an existing TP.
      if(record.protection_status == TGK_GRID_PROTECTION_VERIFIED)
      {
        if(!TakeProfitMatches(
          record.protection_target,
          intended_take_profit,
          tick_size) ||
           record.protection_target <= 0.0)
          return Fail(position_identifier, outcome);

        // Re-read the live Position so an externally removed TP is detected.
        ulong ticket = (ulong)StringToInteger(mapping.position_ticket);
        STGKGridOpenPositionRecord live;
        if(!m_port.SelectPosition(ticket) ||
           !m_port.ReadSelectedPosition(live) ||
           live.ticket != ticket ||
           live.position_identifier != position_identifier ||
           live.symbol != m_symbol ||
           live.magic_number != m_magic_number)
          return Fail(position_identifier, outcome);

        if(TakeProfitMatches(
          live.take_profit,
          intended_take_profit,
          tick_size))
        {
          outcome.verified_positions++;
          continue;
        }

        // Protection was verified before but is no longer observed: this is a
        // new protection condition, not a silent counter reset. It continues
        // inside the same bounded budget.
        record.protection_status = TGK_GRID_PROTECTION_PENDING;
        if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
          return Fail(position_identifier, outcome);
      }

      ulong ticket = (ulong)StringToInteger(mapping.position_ticket);
      if(ticket == 0)
        return Fail(position_identifier, outcome);

      STGKGridOpenPositionRecord live;
      if(!m_port.SelectPosition(ticket) ||
         !m_port.ReadSelectedPosition(live) ||
         live.ticket != ticket ||
         live.position_identifier != position_identifier ||
         live.symbol != m_symbol ||
         live.magic_number != m_magic_number)
        return Fail(position_identifier, outcome);

      if(TakeProfitMatches(live.take_profit, intended_take_profit, tick_size))
      {
        record.protection_status = TGK_GRID_PROTECTION_VERIFIED;
        record.protection_target = intended_take_profit;
        if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
          return Fail(position_identifier, outcome);

        outcome.verified_positions++;
        continue;
      }

      // D-06-11: the initial modification is the first of at most 3 attempts.
      if(record.protection_attempts >= TGK_GRID_POSITION_MAX_ATTEMPTS)
      {
        record.protection_status = TGK_GRID_PROTECTION_ERROR;
        m_metadata.StoreRecord(record);
        m_metadata.Persist();
        return Fail(position_identifier, outcome);
      }

      record.protection_attempts++;
      record.protection_status = TGK_GRID_PROTECTION_PENDING;
      record.protection_target = intended_take_profit;

      // Durable attempt bookkeeping precedes the request, so a restart can
      // never repeat an exhausted budget.
      if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
        return Fail(position_identifier, outcome);

      uint retcode = 0;
      bool modified = m_port.ModifyTakeProfit(
        ticket,
        live.stop_loss,
        intended_take_profit,
        retcode);
      outcome.modify_attempts++;
      attempted = true;

      if(!modified && TGKGridIsNonRetryablePositionRejection(retcode))
      {
        record.protection_status = TGK_GRID_PROTECTION_ERROR;
        m_metadata.StoreRecord(record);
        m_metadata.Persist();
        return Fail(position_identifier, outcome);
      }

      // Verify from a fresh selection. A request return is never proof.
      STGKGridOpenPositionRecord verified;
      bool verified_readable =
        m_port.SelectPosition(ticket) &&
        m_port.ReadSelectedPosition(verified) &&
        verified.ticket == ticket &&
        verified.position_identifier == position_identifier &&
        verified.symbol == m_symbol &&
        verified.magic_number == m_magic_number;

      if(verified_readable &&
         TakeProfitMatches(
           verified.take_profit,
           intended_take_profit,
           tick_size))
      {
        record.protection_status = TGK_GRID_PROTECTION_VERIFIED;
        if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
          return Fail(position_identifier, outcome);

        outcome.verified_positions++;
        continue;
      }

      if(record.protection_attempts >= TGK_GRID_POSITION_MAX_ATTEMPTS)
      {
        record.protection_status = TGK_GRID_PROTECTION_ERROR;
        m_metadata.StoreRecord(record);
        m_metadata.Persist();
        return Fail(position_identifier, outcome);
      }

      // One attempt per Identifier per cycle: the retry waits for a later
      // serialized cycle with a fresh selection and revalidation.
      if(!m_metadata.StoreRecord(record) || !m_metadata.Persist())
        return Fail(position_identifier, outcome);
    }

    if(outcome.verified_positions == mapping_count)
      m_status = TGK_GRID_PROTECTION_CYCLE_VERIFIED;
    else
      m_status = attempted
                 ? TGK_GRID_PROTECTION_CYCLE_ATTEMPTED
                 : TGK_GRID_PROTECTION_CYCLE_IDLE;

    return m_status;
  }

  string StatusText()
  {
    switch(m_status)
    {
      case TGK_GRID_PROTECTION_CYCLE_IDLE:
        return "IDLE";
      case TGK_GRID_PROTECTION_CYCLE_VERIFIED:
        return "VERIFIED";
      case TGK_GRID_PROTECTION_CYCLE_ATTEMPTED:
        return "RETRY_PENDING";
      case TGK_GRID_PROTECTION_CYCLE_ERROR:
        return "POSITION_PROTECTION_ERROR";
      default:
        return "INVALID";
    }
  }
};

#endif
