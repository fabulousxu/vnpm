import Vnpm.Api.ExecCache
import Vnpm.Runtime.ApiStore

namespace Vnpm.Runtime.ApiExecCache

open Vnpm.Api ExecCache

def refusal : Error := {code := "EUNSAFECACHE",message := "Invalid npx cache directory"}

def prepare (data : Json) : IO Result := do
  let .ok k := key data | return .error invalid
  let id := Binary.hex (← digest .sha512 (Exec.cacheText k.ordered).toUTF8)
  let name := (id.take 16).toString
  let root := System.FilePath.mk k.root
  let dir := root / name
  try
    unless ← ApiStore.safeParents k.root do return .error refusal
    let _ ← DiskCache.directory root [name] true
    let _ ← DiskCache.directory dir ["node_modules"]
    let _ ← DiskCache.pathFor dir ["package.json"]
    let _ ← DiskCache.pathFor dir ["package-lock.json"]
    return .ok (.str dir.toString)
  catch _ => return .error refusal

end Vnpm.Runtime.ApiExecCache
