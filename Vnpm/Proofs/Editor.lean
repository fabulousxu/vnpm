import Vnpm.Config.Editor

namespace Vnpm.Config.Editor

theorem words_gap (left right : List Char) (gap : Char) (space : JS.whitespace gap = true) :
    words (left ++ gap :: right) = words left ++ words right := by
  simp [words,List.splitOnP_append_cons left right space]

theorem words_blank (s : List Char) (blank : ∀ c ∈ s, JS.whitespace c = true) :
    words s = [] := by
  induction s with
  | nil => simp [words]
  | cons c cs ih =>
    rw [← List.nil_append (c :: cs), words_gap _ _ _ (blank c (by simp))]
    rw [ih fun x h => blank x (List.mem_cons_of_mem c h)]
    simp [words]

theorem words_atom (s : List Char) (nonempty : s ≠ [])
    (atom : ∀ c ∈ s, JS.whitespace c = false) : words s = [String.ofList s] := by
  simp [words,List.splitOnP_eq_singleton atom,nonempty]

theorem words_separated (a b rest : List Char) (gap : Char) (one : JS.whitespace gap = true)
    (more : ∀ c ∈ rest, JS.whitespace c = true) :
    words (a ++ gap :: (rest ++ b)) = words a ++ words b := by
  rw [words_gap _ _ gap one]
  suffices words (rest ++ b) = words b by rw [this]
  induction rest with
  | nil => rfl
  | cons c cs ih =>
    rw [List.cons_append, ← List.nil_append (c :: _),words_gap _ _ _ (more c (by simp))]
    rw [ih fun x h => more x (List.mem_cons_of_mem c h)]
    simp [words]

theorem invocation_blank (editor path : String)
    (blank : ∀ c ∈ editor.toList, JS.whitespace c = true) : invocation editor path = none := by
  simp [invocation,words_blank _ blank]

theorem invocation_split (name args path : String) (gap : Char)
    (nonempty : name.toList ≠ []) (atom : ∀ c ∈ name.toList, JS.whitespace c = false)
    (space : JS.whitespace gap = true) :
    invocation (name ++ String.singleton gap ++ args) path =
      some ⟨name,words args.toList ++ [path]⟩ := by
  simp [invocation, List.append_assoc, words_gap _ _ _ space, words_atom _ nonempty atom]

theorem invocation_path {editor path : String} {cmd : Invocation}
    (h : invocation editor path = some cmd) : cmd.args.getLast? = some path := by
  simp [invocation] at h
  split at h
  · injection h with eq
    subst cmd
    simp
  · contradiction

theorem lines_commented (ctx : Context) {line : String} {progress : Bool}
    (h : line ∈ optionLines ctx progress) :
    ∃ text, line = "; " ++ text := by
  obtain ⟨p, _, hp⟩ := List.mem_map.mp h
  subst line
  exact ⟨_, rfl⟩

end Vnpm.Config.Editor
