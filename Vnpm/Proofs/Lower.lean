import Vnpm.Data.Lower

namespace Vnpm.JS.Lower

theorem search_hit (rows : Array Interval) (n lo hi : Nat) (r : Interval)
    (h : search rows n lo hi = some r) :
    ∃ i, lo ≤ i ∧ i < hi ∧ rows[i]? = some r ∧ r.first ≤ n ∧ n ≤ r.last := by
  fun_induction search rows n lo hi <;> try contradiction
  all_goals grind

def Ordered (rows : Array Interval) : Prop :=
  (∀ (i : Nat) (a : Interval), rows[i]? = some a → a.first ≤ a.last) ∧
  ∀ (i j : Nat) (a b : Interval), i < j → rows[i]? = some a → rows[j]? = some b → a.last < b.first

theorem search_complete (rows : Array Interval) (n lo hi i : Nat) (r : Interval)
    (ordered : Ordered rows) (low : lo ≤ i) (high : i < hi) (bound : hi ≤ rows.size)
    (row : rows[i]? = some r) (a : r.first ≤ n) (b : n ≤ r.last) :
    search rows n lo hi = some r := by
  have compare (m : Nat) (s : Interval) (hit : rows[m]? = some s) :
      (m < i → s.last < n) ∧ (i < m → n < s.first) ∧ (i = m → s = r) := by
    refine ⟨fun h => Nat.lt_of_lt_of_le (ordered.2 _ _ _ _ h hit row) a,
      fun h => Nat.lt_of_le_of_lt b (ordered.2 _ _ _ _ h row hit), ?_⟩
    rintro rfl
    exact Option.some.inj (hit.symm.trans row)
  fun_induction search rows n lo hi
  · rename_i lo hi h m out
    have := Array.getElem?_eq_none_iff.mp out
    omega
  · rename_i lo hi h m s hit before ih
    have valid := ordered.1 m s hit
    have := compare m s hit
    apply ih low _ (by omega)
    by_cases eq : i = m
    · have := this.2.2 eq
      subst s
      omega
    omega
  · rename_i lo hi h m s hit _ after ih
    have valid := ordered.1 m s hit
    have := compare m s hit
    apply ih _ high bound
    by_cases eq : i = m
    · have := this.2.2 eq
      subst s
      omega
    omega
  · rename_i lo hi h m s hit _ _
    have valid := ordered.1 m s hit
    have := compare m s hit
    rw [this.2.2 (by omega)]
  · omega

def valid : Nat → List Interval → Bool
  | _, [] => true
  | lo, r :: rs => lo ≤ r.first && r.first ≤ r.last && valid (r.last + 1) rs

theorem bounds {lo : Nat} {rows : List Interval} (checked : valid lo rows)
    {i : Nat} {r : Interval} (h : rows[i]? = some r) :
    lo ≤ r.first ∧ r.first ≤ r.last := by
  induction rows generalizing lo i with
  | nil => simp at h
  | cons a rest ih =>
    simp only [valid,Bool.and_eq_true,decide_eq_true_eq] at checked
    cases i with
    | zero => simp at h; subst r; exact checked.1
    | succ i =>
      have := ih checked.2 (i := i) (by simpa using h : rest[i]? = some r)
      omega

theorem apart {lo : Nat} {rows : List Interval} (checked : valid lo rows)
    {i j : Nat} {a b : Interval} (lt : i < j) (l : rows[i]? = some a) (r : rows[j]? = some b) :
    a.last < b.first := by
  induction rows generalizing lo i j with
  | nil => simp at l
  | cons x xs ih =>
    simp only [valid,Bool.and_eq_true] at checked
    cases j with
    | zero => omega
    | succ j =>
      have right : xs[j]? = some b := by simpa using r
      cases i with
      | zero =>
        simp at l
        subst a
        exact (bounds checked.2 right).1
      | succ i => exact ih checked.2 (Nat.lt_of_succ_lt_succ lt) (by simpa using l) right

theorem checked_ordered (rows : Array Interval) (ok : valid 0 rows.toList) : Ordered rows := by
  constructor
  · intro i r h
    exact (bounds ok (i := i) (by simpa using h : rows.toList[i]? = some r)).2
  · intro i j a b lt h k
    exact apart ok lt (by simpa using h) (by simpa using k)

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem mapping_ordered : Ordered mapping := by
  apply checked_ordered
  decide +kernel

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem context_ordered : Ordered context := by
  apply checked_ordered
  decide +kernel

