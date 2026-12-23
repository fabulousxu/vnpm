import Vnpm.Api.ArbIdealAdd
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealAdd
open ArbDecision

theorem wire_tag (read : String → Bool) :
    follow read (rules.get "tag") =
      .bool (read "raw" && read "tag") := by
  change follow read (tag.encode id Json.bool) = _
  simp [tag,ArbNodeFlags.wire_any]

theorem wire_lookup (read : String → Bool) :
    follow read (rules.get "lookup") =
      .bool (read "unnamed" || read "tag") := by
  change follow read (lookup.encode id Json.bool) = _
  simp [lookup,ArbNodeFlags.wire_any]

theorem wire_root (read : String → Bool) :
    follow read (rules.get "root") =
      .bool (read "project" || read "workspace") := by
  change follow read (root.encode id Json.bool) = _
  simp [root,ArbNodeFlags.wire_any]

theorem wire_age (read : String → Bool) :
    follow read (rules.get "bypassAge") =
      .bool (read "before" && read "excluded") := by
  change follow read (bypassAge.encode id Json.bool) = _
  simp [bypassAge,ArbNodeFlags.wire_any]

theorem wire_rewrite (read : String → Bool) :
    follow read (rules.get "rewrite") =
      .str (if read "file" then "relative" else if read "directory" then "realpath" else "keep") := by
  change follow read (rewrite.encode id Json.str) = _
  rw [ArbEdge.follow_correct rewrite id Json.str read (by intro; rfl)]
  simp [rewrite,Tree.run]

theorem unset_cutoff (read : String → Bool) (empty : read "before" = false) :
    bypassAge.trace read = ["before"] ∧ follow read (rules.get "bypassAge") = .bool false := by
  simp [bypassAge,anyOf,alternatives,requireAll,Tree.trace,wire_age,empty]

def facts (arg : Package.Spec.Result) : String → Bool
  | "unnamed" => arg.request.name.isNone
  | "tag" => arg.type == "tag"
  | "file" => arg.type == "file"
  | "directory" => arg.type == "directory"
  | _ => false

theorem deferred_iff (arg : Package.Spec.Result) :
    Resolver.Requests.deferred arg = true ↔
      follow (facts arg) (rules.get "lookup") = .bool true ∨
      follow (facts arg) (rules.get "rewrite") = .str "realpath" := by
  rw [wire_lookup,wire_rewrite]
  simp [Resolver.Requests.deferred,facts]
  split <;> simp_all

theorem local_agreement (p : Package.Spec.Local) (r : Package.Spec.Request) (target : Graph.Node)
    (doc : Json) (name raw : String)
    (ok : Resolver.Requests.resolvedSpec target ⟨r,.path p⟩ doc = .ok (name,raw)) :
    plan (.arr [.str "local",.str (Config.Path.relative target.realpath p.fetch)]) =
      .ok (.str raw) := by
  cases h : p.archive <;> simp [Resolver.Requests.resolvedSpec,Package.Spec.Result.type,h] at ok <;>
    cases ok <;> rfl

theorem tag_pin (r : Package.Spec.Request) (label : String) (target : Graph.Node) (doc : Json)
    (name raw : String) (ok : Resolver.Requests.resolvedSpec target
      ⟨r,.registry (.tag label)⟩ doc = .ok (name,raw)) :
    plan (.arr [.str "pin",.str name,.str (doc.text "version")]) = .ok (.str (name ++ "@" ++ raw)) := by
  simp [Resolver.Requests.resolvedSpec,Package.Spec.Result.type,Package.Spec.Constraint.type] at ok
  split at ok <;> split at ok <;> cases ok <;> rfl

end Vnpm.Api.ArbIdealAdd
