import Vnpm.CLI.Trace
import Vnpm.CLI.FlagData

namespace Vnpm.CLI.Definitions

open Config

def kind (d : OptionDoc) : Kind :=
  if d.key == "context-id" then .nullableStrings
  else (kinds.lookup d.key).getD (if d.boolean then .switch else .text)

/-- Help displays a short option as text. The parser needs each spelling
    separately, and must distinguish no default from an explicit null. -/
structure Flag extends OptionDoc where
  shortcuts : List String
  fallback : Option Value := none

instance : Coe OptionDoc Flag where
  coe doc := ⟨doc, if doc.short.isEmpty then [] else [doc.short], none⟩

def flags (doc : CommandDoc) : List Flag :=
  (Usage.flags doc).map fun opt =>
    match if doc.ownDefinitions then settings.lookup opt.ref else none with
    | some (shortcuts, value) => ⟨opt, shortcuts, some value⟩
    | none => opt

def table (defs : List Flag) : Argv.Table :=
  {types := defs.flatMap fun d => (d.key :: d.aliases).map fun key => (key,kind d.toOptionDoc)
   shorts := defs.flatMap fun d => d.shortcuts.map fun short => (short,["--" ++ d.key])}

def select (opts : Bindings) (d : OptionDoc) : Except String Bindings := do
  let keys := (d.key :: d.aliases).filter fun key => (opts.lookup key).isSome
  match keys with
  | [] => return []
  | [key] => return opts.filterMap fun (k,v) => if k == key then some (d.key,v) else none
  | _ => throw ("Please provide only one of " ++ String.intercalate " or " (keys.map ("--" ++ ·)))

/-- A warning survives the command-specific parse if its value still occurs
    as a positional. Preserve the queue order and repeated occurrences. -/
def retained (queued remains : List String) : List String :=
  let notices := remains.map Argv.positionalNotice
  queued.filter notices.contains

def positionalWarnings (queued remains : List String) (hidden : Bool) : List String :=
  (retained queued remains).map fun message =>
    if hidden then Argv.positionalNotice "***" else redact message

/-- BaseCommand.flags parses the original words a second time with a
    command-specific schema. An alias is not an independent setting. -/
def scanFlags (cfg : Layers) (doc : CommandDoc) (raw : List String) (limit : Option Nat)
    (queued : List String) (defs : List Flag) : Except Result Argv := do
  let words := raw.drop (doc.path.splitOn " ").length
  let state ← (words.foldlM (Argv.stepWith (table defs)) {}).mapError (commandError cfg "")
  let args := state.finish
  let extra := (limit.map args.positional.drop).getD []
  unless extra.isEmpty do
    let many := if extra.length > 1 then "s" else ""
    throw (usageError cfg doc doc.parent ("Unknown positional argument" ++ many ++ ": " ++
      String.intercalate ", " (extra.map redact)))
  -- validateCli flushes warnings after the positional limit check, before
  -- alias conflicts and other command-specific failures.
  let warnings := positionalWarnings queued args.positional (Trace.privateArgs [] raw)
  return {args with warnings}

def scan (cfg : Layers) (doc : CommandDoc) (raw : List String) (limit : Nat)
    (queued : List String) : Except Result Argv :=
  scanFlags cfg doc raw (some limit) queued (flags doc)

/-- Keep the explicit bindings available for presence checks. The merged
    flags contain the declared defaults in definition order. -/
structure Parsed extends Argv where
  flags : Bindings

def withDefault (d : Flag) (explicit : Bindings) : Bindings :=
  if explicit.isEmpty then d.fallback.toList.map (d.key, ·) else explicit

def projectFlags (cfg : Layers) (defs : List Flag) (args : Argv) : Except Result Parsed := do
  let groups ← (defs.mapM fun d => select args.options d.toOptionDoc).mapError (commandError cfg "")
  return ⟨{args with options := groups.flatten}, (defs.zipWith withDefault groups).flatten⟩

def project (cfg : Layers) (doc : CommandDoc) (args : Argv) : Except Result Parsed :=
  projectFlags cfg (flags doc) args

def parse (cfg : Layers) (doc : CommandDoc) (raw : List String) (limit : Nat)
    (queued : List String := []) : Except Result Parsed := do
  project cfg doc (← scan cfg doc raw limit queued)

end Vnpm.CLI.Definitions
