import Vnpm.Api.ArbInstallScripts
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbInstallScripts
open ArbDecision Lifecycle Package.Update

theorem event_collection (pkg : Json) (registry : Bool) :
    Review.explicit pkg registry =
      (events ++ if registry then [] else ["prepare"]).filterMap fun name => do
        let value ← (pkg.get "scripts").get? name
        guard (truthy value)
        return (name,value) := by rfl

theorem unique_events (registry : Bool) :
    (events ++ if registry then [] else ["prepare"]).Nodup := by cases registry <;> decide

theorem native_gate (read : String → Bool) :
    follow read (rules.get "native") =
      .bool (read "noPre" && read "noInstall" && read "enabled") := by
  change follow read (native.encode id Json.bool) = _
  simp [native,ArbNodeFlags.wire_any,Bool.and_assoc]

def buildReads (pkg : Json) : String → Bool
  | "noPre" => !truthy ((pkg.get "scripts").get "preinstall")
  | "noInstall" => !truthy ((pkg.get "scripts").get "install")
  | "enabled" => !(pkg.get "gypfile" matches .bool false)
  | _ => false

theorem native_matches (pkg : Json) :
    follow (buildReads pkg) (rules.get "native") = .bool (Review.considerGyp pkg) := by
  rw [native_gate]
  rfl

theorem explicit_short (read : String → Bool) (existing : read "noPre" = false) :
    native.trace read = ["noPre"] := by
  simp [native,anyOf,alternatives,requireAll,Tree.trace,existing]

theorem lookup_required (read : String → Bool) :
    follow read (rules.get "checkVersion") =
      .bool (read "detected" && read "version") := by
  change follow read (checkVersion.encode id Json.bool) = _
  simp [checkVersion,ArbNodeFlags.wire_any]

theorem lockfile_only (read : String → Bool) :
    follow read (rules.get "hydrate") =
      .bool (read "empty" && read "marked") := by
  change follow read (hydrate.encode id Json.bool) = _
  simp [hydrate,ArbNodeFlags.wire_any]

def diskReads (pkg : Json) (disk : Review.Disk) : String → Bool
  | "missing" => (disk matches .missing)
  | "loaded" => (disk matches .manifest _)
  | "same" => match disk with
    | .manifest content => content.get "version" == pkg.get "version"
    | _ => false
  | _ => false

theorem disk_version (pkg : Json) (disk : Review.Disk) (known : truthy (pkg.get "version") = true) :
    follow (diskReads pkg disk) (rules.get "accept") = .bool (Review.sameVersion pkg disk) := by
  change follow _ (accept.encode id Json.bool) = _
  rw [ArbEdge.follow_correct accept id Json.bool _ (by intro; rfl)]
  cases disk <;> simp [accept,Tree.run,ArbNodeFlags.anyOf_run,diskReads,Review.sameVersion,known]

theorem native_added (pkg : Json) (registry : Bool) (disk : Review.Disk)
    (consider : Review.considerGyp pkg = true) (same : Review.sameVersion pkg disk = true) :
    Review.enumerate pkg registry true disk =
      Review.explicit pkg registry ++ [("install",rules.get "build")] := by
  change _ = Review.explicit pkg registry ++ [("install",.str "node-gyp rebuild")]
  simp [Review.enumerate,consider,same]

theorem missing_metadata (pkg : Json) (registry : Bool)
    (absent : Review.explicit pkg registry = []) (marker : Lockfile.Rebuild.script pkg = true) :
    Review.enumerate pkg registry false .missing = [("install",rules.get "placeholder")] := by
  change _ = [("install",Json.str Review.placeholder)]
  simp [Review.enumerate,absent,marker]

theorem address (resolved : String) (known : resolved ≠ "") :
    plan (.str resolved) = .ok (.bool (!ExecPolicy.shape none resolved true)) := by
  simp [plan,ExecPolicy.shape,String.isEmpty_iff,known]

end Vnpm.Api.ArbInstallScripts
