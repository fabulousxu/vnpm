import Vnpm.Api.ArbNodeRelations
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbNodeRelations
open ArbDecision

theorem wire_identity (read : String → Bool) :
    follow read (rules.get "identity") = .str (identity.run read) :=
  ArbEdge.follow_correct identity id Json.str read (by intro; rfl)

theorem self_first (read : String → Bool) (self : read "self" = true) :
    follow read (rules.get "identity") = .str "yes" ∧ identity.trace read = ["self"] := by
  simp [wire_identity,identity,Tree.run,Tree.trace,self]

theorem link_target (read : String → Bool) (diff : read "self" = false)
    (name : read "name") (link : read "link") (other : read "otherLink") :
    follow read (rules.get "identity") = .str "target" ∧
      identity.trace read = ["self","name","link","otherLink"] := by
  simp [wire_identity,identity,Tree.run,Tree.trace,diff,name,link,other]

theorem content_priority (read : String → Bool) :
    content.run read = if read "leftRoot" && read "rightRoot" then "path"
      else if read "leftHash" && read "rightHash" then "integrity"
      else if read "leftURL" && read "rightURL" then "resolved"
      else if read "leftName" && read "rightName" && read "sameName" &&
        read "leftVersion" && read "rightVersion" then "version" else "last" := by
  simp [content,manifest,ArbNodeFlags.requireAll_run,Tree.run,Bool.and_assoc]

def attributes (a b : Graph.Node) : String → Bool
  | "name" => b.name == a.name
  | "leftRoot" => a.isRoot
  | "rightRoot" => b.isRoot
  | "leftHash" => !a.integrity.isEmpty
  | "rightHash" => !b.integrity.isEmpty
  | "leftURL" => !a.resolved.isEmpty
  | "rightURL" => !b.resolved.isEmpty
  | "leftName" => !a.packageName.isEmpty
  | "rightName" => !b.packageName.isEmpty
  | "sameName" => a.packageName == b.packageName
  | "leftVersion" => !a.version.isEmpty
  | "rightVersion" => !b.version.isEmpty
  | _ => false

def compareField (a b : Graph.Node) : Json → Bool
  | .str "path" => a.path == b.path
  | .str "integrity" => a.integrity == b.integrity
  | .str "resolved" => a.resolved == b.resolved
  | .str "version" => a.version == b.version
  | _ => false

/-- Truthiness of the chosen field for distinct ordinary graph nodes.
    For this channel, "last" is always a failed manifest comparison. -/
theorem graph_content (a b : Graph.Node) :
    compareField a b (follow (attributes a b) (rules.get "identity")) =
      Resolver.sameContent a b := by
  rw [wire_identity]
  simp only [identity,Tree.run,content_priority]
  simp [attributes,Resolver.sameContent,eq_comm (a := b.name)]
  repeat' split
  all_goals simp_all [compareField]
  rename_i missing
  intro named names versioned versions
  exact versioned (versions.trans (missing named (names ▸ named) names versioned))

theorem candidate_guard (read : String → Bool) :
    follow read (rules.get "candidate") = .bool (read "name" && read "package" &&
      (!read "deps" || (if read "incoming" then read "equal" else read "absent"))) := by
  change follow read (candidate.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (candidate.run read) = _
  cases d : read "deps" <;> cases i : read "incoming" <;>
    simp [candidate,ArbNodeFlags.requireAll_run,Tree.run,d,i,ArbNodeFlags.anyOf_run,Bool.and_assoc]

theorem reachability (read : String → Bool) :
    follow read (rules.get "keep") = .bool (read "other" && read "valid") := by
  change follow read (keep.encode id Json.bool) = _
  simp [keep,ArbNodeFlags.wire_any]

theorem permit_guard (read : String → Bool) :
    follow read (rules.get "permits") = .bool ((read "nested" && read "sibling" &&
      read "peer" && read "ignored") || read "internal" || read "satisfied") := by
  change follow read (permits.encode id Json.bool) = _
  simp [permits,ArbNodeFlags.wire_any,Bool.and_assoc,Bool.or_assoc]

theorem preferred_rule (read : String → Bool) :
    preferred.run read = (read "prefer" || read "equal" ||
      (read "ordinary" && read "newer") || read "explicit") := by
  simp [preferred,ArbNodeFlags.anyOf_run,Bool.or_assoc]

theorem dedupe_guard (read : String → Bool) :
    follow read (rules.get "dedupe") =
      .bool (read "unbundled" && read "parent" && read "grand" &&
        (read "unused" || (read "found" && (read "same" ||
          (read "replace" && preferred.run read))))) := by
  change follow read (dedupe.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (dedupe.run read) = _
  simp only [dedupe,ArbNodeFlags.requireAll_run,Tree.run]
  cases u : read "unused" <;> cases f : read "found" <;> cases s : read "same" <;>
    cases r : read "replace" <;> simp [Bool.and_assoc]

theorem comparisons (a b : Graph.Node) (result : Ordering)
    (ok : Resolver.compareVersions a b = some result) :
    plan (.arr [.str "eq",.str "string",.str a.version,.str "string",.str b.version]) =
      .ok (.bool (result == .eq)) ∧
    plan (.arr [.str "gt",.str "string",.str a.version,.str "string",.str b.version]) =
      .ok (.bool (result == .gt)) := by
  unfold Resolver.compareVersions at ok
  cases ha : SemVer.parse a.version <;> cases hb : SemVer.parse b.version <;>
    simp [ha,hb] at ok
  subst result
  simp [plan,order,version,ha,hb,bind,Except.bind,pure,Except.pure]

end Vnpm.Api.ArbNodeRelations
