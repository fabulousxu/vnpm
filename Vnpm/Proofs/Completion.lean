import Vnpm.Commands.Completion
import Vnpm.Proofs.Command
import Vnpm.Proofs.Scalars
import Vnpm.Proofs.Utf16Prefix
import Vnpm.Proofs.Kmp

namespace Vnpm.Completion

theorem offline_lookup (view : Bool) (v : Config.Value) :
    lookupOption view "offline" v = true ↔ v = .flag true := by
  cases view <;> simp [lookupOption]

theorem source_lookup (view : Bool) (key : String) (v : Config.Value)
    (source : key ∈ ["allow-directory","allow-file","allow-remote","allow-git","ignore-scripts"]) :
    lookupOption view key v = view := by
  simp at source
  rcases source with rfl | rfl | rfl | rfl | rfl <;> simp [lookupOption]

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

theorem longest_eq_firstMatch (word text : List Nat) :
    Kmp.longest word text = firstMatch word text := by
  obtain ⟨hp, hs, biggest⟩ := firstMatch_spec word text
  exact Kmp.unique hp hs biggest

theorem overlap_eq_firstMatch (word text : List Nat) :
    overlap word text = firstMatch word (text.drop (text.length - word.length)) := by
  let part := text.drop (text.length - word.length)
  unfold overlap
  dsimp only
  split
  · rfl
  · change (if part.isPrefixOf word then part else Kmp.longest word part) = firstMatch word part
    split
    · rename_i yes
      cases eq : part with
      | nil => rfl
      | cons x xs =>
        rw [eq] at yes
        rw [firstMatch, ite_eq_left yes]
    · exact longest_eq_firstMatch word part

/-- Exact input to the KMP branch. The count excludes the initial prefix
    test, UTF-16 conversion, list traversal and output projection. -/
theorem overlap_lookups (head : Nat) (rest text : List Nat)
    (long : 32 < (head :: rest).length)
    (miss : (text.drop (text.length - (head :: rest).length)).isPrefixOf (head :: rest) = false) :
    ∃ pre search,
      Kmp.Work head rest (text.drop (text.length - (head :: rest).length)) pre search ∧
      pre + search + (overlap (head :: rest) text).length ≤ 4 * rest.length + 2 := by
  obtain ⟨pre, search, run⟩ :=
    Kmp.work_exists head rest (text.drop (text.length - (head :: rest).length))
  refine ⟨pre, search, run, ?_⟩
  have bound := Kmp.work_bound run
  simp only [overlap, Nat.not_le_of_lt long, miss, Bool.false_eq_true, ↓reduceIte]
  rw [List.length_drop] at bound
  have size := List.length_cons (a := head) (as := rest)
  omega

theorem overlap_spec (word text : List Nat) :
    overlap word text <+: word ∧ overlap word text <:+ text ∧
    ∀ part : List Nat, part <+: word → part <:+ text →
      part.length ≤ (overlap word text).length := by
  rw [overlap_eq_firstMatch]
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

theorem folder_web (word : String) (web : word.startsWith "http://" ∨ word.startsWith "https://") :
    folder? word = none := by
  simp only [folder?,Bool.or_eq_true,web,ite_true]

theorem folder_split (word : String) (q : FolderQuery) (found : folder? word = some q) :
    ∃ base rest, (word.splitOn "/").reverse = q.leaf :: base :: rest ∧
      q.dir = (if (String.intercalate "/" (base :: rest).reverse).isEmpty then "/"
        else String.intercalate "/" (base :: rest).reverse) := by
  unfold folder? at found
  split at found
  · contradiction
  · split at found
    · rename_i leaf base rest shape
      obtain rfl := Option.some.inj found
      exact ⟨base,rest,shape,rfl⟩
    · contradiction

theorem siblings_subset (q : FolderQuery) (cursor : Cursor) (entries : List String) :
    List.Sublist (q.siblings cursor entries) entries :=
  suggestions_subset _ _

theorem siblings_full (q : FolderQuery) (cursor : Cursor) (whole : cursor.high? = none)
    (entries : List String) (name : String) :
    name ∈ q.siblings cursor entries ↔ name ∈ entries ∧ name.startsWith q.leaf :=
  suggestions_full { cursor with fragment := q.leaf } whole _ _

theorem is_package_iff (entries : List String) :
    isPackage entries = true ↔ "package.json" ∈ entries := by
  simp [isPackage]

theorem unique_folder_iff (path : String) (paths : List String) :
    path ∈ uniqueFolder paths ↔ paths = [path] := by
  cases paths with
  | nil => simp [uniqueFolder]
  | cons x xs => cases xs <;> simp [uniqueFolder,eq_comm]

theorem link_names_iff (name : String) (entries : List String) :
    name ∈ linkNames entries ↔ name ∈ entries ∧
      ¬ name.startsWith "." ∧ ¬ name.startsWith "_" ∧ ¬ name.startsWith "-" := by
  simp [linkNames,and_assoc]

theorem link_names_order (entries : List String) :
    List.Sublist (linkNames entries) entries := List.filter_sublist

theorem multiline_iff (word : String) :
    multiline word = true ↔ ∃ c ∈ word.toList, c = '\n' ∨ c = '\r' ∨ c = '\u2028' ∨ c = '\u2029' := by
  simp [multiline]

theorem option_key_first (opts : List CLI.OptionDoc) (key : String) (d : CLI.OptionDoc)
    (direct : opts.find? (·.key == key) = some d) :
    option? opts key = some d := by
  simp [option?,direct]

theorem option_fallback (opts : List CLI.OptionDoc) (key : String)
    (missing : opts.find? (·.key == key) = none) :
    option? opts key = opts.find? (·.aliases.contains key) := by
  simp [option?,missing]

theorem option_barrier (cursor : Cursor) (defs : Option (List CLI.OptionDoc))
    (barrier : "--" ∈ cursor.prior) : optionSource cursor defs = none := by
  simp [optionSource,barrier]

theorem option_bad_current (cursor : Cursor) (defs : Option (List CLI.OptionDoc))
    (active : "--" ∉ cursor.prior) (dash : cursor.word.startsWith "-")
    (bad : multiline cursor.word) :
    optionSource cursor defs = some (.error "Cannot read properties of null (reading '1')") := by
  simp only [optionSource, List.contains_iff_mem, active, dash, bad, ite_false, ite_true]
  rfl

theorem option_bad_previous (cursor : Cursor) (defs : Option (List CLI.OptionDoc))
    (active : "--" ∉ cursor.prior) (plain : cursor.word.startsWith "-" = false)
    (dash : (previousWord cursor.prior cursor.index).startsWith "-")
    (bad : multiline (previousWord cursor.prior cursor.index)) :
    optionSource cursor defs = some (.error "Cannot read properties of null (reading '2')") := by
  simp only [optionSource,List.contains_iff_mem,active,plain,Bool.false_eq_true,dash,bad,ite_true,ite_false]
  rfl

theorem option_current (cursor : Cursor) (opts : List CLI.OptionDoc)
    (active : "--" ∉ cursor.prior) (dash : cursor.word.startsWith "-")
    (good : multiline cursor.word = false) :
    optionSource cursor (some opts) = some (.ready (flags opts cursor.word)) := by
  simp only [optionSource,List.contains_iff_mem,active,dash,good,Bool.false_eq_true,ite_true,ite_false]
  rfl

end Vnpm.Completion
