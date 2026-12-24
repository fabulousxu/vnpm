import Vnpm.Config.Input
import Vnpm.Runtime.Files
import Std.Internal.UV.System

namespace Vnpm.Runtime

open Config

def findNode (env : Environment) (cwd : String) : IO String := do
  let windows := System.Platform.isWindows
  let var := if windows then env.find? (fun p => p.1.toLower == "path") |>.map Prod.snd else env.lookup "PATH"
  for dir in (var.getD "").splitOn (if windows then ";" else ":") do
    let candidate := Path.systemAbsolute (Path.systemAbsolute cwd dir) (if windows then "node.exe" else "node")
    if ← isFile candidate then
      if let .ok path ← (IO.FS.realPath candidate).toBaseIO then return path.toString
  return (← IO.appPath).toString

/-- Used while locating the workspace root, before a full configuration
    exists. Use the same executable search as ordinary command startup. -/
def currentNode : IO String := do
  let env := (← Std.Internal.UV.System.osEnviron).toList
  findNode env (← IO.Process.getCurrentDir).toString

end Vnpm.Runtime
