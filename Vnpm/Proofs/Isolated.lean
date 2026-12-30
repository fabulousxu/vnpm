import Vnpm.Install.Isolated.Plan
import Vnpm.Proofs.BinLinks

namespace Vnpm.Install.Isolated

open Graph

theorem first_descriptor (items : List Item) (e : Item) :
    (firstAtPath (e :: items))[e.path]? = some e := by
  simp [firstAtPath]

theorem different_path (items : List Item) (e : Item) (path : String) (other : e.path ≠ path) :
    (firstAtPath (e :: items))[path]? = (firstAtPath items)[path]? := by
  simp [firstAtPath, Std.HashMap.getElem?_insert, other]

theorem resolutionChanged_iff (old new : Item) :
    resolutionChanged old new = true ↔
      old.target.isSome = true ∧ new.target.isSome = true ∧ old.resolved ≠ new.resolved := by
  simp [resolutionChanged, and_assoc]

theorem permitted (key name path : String) (ok : location key name = some path) :
    path = Location.dependency ("node_modules/.store/" ++ key) name ∧
    BinLinks.safe key = true ∧ BinLinks.safe name = true ∧ Package.Name.validOld name = true := by
  simp [location,slotName,keyShape,base] at ok
  grind

theorem key_component (key name path part : String) (ok : location key name = some path)
    (mem : part ∈ key.splitOn "/" ∨ part ∈ name.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  obtain ⟨_,k,n,_⟩ := permitted key name path ok
  rcases mem with h | h
  · exact BinLinks.safe_component key part k h
  · exact BinLinks.safe_component name part n h

theorem root_omitted_dev (owner : Node) (omitted : List String) (e : Edge) (root : owner.isRoot = true)
    (dev : e.kind = .dev) (skip : "dev" ∈ omitted) : keepEdge owner omitted e = false := by
  simp [keepEdge,root,dev,skip]

theorem workspace_omitted_optional (owner : Node) (omitted : List String) (e : Edge)
    (member : owner.workspace = true) (opt : e.kind.isOptional = true) (skip : "optional" ∈ omitted) :
    keepEdge owner omitted e = false := by
  simp [keepEdge,member,opt,skip]

theorem internal_edge (owner : Node) (omitted : List String) (e : Edge) (ordinary : owner.isRoot = false)
    (dep : owner.workspace = false) : keepEdge owner omitted e = true := by
  simp [keepEdge,ordinary,dep]

theorem no_second_visit (g : View) (loc path : String) (rows : Rows) (fuel : Nat)
    (seen : rows.seen.contains loc = true) : visit g loc path rows fuel = .ok rows := by
  rw [visit,visitUsing.eq_def]
  simp [seen]
  rfl

theorem patched_key (g : View) (n : Node) (digest : ByteArray)
    (found : g.opts.patches.byLocation.contains n.location = true) :
    storageKey g n digest = identifier g n ++ "-" ++ token digest ++ "+patch" := by
  simp [storageKey,renderKey,found]

theorem seen_order (l : Layout) (key : String) (item : Item) (seen : l.rows.contains key.toLower = true) :
    (l.add key item).order = l.order := by
  simp [Layout.add,seen]

end Vnpm.Install.Isolated
