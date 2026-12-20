import Vnpm.CLI.Command
import Vnpm.CLI.Usage
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI

open Vnpm.Config Vnpm.Runtime

def Result.prepend (r : Result) (messages : String) : Result :=
  { r with stderr := messages ++ r.stderr }

def overview (loaded : Loaded) : Result :=
  let cfg := loaded.config
  .output <| Usage.overview (cfg.string "userconfig") loaded.ctx.appRoot (cfg.flag "long")
    (cfg.string "viewer" == "browser")

def usageError (cfg : Layers) (doc : CommandDoc) (parent reason : String := "") : Result :=
  let intro := if reason.isEmpty then "" else reason ++ "\n\n"
  commandError cfg "EUSAGE" ("\n" ++ intro ++ Usage.command doc parent)

private def runCommand (loaded : Loaded) (doc : CommandDoc) (args : List String) : Result :=
  let cfg := loaded.config
  match doc.path with
  | "root" => .output (loaded.paths.modules cfg.isGlobal)
  | "prefix" => .output (loaded.paths.base cfg.isGlobal)
  | "help" =>
    let topics := match args with
      | first :: rest => if first.toNat?.isSome then rest else args
      | [] => []
    if topics.isEmpty then overview loaded
    else .failure "vnpm: help topic search is not implemented"
  | name => .failure s!"vnpm: command '{name}' is not implemented"

private def execute (loaded : Loaded) (args : Argv) : Result := Id.run do
  let cfg := loaded.config
  let raw := args.command.head?.getD ""
  if raw.isEmpty then return { overview loaded with exitCode := 1 }
  let some name := resolve? raw | return .failure "vnpm: unknown command or unsupported option"
  let some doc := lookupDoc? "" name | return .failure s!"vnpm: missing command descriptor '{name}'"
  if let some err := workspaceConflict? cfg then return err
  let initial := if doc.ownDefinitions || !doc.children.isEmpty then "" else optionMessages cfg args
  match route (cfg.flag "usage") doc raw args.command.tail with
  | .help target parent => return (Result.output (Usage.command target parent)).prepend initial
  | .invalid target parent reason => return (usageError cfg target parent reason).prepend initial
  | .run target rest =>
    if let some err := workspaceError? cfg target.workspaces target.ignoreImplicitWorkspace then
      return err.prepend initial
    let (messages, invalid) := unknownConfigs cfg
    let result := match invalid with
      | some err => err
      | none => runCommand loaded target rest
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
