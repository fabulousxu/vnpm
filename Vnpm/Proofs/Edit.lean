import Vnpm.Config.Edit
import Vnpm.Proofs.Json

namespace Vnpm.Config.Edit

theorem trim_blank (s : String) (blank : ∀ c ∈ s.toList, JS.whitespace c = true) :
    JS.trim s = "" := by
  have noPrefix : (s.dropWhile JS.whitespace).copy = "" := by
    rw [String.Slice.copy_eq_empty_iff]
    simpa using blank
  change ((s.dropWhile JS.whitespace).dropEndWhile JS.whitespace).copy = ""
  rw [String.Slice.copy_eq_empty_iff]
  simp [noPrefix]

theorem trim_stable (s : String) (left : s.toSlice.startsWith JS.whitespace = false)
    (right : s.toSlice.endsWith JS.whitespace = false) : JS.trim s = s := by
  change ((s.toSlice.dropWhile JS.whitespace).dropEndWhile JS.whitespace).copy = s
  rw [String.Slice.dropWhile_eq_self left, String.Slice.dropEndWhile_eq_self right]
  simp

theorem inline_assignment (arg key value : String) (more tail : List String)
    (splitAt : arg.splitOn "=" = key :: value :: more) :
    pairs (arg :: tail) = (JS.trim key, JS.trim (String.intercalate "=" (value :: more))) ::
      pairs tail := by
  rw [pairs, splitAt]

theorem separate_assignment (key value : String) (tail : List String)
    (whole : key.splitOn "=" = [key]) :
    pairs (key :: value :: tail) = (JS.trim key, JS.trim value) :: pairs tail := by
  rw [pairs, whole]
  rfl

theorem trailing_assignment (key : String) (whole : key.splitOn "=" = [key]) :
    pairs [key] = [(JS.trim key, "")] := by
  rw [pairs, whole]
  simp [pairs]
  exact trim_blank _ (by simp)

/-- Every raw key consumes one or two arguments. -/
theorem pairs_length (args : List String) :
    (pairs args).length ≤ args.length ∧ args.length ≤ 2 * (pairs args).length := by
  fun_induction pairs args <;> simp only [List.length_cons, List.length_nil,
    List.length_tail] at * <;> omega

theorem remove_absent {key : String} {keys : List String} (h : key ∈ keys)
    (entries : Json.Fields) : (remove entries keys).lookup key = none := by
  apply List.lookup_eq_none_iff.mpr
  intro pair hp
  have hn := (List.mem_filter.mp hp).2
  obtain ⟨k,v⟩ := pair
  simp at hn
  apply bne_iff_ne.mpr
  change key ≠ k
  exact fun eq => hn (eq ▸ h)

theorem assign_value (entries : Json.Fields) (key value : String) :
    (assign entries key value).lookup key = if value.isEmpty then none else some (.str value) := by
  unfold assign
  split
  · exact remove_absent (List.mem_singleton_self _) _
  · exact Json.lookup_put _ _ _

theorem assign_blank (entries : Json.Fields) (rawKey rawValue : String)
    (blank : ∀ c ∈ rawValue.toList, JS.whitespace c = true) :
    (assign entries (JS.trim rawKey) (JS.trim rawValue)).lookup (JS.trim rawKey) = none := by
  rw [assign_value, trim_blank _ blank]
  rfl

theorem remove_unlisted {key : String} {keys : List String} (h : key ∉ keys)
    (entries : Json.Fields) : (remove entries keys).lookup key = entries.lookup key := by
  induction entries with
  | nil => rfl
  | cons pair xs ih =>
    obtain ⟨k,v⟩ := pair
    by_cases same : key = k
    · subst k
      simp [remove,h]
    · have different : (key == k) = false := by simpa using same
      by_cases member : k ∈ keys <;> simp [remove,member,List.lookup,different] at ih ⊢ <;> exact ih

theorem assign_other {key other : String} (h : key ≠ other) (value : String) (entries : Json.Fields) :
    (assign entries other value).lookup key = entries.lookup key := by
  unfold assign
  split
  · exact remove_unlisted (by simpa) entries
  · exact Json.lookup_put_other h _ _

