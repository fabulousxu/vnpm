import Vnpm.Api.ArbLockLoad
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Graph.Actual

namespace Vnpm.Api.ArbLockLoad
open ArbDecision Lockfile

theorem npm_first (opts : Options) :
    (files opts.hidden).head? = some opts.filename := by
  cases opts with
  | mk hidden requested => cases hidden <;> rfl

theorem yarn_iff (hidden : Bool) :
    "yarn.lock" ∈ files hidden ↔ hidden = false := by
  cases hidden <;> decide

theorem hidden_default (read : String → Bool) (h : read "hidden" = true) :
    follow read (rules.get "initial") = .str "default" ∧ initial.trace read = ["hidden"] := by
  change follow read (initial.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [initial,Tree.run,Tree.trace,h]

theorem requested_first (read : String → Bool) (h : read "requested" = true) :
    follow read (rules.get "version") = .str "request" ∧ version.trace read = ["requested"] := by
  change follow read (version.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [version,Tree.run,Tree.trace,h]

def fileRead (input : Json) (key : String) : Bool :=
  if key == "provided" then Package.Update.truthy input
  else if key == "v1" then input == .num 1 else false

theorem file_version (input : Json) :
    (if (follow (fileRead input) (rules.get "version")).string? = some "input"
      then input else Json.num defaultVersion) = chooseVersion {} input := by
  change (if (follow _ (version.encode id Json.str)).string? = some "input" then input else _) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : Package.Update.truthy input <;> cases v : (input == .num 1) <;>
    simp [version,Tree.run,fileRead,chooseVersion,h,v,bne,Json.string?]

theorem ancient_iff (read : String → Bool) :
    follow read (rules.get "ancient") = .bool (read "loaded" && !read "modern" && !read "requires") := by
  change follow read (ancient.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases l : read "loaded" <;> cases m : read "modern" <;> cases r : read "requires" <;>
    simp [ancient,Tree.run,l,m,r]

theorem convert_iff (read : String → Bool) :
    follow read (rules.get "legacy") = .bool (read "dependencies" && !read "packages") := by
  change follow read (legacy.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases d : read "dependencies" <;> cases p : read "packages" <;> simp [legacy,Tree.run,d,p]

theorem compatible (read : String → Bool) :
    follow read (rules.get "accept") =
      .bool (read "any" && read "resolved" && read "integrity" && read "version") := by
  change follow read (accept.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases a : read "any" <;> cases r : read "resolved" <;> cases i : read "integrity" <;>
    simp [accept,Tree.run,a,r,i]

theorem conflicting_version (read : String → Bool) (installed locked : String)
    (h : read "version" = Graph.Actual.consistent installed locked)
    (i : installed.isEmpty = false) (l : locked.isEmpty = false) (neq : installed ≠ locked) :
    follow read (rules.get "accept") = .bool false := by
  simp [compatible,h,Graph.Actual.consistent,i,l,neq]

theorem future_error (actual : String) :
    plan (.arr [.str "future",.str actual]) =
    .error {code := "ELOCKFILEVERSION", message := "Unsupported lockfileVersion " ++ actual ++
      ". This npm only supports up to 4. Please upgrade npm."} := by
  simp [plan,tooNew,Inspect.asString,maxVersion,String.append_assoc]
  rfl

theorem malformed_version (b : Bool) :
    plan (.arr [.str "future",.bool b]) = .error invalid := by rfl

end Vnpm.Api.ArbLockLoad
