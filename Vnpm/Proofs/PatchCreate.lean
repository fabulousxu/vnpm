import Vnpm.Patch.Create

namespace Vnpm.Patch.Create

theorem excludes_metadata (a b : Files) (key : String) (mem : key ∈ paths a b) :
    key ≠ "package.json" ∧ key ≠ marker ∧ a[key]? ≠ b[key]? := by
  have eligible := (List.mem_filter.mp (List.mem_mergeSort.mp mem)).2
  simp [includePath] at eligible
  grind

theorem decoded (a b : Files) (out : Output a b) :
    ∃ files, parse out.diff = .ok files ∧ (paths a b).length = files.size ∧
      ∀ pair ∈ (paths a b).zip files.toList, replay a b pair.1 pair.2 = true := by
  have h := out.verified
  cases dec : parse out.diff with
  | error e => simp [valid,dec] at h
  | ok files =>
    refine ⟨files,rfl,?_⟩
    simpa [valid,dec] using h

theorem replayed (a b : Files) (key : String) (f : File) (ok : replay a b key f = true) :
    ∃ t, target f = .ok (some t) ∧ t.path.text = key ∧ update f t a[key]? = .ok b[key]? := by
  cases dest : target f with
  | error e => simp [replay,dest] at ok
  | ok option =>
    cases option with
    | none => simp [replay,dest] at ok
    | some t =>
      cases change : update f t a[key]? with
      | error e => simp [replay,dest,change] at ok
      | ok value =>
        simp [replay,dest,change] at ok
        exact ⟨t,rfl,ok.1,change.trans (congrArg Except.ok ok.2)⟩

end Vnpm.Patch.Create
