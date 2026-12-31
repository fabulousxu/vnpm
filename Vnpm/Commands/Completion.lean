import Vnpm.Assets
import Vnpm.CLI.Argv
import Vnpm.CLI.Usage
import Vnpm.CLI.Command
import Vnpm.Config.Input
import Vnpm.Config.Numeric
import Vnpm.Commands.Help
import Vnpm.Data.Utf16Prefix
import Vnpm.Data.Kmp
import Vnpm.Package.Manifest

namespace Vnpm.Completion

open Vnpm.CLI

/-- This is the shell-facing npm compatibility asset. It is emitted, never executed here. -/
def script : String :=
  let source := Assets.completion
  if source.startsWith "#!" then String.intercalate "\n" (source.splitOn "\n").tail else source

def unescape (word : String) : String :=
  if word.startsWith "'" then ((word.drop 1).toString.dropSuffix "'").toString
  else word.replace "\\ " " "

private def splitWords (line : String) : List String := Id.run do
  let mut words := []
  let mut word := ""
  let mut space := false
  for c in line.toList do
    if JS.whitespace c then
      if !space then words := word :: words
      word := ""
      space := true
    else
      word := word.push c
      space := false
  return (word :: words).reverse

/-- JS ToIntegerOrInfinity truncates toward zero before slice applies
    its negative endpoint relative to the length. None represents NaN. -/
def magnitude (d : Decimal) := (Decimal.divide (.ofNat d.mantissa.natAbs) d.exponent).toNat

def sliceEnd (count : Nat) : Option Config.Value → Nat
  | some (.number d) =>
    let n := magnitude d
    if d.mantissa < 0 && n != 0 then count - n else min count n
  | some .infinity => count
  | _ => 0

/-- An actual array property access does not truncate or wrap around. -/
def wordIndex? : Option Config.Value → Option Nat
  | some (.number d) =>
    let n := magnitude d
    if d.mantissa < 0 || Decimal.lt (.fromInt n) d then none else some n
  | _ => none

def shellPosition : Option Config.Value → Bool
  | some (.number d) => !Decimal.lt 2 d
  | some .infinity => false
  | _ => true

def previousWord (prior : List String) (index : Option Config.Value) : String :=
  if wordIndex? index == some prior.length then prior.getLast?.getD "" else ""

/-- Try suffixes of the text before the cursor, longest first. -/
def firstMatch (word : List Nat) : List Nat → List Nat
  | [] => []
  | c :: rest =>
    if (c :: rest).isPrefixOf word then c :: rest else firstMatch word rest

/-- Only the last word-length units can participate. Preserve the small
    direct scan and skip table construction on an exact cursor suffix. -/
def overlap (word text : List Nat) : List Nat :=
  let width := word.length
  let part := text.drop (text.length - width)
  if width ≤ 32 then firstMatch word part
  else if part.isPrefixOf word then part
  else Kmp.longest word part

structure Cursor where
  index : Option Config.Value
  word : String
  fragment : String
  prior : List String
  positional : List String
  fish : Bool
  /-- A high surrogate that cannot be represented in fragment. -/
  high? : Option Nat := none
  deriving Repr, BEq

def cursor? (env : Config.Environment) (args : List String) : Option Cursor := do
  let index := Config.Numeric.parse? (← env.lookup "COMP_CWORD")
  let line ← env.lookup "COMP_LINE"
  let point := sliceEnd (Utf16.length line) (Config.Numeric.parse? (← env.lookup "COMP_POINT"))
  let words := if line.contains " -" && !args.any (·.startsWith "-") then splitWords line else args
  let words := words.map unescape
  let prior := words.take (sliceEnd words.length index)
  let key := wordIndex? index
  let raw := (key.bind (fun i => args[i]?)).getD ""
  let matched := overlap (Utf16.units raw) ((Utf16.units line).take point)
  let fragment := unescape (Utf16.takeUnits raw matched.length)
  let parsed := (prior.foldlM Argv.step {}).toOption
  let positional := (parsed.map (·.finish.positional)).getD []
  let word := (key.bind (fun i => words[i]?)).getD ""
  return ⟨index, word, fragment, prior, positional, env.lookup "COMP_FISH" == some "true", Utf16.trailingHigh? matched⟩

def names : List String := catalog.map Command.name ++ aliasOrder

def commands (fragment : String) : List String :=
  let matching := names.filter (·.startsWith fragment)
  match (matching.filterMap resolve?).eraseDups with
  | [target] => [target]
  | _ => matching

/-- A legacy subcommand inherits a null definitions field. npm distinguishes this
    from an empty array when processing a flag or its value. -/
private def custom (name child : String) : Option (List OptionDoc) := Id.run do
  if let some sub := lookupDoc? name child then
    return if sub.ownDefinitions then some (Usage.flags sub) else none
  let some doc := lookupDoc? "" name | return some []
  return some (if doc.ownDefinitions then Usage.flags doc else [])

