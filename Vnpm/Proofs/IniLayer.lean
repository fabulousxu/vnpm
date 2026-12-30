import Vnpm.Commands.Config
import Vnpm.Proofs.Validation
import Vnpm.Proofs.Display
import Vnpm.Proofs.Export
import Vnpm.Proofs.Binary64

namespace Vnpm.Config

theorem Value.json_ofJson (value : Json) : (Value.ofJson value).json = value := by
  cases value <;> simp [Value.ofJson, Value.json, Value.array, Value.jsonItems, Function.comp_def]

@[simp] theorem Value.slot_json (v : Value) : v.slot.getD .null = v.json := by
  cases v <;> simp [slot, json]

theorem Value.ofJson_injective {a b : Json} (same : Value.ofJson a = Value.ofJson b) : a = b := by
  simpa [json_ofJson] using congrArg Value.json same

theorem Value.elements_json (xs : List Json) :
    ((Value.array xs).values.map Value.json) = xs := by
  simp [Value.array, Value.ofSlot, Value.values, Function.comp_def, Value.json_ofJson]

theorem Value.present_iff (xs : List ArrayItem) (v : Value) :
    v ∈ Value.presentItems xs ↔
      ∃ item ∈ xs, item ≠ .hole ∧ Value.ofItem item = v := by
  simp only [presentItems,List.mem_filterMap]
  apply exists_congr
  intro item
  cases item <;> simp

theorem Value.present_hole (left right : List ArrayItem) :
    Value.presentItems (left ++ .hole :: right) = Value.presentItems (left ++ right) := by
  simp [presentItems]

theorem Value.toItem_slot (v : Value) : v.toItem.slot = v.slot := by
  cases v <;> simp [toItem,slot,json,jsonItems,ArrayItem.slot,Function.comp_def]
  rename_i mark xs
  cases mark <;> simp [ArrayItem.slot]

theorem Value.fromValues_slots (values : List Value) :
    (Value.fromValues values).slots? = some (values.map Value.slot) := by
  unfold fromValues
  split <;> simp [slots?,Function.comp_def,toItem_slot]

theorem Value.fromValues_section (values : List Value) (fields : Json.Fields)
    (seen : Value.record true fields ∈ values) :
    (Value.fromValues values).noPrimitive = true ∧
      Value.record true fields ∈ (Value.fromValues values).values := by
  unfold fromValues
  split
  case isFalse missing => exact False.elim (missing (List.any_eq_true.mpr ⟨_,seen,rfl⟩))
  simp only [Value.values,noPrimitive]
  have member : ArrayItem.section fields ∈ values.map Value.toItem :=
    List.mem_map.mpr ⟨_,seen,rfl⟩
  exact ⟨List.any_eq_true.mpr ⟨_,member,by simp [ArrayItem.hasSection]⟩,List.mem_map.mpr ⟨_,member,rfl⟩⟩

namespace Ini

section
set_option exponentiation.threshold 2048
set_option maxRecDepth 4096

/-- A bounded exponent still places every nonzero integral coefficient
    beyond the largest finite binary64 number. Prove this from the
    rounding bin, independently of the fast decimal digit-count branch. -/
theorem huge_integer (n : Nat) (huge : 10^309 ≤ n) : Binary64.decimal n 0 = none := by
  have limit : 2^1024 < n := Nat.lt_of_lt_of_le (by decide) huge
  have positive : n > 0 := by omega
  have order : 1024 ≤ Binary64.order n 1 := by
    by_cases small : 1024 ≤ Binary64.order n 1
    · exact small
    have top : (Binary64.order n 1).toNat ≤ 1023 := by omega
    have le := Nat.pow_le_pow_right (by decide : 0 < 2) top
    have lower : n ≤ n * 2 ^ (-Binary64.order n 1).toNat :=
      Nat.le_mul_of_pos_right n (by exact Nat.pow_pos (by decide))
    have bound := (Binary64.order_bounds n 1 positive (by decide)).2
    rw [Nat.one_mul] at bound
    omega
  have bad : Binary64.round n 1 = none :=
    (Binary64.round_overflow_iff _ _ positive).mpr (.inl (by omega))
  unfold Binary64.decimal
  rw [ite_eq_right (by omega : ¬n = 0), ite_eq_right (by omega : ¬(0 = (0 : Int) ∧ n < 2^53))]
  simp only [Int.add_zero]
  split
  · rfl
  · rw [ite_eq_right (by omega : ¬((toString n).length : Int) < -323)]
    simpa using congrArg (Option.map Binary64.Number.shortest) bad

