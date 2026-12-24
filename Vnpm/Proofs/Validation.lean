import Vnpm.Config.Dependencies
import Vnpm.Config.Validation
import Vnpm.Proofs.Umask

namespace Vnpm.Config.Validation

theorem nonfinite_events (key source : String) (reason : ValidationMessage) (value : Value)
    (nonfinite : value = .infinity ∨ value = .negativeInfinity) :
    invalidEvents key value source reason =
      [[.text "invalid config", .text (key ++ "=null"), .text ("set in " ++ source)],
       [.text "invalid config", .text reason.message, reason.description]] := by
  rcases nonfinite with rfl | rfl <;> simp [invalidEvents, Value.json, Json.render, String.append_assoc] <;> rfl

theorem mask_overflow_events (s source : String) (n : Nat) (parsed : Umask.parse s = some n)
    (large : Binary64.decimal n 0 = none) (reason : ValidationMessage) :
    invalidEvents "umask" (Umask.read s) source reason =
      [[.text "invalid config", .text "umask=null", .text ("set in " ++ source)],
       [.text "invalid config", .text reason.message, reason.description]] := by
  exact nonfinite_events _ _ _ _ (.inl ((Umask.read_overflow s).mpr ⟨n, parsed, large⟩))

theorem visible_no_shadow {cli env : Layer} {entry : String × Value}
    (h : entry ∈ (visibleEnv cli env).bindings) :
    entry ∈ env.bindings ∧ shadowed cli entry.1 = false := by
  simpa [visibleEnv] using h

theorem exclusions_sound {previous keys : List String} (h : exclusions previous keys = .ok ()) :
    (∀ k ∈ keys, ∀ earlier ∈ previous, earlier ∉ (exclusive.lookup k).getD []) ∧
    keys.Pairwise (fun a b => a ∉ (exclusive.lookup b).getD []) := by
  induction keys generalizing previous with
  | nil => simp
  | cons key keys ih =>
    rw [exclusions] at h
    split at h
    · contradiction
    · rename_i clear
      have first := List.find?_eq_none.mp clear
      obtain ⟨prior, pairs⟩ := ih h
      constructor
      · intro k hk earlier he
        rcases List.mem_cons.mp hk with rfl | hk
        · exact fun e => first earlier e (List.contains_iff_mem.mpr he)
        · exact prior k hk earlier (List.mem_cons_of_mem _ he)
      · exact List.pairwise_cons.mpr ⟨fun b hb => prior b hb key (List.mem_cons_self ..), pairs⟩

theorem accepted_checked {ctx : Context} {src : Source} {k : String} {v : Value}
    {entries : Bindings} (h : (k, v) ∈ accepted ctx src entries) :
    ∃ raw, (k, raw) ∈ entries ∧ check ctx src k raw = .ok v := by
  obtain ⟨⟨name, raw⟩, mem, ok⟩ := List.mem_filterMap.mp h
  change Option.map (name, ·) (check ctx src name raw).toOption = some (k, v) at ok
  cases eq : check ctx src name raw with
  | error => simp [eq, Except.toOption] at ok
  | ok x =>
    simp [eq, Except.toOption] at ok
    obtain ⟨rfl, rfl⟩ := ok
    exact ⟨raw, mem, eq⟩

theorem browser_non_cli (src : Source) (h : src ≠ .cli) (v : Value) :
    browserValue src "browser" v = v := by
  cases src <;> first | contradiction | rfl

theorem browser_explicit (b : Bool) : browserValue .cli "browser" (.flag b) = .flag b := by
  cases b <;> rfl


/-- The synthetic entry for an empty list cannot introduce a nonempty
    value that failed validation or belonged to a different key. -/
theorem fill_nonempty {entries valid : Bindings} {key : String} {v : Value}
    (kept : (key,v) ∈ fillLists entries valid) (real : v ≠ .emptyList) :
    (key,v) ∈ valid := by
  obtain ⟨k,_,mem⟩ := List.mem_flatMap.mp kept
  dsimp only at mem
  split at mem
  · simp [real] at mem
  · exact (List.mem_filter.mp mem).1

