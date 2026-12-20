import Vnpm.CLI.Command
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI

open Vnpm.Config Vnpm.Runtime

def Result.prepend (r : Result) (messages : String) : Result :=
  { r with stderr := messages ++ r.stderr }

private def execute (loaded : Loaded) (args : Argv) : Result := Id.run do
  let cfg := loaded.config
  let raw :: _ := args.command | return .failure "vnpm: expected a command"
  let some name := resolve? raw | return .failure "vnpm: unknown command or unsupported option"
  if name != "prefix" && name != "root" then
    return .failure s!"vnpm: command '{name}' is not implemented"
  let initial := optionMessages cfg args
  if let some err := workspaceError? cfg false true then return err.prepend initial
  let (messages, invalid) := unknownConfigs cfg
  let result := match invalid with
    | some err => err
    | none => .output (if name == "root" then loaded.paths.modules cfg.isGlobal
        else loaded.paths.base cfg.isGlobal)
  return result.prepend (initial ++ messages)

def dispatch (loaded : Loaded) (args : Argv) : Result := Id.run do
  let cfg := loaded.config
  let mut messages := configMessages loaded
  if args.isVersion then return (Result.output npmVersion).prepend messages
  if let some (source, value) := cfg.find "extension-file" then
    if value != .null && ![.cli, .project, .defaults].contains source then
      let why := "`extension-file` may only be set in project config or on the command line, " ++
        s!"not from {source.label} config"
      return (commandError cfg "ENPMEXTENSIONCONFIG" why).prepend messages
  if cfg.flag "force" then
    messages := messages ++ logLines cfg "warn" "using --force Recommended protections disabled."
  return (execute loaded args).prepend messages

end Vnpm.CLI