theorem magnitude_overflow (n : Decimal) (p : Nat) (large : n.exponent + 309 ≤ p)
    (nonzero : n.mantissa ≠ 0) :
    overflow (magnitude n false p) = true ∧
    numeric (magnitude n false p) =
      (if n.mantissa < 0 then .negativeInfinity else .infinity) := by
  have sat : min 309 (p - n.exponent) = 309 := by omega
  have sign : n.mantissa * 10 ^ 309 < 0 ↔ n.mantissa < 0 := by omega
  have huge : 10^309 ≤ (n.mantissa * 10 ^ 309).natAbs := by
    rw [Int.natAbs_mul,Int.natAbs_pow]
    change 10^309 ≤ n.mantissa.natAbs * 10^309
    exact Nat.le_mul_of_pos_left _ (by omega)
  have smaller : 2^53 ≤ (n.mantissa * 10 ^ 309).natAbs := by omega
  have exp : (-((p : Int) - n.exponent)).toNat = 0 := by omega
  have mag : magnitude n false p = ⟨n.mantissa * 10 ^ 309,0⟩ := by
    simp [magnitude,sat,exp]
  rw [mag]
  have val : numeric ⟨n.mantissa * 10 ^ 309,0⟩ =
      (if n.mantissa < 0 then .negativeInfinity else .infinity) := by
    simp only [numeric,Numeric.convert, Int.ofNat_zero,Int.neg_zero,huge_integer _ huge, sign]
    simp
  refine ⟨?_, val⟩
  unfold overflow
  rw [val]
  simp only [ge_iff_le,decide_eq_true smaller, Bool.true_and]
  by_cases neg : n.mantissa < 0
  · rw [ite_eq_left neg]; rfl
  · rw [ite_eq_right neg]; rfl

theorem overflow_views (n : Decimal) (doc : Document) (key : String)
    (huge : overflow n) :
    doc.annotate key (.number n) = numeric n ∧
      project (.num n) = .null ∧
      project (.num n) true = .str (numeric n).render ∧
      readItem (.num n) = .infinity (n.mantissa < 0) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact ite_eq_left huge
  · rw [project,ite_eq_left huge]; rfl
  · rw [project,ite_eq_left huge]; rfl
  · rw [readItem,ite_eq_left huge]

end

theorem classify_slot (s : Bool) (slot : Option Json) :
    (classify s false slot).slot = slot := by
  cases slot with
  | none => simp [classify,ArrayItem.slot]
  | some j => cases j <;> cases s <;> simp [classify,ArrayItem.slot]

theorem classify_hole (s : Bool) (slot : Option Json) : classify s true slot = .hole := by
  rfl

theorem classify_section (s : Bool) (fields : Json.Fields) :
    (Value.ofItem (classify s false (some (.obj fields)))).noPrimitive =
      (s || (fields.lookup "toString").isSome) := by
  cases s <;> rfl

theorem slot_target (xs : List Json) (key : String) (i : Nat) (s : Bool)
    (index : Json.index? key = some i) :
    slotTarget xs s [key] = some ([i],s) := by
  simp [slotTarget,index]

theorem slot_descend (xs children : List Json) (key first : String) (rest : List String)
    (i : Nat) (s : Bool) (index : Json.index? key = some i) (child : xs[i]? = some (.arr children)) :
    slotTarget xs s (key :: first :: rest) =
      (slotTarget children s (first :: rest)).map fun p => (i :: p.1,p.2) := by
  rw [slotTarget]
  cases h : slotTarget children s (first :: rest) <;> simp [index,child,h]

