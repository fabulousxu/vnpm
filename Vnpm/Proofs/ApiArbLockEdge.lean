import Vnpm.Api.ArbLockEdge
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbLockEdge
open ArbDecision Lockfile

theorem active_both (read : String → Bool) :
    follow read (rules.get "active") = .bool (read "yarn" && read "valid") := by
  change follow read (active.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "yarn" <;> simp [active,Tree.run,h]

theorem complete_stops (read : String → Bool) (r : read "resolved" = true) (i : read "integrity" = true) :
    follow read (rules.get "lookup") = .bool false ∧ lookup.trace read = ["resolved","integrity"] := by
  change follow read (lookup.encode id Json.bool) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [lookup,Tree.trace,Tree.run,r,i]

theorem lookup_iff (read : String → Bool) :
    follow read (rules.get "lookup") =
      .bool (!(read "resolved" && read "integrity") && read "entries" && read "size") := by
  change follow read (lookup.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases r : read "resolved" <;> cases i : read "integrity" <;> cases e : read "entries" <;>
    simp [lookup,Tree.run,r,i,e]

theorem accepts_iff (read : String → Bool) :
    follow read (rules.get "accepts") =
      .bool (read "entry" && !read "version" && !read "integrity" && !read "resolved") := by
  change follow read (accepts.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases e : read "entry" <;> cases v : read "version" <;> cases i : read "integrity" <;>
    cases r : read "resolved" <;> simp [accepts,Tree.run,e,v,i,r]

theorem version_conflict (read : String → Bool)
    (e : read "entry" = true) (v : read "version" = true) :
    accepts.trace read = ["entry","version"] ∧ follow read (rules.get "accepts") = .bool false := by
  simp [accepts_iff,accepts,Tree.trace,e,v]

theorem rewrite_iff (read : String → Bool) :
    follow read (rules.get "rewrite") = .bool (read "present" && read "default" && read "registry") := by
  change follow read (rewrite.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases p : read "present" <;> cases d : read "default" <;> simp [rewrite,Tree.run,p,d]

theorem other_address (url : String) (h : Yarn.registryPath url "registry.yarnpkg.com" = none) :
    plan (.arr [.str "default",.str url]) = .ok (.bool false) ∧
      plan (.arr [.str "normalize",.str url]) = .ok (.str url) := by
  simp [plan,Yarn.normalize,h]

theorem rewrite_address (url rest : String)
    (h : Yarn.registryPath url "registry.yarnpkg.com" = some rest) :
    plan (.arr [.str "default",.str url]) = .ok (.bool true) ∧
      plan (.arr [.str "normalize",.str url]) = .ok (.str ("https://registry.npmjs.org/" ++ rest)) := by
  simp [plan,Yarn.normalize,h]

theorem malformed (b : Bool) :
    plan (.arr [.str "normalize",.bool b]) = .error invalid := by rfl

end Vnpm.Api.ArbLockEdge
