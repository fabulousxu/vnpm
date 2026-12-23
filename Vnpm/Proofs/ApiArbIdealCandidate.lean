import Vnpm.Api.ArbIdealCandidate
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbIdealCandidate
open ArbDecision Resolver.Candidate

theorem wire_relative (read : String → Bool) :
    follow read (rules.get "relative") =
      .bool (read "parent" || read "current") := by
  change follow read (relative.encode id Json.bool) = _
  simp [relative,ArbNodeFlags.wire_any]

theorem wire_installed (read : String → Bool) :
    follow read (rules.get "installed") =
      .bool (read "present" && read "plain" && read "file") := by
  change follow read (installed.encode id Json.bool) = _
  simp [installed,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_transitive (read : String → Bool) :
    follow read (rules.get "transitive") =
      .bool (read "directory" && read "installed" && read "copy") := by
  change follow read (transitive.encode id Json.bool) = _
  simp [transitive,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_reuse (read : String → Bool) :
    follow read (rules.get "reuse") =
      .bool (read "found" && read "workspace" && read "satisfied") := by
  change follow read (reuse.encode id Json.bool) = _
  simp [reuse,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem wire_incomplete (read : String → Bool) :
    follow read (rules.get "incomplete") =
      .bool (read "missing" && read "registry") := by
  change follow read (incomplete.encode id Json.bool) = _
  simp [incomplete,ArbNodeFlags.wire_any]

theorem wire_link (read : String → Bool) :
    follow read (rules.get "link") =
      .bool (read "directory" && read "direct" &&
        (read "workspace" || read "internal" || read "noCopy")) := by
  change follow read (link.encode id Json.bool) = _
  rw [ArbEdge.follow_correct link id Json.bool read (by intro; rfl)]
  change Json.bool (link.run read) = _
  simp [link,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run,Bool.and_assoc,Bool.or_assoc]

theorem no_transitive_link (read : String → Bool) (directory : read "directory")
    (trans : read "direct" = false) :
    link.trace read = ["directory","direct"] ∧ follow read (rules.get "link") = .bool false := by
  simp [link,requireAll,Tree.trace,directory,trans,wire_link]

theorem skip_mismatch (read : String → Bool) (found : read "found") (other : read "workspace" = false) :
    reuse.trace read = ["found","workspace"] ∧ follow read (rules.get "reuse") = .bool false := by
  simp [reuse,anyOf,alternatives,requireAll,Tree.trace,found,other,wire_reuse]

theorem relative_only (root base raw : String) (outside : raw.startsWith "file:../" = false)
    (localPath : raw.startsWith "file:./" = false) :
    plan (.arr [.str "internal",.str root,.str base,.str raw]) = .ok (.bool false) := by
  simp [plan,internalDir,outside,localPath]

theorem failure_agrees (root name : String) (q : Request) (doc : Json)
    (registry : q.spec.registry = true) (bad : (Package.Normalize.common doc true).text "version" = "")
    (code message : String)
    (reply : plan (.arr [.str "missing",.str name]) = .ok (.arr [.str code,.str message])) :
    (fromManifest root q name doc).error = some ⟨code,message⟩ := by
  simp [plan] at reply
  simp [fromManifest,failureNode,registry,bad,← reply.1,← reply.2]

end Vnpm.Api.ArbIdealCandidate
