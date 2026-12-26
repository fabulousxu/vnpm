import Vnpm.CLI.Usage
import Vnpm.CLI.Dispatch

namespace Tests.Usage

open Vnpm.CLI
open Vnpm.CLI.Usage

-- test/lib/npm.js "workspaces in global mode", "--no-workspaces with
-- --workspace" and lib/commands/query.js's post-super JSON setting.
private def queryDispatch : IO Unit := do
  let base := ({} : Vnpm.Config.Layers).set .defaults (Vnpm.Config.defaults default)
  let plan := fun (name : String) (options : Vnpm.Config.Bindings) =>
    let config := base.set .cli {bindings := options}
    let loaded : Vnpm.Runtime.Loaded := {ctx := default, config, paths := ⟨"/test", "/prefix"⟩}
    (prepare loaded {positional := [name], options}).action
  let globalOpts : Vnpm.Config.Bindings :=
    [("global", .flag true), ("workspaces", .flag true), ("json", .flag false)]
  let .done err := plan "query" globalOpts | throw (IO.userError "query global workspace dispatch")
  let .done plain := plan "ls" globalOpts | throw (IO.userError "ls global workspace dispatch")
  let message := "Workspaces not supported for global packages"
  unless err.exitCode == 1 && plain.exitCode == 1 && err.stderr == "npm error " ++ message ++ "\n" &&
      err.stderr == plain.stderr && err.stdout == jsonError "" message && plain.stdout.isEmpty do
    throw (IO.userError "only query should override --no-json for workspace errors")
  for json in [false, true] do
    let .done conflict := plan "query" [("workspaces", .flag false), ("workspace", .text "a"),
        ("json", .flag json)] | throw (IO.userError "query conflicting workspace switches")
    let reason := "Cannot use --no-workspaces and --workspace at the same time"
    unless conflict.exitCode == 1 && conflict.stderr == "npm error " ++ reason ++ "\n" &&
        conflict.stdout == (if json then jsonError "" reason else "") do
      throw (IO.userError "workspace conflict must precede query's JSON setting")
  let .command .query _ _ cfg := plan "query" [("json", .flag false)] |
    throw (IO.userError "query should reach its handler")
  unless cfg.flag "json" do throw (IO.userError "query did not initialize JSON output")

def run : IO Unit := do
  queryDispatch
  let roots := commandDocs.filter (·.parent.isEmpty)
  unless roots.map CommandDoc.name == catalog.map Command.name &&
      commandDocs.length == 79 && (commandDocs.map CommandDoc.path).eraseDups.length == 79 do
    throw <| IO.userError "usage catalog missing or duplicate command"
  for doc in commandDocs do
    for key in doc.options.getD [] do
      unless optionDocs.any (·.ref == key) do
        throw <| IO.userError s!"{doc.path}: missing option {key}"
    let actual := (commandDocs.filter (·.parent == doc.path)).map CommandDoc.name
    unless doc.children == actual do
      throw <| IO.userError s!"{doc.path}: inconsistent subcommands"
    let full := command doc doc.parent
    unless full.startsWith doc.description && full.contains ("npm " ++ doc.path) do
      throw <| IO.userError s!"missing usage for {doc.path}"

  let some trust := lookupDoc? "" "trust" | throw <| IO.userError "missing trust"
  let .help github parent := route true trust "tru" ["github"] |
    throw <| IO.userError "expected help"
  let text := command github parent
  unless text.contains "npm tru github" && text.contains "--file (required)" &&
      text.contains "--repository|--repo" && text.endsWith "Run \"npm help tru\" for more info" do
    throw <| IO.userError "nested usage or flag descriptions"
  let .invalid _ _ "Unknown subcommand: git" := route true trust "trust" ["git"] |
    throw <| IO.userError "subcommand names do not accept prefixes"
  let .run target ["a"] := route false trust "trust" ["list", "a"] |
    throw <| IO.userError "subcommand should consume one word"
  unless target.path == "trust list" do throw <| IO.userError "incorrect namespace"
  unless names (some 24) == names (some 40) && names (some 80) == names &&
      names (some 40) != names do throw <| IO.userError "column bounds"
  -- test/lib/npm.js "usage" > "set process.stdout.columns".
  for (columns, expected) in [(0,60),(1,24),(10,24),(24,24),(40,24),(41,25),
      (75,59),(76,60),(90,60),(100,60)] do
    unless nameWidth (some columns) == expected do
      throw (IO.userError s!"unexpected short-help width at {columns} columns")
  unless names (some 0) == names && names (some 41) != names (some 40) &&
      names (some 75) != names (some 76) do throw (IO.userError "short-help wrapping boundaries")
  IO.println "Usage tests passed (68 commands, 11 nested commands, flags and routing)."

end Tests.Usage
