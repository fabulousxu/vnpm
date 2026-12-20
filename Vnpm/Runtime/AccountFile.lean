import Vnpm.Runtime.ConfigFile
import Vnpm.Runtime.RegistryAPI

namespace Vnpm.Runtime.AccountFile

open Config CLI RegistryAPI

private def unchanged (layer : Layer) : IO Bool := do
  let some path := layer.path | return false
  for dir in (Path.ancestors (Path.parent path)).reverse do
    match ← (System.FilePath.mk dir).symlinkMetadata.toBaseIO with
    | .ok info => unless info.type == .dir do return false
    | .error (.noFileOrDirectory ..) => break
    | .error _ => return false
  match ← (System.FilePath.mk path).symlinkMetadata.toBaseIO with
  | .ok info =>
    if info.type != .file || layer.raw.isNone then return false
    let .ok text ← (IO.FS.readFile path).toBaseIO | return false
    return layer.raw == some text
  | .error (.noFileOrDirectory ..) => return layer.raw.isNone
  | .error _ => return false

def problem (cfg : Layers) : Result :=
  commandError cfg "EAUTHCONFIG" "Cannot safely update the user configuration."

/-- Use the actual user source and recheck its path and original bytes
    after interaction. Never let a project choose the credential file. -/
def check (cfg : Layers) : Run Layer := do
  let layer := cfg.atSource .user
  if (cfg.find "userconfig").any (·.1 == .project) || !(← unchanged layer) then throw (problem cfg)
  return layer

def save (cfg : Layers) (text : String) : Run Unit := do
  let layer ← check cfg
  if let .error _ ← (saveConfig layer .user text).toBaseIO then throw (problem cfg)

end Vnpm.Runtime.AccountFile