theorem fill_preserves {entries valid : Bindings} {key : String} {v : Value}
    (requested : key ∈ entries.map Prod.fst) (good : (key,v) ∈ valid) :
    (key,v) ∈ fillLists entries valid := by
  apply List.mem_flatMap.mpr
  refine ⟨key, by simpa using requested, ?_⟩
  have filtered : (key,v) ∈ valid.filter (·.1 == key) :=
    List.mem_filter.mpr ⟨good, by simp⟩
  have ne : valid.filter (·.1 == key) ≠ [] := List.ne_nil_of_mem filtered
  simp [ne, good]

theorem fill_missing {entries valid : Bindings} {key : String}
    (requested : key ∈ entries.map Prod.fst)
    (list : (kinds.lookup key).any Kind.multiple = true)
    (missing : ∀ value, (key,value) ∉ valid) :
    (key,.emptyList) ∈ fillLists entries valid := by
  apply List.mem_flatMap.mpr
  refine ⟨key, by simpa using requested, ?_⟩
  have empty : valid.filter (·.1 == key) = [] := by
    apply List.filter_eq_nil_iff.mpr
    rintro ⟨k,v⟩ h
    have different : k ≠ key := fun eq => missing v (eq ▸ h)
    simp [different]
  simp [empty,list]

theorem cli_entry_origin {raw : Bindings} {key : String} {value : Value}
    (found : (key,value) ∈ cliEntries raw) : (key,value) ∈ raw := by
  obtain ⟨k,_,mem⟩ := List.mem_flatMap.mp found
  dsimp only at mem
  split at mem
  · exact (List.mem_filter.mp mem).1
  · exact (List.mem_filter.mp (List.mem_of_mem_take mem)).1

theorem clean_cli_checked {ctx : Context} {layer : Layer} {key : String} {value : Value}
    (out : (key,value) ∈ (clean ctx .cli layer).1.bindings) (real : value ≠ .emptyList) :
    ∃ raw, (key,raw) ∈ layer.bindings ∧ check ctx .cli key raw = .ok value := by
  change (key,value) ∈ fillLists (cliEntries layer.bindings)
    (accepted ctx .cli (cliEntries layer.bindings)) at out
  obtain ⟨raw,input,ok⟩ := accepted_checked (fill_nonempty out real)
  exact ⟨raw, cli_entry_origin input, ok⟩

theorem clean_cli_invalid_list {ctx : Context} {layer : Layer} {key : String}
    (requested : key ∈ (cliEntries layer.bindings).map Prod.fst)
    (list : (kinds.lookup key).any Kind.multiple = true)
    (invalid : ∀ raw, (key,raw) ∈ layer.bindings → ∀ v, check ctx .cli key raw ≠ .ok v) :
    (key,.emptyList) ∈ (clean ctx .cli layer).1.bindings := by
  change (key,.emptyList) ∈ fillLists (cliEntries layer.bindings)
    (accepted ctx .cli (cliEntries layer.bindings))
  apply fill_missing requested list
  intro v mem
  obtain ⟨raw,input,ok⟩ := accepted_checked mem
  exact invalid raw (cli_entry_origin input) v ok

theorem local_reason_valid (ctx : Context) (value : Value) :
    invalidReason? ctx "local-address" value = none ↔
      value = .null ∨ ∃ addr ∈ ctx.localAddresses, value = .text addr := by
  change localReason? ctx value = none ↔ _
  cases value <;> simp [localReason?]

theorem local_unassigned (ctx : Context) (addr : String) (absent : addr ∉ ctx.localAddresses) :
    invalidReason? ctx "local-address" (.text addr) =
      some (match ctx.localAddresses with
      | [] => ⟨"Must be",.null⟩
      | first :: rest => .choice (String.intercalate ", " ("null" :: first :: rest))) := by
  change localReason? ctx (.text addr) = _
  cases h : ctx.localAddresses <;> simp [localReason?, h] at absent ⊢
  exact absent

theorem local_empty (ctx : Context) (empty : ctx.localAddresses = []) (v : Value) (bad : v ≠ .null) :
    invalidReason? ctx "local-address" v = some ⟨"Must be",.null⟩ := by
  change localReason? ctx v = _
  cases v <;> simp [localReason?, empty] at *

