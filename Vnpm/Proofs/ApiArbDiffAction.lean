import Vnpm.Api.ArbDiffAction
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbDiffAction
open ArbDecision Install

theorem early_wire (read : String → Bool) :
    follow read (rules.get "early") = .str (early.run read) :=
  ArbEdge.follow_correct early id Json.str read (by intro; rfl)

theorem stable_wire (read : String → Bool) :
    follow read (rules.get "stable") = .bool (stable.run read) :=
  ArbEdge.follow_correct stable id Json.bool read (by intro; rfl)

theorem absent_ideal (read : String → Bool) (absent : read "ideal" = false) :
    follow read (rules.get "early") = .str "REMOVE" ∧ early.trace read = ["ideal"] := by
  simp [early_wire,early,Tree.run,Tree.trace,absent,Action.label]

theorem absent_actual (read : String → Bool) (ideal : read "ideal" = true)
    (actual : read "actual" = false) :
    follow read (rules.get "early") = .str (if read "bundled" then "" else "ADD") := by
  cases h : read "bundled" <;> simp [early_wire,early,Tree.run,ideal,actual,h,Action.label]

theorem root (read : String → Bool) (ideal : read "ideal" = true)
    (actual : read "actual" = true) (roots : read "roots" = true) :
    early.trace read = ["ideal","actual","roots"] ∧ follow read (rules.get "early") = .str "" := by
  simp [early_wire,early,Tree.run,Tree.trace,ideal,actual,roots]

theorem metadata_iff (read : String → Bool) :
    stable.run read = ((read "unrecorded" && read "bins" && read "resolved") ||
      (read "matches" && read "bins")) := by
  simp [stable,ArbNodeFlags.anyOf_run,Bool.and_assoc]

theorem missing_bin (read : String → Bool) (missing : read "bins" = false) :
    follow read (rules.get "stable") = .bool false := by
  simp [stable_wire,metadata_iff,missing]

/-- Supply exactly the CLI's observations for two existing packages.
    The host's separate SSRI implementation is checked by differential tests. -/
def observations (a b : Identity) (roots removed bins : Bool) : String → Bool
  | "ideal" | "actual" => true
  | "roots" => roots
  | "version" => a.version == b.version
  | "patch" => a.patch == b.patch
  | "kept" => !removed
  | "bins" => bins
  | "unrecorded" => a.integrity.isEmpty && b.integrity.isEmpty
  | "resolved" => a.resolved == b.resolved
  | "matches" => Integrity.equivalent (Integrity.parse a.integrity) (Integrity.parse b.integrity)
  | _ => false

theorem metadata_agrees (a b : Identity) (roots removed bins : Bool) :
    stable.run (observations a b roots removed bins) = (bins && a.same b) := by
  rw [metadata_iff]
  by_cases both : a.integrity = "" ∧ b.integrity = ""
  · have none : Integrity.parse "" = [] := by
      rw [Integrity.parse,String.splitToList,String.splitAux]
      have e : String.Pos.Raw.atEnd "" 0 = true := by decide
      have f : String.Pos.Raw.extract "" 0 0 = "" := by decide
      have bad : Integrity.parseHash "" = none := by
        have name := (String.append_eq_empty_iff.mp (String.takeWhile_append_dropWhile
          (s := "") (pat := fun c : Char => c != '-'))).1
        simp [Integrity.parseHash,Integrity.algorithms,Integrity.Algorithm.label,name]
      simp [e,f,bad]
    have empty : "".isEmpty = true := by decide
    simp [observations, Identity.same,both.1,both.2,empty,none,Integrity.equivalent]
  · simp [observations,Identity.same,both,Bool.and_comm]

theorem existing_agrees (a b : Identity) (roots bundled removed bins : Bool) :
    let read := observations a b roots removed bins
    (if early.run read == "inspect" then
        if stable.run read then "" else Action.change.label
      else early.run read) =
      ((action (some a) (some b) roots bundled removed bins).map Action.label).getD "" := by
  dsimp only
  rw [metadata_agrees]
  simp [early,Tree.run,ArbNodeFlags.requireAll_run,observations,action,Action.label]
  by_cases hv : a.version = b.version <;> by_cases hp : a.patch = b.patch <;>
    cases roots <;> cases removed <;> simp [hv,hp,Action.label]
  cases bins <;> cases a.same b <;> rfl

end Vnpm.Api.ArbDiffAction
