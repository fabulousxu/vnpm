import Vnpm.Api.ArbRebuildQueue
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbRebuildQueue
open ArbDecision Lifecycle

theorem wire_owner (read : String → Bool) :
    follow read (rules.get "owner") =
      .bool (read "project" || read "rootTarget" || read "self" || read "workspace" ||
        read "targetWorkspace" || read "managed" || read "listed") := by
  change follow read (owner.encode id Json.bool) = _
  simp [owner,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "owner" || read "trash" || (read "link" && read "store") || read "payload") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem owner_short (read : String → Bool) (h : read "owner") :
    skip.trace read = ["owner"] ∧ follow read (rules.get "skip") = .bool true := by
  simp [skip,anyOf,alternatives,requireAll,Tree.trace,h,wire_skip]

theorem wire_allowed (read : String → Bool) :
    follow read (rules.get "allowed") = .bool
      (read "all" || (!read "payload" && (read "workspace" || read "approved"))) := by
  change follow read (allowed.encode id Json.bool) = _
  rw [ArbEdge.follow_correct allowed id Json.bool read (by intro; rfl)]
  change Json.bool (allowed.run read) = _
  cases a : read "all" <;> cases b : read "payload" <;>
    simp [allowed,Tree.run,ArbNodeFlags.anyOf_run,a,b]

theorem payload_short (read : String → Bool) (normal : read "all" = false)
    (h : read "payload") :
    allowed.trace read = ["all","payload"] ∧ follow read (rules.get "allowed") = .bool false := by
  simp [allowed,Tree.trace,normal,h,wire_allowed]

def fields (o : Build.Settings) (x : Build.Item) : String → Bool
  | "all" => o.bypass
  | "payload" => x.payload
  | "workspace" => o.trustWorkspace && x.node.workspace
  | _ => AllowScripts.verdict x.identity o.entries == some true

theorem cli_policy (o : Build.Settings) (x : Build.Item) :
    follow (fields o x) (rules.get "allowed") = .bool (Build.allowed o x) := by
  rw [wire_allowed]
  rfl

theorem wire_enqueue (read : String → Bool) :
    follow read (rules.get "enqueue") =
      .bool (read "present" && (read "bin" || read "allowed")) := by
  change follow read (enqueue.encode id Json.bool) = _
  rw [ArbEdge.follow_correct enqueue id Json.bool read (by intro; rfl)]
  change Json.bool (enqueue.run read) = _
  cases h : read "present" <;> simp [enqueue,Tree.run,ArbNodeFlags.anyOf_run,h]

theorem bin_independent (read : String → Bool) (h : read "bin") :
    follow read (rules.get "enqueue") = .bool (read "present") ∧ "allowed" ∉ enqueue.trace read := by
  cases p : read "present" <;>
    simp [wire_enqueue,h,p,enqueue,anyOf,alternatives,requireAll,Tree.trace]

theorem reviewed_events (links : Bool) :
    rules.get (if links then "links" else "deps") = .arr ((Build.events links).map Json.str) := by
  cases links <;> rfl

theorem help_text (keys : List String) :
    plan (.arr [.str "help",.arr (keys.map Json.str)]) =
      .ok (.str (CLI.BuildLog.lateHelp keys)) := by
  have h : (keys.map Json.str).mapM Json.string? = some keys := by
    induction keys with
    | nil => rfl
    | cons k rest ih => simp [List.mapM_cons,Json.string?,ih]
  simp [plan,h]
  rfl

theorem invalid_help (keys : List Json) :
    plan (.arr [.str "help",.arr (.null :: keys)]) = .error invalid := by
  simp [plan,List.mapM_cons,Json.string?]
  rfl

end Vnpm.Api.ArbRebuildQueue
