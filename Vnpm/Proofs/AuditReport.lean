import Vnpm.CLI.AuditReport

namespace Vnpm.Audit

theorem Severity.roundtrip (s : Severity) : Severity.parse s.text = some s := by cases s <;> rfl

theorem Severity.rank_bounded (s : Severity) : s.rank ≤ 4 := by cases s <;> decide

theorem Severity.max_rank (a b : Severity) :
    (a.highest b).rank = max a.rank b.rank := by
  unfold Severity.highest
  split <;> omega

namespace Report

theorem preserves (items : List Finding) : (ordered items).Perm items := by
  unfold ordered
  rw [List.partition_eq_filter_filter]
  dsimp only
  apply List.Perm.trans _ (List.filter_append_perm (fun f => (Json.index? f.name).isSome) items)
  apply List.Perm.append (List.mergeSort_perm ..)
  unfold Collate.sortBy
  apply List.Perm.trans (List.Perm.map _ (List.mergeSort_perm _ _))
  simp [Function.comp_def]

theorem counted (tree : Graph.Tree) (items : List Finding) (s : Severity) :
    (fromTree tree items).count s = items.countP (·.severity == s) :=
  (preserves items).countP_eq _

theorem partition (r : Report) :
    r.count .info + r.count .low + r.count .moderate + r.count .high + r.count .critical =
      r.findings.length := by
  obtain ⟨items,flags⟩ := r
  simp only [count]
  induction items with
  | nil => rfl
  | cons f xs ih =>
    simp only [List.countP_cons,List.length_cons]
    cases f.severity <;> simp (config := {decide := true}) <;> omega

theorem threshold {r : Report} {level : String} :
    r.exitCode level = 1 ↔ ∃ item ∈ r.findings, Severity.threshold level ≤ item.severity.rank := by
  simp [exitCode,fails,List.any_eq_true]

theorem zero {r : Report} {level : String} :
    r.exitCode level = 0 ↔ ∀ item ∈ r.findings, item.severity.rank < Severity.threshold level := by
  simp [exitCode,fails,List.any_eq_true]

theorem disabled (r : Report) : r.exitCode "none" = 0 := by
  apply zero.mpr
  intro item _
  exact Nat.lt_succ_of_le item.severity.rank_bounded

theorem empty (level : String) (flags : List Graph.Flags) : (Report.mk [] flags).exitCode level = 0 := by
  simp [zero]

theorem monotone {r : Report} {a b : String} (lower : Severity.threshold a ≤ Severity.threshold b)
    (h : r.exitCode b = 1) : r.exitCode a = 1 := by
  obtain ⟨f,member,rank⟩ := threshold.mp h
  exact threshold.mpr ⟨f,member,Nat.le_trans lower rank⟩

theorem reported (tree : Graph.Tree) (items : List Finding) (level : String) :
    (fromTree tree items).exitCode level = 1 ↔
      ∃ item ∈ items, Severity.threshold level ≤ item.severity.rank := by
  simp only [threshold,fromTree,(preserves items).mem_iff]

end Report
end Vnpm.Audit
