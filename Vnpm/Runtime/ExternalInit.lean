import Vnpm.Package.Init.External
import Vnpm.Runtime.ExecInstall

namespace Vnpm.Runtime.ExternalInit

open CLI Config Package.Init

structure Session where
  loaded : Loaded
  doc : CommandDoc
  scripts : Script.Session
  manifests : IO.Ref (Graph.Map Exec.Git.Manifest)
  name : String
  rest : List String

def session (loaded : Loaded) (doc : CommandDoc) (name : String) (rest : List String) : IO Session := do
  return ⟨loaded,doc,← Script.session doc.path,← IO.mkRef {},name,rest⟩

def Session.invoke (s : Session) (dir : String) : IO Result := do
  let cfg := s.loaded.config
  let ctx := Package.Spec.Context.mk s.loaded.ctx.cwd s.loaded.ctx.home
  let req ← match External.request ctx cfg s.name s.rest with
    | .error err => return commandError cfg err.code err.message
    | .ok req => pure req
  let c : ExecCommand.Context := {
    loaded := s.loaded, session := s.scripts, manifests := s.manifests, call := req.call
    location := ExecCommand.location s.loaded (some {path := dir}) true
    policy := External.policy }
  ExecCommand.execute c s.doc req.initializer.argv req.packages

end Vnpm.Runtime.ExternalInit
