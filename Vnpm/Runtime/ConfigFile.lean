import Vnpm.Config.Edit
import Vnpm.Runtime.Write
import Vnpm.Runtime.Progress
import Vnpm.Config.Editor

namespace Vnpm.Runtime

open Config

def saveConfig (layer : Layer) (location : Edit.Location) (content : String) : IO Unit := do
  let some path := layer.path | throw (IO.userError "Missing configuration path")
  if content.isEmpty then removeFileIfPresent path layer.raw
  else replaceFile path layer.raw content location.permissions

def openEditor (ctx : Context) (cfg : Layers) (terminal : Progress.Input) : IO UInt32 := do
  let target := (Edit.destination cfg).target
  let some loc := Edit.file? target | do
    if (Edit.nonFile? target).isSome then throw (IO.userError (Edit.invalidLocation target))
    throw (IO.userError "Cannot read properties of undefined (reading 'source')")
  let layer := cfg.atSource loc.source
  let some path := layer.path | throw (IO.userError "Missing configuration path")
  let some cmd := Editor.invocation (cfg.string "editor") path |
    throw (IO.userError "Missing editor command")
  let content := Ini.encode layer.document
  let progress := cfg.read .defaults "progress" == some (.flag true)
  let template := Editor.template ctx loc path content progress
  if content.isEmpty then
    removeFileIfPresent path layer.raw
    replaceFile path none template none
  else replaceFile path layer.raw template loc.permissions
  -- For config edit the only remaining output is the final result. Its
  -- formatter handles input.end, including the JSON and footer boundaries.
  terminal.pause
  let child ← IO.Process.spawn { cmd := cmd.program, args := cmd.args.toArray }
  child.wait

end Vnpm.Runtime
