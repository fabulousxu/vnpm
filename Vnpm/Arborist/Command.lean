import Vnpm.Arborist.Options
import Vnpm.Package.Dependencies
import Vnpm.Graph.Tree
import Vnpm.Data.Inspect

namespace Vnpm.Arborist

def version := "10.0.5"

/-- Help text from @npmcli/arborist/bin/index.js at the pinned baseline.
    See resources/arborist-LICENSE for the accompanying ISC license. -/
def usage (message := "") : String :=
  let template := include_str "../../resources/arborist-help.txt"
  let line := if message.isEmpty then "" else "\n" ++ message ++ "\n"
  (template.replace "{version}" version).replace "{message}" line ++ "\n"

inductive Command where
  | actual | virtual | ideal | audit | reify | prune | funding | license
  deriving DecidableEq, Repr

def Command.ofName : String → Option Command
  | "actual" => some .actual
  | "virtual" => some .virtual
  | "ideal" => some .ideal
  | "audit" => some .audit
  | "reify" => some .reify
  | "prune" => some .prune
  | "funding" => some .funding
  | "license" => some .license
  | _ => none

def Options.name (o : Options) := o.command.getD "undefined"

def Options.flag (o : Options) (key : String) := Package.Update.truthy (o.arb.get key)

def Options.graph (o : Options) (home : String) : Graph.Options :=
  { root := o.arb.text "path", home, installLinks := o.flag "installLinks"
    global := o.flag "global", legacyPeerDeps := o.flag "legacyPeerDeps"
    linked := o.arb.text "installStrategy" == "linked" }

/-- nopt leaves unknown scalars as strings. The constructor accepts
    only numeric versions 1, 2 and 3, so even the CLI spelling "2" fails. -/
def Options.check (o : Options) : Except String Lockfile.Options := do
  let registry := o.arb.get "registry"
  if Package.Update.truthy registry && registry.string?.isNone then
    throw "TypeError: registry.replace is not a function"
  if o.flag "global" && !(o.arb.get "workspaces").items.isEmpty then
    throw "Error: Cannot operate on workspaces in global mode"
  if o.flag "saveType" && (Package.Dependencies.SaveType.parse? (o.arb.text "saveType")).isNone then
    throw ("Error: Invalid saveType " ++ Inspect.asString (o.arb.get "saveType"))
  let v := o.arb.get "lockfileVersion"
  match v with
  | .null => return {}
  | .num n =>
    if n = 1 then return {requested := some 1}
    if n = 2 then return {requested := some 2}
    if n = 3 then return {requested := some 3}
    throw ("TypeError: Invalid lockfileVersion config: " ++ Inspect.asString v)
  | _ => throw ("TypeError: Invalid lockfileVersion config: " ++ Inspect.asString v)

def Options.timer (o : Options) (suffix : String) : String :=
  "bin:" ++ o.name ++ ":" ++ suffix

def duration (ns : Nat) (seconds := false) : String :=
  if seconds then toString (⟨ns, 9⟩ : Decimal) ++ "s"
  else toString (⟨ns, 6⟩ : Decimal) ++ "ms"

def summary (t : Graph.Tree) (ns : Nat) :=
  "read " ++ toString t.nodes.size ++ " deps in " ++ duration ns

end Vnpm.Arborist
