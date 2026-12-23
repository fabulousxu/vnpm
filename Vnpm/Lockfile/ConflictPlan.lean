import Vnpm.Lockfile.Conflict
import Vnpm.Package.Update

namespace Vnpm.Lockfile.Conflict

inductive Op where
  | remove | replace | add
  deriving BEq, DecidableEq, Repr

structure Edit where
  op : Op
  path : List String
  deriving BEq, Repr

def Edit.allowed (e : Edit) : Bool :=
  e.path.all fun key => !protectedKeys.contains key

def order (changes : List Edit) : List Edit :=
  let live := changes.filter Edit.allowed
  (live.filter (·.op == .remove)).reverse ++
    live.filter (·.op == .replace) ++ live.filter (·.op == .add)

def container : Json → Bool
  | .arr _ | .obj _ => true
  | _ => false

def sameContainers : Json → Json → Bool
  | .arr _, .arr _ | .obj _, .obj _ => true
  | _, _ => false

def shift : Json → Json → Nat
  | .arr old, .arr new => if trimRight old new then 0 else old.length - new.length
  | _, _ => 0

/-- The remove path refers to original coordinates. Writes address the
    shorter array after leading elements have already been spliced out. -/
def changes (base ours : Json) (putPath delPath : List String) :
    Nat → Except String (Array Edit)
  | 0 => .error "conflict exceeds JSON nesting limit"
  | fuel + 1 => do
    if base == ours then return #[]
    let offset := shift base ours
    let before := Package.Update.entries base
    let after := Package.Update.entries ours
    let fresh := Std.HashSet.ofList (after.map Prod.fst)
    let mut edits := #[]
    for (key,_) in before do
      if (if offset == 0 then !fresh.contains key else decide (key.toNat?.getD 0 < offset)) then
        edits := edits.push ⟨.remove, delPath ++ [key]⟩
    let old := Std.HashMap.ofList before
    for (key,value) in after do
      let dest := putPath ++ [key]
      let initial := if offset == 0 then key else toString (key.toNat?.getD 0 + offset)
      match old[initial]? with
      | none => edits := edits.push ⟨.add,dest⟩
      | some previous =>
        if previous != value then
          if sameContainers previous value then
            let nested := if offset == 0 then dest else delPath ++ [initial]
            edits := edits ++ (← changes previous value dest nested fuel)
          else edits := edits.push ⟨.replace,dest⟩
    return edits

def program (base ours : Json) (depth : Nat) : Except String (List Edit) := do
  if !container base || !container ours then throw "both arguments must be objects or arrays"
  let edits ← changes base ours [] [] depth
  return order edits.toList

end Vnpm.Lockfile.Conflict