theorem keep_untouched (key : String) (changes : List (String × String)) (entries : Json.Fields)
    (h : ∀ p ∈ changes, key ≠ p.1) :
    (changes.foldl (fun acc p => assign acc p.1 p.2) entries).lookup key = entries.lookup key := by
  induction changes generalizing entries with
  | nil => rfl
  | cons p rest ih =>
    rw [List.foldl_cons, ih _ (fun q mem => h q (List.mem_cons_of_mem _ mem))]
    exact assign_other (h p (List.mem_cons_self ..)) _ _

/-- The last assignment to a key stores its uncoerced text, including a
    numeric date or the word null. An empty string removes the entry. -/
theorem final_assignment (doc out : Ini.Document) (before after : List (String × String))
    (key value : String) (last : ∀ p ∈ after, key ≠ p.1)
    (ok : edit doc (.set (before ++ (key,value) :: after)) = .ok out) :
    out.entries.lookup key = if value.isEmpty then none else some (.str value) := by
  simp only [edit,setFields] at ok
  split at ok
  · contradiction
  · simp [bind, Except.bind, pure, Except.pure] at ok
    subst out
    rw [keep_untouched key after _ last, assign_value]

theorem map_values_lookup {α β : Type} (entries : List (String × α)) (key : String) (f : α → β) :
    (entries.map fun p => (p.1, f p.2)).lookup key = (entries.lookup key).map f := by
  induction entries with
  | nil => rfl
  | cons p xs ih =>
    obtain ⟨k,v⟩ := p
    by_cases eq : key = k
    · simp [eq]
    · simp [List.lookup_cons,beq_eq_false_iff_ne.mpr eq,ih]

theorem keyValues_unique (args : List String) : ((keyValues args).map Prod.fst).Nodup := by
  simpa [keyValues, List.map_map, Function.comp_def] using
    Json.object_unique ((pairs args).map fun p => (p.1, Json.str p.2))

theorem keyValues_lookup (args : List String) (key : String) :
    (keyValues args).lookup key = (pairs args).reverse.lookup key := by
  unfold keyValues
  rw [map_values_lookup _ key (fun v : Json => v.string?.getD ""),
    Json.object_lookup, ← List.map_reverse, map_values_lookup _ key Json.str]
  cases (pairs args).reverse.lookup key <;> rfl

/-- For every successful edit, the last raw assignment to a normalized
    key is the only one that can affect that key. -/
theorem edit_lookup (args : List String) (doc out : Ini.Document) (key : String)
    (ok : edit doc (.set (keyValues args)) = .ok out) :
    out.entries.lookup key = match (pairs args).reverse.lookup key with
      | none => doc.entries.lookup key
      | some v => if v.isEmpty then none else some (.str v) := by
  rw [← keyValues_lookup]
  cases found : (keyValues args).lookup key with
  | some value =>
    obtain ⟨before,after,eq,_⟩ := List.lookup_eq_some_iff.mp found
    have unique := keyValues_unique args
    rw [eq, List.map_append, List.nodup_append] at unique
    have fresh := (List.nodup_cons.mp (List.map_cons .. ▸ unique.2.1)).1
    rw [eq] at ok
    exact final_assignment _ _ _ _ _ _ (fun p mem same => fresh
      (List.mem_map.mpr ⟨p,mem,same.symm⟩)) ok
  | none =>
    have absent := List.lookup_eq_none_iff.mp found
    simp only [edit,setFields] at ok
    split at ok
    · contradiction
    · simp [bind, Except.bind, pure, Except.pure] at ok
      subst out
      exact keep_untouched _ _ _ fun p mem => bne_iff_ne.mp (absent p mem)

theorem setFields_valid {entries result : Json.Fields} {changes : List (String × String)}
    (h : setFields entries changes = .ok result) :
    ∀ p ∈ changes, keyError? p.1 = none := by
  unfold setFields at h
  split at h
  · contradiction
  · rename_i accepted
    exact List.findSome?_eq_none_iff.mp accepted

theorem user_permissions : Location.user.permissions.flags = 384 := by decide

end Vnpm.Config.Edit
