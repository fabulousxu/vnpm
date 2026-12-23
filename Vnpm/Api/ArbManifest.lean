import Vnpm.Api.Protocol
import Vnpm.Package.Normalize

namespace Vnpm.Api.ArbManifest
open Package

/-- The glob provider returns names relative to a directory. Repeated
    basenames overwrite their previous target in insertion order. -/
def binEntry (folder item : String) : Option (String × Json) := do
  guard (!item.isEmpty && !item.startsWith ".")
  let key := ((item.dropEndWhile (· == '/')).toString.splitOn "/").getLast?.getD ""
  guard (key != "__proto__")
  return (key,.str (folder ++ "/" ++ unixPath item))

def discovered (folder : String) (items : List String) :=
  Json.object (items.filterMap (binEntry folder))

def plan : Json → Result
  | .arr [.str "folder",.str path] => .ok (.str (unixPath path))
  | .arr [.str "normalize",pkg@(.obj _),.null] => .ok (Normalize.withBins pkg)
  | .arr [.str "normalize",pkg@(.obj _),.str path,.arr items] => do
    let some raw := items.mapM Json.string? | throw invalid
    return Normalize.withBins pkg (some (discovered (unixPath path) raw))
  | _ => .error invalid

end Vnpm.Api.ArbManifest