theorem modify_slots (items : List ArrayItem) (i : Nat) (f : ArrayItem → ArrayItem)
    (equal : ∀ item, (f item).slot = item.slot) :
    (items.modify i f).map ArrayItem.slot = items.map ArrayItem.slot := by
  induction items generalizing i with
  | nil => simp
  | cons item items ih => cases i <;> simp [equal,ih]

theorem markItem_slot (path : List Nat) (item : ArrayItem) : (markItem item path).slot = item.slot := by
  induction path generalizing item with
  | nil =>
    cases item with
    | value v =>
      cases v with
      | none => rfl
      | some x => cases x <;> simp [markItem,ArrayItem.slot]
    | _ => rfl
  | cons i rest ih =>
    have nested (xs : List ArrayItem) :
        (ArrayItem.nested (xs.modify i (fun x => markItem x rest))).slot =
          some (.arr (Value.jsonItems (xs.map ArrayItem.slot))) := by
      rw [ArrayItem.slot]
      have keep := modify_slots xs i (fun x => markItem x rest) ih
      simp only [Value.jsonItems, ← keep]
      simp only [List.map_map,Function.comp_def]
    cases item with
    | nested xs => simp only [markItem,nested]; simp [ArrayItem.slot,Value.jsonItems,Function.comp_def]
    | value v =>
      cases v with
      | none => rfl
      | some x =>
        cases x <;> try rfl
        simp only [markItem,nested]
        simp [ArrayItem.slot,Value.jsonItems,Function.comp_def]
    | _ => rfl

theorem marked_slots (paths : List (List Nat)) (items : List ArrayItem) :
    (paths.foldl markSlot items).map ArrayItem.slot = items.map ArrayItem.slot := by
  induction paths generalizing items with
  | nil => rfl
  | cons path paths ih =>
    rw [List.foldl_cons,ih]
    cases path with
    | nil => rfl
    | cons i rest => exact modify_slots _ _ _ (markItem_slot rest)

theorem marked_length (paths : List (List Nat)) (items : List ArrayItem) :
    (paths.foldl markSlot items).length = items.length := by
  simpa using congrArg List.length (marked_slots paths items)

theorem marked_section (xs : List Json) (i : Nat) (fields : Json.Fields)
    (member : xs[i]? = some (.obj fields)) :
    (markItem (.value (some (.arr xs))) [i]).hasSection = true := by
  let items := xs.map fun x => ArrayItem.value (some x)
  let marked := items.modify i (fun x => markItem x [])
  have entry : marked[i]? = some (.section fields) := by
    simp [marked,items,member,markItem]
  have seen : ArrayItem.section fields ∈ marked := List.mem_of_getElem? entry
  have bad : (ArrayItem.nested marked).hasSection = true := by
    rw [ArrayItem.hasSection]
    exact List.any_eq_true.mpr ⟨⟨_,seen⟩,by simp,by simp [ArrayItem.hasSection]⟩
  simpa [marked,items,markItem] using bad

theorem section_to_array (items : List ArrayItem) (fields : Json.Fields)
    (member : ArrayItem.section fields ∈ items) :
    (Value.ofItem (.nested items)).noPrimitive = true := by
  exact List.any_eq_true.mpr ⟨_,member,by simp [ArrayItem.hasSection]⟩

theorem direct_slot (marks : Sections) (entries : Json.Fields)
    (root leaf : String) (xs : List Json) (i : Nat) (isSection : Bool)
    (array : entries.lookup root = some (.arr xs)) (key : Json.index? leaf = some i) :
    (root,[i]) ∈ recordSlot marks entries [root] leaf isSection ↔ isSection := by
  cases isSection <;> simp [recordSlot,array,slot_target _ _ _ _ key]

theorem annotated_length (doc : Document) (key : String) (slots : List (Option Json)) :
    (doc.annotate key (.sequence slots)).values.length = slots.length := by
  simp [Document.annotate]
  split <;> simp [Value.values,marked_length]

