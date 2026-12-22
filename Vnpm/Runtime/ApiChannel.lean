import Std.Sync.Mutex
import Vnpm.Api.Broker
import Vnpm.Api.Calls
import Vnpm.Runtime.Http
import Vnpm.Runtime.Archive

namespace Vnpm.Runtime.ApiChannel

open Vnpm.Api Registry.Http

@[extern "vnpm_api_open"]
private opaque connect : IO Unit

@[extern "vnpm_api_read"]
private opaque recv (count : UInt32) : IO ByteArray

@[extern "vnpm_api_write"]
private opaque sendBytes (bytes : @& ByteArray) : IO Unit

private def read (size : Nat) : IO ByteArray := do
  let mut data := ByteArray.empty
  for _ in [:size] do
    if data.size ≥ size then break
    let chunk ← recv (min 65536 (size - data.size)).toUInt32
    if chunk.isEmpty then break
    data := data ++ chunk
  return data

/-- A frame ends at its declared length. The next eight bytes belong
    to the next call, so a short or malformed read ends the session. -/
private def receive (bound : Nat) : IO (Except Api.Error (String × Json × ByteArray)) := do
  let .ok s := Wire.parse (← read 8).toList | return .error invalid
  if let .error e := Wire.bounded bound s then return .error e
  let raw ← read s.json
  let body ← read s.body
  return (Wire.check s raw body .empty).map fun (method,args) => (method,args,body)

private def send (r : Result) : IO Unit := do
  let raw := encode r
  sendBytes (Wire.header ⟨raw.size,0⟩).toByteArray
  sendBytes raw

/-- One in-flight request per channel. Poison the channel before any I/O
    and only issue the next sequence number after a complete response. -/
abbrev State := Std.Mutex (Option Nat)

def relay (state : State) (cfg : Config.Layers) (req : Request) (anon : Bool) :
    IO Outcome := state.atomically do
  let some id ← get | return .error Broker.malformed
  let base := HttpClient.registry cfg (Broker.scope req)
  let .ok ticket := Broker.ticket id base req anon | return .error Broker.malformed
  set (none : Option Nat)
  send (.ok ticket.json)
  let .ok (method,data,body) ← receive Archive.limit | return .error Broker.malformed
  let result := Broker.reply id method data body
  if let .error e := result then
    if e == Broker.malformed then return result
  set (some (id+1))
  return result

def main (handle : State → String → Json → IO Result) : IO UInt32 := do
  connect
  let outcome ← try
      match ← receive 0 with
      | .error e => pure (.error e)
      | .ok (method,data,_) => do
        let state ← Std.Mutex.new (some 0)
        let result ← handle state method data
        let live ← state.atomically (m := IO) get
        if live.isNone then pure (.error invalid) else pure result
    catch e => pure (.error {code := "EAPIPROCESS",message := Config.redact e.toString})
  send (outcome.map fun value => .arr [.str "done",value])
  return 0

/-- One channel per library invocation. The only persistent application
    state is the expected sequence number. Library jobs using binary bodies
    or interactive HTTP replies run on their own separate endpoints. -/
def calls (handle : String → Json → IO Result) : IO UInt32 := do
  connect
  for n in [:2^64] do
    let .ok (tag,frame,_) ← receive 0 | do
      send (.error invalid)
      return 0
    match Calls.parse n tag frame with
    | none =>
      send (.error invalid)
      return 0
    | some .close =>
      send (.ok (Calls.closed n))
      return 0
    | some (.invoke method args) =>
      let result ← try handle method args catch e =>
        pure (.error {code := "EAPIPROCESS",message := Config.redact e.toString})
      send (.ok (Calls.reply n result))
  send (.error tooLarge)
  return 0

end Vnpm.Runtime.ApiChannel
