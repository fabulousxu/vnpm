import Vnpm.Api.ArbLockMeta
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbLockMeta
open ArbDecision Lockfile

theorem package_names_unique : (packageFields.map Prod.snd).Nodup := by decide +kernel

theorem shared_fields : ((packageFields.map Prod.snd).filter (nodeFields.contains ·)) =
    ["integrity","hasInstallScript"] := by decide +kernel

theorem copy_rule (read : String → Bool) :
    follow read (rules.get "mode") = .str (if !read "truthy" then "omit"
      else if read "license" then "type" else if read "empty" then "omit" else "copy") := by
  change follow read (mode.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "truthy" <;> simp [mode,Tree.run,h]

theorem no_falsey_reads (read : String → Bool) (h : read "truthy" = false) :
    mode.trace read = ["truthy"] := by simp [mode,Tree.trace,h]

theorem naming (read : String → Bool) :
    follow read (rules.get "name") =
      .bool (read "named" && (read "root" || read "alias" || read "differentFolder")) := by
  change follow read (needsName.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases n : read "named" <;> cases r : read "root" <;> cases a : read "alias" <;>
    simp [needsName,Tree.run,n,r,a]

theorem root_reads (read : String → Bool) (h : read "named" = true) (r : read "root" = true) :
    needsName.trace read = ["named","root"] := by simp [needsName,Tree.trace,h,r]

theorem registry_dispatch (read : String → Bool) :
    follow read (rules.get "resolved") =
      .str (if read "known" then if read "registry" then "option" else "keep" else "skip") := by
  change follow read (resolve.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [resolve,Tree.run]

theorem omit_iff (registry hide : Bool) :
    keepResolution registry hide = false ↔ registry = true ∧ hide = true := by
  simp [keepResolution]

theorem exclusive_extraneous (key : String) (h : key ∈ flags true) : key ∉ flags false := by
  simp [flags] at h
  subst key
  decide

theorem scoped_name (parent base : String) (scope : parent.startsWith "@" = true) :
    plan (.arr [.str "folder",.str parent,.str base]) = .ok (.str (parent ++ "/" ++ base)) := by
  simp [plan,folderName,scope]

theorem external_source (url : String) :
    plan (.arr [.str "source",.bool false,.str url]) = .ok (.arr [.bool false,.str (Yarn.normalize url)]) := by
  simp [plan,Yarn.registrySource]

theorem same_archive (name version url : String) :
    plan (.arr [.str "pin",.str name,.str version,.str url,.arr [.str name,.str version]]) =
    .ok (.str version) := by simp [plan,pin,Yarn.pin]

theorem alias_archive (name version url found v : String) (diff : found ≠ name ∨ v ≠ version) :
    plan (.arr [.str "pin",.str name,.str version,.str url,.arr [.str found,.str v]]) =
    .ok (.str ("npm:" ++ found ++ "@" ++ v)) := by
  rcases diff with h | h <;> simp [plan,pin,Yarn.pin,Ne.symm h]

theorem invalid_archive (name version url : String) (part : Json) :
    plan (.arr [.str "pin",.str name,.str version,.str url,.arr [part]]) = .error invalid := by
  cases part <;> rfl

end Vnpm.Api.ArbLockMeta
