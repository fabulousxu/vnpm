import Vnpm.Api.ConfigProjection

namespace Vnpm.Api.ConfigProjection

theorem lowercase (c : Char) (rest : List Char) (small : c.isLower = true) :
    convert ('-' :: c :: rest) = c.toUpper :: convert rest := by
  simp [convert,small]

theorem keep_dash (c : Char) (rest : List Char) (other : c.isLower = false) :
    convert ('-' :: c :: rest) = '-' :: convert (c :: rest) := by
  rw [convert]
  simp [other]

theorem length_bound (cs : List Char) : (convert cs).length ≤ cs.length := by
  fun_induction convert cs <;> simp_all <;> omega

theorem verbatim_iff (key : String) :
    registry key = true ↔ key.startsWith "//" = true ∨
      (key.toLower.endsWith ":registry" = true ∧
        '@' ∈ key.toList.reverse.takeWhile (!lineBreak ·)) := by
  simp [registry]

theorem scope_required (key : String) (nonRegistry : key.startsWith "//" = false)
    (copied : registry key = true) : '@' ∈ key.toList := by
  have last := ((verbatim_iff key).mp copied).resolve_left (by simp [nonRegistry])
  exact List.mem_reverse.mp ((List.takeWhile_prefix _).subset last.2)

theorem certificates_source (s raw : String) :
    s ∈ certificates raw ↔
      ∃ piece ∈ sections raw, (piece.dropWhile JS.whitespace).toString ++ delimiter = s := by
  simp [certificates]

theorem no_blank_cert (s raw : String) (present : s ∈ sections raw) :
    JS.trim s ≠ "" := by
  have h := (List.mem_filter.mp present).2
  simpa using h

theorem exclusion_iff (k : String) (xs : List String) :
    k ∈ exclusions xs ↔
      (∃ part, (∃ row ∈ xs, part ∈ row.splitOn ",") ∧ JS.trim part = k) ∧ k ≠ "" := by
  simp [exclusions]

theorem only_nonempty (xs : List String) : "" ∉ exclusions xs := by
  simp [exclusion_iff]

theorem progress (a b dumb : Bool) :
    plan (.arr [.str "progress",.bool a,.bool b,.bool dumb]) = .ok (.bool true) ↔
      a = true ∧ b = true ∧ dumb = false := by
  cases a <;> cases b <;> cases dumb <;> simp [plan,ConfigCatalog.terminal,Config.OutputStreams.progressCapable]

end Vnpm.Api.ConfigProjection
