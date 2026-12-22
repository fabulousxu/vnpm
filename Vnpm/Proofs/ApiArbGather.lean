import Vnpm.Api.ArbGather

namespace Vnpm.Api.ArbGather

theorem grow_bounds (seen stop : Nat) (xs : List Nat) (ok : grow seen xs = some stop) :
    seen ≤ stop ∧ stop ≤ seen + xs.length := by
  induction xs generalizing seen with
  | nil => simp [grow] at ok; simp [ok]
  | cons n rest ih =>
    rw [grow] at ok
    split at ok
    · specialize ih _ ok
      simp only [List.length_cons]
      omega
    · contradiction

theorem grow_exact (seen stop : Nat) (xs : List Nat) (ok : grow seen xs = some stop)
    (id : Nat) (fresh : seen < id) : id ≤ stop ↔ id ∈ xs := by
  induction xs generalizing seen with
  | nil => simp [grow] at ok; simp [← ok, Nat.not_le.mpr fresh]
  | cons n rest ih =>
    rw [grow] at ok
    split at ok
    · rw [List.mem_cons]
      by_cases same : id = n
      · have bound := (grow_bounds _ _ _ ok).1
        exact iff_of_true (by omega) (.inl same)
      · rw [or_iff_right same]
        exact ih _ ok (by omega)
    · contradiction

