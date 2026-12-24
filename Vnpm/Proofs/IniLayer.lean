import Vnpm.Commands.Config
import Vnpm.Proofs.Validation
import Vnpm.Proofs.Display
import Vnpm.Proofs.Export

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

namespace Ini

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
  simp [entry?, found, guard]

namespace Validation

theorem entries_origin (bindings : Bindings) (key : String) (v : Value)
    (mem : (key,v) ∈ validationEntries bindings) :
    (key,v) ∈ bindings ∨
      ∃ xs x, (key,.sequence xs) ∈ bindings ∧ x ∈ xs ∧ Value.ofSlot x = v := by
  obtain ⟨⟨name,raw⟩,original,seen⟩ := List.mem_flatMap.mp mem
  cases raw <;> simp at seen
  all_goals try (obtain ⟨rfl,rfl⟩ := seen; exact Or.inl original)
  rename_i xs
  cases xs with
  | nil => contradiction
  | cons x xs =>
    simp only [List.mem_map, List.mem_reverse, Prod.mk.injEq] at seen
    obtain ⟨y, hy, eq, matchValue⟩ := seen
    subst name
    exact Or.inr ⟨_,y,original,hy,matchValue⟩

theorem prepared_origin (layer : Layer) (key : String) (v : Value)
    (mem : (key,v) ∈ (prepareFile layer).1.bindings) :
    (key,v) ∈ layer.bindings ∨
      ∃ xs x, (key,.sequence xs) ∈ layer.bindings ∧ x ∈ xs ∧ Value.ofSlot x = v := by
  apply entries_origin
  simp only [prepareFile, List.mem_reverse] at mem
  exact List.mem_reverse.mp ((List.takeWhile_prefix _).subset mem)

/-- A diagnostic on a file must come from the binding itself or from
    a specific array in the original, unflattened layer. -/
theorem file_event_origin (ctx : Context) (src : Source) (layer : Layer) (event : List Value)
    (h : event ∈ (cleanEvents ctx src (prepareFile layer).1).2) :
    ∃ key raw reason, ((key,raw) ∈ layer.bindings ∨
        ∃ xs x, (key,.sequence xs) ∈ layer.bindings ∧ x ∈ xs ∧ Value.ofSlot x = raw) ∧
      check ctx src key raw = .error reason ∧
      ∃ origin, event ∈ invalidEvents key (coerce (kinds.lookup key) key raw) origin reason := by
  obtain ⟨key,raw,reason,mem,rest⟩ := event_origin ctx src _ event h
  exact ⟨key,raw,reason,prepared_origin layer key raw mem,rest⟩

theorem prepared_complete (layer : Layer) (ok : (prepareFile layer).2 = false) :
    (prepareFile layer).1.bindings = validationEntries layer.bindings := by
  simp only [prepareFile, bne_eq_false_iff_eq] at ok
  simp only [prepareFile, (List.takeWhile_prefix _).eq_of_length ok, List.reverse_reverse]

theorem prepared_convertible (layer : Layer) (key : String) (v : Value)
    (mem : (key,v) ∈ (prepareFile layer).1.bindings) : primitiveFailure key v = false := by
  simp only [prepareFile, List.mem_reverse] at mem
  generalize (validationEntries layer.bindings).reverse = xs at mem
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
