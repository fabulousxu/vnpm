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

def versionSteps (pkg : Json) (next : String) (ignoreScripts : Bool) : List VersionStep :=
  let updated := Bump.manifest pkg next
  if ignoreScripts then [.save updated, .git]
  else versionEvent pkg "preversion" ++ [.save updated] ++
    versionEvent updated "version" ++ [.git] ++ versionEvent updated "postversion"

def versionEnv (change : Bump.Change) : Config.Environment :=
  [("npm_old_version", change.current), ("npm_new_version", change.next)]

end Vnpm.Lifecycle
