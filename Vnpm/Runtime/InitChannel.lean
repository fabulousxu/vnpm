import Vnpm.Api.Wire
import Vnpm.Runtime.Posix

namespace Vnpm.Runtime.InitChannel

/-- Only the parent keeps a descriptor for the child. Node inherits
    stdio and receives its end on fd 3. Launch, transfer and exit status
    are OS observations and are never used as proof certificates. -/
@[extern "vnpm_control_spawn"]
private opaque launch (argv env : @& Array String) : IO (UInt32 × UInt32)

@[extern "vnpm_control_read"]
private opaque recv (fd count : UInt32) : IO ByteArray

@[extern "vnpm_control_write"]
private opaque sendBytes (fd : UInt32) (bytes : @& ByteArray) : IO Unit

@[extern "vnpm_control_finish"]
private opaque finish (pid fd : UInt32) (cancel : Bool) : IO UInt32

structure Channel where
  private mk ::
  private fd : UInt32

def hostEnv (env : Config.Environment) : Config.Environment :=
  ("NODE_DISABLE_COMPILE_CACHE","1") :: env.filter fun (key,_) =>
    !["NODE_OPTIONS","NODE_PATH","NODE_DISABLE_COMPILE_CACHE","NODE_CHANNEL_FD"].contains key

/-- Keep CLI words out of Node's own option parser. The initializer's
    argv arrives in the first data frame, after the host is running. -/
def arguments (adapter : String) :=
  ["--no-global-search-paths","--input-type=commonjs","-e",adapter]

def withChild {α : Type} (ctx : Config.Context) (env : Config.Environment) (adapter : String)
    (work : Channel → IO (α × Bool)) : IO (α × Lifecycle.Process.Status) := do
  let some (_,argv,vars) := Posix.inputs ctx.cwd ctx.nodeExe (arguments adapter) (hostEnv env) |
    throw (IO.userError "Invalid init module environment")
  let (pid,fd) ← launch argv vars
  let (result,done) ← try work ⟨fd⟩ catch e =>
    let _ ← finish pid fd true
    throw e
  let code ← finish pid fd (!done)
  return (result, Lifecycle.Process.decode code.toNat)

def frameSize : List UInt8 → Option Nat
  | [a,b,c,d] => some (Api.Wire.nat a b c d)
  | _ => none

def Channel.send (c : Channel) (value : Json) : IO Unit := do
  let data := value.render.toUTF8
  unless data.size < 4294967296 do throw (IO.userError "Init module frame too large")
  sendBytes c.fd (Api.Wire.word data.size).toByteArray
  sendBytes c.fd data

private def read (c : Channel) (size : Nat) : IO ByteArray := do
  let mut data := ByteArray.empty
  for _ in [:size] do
    if data.size == size then break
    let chunk ← recv c.fd (min (size - data.size) 65536).toUInt32
    if chunk.isEmpty then break
    data := data ++ chunk
  return data

def decode (size : Nat) (data : ByteArray) : Option Json := do
  guard (data.size == size)
  Json.parse (← String.fromUTF8? data) |>.toOption

inductive Frame where
  | closed
  | invalid
  | payload (value : Json)

/-- Exit between packets and truncation inside a packet require
    different diagnostics. Only complete frames supply a template value. -/
def unpack (header : List UInt8) (data : ByteArray) : Frame := Id.run do
  if header.isEmpty && data.isEmpty then return .closed
  let some size := frameSize header | return .invalid
  let some value := decode size data | return .invalid
  return .payload value

def Channel.receive (c : Channel) : IO Frame := do
  let header := (← read c 4).toList
  let data ← match frameSize header with
    | some size => read c size
    | none => pure ByteArray.empty
  return unpack header data

/-- An initializer that exits before the CLI finishes must not report
    success. After the last write, Node's exitCode is authoritative. -/
def exitStatus (early : Bool) (code : Nat) : Nat := if early then max 1 code else code

end Vnpm.Runtime.InitChannel