theorem untyped_array (ctx : Context) (key : String) (isSection : Bool) (xs : List Json)
    (single : (kinds.lookup key).any Kind.multiple = false) :
    (fileValue ctx key isSection (.arr xs)).json = .arr xs := by
  simp [fileValue, single, Value.json, Value.jsonItems, Function.comp_def]

theorem array_length (ctx : Context) (key : String) (isSection : Bool) (xs : List Json) :
    (fileValue ctx key isSection (.arr xs)).values.length = xs.length := by
  simp only [fileValue, Value.values, List.length_map]
  split <;> simp

theorem array_index (ctx : Context) (key : String) (isSection : Bool) (xs : List Json)
    (i : Nat) (item : Json) (multi : (kinds.lookup key).any Kind.multiple)
    (member : xs[i]? = some item) :
    (fileValue ctx key isSection (.arr xs)).json.items[i]? =
      some (field ctx key (Value.ofJson item)).json := by
  simp [fileValue, multi, Value.json, Value.jsonItems, Function.comp_def, Json.items, member]

theorem section_shape (ctx : Context) (key : String) (fields : Json.Fields) :
    (fileValue ctx key true (.obj fields)).json = .obj fields ∧
      (fileValue ctx key true (.obj fields)).noPrimitive = true := by
  exact ⟨rfl,rfl⟩

end Ini

theorem Layers.getLines_convertible (cfg : Layers) (keys lines : List String)
    (ok : cfg.getLines keys = .ok lines) (key : String) (member : key ∈ keys) :
    (cfg.get key).any Value.noPrimitive = false ∧
      ∀ v ∈ cfg.values key, v.noPrimitive = false := by
  unfold getLines at ok
  split at ok
  · contradiction
  · rename_i good
    have allowed := List.find?_eq_none.mp good key member
    simp [readFailure] at allowed
    exact ⟨allowed.1.2, allowed.2⟩

theorem Export.no_record (cfg : Layers) (key : String) (src : Source)
    (isSection : Bool) (entries : Json.Fields) (found : cfg.find key = some (src,.record isSection entries)) :
    entry? cfg key = none := by
  simp [entry?, found, guard, exportable]

namespace Validation

theorem entries_origin (bindings : Bindings) (key : String) (v : Value) (dates : Bool)
    (mem : (key,v) ∈ validationEntries bindings dates) :
    (key,v) ∈ bindings ∨
      (∃ xs x, (key,.sequence xs) ∈ bindings ∧ x ∈ xs ∧ Value.ofSlot x = v) ∨
      ∃ xs, (key,.indexed xs) ∈ bindings ∧ v ∈ Value.presentItems xs := by
  simp only [validationEntries,List.mem_flatMap,Prod.exists] at mem
  obtain ⟨name,raw,original,seen⟩ := mem
  split at seen
  · simp at seen
    obtain ⟨rfl,rfl⟩ := seen
    exact Or.inl original
  cases raw <;> simp at seen
  all_goals try (obtain ⟨rfl,rfl⟩ := seen; exact Or.inl original)
  case indexed xs =>
    obtain ⟨member,rfl⟩ := seen
    exact Or.inr (Or.inr ⟨xs,original,member⟩)
  rename_i xs
  cases xs with
  | nil => contradiction
  | cons x xs =>
    simp only [List.mem_map, List.mem_reverse, Prod.mk.injEq] at seen
    obtain ⟨y, hy, eq, matchValue⟩ := seen
    subst name
    exact Or.inr (Or.inl ⟨_,y,original,hy,matchValue⟩)

theorem prepared_origin (layer : Layer) (key : String) (v : Value) (dates : Bool)
    (mem : (key,v) ∈ (prepareFile layer dates).1.bindings) :
    (key,v) ∈ layer.bindings ∨
      (∃ xs x, (key,.sequence xs) ∈ layer.bindings ∧ x ∈ xs ∧ Value.ofSlot x = v) ∨
      ∃ xs, (key,.indexed xs) ∈ layer.bindings ∧ v ∈ Value.presentItems xs := by
  apply entries_origin _ _ _ dates
  simp only [prepareFile, List.mem_reverse] at mem
  exact List.mem_reverse.mp ((List.takeWhile_prefix _).subset mem)

