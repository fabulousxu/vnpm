import Vnpm.Config.Edit
import Vnpm.Runtime.Write

namespace Vnpm.Runtime

open Config

def saveConfig (layer : Layer) (location : Edit.Location) (content : String) : IO Unit := do
  let some path := layer.path | throw (IO.userError "Missing configuration path")
  if content.isEmpty then removeFileIfPresent path layer.raw
  else replaceFile path layer.raw content location.permissions

end Vnpm.Runtime
