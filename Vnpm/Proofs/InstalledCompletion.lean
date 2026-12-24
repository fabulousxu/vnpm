import Vnpm.Commands.InstalledCompletion
import Vnpm.Proofs.Scalars
import Vnpm.Proofs.PackageOrder
import Vnpm.Proofs.Collate

namespace Vnpm.Completion.Deep

open Graph

theorem visible_number (bound : Decimal) (depth : Nat) :
    visible (.number bound) depth = true ↔
      ((depth : Int) - 1) * 10 ^ bound.exponent ≤ bound.mantissa := by
  have lt : Decimal.lt bound (.fromInt ((depth : Int) - 1)) = true ↔
      bound.mantissa < ((depth : Int) - 1) * 10 ^ bound.exponent := by
    change bound < Decimal.fromInt _ ↔ _
    rw [Decimal.lt_exact]
    simp [Decimal.fromInt]
  simp [visible,← Bool.not_eq_true,lt]

theorem visible_monotone (bound : Config.Value) {a b : Nat}
    (less : a ≤ b) (shown : visible bound b) : visible bound a := by
  cases bound <;> try exact shown
  case number n =>
    rw [visible_number] at shown ⊢
    exact Int.le_trans (Int.mul_le_mul_of_nonneg_right (by omega)
      (Int.le_of_lt (Int.pow_pos (by decide)))) shown
  all_goals
    simp [visible] at shown ⊢
    omega

theorem entry_iff (t : Tree) (bound : Config.Value) (n : Node) (e : Entry) :
    entry? t bound n = some e ↔ n.location ≠ "" ∧ visible bound (Resolver.depth t n) ∧
      e = ⟨Resolver.depth t n, n.name, Collate.key n.name⟩ := by
  rw [entry?]
  by_cases root : n.location = ""
  · simp [Node.isRoot,root]
  · by_cases seen : visible bound (Resolver.depth t n) = true
    · simp [Node.isRoot,root,seen]
      exact eq_comm
    · simp [Node.isRoot,root,seen]

theorem names_iff (t : Tree) (bound : Config.Value) (name : String) :
    name ∈ names t bound ↔ ∃ n ∈ t.all, n.location ≠ "" ∧
      visible bound (Resolver.depth t n) ∧ n.name = name := by
  simp only [names,entries,List.mem_map,List.mem_mergeSort,List.mem_filterMap,entry_iff]
  constructor
  · rintro ⟨_, ⟨n,hn,root,shown,rfl⟩,eq⟩
    exact ⟨n,hn,root,shown,eq⟩
  · rintro ⟨n,hn,root,shown,eq⟩
    exact ⟨_,⟨n,hn,root,shown,rfl⟩,eq⟩

theorem shallower_first (a b : Entry) (lt : a.depth < b.depth) :
    before a b = true ∧ before b a = false := by
  simp [before, Nat.ne_of_lt lt, (Nat.ne_of_lt lt).symm, lt, Nat.not_lt_of_le (Nat.le_of_lt lt)]

theorem global_iff (fragment name : String) (globals locals : List String) :
    name ∈ combine true fragment globals locals ↔ name ∈ globals := by
  simp [combine]

theorem local_iff (name : String) (globals locals : List String) :
    name ∈ combine false "" globals locals ↔
      (∃ g ∈ globals, g ++ ",-g" = name) ∨ name ∈ locals := by
  simp [combine]

theorem array_prefix (fragment g : String) (gs locals : List String) (typed : fragment ≠ "") :
    combine false fragment (g :: gs) locals = [] := by
  simp [combine,typed]

theorem mixed_count (globals locals : List String) :
    (combine false "" globals locals).length = globals.length + locals.eraseDups.length := by
  simp [combine]

theorem names_nodup (globals locals : List String) (fragment : String) :
    (combine true fragment globals locals).Nodup ∧ (combine false fragment [] locals).Nodup := by
  have loop (xs seen : List String) (distinct : seen.Nodup) :
      (List.eraseDupsBy.loop (· == ·) xs seen).Nodup := by
    induction xs generalizing seen with
    | nil => exact (List.reverse_perm seen).nodup_iff.mpr distinct
    | cons x xs ih =>
      rw [List.eraseDupsBy.loop]
      split
      · exact ih _ distinct
      · rename_i absent
        apply ih
        rw [List.nodup_cons]
        simp at absent
        exact ⟨fun member => absent x member rfl, distinct⟩
  have unique (xs : List String) : xs.eraseDups.Nodup := loop xs [] (by simp)
  simp [combine,unique]

theorem shallower_trans (a b c : Entry)
    (ab : shallower a b = true) (bc : shallower b c = true) :
    shallower a c = true := by
  simp [shallower] at *
  exact Nat.le_trans ab bc