theorem wave_members (seen : Nat) (xs next : List Nat) (ok : wave seen xs = some next)
    (id : Nat) : id ∈ next ↔ seen < id ∧ id ∈ xs := by
  obtain ⟨stop,h,eq⟩ := Option.bind_eq_some_iff.mp ok
  change some (List.range' (seen + 1) (stop - seen)) = some next at eq
  rw [← Option.some.inj eq, List.mem_range']
  simp only [Nat.one_mul]
  constructor
  · rintro ⟨i,bound,rfl⟩
    exact ⟨by omega, (grow_exact _ _ _ h _ (by omega)).mp (by omega)⟩
  · rintro ⟨fresh,input⟩
    have bound := (grow_exact _ _ _ h _ fresh).mpr input
    exact ⟨id - seen - 1, by omega, by omega⟩

theorem wave_nodup (seen : Nat) (xs next : List Nat) (ok : wave seen xs = some next) :
    next.Nodup := by
  obtain ⟨stop,_,eq⟩ := Option.bind_eq_some_iff.mp ok
  change some (List.range' (seen + 1) (stop - seen)) = some next at eq
  rw [← Option.some.inj eq]
  exact List.nodup_range'

theorem replay_members (live final : Members) (removed : List Removal)
    (ok : replay live removed = some final) (id : Nat) :
    id ∈ final ↔ id ∈ live ∧ id ∉ removed.map Prod.fst := by
  induction removed generalizing live with
  | nil => simp [replay] at ok; simp [ok]
  | cons p rest ih =>
    obtain ⟨a,b⟩ := p
    rw [replay] at ok
    split at ok
    · rw [ih _ ok]
      simp [Std.HashSet.mem_erase]
      grind
    · contradiction

/-- Any subset closed under every observed removal edge remains live.
    In particular a chain of newly exposed outside users cannot cause
    a member of a closed dependency cycle to be dropped. -/
theorem replay_closed (live final : Members) (removed : List Removal)
    (ok : replay live removed = some final) (keep : Nat → Prop)
    (within : ∀ id, keep id → id ∈ live)
    (closed : ∀ edge ∈ removed, keep edge.1 → keep edge.2) :
    ∀ id, keep id → id ∈ final := by
  induction removed generalizing live with
  | nil => simp [replay] at ok; exact ok ▸ within
  | cons p rest ih =>
    obtain ⟨a,b⟩ := p
    rw [replay] at ok
    split at ok
    · rename_i external
      refine ih _ ok ?_ (fun e h => closed e (List.mem_cons_of_mem _ h))
      intro id mem
      apply Std.HashSet.mem_erase.mpr
      refine ⟨?_,within id mem⟩
      have absent : b ∉ live := by
        simp only [Bool.and_eq_true] at external
        simpa using external.2
      have reject : ¬keep a := fun h =>
        absent (within _ (closed (a,b) (List.mem_cons_self ..) h))
      simp only [beq_eq_false_iff_ne]
      exact fun eq => reject (eq.symm ▸ mem)
    · contradiction

/-- The source of any removal was either outside from the start or
    was itself removed earlier. A later removal cannot serve as evidence. -/
theorem witness_order (live final : Members) (before after : List Removal) (dst src : Nat)
    (ok : replay live (before ++ (dst,src) :: after) = some final) :
    src ∉ live ∨ src ∈ before.map Prod.fst := by
  induction before generalizing live with
  | nil =>
    simp only [List.nil_append,replay] at ok
    split at ok
    · rename_i check
      simp only [Bool.and_eq_true] at check
      exact Or.inl (by simpa using check.2)
    · contradiction
  | cons p rest ih =>
    obtain ⟨a,b⟩ := p
    rw [List.cons_append,replay] at ok
    split at ok
    · have h := ih _ ok
      simp [Std.HashSet.mem_erase] at h ⊢
      grind
    · contradiction

theorem pruned (order out : List Nat) (removed : List Removal)
    (ok : prune order removed = some out) :
    ∃ live, replay (.ofList order) removed = some live ∧ out = order.filter live.contains := by
  obtain ⟨_,_,rest⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨live,done,eq⟩ := Option.bind_eq_some_iff.mp rest
  exact ⟨live,done,(Option.some.inj eq).symm⟩

theorem ordered (order out : List Nat) (removed : List Removal)
    (ok : prune order removed = some out) : out.Sublist order := by
  obtain ⟨_,_,rfl⟩ := pruned _ _ _ ok
  exact List.filter_sublist

theorem keeps_closed (order out : List Nat) (removed : List Removal)
    (ok : prune order removed = some out) (subset : List Nat)
    (within : subset ⊆ order) (closed : ∀ e ∈ removed, e.1 ∈ subset → e.2 ∈ subset) :
    subset ⊆ out := by
  obtain ⟨live,done,rfl⟩ := pruned _ _ _ ok
  have kept := replay_closed _ _ _ done (· ∈ subset) (fun id h => by
    simpa using (within h : id ∈ order)) closed
  intro id mem
  exact List.mem_filter.mpr ⟨within mem,Std.HashSet.contains_iff_mem.mpr (kept id mem)⟩

theorem strict_decrease (order out : List Nat) (first : Removal) (rest : List Removal)
    (ok : prune order (first :: rest) = some out) : out.length < order.length := by
  obtain ⟨live,done,rfl⟩ := pruned _ _ _ ok
  apply List.length_filter_lt_length_iff_exists.mpr
  obtain ⟨a,b⟩ := first
  have absent : a ∉ live := by simp [replay_members _ _ _ done]
  rw [replay] at done
  split at done
  · rename_i check
    simp only [Bool.and_eq_true] at check
    exact ⟨a,by simpa using check.1,by simpa using absent⟩
  · contradiction

theorem rescan_iff (order out : List Nat) (removed : List Removal)
    (ok : prune order removed = some out) :
    again order out = true ↔ out ≠ [] ∧ removed ≠ [] := by
  cases removed with
  | nil =>
    have all := keeps_closed _ _ _ ok order (by exact fun _ h => h) (by simp)
    have eq : out = order := by
      obtain ⟨live,_,rfl⟩ := pruned _ _ _ ok
      exact List.filter_eq_self.mpr fun x hx => (List.mem_filter.mp (all hx)).2
    simp [again,eq]
  | cons p rest => simp [again,strict_decrease _ _ _ _ ok]

end Vnpm.Api.ArbGather
