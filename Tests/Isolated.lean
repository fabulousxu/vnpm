import Tests.InstallDiff
import Vnpm.Install.Isolated.Layout
import Vnpm.Runtime.IsolatedKey

namespace Tests.Isolated

open Vnpm Graph Install.Isolated

def probe (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "expected isolated layout input")
  let .ok t := InstallDiff.load (d.get "ideal") | throw (IO.userError "invalid linked tree")
  let opts := InstallDiff.options d
  let .ok g := project t {omitted := opts.omitted, inert := opts.inert, patches := opts.patches} |
    throw (IO.userError "could not project tree")
  let table ← match ← Runtime.Isolated.keys g with
    | .error e => throw (IO.userError e.message)
    | .ok index => pure index
  let plan ← match layout g table with
    | .error e => throw (IO.userError e.message)
    | .ok result => pure result
  return Lean.toJson (plan.all.map fun e =>
    Lean.Json.arr #[.str e.kind.label,.str e.path,.str e.name,Lean.toJson e.target,.str e.resolved,.bool e.optional])

def run : IO Unit := do
  for key in [".","..","a/../x","/x","@s/p/x","@s/..","abc/.git","a/b","a//c"] do
    if (location key "p").isSome then throw (IO.userError ("store key allowed: " ++ key))
  for name in ["..","../../p","@s/../p",".git","/absolute","node_modules"] do
    if (location "p@1-x" name).isSome then throw (IO.userError ("store name allowed: " ++ name))
  let digest ← Runtime.Isolated.shake ""
  -- First 128 bits of SHAKE256("") and their unpadded URL encoding.
  let expected : Array UInt8 := #[0x46,0xb9,0xdd,0x2b,0x0b,0xa8,0x8d,0x13,
    0x23,0x3b,0x3f,0xeb,0x74,0x3e,0xeb,0x24]
  if digest.data != expected || token digest != "RrndKwuojRMjOz_rdD7rJA" then
    throw (IO.userError ("SHAKE256 token: " ++ token digest))
  IO.println "Isolated storage path and digest checks passed."

end Tests.Isolated