/-- A diagnostic on a file must come from the binding itself or from
    a specific array in the original, unflattened layer. -/
theorem file_event_origin (ctx : Context) (src : Source) (layer : Layer) (event : List Value) (dates : Bool)
    (h : event ∈ (cleanEvents ctx src (prepareFile layer dates).1).2) :
    ∃ key raw reason, ((key,raw) ∈ layer.bindings ∨
        (∃ xs x, (key,.sequence xs) ∈ layer.bindings ∧ x ∈ xs ∧ Value.ofSlot x = raw) ∨
        ∃ xs, (key,.indexed xs) ∈ layer.bindings ∧ raw ∈ Value.presentItems xs) ∧
      check ctx src key raw = .error reason ∧
      ∃ origin, event ∈ invalidEvents key (coerce (kinds.lookup key) key raw) origin reason := by
  obtain ⟨key,raw,reason,mem,rest⟩ := event_origin ctx src _ event h
  exact ⟨key,raw,reason,prepared_origin layer key raw dates mem,rest⟩

theorem prepared_complete (layer : Layer) (dates : Bool) (ok : (prepareFile layer dates).2 = false) :
    (prepareFile layer dates).1.bindings = validationEntries layer.bindings dates := by
  simp only [prepareFile, bne_eq_false_iff_eq] at ok
  simp only [prepareFile, (List.takeWhile_prefix _).eq_of_length ok, List.reverse_reverse]

theorem prepared_date_entry (v : Value) (bindings : Bindings) :
    validationEntries (("before",v) :: bindings) true =
      ("before",v) :: validationEntries bindings true := by
  simp [validationEntries]

theorem prepared_input (layer : Layer) (ok : (prepareInput layer).2 = false) :
    (prepareInput layer).1.bindings =
      validationEntries (dateView layer).bindings (hasDateView layer) :=
  prepared_complete _ _ ok

theorem date_view_matched (layer : Layer) (v : Value) (dates : List Value)
    (computed : layer.dateItems = some (v,dates)) (array : v.slots?.isSome)
    (original : layer.bindings.lookup "before" = some v) : hasDateView layer = true := by
  simp [hasDateView,computed,array,original]

theorem date_view_changed (layer : Layer) (v : Value) (dates : List Value)
    (computed : layer.dateItems = some (v,dates))
    (changed : layer.bindings.lookup "before" ≠ some v) : hasDateView layer = false := by
  simp [hasDateView,computed,changed]

theorem nested_number (key : String) (ordinary : key ≠ "replace-registry-host")
    (v : Value) (array : v.slots?.isSome) :
    coerce (some .number) key v = (Numeric.parse? v.render).getD v ∧
    coerce (some .nullableNumber) key v = (Numeric.parse? v.render).getD v := by
  cases v <;> simp [Value.slots?,coerce,ordinary] at *

theorem prepared_convertible (layer : Layer) (key : String) (v : Value) (dates : Bool)
    (mem : (key,v) ∈ (prepareFile layer dates).1.bindings) : primitiveFailure key v = false := by
  simp only [prepareFile, List.mem_reverse] at mem
  generalize (validationEntries layer.bindings dates).reverse = xs at mem
  induction xs with
  | nil => contradiction
  | cons p rest ih =>
    cases p
    rw [List.takeWhile_cons] at mem
    split at mem
    · rename_i allowed
      rcases List.mem_cons.mp mem with h | h
      · cases h; simpa using allowed
      · exact ih h
    · contradiction

theorem validated_array_nonempty (key : String) (xs : List Value)
    (nonempty : ∃ x ∈ xs, x ≠ .emptyList) :
    validatedArray key xs = some (.sequence ((xs.filter (· != .emptyList)).map Value.slot)) := by
  obtain ⟨x,h,ne⟩ := nonempty
  have present : x ∈ xs.filter (· != .emptyList) := List.mem_filter.mpr ⟨h,by simpa⟩
  have hn : xs.filter (· != .emptyList) ≠ [] := List.ne_nil_of_mem present
  simp [validatedArray, hn]

