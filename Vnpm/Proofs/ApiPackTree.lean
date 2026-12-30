import Vnpm.Api.PackTree
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Proofs.Bundles

namespace Vnpm.Api.PackTree

open ArbDecision Vnpm.Archive

theorem included (read : Field → Bool) :
    rule.run read = true ↔ read .edge = true ∧ read .peer = false ∧
      read .dev = false ∧ read .child = true := by
  cases a : read .edge <;> cases b : read .peer <;> cases c : read .dev <;>
    simp [rule,Tree.run,a,b,c]

theorem wire_included (read : String → Bool) :
    follow read (rule.encode Field.key Json.bool) = Json.bool true ↔
      read "edge" = true ∧ read "peer" = false ∧ read "dev" = false ∧ read "child" = true := by
  rw [ArbEdge.follow_correct rule Field.key Json.bool read (fun _ => rfl)]
  exact (Json.bool.injEq ..).to_iff.trans (included (read ∘ Field.key))

theorem child_lookup (read : Field → Bool) :
    Field.child ∈ rule.trace read ↔
      read .edge = true ∧ read .peer = false ∧ read .dev = false := by
  cases a : read .edge <;> cases b : read .peer <;> cases c : read .dev <;>
    simp [rule,Tree.trace,a,b,c]

theorem allowed_slot (name loc : String) (ok : slot name loc = true) :
    Package.Name.validOld name = true ∧ Bundles.allowed loc = true ∧
      (loc = Graph.Location.dependency "" name ∨
        loc.endsWith ("/" ++ Graph.Location.dependency "" name) = true) := by
  simp only [slot,Bool.and_eq_true,Bool.or_eq_true,beq_iff_eq] at ok
  exact ⟨ok.1.1,ok.2,ok.1.2⟩

theorem checked_target (root name path dest : String) (link : Bool) (pkg : Json)
    (n : Graph.Node) (ok : target root name path dest link pkg = .ok n) :
    n.location = Config.Path.relative root path ∧ n.target = Config.Path.relative root dest ∧
    slot name n.location = true ∧ Bundles.allowed n.target = true ∧
    n.isLink = link ∧ n.pkg = pkg := by
  unfold target at ok
  dsimp only at ok
  split at ok
  · contradiction
  rename_i good
  simp [pure,Except.pure] at ok
  subst n
  cases link <;> simp [Graph.Node.create,Graph.Node.target,Graph.Node.isLink] at good ⊢
  all_goals grind

theorem checked_directory (root name path dest : String) (link : Bool) (pkg : Json)
    (n : Graph.Node) (ok : target root name path dest link pkg = .ok n) :
    Bundles.directory n = .ok (Config.Path.relative root dest) := by
  obtain ⟨_,physical,h,safe,_⟩ := checked_target root name path dest link pkg n ok
  have dir := (allowed_slot name n.location h).2.1
  rw [← physical]
  simp [Bundles.directory,dir,safe]

end Vnpm.Api.PackTree
