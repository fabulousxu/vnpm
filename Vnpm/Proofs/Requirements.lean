import Vnpm.Resolver.Requirements

namespace Vnpm.Resolver

open Graph

theorem optional_peer_missing (t : Tree) (s : Settings) (failures : Locations) (e : Edge)
    (peer : e.kind = .peerOptional) (absent : e.dest = none) (outside : bundled t e = false) :
    problem t s failures e = s.requestedEdge e := by
  simp [problem, peer, absent, outside]

theorem failed_not_retried (t : Tree) (s : Settings) (failures : Locations) (e : Edge) (n : Node)
    (dest : e.dest.bind t.node? = some n) (failed : n.location ∈ failures) :
    problem t s failures e = false := by
  simp [problem, dest, failed]

theorem workspace_retained (t : Tree) (s : Settings) (failures : Locations) (e : Edge) (n : Node)
    (dest : e.dest.bind t.node? = some n) (member : n.workspace = true) (valid : e.problem = none) :
    problem t s failures e = false := by
  simp [problem, dest, member, valid]

theorem omitted_top (t : Tree) (n : Node) (kinds : List String) (h : shouldOmit t n kinds = true) :
    ∃ p, top? t n = some p ∧ (p.isRoot = true ∨ p.workspace = true) := by
  cases htop : top? t n <;> simp [shouldOmit, htop] at h ⊢
  exact h.2

theorem forced_optional (s : Settings) (n : Node)
    (unsupported : Package.Platform.platformOk n.pkg s.target = false) :
    compatible {s with placement.force := true} n = false := by
  simp [compatible, unsupported]

end Vnpm.Resolver
