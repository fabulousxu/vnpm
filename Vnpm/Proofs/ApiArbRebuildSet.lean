import Vnpm.Api.ArbRebuildSet
import Vnpm.Proofs.ApiArbInstallScripts

namespace Vnpm.Api.ArbRebuildSet
open ArbDecision

theorem wire_skip (read : String → Bool) :
    follow read (rules.get "skip") =
      .bool (read "known" || read "discard" || read "target") := by
  change follow read (skip.encode id Json.bool) = _
  simp [skip,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem already_selected (read : String → Bool) (h : read "known") :
    skip.trace read = ["known"] ∧ follow read (rules.get "skip") = .bool true := by
  simp [skip,anyOf,alternatives,requireAll,Tree.trace,h,wire_skip]

theorem wire_expand (read : String → Bool) :
    follow read (rules.get "expand") =
      .bool (read "enabled" && read "declared" && read "nonempty") := by
  change follow read (expand.encode id Json.bool) = _
  simp [expand,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem disabled_lazy (read : String → Bool) (h : read "enabled" = false) :
    expand.trace read = ["enabled"] ∧ follow read (rules.get "expand") = .bool false := by
  simp [expand,anyOf,alternatives,requireAll,Tree.trace,h,wire_expand]

theorem wire_refresh (read : String → Bool) :
    follow read (rules.get "refresh") =
      .bool (read "initial" && read "empty" && (read "marked" || read "old")) := by
  change follow read (refresh.encode id Json.bool) = _
  rw [ArbEdge.follow_correct refresh id Json.bool read (by intro; rfl)]
  change Json.bool (refresh.run read) = _
  simp [refresh,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run]

theorem refresh_once (read : String → Bool) (again : read "initial" = false) :
    follow read (rules.get "refresh") = .bool false ∧ refresh.trace read = ["initial"] := by
  simp [wire_refresh,refresh,requireAll,Tree.trace,again]

theorem wire_native (read : String → Bool) :
    follow read (rules.get "native") =
      .bool (read "enabled" && read "noInstall" && read "noPre") := by
  change follow read (native.encode id Json.bool) = _
  simp [native,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem native_agrees (pkg : Json) :
    follow (ArbInstallScripts.buildReads pkg) (rules.get "native") =
      .bool (Lifecycle.Review.considerGyp pkg) := by
  rw [wire_native,← ArbInstallScripts.native_matches,ArbInstallScripts.native_gate]
  simp [Bool.and_comm,Bool.and_assoc]

theorem build_command :
    rules.get "build" = .str "node-gyp rebuild" := rfl

theorem wire_include (read : String → Bool) :
    follow read (rules.get "include") = .bool (read "bin" || read "script" || read "native") := by
  change follow read (includeNode.encode id Json.bool) = _
  simp [includeNode,ArbNodeFlags.wire_any,Bool.or_assoc]

end Vnpm.Api.ArbRebuildSet
