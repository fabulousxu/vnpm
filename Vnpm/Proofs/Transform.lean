import Vnpm.Package.Transform
import Vnpm.Proofs.Object

namespace Vnpm.Package.Transform

open Extensions

theorem preserve (pkg out : Json) (keys : List String) (field : String)
    (protectedField : field ∉ keys ∨ out.get? field = none) :
    (keys.foldl (replaceField out) pkg).get? field = pkg.get? field := by
  induction keys generalizing pkg with
  | nil => rfl
  | cons key keys ih =>
    simp only [List.mem_cons,not_or] at protectedField
    rw [List.foldl_cons,ih _ (by grind)]
    by_cases selected : field = key
    · subst key
      have omitted : out.get? field = none := by grind
      simp [replaceField,omitted]
    · unfold replaceField
      split
      · rfl
      · exact Json.get_set_other selected _ _

theorem change_spec {pkg out : Json} {a : Applied} (ok : change pkg out = some a) :
    a.pkg = merge pkg out ∧
    a.provenance = some (.obj (("extensionPoint",.str point) :: changes pkg a.pkg)) ∧
    changes pkg a.pkg ≠ [] := by
  unfold change at ok
  dsimp only at ok
  split at ok
  · contradiction
  · rename_i active
    cases ok
    exact ⟨rfl,rfl,by simpa using active⟩

theorem result_spec {pkg : Json} {response : Response} {a : Applied} (ok : apply pkg response = .ok (some a)) :
    Update.truthy (pkg.get "name") ∧ ∃ out, returned pkg response = .ok out ∧
      validate pkg out = .ok () ∧ change pkg out = some a := by
  unfold apply at ok
  split at ok
  · cases ok
  · rename_i h
    have named : Update.truthy (pkg.get "name") := by simpa using h
    cases r : returned pkg response with
    | error e => rw [r] at ok; cases ok
    | ok out =>
      rw [r] at ok
      refine ⟨named,out,rfl,?_,?_⟩ <;>
        cases v : validate pkg out <;> simp [v,bind,Except.bind,pure,Except.pure] at ok ⊢ <;> assumption

theorem protected_field {pkg : Json} {response : Response} {a : Applied} (ok : apply pkg response = .ok (some a))
    {field : String} (outside : field ∉ fields) : a.pkg.get? field = pkg.get? field := by
  obtain ⟨_,out,_,_,changed⟩ := result_spec ok
  rw [(change_spec changed).1]
  exact preserve pkg out fields field (.inl outside)

theorem omitted_field {pkg out : Json} {a : Applied} (ok : apply pkg (.value out) = .ok (some a))
    {field : String} (absent : out.get? field = none) : a.pkg.get? field = pkg.get? field := by
  obtain ⟨_,r,ret,_,changed⟩ := result_spec ok
  simp only [returned] at ret
  split at ret
  · cases ret
    rw [(change_spec changed).1]
    exact preserve pkg out fields field (.inr absent)
  · contradiction

theorem affected_iff (before after : Json) (name : String) :
    name ∈ affected before after ↔
    (name ∈ (Update.entries before).map Prod.fst ∨ name ∈ (Update.entries after).map Prod.fst) ∧
    same ((Update.entries before).lookup name) ((Update.entries after).lookup name) = false := by
  simp only [affected, differences, List.mem_mergeSort, List.mem_filter,List.mem_eraseDups,
    List.mem_append,Bool.not_eq_true']

theorem validated {pkg out : Json} (ok : validate pkg out = .ok ()) :
    (∀ p ∈ out.fields, forbidden pkg p = false) ∧
      fields.findSome? (invalidField out) = none := by
  unfold validate at ok
  split at ok
  · contradiction
  · rename_i checked
    split at ok
    · contradiction
    · exact ⟨by simpa using List.find?_eq_none.mp checked,by assumption⟩

theorem field_valid {out : Json} {keys : List String} {field : String}
    (clean : keys.findSome? (invalidField out) = none) (member : field ∈ keys) :
    invalidField out field = none := by
  induction keys with
  | nil => contradiction
  | cons k keys ih =>
    rw [List.findSome?_cons] at clean
    cases choice : invalidField out k with
    | none =>
      rw [choice] at clean
      rcases List.mem_cons.mp member with rfl|tail
      · exact choice
      · exact ih clean tail
    | some _ => rw [choice] at clean; contradiction

theorem entries_valid {pkg out value : Json} {field : String}
    (ok : validate pkg out = .ok ()) (allowed : field ∈ fields)
    (present : out.get? field = some value) :
    object value ∧ ∀ p ∈ value.fields, validEntry field p.2 = true := by
  have clean := field_valid (validated ok).2 allowed
  simp only [invalidField,present,bind,Option.bind] at clean
  split at clean
  · contradiction
  · rename_i h
    refine ⟨by simpa using h, ?_⟩
    cases found : value.fields.find? (fun p => !validEntry field p.2) with
    | none => simpa using List.find?_eq_none.mp found
    | some p => rw [found] at clean; contradiction

theorem probe_unchanged (memo : Memo) (pkg : Json) (r : Response) :
    memo.record pkg r false = (apply pkg r).map (fun v => (v,memo)) := by
  unfold Memo.record
  split <;> simp [Except.map, *]

theorem remember {memo after : Memo} {pkg : Json} {r : Response} {value : Option Applied}
    (saved : memo.record pkg r true = .ok (value,after)) :
    after.entries[identity pkg]? = some value ∧ apply pkg r = .ok value := by
  unfold Memo.record at saved
  split at saved
  · contradiction
  · simp only [Bool.not_true,Bool.false_eq_true,ite_false] at saved
    cases saved
    exact ⟨Std.HashMap.getElem?_insert_self,by assumption⟩

theorem cached_protected {memo : Memo} {pkg : Json} {a : Applied}
    (hit : memo.entries[identity pkg]? = some (some a)) :
    ∃ original, identity original = identity pkg ∧
      ∀ field ∉ fields, a.pkg.get? field = original.get? field := by
  obtain ⟨src,reply,key,ok⟩ := memo.origin _ _ hit
  exact ⟨src,key,fun _ outside => protected_field ok outside⟩

end Vnpm.Package.Transform
