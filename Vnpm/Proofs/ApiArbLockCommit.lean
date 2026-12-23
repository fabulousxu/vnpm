import Vnpm.Api.ArbLockCommit
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Proofs.LockSave

namespace Vnpm.Api.ArbLockCommit
open ArbDecision Lockfile

theorem omit_roots (read : String → Bool) :
    follow read (rules.get "include") = .bool (!read "tree" && !read "root" && !read "empty") := by
  change follow read (includeNode.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases t : read "tree" <;> cases r : read "root" <;> cases e : read "empty" <;>
    simp [includeNode,Tree.run,t,r,e]

theorem ignore_detached (read : String → Bool) :
    follow read (rules.get "stale") =
      .bool (read "extra" && !read "dependency" && (!read "parent" || read "parentRoot")) := by
  change follow read (stale.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases e : read "extra" <;> cases d : read "dependency" <;> cases p : read "parent" <;>
    simp [stale,Tree.run,e,d,p]

theorem inert_only_without_version (read : String → Bool) :
    follow read (rules.get "inert") = .bool (read "inert" && !read "version") := by
  change follow read (inert.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases i : read "inert" <;> cases v : read "version" <;> simp [inert,Tree.run,i,v]

theorem projection (read : String → Bool) :
    follow read (rules.get "project") =
      .str (if read "modern" then "dependencies" else if read "legacy" then "packages" else "") := by
  change follow read (projectFields.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [projectFields,Tree.run]

theorem hidden_before_tree (read : String → Bool) (h : read "hidden" = true) :
    follow read (rules.get "finalize") = .str "hidden" ∧ finalize.trace read = ["hidden"] := by
  change follow read (finalize.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [finalize,Tree.trace,Tree.run,h]

theorem selected_upgrade (feature : String) (read : String → Bool) :
    follow read ((upgrade feature).encode id Json.bool) =
      .bool (!read "hidden" && read feature && read "old") := by
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "hidden" <;> cases f : read feature <;> simp [upgrade,Tree.run,h,f]

def flags (s : State) (key : String) : Bool :=
  if key == "hidden" then s.options.hidden else if key == "old" then below s.version 4
  else if key == "patched" then patched s else extended s

theorem same_upgrade (s : State) :
    (follow (flags s) (rules.get "patch") = .bool true ∨
      follow (flags s) (rules.get "extension") = .bool true) ↔ needsUpgrade s = true := by
  change (follow _ ((upgrade "patched").encode id Json.bool) = _ ∨
    follow _ ((upgrade "extended").encode id Json.bool) = _) ↔ _
  rw [selected_upgrade,selected_upgrade]
  simp [flags,needsUpgrade]
  constructor
  · rintro (⟨⟨ordinary,p⟩,old⟩ | ⟨⟨ordinary,e⟩,old⟩)
    · exact ⟨⟨ordinary,old⟩,.inl p⟩
    · exact ⟨⟨ordinary,old⟩,.inr e⟩
  · rintro ⟨⟨ordinary,old⟩,p | e⟩
    · exact .inl ⟨⟨ordinary,p⟩,old⟩
    · exact .inr ⟨⟨ordinary,e⟩,old⟩

theorem upgrade_reaches_four (s : State)
    (h : follow (flags s) (rules.get "patch") = .bool true ∨
      follow (flags s) (rules.get "extension") = .bool true) :
    outputVersion s = .num 4 := by
  have ok := (same_upgrade s).mp h
  have ordinary : s.options.hidden = false := by
    simp [needsUpgrade] at ok
    exact ok.1.1
  simp [outputVersion,ordinary,ok]

theorem upgrade_message (hasPatch : Bool) (s : String) :
    plan (.arr [.str "upgrade",.bool hasPatch,.str s]) = .ok (.str (upgradeMessage hasPatch s)) := by rfl

theorem invalid_warning (s : String) :
    plan (.arr [.str "upgrade",.null,.str s]) = .error invalid := by rfl

end Vnpm.Api.ArbLockCommit
