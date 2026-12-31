import Vnpm.Graph.Query.Subject
import Vnpm.Graph.Bundle
import Vnpm.Graph.Listing

namespace Vnpm.Graph.Query

/-- Scalar selectors used by both the graph evaluator and the Arborist
    interface. An absent subject fails on the first read. A selector
    constructed by nested :missing may instead lack an intermediate object. -/
inductive NodeFlag where
  | dev | workspace | bundled | extraneous | overridden | privatePkg
  deriving Repr, DecidableEq

def NodeFlag.path : NodeFlag → String × List String
  | .dev => ("dev", [])
  | .workspace => ("isWorkspace", [])
  | .bundled => ("inBundle", [])
  | .extraneous => ("extraneous", [])
  | .overridden => ("overridden", [])
  | .privatePkg => ("package", ["private"])

def NodeFlag.read (t : Tree) (item : Subject) (flag : NodeFlag) : Bool :=
  !item.fromSelector && match flag with
  | .dev => (t.flagsAt item.location).dev
  | .workspace => (t.node? item.location).any (·.workspace)
  | .bundled => (Bundle.bundler t item.location).isSome
  | .extraneous => (t.flagsAt item.location).extraneous
  | .overridden => (t.node? item.location).any (Listing.overridden t)
  | .privatePkg => (t.node? item.location).any (fun n => Package.Update.truthy (n.pkg.get "private"))

inductive Degree where
  | outgoing | targetIncoming
  deriving Repr, DecidableEq

def Degree.path : Degree → String × List String
  | .outgoing => ("edgesOut", ["size"])
  | .targetIncoming => ("target", ["edgesIn", "size"])

def Degree.read (t : Tree) (item : Subject) : Degree → Nat
  | .outgoing => (t.edgesOut item.location).length
  | .targetIncoming => ((t.node? item.location).map (fun n => (t.edgesIn n.target).length)).getD 0

inductive NodeFilter where
  | flag (key : NodeFlag) (expected : Bool)
  | equal (key : Degree) (n : Nat)
  | above (key : Degree) (n : Nat)
  | invalidEdge
  deriving Repr, DecidableEq

namespace NodeFilter

def kind? : String → Option NodeFilter
  | "prod" => some (.flag .dev false)
  | "workspace" => some (.flag .workspace true)
  | "bundled" => some (.flag .bundled true)
  | _ => none

def pseudo? : String → Option NodeFilter
  | "empty" => some (.equal .outgoing 0)
  | "extraneous" => some (.flag .extraneous true)
  | "overridden" => some (.flag .overridden true)
  | "private" => some (.flag .privatePkg true)
  | "deduped" => some (.above .targetIncoming 1)
  | "invalid" => some .invalidEdge
  | _ => none

def path : NodeFilter → String × List String
  | .flag key _ => key.path
  | .equal key _ | .above key _ => key.path
  | .invalidEdge => ("edgesIn", [])

def accepts (t : Tree) (item : Subject) : NodeFilter → Bool
  | .flag key b => key.read t item == b
  | .equal key n => key.read t item == n
  | .above key n => key.read t item > n
  | .invalidEdge => (t.edgesIn item.location).any (fun e => e.problem == some .invalid)

def select (test : NodeFilter) (t : Tree) (items : List Subject) : Except Error (List Subject) := do
  let (field, rest) := test.path
  Subject.require items field rest.head?
  return items.filter (fun item => test.accepts t item)

end NodeFilter
end Vnpm.Graph.Query
