import Vnpm.Api.Packument
import Vnpm.Registry.PickDetail

namespace Vnpm.Api.PackPick

open Registry Package

/-- Keep the actual object selected before bin normalization. On success
    and on a policy denial the caller can observe that mutation. -/
structure Trace where
  original : Option Json
  result : Except Pick.Error Json

def trace (c : Pick.Catalog) (wanted : String) : Trace :=
  match c.choose wanted with
  | .error e => ⟨none,.error e⟩
  | .ok raw => ⟨raw,c.finish wanted raw⟩

def sources (c : Pick.Catalog) : List (String × Json) :=
  [("versions",c.versions),("stagedVersions",c.staged),("policyRestrictions",c.restricted)]

def rows (c : Pick.Catalog) : List ((String × String) × Json) :=
  (sources c).flatMap fun (field,table) =>
    table.fields.map fun (version,pkg) => ((field,version),pkg)

def slot (c : Pick.Catalog) (raw : Json) : Option (String × String) := do
  -- A decorated result is a copy even when the source already has flags.
  if c.avoided (raw.text "version") ||
      (c.options.avoidStrict && Update.truthy (raw.get "_outsideDependencyRange")) then none
  else ((rows c).find? fun row => row.2 == raw).map Prod.fst

def copied (c : Pick.Catalog) (raw : Json) : Option (String × String) :=
  let major := raw.get "_isSemVerMajor" == .bool true
  ((rows c).find? fun (_,pkg) =>
    let value := c.decorate pkg
    value == raw || (c.options.avoidStrict && Pick.outside (some value) major == raw)).map Prod.fst

def edit (c : Pick.Catalog) (raw : Json) : Json :=
  let bin := (Fix.fixBin raw).get "bin"
  match slot c raw with
  | some (field,key) => .arr [.bool false,.str field,.str key,bin]
  | none =>
    match copied c raw with
    | some (field,key) => .arr [.bool true,.str field,.str key,bin]
    | none => .null

/-- Encode option references alongside the error. These must refer to the
    caller's Date, dist-tags and absent JS properties on the way out. -/
def failure (doc : Json) (opts : Pick.Options) (wanted : String) (e : Pick.Error) : Json :=
  let variant :=
    if e.code == "ENOVERSIONS" then "empty"
    else if e.kind.isSome then "missing"
    else if e.code == "ETARGET" then "avoid"
    else "generic"
  .obj [("code",.str e.code),("message",.str e.message),("variant",.str variant),
    ("type",.str (e.kind.getD "")),("wanted",.str (e.wanted.getD wanted)),
    ("versions",.arr ((doc.get "versions").fields.map (Json.str ∘ Prod.fst))),
    ("defaultTag",.str opts.defaultTag)]

def issue (doc : Json) (opts : Pick.Options) (wanted : String) : Json :=
  let c := Pick.catalog doc opts
  let t := trace c wanted
  let change := (t.original.map (edit c)).getD .null
  match t.result with
  | .ok pkg => .arr [.bool true,change,pkg]
  | .error e => .arr [.bool false,change,failure doc opts wanted e]

def settings (opts : Json) : Except Error Pick.Options := do
  let before ← match opts.get "before" with
    | .null => pure none
    | .str s =>
      let some value := s.toInt? | throw {code := "EINVALIDTIME",message := "Invalid time value"}
      pure (some value)
    | _ => throw invalid
  return {
    defaultTag := opts.text "defaultTag" "latest",
    node := opts.text "node", npm := opts.text "npm",
    before, beforeDisplay := (opts.get "display").string?,
    includeStaged := Transport.populated opts "staged",
    avoid := opts.text "avoid", avoidStrict := Transport.populated opts "strict"}

def plan : Json → Result
  | .arr [.obj doc,.str wanted,.obj options] => do
    let opts ← settings (.obj options)
    return issue (.obj doc) opts wanted
  | _ => .error invalid

end Vnpm.Api.PackPick
