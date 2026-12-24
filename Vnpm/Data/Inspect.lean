import Vnpm.Data.Json
import Vnpm.Data.Utf16

namespace Vnpm.Inspect

def asString (value : Json) : String :=
  match value with
  | .str s => s
  | .obj _ => "[object Object]"
  | .arr xs => String.intercalate "," (xs.map fun x => if x matches .null then "" else asString x)
  | v => v.render
termination_by sizeOf value
decreasing_by decreasing_tactic

def spaces (n : Nat) : String := String.ofList (List.replicate n ' ')

private def escape (quote : Char) (c : Char) : String :=
  if c == quote || c == '\\' then "\\" ++ String.singleton c
  else match c with
    | '\n' => "\\n"
    | '\r' => "\\r"
    | '\t' => "\\t"
    | '\x08' => "\\b"
    | '\x0c' => "\\f"
    | _ =>
      if c.toNat < 32 || (c.toNat ≥ 127 && c.toNat ≤ 159) then
        let digits := "0123456789ABCDEF".toList
        "\\x" ++ String.ofList [digits[c.toNat / 16]?.getD '0', digits[c.toNat % 16]?.getD '0']
      else String.singleton c

def quote (s : String) : String :=
  let q := if !s.contains '\'' then '\'' else if !s.contains '"' then '"'
    else if !s.contains '`' && !s.contains "${" then '`' else '\''
  String.singleton q ++ String.join (s.toList.map (escape q)) ++ String.singleton q

structure Piece where
  text : String
  width : Nat
  depth : Nat := 0

def piece (s : String) (style := "") (color := false) (reset := "39") : Piece :=
  let text := if color && !style.isEmpty then "\x1b[" ++ style ++ "m" ++ s ++ "\x1b[" ++ reset ++ "m" else s
  ⟨text, Utf16.length s, 0⟩

def property (color : Bool) (key : String) (value : Piece) : Piece :=
  let id := key.toList.head?.any (fun c => c.isAlpha || c == '_') &&
    key.toList.all (fun c => c.isAlphanum || c == '_')
  let name := if id then piece key else piece (quote key) "32" color
  ⟨name.text ++ ": " ++ value.text, name.width + 2 + value.width, value.depth⟩

/-- Node's compact array display balances columns by estimated character height.
    Numeric columns are right aligned. Width is independent of ANSI markup. -/
private def group (rows : List Piece) (indent : Nat) (numeric : Bool) : List String := Id.run do
  let width := rows.foldl (fun n p => max n (p.width + 2)) 0
  let total := rows.foldl (fun n p => n + p.width + 2) 0
  if rows.length ≤ 6 || width * 3 + indent ≥ 80 || (total ≤ 5 * width && width > 8) then
    return rows.map Piece.text
  let span := Float.ofNat width
  let count := Float.ofNat rows.length
  let bias := max (span - 3 - (span - Float.ofNat total / count).sqrt) 1
  let ideal := ((2.5 * bias * count).sqrt / bias).round.toUInt64.toNat
  let columns := min 12 (min ideal ((80 - indent) / width))
  if columns < 2 then return rows.map Piece.text
  let mut lengths := Array.replicate columns 0
  for p in rows, i in [:rows.length] do
    let col := i % columns
    lengths := lengths.set! col (max lengths[col]! p.width)
  let mut lines := []
  let mut line := ""
  for p in rows, i in [:rows.length] do
    let col := i % columns
    let pad := spaces (lengths[col]! - p.width)
    if numeric then line := line ++ pad
    line := line ++ p.text
    if col + 1 == columns || i + 1 == rows.length then
      lines := line :: lines
      line := ""
    else line := line ++ ", " ++ (if numeric then "" else pad)
  return lines.reverse

def collection (rows : List Piece) (level : Nat) (array numeric : Bool) (tag := "")
    (omitted : Nat := 0) : Piece :=
  let (left, right) := if array then ("[", "]") else (tag ++ "{", "}")
  let indent := level * 2
  let depth := rows.foldl (fun n p => max n (p.depth + 1)) 0
  let width := rows.foldl (fun n p => n + p.width + 2) (2 + Utf16.length tag)
  let lines := if array then group rows indent numeric else rows.map Piece.text
  let lines := if omitted == 0 then lines else
      lines ++ ["... " ++ toString omitted ++ (if omitted == 1 then " more item" else " more items")]
  if lines.isEmpty then piece (left ++ right)
  else if omitted == 0 && depth ≤ 3 && lines.length == rows.length && width + indent + 9 ≤ 80 &&
      !lines.any (·.contains '\n') then
    ⟨left ++ " " ++ String.intercalate ", " lines ++ " " ++ right, width, depth⟩
  else
    let pad := "\n" ++ spaces indent
    ⟨left ++ pad ++ "  " ++ String.intercalate ("," ++ pad ++ "  ") lines ++ pad ++ right, width, depth⟩

def render (color : Bool) (level : Nat) (v : Json) (fuel : Nat) : Piece :=
    match v with
    | .null => piece "null" "1" color "22"
    | .num _ | .bool _ => piece v.render "33" color
    | .str s => piece (quote s) "32" color
    | .arr xs =>
      match fuel with
      | 0 => if xs.isEmpty then piece "[]" else piece "[Array]" "36" color
      | depth + 1 =>
        let rows := xs.map fun x => render color (level + 1) x depth
        collection rows level true (xs.all fun x => x matches .num _)
    | .obj entries =>
      match fuel with
      | 0 => if entries.isEmpty then piece "{}" else piece "[Object]" "36" color
      | depth + 1 =>
        let rows := entries.map fun (k, x) => property color k (render color (level + 1) x depth)
        collection rows level false false


def value (v : Option Json) (color := false) (depth := 5) : String :=
  match v with
  | none => (piece "undefined" "90" color).text
  | some x => (render color 0 x (depth + 1)).text

end Vnpm.Inspect
