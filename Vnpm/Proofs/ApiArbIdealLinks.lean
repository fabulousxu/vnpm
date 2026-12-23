import Vnpm.Api.ArbIdealLinks
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealLinks
open ArbDecision Resolver.Ideal

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "unplaced" || (read "external" && read "nofollow")) := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any]

theorem wire_queue (read : String → Bool) :
    follow read (rules.get "queue") =
      .bool ((read "follow" && read "orphan" && read "detached") || read "unseen") := by
  change follow read (queue.encode id Json.bool) = _
  simp [queue,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_unseen (read : String → Bool) :
    follow read (rules.get "unseen") =
      .bool ((read "parent" || read "fsParent") && read "fresh") := by
  change follow read (unseen.encode id Json.bool) = _
  rw [ArbEdge.follow_correct unseen id Json.bool read (by intro; rfl)]
  change Json.bool (unseen.run read) = _
  simp [unseen,ArbNodeFlags.alternatives_run,Tree.run]

theorem detached_ignored (read : String → Bool) (detached : read "unplaced") :
    skip.trace read = ["unplaced"] ∧ follow read (rules.get "skip") = .bool true := by
  simp [skip,anyOf,alternatives,requireAll,Tree.trace,detached,wire_skip]

theorem parent_shortcut (read : String → Bool) (attached : read "parent") :
    unseen.trace read = ["parent","fresh"] ∧ follow read (rules.get "unseen") = .bool (read "fresh") := by
  cases h : read "fresh" <;> simp [unseen,alternatives,requireAll,Tree.trace,attached,h,wire_unseen]

theorem parentless_follow (read : String → Bool) (enabled : read "follow")
    (orphan : read "orphan") (detached : read "detached") :
    queue.trace read = ["follow","orphan","detached"] ∧ follow read (rules.get "queue") = .bool true := by
  simp [queue,anyOf,alternatives,requireAll,Tree.trace,enabled,orphan,detached,wire_queue]

def facts (enabled : Bool) (target : Graph.Node) : String → Bool
  | "unplaced" => false
  | "external" => !target.search.contains ""
  | _ => !enabled

theorem eligible (enabled : Bool) (target : Graph.Node) :
    follow (facts enabled target) (rules.get "skip") = .bool (!(enabled || target.search.contains "")) := by
  rw [wire_skip]
  simp [facts,Bool.and_comm]

theorem resolve_one (w : Work) (loc : String) (link target : Graph.Node) (enabled : Bool)
    (only : w.links = [loc]) (placed : w.tree.node? loc = some link)
    (found : link.link.bind w.tree.node? = some target) :
    w.resolveLinks enabled =
      match follow (facts enabled target) (rules.get "skip") with
      | .bool false => ({ w with links := [] } : Work).enqueue target.location
      | _ => { w with links := [] } := by
  rw [eligible]
  cases enabled <;> by_cases hit : "" ∈ target.search <;>
    simp [Work.resolveLinks,only,placed,found,hit]

end Vnpm.Api.ArbIdealLinks