def splitFlag (word : String) : String × String × String :=
  let dashes := (word.takeWhile (· == '-')).toString
  let flag := (word.drop dashes.length).toString
  let pieces := flag.splitOn "no-"
  let count := min (pieces.length - 1) (pieces.takeWhile String.isEmpty).length
  let neg := String.join (List.replicate count "no-")
  (dashes, neg, (flag.drop neg.length).toString)

def option? (opts : List OptionDoc) (key : String) : Option OptionDoc :=
  opts.find? (·.key == key) <|> opts.find? (·.aliases.contains key)

def isFlag (opts : List OptionDoc) (word : String) : Bool :=
  let (_, neg, key) := splitFlag word
  (option? opts key).any fun d => d.boolean || !neg.isEmpty

def flags (opts : List OptionDoc) (word : String) : List String :=
  let (dashes, neg, _) := splitFlag word
  let keys := (opts.flatMap fun d => d.key :: d.aliases).eraseDups
  let neg := if neg.isEmpty then "no-" else neg
  keys.map (dashes ++ ·) ++ (keys.filter (isFlag opts)).map (dashes ++ neg ++ ·)

private def config (action : String) (rest : List String) (fragment : String) : List String :=
  match action with
  | "" => ["get", "set", "delete", "ls", "rm", "edit", "fix"] ++
      (if fragment == "l" then [] else ["list"])
  | "set" => if rest.isEmpty then configKeys else []
  | "get" | "delete" | "rm" => configKeys
  | _ => []

structure ProviderError where
  message : String
  code : Option String := none
  deriving Repr, BEq

private def unrecognized (sub : String) (code : Option String := none) : ProviderError :=
  { message := sub ++ " not recognized", code }

private def choices (args values : List String) (aliases : List String := [])
    (code : Option String := none) : Except ProviderError (List String) :=
  match args with
  | [] => .ok values
  | sub :: _ => if values.contains sub || aliases.contains sub then .ok []
    else .error (unrecognized sub code)

private def access : List String → Except ProviderError (List String)
  | [] => .ok ["get", "grant", "list", "revoke", "set"]
  | ["grant"] => .ok ["read-only", "read-write"]
  | ["list"] | ["ls"] => .ok ["packages", "collaborators"]
  | ["get"] => .ok ["status"]
  | ["set"] => .ok ["status=public", "status=private", "mfa=none", "mfa=publish", "mfa=automation",
    "2fa=none", "2fa=publish", "2fa=automation"]
  | ["revoke"] => .ok []
  | [sub] => .error (unrecognized sub)
  | _ => .ok []

/-- Command providers can reject an unknown subcommand. Retain the diagnostic
    here until the shell-facing completion wrapper handles it. -/
def subcommands (name : String) (args : List String) : Except ProviderError (List String) :=
  match name, args with
  | "access", _ => access args
  | "audit", _ => choices args ["fix", "signatures"] (code := some "EUSAGE")
  | "cache", [] => .ok ["add", "clean", "verify", "ls", "npx"]
  | "dist-tag", [] => .ok ["add", "rm", "ls"]
  | "install-scripts", _ => choices args ["approve", "deny", "ls", "prune"]
  | "org", _ => choices args ["set", "rm", "ls"] ["add"]
  | "patch", [] => .ok ["add", "commit", "update", "ls", "rm"]
  | "profile", _ =>
    match args.headD "" with
    | "" => .ok ["enable-2fa", "disable-2fa", "get", "set"]
    | "enable-2fa" | "enable-tfa" => .ok ["auth-and-writes", "auth-only"]
    | "disable-2fa" | "disable-tfa" | "get" | "set" => .ok []
    | sub => .error (unrecognized sub)
  | "team", _ => choices args ["create", "destroy", "add", "rm", "ls"]
  | "token", _ => choices args ["list", "revoke", "create"]
  | "version", [] => .ok ["major", "minor", "patch", "premajor", "preminor", "prepatch",
    "prerelease", "from-git"]
  | _, [] => .ok (((lookupDoc? "" name).map CommandDoc.children).getD [])
  | _, _ => .ok []

inductive Source where
  | ready (values : List String)
  | error (message : String)
  | scripts
  | installed
  | installedDeep
  | installFolder
  | linkNames
  | owners
  | packages
  | pages
  | fields (spec : String)
  | shells
  deriving Repr, BEq

/-- Both JavaScript flag patterns use a dot without the dotAll flag. -/
def multiline (word : String) : Bool :=
  word.toList.any fun c => ['\n','\r','\u2028','\u2029'].contains c

def optionSource (cursor : Cursor) (defs : Option (List OptionDoc)) : Option Source := Id.run do
  if cursor.prior.contains "--" then return none
  if cursor.word.startsWith "-" then
    if multiline cursor.word then return some (.error "Cannot read properties of null (reading '1')")
    let some opts := defs | return some (.error "customDefs is not iterable")
    return some (.ready (flags opts cursor.word))
  let previous := previousWord cursor.prior cursor.index
  if previous.startsWith "-" then
    if multiline previous then return some (.error "Cannot read properties of null (reading '2')")
    let some opts := defs | return some (.error "Cannot read properties of null (reading 'find')")
    if !isFlag opts previous then return some (.ready [])
  return none

