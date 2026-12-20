import Vnpm.Patch.Registration
import Vnpm.Install.Extract

namespace Vnpm.Patch.Rebase

open Selection Resolver.Patches Install.Extract

def warning (versions : Option (List String)) (to : String) (r : Release) :=
  if !to.isEmpty && versions.any (!·.contains r.version) then
    r.key ++ " is not installed; bump the dependency and reinstall, or the next \"npm install\" " ++
      "will fail with EPATCHUNUSED."
  else ""

def occupied (rules : List Selector) (prior : Selector) (r : Release) :=
  r.key != prior.key && rules.any (fun s => s.key == r.key && Package.Update.truthy s.path)

def validate (rules : List Selector) (prior : Selector) (base : String) (r : Release) :
    Except Graph.Error Unit :=
  if r.version == base then .error ⟨"EPATCHNOOP","nothing to update: the patch already targets " ++ r.key⟩
  else if occupied rules prior r then
    .error ⟨"EPATCHEXISTS","an entry already exists for " ++ r.key ++
      "; use \"npm patch rm\" first or rebase manually"⟩
  else .ok ()

def usable (file : Member) :=
  file.path.parts.all fun part => part.toLower != ".git"

/-- A package cannot supply any part of the throwaway repository's
    administrative directory. Check this before initializing Git. -/
def importable (base next : Array Member) := base.all usable && next.all usable

inductive Outcome where
  | merged (diff : String)
  | conflict (files : Array Member)
  | stale (cause : String)

end Vnpm.Patch.Rebase
