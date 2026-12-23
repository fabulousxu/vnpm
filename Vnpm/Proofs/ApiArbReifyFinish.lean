import Vnpm.Api.ArbReifyFinish
import Vnpm.Proofs.ApiArbRebuildScript

namespace Vnpm.Api.ArbReifyFinish
open ArbDecision

theorem wire_remove (read : String → Bool) :
    follow read (rules.get "remove") =
      .bool (read "present" && read "owned") := by
  change follow read (remove.encode id Json.bool) = _
  simp [remove,ArbNodeFlags.wire_any]

theorem wire_reconcile (read : String → Bool) :
    follow read (rules.get "reconcile") =
      .bool (read "diff" && read "filtered" && read "ordinary") := by
  change follow read (reconcile.encode id Json.bool) = _
  simp [reconcile,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_cache (read : String → Bool) :
    follow read (rules.get "cache") =
      .bool (read "local" && read "write") := by
  change follow read (cache.encode id Json.bool) = _
  simp [cache,ArbNodeFlags.wire_any]

theorem wire_hooks (read : String → Bool) :
    follow read (rules.get "hooks") =
      .bool (read "write" && read "enabled" && read "diff" && read "changed") := by
  change follow read (hooks.encode id Json.bool) = _
  simp [hooks,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem selected_short (read : String → Bool) (h : read "selected") :
    action.trace read = ["selected"] ∧ follow read (rules.get "action") = .str "keep" := by
  change _ ∧ follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  simp [action,h,Tree.trace,Tree.run]

theorem wire_action (read : String → Bool) :
    follow read (rules.get "action") = .str (
      if read "selected" then "keep" else if !read "present" then "detach"
      else if read "linked" then "target"
      else if read "link" && read "idealLink" && read "same" then "keep" else "restore") := by
  change follow read (action.encode id Json.str) = _
  rw [ArbEdge.follow_correct action id Json.str read (by intro; rfl)]
  change Json.str (action.run read) = _
  cases h : read "selected" <;> cases p : read "present" <;> cases l : read "linked" <;>
    simp [action,h,p,l,Tree.run,ArbNodeFlags.requireAll_run,and_assoc]

theorem detach_iff (read : String → Bool) :
    follow read (rules.get "action") = .str "detach" ↔
      read "selected" = false ∧ read "present" = false := by
  rw [wire_action]
  split <;> simp_all
  split <;> simp_all
  split <;> simp_all

theorem retained_target (read : String → Bool) (outside : read "selected" = false)
    (current : read "present") (linked : read "linked") :
    follow read (rules.get "action") = .str "target" ∧
      action.trace read = ["selected","present","linked"] := by
  simp [wire_action,action,Tree.trace,outside,current,linked]

theorem no_change (read : String → Bool) (noDiff : read "diff" = false) :
    follow read (rules.get "hooks") = .bool false ∧ "changed" ∉ hooks.trace read := by
  cases h : read "write" <;> cases k : read "enabled" <;>
    simp [wire_hooks,h,k,noDiff,hooks,anyOf,alternatives,requireAll,Tree.trace]

theorem cli_changes (dry globalMode ignore changed : Bool) (pkg : Json) :
    let f := fun k : String => if k == "local" then !globalMode else if k == "write" then !dry
      else if k == "enabled" then !ignore else if k == "diff" then true else changed
    (follow f (rules.get "cache") = .bool false ∨ follow f (rules.get "hooks") = .bool false) →
      Lifecycle.Reify.root dry globalMode ignore changed pkg = [] := by
  dsimp only
  rw [wire_cache,wire_hooks]
  cases dry <;> cases globalMode <;> cases ignore <;> cases changed <;>
    simp [Lifecycle.Reify.root]

theorem ordered_hooks :
    rules.get "events" = .arr (Lifecycle.Reify.changes.map Json.str) ∧
      Lifecycle.Reify.changes.Nodup := by
  exact ⟨rfl,by decide⟩

theorem wire_stdio (read : String → Bool) :
    follow read (rules.get "stdio") = .str (if read "foreground" then "inherit" else "pipe") :=
  ArbRebuildScript.wire_stdio read

end Vnpm.Api.ArbReifyFinish