theorem shallower_total (a b : Entry) : (shallower a b || shallower b a) = true := by
  simp [shallower]
  omega

theorem ranked_iff (items result : List Entry) (reply : Json) :
    ranked items reply = some result ↔ ∃ ordered,
      Archive.PackageOrder.applyReply .workspace items reply = some ordered ∧
      result = ordered.mergeSort shallower := by
  cases h : Archive.PackageOrder.applyReply .workspace items reply <;> simp [ranked, h, eq_comm]

theorem ranked_perm {items result : List Entry} {reply : Json}
    (accepted : ranked items reply = some result) : result.Perm items := by
  obtain ⟨ordered,ok,rfl⟩ := (ranked_iff _ _ _).mp accepted
  exact (List.mergeSort_perm ordered shallower).trans
    (Archive.PackageOrder.reply_perm .workspace items ordered reply ok)

theorem ranked_depth {items result : List Entry} {reply : Json}
    (accepted : ranked items reply = some result) :
    result.Pairwise (fun a b => a.depth ≤ b.depth) := by
  obtain ⟨ordered,_,rfl⟩ := (ranked_iff _ _ _).mp accepted
  simpa only [shallower, decide_eq_true_eq] using
    (List.pairwise_mergeSort (le := shallower) shallower_trans shallower_total ordered)

theorem ranked_stable {items ordered result : List Entry} {reply : Json} {a b : Entry}
    (order : Archive.PackageOrder.applyReply .workspace items reply = some ordered)
    (accepted : ranked items reply = some result) (same : a.depth = b.depth)
    (prior : [a,b].Sublist ordered) : [a,b].Sublist result := by
  obtain ⟨out,ok,rfl⟩ := (ranked_iff _ _ _).mp accepted
  have eq := Option.some.inj (ok.symm.trans order)
  subst out
  exact List.pair_sublist_mergeSort (le := shallower) shallower_trans shallower_total
    (by simp [shallower,same]) prior

theorem ranked_names {t : Tree} {bound : Config.Value} {result : List Entry} {reply : Json}
    (accepted : ranked (entries t bound) reply = some result) :
    (result.map Entry.name).Perm (names t bound) :=
  ((ranked_perm accepted).trans (List.mergeSort_perm _ before).symm).map Entry.name

theorem ranked_count {items result : List Entry} {rows : List Json}
    (accepted : ranked items (.arr rows) = some result) : rows.length = items.length := by
  obtain ⟨ordered,ok,_⟩ := (ranked_iff _ _ _).mp accepted
  exact Archive.PackageOrder.reply_count .workspace items ordered rows ok

theorem before_iff (a b : Entry) :
    before a b = true ↔ a.depth ≤ b.depth ∧
      (a.depth = b.depth → Collate.le a.key b.key = true) := by
  by_cases eq : a.depth = b.depth
  · simp [before,eq]
  · simp [before,eq]
    omega

theorem before_trans (a b c : Entry) (ab : before a b = true) (bc : before b c = true) :
    before a c = true := by
  obtain ⟨d,u⟩ := (before_iff _ _).mp ab
  obtain ⟨e,v⟩ := (before_iff _ _).mp bc
  refine (before_iff _ _).mpr ⟨Nat.le_trans d e, fun h => ?_⟩
  exact Collate.le_trans _ _ _ (u (by omega)) (v (by omega))

theorem before_total (a b : Entry) : (before a b || before b a) = true := by
  by_cases eq : a.depth = b.depth
  · simpa [before, eq] using Collate.le_total a.key b.key
  · simp [before, eq, Ne.symm eq]
    omega

theorem entries_ordered (t : Tree) (bound : Config.Value) :
    ((entries t bound).mergeSort before).Pairwise fun a b =>
      a.depth ≤ b.depth ∧ (a.depth = b.depth → Collate.le (Collate.key a.name) (Collate.key b.name)) := by
  have valid (e : Entry) (mem : e ∈ (entries t bound).mergeSort before) :
      Collate.key e.name = e.key := by
    obtain ⟨n,_,ok⟩ := List.mem_filterMap.mp (List.mem_mergeSort.mp mem)
    rw [((entry_iff _ _ _ _).mp ok).2.2]
  have order := List.pairwise_mergeSort (le := before) before_trans before_total (entries t bound)
  apply List.Pairwise.imp_of_mem _ order
  intro a b ha hb h
  rw [valid a ha, valid b hb]
  exact (before_iff a b).mp h

theorem entries_stable {items : List Entry} {a b : Entry} (level : a.depth = b.depth)
    (same : a.key = b.key) (prior : [a,b].Sublist items) :
    [a,b].Sublist (items.mergeSort before) :=
  List.pair_sublist_mergeSort (le := before) before_trans before_total
    (by simp [before,level,same,Collate.le_refl]) prior

end Vnpm.Completion.Deep
