import Vnpm.Data.Object
import Vnpm.Package.Fix

namespace Vnpm.Package.Normalize

open Update

/-- A missing or falsy manifest cannot be normalized. The first membership
    check in the normalizer also rejects truthy scalar values. -/
def requireContent (data : Json) : Except String Json :=
  if !truthy data then .error "Can not normalize without content"
  else match data with
    | .obj _ | .arr _ => .ok data
    | _ => .error ("Cannot use 'in' operator to search for 'bundleDependencies' in " ++ Inspect.asString data)

def attributes (data : Json) (sync := false) : Json :=
  let kept := if sync then data else Json.obj (data.fields.filter (!·.1.startsWith "_"))
  if truthy (data.get "name") && truthy (data.get "version") then
    kept.set "_id" (.str (Fix.ident data))
  else kept

def bundled (data : Json) : Json :=
  let next := match data.get? "bundledDependencies" with
    | some old => data.setIfMissing "bundleDependencies" old
    | none => data
  (next.erase "bundledDependencies").assign "bundleDependencies" (Fix.bundle next)

def dropOptional (prod optional : Json.Fields) : Json.Fields :=
  prod.filter (fun entry => (optional.lookup entry.1).isNone)

def dedupe (data : Json) : Json := Id.run do
  let .obj prod := data.get "dependencies" | return data
  let optional := data.get "optionalDependencies"
  let optional ← match optional with
    | .obj xs => pure xs
    | .arr _ => pure (entries optional)
    | _ => return data
  let kept := dropOptional prod optional
  return data.assign "dependencies" (if kept.isEmpty then none else some (.obj kept))

def scripts (data : Json) : Json :=
  match data.get "scripts" with
  | .obj fields => data.set "scripts" (.obj (fields.filter (·.2.string?.isSome)))
  | .arr xs =>
    data.set "scripts" (.arr (xs.map fun x => if x.string?.isSome then x else .null))
  | .null => data
  | _ => data.erase "scripts"

/-- The in-memory normalization shared by package-json load and syncNormalize.
    Bin discovery is the asynchronous pre-step. No lifecycle script is evaluated. -/
def common (data : Json) (sync := false) : Json := Id.run do
  let mut out := bundled (attributes data sync)
  if (out.get "overrides").fields.isEmpty then out := out.erase "overrides"
  out := scripts (dedupe out)
  if let .str url := out.get "funding" then
    if !url.isEmpty then out := out.set "funding" (.obj [("url", .str url)])
  return out

def withBins (data : Json) (discovered : Option Json := none) : Json :=
  let expanded := match discovered with
    | some values => data.set "bin" values
    | none => Fix.fixBin data
  common expanded

end Vnpm.Package.Normalize