theorem event_origin (ctx : Context) (src : Source) (layer : Layer) (event : List Value)
    (h : event ∈ (cleanEvents ctx src layer).2) :
    ∃ key raw reason, (key,raw) ∈ layer.bindings ∧ check ctx src key raw = .error reason ∧
      ∃ origin, event ∈ invalidEvents key (coerce (kinds.lookup key) key raw) origin reason := by
  simp only [cleanEvents, List.mem_flatMap, List.mem_reverse] at h
  obtain ⟨⟨key,raw⟩,mem,hit⟩ := h
  have input : (key,raw) ∈ layer.bindings := by
    split at mem
    · exact cli_entry_origin mem
    · exact mem
  split at hit
  · rename_i reason failed
    exact ⟨key,raw,reason,input,failed,_,hit⟩
  · contradiction

theorem local_null_event (ctx : Context) (empty : ctx.localAddresses = [])
    (v : Value) (bad : v ≠ .null) (whereFrom : String) :
    (invalidReason? ctx "local-address" v).map
      (fun reason => (invalidEvents "local-address" v whereFrom reason)[1]?) =
        some (some [.text "invalid config",.text "Must be",.null]) := by
  rw [local_empty ctx empty v bad]
  rfl

theorem local_ok {ctx : Context} {src : Source} {raw v : Value}
    (ok : check ctx src "local-address" raw = .ok v) :
    let value := browserValue src "local-address" (coerce (kinds.lookup "local-address") "local-address" raw)
    value = .null ∨ ∃ addr ∈ ctx.localAddresses, value = .text addr := by
  unfold check at ok
  dsimp only at ok
  split at ok
  · contradiction
  · exact (local_reason_valid _ _).mp (by assumption)

theorem validated_scalar (key : String) (v : Value) (group : Bindings) (editing : Bool)
    (scalar : v.slots? = none) :
    validatedGroup key (some v) group editing =
      if editing && group.isEmpty && (kinds.lookup key).any Kind.multiple then
        [(key,.undefined)]
      else group := by
  cases v <;> simp_all [validatedGroup,Value.slots?]

theorem validated_empty (key : String) (xs : List (Option Json)) (editing : Bool)
    (many : (kinds.lookup key).any Kind.multiple) :
    validatedGroup key (some (.sequence xs)) [] editing = [(key,.sequence [])] := by
  cases h : kinds.lookup key <;> simp [h] at many
  simp [validatedGroup,validatedArray,h,many]

theorem rejected_scalar (input output : Layer) (key : String) (v : Value)
    (present : input.bindings.lookup key = some v)
    (scalar : v.slots? = none)
    (many : (kinds.lookup key).any Kind.multiple)
    (rejected : ∀ x, (key,x) ∉ output.bindings) :
    (key,Value.undefined) ∈ (restoreArrays input output true).bindings := by
  have seen : key ∈ input.keys := by
    obtain ⟨prev,after,h,_⟩ := List.lookup_eq_some_iff.mp present
    simp [Layer.keys,h]
  have noGroup : output.bindings.filter (·.1 == key) = [] := by
    apply List.filter_eq_nil_iff.mpr
    rintro ⟨k,val⟩ mem
    simp only [beq_iff_eq]
    rintro rfl
    exact rejected val mem
  simp only [restoreArrays, Bool.not_true, Bool.false_and, Bool.false_eq_true, ↓reduceIte, Id.run]
  exact List.mem_flatMap.mpr ⟨key,List.mem_reverse.mpr seen,by
    simp [present,noGroup,validated_scalar _ _ _ _ scalar,many]⟩

end Vnpm.Config.Validation

namespace Vnpm.Config.Dependencies

theorem omit_iff (included excluded : List Value) (v : Value) :
    v ∈ (select included excluded).omitTypes ↔ v ∈ excluded ∧ v ∉ included := by
  simp [select]

theorem disjoint (included excluded : List Value) {v : Value}
    (h : v ∈ (select included excluded).includeTypes) :
    v ∉ (select included excluded).omitTypes := by
  simp [select] at h
  exact fun om => ((omit_iff _ _ _).mp om).2 h

end Vnpm.Config.Dependencies
