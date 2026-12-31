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

private structure Pending where
  pid : UInt32
  fd : UInt32
  release : IO Unit

/-- A template is part of the CLI process in npm. Its exit listeners run
    after the final diagnostics, progress display and output have flushed. -/
structure Scope where
  private mk ::
  private pending : IO.Ref (Option Pending)

private def reap (pid fd : UInt32) (cancel : Bool) : IO Lifecycle.Process.Status := do
  return Lifecycle.Process.decode (← finish pid fd cancel).toNat

def withScope (action : Scope → IO UInt32) : IO UInt32 := do
  let scope : Scope := ⟨← IO.mkRef none⟩
  try
    let result ← action scope
    let some child ← scope.pending.get | return result
    (← IO.getStdout).flush
    (← IO.getStderr).flush
    child.release
    scope.pending.set none
    match ← reap child.pid child.fd false with
    | .exited code => return code.toUInt32
    | .signaled n =>
      Posix.propagate n
      return (128 + n).toUInt32
    | .failed n => throw (IO.userError s!"Could not wait for init module: {n}")
  finally
    if let some child ← scope.pending.get then
      discard <| reap child.pid child.fd true

inductive Completion where
  | closed
  | cancel
  | afterDisplay (release : IO Unit)

def withChild {α : Type} (scope : Scope) (ctx : Config.Context) (env : Config.Environment)
    (adapter : String) (work : Channel → IO (α × Completion)) :
    IO (α × Option Lifecycle.Process.Status) := do
  if (← scope.pending.get).isSome then throw (IO.userError "Init channel already in use")
  let some (_,argv,vars) := Posix.inputs ctx.cwd ctx.nodeExe (arguments adapter) (hostEnv env) |
    throw (IO.userError "Invalid init module environment")
  let (pid,fd) ← launch argv vars
  let (result,how) ← try work ⟨fd⟩ catch e =>
    discard <| reap pid fd true
    throw e
  match how with
  | .closed => return (result,some (← reap pid fd false))
  | .cancel => return (result,some (← reap pid fd true))
  | .afterDisplay release =>
    scope.pending.set (some ⟨pid,fd,release⟩)
    return (result,none)

/-- A command error supplies its own status. Only a successful command
    inherits an exitCode set in the selected module. -/
def finalCode (command : UInt32) (requested : Int) : Int :=
  if command == 0 then requested else command.toNat

/-- npm registers its exit listener before the template. On premature
    exit it corrects the process status, leaving the event argument seen
    by later listeners alone. Signed nonzero codes are not truncated yet. -/
def listenerCode (completed : Bool) (code : Int) : Int :=
  if completed || code != 0 then code else 1

def processCode (code : Int) : UInt32 := (code % 256).toNat.toUInt32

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

/-- With no exit event the process may have disappeared before the CLI
    finished. Otherwise its listeners already had the chance to apply
    or change the final status. -/
def exitStatus (early : Bool) (code : Nat) : Nat := if early then max 1 code else code

end Vnpm.Runtime.InitChannel
