import Vnpm.Package.Init.Custom
import Vnpm.Proofs.Object

namespace Vnpm.Package.Init.Custom

open Config Update

theorem no_confirmation (yes force y f : Bool) :
    (mode yes force y f).automatic = true ↔
      yes = true ∨ y = true ∨ force = true ∨ f = true := by
  simp [mode, or_assoc]

theorem questionnaire_required (yes force y f : Bool)
    (ask : (mode yes force y f).automatic = false) :
    (mode yes force y f).introduce = true := by
  simp [mode] at ask ⊢
  exact ⟨ask.1.1.1,ask.1.2⟩

theorem alias_only (yes force y f : Bool) :
    ((mode yes force y f).introduce = true ∧ (mode yes force y f).automatic = true) ↔
      yes = false ∧ force = false ∧ (y = true ∨ f = true) := by
  cases yes <;> cases force <;> simp [mode]

theorem remembered_source (cache : Sources) (file body name : String) :
    (remember cache file body).lookup name =
      if name = file ∧ body ≠ "" then some body else cache.lookup name := by
  by_cases empty : body = ""
  · simp [remember, empty]
  · by_cases same : name = file
    · subst name; simp [remember, empty]
    · have distinct : (name == file) = false := by simp [same]
      simp [remember, empty, same, List.lookup_cons, distinct]

theorem cached_source_nonempty (cache : Sources) (file body : String)
    (valid : ∀ entry ∈ cache, entry.2 ≠ "") :
    ∀ entry ∈ remember cache file body, entry.2 ≠ "" := by
  by_cases empty : body = ""
  · subst body; exact valid
  intro entry member
  have kept : entry ∈ (file, body) :: cache := by simpa [remember, empty] using member
  rcases List.mem_cons.mp kept with eq | old
  · subst entry; exact empty
  · exact valid entry old

private theorem erase_key (rows : Bindings) (key name : String) :
    (rows.filter (·.1 != key)).lookup name = if name = key then none else rows.lookup name := by
  by_cases same : name = key
  · subst name
    rw [ite_eq_left rfl, List.lookup_eq_none_iff]
    intro p mem
    exact bne_iff_ne.mpr (Ne.symm (bne_iff_ne.mp (List.mem_filter.mp mem).2))
  rw [ite_eq_right same]
  induction rows with
  | nil => rfl
  | cons pair rows ih =>
    rcases pair with ⟨k,v⟩
    by_cases h : k = key
    · subst k; simp [List.lookup, beq_eq_false_iff_ne.mpr same, ih]
    · simp [List.filter, List.lookup, bne_iff_ne.mpr h, ih]

theorem flag_lookup (cfg : Layers) (method key : String) (location : Json) (value : Bool)
    (src : Source) (name : String) :
    (changeFlag cfg method key location value).read src name =
      if key ∈ workspaceFlags ∧ (method = "set" ∨ method = "delete") ∧
          (priority.find? (fun s => location.string? == some s.label)) = some src ∧ name = key
      then if method = "set" then some (.flag value) else none
      else cfg.read src name := by
  unfold changeFlag
  simp only [Bool.and_eq_true, List.contains_iff_mem, Bool.or_eq_true, beq_iff_eq]
  split
  · rename_i allowed
    cases h : priority.find? (fun s => location.string? == some s.label) with
    | none => simp
    | some changed =>
      by_cases same : src = changed
      · subst changed
        rcases allowed with ⟨listed, set | del⟩
        · subst method
          by_cases hit : name = key
          · subst name; simp [Layers.read, Layers.set, listed]
          · simp [Layers.read, Layers.set, listed, List.lookup_cons, beq_eq_false_iff_ne.mpr hit, erase_key, hit]
        · subst method; simp [Layers.read, Layers.set, listed, erase_key]
      · simp [Layers.read, Layers.set, same, Ne.symm same]
  · rename_i disabled
    rw [ite_eq_right]
    exact fun full => disabled ⟨full.1,full.2.1⟩

theorem protected_option (cfg : Layers) (method key : String) (location : Json) (value : Bool)
    (src : Source) (name : String) (outside : name ∉ workspaceFlags) :
    (changeFlag cfg method key location value).read src name = cfg.read src name := by
  rw [flag_lookup, ite_eq_right]
  intro h
  exact outside (h.2.2.2.symm ▸ h.1)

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
