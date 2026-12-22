import Vnpm.Api.Protocol
import Vnpm.Graph.Extension

namespace Vnpm.Api.ArbDiscovery
open Graph.Extension

def problem (e : Lockfile.Error) : Error := {code := e.code, message := e.message}

def outside (file : String) := problem (Graph.Extension.invalid file "must resolve inside the project root")

def paths (root absolute file : String) : Except Error (List String) := do
  -- The JS check of an explicitly configured path uses the caller's
  -- unnormalized root string. Automatic discovery resolves relative roots.
  if !file.isEmpty && root != absolute then throw (outside file)
  let action ← (Graph.Extension.plan absolute {file}).mapError problem
  match action with
  | .disabled => throw Api.invalid
  | .explicit path => return [path]
  | .defaults =>
    return [Config.Path.absolute absolute ".npm-extension.mjs",
            Config.Path.absolute absolute ".npm-extension.cjs"]

def selection (path : String) := Json.arr [.str path, .str (if path.endsWith ".mjs" then "mjs" else "cjs")]

def select (root file : String) (candidates : List String) (found : List Json) : Result :=
  match candidates, found with
  | [explicit], [.bool true] => .ok (selection explicit)
  | [_], [.bool false] => .error (problem (Graph.Extension.invalid file "was not found"))
  | [_,_], [.bool esm,.bool cjs] => do
    let selected ← (choose root esm cjs).mapError problem
    return (selected.map selection).getD .null
  | _,_ => .error Api.invalid

def plan : Json → Result
  | .arr [.str root,.str absolute,.str file,.null] => do
    return .arr ((← paths root absolute file).map Json.str)
  | .arr [.str root,.str absolute,.str file,.arr flags] => do
    select absolute file (← paths root absolute file) flags
  | _ => .error Api.invalid

end Vnpm.Api.ArbDiscovery
