import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbTreeCheck

open ArbDecision

inductive Failure where
  | duplicate | foreignRoot | nonempty | absent | development | collision | mismatched | unreachable
  deriving Repr, DecidableEq

def Failure.name : Failure → String
  | .duplicate => "duplicate"
  | .foreignRoot => "foreignRoot"
  | .nonempty => "nonempty"
  | .absent => "absent"
  | .development => "development"
  | .collision => "collision"
  | .mismatched => "mismatched"
  | .unreachable => "unreachable"

def Failure.message : Failure → String
  | .duplicate => "double root"
  | .foreignRoot => "node from other root in tree"
  | .nonempty => "non-root has non-zero inventory"
  | .absent => "not in inventory"
  | .development => "dev edges on non-top node"
  | .collision => "node with same path as root"
  | .mismatched => "non-link with mismatched path/realpath"
  | .unreachable => "unreachable in inventory"

def Failure.details (f : Failure) : List String :=
  let path := ["node","realpath","tree","root","via","viaType"]
  let plain := ["node","tree","root","via","viaType"]
  match f with
  | .duplicate => path
  | .foreignRoot => path ++ ["otherRoot"]
  | .nonempty => plain ++ ["inventory"]
  | .absent | .collision => plain
  | .development => plain ++ ["devEdges"]
  | .mismatched => ["node","tree","realpath","root","via","viaType"]
  | .unreachable => ["node","realpath","location","root","tree"]

def checks : List Failure :=
  [.duplicate,.foreignRoot,.nonempty,.absent,.development,.collision,.mismatched]

/-- The first failed condition fixes both the error and the complete
    list of observable diagnostic reads. A later check must not run. -/
def first : List Failure → Tree String (Option Failure)
  | [] => .leaf none
  | f :: fs => .ask f.name (.leaf (some f)) (first fs)

def enter : Tree String Bool :=
  .ask "present" (.ask "seen" (.leaf false) (.ask "pending" (.leaf false) (.leaf true))) (.leaf false)

def dangling : Tree String Bool :=
  .ask "seen" (.leaf false) (.ask "root" (.leaf false) (.leaf true))

def immediate := ["parent","fsParent","target"]
def groups := ["children","fsChildren","linksIn","tops"]

def strings (xs : List String) : Json := .arr (xs.map Json.str)

def verdict : Option Failure → Json
  | none => .null
  | some f => .str f.name

def report (f : Failure) : String × Json :=
  (f.name,.obj [("message",.str f.message),("fields",strings f.details)])

def rules : Json := .obj [
  ("enter",enter.encode id Json.bool), ("test",(first checks).encode id verdict),
  ("dangling",dangling.encode id Json.bool),
  ("reports",.obj ((checks ++ [Failure.unreachable]).map report)),
  ("immediate",strings immediate), ("groups",strings groups)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbTreeCheck
