import Vnpm.Commands.Completion
import Vnpm.Proofs.Command
import Vnpm.Proofs.Scalars
import Vnpm.Proofs.Utf16Prefix

namespace Vnpm.Completion

theorem filter_iff {item fragment : String} {values : List String} :
    item ∈ filter fragment values ↔ item ∈ values ∧ item.startsWith fragment := by
  simp [filter]

theorem command_source {fragment result : String} (h : result ∈ commands fragment) :
    result ∈ names ∨ result ∈ CLI.catalog.map CLI.Command.name := by
  simp only [commands] at h
  split at h
  · rename_i target heq
    have htarget : target ∈ ([target] : List String) := List.mem_singleton_self _
    rw [← heq] at htarget
    obtain ⟨raw, _, hr⟩ := List.mem_filterMap.mp (List.mem_eraseDups.mp htarget)
    obtain rfl := List.mem_singleton.mp h
    exact .inr (CLI.resolve_mem hr)
  · exact .inl (List.mem_filter.mp h).1

theorem installed_source (name : String) (locals globals : List String) (global : Bool) :
    name ∈ installed global locals globals ↔
    (if global then name ∈ globals else
      name ∈ locals ∨ ∃ n ∈ globals, n ++ " -g" = name) := by
  cases global <;> simp [installed]

theorem magnitude_exact (d : Decimal) :
    (magnitude d : Int) = (d.mantissa.natAbs : Int) / 10 ^ d.exponent := by
  rw [magnitude,Decimal.divide_exact]
  exact Int.toNat_of_nonneg (Int.ediv_nonneg (Int.natCast_nonneg _) (Int.le_of_lt (Int.pow_pos (by decide))))

theorem word_index_iff (d : Decimal) (i : Nat) :
    wordIndex? (some (.number d)) = some i ↔ d.mantissa = (i : Int) * 10 ^ d.exponent := by
  have scale : 0 < (10 : Int)^d.exponent := Int.pow_pos (by decide)
  have lt : Decimal.lt (.fromInt (magnitude d)) d = true ↔
      (magnitude d : Int) * 10 ^ d.exponent < d.mantissa := by
    change Decimal.fromInt _ < d ↔ _
    rw [Decimal.lt_exact]
    simp [Decimal.fromInt]
  simp only [wordIndex?,Bool.or_eq_true,decide_eq_true_eq,lt]
  constructor
  · intro h
    split at h
    · contradiction
    · rename_i valid
      obtain rfl := Option.some.inj h
      have pos : 0 ≤ d.mantissa := by omega
      have le : (magnitude d : Int) * 10 ^ d.exponent ≤ d.mantissa := by
        rw [magnitude_exact,Int.natAbs_of_nonneg pos]
        exact Int.ediv_mul_le _ (Int.ne_of_gt scale)
      omega
  · intro exactValue
    have pos : 0 ≤ d.mantissa := by
      rw [exactValue]
      exact Int.mul_nonneg (Int.natCast_nonneg _) (Int.le_of_lt scale)
    have atIndex : magnitude d = i := by
      have h := magnitude_exact d
      rw [Int.natAbs_of_nonneg pos,exactValue,Int.mul_ediv_cancel _ (Int.ne_of_gt scale)] at h
      omega
    rw [atIndex]
    split
    · omega
    · rfl

theorem slice_bound (count : Nat) (value : Option Config.Value) :
    sliceEnd count value ≤ count := by
  cases value with
  | none => exact Nat.zero_le _
  | some v =>
    cases v <;> simp only [sliceEnd] <;> try omega
    split <;> omega

theorem slice_negative (count : Nat) (d : Decimal) (back : d.mantissa < 0)
    (nonzero : magnitude d ≠ 0) :
    sliceEnd count (some (.number d)) = count - magnitude d := by
  simp [sliceEnd,back,nonzero]

theorem slice_zero (count : Nat) (d : Decimal) (zero : magnitude d = 0) :
    sliceEnd count (some (.number d)) = 0 := by
  simp [sliceEnd,zero]

theorem slice_index (count i : Nat) (value : Option Config.Value)
    (key : wordIndex? value = some i) : sliceEnd count value = min count i := by
  unfold wordIndex? at key
  split at key
  · rename_i d
    simp only [Bool.or_eq_true,decide_eq_true_eq] at key
    split at key
    · contradiction
    · rename_i valid
      have nonneg : ¬ d.mantissa < 0 := by omega
      simp [sliceEnd,nonneg,Option.some.inj key]
  · contradiction

