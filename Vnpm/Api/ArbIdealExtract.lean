import Vnpm.Api.PackStore
import Vnpm.Install.Extract

namespace Vnpm.Api.ArbIdealExtract

open Vnpm.Archive Install.Extract

def unsafePath : Error := {code := "EPACKUNSAFE",message := "Expected a private package directory"}

/-- Only a single optional prefix followed by the six characters of
    mkdtemp is accepted below the cache's tmp directory. -/
def base (cache stem : String) : Except Error String := do
  PackStore.location cache
  if !stem.isEmpty && !safePart stem then throw unsafePath
  return cache ++ "/tmp/" ++ stem

def plan : Json → Result
  | .arr [.str cache,.str stem] => (base cache stem).map Json.str
  | _ => .error invalid

def matchesDir (start path : String) : Bool :=
  match path.dropPrefix? start with
  | none => false
  | some rest => rest.copy.length == 6 &&
    rest.copy.toList.all (fun c => c.isAlphanum && c.toNat < 128)

/-- tar creates the missing parents of files with an owner-accessible
    directory mode. The process mask also applies during mkdir. -/
def directoryMode (mask processMask : Nat) : Nat :=
  (((0o777 ^^^ (mask % 512)) ||| 0o700) &&& (0o777 ^^^ (processMask % 512))) % 512

structure Request where
  claim : Option String
  mask : Nat
  minimum : Nat
  gitIgnore : Bool
  forceBins : Bool

def request (cache stem path : String) (args : Request) : Except Error Request := do
  let start ← base cache stem
  if !matchesDir start path then throw unsafePath
  if args.minimum >= 512 || args.mask >= 512 then throw invalid
  return args

def input (path : String) : Json → Except Error Request
  | .arr [.str cache,.str stem,sri,.str mask,.str minimum,.bool keep,.bool bins] => do
    let claim ← match sri with
      | .null => pure none
      | .str raw => pure (some raw)
      | _ => throw invalid
    let some umask := mask.toNat? | throw invalid
    let some fmode := minimum.toNat? | throw invalid
    request cache stem path ⟨claim,umask,fmode,keep,bins⟩
  | _ => .error invalid

/-- Repeat verification on the exact bytes received by the extraction
    process. Only this value is passed to the decoder. -/
def authorize (claim : Option String) (bytes : ByteArray) (hash : Integrity.Hash) :
    Except Error Source := do
  let payload ← (capture claim bytes hash).mapError Api.Archive.failure
  (Install.Extract.authorize claim payload).mapError Api.Archive.failure

end Vnpm.Api.ArbIdealExtract
