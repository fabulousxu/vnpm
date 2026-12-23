import Vnpm.Api.ArbNodeExplain
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Graph.Explain

namespace Vnpm.Api.ArbNodeExplain
open ArbDecision

theorem root_only (read : String → Bool) :
    follow read (rules.get "root") = .bool (read "project" && !read "source") := by
  change follow read (locationOnly.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases p : read "project" <;> cases s : read "source" <;> simp [locationOnly,Tree.run,p,s]

theorem primary_name (read : String → Bool) :
    follow read (rules.get "label") = .bool (read "project" || read "top") := by
  change follow read (packageLabel.encode id Json.bool) = _
  simp [packageLabel,ArbNodeFlags.wire_any]

theorem report_errors (read : String → Bool) :
    follow read (rules.get "invalid") = .bool (read "errors" || !read "name" || !read "version") := by
  change follow read (invalidManifest.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases e : read "errors" <;> cases n : read "name" <;> cases v : read "version" <;>
    simp [invalidManifest,Tree.run,e,n,v]

theorem source_before_cycle (read : String → Bool) (h : read "source" = true) :
    finish.trace read = ["source"] ∧ follow read (rules.get "finish") = .str "delegate" := by
  change _ ∧ follow read (finish.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [finish,Tree.run,Tree.trace,h]

theorem stop_cycle (read : String → Bool) (src : read "source" = false) (cycle : read "cycle" = true) :
    finish.trace read = ["source","cycle"] ∧ follow read (rules.get "finish") = .str "stop" := by
  change _ ∧ follow read (finish.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [finish,Tree.run,Tree.trace,src,cycle]

theorem enumerate (read : String → Bool) (src : read "source" = false) (fresh : read "cycle" = false) :
    follow read (rules.get "finish") = .str (if read "specified" then "one" else "all") := by
  change follow read (finish.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [finish,Tree.run,src,fresh]

theorem eligible (read : String → Bool) :
    follow read (rules.get "keep") = .bool (read "valid" || read "project") := by
  change follow read (retained.encode id Json.bool) = _
  simp [retained,ArbNodeFlags.wire_any]

theorem native_selection (e : Graph.Edge) :
    follow (fun key => if key == "valid" then e.problem.isNone else e.src.isEmpty)
      (rules.get "keep") = .bool (Graph.Explain.retained e) := by rw [eligible]; rfl

theorem reject_arguments (args : List Json) : plan (.arr args) = .error invalid := by rfl

end Vnpm.Api.ArbNodeExplain
