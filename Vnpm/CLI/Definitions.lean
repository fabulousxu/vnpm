import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI.Definitions

open Config

def kind (d : OptionDoc) : Kind :=
  if d.key == "context-id" then .nullableStrings
  else (kinds.lookup d.key).getD (if d.boolean then .switch else .text)

def table (defs : List OptionDoc) : Argv.Table :=
  {types := defs.flatMap fun d => (d.key :: d.aliases).map fun key => (key,kind d)
   shorts := defs.filterMap fun d =>
     if d.short.isEmpty then none else some (d.short,["--" ++ d.key])}

def select (opts : Bindings) (d : OptionDoc) : Except String Bindings := do
  let keys := (d.key :: d.aliases).filter fun key => (opts.lookup key).isSome
  match keys with
  | [] => return []
  | [key] => return opts.filterMap fun (k,v) => if k == key then some (d.key,v) else none
  | _ => throw ("Please provide only one of " ++ String.intercalate " or " (keys.map ("--" ++ ·)))

/-- BaseCommand.flags parses the original words a second time with a
    command-specific schema. An alias is not an independent setting. -/
def parse (cfg : Layers) (doc : CommandDoc) (raw : List String) (limit : Nat) :
    Except Result Argv := do
  let defs := Usage.flags doc
  let words := raw.drop (doc.path.splitOn " ").length
  let state ← (words.foldlM (Argv.stepWith (table defs)) {}).mapError (commandError cfg "")
  let args := state.finish
  let extra := args.positional.drop limit
  unless extra.isEmpty do
    let many := if extra.length > 1 then "s" else ""
    throw (usageError cfg doc doc.parent ("Unknown positional argument" ++ many ++ ": " ++
      String.intercalate ", " (extra.map redact)))
  let groups ← (defs.mapM (select args.options)).mapError (commandError cfg "")
  return {positional := args.positional, options := groups.flatten}

end Vnpm.CLI.Definitions
