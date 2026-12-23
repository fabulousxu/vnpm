import Vnpm.Api.ArbIdealInflate
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealInflate
open ArbDecision Resolver.Inflate

theorem wire_legacy (read : String → Bool) :
    follow read (rules.get "legacy") =
      .bool (read "loaded" && read "old") := by
  change follow read (legacy.encode id Json.bool) = _
  simp [legacy,ArbNodeFlags.wire_any]

theorem wire_warn (read : String → Bool) :
    follow read (rules.get "warn") =
      .bool (read "ancient" || read "default" || read "latest") := by
  change follow read (warn.encode id Json.bool) = _
  simp [warn,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem wire_visit (read : String → Bool) :
    follow read (rules.get "visit") =
      .bool (read "dependency" && read "installed") := by
  change follow read (visit.encode id Json.bool) = _
  simp [visit,ArbNodeFlags.wire_any]

theorem wire_promote (read : String → Bool) :
    follow read (rules.get "promote") =
      .bool (read "default" && read "public") := by
  change follow read (promote.encode id Json.bool) = _
  simp [promote,ArbNodeFlags.wire_any]

theorem wire_start (read : String → Bool) :
    follow read (rules.get "start") =
      .bool (read "nonempty" && (read "ancient" || read "legacy")) := by
  change follow read (start.encode id Json.bool) = _
  rw [ArbEdge.follow_correct start id Json.bool read (by intro; rfl)]
  change Json.bool (start.run read) = _
  simp [start,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run]

theorem wire_resolved (read : String → Bool) :
    follow read (rules.get "useResolved") =
      .bool (read "resolved" && (read "noVersion" || read "file")) := by
  change follow read (useResolved.encode id Json.bool) = _
  rw [ArbEdge.follow_correct useResolved id Json.bool read (by intro; rfl)]
  change Json.bool (useResolved.run read) = _
  simp [useResolved,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run]

def source (n : Graph.Node) : String → Bool
  | "resolved" => !n.resolved.isEmpty
  | "noVersion" => n.version.isEmpty
  | "file" => n.resolved.startsWith "file:"
  | _ => false

open scoped Classical in
theorem cli_source (n : Graph.Node) :
    (if follow (source n) (rules.get "useResolved") = .bool true then n.resolved else n.version) =
      wanted n := by simp [wire_resolved,source,wanted]

def facts (s : Lockfile.State) : String → Bool
  | "ancient" => s.ancient
  | "loaded" => s.loaded
  | "old" =>
    let v := Lockfile.numericVersion (s.originalVersion.getD .null)
    if v.exponent == 0 then decide (v.mantissa < 2) else decide (v < 2)
  | "default" => s.options.requested.isNone
  | "latest" => s.options.requested.any (· ≥ Lockfile.defaultVersion)
  | _ => false

theorem cli_needed (s : Lockfile.State) :
    (s.ancient = true ∨ follow (facts s) (rules.get "legacy") = .bool true) ↔ needed s = true := by
  simp [wire_legacy,facts,needed]

theorem cli_announcement (s : Lockfile.State) :
    follow (facts s) (rules.get "warn") = .bool true ↔
      announcement s = [(heading s, description s.options.filename)] := by
  rw [wire_warn]
  cases h : s.options.requested <;> cases a : s.ancient <;> simp [facts,announcement,h,a]

theorem missing_version (read : String → Bool) (resolved : read "resolved")
    (empty : read "noVersion") :
    useResolved.trace read = ["resolved","noVersion"] ∧
    follow read (rules.get "useResolved") = .bool true := by
  simp [useResolved,requireAll,anyOf,alternatives,Tree.trace,wire_resolved,resolved,empty]

end Vnpm.Api.ArbIdealInflate
