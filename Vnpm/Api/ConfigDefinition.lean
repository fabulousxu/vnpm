import Vnpm.Api.Protocol

namespace Vnpm.Api.ConfigDefinition

def required := ["type","description","default","key"]

def allowed := required ++ [
  "defaultDescription","deprecated","exclusive","flatten","hint","short",
  "typeDescription","usage","envExport","alias","required"]

def violation (own fields : List String) (validKey : Bool) : Option String :=
  match required.find? (fun k => !own.contains k) with
  | some k => some ("config lacks " ++ k)
  | none =>
    if !validKey then some "config lacks key"
    else (fields.find? (fun k => !allowed.contains k)).map ("config defines unknown field " ++ ·)

def validate : Json → Result
  | .arr [.str key,.bool valid,.arr own,.arr fields] => do
    let some names := own.mapM Json.string? | throw invalid
    let some keys := fields.mapM Json.string? | throw invalid
    if let some msg := violation names keys valid then
      throw {message := msg ++ ": " ++ key}
    return .null
  | _ => .error invalid

/-- The node boundary identifies actual constructors by reference, handles
    String(value) conversions and preserves literal choices separately. -/
inductive Atom where
  | absent | repeatable | boolean | number
  | literal (text : String)
  | named (description : String)
  deriving Repr, DecidableEq

def parse : Json → Option Atom
  | .null => some .absent
  | .str "array" => some .repeatable
  | .str "boolean" => some .boolean
  | .str "number" => some .number
  | .str "string" => some (.named "String")
  | .str "mask" => some (.named "Octal numeric string in range 0000..0777 (0..511)")
  | .str "date" => some (.named "Date")
  | .str "path" => some (.named "Path")
  | .str "semver" => some (.named "SemVer string")
  | .str "url" => some (.named "URL")
  | .arr [.str "literal",.str text] => some (.literal text)
  | .arr [.str "other",.str text] => some (.named text)
  | _ => none

def describe : Atom → String
  | .absent => "null"
  | .repeatable => "function Array() { [native code] }"
  | .boolean => "Boolean"
  | .number => "Number"
  | .literal text => (Json.str text).render
  | .named text => text

def english : List String → String
  | [] => ""
  | [s] => s
  | [a,b] => a ++ " or " ++ b
  | a::b::rest =>
    String.intercalate ", " (a::b::rest.dropLast) ++ ", or " ++ rest.getLast?.getD ""

def description (atoms : List Atom) : String :=
  let words := (atoms.filter (· != .repeatable)).map describe
  english words ++ if atoms.contains .repeatable then " (can be set multiple times)" else ""

def shortPrefix (short : Option String) : String :=
  (short.map ("-" ++ · ++ "|")).getD ""

def single (key hint : String) (short : Option String) (kind : Atom) (falseDefault : Bool) :
    String :=
  let name := if kind == .boolean && !falseDefault then "--no-" ++ key else "--" ++ key
  shortPrefix short ++ name ++ (if kind == .boolean then "" else " " ++ hint)

def argument : Atom → Bool
  | .absent | .repeatable | .boolean => false
  | _ => true

def literal? : Atom → Option String
  | .literal s => some s
  | _ => none

def repeatUsage (repeated : Bool) (s : String) : String :=
  if repeated then s ++ " [" ++ s ++ " ...]" else s

def multiple (key hint : String) (short : Option String) (atoms : List Atom) : String :=
  let name := shortPrefix short ++ "--" ++ key
  let values := atoms.filter argument
  if values.isEmpty then name else
  let desc := match values.mapM literal? with
    | none => hint
    | some xs => "<" ++ String.intercalate "|" (xs.filter (· != "")) ++ ">"
  let flags := if atoms.contains .boolean then "--no-" ++ key ++ "|" ++ name else name
  repeatUsage (atoms.contains .repeatable) (flags ++ " " ++ desc)

def hintFor (key : String) (number : Bool) (hint : Option String) : String :=
  hint.getD (if number then "<number>" else "<" ++ key ++ ">")

def renderType : Json → Result
  | .arr [.str key,short,hint,.bool falseDefault,.bool union,.arr types] => do
    if short != .null && short.string?.isNone || hint != .null && hint.string?.isNone then
      throw invalid
    let some atoms := types.mapM parse | throw invalid
    let h := hintFor key (!union && atoms == [.number]) hint.string?
    let output := fun (desc usage : String) => Json.arr [.str desc,.str h,.str usage]
    if union then
      return output (description atoms) (multiple key h short.string? atoms)
    let [a] := atoms | throw invalid
    return output (describe a) (single key h short.string? a falseDefault)
  | _ => .error invalid

/-- Static catalogues are initialized in one batch. Custom definitions can
    validate independently without inspecting their value or type. -/
def plan : Json → Result
  | .arr [.str "validate",row] => validate row
  | .arr [.str "examples",.arr rows] => Json.arr <$> rows.mapM renderType
  | .arr [.str "build",.arr rows] => do
    let values ← rows.mapM fun row => do
      let .arr [shape,content] := row | throw invalid
      discard (validate shape)
      renderType content
    return .arr values
  | _ => .error invalid

end Vnpm.Api.ConfigDefinition
