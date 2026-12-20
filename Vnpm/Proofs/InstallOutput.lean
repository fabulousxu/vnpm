import Vnpm.Install.Output

namespace Vnpm.Install.Output

open Graph

theorem removed_count (s : Summary) (n : Node) (present : Bool) :
    (count s (.remove n) present).remove.size = s.remove.size + 1 ∧
    (count s (.remove n) present).add = s.add ∧
    (count s (.remove n) present).change = s.change := by
  simp [count]

theorem absent_not_counted (s : Summary) (n : Node) (ordinary : n.inStore = false) :
    count s (.add n) false = s := by
  simp [count, ordinary]

theorem json_time_independent (cfg : Config.Layers) (p : Diff.Plan) (s : Summary)
    (json : cfg.flag "json" = true) (a b : Nat) (dry : Bool) :
    display cfg p s a dry = display cfg p s b dry := by
  simp [display, json]

end Vnpm.Install.Output
