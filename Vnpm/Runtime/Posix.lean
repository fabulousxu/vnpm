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

def inputs (cwd shell : String) (arguments : List String) (env : Config.Environment) :
    Option (Array String × Array String × Array String) :=
  -- execve uses NUL-terminated strings. Never silently run a prefix of
  -- the caller's executable, arguments, working directory or environment.
  let paths := Lifecycle.Process.candidates shell env
  let environment := env.map fun (name,value) => name ++ "=" ++ value
  if (cwd :: shell :: arguments).any (·.contains '\x00') ||
      env.any (fun (name,value) =>
        name.isEmpty || name.contains '=' || name.contains '\x00' || value.contains '\x00') ||
      paths.any (·.contains '\x00') || environment.any (·.contains '\x00') then
    none
  else some (paths.toArray,(shell :: arguments).toArray,environment.toArray)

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

def signal? (signal : Nat) : Option UInt32 :=
  if 0 < signal && signal < 128 then some signal.toUInt32 else none

def propagate (signal : Nat) : IO Unit := do
  let some code := signal? signal | throw (IO.userError "Invalid child signal")
  raiseRaw code

end Vnpm.Runtime.Posix
