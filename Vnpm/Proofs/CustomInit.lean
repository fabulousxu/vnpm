import Vnpm.Package.Init.Custom
import Vnpm.Proofs.Object

namespace Vnpm.Package.Init.Custom

open Config Update

private def supplied (key : String) (pair : String × Json) : Option Json :=
  if pair.1 == key then match pair.2 with
    | .null => none
    | v => some v
  else none

private theorem put_read (data : Json) (p : String × Json) (key : String) :
    (put data p).get? key = (supplied key p).or (data.get? key) := by
  rcases p with ⟨name,v⟩
  by_cases eq : key = name
  · subst name; cases v <;> simp [put,supplied,Json.get_set,Option.or]
  · have neq := Ne.symm eq
    cases v <;> simp [put,supplied,neq,Json.get_set_other eq,Option.or]

/-- The last non-null definition wins. No contribution leaves both an
    absent field and any in-place edit made by the input module intact. -/
theorem draft_lookup (out : Output) (key : String) :
    out.draft.get? key =
      (out.exported.fields.reverse.findSome? (supplied key)).or (out.edited.get? key) := by
  suffices ∀ fields : Json.Fields, ∀ input : Json, (fields.foldl put input).get? key =
      (fields.reverse.findSome? (supplied key)).or (input.get? key) from this _ _
  intro fields
  induction fields with
  | nil => intro input; rfl
  | cons h t ih =>
    intro input
    rw [List.foldl_cons, ih, put_read, List.reverse_cons, List.findSome?_append, Option.or_assoc]
    cases sent : supplied key h <;> simp [sent]

private theorem other_field (given data : Json) {k : String} (h : k ≠ "description") :
    (cleanup given data).get? k =
    (keepExplicit given (keepExplicit given data "license") "author").get? k := by
  simp only [cleanup]
  split
  · rfl
  · unfold Json.assign
    split
    · exact Json.get_set_other h _ _
    · exact Json.get_erase_other h _

theorem omitted_license (given data : Json) :
    (cleanup given data).get? "license" =
      if truthy (given.get "license") then data.get? "license" else none := by
  rw [other_field _ _ (by decide)]
  have h : "license" ≠ "author" := by decide
  cases a : truthy (given.get "author") <;> cases l : truthy (given.get "license") <;>
    simp [keepExplicit, a,l,Json.get_erase,Json.get_erase_other h]

theorem omitted_author (given data : Json) :
    (cleanup given data).get? "author" =
      if truthy (given.get "author") then data.get? "author" else none := by
  rw [other_field _ _ (by decide)]
  have h : "author" ≠ "license" := by decide
  cases a : truthy (given.get "author") <;> cases l : truthy (given.get "license") <;>
    simp [keepExplicit, a,l,Json.get_erase,Json.get_erase_other h]

theorem finish_iff (stack : Stack) :
    next stack = .finish ↔ stack = [] ∨ stack = [[]] := by
  cases stack with
  | nil => simp [next]
  | cons head tail => cases head <;> cases tail <;> simp [next]

theorem settle_one (stack rest : Stack) (key : String) :
    next stack = .read key rest ↔
      ∃ todo parents, stack = (key :: todo) :: parents ∧ rest = todo :: parents := by
  cases stack with
  | nil => simp [next]
  | cons head tail =>
    cases head with
    | nil => cases tail <;> simp [next]
    | cons k ks => simp [next] <;> grind

theorem custom_reply (q : Question) (key value : String) (fallback : Json)
    (p : Prompt.Question) (success : q.render key fallback = .ok p) :
    p.validate value = .ok (if value.isEmpty then p.fallback else value) := by
  unfold Question.render at success
  cases pick : q.fallback.getD fallback <;>
    simp [pick,bind,Except.bind,pure,Except.pure,throw] at success
  all_goals subst p; rfl

theorem changed (cfg : Layers) (edits : Edits) (key : String) (s : Source) (i : Nat) :
    readAt cfg (((s,key),some i) :: edits) key s = some (.arr [.str "slot",.num i]) := by
  have same : ((s,key) == (s,key)) = true := by
    change ((s == s) && (key == key)) = true
    cases s <;> simp <;> rfl
  simp [readAt, List.lookup_cons,same]

theorem deleted (cfg : Layers) (edits : Edits) (key : String) (s : Source) :
    readAt cfg (((s,key),none) :: edits) key s = none := by
  have same : ((s,key) == (s,key)) = true := by
    change ((s == s) && (key == key)) = true
    cases s <;> simp <;> rfl
  simp [readAt, List.lookup_cons,same]

theorem shadow (cfg : Layers) (edits : Edits) (key : String) (s : Source)
    (lower : List Source) (v : Json) (has : readAt cfg edits key s = some v) :
    findValue cfg edits key (s :: lower) = some (s,v) := by
  simp [findValue, has]

theorem removal_falls_through (cfg : Layers) (edits : Edits) (key : String)
    (s : Source) (lower : List Source) :
    let nextEdits := ((s,key),none) :: edits
    findValue cfg nextEdits key (s :: lower) = findValue cfg nextEdits key lower := by
  simp [findValue, deleted]

end Vnpm.Package.Init.Custom
