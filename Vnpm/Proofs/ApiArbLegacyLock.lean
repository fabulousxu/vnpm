import Vnpm.Api.ArbLegacyLock
import Vnpm.Proofs.ApiArbEdge
import Vnpm.Proofs.Legacy

namespace Vnpm.Api.ArbLegacyLock
open ArbDecision Graph.Location Lockfile Package.Update

def readMeta (parent : Json) (child : Option Json) (field : String) :=
  let entry := child.getD .null
  if field == "parentOptional" then truthy (parent.get "optional")
  else if field == "parentDev" then truthy (parent.get "dev")
  else truthy (entry.get field)

theorem same_field_as_cli (parent : Json) (child : Option Json) :
    follow (readMeta parent child) (rules.get "field") = .str (Legacy.depKey parent child) := by
  change follow _ (rule dependencyField) = _
  unfold rule
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp only [dependencyField,Tree.run,Legacy.depKey]
  cases o : truthy ((child.getD .null).get "optional") <;>
    cases d : truthy ((child.getD .null).get "dev") <;>
    cases po : truthy (parent.get "optional") <;>
    cases pd : truthy (parent.get "dev") <;> simp [readMeta,o,d,po,pd]

theorem absent_field (parent : Json) :
    follow (readMeta parent none) (rules.get "field") = .str "dependencies" := by
  rw [same_field_as_cli,Legacy.unresolved_prod]

theorem optional_first (read : String → Bool)
    (h : read "optional" = true) (p : read "parentOptional" = false) :
    dependencyField.trace read = ["optional","parentOptional"] := by
  simp [dependencyField,Tree.trace,h,p]

theorem nearest (idx : Legacy.Index) (loc name found : String) (pkg : Json) :
    Legacy.resolve idx loc name = some (found,pkg) ↔
      idx.lookup found = some pkg ∧ ∃ near far, candidates loc name = near ++ found :: far ∧
        ∀ earlier ∈ near, idx.lookup earlier = none := by
  exact resolve_iff _ _ _ _

theorem root_child (name : String) :
    plan (.arr [.str "child",.str "",.str name]) = .ok (.str ("node_modules/" ++ name)) := by
  simp [plan,dependency,join]

theorem scoped_path (path : List String) (name : String) :
    (pathPlan ("" :: path ++ [name])).get "name" = .str name ∧
    (pathPlan ("" :: path ++ [name])).get "parent" = ArbLockMeta.strings path := by
  change Json.str ((("" :: path) ++ [name]).getLast?.getD "") = _ ∧
    ArbLockMeta.strings (dropRoot ((("" :: path) ++ [name]).dropLast)) = _
  rw [List.getLast?_concat,List.dropLast_concat]
  exact ⟨rfl,rfl⟩

theorem git_source (read : String → Bool) (v : read "version" = true)
    (i : read "integrity" = false) (g : read "git" = true) :
    follow read (rules.get "version") = .str "git" ∧
    versionSource.trace read = ["version","integrity","git"] := by
  change follow read (versionSource.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [versionSource,Tree.run,Tree.trace,v,i,g]

theorem integrity_prevents_copy (read : String → Bool) (i : read "integrity" = true) :
    follow read (rules.get "version") = .str "skip" := by
  change follow read (versionSource.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [versionSource,Tree.run,i]

theorem registry_address (read : String → Bool) (r : read "registry" = true) :
    follow read (rules.get "resolved") = .str (if read "resolved" then "copy" else "skip") := by
  change follow read (address.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [address,Tree.run,r]

theorem keep_version (read : String → Bool) (h : read "hasVersion" = true) :
    follow read (rules.get "infer") = .str "skip" ∧ infer.trace read = ["hasVersion"] := by
  change follow read (infer.encode id Json.str) = _ ∧ _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [infer,Tree.run,Tree.trace,h]

theorem malformed_resolution (name : String) (flag : Bool) :
    plan (.arr [.str "resolve",.bool flag,.str name]) = .error invalid := by rfl

end Vnpm.Api.ArbLegacyLock
