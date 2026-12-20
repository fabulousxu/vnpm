import Vnpm.CLI.BuildLog

namespace Vnpm.CLI.InstallScriptsLog

open Graph Config Lifecycle.Review

def entry (e : Entry) : Json :=
  let (name,version) := e.display
  .obj [("name",.str name), ("version",if version.isEmpty then .null else .str version),
        ("path",.str e.node.path), ("scripts",.obj e.scripts)]

def message (cfg : Layers) (xs : List Entry) : String := Id.run do
  if xs.isEmpty || cfg.flag "json" then return ""
  let rows := xs.map fun e =>
    "  " ++ label e.display.1 e.display.2 ++ " (" ++ describe e.scripts ++ ")"
  let help := if cfg.isGlobal then
      "Run `npm install -g --allow-scripts=" ++ String.intercalate "," (xs.map (·.display.1)) ++
        "` to allow these scripts once, or `" ++ BuildLog.suggest xs ++ "` to allow them for all global installs."
    else "Run `npm install-scripts ls` to review, or `npm install-scripts approve <pkg>` to allow."
  let text := String.intercalate "\n" ((BuildLog.blockedMessage xs ++ ":") :: rows ++ ["",help])
  return Install.Command.warning cfg "install-scripts" text

def workspace (cfg : Layers) (n : Node) : String := Id.run do
  if !n.workspace || n.isRoot || (n.pkg.get? "allowScripts").isNone then return ""
  let name := if n.packageName.isEmpty then n.name else n.packageName
  return Install.Command.warning cfg "install-scripts" ("allowScripts in workspace " ++ name ++
    " (" ++ n.path ++ ") is ignored. Move the field to the project root package.json.")

end Vnpm.CLI.InstallScriptsLog
