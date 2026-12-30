import Vnpm.Commands.Query

namespace Vnpm.Graph.Query

theorem prefer_max (n m : Node) : rank (prefer n m) = max (rank n) (rank m) := by
  unfold prefer
  split <;> omega

theorem prefer_target (n m : Node) (h : n.target = m.target) :
    (prefer n m).target = n.target := by
  unfold prefer
  split <;> simp [h]

theorem repeated_target (r : Response) (n : Node) (real : synthetic n.location = false)
    (nonroot : n.target ≠ "") (i : Nat) (seen : r.seen[n.target]? = some i) :
    (r.add n).rows.size = r.rows.size := by
  simp [Response.add, seen, real, String.isEmpty_iff, nonroot]

theorem first_target (r : Response) (n : Node) (real : synthetic n.location = false)
    (nonroot : n.target ≠ "") (missing : r.seen[n.target]? = none) :
    (r.add n).seen[n.target]? = some r.rows.size ∧
    (r.add n).rows = r.rows.push n := by
  simp [Response.add, missing, real, String.isEmpty_iff, nonroot]

theorem captured_missing (r : Response) (node : Node) (item : Subject)
    (missing : synthetic node.location) :
    (r.capture node item).rows = r.rows.push node ∧
    (r.capture node item).subject r.rows.size node = item ∧
    ∀ (i : Nat) (old : Node), i < r.rows.size →
      (r.capture node item).subject i old = r.subject i old := by
  simp [Response.capture,Response.subject,Response.add,missing]
  intro i old h
  simp [Std.HashMap.getElem?_insert, Nat.ne_of_gt h]

theorem captured_real (r : Response) (node : Node) (item : Subject)
    (real : synthetic node.location = false) :
    r.capture node item = r.add node := by
  simp [Response.capture,real]

end Vnpm.Graph.Query

namespace Vnpm.QueryCommand

theorem expectResults_iff (want : Bool) (count : Nat) :
    expectResults want count = none ↔ (want = true ↔ count ≠ 0) := by
  cases want <;> simp [expectResults]

end Vnpm.QueryCommand
