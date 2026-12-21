import Vnpm.Proofs.ArboristRejection

namespace Vnpm.Install.Retention

open Graph

variable {t : Tree} {prior drop : Locations} {loc : String}

theorem drop_member (ok : dropOnError t prior loc = some drop)
    (x : String) (mem : x ∈ drop.toList) :
    (t.flagsAt x).optional = true ∧ ∃ n, t.node? x = some n ∧
      Materialize.writable n = true ∧ n.workspace = false ∧ n.isRoot = false ∧ n.location = x := by
  simp [dropOnError,guard,Option.bind_eq_some_iff] at ok
  have all := ok.2.2.2
  rw [← Std.HashSet.all_toList] at all
  have item := List.all_eq_true.mp all x mem
  simpa [disposable, Option.any_eq_true,and_assoc] using item

theorem drop_no_root (ok : dropOnError t prior loc = some drop) : "" ∉ drop.toList := by
  intro hasRoot
  obtain ⟨_,n,_,_,_,root,path⟩ := drop_member ok "" hasRoot
  simp [Node.isRoot,path] at root

theorem root_fatal (t : Tree) (prior : Locations) : dropOnError t prior "" = none := by
  cases h : dropOnError t prior "" with
  | none => rfl
  | some drop =>
    have mem := (drop_checked _ _ _ _ h).1
    exact False.elim (drop_no_root h (by simpa using mem))

theorem never_misindexed (n : Node) (found : t.node? loc = some n) (other : n.location ≠ loc) :
    dropOnError t prior loc = none := by
  simp [dropOnError,disposable,found,other,guard]

variable {n : Node}

theorem retirement (mem : n ∈ roots t drop) :
    drop.contains n.location = true ∧ Materialize.writable n = true ∧
    n.workspace = false ∧ n.location ≠ "" ∧
    ∃ owner, n.parent = some owner ∧ n.location = Location.dependency owner n.name ∧
      drop.contains owner = false := by
  simp [roots, and_assoc] at mem
  obtain ⟨_,member,safe,workspace,root,parent⟩ := mem
  refine ⟨by simpa using member,safe,workspace,by simpa [Node.isRoot] using root,?_⟩
  simp [Materialize.writable, Option.any_eq_true, and_assoc] at safe
  obtain ⟨⟨owner,src,path⟩,_⟩ := safe
  exact ⟨owner,src,path,by simpa [src] using parent⟩

theorem protected_component (mem : n ∈ roots t drop) (part : String)
    (component : part ∈ n.location.splitOn "/") :
    part ≠ "" ∧ part ≠ "." ∧ part ≠ ".." ∧ part.toLower ≠ ".git" ∧
    part.contains '\\' = false ∧ part.contains '\x00' = false := by
  have valid := (retirement mem).2.1
  simp only [Materialize.writable,Archive.safePath,Bool.and_eq_true] at valid
  have safe := List.all_eq_true.mp valid.1.1.2.2 _ component
  have nongit := valid.2
  simp [Archive.safePart] at safe
  simp at nongit
  specialize nongit part component
  simp
  grind

theorem drop_protected (error : CLI.Result) (signal : Option CLI.Result) (optional : Bool)
    (omitted : Runtime.BuildScripts.disposition t prior loc optional error signal = .omitBranch drop)
    (key : String) (inside : key ∈ drop.toList) :
    key ≠ "" ∧ ∃ p, t.node? key = some p ∧ p.location = key ∧
      p.workspace = false ∧ Materialize.writable p = true := by
  obtain ⟨_,ok,_⟩ := (Runtime.BuildScripts.omission_iff ..).mp omitted
  obtain ⟨_,p,found,slot,workspace,_,path⟩ := drop_member ok key inside
  refine ⟨?_, p, found, path, workspace, slot⟩
  rintro rfl
  exact drop_no_root ok inside

end Vnpm.Install.Retention