def plan (cursor : Cursor) : Source := Id.run do
  let raw := cursor.positional[1]?.getD ""
  let args := cursor.positional.drop 2
  let name := (resolve? raw).getD ""
  if let some result := optionSource cursor (custom name (args.headD "")) then return result
  if raw.isEmpty then return .ready (commands cursor.fragment)
  if name == "completion" && shellPosition cursor.index && cursor.fragment.isEmpty then return .shells
  if name == "help" && args.isEmpty then return .pages
  if name == "view" then
    if let some spec := args.head? then return .fields spec
    return .ready []
  if name == "run" && args.isEmpty then return .scripts
  if name == "install" || name == "install-test" then return .installFolder
  if name == "link" then return .linkNames
  if raw == "owner" && args.isEmpty then return .ready ["add","rm","ls"]
  if raw == "owner" && args == ["rm"] then return .owners
  if name == "unpublish" && args.isEmpty then return .packages
  if ["ls","ll","fund","rebuild","explain","update"].contains name then return .installedDeep
  if ["explore","edit","uninstall"].contains name && cursor.positional.length <= 3 then
    return .installed
  if ["config", "get", "set"].contains name then
    let values := if raw == "config" then args else raw :: args
    return .ready (config (values.headD "") values.tail cursor.fragment)
  -- completion.js catches provider errors only after the option checks above.
  return .ready ((subcommands name args).toOption.getD [])

/-- A field lookup can read source options. Account lookups cannot
    inherit them, and neither provider can turn an offline session online. -/
def lookupOption (view : Bool) (key : String) (value : Config.Value) : Bool :=
  ["global","location","scope","registry","prefer-offline","prefer-online","tag","otp"].contains key ||
    (key == "offline" && value == .flag true) ||
    (view && ["allow-directory","allow-file","allow-remote","allow-git","ignore-scripts"].contains key)

def globalSelection (cursor : Cursor) (cfg : Config.Layers) : Bool :=
  let parsed := (cursor.prior.foldlM Argv.step {}).toOption
  let opts := (parsed.map (·.finish.options)).getD []
  let flag := (opts.lookup "global").getD (.flag (cfg.flag "global"))
  let location := (opts.lookup "location").getD (.text (cfg.string "location"))
  flag == .flag true || location == .text "global"

def installed (global : Bool) (localNames globalNames : List String) :=
  if global then globalNames else localNames ++ globalNames.map (· ++ " -g")

def scriptNames (pkg : Json) (fish : Bool) : List String :=
  (Package.scripts pkg).map fun (name, body) =>
    if fish then name ++ "\t" ++ Utf16.takeUnits body 30 else name

def pageNames (pages : List Help.Page) : List String :=
  let sorted := pages.mergeSort (fun a b => a.path <= b.path)
  ("help" :: sorted.filterMap (fun p =>
    if p.sect.length == 1 && p.number < 10 && p.path.endsWith ("." ++ toString p.number) then
      some (p.title.dropPrefix "npm-").toString else none)).eraseDups

def filter (fragment : String) (values : List String) : List String :=
  values.filter (·.startsWith fragment)

private def render (suggestions : List String) : Result :=
  if suggestions.isEmpty then {} else .output (String.intercalate "\n" suggestions)

def output (fragment : String) (values : List String) : Result :=
  render (filter fragment values)

def partialUnits (fragment : String) (high : Nat) : List Nat :=
  (Utf16.units fragment).dropLast ++ [high]

def Cursor.suggestions (cursor : Cursor) (values : List String) : List String :=
  match cursor.high? with
  | none => filter cursor.fragment values
  | some high =>
    let needle := partialUnits cursor.fragment high
    values.filter fun value => needle.isPrefixOf (Utf16.units value)

def Cursor.output (cursor : Cursor) (values : List String) : Result :=
  render (cursor.suggestions values)

structure FolderQuery where
  dir : String
  leaf : String
  deriving BEq, Repr

/-- The slash belongs to the input word. Normalize only when joining a candidate. -/
def folder? (word : String) : Option FolderQuery :=
  if word.startsWith "http://" || word.startsWith "https://" then none
  else match (word.splitOn "/").reverse with
  | leaf :: base :: rest =>
    let dir := String.intercalate "/" (base :: rest).reverse
    some ⟨if dir.isEmpty then "/" else dir, leaf⟩
  | _ => none

def FolderQuery.path (q : FolderQuery) (sibling : String) : String :=
  Config.Path.staged q.dir sibling

def FolderQuery.siblings (q : FolderQuery) (cursor : Cursor) (entries : List String) : List String :=
  { cursor with fragment := q.leaf }.suggestions entries

/-- npm only checks the name of the directory entry. -/
def isPackage (entries : List String) : Bool :=
  entries.contains "package.json"

def uniqueFolder : List String → List String
  | [path] => [path]
  | _ => []

def linkNames (entries : List String) : List String :=
  entries.filter fun name =>
    !(name.startsWith "." || name.startsWith "_" || name.startsWith "-")

end Vnpm.Completion