theorem validated_indexed_nonempty (key : String) (xs : List Value)
    (nonempty : ∃ x ∈ xs, x ≠ .emptyList) :
    validatedIndexed key xs = some (Value.fromValues (xs.filter (· != .emptyList))) := by
  have seen : (xs.filter (· != .emptyList)).any Value.needsIndex =
      xs.any Value.needsIndex := by
    apply Bool.eq_iff_iff.mpr
    simp only [List.any_eq_true,List.mem_filter]
    constructor
    · rintro ⟨v,⟨mem,_⟩,h⟩
      exact ⟨v,mem,h⟩
    · rintro ⟨v,mem,h⟩
      have ne : v ≠ .emptyList := by rintro rfl; contradiction
      exact ⟨v,⟨mem,by simpa⟩,h⟩
  simp [validatedIndexed,validated_array_nonempty key xs nonempty,Value.fromValues,seen]
  split <;> rfl

theorem validated_indexed_slots (key : String) (xs : List Value)
    (nonempty : ∃ x ∈ xs, x ≠ .emptyList) :
    (validatedIndexed key xs).bind Value.slots? =
      some ((xs.filter (· != .emptyList)).map Value.slot) := by
  rw [validated_indexed_nonempty _ _ nonempty]
  exact Value.fromValues_slots _

theorem validated_infinity (key : String) (xs : List Value) (v : Value)
    (seen : v ∈ xs) (inf : v = .infinity ∨ v = .negativeInfinity) :
    ∃ out, validatedIndexed key xs = some out ∧ v ∈ out.values := by
  have ne : v ≠ .emptyList := by rcases inf with rfl | rfl <;> simp
  have mem : v ∈ xs.filter (· != .emptyList) := List.mem_filter.mpr ⟨seen,by simpa⟩
  rw [validated_indexed_nonempty key xs ⟨v,seen,ne⟩]
  refine ⟨_,rfl,?_⟩
  unfold Value.fromValues
  split
  · simp only [Value.values,List.mem_map]
    exact ⟨v.toItem,⟨v,mem,rfl⟩,by rcases inf with rfl | rfl <;> rfl⟩
  · rename_i no
    exact False.elim (no (List.any_eq_true.mpr ⟨v,mem,by rcases inf with rfl | rfl <;> rfl⟩))

end Validation

end Vnpm.Config

namespace Vnpm.Config.Export

theorem encode_ofJson (v : Json) : encode (Value.ofJson v) = encodeItem v := by
  cases v with
  | bool b => cases b <;> simp [Value.ofJson, encode, encodeItem, Value.render, Inspect.asString, Json.render]
  | _ => simp [Value.ofJson, encode, encodeItem, Value.render, Inspect.asString, Json.render,
      Value.array, Value.jsonItems, Function.comp_def]

theorem encode_array (xs : List Json) :
    encode (.array xs) = encodeList (xs.map Value.ofJson) := by
  simp only [encodeList, List.map_map, Function.comp_def, encode_ofJson]
  simp [encode, encodeItem, Value.array, Value.jsonItems, Function.comp_def]

end Vnpm.Config.Export

namespace Vnpm.ConfigCommand

open Config

theorem edit_binding (layer : Layer) (key : String) (v : Option Value) :
    (editBinding layer key v).bindings.lookup key = v := by
  have before (xs : Bindings) : (xs.takeWhile (·.1 != key)).reverse.lookup key = none := by
    induction xs with
    | nil => rfl
    | cons p rest ih =>
      rcases p with ⟨k,x⟩
      rw [List.takeWhile_cons]
      split
      · rename_i ne
        simp at ne
        simp [List.lookup_append, ih, Ne.symm ne]
      · rfl
  have after (xs : Bindings) : (xs.filter (·.1 != key)).reverse.lookup key = none := by
    apply List.lookup_eq_none_iff.mpr
    intro p h
    exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp (List.mem_reverse.mp h)).2))
  cases v <;> simp [editBinding, List.lookup_append, after, before]

end Vnpm.ConfigCommand
