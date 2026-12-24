import Vnpm.Config.Editor

namespace Vnpm.Config.Editor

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
