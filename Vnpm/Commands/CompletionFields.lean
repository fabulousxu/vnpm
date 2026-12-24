import Vnpm.Data.Inspect
import Vnpm.Data.Object
import Vnpm.Package.Query
import Vnpm.SemVer.Version
import Vnpm.Data.Utf16

namespace Vnpm.Completion.Fields

def publicName (key : String) : Bool := !key.startsWith "_" && !key.contains '.'

def child (parent : Option String) (key : String) : String :=
  match parent with
  | none => key
  | some base => base ++ "." ++ key

def indexed (base : String) (i : Nat) := base ++ "[" ++ toString i ++ "]"

/- Object.entries traverses arrays as numbered properties when an array
is itself an element of another array. Plain array members use brackets. -/
mutual
  def objectFields (parent : Option String) : Json.Fields → Option (List String)
    | [] => some []
    | (key, value) :: rest => do
      let block ← if publicName key then named (child parent key) value else some []
      return block ++ (← objectFields parent rest)

  def numbered (base : Option String) (index : Nat) : List Json → Option (List String)
    | [] => some []
    | value :: rest => do
      let block ← named (child base (toString index)) value
      return block ++ (← numbered base (index+1) rest)

  def members (base : String) (index : Nat) : List Json → Option (List String)
    | [] => some []
    | value :: rest => do
      let block ← match value with
        | .obj props => objectFields (some base) props
        | .arr values => numbered (some base) 0 values
        | _ => some [indexed base index]
      return block ++ (← members base (index+1) rest)

  def named (path : String) : Json → Option (List String)
    | .null => none
    | .obj props => (objectFields (some path) props).map (path :: ·)
    | .arr values => (members path 0 values).map (path :: ·)
    | _ => some [path]
end

def collect : Json → Option (List String)
  | .null => none
  | .obj pairs => objectFields none pairs
  | .arr values => numbered none 0 values
  | .str s => some ((List.range (Utf16.length s)).map toString)
  | _ => some []

def versionKeys : Json → List String
  | .arr values => (List.range values.length).map toString
  | .str value => (List.range (Utf16.length value)).map toString
  | value => value.fields.map Prod.fst

def selected? (tags versions : Json) (tag : String) : Option Json := do
  if let .null := tags then none else
    let key := ((Package.Query.property? tags tag).map Inspect.asString).getD "undefined"
    Package.Query.property? versions key

/-- A singleton is never passed to the JavaScript sort comparator. -/
def comparable (keys : List String) : Bool :=
  keys.length ≤ 1 || keys.all (fun v => (SemVer.parse v true).isSome)

/-- Sorting version strings only permutes their contents. Field names
depend on the number of array elements, not the version text. -/
def fromDocument (doc : Json) (tag : String) : Option (List String) := do
  let versions ← doc.get? "versions"
  let tags ← doc.get? "dist-tags"
  let selected ← selected? tags versions tag
  let keys := versionKeys versions
  if !comparable keys then none else
    let root ← collect (doc.set "versions" (.arr (keys.map Json.str)))
    let extra ← collect selected
    return root ++ extra

end Vnpm.Completion.Fields
