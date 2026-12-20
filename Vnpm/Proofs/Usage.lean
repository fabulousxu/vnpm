import Vnpm.CLI.Usage

namespace Vnpm.CLI

theorem lookupDoc_sound {parent name : String} {doc : CommandDoc}
    (h : lookupDoc? parent name = some doc) :
    doc ∈ commandDocs ∧ doc.parent = parent ∧ doc.name = name := by
  unfold lookupDoc? at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

/-- A help request never routes to execution, even with unknown subcommands. -/
theorem route_help_no_run (doc target : CommandDoc) (raw parent : String)
    (args rest : List String) :
    route true doc raw args parent ≠ .run target rest := by
  unfold route
  split
  · simp
  · dsimp only
    split
    · simp
    · split <;> simp

end Vnpm.CLI
