import Vnpm.CLI.Usage

namespace Tests.Usage

open Vnpm.CLI
open Vnpm.CLI.Usage

def run : IO Unit := do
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
  IO.println "Usage tests passed (68 commands, 11 nested commands, flags and routing)."

end Tests.Usage
