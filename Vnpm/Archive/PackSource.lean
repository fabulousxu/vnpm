import Vnpm.Archive.PackPlan
import Vnpm.Registry.Manifest
import Vnpm.Package.Spec

namespace Vnpm.Archive.PackSource

open Package Config Registry.ReleasePolicy

def subject (s : Spec.Result) : String :=
  ((s.registryTarget?.map Prod.fst).getD s.request).name.getD ""

def withoutCutoff (cfg : Layers) : Layers :=
  { cfg with atSource := fun s =>
    let layer := cfg.atSource s
    {layer with bindings := layer.bindings.filter fun (key,_) => key != "before" && key != "min-release-age"} }

def preferences (cfg : Layers) (s : Spec.Result) : Layers :=
  if s.type == "directory" then PackPlan.setFlag cfg "allow-directory" (.text "all")
  else if exempt (subject s) (patterns cfg) then withoutCutoff cfg
  else cfg

/-- A registry returns a URL and possibly an integrity claim. It does
    not get to select a second package spec, a Git source, or local files.
    Unsupported claims are rejected before initiating the transfer. -/
def remote (s : Spec.Result) : Bool :=
  match s.source with
  | .remote _ => true
  | _ => false

def claimed (dist : Json) :=
  Update.truthy (dist.get "integrity") || Update.truthy (dist.get "shasum")

def check (source resolved : Spec.Result) (pkg : Json) : Except Integrity.Error (Option String) :=
  let dist := pkg.get "dist"
  let expected := Registry.Manifest.integrity dist
  if !source.registry then .ok (pkg.get "_integrity").string?
  else if !remote resolved || dist.text "tarball" != pkg.text "_resolved" then
    .error ⟨"ERR_INVALID_URL","Invalid URL"⟩
  else if claimed dist && expected.isNone then .error Integrity.invalid
  else .ok expected

end Vnpm.Archive.PackSource
