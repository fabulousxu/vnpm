import Vnpm.Commands.Pkg
import Vnpm.Proofs.WorkspaceSelection
import Std.Data.HashMap.Lemmas

namespace Vnpm.Workspaces

theorem fallback_name (dir : String) (pkg : Json)
    (missing : Package.Update.truthy (pkg.get "name") = false) :
    (member dir pkg).name = .text (folderName dir) := by
  simp [member,Key.child,missing]

theorem preserved_name (dir : String) (pkg : Json) (s : String)
    (text : pkg.get "name" = .str s) (present : s ≠ "") :
    (member dir pkg).name = .text s := by
  simp [member,Key.child,text,Package.Update.truthy,Key.read]
  split <;> grind

theorem distinct_reference (p q a b x y : String) (different : p ≠ q) :
    Key.reference (some p) a x ≠ Key.reference (some q) b y := by
  simp [different]

theorem distinct_types (s : String) :
    Key.number s ≠ Key.text s ∧ (Key.number s).render = (Key.text s).render :=
  ⟨by simp, rfl⟩

theorem numeric_filter (s : Selection) (n path filter : String) :
    s.accepts filter ⟨.number n,path⟩ ↔ Config.Path.absolute s.relativeFrom filter = path ∨
      parentRule (Config.Path.relative s.root (Config.Path.absolute s.cwd filter))
        (s.relativeName filter ⟨.number n,path⟩) ∨
      parentRule filter (s.relativeName filter ⟨.number n,path⟩) := by
  simp [Selection.accepts_iff]

theorem typed_last (prior : List (Key × String)) (name : Key) (path : String) :
    (name,path) ∈ byName (prior ++ [(name,path)]) := by
  apply List.mem_filterMap.mpr
  refine ⟨name,List.mem_eraseDups.mpr (by simp),?_⟩
  simp [Std.HashMap.ofList_eq_insertMany_empty, Std.HashMap.insertMany_append,
    Std.HashMap.insertMany_cons]

theorem typed_unique {entries : List (Key × String)} {name : Key} {a b : String}
    (first : (name,a) ∈ byName entries) (second : (name,b) ∈ byName entries) : a = b := by
  simp only [byName, List.mem_filterMap, Option.map_eq_some_iff, Prod.mk.injEq] at first second
  grind

theorem key_buffer (k : Key) (value : Json) (displayed : k.truthy) :
    Pkg.buffered k.label value = some (.obj [(k.render,value)]) := by
  simp [Key.label,displayed,Pkg.buffered]

theorem anonymous_buffer (k : Key) (value : Json) (hidden : k.truthy = false) :
    Pkg.buffered k.label value = some value ↔ Package.Update.truthy value := by
  simp [Key.label,hidden,Pkg.buffered]

theorem buffer_nonobject (items : List Json) (v : Json)
    (first : items.find? (fun x => !(x matches .obj _)) = some v) :
    Pkg.merge items = .ok (some v) := by
  cases items with
  | nil => simp at first
  | cons x xs =>
    simp [Pkg.merge]
    erw [first]
    rfl

end Vnpm.Workspaces
