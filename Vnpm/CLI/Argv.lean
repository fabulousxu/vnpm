import Vnpm.Config.DefaultData
import Vnpm.Config.Numeric
import Vnpm.Data.Space

namespace Vnpm.CLI

open Vnpm.Config

structure Argv where
  options : Bindings := []
  positional : List String := []
  warnings : List String := []
  deriving Repr, BEq

namespace Argv

def isVersion (args : Argv) : Bool :=
  args.options.lookup "version" == some (.flag true)

def command (args : Argv) : List String :=
  if args.options.lookup "versions" == some (.flag true) then ["version"] else args.positional

structure Pending where
  key : String
  kind : Option Kind
  negated : Option Bool
  hadEq : Bool

def Pending.isBool (p : Pending) : Bool :=
  p.negated.isSome || (p.kind.map Kind.boolean).getD (!p.hadEq)

def Pending.defaultValue (p : Pending) : Value :=
  if p.isBool then .flag (!p.negated.getD false)
  else if p.kind == some .text then .text ""
  else .flag true

def isTerminator (s : String) : Bool :=
  match s.toList with
  | '-' :: '-' :: rest => rest.all (· == '-')
  | _ => false

/-- A negation makes even a non-Boolean flag enter nopt's Boolean
    branch. A union type can still consume one of its own alternatives.
    String members reject a single-dash option but accept a long one. -/
def Pending.alternative? (p : Pending) (word : String) (addresses : List String) :
    Option Value := do
  guard (!word.isEmpty)
  match p.kind with
  | some .nullableNumber => Numeric.parse? word
  | some .nullableText | some .strings | some .nullableStrings =>
    guard (!(word.startsWith "-" && !word.startsWith "--" && word != "-"))
    return .text (JS.trim word)
  | some .value | some .nullableValue | some .choices =>
    if p.key == "replace-registry-host" then
      guard (!(word.startsWith "-" && !word.startsWith "--" && word != "-"))
      return .text (JS.trim word)
    let values := if p.key == "local-address" then addresses else (domains.lookup p.key).getD []
    guard (values.contains word)
    return .text word
  | _ => none

/-- Determine whether the current flag consumes the next word, before expanding it. -/
def Pending.consume? (p : Pending) (word : String) (addresses : List String := []) : Option Value := Id.run do
  let nullable := p.kind.any Kind.nullable
  if p.isBool || (nullable && word == "false") then
    if word == "true" || word == "false" then
      let value := (word == "true") != p.negated.getD false
      if !value && nullable && !p.kind.any Kind.boolean && p.key != "proxy" then
        return some .null
      return some (.flag value)
    -- With no interface addresses nopt unwraps [null] to a scalar.
    -- Only a union can consume the literal null in this branch.
    if nullable && word == "null" && (p.key != "local-address" || !addresses.isEmpty) then
      return some .null
    if p.kind == some .color && word == "always" then return some (.text word)
    if p.kind == some .browser && !word.isEmpty &&
        !(word.startsWith "-" && !word.startsWith "--" && word != "-") then
      let s := JS.trim word
      if s == "null" then return some .null
      return some (.text s)
    return p.alternative? word addresses
  if isTerminator word then return none
  if p.kind == some .text && word.startsWith "-" && word != "-" &&
      !word.startsWith "---" then return none
  let value := JS.trim word
  if nullable && value == "null" then return some .null
  return some (.text value)

structure Scan where
  options : Bindings := []
  reversed : List String := []
  warnings : List String := []
  pending : Option Pending := none
  stopped : Bool := false
  localAddresses : List String := []

def Scan.put (st : Scan) (p : Pending) (value : Value) : Scan :=
  { st with options := (p.key, value) :: st.options, pending := none }

def Scan.flush (st : Scan) : Scan :=
  match st.pending with
  | none => st
  | some p => st.put p p.defaultValue

def Scan.finish (st : Scan) : Argv :=
  ⟨st.flush.options, st.reversed.reverse, st.warnings.reverse⟩

private def abbreviate? (key : String) (names : List String) : Option String :=
  match names.filter (·.startsWith key) with
  | [name] => if name == key then none else some name
  | _ => none

def positionalNotice (word : String) :=
  s!"\"{word}\" is being parsed as a normal command line argument."

def incorrect (key : String) :=
  s!"-{key} is not a valid single-hyphen cli flag. Did you mean --{key}?"

def abbreviated (key full : String) : String :=
  s!"Invalid abbreviated flag \"--{key}\". Did you mean \"--{full}\"?"

structure Table where
  types : List (String × Kind) := kinds
  shorts : List (String × List String) := shorthands
  abbreviations : Bool := false

