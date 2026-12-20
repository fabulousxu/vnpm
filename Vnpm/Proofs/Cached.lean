import Vnpm.Proofs.Flags
import Vnpm.Graph.Cached

namespace Vnpm.Graph.Cached

theorem allowed_iff (opts : Options) (force : Bool) :
    allowed opts force = true ↔ opts.global = false ∧ force = false := by
  simp [allowed]

theorem require_loaded (opts : Options) (s : Lockfile.State) (root : Node) (locals : Map Json)
    (h : s.options.hidden = false ∨ s.loaded = false) :
    build opts s root locals = .error ⟨"ENOLOCK", "hidden lock is unavailable"⟩ := by
  rcases h with h | h <;> simp [build, h] <;> rfl

theorem restart_preserves_graph (t result : Tree) (h : Flags.restart t = .ok result) :
    result.toIndex = t.toIndex ∧ result.outgoing = t.outgoing ∧ result.incoming = t.incoming :=
  Flags.start_preserves_graph t result _ h

end Vnpm.Graph.Cached
