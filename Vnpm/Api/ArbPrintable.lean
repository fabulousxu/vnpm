import Vnpm.Api.ArbDecision
import Vnpm.Arborist.Printable
import Vnpm.Graph.Flags

namespace Vnpm.Api.ArbPrintable

open Arborist.Printable ArbDecision

inductive Access where
  | copy | alias | present | differentPath | nonNull | flag
  | mixed | bundler | bundleDependencies | singleError | errors | overrides
  | edgesOut | edgesIn | workspaces | fsChildren | children
  deriving Repr, DecidableEq

def Access.name : Access → String
  | .copy => "copy"
  | .alias => "alias"
  | .present => "present"
  | .differentPath => "differentPath"
  | .nonNull => "nonNull"
  | .flag => "flag"
  | .mixed => "mixed"
  | .bundler => "bundler"
  | .bundleDependencies => "bundleDependencies"
  | .singleError => "singleError"
  | .errors => "errors"
  | .overrides => "overrides"
  | .edgesOut => "edgesOut"
  | .edgesIn => "edgesIn"
  | .workspaces => "workspaces"
  | .fsChildren => "fsChildren"
  | .children => "children"

structure Field where
  source : String
  op : Access
  output : String := source
  deriving Repr, DecidableEq

def field (source : String) (op : Access) : Field := {source,op}

def fields : List Field := [
  field "name" .copy, field "packageName" .alias, field "version" .present,
  field "location" .copy, field "path" .copy, field "realpath" .differentPath,
  field "resolved" .nonNull, field "extraneous" .flag, field "dev" .flag,
  field "optional" .flag, field "devOptional" .mixed, field "peer" .flag,
  ⟨"inBundle",.flag,"bundled"⟩, ⟨"inDepBundle",.bundler,"bundler"⟩,
  field "isProjectRoot" .flag, field "isWorkspace" .flag,
  field "bundleDependencies" .bundleDependencies, field "error" .singleError,
  field "errors" .errors, field "overrides" .overrides, field "edgesOut" .edgesOut,
  field "edgesIn" .edgesIn, field "workspaces" .workspaces,
  field "fsChildren" .fsChildren, field "children" .children]

def nodeKind : Tree String String :=
  .ask "link" (.leaf "link") (.ask "virtual" (.leaf "virtual") (.leaf "ordinary"))

def mixed : Tree String Bool :=
  .ask "devOptional"
    (.ask "dev" (.leaf false) (.ask "optional" (.leaf false) (.leaf true)))
    (.leaf false)

def rules : Json := .obj [
  ("kind",nodeKind.encode id Json.str), ("mixed",mixed.encode id Json.bool),
  ("fields",.arr (fields.map fun f => .arr [.str f.source,.str f.op.name,.str f.output]))]

def nullable : Json → Except Error (Option String)
  | .null => .ok none
  | .str value => .ok (some value)
  | _ => .error invalid

def plan : Json → Result
  | .null => .ok rules
  | .arr [.bool out,.str kind,.str name,.str spec,src,change,dest,error,.bool peerConflicted] => do
    let e : EdgeText := {
      kind,name,spec,peerConflicted
      src := ← nullable src, change := ← nullable change
      dest := ← nullable dest, error := ← nullable error
    }
    return .str (e.render out)
  | _ => .error invalid

end Vnpm.Api.ArbPrintable
