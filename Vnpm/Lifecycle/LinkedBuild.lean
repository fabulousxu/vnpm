import Vnpm.Install.Isolated.Plan
import Vnpm.Lifecycle.Build

namespace Vnpm.Lifecycle.LinkedBuild

open Graph (Node Flags)
open Vnpm.Install.Isolated

/-- Only the compatibility link for a workspace gets a prepare phase.
    An ordinary link to a local directory uses the dependency phase. -/
def linkPhase (kind : Kind) := kind == .member || kind == .undeclared

/-- The proxy's path and scripts describe the build. The original
    location still indexes the logical graph for optional-failure closure.
    No identity claim from extracted package.json enters the policy. -/
def target (origin physical : Node) (e : Item) (inStore : Bool) (scripts : Json) : Node :=
  let path := physical.realpath
  let name := if e.kind == .store then e.name else origin.name
  {origin with path,realpath := path,name,inStore,integrity := ""
               pkg := origin.pkg.set "scripts" scripts}

def identity (src : ScriptIdentity.Subject) (physical : Node) (inStore : Bool) : ScriptIdentity.Subject :=
  if inStore then
    {src with path := physical.realpath, realpath := physical.realpath, inStore := true}
  else src

def buildItem (src : ScriptIdentity.Subject) (origin physical : Node) (e : Item)
    (inStore : Bool) (scripts : Json) : Build.Item :=
  let flags : Flags := {optional := e.target.isNone && e.optional}
  let payload := e.kind == .bundled || src.bundled
  ⟨physical, target origin physical e inStore scripts, identity src physical inStore, flags, payload⟩

def sharesScripts (origin : Node) : Bool :=
  match origin.pkg.get "scripts" with
  | .obj _ => true
  | _ => false

/-- The isolated root proxy participates in the dependency build. It
    has no registry or file identity to grant via an allow-list. Only
    the explicit global bypass can opt in to these additional hooks.
    A one-off cache never represents the invoking project. -/
def includeRoot (opts : Build.Settings) (global : Bool) :=
  opts.trustWorkspace && !global && opts.bypass && !opts.ignore

def split (rows : List (Kind × Build.Item)) : List Build.Item × List Build.Item :=
  let (links,deps) := rows.partition fun r => linkPhase r.1
  let ordered := fun (rs : List (Kind × Build.Item)) => Collate.sortBy (rs.map Prod.snd) (·.node.path)
  (ordered deps,ordered links)

end Vnpm.Lifecycle.LinkedBuild
