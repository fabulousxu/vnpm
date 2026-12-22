import Vnpm.Api.Calls

namespace Vnpm.Api.Calls

theorem accepted (n : Nat) (tag : String) (data : Json) (method : String) (args : Json) :
    parse n tag data = some (.invoke method args) ↔
    tag = "call" ∧ data = .arr [.str (toString n), .str method, args] := by
  unfold parse
  split <;> simp_all <;> split <;> simp_all <;> grind

theorem finished (n : Nat) (tag : String) (data : Json) :
    parse n tag data = some .close ↔ tag = "close" ∧ data = .str (toString n) := by
  unfold parse
  split <;> simp_all <;> split <;> simp_all <;> grind

theorem disjoint (n m : Nat) (r : Result) : reply n r ≠ closed m := by
  simp [reply,closed]

theorem response (n : Nat) (r : Result) (id : String) (payload : Json) :
    reply n r = .arr [.str id,payload] ↔ toString n = id ∧ answer r = payload := by
  simp [reply]

end Vnpm.Api.Calls
