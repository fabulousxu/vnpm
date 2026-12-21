import Vnpm.Arborist.Command
import Vnpm.Data.Collate
import Vnpm.Graph.Inventory

namespace Vnpm.Arborist.Query

open Graph Package.Update

/-- The bin parser stores the remaining positional operands outside the
    constructor options. Also accept an explicit nopt array when supplied. -/
def operand (o : Options) : Option Json :=
  let arg := match o.arb.get? "_" with
    | some (.arr xs) => xs.head?
    | _ => o.args.head?.map Json.str
  arg.filter truthy

def modern (s : Lockfile.State) : Bool :=
  !decide (Lockfile.numericVersion (s.originalVersion.getD .null) < 2)

def queryLicense (nodes : List Node) (q : Json) :=
  Inventory.select .license (if q.string? == some "undefined" then none else some q) nodes

def queryFunding (nodes : List Node) (q : Option Json) :=
  let candidates := match q with
    | none => nodes
    | some name => Inventory.select .name (some name) nodes
  candidates.filter fun n => truthy (n.pkg.get "funding")

def label (v : Option Json) := (v.map Inspect.asString).getD "undefined"

structure Count where
  license : Option Json
  count : Nat
  deriving Repr, BEq

def ordered (a b : Count) : Bool :=
  if !a.license.any truthy then !b.license.any truthy
  else if !b.license.any truthy then true
  else if a.count != b.count then a.count > b.count
  else Collate.le (Collate.key (label a.license)) (Collate.key (label b.license))

def counts (nodes : List Node) : List Count :=
  let idx := Inventory.build .license nodes
  let data := idx.keys.map fun k => Count.mk k (idx.query k).length
  data.mergeSort ordered

def describe (n : Node) : String :=
  let text := n.pkg.get "description"
  n.name ++ " " ++ n.location ++ " " ++ (if truthy text then Inspect.asString text else "")

def listing (rows : List Count) : String :=
  String.intercalate "\n" (rows.map fun r => toString r.count ++ " " ++ label r.license)

def countLine (row : Count) (colors : Bool) : String :=
  let license := match row.license with
    | some (.str s) => s
    | v => Inspect.value v colors
  (Inspect.piece (toString row.count) "33" colors).text ++ " " ++ license

def funding (n : Node) (colors : Bool) : String :=
  let text := match n.pkg.get "funding" with
    | .str s => s
    | v => Inspect.value v colors 10
  n.name ++ " " ++ n.location ++ " " ++ text

end Vnpm.Arborist.Query
