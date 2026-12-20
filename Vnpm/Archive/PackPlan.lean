import Vnpm.Archive.Contents
import Vnpm.Graph.Bundle
import Vnpm.Config.Layers
import Vnpm.Data.Inspect

namespace Vnpm.Archive.PackPlan

open Config

inductive Selection where
  | direct (specs : List String) (warn : Bool)
  | members (extra : List String)
  deriving Repr, BEq

def select (workspace : Bool) (args : List String) : Selection :=
  if workspace then
    if args.isEmpty || args.contains "." then .members (args.filter (· != "."))
    else .direct args true
  else .direct (if args.isEmpty then ["."] else args) false

def setFlag (cfg : Layers) (key : String) (value : Value) : Layers :=
  let cli := cfg.atSource .cli
  cfg.set .cli {cli with bindings := (key,value) :: cli.bindings}

def foreground (cfg : Layers) : Layers :=
  match cfg.find "foreground-scripts" with
  | none | some (.defaults,_) => setFlag cfg "foreground-scripts" (.flag true)
  | _ => cfg

def validate (pkg : Json) : Except String Unit :=
  if Package.Update.truthy (pkg.get "_id") then .ok ()
  else .error "Invalid package, must have name and version"

def inspectOverrides (pkg : Json) :=
  !(pkg.get "bundleDependencies").items.isEmpty && !(pkg.get "overrides").fields.isEmpty

def conflict (t : Graph.Tree) (n : Graph.Node) :=
  !n.isRoot && n.overridden && Graph.Bundle.bundler t n.location == some ""

def offenders (t : Graph.Tree) : List String :=
  ((t.all.filter (conflict t)).map Graph.Node.name).eraseDups.mergeSort fun a b =>
    !((Utf16.units b).lex (Utf16.units a))

def refusal (names : List String) : String :=
  let one := names.length == 1
  "Cannot pack or publish: \"overrides\" " ++
    (if one then "affects a bundled package" else "affect bundled packages") ++
    " (" ++ String.intercalate ", " names ++ "). Consumers do not apply your package's overrides, " ++
    "so the published bundle will produce invalid dependency edges. Remove " ++
    (if one then "this package" else "these packages") ++
    " from \"bundledDependencies\"/\"bundleDependencies\" or from \"overrides\" before publishing."

def hook (ignore : Bool) (pkg : Json) (name : String) : Option Json := do
  guard (!ignore)
  let cmd ← (pkg.get "scripts").get? name
  guard (Package.Update.truthy cmd)
  return cmd

def output (dry : Bool) (pkg : Json) : Except String (Option Path) :=
  if dry then .ok none
  else some <$> Contents.destination (Inspect.asString (pkg.get "name")) (Inspect.asString (pkg.get "version"))

end Vnpm.Archive.PackPlan
