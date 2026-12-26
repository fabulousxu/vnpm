import Vnpm.Install.BinLinks
import Vnpm.Proofs.Object

namespace Vnpm.Install.BinLinks

theorem ordered_eq_partitions (t : Graph.Tree) (nodes : List Graph.Node) :
    ordered t nodes =
      let (links, deps) := nodes.partition (·.isLink)
      deps.mergeSort (Resolver.before t) ++ links.mergeSort (Resolver.before t) := by
  unfold ordered
  cases nodes.partition (·.isLink)
  simp only [Resolver.orderNodes_eq_mergeSort]

theorem excludes_reserved (seen : Std.HashSet String) (rows : List Entry) (key : String)
    (reserved : seen.contains key = true) :
    key ∉ (choose seen rows).map Entry.destination := by
  induction rows generalizing seen with
  | nil => simp [choose]
  | cons e tail ih =>
    rw [choose]
    split
    · exact ih seen reserved
    · rename_i fresh
      simp only [List.map_cons, List.mem_cons, not_or]
      exact ⟨by rintro rfl; contradiction, ih _ (by simp [reserved])⟩

theorem unique (seen : Std.HashSet String) (rows : List Entry) :
    ((choose seen rows).map Entry.destination).Nodup := by
  induction rows generalizing seen with
  | nil => simp [choose]
  | cons e tail ih =>
    rw [choose]
    split
    · exact ih seen
    · rw [List.map_cons, List.nodup_cons]
      exact ⟨excludes_reserved _ _ _ (by simp), ih _⟩

theorem first_claim (e : Entry) (rows : List Entry) :
    (choose {} (e :: rows)).head? = some e := by simp [choose]

private theorem collect_acc (seen : Std.HashSet String) (rows front prior : List Owned) :
    collect seen (front ++ prior) rows =
      (prior.reverse ++ (collect seen front rows).1, (collect seen front rows).2) := by
  induction rows generalizing seen front with
  | nil => simp [collect]
  | cons row rest ih =>
    rw [collect, collect]
    split
    · exact ih seen front
    · exact ih _ (row :: front)

theorem claim_cons (seen : Std.HashSet String) (row : Owned) (rows : List Owned) :
    claim seen (row :: rows) =
      if seen.contains row.entry.destination then claim seen rows
      else
        let rest := claim (seen.insert row.entry.destination) rows
        (row :: rest.1,rest.2) := by
  unfold claim
  rw [collect]
  split
  · rfl
  · simpa using collect_acc (seen.insert row.entry.destination) rows [] [row]

/-- Forgetting the owner after selection gives the earlier executable
    specification, including its order and all destination conflicts. -/
theorem claim_entries (seen : Std.HashSet String) (rows : List Owned) :
    (claim seen rows).1.map Owned.entry = choose seen (rows.map Owned.entry) := by
  induction rows generalizing seen with
  | nil => rfl
  | cons row rest ih =>
    rw [claim_cons, List.map_cons, choose]
    split <;> simp [ih]

theorem batchPlan_entries (root : String) (t : Graph.Tree) (nodes : List Graph.Node) :
    (batchPlan root t nodes {}).1.map Owned.entry = plan root t nodes := by
  rw [batchPlan, claim_entries]
  simp [candidates, plan, List.map_flatMap, Function.comp_def]

/-- The second queue must resume the first queue's actual reservations.
    The combined winners retain their owners, not just the link text. -/
theorem claim_append (seen : Std.HashSet String) (a b : List Owned) :
    claim seen (a ++ b) =
      let first := claim seen a
      let second := claim first.2 b
      (first.1 ++ second.1,second.2) := by
  induction a generalizing seen with
  | nil => simp [claim, collect]
  | cons row rest ih =>
    rw [List.cons_append, claim_cons, claim_cons]
    split <;> simp [ih]

theorem unique_across_batches (seen : Std.HashSet String) (a b : List Owned) :
    let first := claim seen a
    let second := claim first.2 b
    (((first.1 ++ second.1).map Owned.entry).map Entry.destination).Nodup := by
  have bound := unique seen ((a ++ b).map Owned.entry)
  rw [← claim_entries, claim_append] at bound
  exact bound

theorem reserved_iff (seen : Std.HashSet String) (rows : List Owned) (dest : String) :
    (claim seen rows).2.contains dest = true ↔
      seen.contains dest = true ∨ ∃ row ∈ rows, row.entry.destination = dest := by
  induction rows generalizing seen with
  | nil => simp [claim,collect]
  | cons row rest ih =>
    rw [claim_cons]
    split
    · simp only [ih, List.mem_cons]
      grind
    · simp [ih]
      grind

theorem winning_owner (seen : Std.HashSet String) (front rest : List Owned) (row : Owned)
    (fresh : seen.contains row.entry.destination = false)
    (first : ∀ earlier ∈ front, earlier.entry.destination ≠ row.entry.destination) :
    ((claim seen (front ++ row :: rest)).1.drop (claim seen front).1.length).head? = some row := by
  have free : (claim seen front).2.contains row.entry.destination = false := by
    rw [← Bool.not_eq_true, reserved_iff]
    rintro (prior | ⟨earlier, mem, same⟩)
    · simp [fresh] at prior
    · exact first earlier mem same
  rw [claim_append]
  simp [claim_cons, free]

theorem safe_component (rel part : String) (valid : safe rel = true)
    (mem : part ∈ rel.splitOn "/") : part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  simp only [safe, Archive.safePath, Bool.and_eq_true, Bool.not_eq_true'] at valid
  have a := List.all_eq_true.mp valid.1.2 part mem
  have b := List.any_eq_false.mp valid.2 part mem
  simp [Archive.safePart] at a b
  grind

theorem ordinary_unchanged (data : ByteArray) (h : windows data = false) : repair data = data := by
  simp [repair, h]

theorem no_special_bits (old mask : Nat) : mode old mask < 512 := by
  simp only [mode]
  split <;> exact Nat.mod_lt _ (by decide)

open Graph

theorem fixBin_other (pkg : Json) {field : String} (h : field ≠ "bin") :
    (Package.Fix.fixBin pkg).get? field = pkg.get? field := by
  unfold Package.Fix.fixBin
  dsimp only
  split
  · exact Json.get_erase_other h pkg
  · exact Json.get_set_other h pkg _

theorem normalizeAt_other (nodes : Graph.Map Node) (q : Node) (loc : String)
    {field : String} (h : field ≠ "bin") :
    ((normalizeAt nodes q)[loc]?).map (·.pkg.get? field) =
      (nodes[loc]?).map (·.pkg.get? field) := by
  unfold normalizeAt
  split
  · rfl
  · rename_i n current
    split
    · by_cases atLoc : q.location = loc
      · subst loc
        simp [current,fixBin_other _ h]
      · simp [Std.HashMap.getElem?_insert,atLoc]
    · rfl

theorem normalize_other (t : Tree) (queue : List Node) (loc : String)
    {field : String} (h : field ≠ "bin") :
    ((normalize t queue).node? loc).map (·.pkg.get? field) =
      (t.node? loc).map (·.pkg.get? field) := by
  unfold Tree.node? normalize
  dsimp only
  induction queue generalizing t with
  | nil => rfl
  | cons x xs ih =>
    rw [List.foldl_cons]
    exact (ih {t with nodes := normalizeAt t.nodes x, appendState := none}).trans (normalizeAt_other t.nodes x loc h)

end Vnpm.Install.BinLinks
