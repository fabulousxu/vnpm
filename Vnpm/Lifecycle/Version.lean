import Vnpm.Package.Bump
import Vnpm.Lifecycle.Environment

namespace Vnpm.Lifecycle

open Package

inductive VersionStep where
  | event (name : String) (pkg : Json) (cmd : Json)
  | save (pkg : Json)
  | git
  deriving BEq, Repr

def versionEvent (pkg : Json) (name : String) : List VersionStep :=
  let cmd := (pkg.get "scripts").get name
  if Update.truthy cmd then [.event name pkg cmd] else []

/-- The CLI resolves event commands here. The library must offer even a
    missing event to the caller's script runner, which resolves it later. -/
def versionSchedule {α : Type} (before after : String → List α) (save git : α)
    (ignoreScripts : Bool) : List α :=
  if ignoreScripts then [save, git]
  else before "preversion" ++ [save] ++ after "version" ++ [git] ++ after "postversion"

def versionSteps (pkg : Json) (next : String) (ignoreScripts : Bool) : List VersionStep :=
  let updated := Bump.manifest pkg next
  versionSchedule (versionEvent pkg) (versionEvent updated) (.save updated) .git ignoreScripts

def versionEnv (change : Bump.Change) : Config.Environment :=
  [("npm_old_version", change.current), ("npm_new_version", change.next)]

end Vnpm.Lifecycle
