import Vnpm.Runtime.Files
import Vnpm.Config.Paths
import Vnpm.Data.ManifestJson

namespace Vnpm.Runtime

def readJson (path : String) : IO (Except String Json) := do
  unless ← isFile path do return .error s!"not a file: {path}"
  match ← (IO.FS.readFile path).toBaseIO with
  | .error err => return .error err.toString
  | .ok contents => return ManifestJson.parseFile contents

def readPackage (dir : String) : IO (Except String Json) :=
  readJson (Config.Path.systemAbsolute dir "package.json")

end Vnpm.Runtime
