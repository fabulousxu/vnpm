import Vnpm.Graph.Flags

namespace Vnpm.Graph.Flags

def rank (f : Flags) :=
  f.extraneous.toNat + f.dev.toNat + f.optional.toNat + f.devOptional.toNat + f.peer.toNat

private theorem bit_le (a b : Bool) :
    (a && b).toNat ≤ a.toNat ∧ ((a && b).toNat = a.toNat → (a && b) = a) := by
  cases a <;> cases b <;> decide

theorem meet_decreases (a b : Flags) (changed : a.meet b ≠ a) : (a.meet b).rank < a.rank := by
  have he := bit_le a.extraneous b.extraneous
  have hd := bit_le a.dev b.dev
  have ho := bit_le a.optional b.optional
  have hx := bit_le a.devOptional b.devOptional
  have hp := bit_le a.peer b.peer
  simp only [rank, meet]
  apply Nat.lt_of_not_ge
  intro h
  apply changed
  unfold meet
  rw [he.2 (by omega), hd.2 (by omega), ho.2 (by omega), hx.2 (by omega), hp.2 (by omega)]

theorem meet_order (a b c : Flags) : (a.meet b).meet c = (a.meet c).meet b := by
  simp [meet, Bool.and_comm, Bool.and_left_comm]

theorem prod_required (a src : Flags) (h : src.extraneous = false) :
    (a.meet (src.through .prod)).extraneous = false := by
  simp [meet, through, h, Kind.isPeer]

theorem optional_peer_alone (a src : Flags) :
    (a.meet (src.through .peerOptional)).extraneous = a.extraneous := by
  simp [meet, through, Kind.isPeer, Kind.isOptional]

theorem overlap (f : Flags) :
    f.trim.devOptional = true ↔ f.devOptional = true ∧ f.dev = false ∧ f.optional = false := by
  simp [trim, and_assoc]

theorem start_preserves_graph (t result : Tree) (values : Map Flags) (h : fromStart t values = .ok result) :
    result.toIndex = t.toIndex ∧ result.outgoing = t.outgoing ∧ result.incoming = t.incoming := by
  unfold fromStart at h
  simp only [Bind.bind, Except.bind, Pure.pure, Except.pure] at h
  split at h
  · contradiction
  · cases h
    exact ⟨rfl, rfl, rfl⟩

theorem calculate_preserves_graph (t result : Tree) (h : calculate t = .ok result) :
    result.toIndex = t.toIndex ∧ result.outgoing = t.outgoing ∧ result.incoming = t.incoming :=
  start_preserves_graph t result _ h

end Vnpm.Graph.Flags