theorem find_iff (rows : Array Interval) (sorted : Ordered rows) (n : Nat) (r : Interval) :
    find rows n = some r ↔
      ∃ i : Nat, rows[i]? = some r ∧ r.first ≤ n ∧ n ≤ r.last := by
  constructor
  · intro h
    obtain ⟨i,_,_,hit,span⟩ := search_hit _ _ _ _ _ h
    exact ⟨i,hit,span⟩
  · rintro ⟨i,hit,a,b⟩
    exact search_complete _ _ _ _ _ _ sorted (Nat.zero_le _) (Array.getElem?_eq_some_iff.mp hit).choose
      (Nat.le_refl _) hit a b

theorem following_iff (xs : List Char) :
    following xs = true ↔
      ∃ c, (xs.dropWhile fun d => classify d == .skip).head? = some c ∧ classify c = .cased := by
  induction xs with
  | nil => simp [following]
  | cons c cs ih => cases h : classify c <;> simp [following,h,ih]

theorem state_cons (c : Char) (left : List Char) :
    next (following left) c = following (c :: left) := by
  cases h : classify c <;> simp [following,h,next]

theorem loop_prefix (xs : List Char) (previous : Bool) (out : List Char) :
    loop previous out xs = out.reverse ++ loop previous [] xs := by
  induction xs generalizing previous out with
  | nil => simp [loop]
  | cons c cs ih =>
    rw [loop,loop,ih,ih (next previous c) ((one previous c cs).reverseAux [])]
    simp [List.reverseAux_eq]

theorem loop_cons (previous : Bool) (c : Char) (cs : List Char) :
    loop previous [] (c::cs) = one previous c cs ++ loop (next previous c) [] cs := by
  rw [loop,loop_prefix]
  simp [List.reverseAux_eq]

theorem width (previous : Bool) (c : Char) (cs : List Char) :
    (one previous c cs).length = 1 + (if c == 'İ' then 1 else 0) := by
  unfold one
  split <;> simp_all
  split <;> rfl

theorem drop_converted (front tail history : List Char) :
    (loop (following history) [] (front ++ tail)).drop (front.length + front.count 'İ') =
      loop (following (front.reverse ++ history)) [] tail := by
  induction front generalizing history with
  | nil => simp
  | cons c cs ih =>
    rw [List.cons_append,loop_cons]
    have size : (c :: cs).length + (c :: cs).count 'İ' =
        (one (following history) c (cs ++ tail)).length + (cs.length + cs.count 'İ') := by
      rw [width,List.length_cons,List.count_cons]
      omega
    rw [size,← List.drop_drop,List.drop_left,state_cons,ih]
    simp

theorem bytes_ge_length (xs : List Char) : xs.length ≤ (String.ofList xs).utf8ByteSize := by
  induction xs with
  | nil => simp
  | cons c cs ih =>
    have := c.utf8Size_pos
    rw [String.ofList_cons,String.utf8ByteSize_append,String.utf8ByteSize_singleton,List.length_cons]
    omega

theorem drop_at (front rest : List Char) (c : Char) (wide : 1 < c.utf8Size) :
    (lower (String.ofList (front ++ c :: rest))).toList.drop (front.length + front.count 'İ') =
      one (following front.reverse) c rest ++ loop (next (following front.reverse) c) [] rest := by
  have diff : (String.ofList (front ++ c :: rest)).utf8ByteSize ≠
      (String.ofList (front ++ c :: rest)).length := by
    have := bytes_ge_length front
    have := bytes_ge_length rest
    rw [String.length_ofList,List.length_append,List.length_cons,String.ofList_append,String.ofList_cons]
    rw [String.utf8ByteSize_append,String.utf8ByteSize_append,String.utf8ByteSize_singleton]
    omega
  simp only [lower,beq_eq_false_iff_ne.mpr diff,Bool.false_eq_true,↓reduceIte,String.toList_ofList]
  simpa [following,loop_cons] using drop_converted front (c::rest) []

set_option maxRecDepth 8192 in
theorem sigma_default : simple 'Σ' = 'σ' := by decide +kernel

theorem sigma_at (front rest : List Char) :
    (lower (String.ofList (front ++ 'Σ' :: rest))).toList[front.length + front.count 'İ']? =
      some (if following front.reverse && !following rest then 'ς' else 'σ') := by
  rw [← List.head?_drop,drop_at _ _ _ (by decide)]
  simp [one,sigma_default]
  split <;> simp

theorem dotted_i_at (front rest : List Char) :
    ((lower (String.ofList (front ++ 'İ' :: rest))).toList.drop
      (front.length + front.count 'İ')).take 2 = ['i',Char.ofNat 0x0307] := by
  rw [drop_at _ _ _ (by decide)]
  simp [one]

end Vnpm.JS.Lower
