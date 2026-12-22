import Vnpm.Runtime.Cache
import Vnpm.Exec.Lease

namespace Vnpm.Runtime.CacheLock

open System

@[extern "vnpm_lock_open"]
private opaque openRaw (path : @& String) : IO UInt32

@[extern "vnpm_lock_close"]
private opaque closeRaw (token : UInt32) : IO Unit

@[extern "vnpm_lock_stamp"]
private opaque stampRaw (path : @& String) (token : UInt32) (expected : UInt64) : IO UInt64

/-- The descriptor clock is nanoseconds plus one, reserving zero for
    lost ownership or I/O failure. The wall clock is in milliseconds. -/
def stale (now : Int) (stamp : UInt64) : Bool :=
  stamp != 0 && Exec.Lease.expired now ((stamp.toNat : Int) - 1)

def owned (expected observed : UInt64) :=
  expected != 0 && expected == observed

private structure Handle where
  path : String
  token : UInt32
  time : UInt64

private def handle (path : String) : IO Handle := do
  let token ← openRaw path
  let time ← if token == 0 then pure 0 else stampRaw path token 0
  return ⟨path,token,time⟩

private def Handle.close (h : Handle) : IO Unit := do
  if h.token != 0 then closeRaw h.token

private def Handle.release (h : Handle) (last : UInt64) : IO Bool := do
  if h.token == 0 || !owned last (← stampRaw h.path h.token 0) then return false
  match ← (IO.FS.removeDir h.path).toBaseIO with
  | .ok _ => return true
  | .error (.noFileOrDirectory ..) => return false
  | .error e => throw e

private def waitForOwner (path : String) : IO Bool := do
  match ← DiskCache.type? path with
  | none => return false
  | some .dir =>
    let h ← handle path
    try
      if h.time == 0 then
        if (← DiskCache.type? path).isNone then return false
        throw (IO.userError "inaccessible npx lock")
      if stale (← DiskCache.clock) h.time then
        let _ ← h.release h.time
        return false
      return true
    finally h.close
  | _ => throw (IO.userError "expected a directory at npx lock")

private def acquire (path : String) : IO Handle := do
  if path.contains '\x00' then throw (IO.userError "invalid npx cache path")
  let mut delay := Exec.Lease.first
  repeat
    match ← (IO.FS.createDir path).toBaseIO with
    | .ok _ => return ← handle path
    | .error (.alreadyExists ..) =>
      if ← waitForOwner path then
        IO.sleep delay.toUInt32
        delay := Exec.Lease.next delay
    | .error e => throw e
  throw (IO.userError "could not acquire npx lock")

private def maintain (h : Handle) (stop : IO.Ref Bool) : IO UInt64 := do
  let mut time := h.time
  let mut next := (← IO.monoMsNow) + 1000
  repeat
    if ← stop.get then return time
    IO.sleep 10
    if (← IO.monoMsNow) >= next then
      time ← stampRaw h.path h.token time
      if time == 0 then return 0
      next := (← IO.monoMsNow) + 1000
  return time

/-- Serialize cooperating npm and vnpm writers. Even on an exception,
    stop the heartbeat before releasing the directory. A replaced lock
    cannot authorize execution of the cached command. -/
def withLock (path : String) (work : IO α) : IO (Option α) := do
  let h ← acquire path
  try
    if h.time == 0 then return none
    let stop ← IO.mkRef false
    let job ← IO.asTask (prio := .dedicated) (maintain h stop)
    let result ← try work.toBaseIO finally stop.set true
    let .ok time ← IO.wait job | return none
    unless ← h.release time do return none
    match result with
    | .ok value => return some value
    | .error e => throw e
  finally h.close

end Vnpm.Runtime.CacheLock
