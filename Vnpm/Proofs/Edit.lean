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
