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
