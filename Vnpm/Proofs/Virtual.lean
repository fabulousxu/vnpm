import Vnpm.Graph.Virtual
import Vnpm.Proofs.Flags

namespace Vnpm.Graph.Virtual

theorem link_exists (opts : Options) (nodes : Map Node) (loc target : String) (n : Node)
    (h : link opts nodes loc target = .ok n) :
    n.location = loc ∧ n.link = some target ∧
      ∃ child, nodes[target]? = some child ∧ n.pkg = child.pkg := by
  cases found : nodes[target]? <;> simp [link, found] at h
  cases h
  simp [Node.create]

theorem missing_reported (opts : Options) (nodes : Map Node) (loc target : String)
    (h : nodes[target]? = none) :
    link opts nodes loc target = .error (missing loc target) := by
  rw [link, h]
  rfl

theorem no_virtual_without_lock (opts : Options) (state : Lockfile.State) (pkg : Json)
    (locals : Map Json) (h : state.loaded = false) :
    ∃ err, build opts state pkg locals = .error err ∧ err.code = "ENOLOCK" := by
  simp [build, Lockfile.requireVirtual, h, Bind.bind, Except.bind]

theorem restore_preserves_graph (t result : Tree) (s : Lockfile.State)
    (h : restore t s = .ok result) :
    result.toIndex = t.toIndex ∧ result.outgoing = t.outgoing ∧ result.incoming = t.incoming := by
  cases test : suspect t s with
  | error e => simp [restore, test, Bind.bind, Except.bind] at h
  | ok changed =>
    cases changed
    · simp [restore, test, Bind.bind, Except.bind, Pure.pure, Except.pure] at h
      subst result
      exact ⟨rfl, rfl, rfl⟩
    · apply Flags.calculate_preserves_graph
      simpa [restore, test, Bind.bind, Except.bind] using h

end Vnpm.Graph.Virtual
