import Vnpm.Registry.ReleasePolicy

namespace Vnpm.Registry.Exclusion

theorem needs_segment (name stem : String) (literal : stem ≠ "**") :
    accepts [stem,"**"] [name] = false := by
  rw [accepts]
  simp [move, step]

theorem empty_suffix (head : String) (tail : List String) :
    accepts (head :: tail) [] = false := by
  simp [accepts]

theorem single_globstar (name : String) (shown : name.startsWith "." = false) :
    accepts ["**"] [name] = true := by
  simp [accepts,move,step,shown]

theorem scope (scope name : String) (literal : scope ≠ "**")
    (matchScope : NameSegment.accepts scope scope = true) (shown : name.startsWith "." = false) :
    accepts [scope,"**"] [scope,name] = true := by
  simp [accepts,move,step,matchScope,shown]

theorem nonempty_segment (p : String) (normal : p ≠ "**") (present : p.isEmpty = false)
    (rest : List String) : step "" (p :: rest) = [] := by
  simp [step,present]

theorem trailing_guard (name n pattern : String) (different : pattern ≠ name)
    (splitName : parts name = [n])
    (splitPattern : ∀ pat ∈ NameBrace.expand pattern,
      ∃ stem, stem ≠ "**" ∧ compile pat = [stem,"**"]) :
    ReleasePolicy.exempt name [pattern] = false := by
  have noMatch : ∀ pat ∈ NameBrace.expand pattern, accepts (compile pat) [n] = false := by
    intro pat member
    obtain ⟨s, hs, e⟩ := splitPattern pat member
    rw [e]
    exact needs_segment _ _ hs
  simp [ReleasePolicy.exempt,ReleasePolicy.matchesName,matchesGlob,splitName,
    different,List.any_eq_false]
  exact fun _ _ => noMatch

end Vnpm.Registry.Exclusion
