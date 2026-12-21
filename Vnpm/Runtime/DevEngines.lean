import Vnpm.CLI.DevEngines
import Vnpm.Runtime.Manifest
import Vnpm.Runtime.Reify

namespace Vnpm.Runtime.DevEngines

open CLI Config

private def platformLibc (os : String) : IO String := do
  if os != "linux" then return ""
  let .ok text ← (IO.FS.readFile "/usr/bin/ldd").toBaseIO | return ← Reify.hostLibc os
  if text.contains "musl" then return "musl"
  if text.contains "GNU C Library" then return "glibc"
  return ""

def current (info : NodeInfo) (installed := CLI.npmVersion) : IO Json := do
  let item := fun (name : String) (version : Option String) =>
    Json.obj ([("name", .str name)] ++ version.toList.map (fun v => ("version",Json.str v)))
  let os ← Std.Internal.UV.System.osUname
  return .obj [
    ("cpu",item info.arch none),
    ("libc",item (← platformLibc info.platform) none),
    ("os",item info.platform (some os.release)),
    ("packageManager",item "npm" (some installed)),
    ("runtime",item "node" (some ("v" ++ info.versions.text "node")))]

/-- The local project root supplies devEngines even under -w. Like the
    reference this preflight ignores a missing or unparseable manifest.
    The target command remains responsible for its own manifest errors. -/
def before (loaded : Loaded) : IO Result := do
  let cfg := loaded.config
  if cfg.isGlobal then return {}
  let .ok pkg ← readPackage loaded.paths.localPrefix | return {}
  let some wanted := pkg.get? "devEngines" | return {}
  let env ← match ← nodeInfo loaded.ctx with
    | .ok info => current info cfg.toolVersion
    | .error e => return commandError cfg "" e
  match Package.DevEngines.check wanted env with
  | .error why => return commandError cfg "" why
  | .ok failures =>
    return CLI.DevEngines.result cfg (Package.DevEngines.review failures (cfg.flag "force"))

end Vnpm.Runtime.DevEngines
