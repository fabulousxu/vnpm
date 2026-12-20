import Vnpm.CLI.HelpData
import Vnpm.CLI.Catalog
import Vnpm.CLI.Result

namespace Vnpm.CLI

def lookupDoc? (parent name : String) : Option CommandDoc :=
  commandDocs.find? (fun doc => doc.parent == parent && doc.name == name)

inductive Route where
  | help (doc : CommandDoc) (parent : String)
  | invalid (doc : CommandDoc) (parent reason : String)
  | run (doc : CommandDoc) (args : List String)

/-- Subcommands use exact names. Preserve the parent's original spelling for nested help. -/
def route (usage : Bool) (doc : CommandDoc) (raw : String) (args : List String)
    (parent := "") : Route :=
  if doc.children.isEmpty then
    if usage then .help doc parent else .run doc args
  else
    let name := args.head?.getD ""
    if name.isEmpty then
      if usage then .help doc parent else .invalid doc parent ""
    else
      match lookupDoc? doc.path name with
      | none => .invalid doc parent ("Unknown subcommand: " ++ name)
      | some child =>
        let path := if parent.isEmpty then raw else parent ++ " " ++ raw
        if usage then .help child path else .run child args.tail

namespace Usage

private def flags (doc : CommandDoc) : List OptionDoc :=
  (doc.options.getD []).filterMap fun id => optionDocs.find? (·.ref == id)

private def optionSummary (defs : List OptionDoc) : String := Id.run do
  let mut seen := []
  let mut lines := []
  let mut line := ""
  for opt in defs do
    if seen.contains opt.key then continue
    seen := opt.exclusive ++ seen
    let group := opt.exclusive.map fun key =>
      let found := (defs.find? (·.key == key)).orElse fun _ => optionDocs.find? (·.ref == key)
      (found.map OptionDoc.usage).getD ""
    let text := "[" ++ String.intercalate "|" (opt.usage :: group) ++ "]"
    if !line.isEmpty && line.length + text.length > 80 then
      lines := line :: lines
      line := ""
    line := if line.isEmpty then text else line ++ " " ++ text
  return String.intercalate "\n" (line :: lines).reverse

private def optionLines (opt : OptionDoc) : List String :=
  if opt.description.isEmpty then [] else
    let names := (if opt.short.isEmpty then [] else ["-" ++ opt.short]) ++
      (opt.key :: opt.aliases).map ("--" ++ ·)
    let required := if opt.required then " (required)" else ""
    ["  " ++ String.intercalate "|" names ++ required, "    " ++ opt.description, ""]

def command (doc : CommandDoc) (parent := "") (descriptions := true) : String := Id.run do
  let path := if parent.isEmpty then doc.name else parent ++ " " ++ doc.name
  let mut lines := [doc.description, "", "Usage:"] ++
    doc.forms.map (fun form => ("npm " ++ path ++ " " ++ form).trimAscii.toString)
  if !doc.children.isEmpty then
    let children := doc.children.filterMap (lookupDoc? doc.path)
    let forms := children.map fun child =>
      "npm " ++ path ++ " " ++ child.name ++ " " ++ String.intercalate "," child.forms
    let descriptions := children.map fun child =>
      "  " ++ child.name ++ (if child.description.isEmpty then "" else "\n    " ++ child.description)
    lines := lines ++ forms ++ ["", "Subcommands:", String.intercalate "\n\n" descriptions, "",
      s!"Run \"npm {doc.name} <subcommand> --help\" for more info on a subcommand."]
  if doc.options.isSome then
    let defs := flags doc
    lines := lines ++ ["", "Options:", optionSummary defs]
    if descriptions && !defs.isEmpty then
      lines := lines ++ [""] ++ defs.flatMap optionLines
  let aliases := ((catalog.find? (·.name == doc.name)).map Command.aliases).getD []
  if !aliases.isEmpty then
    let label := if aliases.length == 1 then "alias: " else "aliases: "
    lines := lines ++ ["", label ++ String.intercalate ", " aliases]
  let topic := if parent.isEmpty then doc.name else ((parent.splitOn " ").head?.getD parent)
  return String.intercalate "\n" (lines ++ ["", s!"Run \"npm help {topic}\" for more info"])

private def spaces (n : Nat) : String := String.ofList (List.replicate n ' ')

def names (columns : Option Nat := none) : String := Id.run do
  let width := (columns.map fun n => min 60 (max 24 (n - 16))).getD 60
  let mut lines := []
  let mut line := ""
  for cmd in catalog do
    if line.length + cmd.name.length + 2 < width then
      line := line ++ ", " ++ cmd.name
    else
      lines := (line ++ ",") :: lines
      line := cmd.name
  return "\n    " ++ ((String.intercalate "\n    " (line :: lines).reverse).drop 2).toString

def allCommands : String :=
  let width := catalog.foldl (fun n c => max n c.name.length) 0
  let separator := "\n" ++ spaces (width + 5)
  String.intercalate "\n" <| catalog.filterMap fun c => do
    let doc ← lookupDoc? "" c.name
    return "\n    " ++ c.name ++ spaces (width - c.name.length + 1) ++
      (command doc "" false).replace "\n" separator

def overview (userconfig root : String) (long browser : Bool) (columns : Option Nat := none) : String :=
  let suffix := if browser then " (in a browser)" else ""
  String.intercalate "\n" [
    "npm <command>", "", "Usage:", "",
    "npm install        install all the dependencies in your project",
    "npm install <foo>  add the <foo> dependency to your project",
    "npm test           run this project's tests",
    "npm run <foo>      run the script named <foo>",
    "npm <command> -h   quick help on <command>",
    "npm -l             display usage info for all commands",
    "npm help <term>    search for help on <term>" ++ suffix,
    "npm help npm       more involved overview" ++ suffix,
    "", "All commands:", if long then allCommands else names columns, "",
    "Specify configs in the ini-formatted file:", "    " ++ userconfig,
    "or on the command line via: npm <command> --key=value", "",
    "More configuration info: npm help config", "Configuration fields: npm help 7 config", "",
    "npm@" ++ npmVersion ++ " " ++ root]

end Usage

end Vnpm.CLI
