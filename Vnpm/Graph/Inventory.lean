import Vnpm.Graph.Tree

namespace Vnpm.Graph.Inventory

open Package.Update

inductive Field where
  | name | license | funding | realpath | packageName
  deriving Repr, DecidableEq

def fields := [Field.name, .license, .funding, .realpath, .packageName]

def Field.label : Field → String
  | .name => "name"
  | .license => "license"
  | .funding => "funding"
  | .realpath => "realpath"
  | .packageName => "packageName"

/-- A present but empty US array wins over the British array. A false
    singular value falls through to the other spellings. -/
def license (pkg : Json) : Option Json :=
  if truthy (pkg.get "license") then pkg.get? "license"
  else if truthy (pkg.get "licence") then pkg.get? "licence"
  else match pkg.get "licenses" with
    | .arr xs => xs.head?
    | _ => (pkg.get "licences").items.head?

def scalar (member : String) : Option Json → Option Json
  | some (.obj pairs) => pairs.lookup member
  | some (.arr _) => none
  | other => other

def value (field : Field) (n : Node) : Option Json :=
  match field with
  | .name => some (.str n.name)
  | .license => scalar "type" (license n.pkg)
  | .funding => scalar "url" (n.pkg.get? "funding")
  | .realpath => some (.str n.realpath)
  | .packageName => n.pkg.get? "name"

/-- Preserve the distinction between absent, null and the string "undefined".
    The keys indexed by Arborist are scalar JSON values after normalization. -/
def key (v : Option Json) : Option String := v.map (fun j => j.render)

structure Index where
  keysRev : List (Option Json) := []
  entries : Std.HashMap (Option String) (List Node) := {}

def Index.push (idx : Index) (field : Field) (n : Node) : Index :=
  let v := value field n
  let k := key v
  let prev := idx.entries[k]?
  { keysRev := if prev.isSome then idx.keysRev else v :: idx.keysRev
    entries := idx.entries.insert k (n :: prev.getD []) }

def build (field : Field) (nodes : List Node) : Index :=
  nodes.foldl (fun idx n => idx.push field n) {}

def Index.query (idx : Index) (v : Option Json) : List Node :=
  (idx.entries[key v]?.getD []).reverse

def Index.keys (idx : Index) := idx.keysRev.reverse

def select (field : Field) (v : Option Json) (nodes : List Node) :=
  (build field nodes).query v

end Vnpm.Graph.Inventory
