import Vnpm.Commands.PatchCatalog
import Vnpm.Runtime.PatchEdit

namespace Vnpm.PatchCommand

open CLI Config Vnpm.Runtime Patch.Selection

def target (loaded : Loaded) (cl : HttpClient.Client) (arg : String) : PatchEdit.Run (Release × String) := do
  let cfg := loaded.config
  let spec ← ExceptT.mk (pure (parse loaded arg))
  if !spec.registry then
    let e := nonRegistry arg
    throw (commandError cfg e.code e.message)
  let tree ← ExceptT.mk (actual loaded)
  match Patch.Selection.add tree spec with
  | .error e => throw (commandError cfg e.code e.message)
  | .ok (some r) => return (r,"")
  | .ok none =>
    let some (req, _) := spec.registryTarget? | throw (commandError cfg "" "Missing registry spec")
    let packet ← PatchEdit.manifest cl req
    return (⟨packet.data.text "name",packet.data.text "version"⟩,packet.notice)

def hint (dir : System.FilePath) := "When done, run: npm patch commit " ++ dir.toString

def add (loaded : Loaded) (arg : String) : IO Result := PatchEdit.result loaded do
  let cl ← PatchEdit.client loaded
  let (r,notes) ← target loaded cl arg
  let _ ← ExceptT.mk (pure (PatchEdit.request loaded.config r))
  let dir ← PatchEdit.makeDirectory loaded r
  let (data,notice) ← PatchEdit.download cl r
  PatchEdit.populate loaded.config dir data
  let msg := "You can now edit the following directory: " ++ dir.toString ++ "\n" ++ hint dir
  return {stdout := msg ++ "\n", stderr := notes ++ notice}

end Vnpm.PatchCommand
