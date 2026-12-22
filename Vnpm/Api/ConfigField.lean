import Vnpm.Api.ConfigText

namespace Vnpm.Api.ConfigField

/-- A custom definition may contain several constructors, with no named
    CLI option corresponding to that combination. -/
structure Types where
  path : Bool
  boolean : Bool
  string : Bool
  mask : Bool
  numeric : Bool
  date : Bool
  list : Bool
  windows : Bool
  deriving Inhabited, Repr

inductive Plan where
  | many (fields : List String)
  | absent
  | literal (value : Option Bool)
  | convert (text : String)
  deriving Repr, BEq

def scalar (t : Types) (s : String) : Plan :=
  if t.boolean && !(t.path || t.string) && s.isEmpty then .literal (some true)
  else if t.path || t.string || t.numeric then .convert s
  else match s with
    | "true" => .literal (some true)
    | "false" => .literal (some false)
    | "null" => .literal none
    | "undefined" => .absent
    | _ => .convert s

def select (t : Types) (input : String) : Plan :=
  let s := JS.trim input
  if t.list then .many (s.splitOn "\n\n") else scalar t s

def conversion (t : Types) : String :=
  if t.mask then "mask" else if t.numeric then "number" else "text"

def resolve (t : Types) : Json :=
  if t.path then .str (if t.windows then "win32" else "posix") else .null

def encode (t : Types) : Plan → Json
  | .many fields => .arr [.str "list",.arr (fields.map Json.str)]
  | .absent => .arr [.str "undefined"]
  | .literal value => .arr [.str "literal",(value.map Json.bool).getD .null]
  | .convert s =>
    let template := ConfigText.syntaxOf s
    if t.date then .arr [.str "date",template]
    else .arr [.str (conversion t),template,resolve t]

def row : Json → Result
  | .arr [.bool path,.bool boolean,.bool string,.bool mask,.bool numeric,
          .bool date,.bool list,.bool windows,.str value] =>
    let t := Types.mk path boolean string mask numeric date list windows
    .ok (encode t (select t value))
  | _ => .error invalid

def plan : Json → Result
  | .arr rows => Json.arr <$> rows.mapM row
  | _ => .error invalid

end Vnpm.Api.ConfigField
