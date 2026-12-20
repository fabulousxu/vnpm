import Vnpm.Lifecycle.Process

namespace Vnpm.Runtime.Posix

/-- Linux fork/execve and wait boundary for a single foreground process.
    The OS implementation is trusted only for execution, never in proofs. -/
@[extern "vnpm_posix_wait"]
private opaque waitRaw (cwd : @& String) (paths argv env : @& Array String) : IO UInt32

@[extern "vnpm_posix_raise"]
private opaque raiseRaw (signal : UInt32) : IO Unit

@[extern "vnpm_posix_capture"]
private opaque captureRaw (cwd : @& String) (paths argv env : @& Array String) :
    IO (UInt32 × ByteArray × ByteArray)

private def inputs (cwd shell : String) (arguments : List String) (env : Config.Environment) :
    Option (Array String × Array String × Array String) := do
  -- execve uses NUL-terminated strings. Never silently run a prefix of
  -- the caller's executable, arguments, working directory or environment.
  if (cwd :: shell :: arguments).any (·.contains '\x00') ||
      env.any (fun (name,value) =>
        name.isEmpty || name.contains '=' || name.contains '\x00' || value.contains '\x00') then
    none
  let paths := Lifecycle.Process.candidates shell env
  let environment := env.map fun (name,value) => name ++ "=" ++ value
  return (paths.toArray,(shell :: arguments).toArray,environment.toArray)

def run (cwd shell : String) (arguments : List String) (env : Config.Environment) :
    IO Lifecycle.Process.Status := do
  let some (paths,args,vars) := inputs cwd shell arguments env | return .failed 22
  let result ← waitRaw cwd paths args vars
  return Lifecycle.Process.decode result.toNat

structure Output where
  status : Lifecycle.Process.Status
  stdout : ByteArray := {}
  stderr : ByteArray := {}

def capture (cwd shell : String) (arguments : List String) (env : Config.Environment) :
    IO Output := do
  let some (paths,args,vars) := inputs cwd shell arguments env | return {status := .failed 22}
  let (status,stdout,stderr) ← captureRaw cwd paths args vars
  return ⟨Lifecycle.Process.decode status.toNat,stdout,stderr⟩

def propagate (signal : Nat) : IO Unit := do
  unless 0 < signal && signal < 128 do throw (IO.userError "Invalid child signal")
  raiseRaw signal.toUInt32

end Vnpm.Runtime.Posix
