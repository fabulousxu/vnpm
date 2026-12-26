import Vnpm.CLI.Usage
import Vnpm.CLI.Dispatch
import Vnpm.CLI.Definitions

namespace Tests.Usage

open Vnpm.CLI
open Vnpm.CLI.Usage

private def fixture : CommandDoc :=
  ⟨"", "test-command", "Test command description", [""], none, [], false, true, true, false⟩

private def mountain : OptionDoc :=
  ⟨"mountain", "mountain", "--mountain=<mountain>", "Your favorite mountain",
    "", [], [], false, false⟩

-- test/lib/base-cmd.js #10–11. Missing descriptions must not hide the
-- corresponding child or remove its syntax from the options summary.
private def partialDescriptions : IO Unit := do
  let children := ["with-desc", "no-desc"]
  let parent := {fixture with children}
  let child := {fixture with
    parent := parent.name, name := "with-desc", description := "Subcommand with description"}
  let bare := {child with name := "no-desc", description := ""}
  let usage := Usage.render parent [child,bare] []
  unless usage.contains "Subcommands:\n  with-desc\n    Subcommand with description\n\n  no-desc\n\nRun " do
    throw (IO.userError "described and undescribed subcommands")
  let river : OptionDoc := ⟨"river","river","--river=<river>","","",[],[],false,false⟩
  let opts := {fixture with options := some ["mountain","river"]}
  let usage := Usage.render opts [] [mountain,river]
  unless usage.contains "Options:\n[--mountain=<mountain>] [--river=<river>]" &&
      usage.contains "  --mountain\n    Your favorite mountain" && !usage.contains "  --river" do
    throw (IO.userError "flag description or summary")

-- test/lib/base-cmd.js #2,13,14,19,21. Explicit inputs, declared defaults,
-- and positionals have distinct observable representations.
private def commandDefaults : IO Unit := do
  let custom : Definitions.Flag :=
    ⟨{mountain with aliases := ["peak","summit"]}, ["m","M"], some (.text "everest")⟩
  let doc := {fixture with options := some ["mountain"]}
  for (raw, value) in [([], "everest"), (["test-command"], "everest"),
      (["test-command","-m","denali"], "denali"), (["test-command","-M","denali"], "denali"),
      (["test-command","--summit=kilimanjaro"], "kilimanjaro"),
      (["test-command","--mountain="], "")] do
    let .ok scanned := Definitions.scanFlags {} doc raw none [] [custom] |
      throw (IO.userError s!"scanning flags {raw}")
    let .ok parsed := Definitions.projectFlags {} [custom] scanned |
      throw (IO.userError s!"projecting flags {raw}")
    let expected : Vnpm.Config.Bindings := [("mountain",.text value)]
    unless parsed.flags == expected && parsed.positional.isEmpty &&
        parsed.options == (if raw.length < 2 then [] else expected) do
      throw (IO.userError s!"command defaults or short option {raw}")
  let some revoke := lookupDoc? "trust" "revoke" | throw (IO.userError "missing revoke")
  let warning := Argv.positionalNotice "truepositional"
  let .ok parsed := Definitions.parse {} revoke ["trust","revoke","truepositional"] 1 [warning] |
    throw (IO.userError "revoke defaults")
  unless parsed.options.isEmpty && parsed.positional == ["truepositional"] &&
      parsed.flags == [("id",.null),("dry-run",.flag false),("registry",.text "https://registry.npmjs.org/")] &&
      parsed.warnings == [warning] do throw (IO.userError "explicit null and queued warning")
  let many := ["pkg1","extra1","extra2"]
  let defs := Definitions.flags revoke
  let .ok scanned := Definitions.scanFlags {} revoke (["trust","revoke"] ++ many) none [] defs |
    throw (IO.userError "unlimited positional scan")
  let .ok free := Definitions.projectFlags {} defs scanned |
    throw (IO.userError "unlimited positional projection")
  unless free.positional == many && free.flags.lookup "id" == some .null do
    throw (IO.userError "unlimited positionals and default id")
  let .error _ := Definitions.parse {} revoke (["trust","revoke"] ++ many) 1 |
    throw (IO.userError "finite positional limit not checked")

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
  partialDescriptions
  commandDefaults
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
  -- test/lib/npm.js "usage" > "windows always uses browser" and "with browser".
  let base := Vnpm.Config.defaults default
  for windows in [false,true] do
    let initial := base.replace "viewer" (.text (Vnpm.Config.viewerDefault windows))
    let cfg := ({} : Vnpm.Config.Layers).set .defaults initial
    let loaded : Vnpm.Runtime.Loaded := {ctx := default, config := cfg, paths := ⟨"/test", "/prefix"⟩}
    for explicit in [false,true] do
      let config := if explicit then cfg.set .cli {bindings := [("viewer",.text "browser")]} else cfg
      let result := Vnpm.CLI.overview {loaded with config}
      let browser := windows || explicit
      let suffix := if browser then " (in a browser)" else ""
      unless result.exitCode == 0 && result.stderr.isEmpty &&
          result.stdout.contains ("npm help <term>    search for help on <term>" ++ suffix ++ "\n") &&
          result.stdout.contains ("npm help npm       more involved overview" ++ suffix ++ "\n") &&
          result.stdout.contains "(in a browser)" == browser do
        throw (IO.userError s!"usage browser hint for windows={windows}, explicit={explicit}")
  IO.println "Usage tests passed (68 commands, 11 nested commands, flags and routing)."

end Tests.Usage
