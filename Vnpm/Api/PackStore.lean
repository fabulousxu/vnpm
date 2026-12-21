import Vnpm.Api.Pack
import Vnpm.Api.Archive

namespace Vnpm.Api.PackStore

open Integrity

inductive Target where
  | file (dir : String) (name : Vnpm.Archive.Path)
  | cache (root key : String)

def location (dir : String) : Except Api.Error Unit :=
  if Api.Pack.absolute dir && dir != "/" then .ok () else
    .error {code := "EPACKUNSAFE",message := "Expected an absolute non-root destination"}

/-- Check the textual path and the explicit opt-in at the process boundary.
    The caller's filename never becomes a path argument. -/
def file (dir : String) (pkg dry : Json) : Except Api.Error Target := do
  let .bool false := dry | throw invalid
  location dir
  return .file dir (← Api.Pack.destination pkg)

def cache (dir origin : String) : Except Api.Error Target := do
  location dir
  if origin.isEmpty || origin.contains '\x00' then throw invalid
  return .cache dir ("pacote:tarball:" ++ origin)

def target : Json → Except Api.Error Target
  | .arr [.str "file",.str dir,pkg,dry] => file dir pkg dry
  | .arr [.str "cache",.str dir,.str origin] => cache dir origin
  | _ => .error invalid

structure Job where
  target : Target
  payload : Verified

def commit (dest : Target) (claim : String) (bytes : ByteArray) (hash : Hash) :
    Except Api.Error Job :=
  match accept (Integrity.parse claim) bytes hash with
  | .error e => .error (Api.Archive.failure e)
  | .ok checked => .ok ⟨dest,checked⟩

def report (job : Job) : Wire.Packet :=
  {metadata := .str job.payload.measured.render}

end Vnpm.Api.PackStore