private def expand (table : Table) (key : String) : Except String (Option (List String)) := do
  if (table.types.lookup key).isSome then return none
  if let some exact := table.shorts.lookup key then return some exact
  if !key.isEmpty then
    if let some singles := key.toList.mapM (fun c => table.shorts.lookup (String.singleton c)) then
      return some singles.flatten
  if (abbreviate? key (table.types.map Prod.fst)).isNone then
    if let some full := abbreviate? key (table.shorts.map Prod.fst) then
      if table.abbreviations then return table.shorts.lookup full
      throw (abbreviated key full)
  return none

private def stripNegations : List Char → Option Bool → String × Option Bool
  | a :: b :: '-' :: rest, neg =>
    if a.toLower == 'n' && b.toLower == 'o' then stripNegations rest (some (!neg.getD false))
    else (String.ofList (a :: b :: '-' :: rest), neg)
  | chars, neg => (String.ofList chars, neg)

private def startFlag (table : Table) (st : Scan) (rawName : String) (hadEq : Bool) : Except String Scan := do
  let (key, negated) := stripNegations rawName.toList none
  let kind := table.types.lookup key
  if kind.isNone then
    if let some full := abbreviate? key (table.types.map Prod.fst) then
      if table.abbreviations then
        return {st with pending := some ⟨full, table.types.lookup full, negated, hadEq⟩}
      throw (abbreviated key full)
  return { st with pending := some ⟨key, kind, negated, hadEq⟩ }

/-- A pending option can consume a raw token, including a dashed path. -/
def offer (st : Scan) (word : String) : Scan × Bool := Id.run do
  let some p := st.pending | return (st, false)
  if let some value := p.consume? word st.localAddresses then return (st.put p value, true)
  if p.kind == some .text && !p.isBool && isTerminator word then
    return (st.put p (.flag true), false)
  let next := st.flush
  if p.kind.isNone && !p.hadEq && !word.isEmpty && !word.startsWith "-" then
    return ({ next with warnings := positionalNotice word
      :: next.warnings }, false)
  return (next, false)

private def canonical (table : Table) (st : Scan) (word : String) : Except String Scan := do
  let (next, used) := offer st word
  if used then return next
  if word.startsWith "--" then return ← startFlag table next (word.drop 2).toString false
  return { next with reversed := word :: next.reversed }

/-- Split on '=' only at the flag currently being consumed. Subsequent '=' characters
    in a value (e.g. registry queries and script parameters) remain part of that value. -/
private def parts (table : Table) (next : Scan) : List String → Except String (Scan × List String)
  | [] => .ok (next, [])
  | piece :: rest => do
    let key := (piece.dropWhile (· == '-')).toString
    let expanded ← expand table key
    let scanned ← match expanded with
      | some tokens => tokens.foldlM (canonical table) next
      | none => startFlag table next key (!rest.isEmpty)
    let pieces := expanded.getD [piece]
    if rest.isEmpty then return (scanned, pieces)
    let value := String.intercalate "=" rest
    let (more, used) := offer scanned value
    if used then return (more, pieces ++ [value])
    if isTerminator value then return ({ more with stopped := true }, pieces ++ ["--"])
    if !value.startsWith "-" || value == "-" then
      return ({ more with reversed := value :: more.reversed }, pieces ++ [value])
    let (done, tail) ← parts table more rest
    return (done, pieces ++ tail)

/-- The same transition yields both the recognized options and the cooked
    spelling used for diagnostics. Do not split a value consumed by a flag. -/
def transition (table : Table) (st : Scan) (word : String) : Except String (Scan × List String) :=
  if st.stopped then .ok ({ st with reversed := word :: st.reversed }, [word])
  else
    let (next, used) := offer st word
    if used then .ok (next, [word])
    else if isTerminator word then .ok ({ next with stopped := true }, ["--"])
    else if !word.startsWith "-" || word == "-" then
      .ok ({ next with reversed := word :: next.reversed }, [word])
    else parts table next (word.splitOn "=")

def stepWith (table : Table) (st : Scan) (word : String) : Except String Scan :=
  (transition table st word).map Prod.fst

def step := stepWith {}

def traceStep (state : Scan × Array String) (word : String) :
    Except String (Scan × Array String) := do
  let (next, words) ← transition {} state.1 word
  return (next, state.2 ++ words.toArray)

/-- Config checks multi-letter single-hyphen shorthands across the original argv
    before nopt sees the option terminator. -/
def parseTraced (args : List String) (localAddresses : List String := []) :
    Except String (Argv × List String) := do
  if let some (key, _) := shorthands.find? (fun (s, _) => s.length > 1 && args.contains ("-" ++ s)) then
    throw (incorrect key)
  let (st, words) ← args.foldlM traceStep ({localAddresses}, #[])
  return (st.finish, words.toList)

def parse (args : List String) : Except String Argv :=
  (parseTraced args).map Prod.fst

end Argv

end Vnpm.CLI