theorem previous_index (words : List String) (i : Nat) (value : Option Config.Value)
    (key : wordIndex? value = some (i+1)) :
    previousWord (words.take (sliceEnd words.length value)) value = words[i]?.getD "" := by
  rw [slice_index _ _ _ key,previousWord,key,List.length_take]
  by_cases present : i < words.length
  · have a : min words.length (i+1) = i+1 := by omega
    have b : min (i+1) words.length = i+1 := by omega
    simp only [a,b,beq_self_eq_true,ite_true,List.getLast?_eq_getElem?,List.length_take,Nat.add_sub_cancel]
    rw [List.getElem?_take_of_lt (by omega)]
  · rw [List.getElem?_eq_none (by omega)]
    have ne : i+1 ≠ min words.length (i+1) := by omega
    simp [ne]

theorem previous_absent (words : List String) (value : Option Config.Value)
    (missing : wordIndex? value = none) : previousWord words value = "" := by
  simp [previousWord,missing]

theorem previous_zero (words : List String) (value : Option Config.Value)
    (key : wordIndex? value = some 0) :
    previousWord (words.take (sliceEnd words.length value)) value = "" := by
  rw [slice_index _ _ _ key]
  simp [previousWord,key]

/-- Longest prefix of the current word which ends at the cursor. -/
theorem firstMatch_spec (word text : List Nat) :
    firstMatch word text <+: word ∧ firstMatch word text <:+ text ∧
    ∀ part : List Nat, part <+: word → part <:+ text →
      part.length ≤ (firstMatch word text).length := by
  induction text with
  | nil => simp [firstMatch]
  | cons x xs ih =>
    rw [firstMatch]
    split
    · rename_i yes
      exact ⟨List.isPrefixOf_iff_prefix.mp yes, List.suffix_refl _,
        fun _ _ hs => hs.length_le⟩
    · rename_i no
      refine ⟨ih.1, List.suffix_cons_iff.mpr (.inr ih.2.1), ?_⟩
      intro part hp hs
      rcases List.suffix_cons_iff.mp hs with rfl | sub
      · exact (no (List.isPrefixOf_iff_prefix.mpr hp)).elim
      · exact ih.2.2 _ hp sub

theorem overlap_spec (word text : List Nat) :
    overlap word text <+: word ∧ overlap word text <:+ text ∧
    ∀ part : List Nat, part <+: word → part <:+ text →
      part.length ≤ (overlap word text).length := by
  have spec := firstMatch_spec word (text.drop (text.length - word.length))
  refine ⟨spec.1, spec.2.1.trans (List.drop_suffix _ _), ?_⟩
  intro part hp hs
  apply spec.2.2 part hp
  obtain ⟨pre, rfl⟩ := hs
  have le := hp.length_le
  have safe : (pre ++ part).length - word.length ≤ pre.length := by
    rw [List.length_append]
    omega
  rw [List.drop_append_of_le_length safe]
  exact ⟨_, rfl⟩

theorem trailingHigh_iff (units : List Nat) (n : Nat) :
    Utf16.trailingHigh? units = some n ↔ units.getLast? = some n ∧ 0xd800 ≤ n ∧ n < 0xdc00 := by
  simp [Utf16.trailingHigh?,Option.filter_eq_some_iff]

theorem suggestions_split (c : Cursor) (n : Nat) (splitPair : c.high? = some n)
    (item : String) (values : List String) :
    item ∈ c.suggestions values ↔ item ∈ values ∧
      partialUnits c.fragment n <+: Utf16.units item := by
  simp [Cursor.suggestions, splitPair, List.isPrefixOf_iff_prefix]

theorem suggestions_full (c : Cursor) (whole : c.high? = none)
    (item : String) (values : List String) :
    item ∈ c.suggestions values ↔ item ∈ values ∧ item.startsWith c.fragment := by
  rw [Cursor.suggestions,whole]
  exact filter_iff

theorem suggestions_subset (c : Cursor) (values : List String) :
    List.Sublist (c.suggestions values) values := by
  rw [Cursor.suggestions]
  split <;> apply List.filter_sublist

/-- Before shell quoting rules, the word projected to a Lean string and
the saved high surrogate recover exactly the selected code units. -/
theorem projected_overlap (word : String) (text : List Nat) :
    let part := overlap (Utf16.units word) text
    let fragment := Utf16.takeUnits word part.length
    (match Utf16.trailingHigh? part with
     | none => Utf16.units fragment
     | some n => partialUnits fragment n) = part := by
  intro part fragment
  have hp : part <+: Utf16.units word := (overlap_spec _ _).1
  split
  · rename_i whole
    exact Utf16.take_whole word part hp whole
  · rename_i n cut
    exact Utf16.take_split word part hp n cut

end Vnpm.Completion
