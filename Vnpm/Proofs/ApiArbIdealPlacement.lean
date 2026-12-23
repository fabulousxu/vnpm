import Vnpm.Api.ArbIdealPlacement
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealPlacement
open ArbDecision Resolver.Ideal

theorem wire_broken (read : String → Bool) :
    follow read (rules.get "broken") =
      .bool (read "invalid" && read "clear") := by
  change follow read (broken.encode id Json.bool) = _
  simp [broken,ArbNodeFlags.wire_any]

theorem wire_link (read : String → Bool) :
    follow read (rules.get "link") =
      .bool (read "present" && read "link" && read "target") := by
  change follow read (link.encode id Json.bool) = _
  simp [link,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_incoming (read : String → Bool) :
    follow read (rules.get "incoming") = .str (
      if read "seen" && (read "saving" || (read "readOnly" && read "requested")) then "retry"
      else if read "absent" then "add" else "keep") := by
  change follow read (incoming.encode id Json.str) = _
  rw [ArbEdge.follow_correct incoming id Json.str read (by intro; rfl)]
  change Json.str (incoming.run read) = _
  cases h : read "seen" <;>
    simp [incoming,ArbNodeFlags.requireAll_run,ArbNodeFlags.alternatives_run,Tree.run,h]

theorem unseen_no_save (read : String → Bool) (unseen : read "seen" = false) :
    incoming.trace read = ["seen","absent"] ∧
      follow read (rules.get "incoming") = .str (if read "absent" then "add" else "keep") := by
  cases h : read "absent" <;> simp [incoming,requireAll,Tree.trace,wire_incoming,unseen,h]

theorem save_shortcut (read : String → Bool) (seen : read "seen") (save : read "saving") :
    incoming.trace read = ["seen","saving"] ∧
      follow read (rules.get "incoming") = .str "retry" := by
  simp [incoming,requireAll,alternatives,Tree.trace,wire_incoming,seen,save]

def facts (seen save requested : Bool) : String → Bool
  | "seen" => seen
  | "absent" => !seen
  | "saving" => save
  | "readOnly" => !save
  | _ => requested

theorem resolver_recheck (seen save requested : Bool) :
    follow (facts seen save requested) (rules.get "incoming") =
      .str (if seen then (if recheckSource false save requested then "retry" else "keep") else "add") := by
  rw [wire_incoming]
  cases seen <;> cases save <;> simp [facts,recheckSource]

theorem replaced_pending (w : Work) (loc : String) (save requested : Bool) :
    let next := w.enqueue loc (recheckSource true save requested)
    next.seen.contains loc = false ∧ loc ∈ next.pending := by
  simp [Work.enqueue,recheckSource]
  split <;> simp_all

theorem no_revisit (w : Work) (loc : String) (done : w.seen.contains loc) :
    w.enqueue loc (recheckSource false false false) = w := by
  simp [Work.enqueue,recheckSource,done]

end Vnpm.Api.ArbIdealPlacement
