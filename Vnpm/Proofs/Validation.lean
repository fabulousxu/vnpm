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

theorem numeric_boolean (s : String) (n : Decimal)
    (parsed : Numeric.parse? (JS.trim s) = some (.number n)) :
    toBoolean (.text (JS.trim s)) = false ↔ n.mantissa = 0 := by
  simp [toBoolean,parsed]

theorem switch_numeric (s : String) (n : Decimal)
    (parsed : Numeric.parse? (JS.trim s) = some (.number n)) :
    coerce (some .switch) "save" (.text s) = .flag (n.mantissa != 0) := by
  simp [coerce,Kind.nullable,Kind.boolean,toBoolean,parsed]

theorem boolean_non_number (s : String) (invalid : Numeric.parse? s = none) :
    toBoolean (.text s) = false ↔ s = "false" ∨ s = "null" := by
  simp [toBoolean,invalid]
  by_cases bad : s = "false" <;> simp [bad]

theorem browser_numeric (s : String) (n : Decimal) (parsed : Numeric.parse? s = some (.number n)) :
    validateBrowser (.text s) = .flag (n.mantissa != 0) := by
  simp [validateBrowser,toBoolean,parsed]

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

theorem enum_shape (key : String) (options : List String) (v : Value) :
    enumMember key options v = true ↔
      (∃ s ∈ options, v = .text s) ∨
      (key = "lockfile-version" ∧ ∃ n : Decimal, n.render ∈ options ∧ v = .number n) ∨
      ("null" ∈ options ∧ v = .null) := by
  cases v <;> simp [enumMember]

theorem enum_array (key : String) (options : List String) (v : Value)
    (array : v.slots?.isSome) : enumMember key options v = false := by
  cases v <;> simp [Value.slots?,enumMember] at *

theorem enum_checked (ctx : Context) (key : String) (options : List String) (v : Value)
    (ordinaryKey : key ≠ "local-address") (listed : domains.lookup key = some options)
    (real : v ≠ .emptyList) (ok : invalidReason? ctx key v = none) :
    enumMember key options v = true := by
  cases h : enumMember key options v with
  | true => rfl
  | false =>
    simp [invalidReason?,ordinaryKey,listed,real,h] at ok
    split at ok <;> (try split at ok) <;> contradiction

theorem checked_enum (ctx : Context) (src : Source) (key : String) (options : List String)
    (raw value : Value) (ordinaryKey : key ≠ "local-address") (listed : domains.lookup key = some options)
    (real : browserValue src key (coerce (kinds.lookup key) key raw) ≠ .emptyList)
    (ok : check ctx src key raw = .ok value) :
    enumMember key options (browserValue src key (coerce (kinds.lookup key) key raw)) = true := by
  unfold check at ok
  dsimp only at ok
  split at ok
  · contradiction
  · apply enum_checked ctx key options _ ordinaryKey listed real
    assumption

theorem choice_trim (key s : String) (ordinary : key ≠ "replace-registry-host")
    (proxy : key ≠ "proxy") :
    coerce (some .choices) key (.text s) = .text (JS.trim s) := by
  simp [coerce,ordinary,proxy,Kind.nullable]

set_option maxRecDepth 4096 in
theorem kinds_count : kinds.length = 191 := by decide

set_option maxRecDepth 4096 in
set_option maxHeartbeats 2200000 in
theorem kinds_unique : (kinds.map Prod.fst).Nodup := by decide +kernel

theorem mask_check (ctx : Context) (src : Source) (raw : Value) :
    check ctx src "umask" raw =
      match Umask.validated (coerce (some .value) "umask" raw) with
      | some v => .ok v
      | none => .error (.single "octal number in range 0o000..0o777 (0..511)") := by
  have kind : kinds.lookup "umask" = some .value := by decide
  have literals : domains.lookup "umask" = none := by decide
  have url (v : Value) : checkedUrl? "umask" v = some v := by rfl
  unfold check
  simp [kind,literals,url,browserValue,invalidReason?,Kind.nullable,Kind.multiple,Umask.valid_iff]
  cases Umask.validated (coerce (some .value) "umask" raw) <;> rfl

theorem number_text (s key : String) (ordinary : key ≠ "replace-registry-host")
    (proxy : key ≠ "proxy") :
    coerce (some .number) key (.text s) =
      (Numeric.parse? (JS.trim s)).getD (.text (JS.trim s)) := by
  simp [coerce,ordinary,proxy,Kind.nullable]

theorem nullable_number_text (s key : String) (ordinary : key ≠ "replace-registry-host")
    (proxy : key ≠ "proxy") :
    coerce (some .nullableNumber) key (.text s) =
      if JS.trim s == "null" then .null
      else (Numeric.parse? (JS.trim s)).getD (.text (JS.trim s)) := by
  simp [coerce,ordinary,proxy,Kind.nullable]
  split <;> rfl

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
  simp [validatedGroup,validatedIndexed,validatedArray,h,many]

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
