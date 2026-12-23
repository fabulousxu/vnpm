import Vnpm.Api.ArbNodeData
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.Normalize

namespace Vnpm.Api.ArbNodeData
open ArbDecision

theorem id_guard (read : String → Bool) :
    follow read (rules.get "identify") =
      .bool (read "name" && read "version") := by
  change follow read (identify.encode id Json.bool) = _
  simp [identify,ArbNodeFlags.wire_any]

theorem migration (read : String → Bool) :
    follow read (rules.get "migrate") =
      .bool (read "absent" && read "old") := by
  change follow read (migrate.encode id Json.bool) = _
  simp [migrate,ArbNodeFlags.wire_any]

theorem keep_overrides (read : String → Bool) :
    follow read (rules.get "overrides") =
      .bool (read "missing" || (read "present" && read "object" &&
        read "plain" && read "populated")) := by
  change follow read (overrides.encode id Json.bool) = _
  simp [overrides,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem optional_guard (read : String → Bool) :
    follow read (rules.get "optional") =
      .bool (read "deps" && read "optional" && read "object") := by
  change follow read (optional.encode id Json.bool) = _
  simp [optional,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem funding_guard (read : String → Bool) :
    follow read (rules.get "funding") =
      .bool (read "value" && read "string") := by
  change follow read (funding.encode id Json.bool) = _
  simp [funding,ArbNodeFlags.wire_any]

theorem nameless (read : String → Bool) :
    follow read (rules.get "allowed") =
      .bool (read "named" || (read "path" && read "systemRoot")) := by
  change follow read (allowed.encode id Json.bool) = _
  simp [allowed,ArbNodeFlags.wire_any]

theorem link_cleanup (read : String → Bool) :
    follow read (rules.get "attach") =
      .bool (read "path" && read "rootReal" && read "rootPath") := by
  change follow read (attach.encode id Json.bool) = _
  simp [attach,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem bundle_rule (read : String → Bool) :
    follow read (rules.get "bundle") = .str (if read "none" then "empty"
      else if read "all" then "dependencies"
      else if read "value" && read "object" then (if read "array" then "keep" else "keys")
      else if read "present" then "delete" else "keep") := by
  change follow read (bundle.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (bundle.run read) = _
  simp [bundle,Tree.run,ArbNodeFlags.requireAll_run]
  repeat' split
  all_goals rfl

theorem source_rule (read : String → Bool) :
    follow read (rules.get "source") = .str (if read "given" then "source"
      else if read "present" && read "object" then "pkg" else "empty") := by
  change follow read (source.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (source.run read) = _
  simp [source,Tree.run,ArbNodeFlags.requireAll_run]
  repeat' split
  all_goals rfl

theorem script_rule (read : String → Bool) :
    follow read (rules.get "scripts") = .str (if read "missing" then "keep"
      else if read "object" then "filter" else "delete") := by
  change follow read (scripts.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "missing" <;> cases k : read "object" <;> simp [scripts,Tree.run,h,k]

theorem resolution_guard (read : String → Bool) :
    follow read (rules.get "resolved") =
      .bool (read "value" && (read "other" || read "unknown")) := by
  change follow read (resolved.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.bool (resolved.run read) = _
  simp [resolved,ArbNodeFlags.requireAll_run,Tree.run,ArbNodeFlags.anyOf_run]

theorem load_override (read : String → Bool) :
    follow read (rules.get "overrideMode") = .str (if read "explicit" then "given"
      else if read "load" && read "entries" then "load" else "none") := by
  change follow read (overrideMode.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  change Json.str (overrideMode.run read) = _
  simp [overrideMode,Tree.run,ArbNodeFlags.requireAll_run]
  repeat' split
  all_goals rfl

theorem flag_order (d : Bool) :
    (flags d).Nodup ∧ (flags d).Perm ["dummy","dev","optional","devOptional","peer","extraneous"] := by
  cases d <;> decide

theorem sync_id (d : Json) :
    let read := fun k => Package.Update.truthy (d.get k)
    follow read (rules.get "identify") = .bool true →
      (Package.Normalize.attributes d true).get? "_id" = some (.str (Package.Fix.ident d)) := by
  dsimp
  rw [id_guard]
  intro enabled
  simp only [Json.bool.injEq] at enabled
  simp [Package.Normalize.attributes,enabled,Json.get_set]

end Vnpm.Api.ArbNodeData
